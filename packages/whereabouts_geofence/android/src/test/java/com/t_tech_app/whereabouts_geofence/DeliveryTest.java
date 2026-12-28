package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.content.Context;
import android.os.Build;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class DeliveryTest {
  private Context context;
  private FakeBackground background;

  static final class FakeBackground implements Delivery.Background {
    int starts;
    int stops;
    boolean result = true;

    @Override
    public boolean start(Context context, long dispatcher) {
      starts++;
      return result;
    }

    @Override
    public void stop() {
      stops++;
    }
  }

  static final class Messages implements WhereaboutsGeofenceBridge.Listener {
    final List<JSONObject> received = new ArrayList<>();

    @Override
    public void onMessage(String json) {
      try {
        received.add(new JSONObject(json));
      } catch (Exception e) {
        throw new AssertionError(e);
      }
    }

    List<String> ids() {
      List<String> ids = new ArrayList<>();
      for (JSONObject o : received) ids.add(o.optString("id"));
      return ids;
    }
  }

  @Before
  public void setUp() {
    context = RuntimeEnvironment.getApplication();
    context.getSharedPreferences(GeofenceStore.NAME, Context.MODE_PRIVATE).edit().clear().commit();
    Delivery.reset();
    background = new FakeBackground();
    Delivery.background = background;
  }

  @After
  public void tearDown() {
    Delivery.reset();
  }

  private void record(String... ids) throws Exception {
    List<JSONObject> events = new ArrayList<>();
    for (String id : ids) {
      events.add(new JSONObject().put("id", id).put("transition", "enter").put("timestamp", 1));
    }
    Delivery.record(context, events, null);
  }

  @Test
  public void eventsWaitForAReceiverWithoutAHandler() throws Exception {
    record("a", "b");
    assertEquals(0, background.starts);
    Messages app = new Messages();
    Delivery.startReceiving(context, 1, 10, false, app);
    assertEquals(List.of("a", "b"), app.ids());
    assertEquals(1, app.received.get(0).getLong("seq"));
  }

  @Test
  public void anAppIsolateIsPreferredOverTheBackgroundOne() throws Exception {
    Messages app = new Messages();
    Messages headless = new Messages();
    Delivery.startReceiving(context, 2, 20, true, headless);
    Delivery.startReceiving(context, 1, 10, false, app);
    record("a");
    assertEquals(List.of("a"), app.ids());
    assertTrue(headless.received.isEmpty());
  }

  @Test
  public void unacknowledgedEventsGoToTheNextReceiver() throws Exception {
    Messages first = new Messages();
    Delivery.startReceiving(context, 1, 10, false, first);
    record("a", "b");
    Delivery.acknowledge(context, 1);
    Messages second = new Messages();
    Delivery.startReceiving(context, 2, 11, false, second);
    // Still in flight to the first receiver.
    assertTrue(second.received.isEmpty());
    Delivery.detach(context, 10);
    assertEquals(List.of("b"), second.ids());
  }

  @Test
  public void stopReceivingSendsTheEventsAgain() throws Exception {
    Messages first = new Messages();
    Messages second = new Messages();
    Delivery.startReceiving(context, 2, 11, false, second);
    Delivery.startReceiving(context, 1, 10, false, first);
    record("a");
    assertEquals(List.of("a"), first.ids());
    Delivery.stopReceiving(context, 1);
    assertEquals(List.of("a"), second.ids());
  }

  @Test
  public void theBackgroundIsolateStartsWithAHandlerAndEndsWhenDrained() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    assertEquals(1, background.starts);
    record("b");
    assertEquals(1, background.starts);

    Messages headless = new Messages();
    Delivery.startReceiving(context, 3, 30, true, headless);
    assertEquals(List.of("a", "b"), headless.ids());
    Delivery.acknowledge(context, 1);
    assertEquals(0, background.stops);
    Delivery.acknowledge(context, 2);
    assertEquals(1, background.stops);
    assertTrue(new GeofenceStore(context).events().isEmpty());
  }

  @Test
  public void withoutItsHandlerTheBackgroundIsolateEndsAndTheEventsWait() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    Delivery.startReceiving(context, 3, 30, true, new Messages());
    // It did not find the handler.
    Delivery.stopReceiving(context, 3);
    assertEquals(1, background.stops);
    record("b");
    assertEquals(1, background.starts);
    Messages app = new Messages();
    Delivery.startReceiving(context, 1, 10, false, app);
    assertEquals(List.of("a", "b"), app.ids());
    // Started again for a handler that the app sets.
    Delivery.stopReceiving(context, 1);
    assertEquals(1, background.starts);
    new GeofenceStore(context).putHandles(5, 7);
    Delivery.handlerChanged();
    record("c");
    assertEquals(2, background.starts);
  }

  @Test
  public void aHandlerStoredWhileTheOldOneIsLookedUpIsNotMissing() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    Delivery.startReceiving(context, 3, 30, true, new Messages());
    new GeofenceStore(context).putHandles(5, 7);
    Delivery.handlerChanged();
    Delivery.stopReceiving(context, 3);
    assertEquals(2, background.starts);
  }

  @Test
  public void theBroadcastStaysOpenWhenAnotherIsolateGetsTheEvents() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    int[] finished = {0};
    Delivery.record(context, events("a"), Delivery.hold(() -> finished[0]++));
    Delivery.startReceiving(context, 3, 30, true, new Messages());
    // The app starts meanwhile.
    Messages app = new Messages();
    Delivery.startReceiving(context, 1, 10, false, app);
    Delivery.stopReceiving(context, 3);
    assertEquals(List.of("a"), app.ids());
    assertEquals(1, background.stops);
    assertEquals(0, finished[0]);
    Delivery.acknowledge(context, 1);
    assertEquals(1, finished[0]);
  }

  @Test
  public void theBroadcastEndsWhenNoneGetsTheEvents() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    int[] finished = {0};
    Delivery.record(context, events("a"), Delivery.hold(() -> finished[0]++));
    Delivery.startReceiving(context, 3, 30, true, new Messages());
    Delivery.stopReceiving(context, 3);
    assertEquals(1, finished[0]);
  }

  @Test
  public void aHandlerRemovedAndStoredAgainIsNotMissing() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    Delivery.startReceiving(context, 3, 30, true, new Messages());
    // The isolate saw none, and stops.
    new GeofenceStore(context).putHandles(0, 0);
    Delivery.handlerChanged();
    new GeofenceStore(context).putHandles(5, 6);
    Delivery.handlerChanged();
    Delivery.stopReceiving(context, 3);
    assertEquals(2, background.starts);
  }

  @Test
  public void theBackgroundIsolateEndsAfterItsLifetime() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    assertEquals(1, background.starts);
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(Delivery.BACKGROUND_MILLIS));
    assertEquals(1, background.stops);
    // The event is kept for later.
    assertFalse(new GeofenceStore(context).events().isEmpty());
  }

  private List<JSONObject> events(String id) throws Exception {
    return List.of(new JSONObject().put("id", id).put("transition", "enter").put("timestamp", 1));
  }

  @Test
  public void aBroadcastIsKeptOpenForTheHandlerAtMostHoldMillis() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    int[] finished = {0};
    Delivery.Hold hold = Delivery.hold(() -> finished[0]++);
    Delivery.record(context, events("a"), hold);
    shadowOf(Looper.getMainLooper())
        .idleFor(java.time.Duration.ofMillis(Delivery.HOLD_MILLIS - 1));
    assertEquals(0, finished[0]);
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(1));
    assertEquals(1, finished[0]);
    hold.end();
    assertEquals(1, finished[0]);
  }

  @Test
  public void aLaterBroadcastDoesNotKeepAnEarlierOneOpenPastItsDeadline() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    int[] first = {0};
    int[] second = {0};
    Delivery.Hold early = Delivery.hold(() -> first[0]++);
    // The exits of the first broadcast took a while to check.
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(30));
    Delivery.record(context, events("a"), early);
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(10));
    Delivery.Hold late = Delivery.hold(() -> second[0]++);
    Delivery.record(context, events("b"), late);
    // 50 s after the first broadcast came.
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(10));
    assertEquals(1, first[0]);
    assertEquals(0, second[0]);
    shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(Delivery.HOLD_MILLIS));
    assertEquals(1, second[0]);
  }

  @Test
  public void aBroadcastEndsByItsDeadlineWithoutEvents() {
    int[] finished = {0};
    Delivery.hold(() -> finished[0]++);
    shadowOf(Looper.getMainLooper())
        .idleFor(java.time.Duration.ofMillis(Delivery.BROADCAST_MILLIS));
    assertEquals(1, finished[0]);
  }

  @Test
  public void heldBroadcastsEndOnceEveryEventIsHandled() throws Exception {
    new GeofenceStore(context).putHandles(5, 6);
    int[] finished = {0};
    Delivery.record(context, events("a"), Delivery.hold(() -> finished[0]++));
    Messages headless = new Messages();
    Delivery.startReceiving(context, 2, 20, true, headless);
    Delivery.acknowledge(context, headless.received.get(0).getLong("seq"));
    assertEquals(1, finished[0]);
  }

  @Test
  public void aBackgroundThatCannotStartLeavesTheEvents() throws Exception {
    background.result = false;
    new GeofenceStore(context).putHandles(5, 6);
    record("a");
    assertEquals(1, background.starts);
    assertEquals(0, background.stops);
    assertEquals(1, new GeofenceStore(context).events().size());
  }
}
