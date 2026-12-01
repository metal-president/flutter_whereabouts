package com.t_tech_app.whereabouts;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.LocationManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Location services, called from Dart through JNIgen bindings.
 *
 * <p>Every call ends with exactly one callback, on the main thread. The work is
 * done by {@code LocationBackend}: Google Play services or the platform
 * {@code LocationManager}, picked at build time by the Gradle property {@code
 * whereabouts.useGms}.
 */
@Keep
public final class WhereaboutsBridge {
  private WhereaboutsBridge() {}

  /** Result codes of {@link ResultListener}. */
  static final int POSITION = 0;

  static final int PERMISSION_MISSING = 1;
  static final int SERVICE_DISABLED = 2;
  static final int NO_FIX = 3;
  static final int ERROR = 5;
  static final int NONE = 6;
  static final int PLAY_SERVICES_UNAVAILABLE = 7;
  static final int NO_PROVIDER = 8;

  /**
   * Receives the result of {@link #current} or {@link #lastKnown}, or the
   * events of a watch ({@link #startWatch}).
   */
  @Keep
  public interface ResultListener {
    /**
     * @param code 0 position, 1 no permission, 2 location services off, 3 no
     *     position could be determined (timeout or no fix), 5 other error, 6 no
     *     position known ({@code lastKnown} only), 7 Google Play services
     *     unavailable, 8 no location provider. Watch events: 21 paused by the
     *     system, 22 resumed, 23 signal lost ({@code values[0]} is the time of
     *     the last position, in milliseconds since 1970); codes 1, 5 and 8 end
     *     a watch.
     * @param values for code 0, the position (see {@link Positions#encode}).
     * @param text for code 0, the provider; for codes 5 and 7, a message.
     */
    void onResult(int code, @Nullable double[] values, @Nullable String text);
  }

  static final Handler MAIN = new Handler(Looper.getMainLooper());

  @Nullable static Context context;

  private static final Set<Request> pending = new HashSet<>();
  private static final Map<WatchKey, Watch> watches = new HashMap<>();

  /** Whether this build uses Google Play services. */
  public static boolean usesGms() {
    return LocationBackend.USES_GMS;
  }

