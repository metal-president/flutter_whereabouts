package com.t_tech_app.whereabouts;

import androidx.annotation.NonNull;

/**
 * Turns "location available / unavailable" reports into {@link
 * Watch#lostSignal} for sources that send them (Google Play services). Used on
 * the main thread only.
 *
 * <p>"Unavailable" also comes briefly at the start and around changes, so:
 *
 * <ul>
 *   <li>after the first position, the signal is lost once "unavailable" has
 *       lasted {@code max(5 s, interval)};
 *   <li>before the first position after a (re)start, "unavailable" is
 *       ignored, but without any position for 30 s the signal is lost.
 * </ul>
 */
final class AvailabilitySignal {
  /** The shortest time "unavailable" must last after the first position. */
  static final long MIN_DELAY_MILLIS = 5_000;

  /** Without a first position for this long, the signal is lost. */
  static final long FIRST_POSITION_MILLIS = 30_000;

  private final Runnable lost;
  private long intervalMillis;
  private boolean hadPosition;

  private final Runnable debounced =
      new Runnable() {
        @Override
        public void run() {
          lost.run();
        }
      };

  private final Runnable noFirstPosition =
      new Runnable() {
        @Override
        public void run() {
          if (!hadPosition) lost.run();
        }
      };

  AvailabilitySignal(@NonNull Runnable lost) {
    this.lost = lost;
  }

  /** The updates (re)started with {@code intervalMillis}. */
  void started(long intervalMillis) {
    this.intervalMillis = intervalMillis;
    hadPosition = false;
    cancel();
    WhereaboutsBridge.MAIN.postDelayed(noFirstPosition, FIRST_POSITION_MILLIS);
  }

  void position() {
    hadPosition = true;
    cancel();
  }

  void available() {
    WhereaboutsBridge.MAIN.removeCallbacks(debounced);
  }

  void unavailable() {
    if (!hadPosition) return;
    WhereaboutsBridge.MAIN.removeCallbacks(debounced);
    WhereaboutsBridge.MAIN.postDelayed(debounced, Math.max(MIN_DELAY_MILLIS, intervalMillis));
  }

  /** Stops every pending report. */
  void cancel() {
    WhereaboutsBridge.MAIN.removeCallbacks(debounced);
    WhereaboutsBridge.MAIN.removeCallbacks(noFirstPosition);
  }
}
