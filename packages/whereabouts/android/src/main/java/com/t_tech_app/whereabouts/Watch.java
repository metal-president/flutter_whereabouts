package com.t_tech_app.whereabouts;

import android.content.Context;
import android.location.Location;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

/**
 * One {@code watch()}: position updates from a backend and the end of the
 * watch. Used on the main thread only.
 *
 * <p>Location services turned off or on are followed on the Dart side, which
 * registers the updates again ({@link #update}) once they are back on.
 */
final class Watch {
  /** Watch event codes of {@link WhereaboutsBridge.ResultListener}. */
  static final int PAUSED_BY_SYSTEM = 21;

  static final int RESUMED = 22;
  static final int SIGNAL_LOST = 23;

  /** How often the signal timer looks at the time of the last position. */
  private static final long CHECK_MILLIS = 5_000;

  /** Without a position for this long (at least), the signal is lost. */
  static final long SIGNAL_LOST_MILLIS = 30_000;

  /** Where the updates come from: Play services or the platform. */
  interface Updates {
    /** Starts or restarts the updates with {@code config}. */
    void request(@NonNull Config config);

    /** Stops the updates. */
    void remove();

    /**
     * Whether the watch needs the signal timer: the source cannot tell when
     * positions stop coming.
     */
    boolean needsSignalTimer();
  }

  /** The settings of a watch. */
  static final class Config {
    final int accuracy;
    final double distanceFilter;
    final long intervalMillis;

    /** Negative for the system default. */
    final long minUpdateIntervalMillis;

    final long maxUpdateDelayMillis;

    Config(
        int accuracy,
        double distanceFilter,
        long intervalMillis,
        long minUpdateIntervalMillis,
        long maxUpdateDelayMillis) {
      this.accuracy = accuracy;
      this.distanceFilter = Math.max(distanceFilter, 0);
      this.intervalMillis = Math.max(intervalMillis, 1);
      this.minUpdateIntervalMillis = minUpdateIntervalMillis;
      this.maxUpdateDelayMillis = Math.max(maxUpdateDelayMillis, 0);
    }
  }

  final long id;

  /** The engine of the calling isolate, or -1. */
  final long engine;

  final Context context;
  private final WhereaboutsBridge.ResultListener listener;
  private Config config;
  @Nullable private Updates updates;
  private boolean ended;
  private boolean requested;
  private boolean signalLost;
  private boolean paused;

  /** When the last position came, for the signal timer (monotonic). */
  private long lastPositionElapsed = SystemClock.elapsedRealtime();

  /** The time of the last position, for {@link #SIGNAL_LOST} (wall clock). */
  private long lastPositionMillis = System.currentTimeMillis();

  private final Runnable signalCheck =
      new Runnable() {
        @Override
        public void run() {
          checkSignal();
          WhereaboutsBridge.MAIN.postDelayed(this, CHECK_MILLIS);
        }
      };

  Watch(
      long id,
      long engine,
      @NonNull Context context,
      @NonNull Config config,
      @NonNull WhereaboutsBridge.ResultListener listener) {
    this.id = id;
    this.engine = engine;
    this.context = context;
    this.config = config;
    this.listener = listener;
  }

  /** Picks the backend and starts. */
  void start() {
    start(LocationBackend.watchUpdates(context, this));
  }

  /** Starts with {@code source}; null if the watch already ended. */
  void start(@Nullable Updates source) {
    updates = source;
    if (ended || updates == null) return;
    // Registered also while location services are off.
    requestUpdates();
  }

  /** Applies new settings without ending the watch. */
  void update(@NonNull Config config) {
    this.config = config;
    if (ended) return;
    removeUpdates();
    requestUpdates();
  }

  /** Ends the watch without a callback. */
  void stop() {
    if (ended) return;
    ended = true;
    removeUpdates();
  }

  /** Sends an event that ends the watch, then stops. */
  void end(int code, @Nullable String text) {
    if (ended) return;
    stop();
    WhereaboutsBridge.onWatchEnded(this);
    listener.onResult(code, null, text);
  }

  // Calls from the backends.

  void position(@NonNull Location location) {
    if (ended) return;
    lastPositionElapsed = SystemClock.elapsedRealtime();
    lastPositionMillis = location.getTime();
    signalLost = false;
    listener.onResult(
        WhereaboutsBridge.POSITION, Positions.encode(location), location.getProvider());
  }

  /** The backend cannot determine a position right now. */
  void lostSignal() {
    if (ended || signalLost || paused) return;
    signalLost = true;
    emit(SIGNAL_LOST, new double[] {lastPositionMillis});
  }

  /** The system stopped the updates for a while (code 21). */
  void pausedBySystem() {
    if (ended || paused) return;
    paused = true;
    WhereaboutsBridge.MAIN.removeCallbacks(signalCheck);
    emit(PAUSED_BY_SYSTEM, null);
  }

  /** The updates run again after {@link #pausedBySystem} (code 22). */
  void resumedBySystem() {
    if (ended || !paused) return;
    paused = false;
    lastPositionElapsed = SystemClock.elapsedRealtime();
    signalLost = false;
    emit(RESUMED, null);
    startSignalTimer();
  }

  Config config() {
    return config;
  }

  private void requestUpdates() {
    Updates u = updates;
    if (u == null || ended) return;
    if (!WhereaboutsBridge.hasPermission(context)) {
      end(WhereaboutsBridge.PERMISSION_MISSING, null);
      return;
    }
    lastPositionElapsed = SystemClock.elapsedRealtime();
    signalLost = false;
    requested = true;
    try {
      u.request(config);
    } catch (SecurityException e) {
      end(WhereaboutsBridge.PERMISSION_MISSING, null);
      return;
    } catch (RuntimeException e) {
      end(WhereaboutsBridge.ERROR, e.toString());
      return;
    }
    startSignalTimer();
  }

  private void startSignalTimer() {
    WhereaboutsBridge.MAIN.removeCallbacks(signalCheck);
    Updates u = updates;
    // With a distance filter, no positions while the device does not move is
    // expected, so only an unfiltered watch uses the timer.
    if (!ended && u != null && u.needsSignalTimer() && config.distanceFilter <= 0) {
      WhereaboutsBridge.MAIN.postDelayed(signalCheck, CHECK_MILLIS);
    }
  }

  private void removeUpdates() {
    WhereaboutsBridge.MAIN.removeCallbacks(signalCheck);
    Updates u = updates;
    if (u != null && requested) {
      requested = false;
      try {
        u.remove();
      } catch (RuntimeException ignored) {
        // Already gone.
      }
    }
  }

  private void checkSignal() {
    long limit = Math.max(SIGNAL_LOST_MILLIS, 3 * config.intervalMillis);
    if (SystemClock.elapsedRealtime() - lastPositionElapsed >= limit) lostSignal();
  }

  private void emit(int code, @Nullable double[] values) {
    if (!ended) listener.onResult(code, values, null);
  }
}