  /**
   * Determines a fresh position.
   *
   * @param accuracy 0 lowest, 1 low, 2 balanced, 3 high, 4 best.
   * @param timeoutMillis when to give up with code 3.
   * @param maxAgeMillis how old a position the system may return instead of a
   *     new one; 0 for a new one.
   * @param engine the engine of the calling isolate ({@code
   *     PlatformDispatcher.engineId}), or -1.
   */
  public static void current(
      int accuracy,
      long timeoutMillis,
      long maxAgeMillis,
      long engine,
      @NonNull ResultListener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          Context c = context;
          if (!serviceEnabled(c)) {
            request.finish(SERVICE_DISABLED, null, null);
            return;
          }
          LocationBackend.current(
              c, accuracy, Math.max(timeoutMillis, 0), Math.max(maxAgeMillis, 0), request);
        });
  }

  /**
   * The last position the device knows.
   *
   * @param engine the engine of the calling isolate, or -1.
   */
  public static void lastKnown(long engine, @NonNull ResultListener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request != null) LocationBackend.lastKnown(context, request);
        });
  }

  /**
   * Starts position updates for watch {@code id} of {@code engine}: events go to
   * {@code listener} until {@link #stopWatch}, or until an event that ends the watch. Each
   * isolate numbers its own watches, so a watch is known by its engine and its id together.
   *
   * @param engine the engine of the calling isolate, or -1.
   * @param accuracy 0 lowest, 1 low, 2 balanced, 3 high, 4 best.
   * @param distanceFilter meters; 0 for every update.
   * @param minUpdateIntervalMillis negative for the system default.
   */
  public static void startWatch(
      long id,
      long engine,
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minUpdateIntervalMillis,
      long maxUpdateDelayMillis,
      @NonNull ResultListener listener) {
    Watch.Config config =
        new Watch.Config(
            accuracy, distanceFilter, intervalMillis, minUpdateIntervalMillis, maxUpdateDelayMillis);
    MAIN.post(
        () -> {
          Context c = context;
          if (c == null) {
            listener.onResult(ERROR, null, "The plugin is not attached to a Flutter engine.");
            return;
          }
          if (!hasPermission(c)) {
            listener.onResult(PERMISSION_MISSING, null, null);
            return;
          }
          Watch watch = new Watch(id, engine, c, config, listener);
          track(watch);
          watch.start();
        });
  }

  /** Applies new settings to watch {@code id} of {@code engine} without stopping it. */
  public static void updateWatch(
      long id,
      long engine,
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minUpdateIntervalMillis,
      long maxUpdateDelayMillis) {
    Watch.Config config =
        new Watch.Config(
            accuracy, distanceFilter, intervalMillis, minUpdateIntervalMillis, maxUpdateDelayMillis);
    MAIN.post(
        () -> {
          Watch watch = watches.get(new WatchKey(engine, id));
          if (watch != null) watch.update(config);
        });
  }

  /** Stops watch {@code id} of {@code engine}; no event follows. */
  public static void stopWatch(long id, long engine) {
    MAIN.post(
        () -> {
          Watch watch = watches.remove(new WatchKey(engine, id));
          if (watch != null) watch.stop();
        });
  }

  /** Registers {@code watch} so that {@link #stopWatch} and engine changes reach it. */
  static void track(@NonNull Watch watch) {
    // A watch with the same key that is still running (an isolate without an engine id reusing
    // an id) is replaced.
    Watch replaced = watches.put(WatchKey.of(watch), watch);
    if (replaced != null && replaced != watch) replaced.stop();
  }

  static void onWatchEnded(@NonNull Watch watch) {
    WatchKey key = WatchKey.of(watch);
    if (watches.get(key) == watch) watches.remove(key);
  }

  /** Checks the permission and creates the request; null if it already ended. */
  @Nullable
  static Request start(long engine, @NonNull ResultListener listener) {
    Request request = new Request(engine, listener);
    Context c = context;
    if (c == null) {
      request.finish(ERROR, null, "The plugin is not attached to a Flutter engine.");
      return null;
    }
    if (!hasPermission(c)) {
      request.finish(PERMISSION_MISSING, null, null);
      return null;
    }
    pending.add(request);
    return request;
  }

  static boolean hasPermission(@NonNull Context c) {
    return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            == PackageManager.PERMISSION_GRANTED
        || c.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
  }

  static boolean hasFinePermission(@NonNull Context c) {
    return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
        == PackageManager.PERMISSION_GRANTED;
  }

  /** Whether location services are on (the system location switch). */
  static boolean serviceEnabled(@Nullable Context c) {
    if (c == null) return false;
    LocationManager lm = (LocationManager) c.getSystemService(Context.LOCATION_SERVICE);
    if (lm == null) return false;
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return lm.isLocationEnabled();
    return lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
        || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER);
  }

  /** A pending {@link #current} or {@link #lastKnown}: ends once. */
  static final class Request {
    /** The engine of the calling isolate, or -1. */
    final long engine;

    private final ResultListener listener;
    private final List<Runnable> cleanups = new ArrayList<>();
    private boolean done;

    Request(long engine, @NonNull ResultListener listener) {
      this.engine = engine;
      this.listener = listener;
    }

    /** Runs {@code cleanup} when the request ends, whichever way. */
    void onEnd(@NonNull Runnable cleanup) {
      if (done) {
        cleanup.run();
      } else {
        cleanups.add(cleanup);
      }
    }

    /** Ends with {@code code} on the main thread; later calls do nothing. */
    void finish(int code, @Nullable double[] values, @Nullable String text) {
      if (Looper.myLooper() != Looper.getMainLooper()) {
        MAIN.post(() -> finish(code, values, text));
        return;
      }
      if (done) return;
      done = true;
      pending.remove(this);
      for (Runnable cleanup : cleanups) cleanup.run();
      cleanups.clear();
      listener.onResult(code, values, text);
    }

    boolean isDone() {
      return done;
    }
  }

  /**
   * Ends the requests of {@code engine} that an earlier Dart isolate of that engine left behind
   * (after a hot restart), without calling back. Dart calls it once per isolate, before its first
   * request.
   */
  public static void detach(long engine) {
    MAIN.post(() -> onEngineGone(engine));
  }

  // Called by WhereaboutsPlugin.

  /**
   * Ends the pending requests and stops the watches of {@code engine}: it went
   * away. Other engines' requests and watches go on; those of an unknown
   * engine (-1) are kept.
   */
  static void onEngineGone(long engine) {
    for (Request r : new ArrayList<>(pending)) {
      if (r.engine == engine) r.finish(ERROR, null, "The Flutter engine was detached.");
    }
    for (Watch w : new ArrayList<>(watches.values())) {
      if (w.engine == engine) {
        watches.remove(WatchKey.of(w));
        w.stop();
      }
    }
  }

  /** A watch: the engine of the isolate that started it (-1 when unknown) and its id there. */
  static final class WatchKey {
    final long engine;
    final long id;

    WatchKey(long engine, long id) {
      this.engine = engine;
      this.id = id;
    }

    static WatchKey of(@NonNull Watch watch) {
      return new WatchKey(watch.engine, watch.id);
    }

    @Override
    public boolean equals(Object o) {
      return o instanceof WatchKey && ((WatchKey) o).engine == engine && ((WatchKey) o).id == id;
    }

    @Override
    public int hashCode() {
      return 31 * Long.hashCode(engine) + Long.hashCode(id);
    }
  }
}
