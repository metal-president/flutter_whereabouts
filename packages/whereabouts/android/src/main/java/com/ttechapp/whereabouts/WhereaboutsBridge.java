package com.ttechapp.whereabouts;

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
import java.util.HashSet;
import java.util.List;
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

  /** Receives the result of {@link #current} or {@link #lastKnown}. */
  @Keep
  public interface ResultListener {
    /**
     * @param code 0 position, 1 no permission, 2 location services off, 3 no
     *     position could be determined (timeout or no fix), 5 other error, 6 no
     *     position known ({@code lastKnown} only), 7 Google Play services
     *     unavailable, 8 no location provider.
     * @param values for code 0, the position (see {@link Positions#encode}).
     * @param text for code 0, the provider; for codes 5 and 7, a message.
     */
    void onResult(int code, @Nullable double[] values, @Nullable String text);
  }

  static final Handler MAIN = new Handler(Looper.getMainLooper());

  @Nullable static Context context;

  private static final Set<Request> pending = new HashSet<>();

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
   * Ends the pending requests of {@code engine}: it went away. The requests of
   * other engines go on; requests of an unknown engine (-1) are kept.
   */
  static void onEngineGone(long engine) {
    for (Request r : new ArrayList<>(pending)) {
      if (r.engine == engine) r.finish(ERROR, null, "The Flutter engine was detached.");
    }
  }
}
