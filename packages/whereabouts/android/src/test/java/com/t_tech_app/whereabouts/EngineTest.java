package com.t_tech_app.whereabouts;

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
  public void anEngineGoingAwayStopsOnlyItsOwnWatches() {
    WatchTestSupport one = new WatchTestSupport(1);
    WatchTestSupport two = new WatchTestSupport(2);
    WhereaboutsBridge.onEngineGone(1);
    assertEquals(1, one.removals);
    assertEquals(0, two.removals);
    two.watch.stop();
  }

  @Test
  public void watchesOfTwoEnginesMayShareAnId() {
    // Every isolate numbers its own watches from 1.
    WatchTestSupport one = new WatchTestSupport(1, 1);
    WatchTestSupport two = new WatchTestSupport(2, 1);
    WhereaboutsBridge.stopWatch(1, 2);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(0, one.removals);
    assertEquals(1, two.removals);

    WhereaboutsBridge.stopWatch(1, 1);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(1, one.removals);
  }

  @Test
  public void aWatchWithTheSameKeyReplacesTheRunningOne() {
    WatchTestSupport first = new WatchTestSupport(-1, 1);
    WatchTestSupport second = new WatchTestSupport(-1, 1);
    assertEquals(1, first.removals);
    assertEquals(0, second.removals);

    WhereaboutsBridge.stopWatch(1, -1);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(1, second.removals);
  }

  /** A watch of {@code engine} with fake updates, registered with the bridge. */
  private static final class WatchTestSupport implements Watch.Updates {
    final Watch watch;
    int removals;

    WatchTestSupport(long engine) {
      this(engine, 100 + engine);
    }

    WatchTestSupport(long engine, long id) {
      watch =
          new Watch(
              id,
              engine,
              WhereaboutsBridge.context,
              new Watch.Config(3, 0, 5000, -1, 0),
              (code, values, text) -> {});
      WhereaboutsBridge.track(watch);
      watch.start(this);
    }

    @Override
    public void request(@androidx.annotation.NonNull Watch.Config config) {}

    @Override
    public void remove() {
      removals++;
    }

    @Override
    public boolean needsSignalTimer() {
      return false;
    }
  }

  @Test
  public void requestsOfAnUnknownEngineAreKept() {
    WhereaboutsBridge.start(-1, (code, values, text) -> unknown.add(code));
    WhereaboutsBridge.onEngineGone(1);
    assertEquals(0, unknown.size());
  }
}
