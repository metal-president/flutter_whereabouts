package com.t_tech_app.whereabouts;

import static org.junit.Assert.assertEquals;
import static org.robolectric.Shadows.shadowOf;

import android.os.Build;
import android.os.Looper;
import java.time.Duration;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.S)
public class AvailabilitySignalTest {
  private int lost;
  private final AvailabilitySignal signal = new AvailabilitySignal(() -> lost++);

  private static void idle(long millis) {
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis));
  }

  @Test
  public void ignoresUnavailableBeforeTheFirstPosition() {
    signal.started(5_000);
    signal.unavailable();
    idle(20_000);
    assertEquals(0, lost);
    signal.position();
    idle(60_000);
    assertEquals(0, lost);
  }

  @Test
  public void reportsAMissingFirstPositionAfter30Seconds() {
    signal.started(5_000);
    idle(AvailabilitySignal.FIRST_POSITION_MILLIS - 1_000);
    assertEquals(0, lost);
    idle(2_000);
    assertEquals(1, lost);
  }

  @Test
  public void afterAPositionUnavailableMustLast5Seconds() {
    signal.started(1_000);
    signal.position();
    signal.unavailable();
    idle(4_000);
    assertEquals(0, lost);
    idle(2_000);
    assertEquals(1, lost);
  }

  @Test
  public void availableAgainCancelsTheReport() {
    signal.started(1_000);
    signal.position();
    signal.unavailable();
    idle(3_000);
    signal.available();
    idle(10_000);
    assertEquals(0, lost);
  }

  @Test
  public void waitsAtLeastOneInterval() {
    signal.started(60_000);
    signal.position();
    signal.unavailable();
    idle(30_000);
    assertEquals(0, lost);
    idle(31_000);
    assertEquals(1, lost);
  }

  @Test
  public void aRestartWaitsForTheFirstPositionAgain() {
    signal.started(5_000);
    signal.position();
    signal.started(5_000);
    signal.unavailable();
    idle(20_000);
    assertEquals(0, lost);
  }

  @Test
  public void cancelStopsEveryReport() {
    signal.started(5_000);
    signal.cancel();
    idle(60_000);
    assertEquals(0, lost);
  }
}
