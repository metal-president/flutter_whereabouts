package com.ttechapp.whereabouts;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.os.Build;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.S)
public class EngineTest {
  private final List<Integer> engine1 = new ArrayList<>();
  private final List<Integer> engine2 = new ArrayList<>();
  private final List<Integer> unknown = new ArrayList<>();

  @Before
  public void setUp() {
    Application app = RuntimeEnvironment.getApplication();
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    WhereaboutsBridge.context = app;
  }

  @After
  public void tearDown() {
    WhereaboutsBridge.onEngineGone(1);
    WhereaboutsBridge.onEngineGone(2);
    WhereaboutsBridge.onEngineGone(-1);
    WhereaboutsBridge.context = null;
  }

  @Test
  public void anEngineGoingAwayEndsOnlyItsOwnRequests() {
    WhereaboutsBridge.Request one =
        WhereaboutsBridge.start(1, (code, values, text) -> engine1.add(code));
    WhereaboutsBridge.Request two =
        WhereaboutsBridge.start(2, (code, values, text) -> engine2.add(code));
    WhereaboutsBridge.Request other =
        WhereaboutsBridge.start(-1, (code, values, text) -> unknown.add(code));
    assertNotNull(one);
    assertNotNull(two);
    assertNotNull(other);

    WhereaboutsBridge.onEngineGone(1);
    assertEquals(List.of(WhereaboutsBridge.ERROR), engine1);
    assertEquals(0, engine2.size());
    assertEquals(0, unknown.size());

    // The other engine's request still ends normally.
    two.finish(WhereaboutsBridge.NO_FIX, null, null);
    assertEquals(List.of(WhereaboutsBridge.NO_FIX), engine2);
  }

  @Test
  public void detachEndsTheRequestsAHotRestartLeft() {
    WhereaboutsBridge.start(1, (code, values, text) -> engine1.add(code));
    WhereaboutsBridge.start(2, (code, values, text) -> engine2.add(code));
    WhereaboutsBridge.detach(1);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(List.of(WhereaboutsBridge.ERROR), engine1);
    assertEquals(0, engine2.size());
  }

  @Test
  public void requestsOfAnUnknownEngineAreKept() {
    WhereaboutsBridge.start(-1, (code, values, text) -> unknown.add(code));
    WhereaboutsBridge.onEngineGone(1);
    assertEquals(0, unknown.size());
  }
}
