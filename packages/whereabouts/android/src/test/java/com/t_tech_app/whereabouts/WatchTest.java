package com.t_tech_app.whereabouts;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.content.Context;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Looper;
import androidx.annotation.NonNull;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.S)
public class WatchTest {
  private Application app;
  private LocationManager lm;
  private final List<Integer> codes = new ArrayList<>();
  private final FakeUpdates updates = new FakeUpdates();

  /** Counts the requests and removals of the updates. */
  private static final class FakeUpdates implements Watch.Updates {
    int requests;
    int removals;
    Watch.Config last;
    boolean signalTimer;

    @Override
    public void request(@NonNull Watch.Config config) {
      requests++;
      last = config;
    }

    @Override
    public void remove() {
      removals++;
    }

    @Override
    public boolean needsSignalTimer() {
      return signalTimer;
    }
  }

  @Before
  public void setUp() {
    app = RuntimeEnvironment.getApplication();
    lm = (LocationManager) app.getSystemService(Context.LOCATION_SERVICE);
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    shadowOf(lm).setLocationEnabled(true);
  }

  private Watch watch(double distanceFilter) {
    return new Watch(
        1,
        -1,
        app,
        new Watch.Config(3, distanceFilter, 5000, -1, 0),
        (code, values, text) -> codes.add(code));
  }

  private static Location location() {
    Location l = new Location("gps");
    l.setLatitude(35.68);
    l.setLongitude(139.76);
    l.setTime(1000);
    return l;
  }

  private void idle(long millis) {
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis));
  }

  @Test
  public void requestsUpdatesAndDeliversPositions() {
    Watch w = watch(0);
    w.start(updates);
    assertEquals(1, updates.requests);
    w.position(location());
    assertArrayEquals(new Object[] {WhereaboutsBridge.POSITION}, codes.toArray());
  }

  @Test
  public void registersAlsoWhileLocationServicesAreOff() {
    shadowOf(lm).setLocationEnabled(false);
    Watch w = watch(0);
    w.start(updates);
    // The Dart side reports the switch and calls update once it is on.
    assertEquals(1, updates.requests);
    assertEquals(0, codes.size());
    w.update(w.config());
    assertEquals(2, updates.requests);
  }

  @Test
  public void reportsALostSignalOnceUntilTheNextPosition() {
    Watch w = watch(0);
    w.start(updates);
    w.lostSignal();
    w.lostSignal();
    w.position(location());
    w.lostSignal();
    assertArrayEquals(
        new Object[] {Watch.SIGNAL_LOST, WhereaboutsBridge.POSITION, Watch.SIGNAL_LOST},
        codes.toArray());
  }

  @Test
  public void theSignalTimerReportsMissingPositions() {
    updates.signalTimer = true;
    Watch w = watch(0);
    w.start(updates);
    idle(Watch.SIGNAL_LOST_MILLIS + 6_000);
    assertArrayEquals(new Object[] {Watch.SIGNAL_LOST}, codes.toArray());
  }

  @Test
  public void noSignalTimerWithADistanceFilter() {
    updates.signalTimer = true;
    Watch w = watch(10);
    w.start(updates);
    idle(Watch.SIGNAL_LOST_MILLIS * 3);
    assertEquals(0, codes.size());
  }

  @Test
  public void pausesAndResumesForTheSystem() {
    updates.signalTimer = true;
    Watch w = watch(0);
    w.start(updates);
    w.pausedBySystem();
    w.pausedBySystem();
    w.lostSignal();
    idle(Watch.SIGNAL_LOST_MILLIS * 2);
    w.resumedBySystem();
    w.resumedBySystem();
    assertArrayEquals(new Object[] {Watch.PAUSED_BY_SYSTEM, Watch.RESUMED}, codes.toArray());
  }

  @Test
  public void updateRequestsAgainWithTheNewSettings() {
    Watch w = watch(0);
    w.start(updates);
    w.update(new Watch.Config(0, 50, 60_000, 1000, 0));
    assertEquals(1, updates.removals);
    assertEquals(2, updates.requests);
    assertEquals(50, updates.last.distanceFilter, 0);
    assertEquals(60_000, updates.last.intervalMillis);
  }

  @Test
  public void endsOnceAndStopsTheUpdates() {
    Watch w = watch(0);
    w.start(updates);
    w.end(WhereaboutsBridge.NO_PROVIDER, null);
    w.end(WhereaboutsBridge.ERROR, null);
    w.position(location());
    w.lostSignal();
    assertEquals(1, updates.removals);
    assertArrayEquals(new Object[] {WhereaboutsBridge.NO_PROVIDER}, codes.toArray());
  }

  @Test
  public void stopSendsNothingMore() {
    Watch w = watch(0);
    w.start(updates);
    w.stop();
    w.position(location());
    w.lostSignal();
    w.pausedBySystem();
    assertEquals(0, codes.size());
    assertEquals(1, updates.removals);
  }

  @Test
  public void endsWithoutPermission() {
    shadowOf(app).denyPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    Watch w = watch(0);
    w.start(updates);
    assertEquals(0, updates.requests);
    assertArrayEquals(new Object[] {WhereaboutsBridge.PERMISSION_MISSING}, codes.toArray());
  }
}
