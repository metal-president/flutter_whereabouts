package com.t_tech_app.whereabouts_geocoding;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.content.Context;
import android.location.Geocoder;
import android.os.Build;
import android.os.Looper;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowGeocoder;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class BridgeTest {
  private final List<Locale> locales = new ArrayList<>();
  private Geocoder geocoder;

  /** Collects the one result of a request. */
  static final class Result implements WhereaboutsGeocodingBridge.ResultListener {
    final CountDownLatch latch = new CountDownLatch(1);
    final List<String> results = Collections.synchronizedList(new ArrayList<>());

    @Override
    public void onResult(String json) {
      results.add(json);
      latch.countDown();
    }

    JSONObject await() throws Exception {
      for (int i = 0; i < 200 && latch.getCount() > 0; i++) {
        shadowOf(Looper.getMainLooper()).idle();
        latch.await(10, TimeUnit.MILLISECONDS);
      }
      assertTrue("no result", latch.getCount() == 0);
      return new JSONObject(results.get(0));
    }
  }

  @Before
  public void setUp() {
    Context context = RuntimeEnvironment.getApplication();
    WhereaboutsGeocodingBridge.context = context;
    geocoder = new Geocoder(context);
    shadowOf(geocoder).setFromLocation(Collections.singletonList(PlacesTest.tokyoStation()));
    WhereaboutsGeocodingBridge.factory =
        (c, locale) -> {
          locales.add(locale);
          return geocoder;
        };
  }

  @After
  public void tearDown() {
    ShadowGeocoder.reset();
    WhereaboutsGeocodingBridge.factory =
        (c, locale) -> locale == null ? new Geocoder(c) : new Geocoder(c, locale);
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.P)
  public void reverseRunsTheBlockingGeocoderOffTheMainThread() throws Exception {
    Result result = new Result();
    WhereaboutsGeocodingBridge.reverse(35.6812, 139.7671, "ja-JP", 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.PLACES, json.getInt("code"));
    assertEquals("東京駅", json.getJSONArray("places").getJSONObject(0).getString("name"));
    assertEquals(Locale.forLanguageTag("ja-JP"), locales.get(0));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.TIRAMISU)
  public void reverseUsesTheAsynchronousGeocoder() throws Exception {
    Result result = new Result();
    WhereaboutsGeocodingBridge.reverse(35.6812, 139.7671, null, 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.PLACES, json.getInt("code"));
    assertEquals(1, json.getJSONArray("places").length());
    assertEquals(null, locales.get(0));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.TIRAMISU)
  public void forwardUsesTheAsynchronousGeocoder() throws Exception {
    Result result = new Result();
    WhereaboutsGeocodingBridge.forward("東京駅", "ja", 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.PLACES, json.getInt("code"));
    assertEquals(1, json.getJSONArray("places").length());
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.TIRAMISU)
  public void reportsAGeocoderError() throws Exception {
    shadowOf(geocoder).setErrorMessage("grpc failed");
    Result result = new Result();
    WhereaboutsGeocodingBridge.reverse(35.6812, 139.7671, null, 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.FAILED, json.getInt("code"));
    assertEquals("grpc failed", json.getString("message"));
  }

  @Test
  public void reportsADeviceWithoutAGeocoder() throws Exception {
    ShadowGeocoder.setIsPresent(false);
    assertFalse(WhereaboutsGeocodingBridge.isAvailable());
    Result result = new Result();
    WhereaboutsGeocodingBridge.forward("Tokyo", null, 5, 10_000, -1, result);
    assertEquals(Places.NO_GEOCODER, result.await().getInt("code"));
    assertTrue(locales.isEmpty());
  }

  @Test
  public void reportsAFailingGeocoderWithoutThrowing() throws Exception {
    WhereaboutsGeocodingBridge.factory =
        (c, locale) -> {
          throw new IllegalStateException("no geocoder service");
        };
    Result result = new Result();
    WhereaboutsGeocodingBridge.reverse(35.6812, 139.7671, null, 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.FAILED, json.getInt("code"));
    assertEquals("no geocoder service", json.getString("message"));
  }

  @Test
  public void reportsAMissingContext() throws Exception {
    WhereaboutsGeocodingBridge.context = null;
    Result result = new Result();
    WhereaboutsGeocodingBridge.forward("Tokyo", null, 5, 10_000, -1, result);
    JSONObject json = result.await();
    assertEquals(Places.FAILED, json.getInt("code"));
    assertNotNull(json.optString("message", null));
  }

  @Test
  public void timesOutOnceAndIgnoresALateResult() throws Exception {
    Result result = new Result();
    WhereaboutsGeocodingBridge.Request request = WhereaboutsGeocodingBridge.start(1_000, -1, result);
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(999));
    assertFalse(request.isDone());
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(1));
    assertEquals(Places.TIMEOUT, result.await().getInt("code"));
    request.finish(Places.encode(null));
    assertEquals(1, result.results.size());
  }

  @Test
  public void detachDropsOnlyThatEnginesRequests() throws Exception {
    Result gone = new Result();
    Result other = new Result();
    Result unknown = new Result();
    WhereaboutsGeocodingBridge.Request a = WhereaboutsGeocodingBridge.start(1_000, 7, gone);
    WhereaboutsGeocodingBridge.Request b = WhereaboutsGeocodingBridge.start(1_000, 8, other);
    WhereaboutsGeocodingBridge.Request c = WhereaboutsGeocodingBridge.start(1_000, -1, unknown);
    WhereaboutsGeocodingBridge.detach(7);
    WhereaboutsGeocodingBridge.detach(-1);
    assertTrue(a.isDone());
    assertFalse(b.isDone());
    assertFalse(c.isDone());
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(1_000));
    // The dropped request neither calls back nor times out.
    assertTrue(gone.results.isEmpty());
    assertEquals(Places.TIMEOUT, other.await().getInt("code"));
    assertEquals(Places.TIMEOUT, unknown.await().getInt("code"));
  }

  @Test
  public void requestEndsOnce() {
    Result result = new Result();
    WhereaboutsGeocodingBridge.Request request = new WhereaboutsGeocodingBridge.Request(-1, result);
    request.finish(Places.error(Places.TIMEOUT, null));
    request.finish(Places.encode(Collections.emptyList()));
    assertTrue(request.isDone());
    assertEquals(1, result.results.size());
  }
}
