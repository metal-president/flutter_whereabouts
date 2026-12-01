package com.t_tech_app.whereabouts_geocoding;

import android.content.Context;
import android.location.Address;
import android.location.Geocoder;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import java.io.IOException;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Geocoding with the platform {@link Geocoder}, called from Dart through JNIgen bindings.
 *
 * <p>Every call ends with exactly one callback, from any thread. API 33 and later use the
 * asynchronous {@code Geocoder} methods; earlier versions run the blocking ones on a worker thread,
 * never on the main thread. No location permission is needed.
 */
@Keep
public final class WhereaboutsGeocodingBridge {
  private WhereaboutsGeocodingBridge() {}

  /** Receives the result of {@link #reverse} or {@link #forward}. */
  @Keep
  public interface ResultListener {
    /**
     * @param json a JSON object: {@code code} (0 places, 1 no geocoder on this device, 4 timeout,
     *     5 other error), {@code places} for code 0 (see {@link Places#encode}) and an optional
     *     {@code message}.
     */
    void onResult(@NonNull String json);
  }

  /** Set by the plugin on the main thread; read from the threads of Dart isolates. */
  @Nullable static volatile Context context;

  private static final Handler MAIN = new Handler(Looper.getMainLooper());

  /**
   * Threads for the blocking geocoder before API 33: at most 4, so that requests stuck in a slow
   * geocoder do not pile up threads; idle ones end after a minute. A request that times out while
   * it waits for a thread is skipped.
   */
  private static final ThreadPoolExecutor WORKERS = workers();

  private static ThreadPoolExecutor workers() {
    ThreadPoolExecutor pool =
        new ThreadPoolExecutor(
            4,
            4,
            60,
            TimeUnit.SECONDS,
            new LinkedBlockingQueue<>(),
            task -> {
              Thread thread = new Thread(task, "whereabouts_geocoding");
              thread.setDaemon(true);
              return thread;
            });
    pool.allowCoreThreadTimeOut(true);
    return pool;
  }

  /** The requests that have not ended. */
  private static final Set<Request> PENDING = ConcurrentHashMap.newKeySet();

  /** Whether this device has a geocoder ({@link Geocoder#isPresent()}). */
  public static boolean isAvailable() {
    return Geocoder.isPresent();
  }

  /**
   * Finds the addresses at a coordinate.
   *
   * @param locale a BCP 47 language tag, or null for the device's language.
   * @param maxResults at most this many places are sent.
   * @param timeoutMillis when to give up with code 4.
   * @param engine the engine of the calling isolate ({@code PlatformDispatcher.engineId}), or -1.
   */
  public static void reverse(
      double latitude,
      double longitude,
      @Nullable String locale,
      int maxResults,
      long timeoutMillis,
      long engine,
      @NonNull ResultListener listener) {
    Request request = start(timeoutMillis, engine, listener);
    // Once the request exists, it ends with a callback: nothing is thrown to Dart.
    try {
      Geocoder geocoder = geocoder(locale, request);
      if (geocoder == null) return;
      int max = Math.max(maxResults, 1);
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        Async.reverse(geocoder, latitude, longitude, max, request);
      } else {
        WORKERS.execute(
            () -> request.run(() -> legacyReverse(geocoder, latitude, longitude, max)));
      }
    } catch (RuntimeException e) {
      request.finish(Places.error(Places.FAILED, String.valueOf(e.getMessage())));
    }
  }

  /**
   * Finds the places that match an address or a place name.
   *
   * @param locale a BCP 47 language tag, or null for the device's language.
   * @param maxResults at most this many places are sent.
   * @param timeoutMillis when to give up with code 4.
   * @param engine the engine of the calling isolate, or -1.
   */
  public static void forward(
      @NonNull String address,
      @Nullable String locale,
      int maxResults,
      long timeoutMillis,
      long engine,
      @NonNull ResultListener listener) {
    Request request = start(timeoutMillis, engine, listener);
    // Once the request exists, it ends with a callback: nothing is thrown to Dart.
    try {
      Geocoder geocoder = geocoder(locale, request);
      if (geocoder == null) return;
      int max = Math.max(maxResults, 1);
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        Async.forward(geocoder, address, max, request);
      } else {
        WORKERS.execute(() -> request.run(() -> legacyForward(geocoder, address, max)));
      }
    } catch (RuntimeException e) {
      request.finish(Places.error(Places.FAILED, String.valueOf(e.getMessage())));
    }
  }

  /** Creates a request that ends with code 4 after {@code timeoutMillis}. */
  static Request start(long timeoutMillis, long engine, @NonNull ResultListener listener) {
    Request request = new Request(engine, listener);
    PENDING.add(request);
    MAIN.postDelayed(request.timeout, Math.max(timeoutMillis, 0));
    return request;
  }

  /**
   * Ends the requests of {@code engine} without calling back: the Dart isolate that would receive
   * the results is gone (the engine went away, or a hot restart replaced the isolate). Requests of
   * other engines, and of an unknown engine (-1), go on. Dart calls it once per isolate, before
   * its first request.
   */
  public static void detach(long engine) {
    if (engine == -1) return;
    for (Request request : PENDING) {
      if (request.engine == engine) request.drop();
    }
  }

  /** The geocoder for {@code locale}, or null after ending {@code request} with an error. */
  @Nullable
  private static Geocoder geocoder(@Nullable String locale, @NonNull Request request) {
    Context c = context;
    if (c == null) {
      request.finish(
          Places.error(Places.FAILED, "The plugin is not attached to a Flutter engine."));
      return null;
    }
    if (!Geocoder.isPresent()) {
      request.finish(Places.error(Places.NO_GEOCODER, null));
      return null;
    }
    return factory.create(
        c, locale == null || locale.isEmpty() ? null : Locale.forLanguageTag(locale));
  }

  /** Creates the geocoder of a request; replaced by tests. */
  interface GeocoderFactory {
    @NonNull
    Geocoder create(@NonNull Context context, @Nullable Locale locale);
  }

  static GeocoderFactory factory =
      (c, locale) -> locale == null ? new Geocoder(c) : new Geocoder(c, locale);

  @SuppressWarnings("deprecation")
  @Nullable
  private static List<Address> legacyReverse(
      @NonNull Geocoder geocoder, double latitude, double longitude, int max) throws IOException {
    return geocoder.getFromLocation(latitude, longitude, max);
  }

  @SuppressWarnings("deprecation")
  @Nullable
  private static List<Address> legacyForward(
      @NonNull Geocoder geocoder, @NonNull String address, int max) throws IOException {
    return geocoder.getFromLocationName(address, max);
  }

  /** The asynchronous geocoder of API 33 and later. */
  @RequiresApi(Build.VERSION_CODES.TIRAMISU)
  static final class Async {
    private Async() {}

    static void reverse(
        @NonNull Geocoder geocoder,
        double latitude,
        double longitude,
        int max,
        @NonNull Request request) {
      try {
        geocoder.getFromLocation(latitude, longitude, max, listener(request));
      } catch (RuntimeException e) {
        request.finish(Places.error(Places.FAILED, String.valueOf(e.getMessage())));
      }
    }

    static void forward(
        @NonNull Geocoder geocoder, @NonNull String address, int max, @NonNull Request request) {
      try {
        geocoder.getFromLocationName(address, max, listener(request));
      } catch (RuntimeException e) {
        request.finish(Places.error(Places.FAILED, String.valueOf(e.getMessage())));
      }
    }

    private static Geocoder.GeocodeListener listener(@NonNull Request request) {
      return new Geocoder.GeocodeListener() {
        @Override
        public void onGeocode(@NonNull List<Address> addresses) {
          request.finish(Places.encode(addresses));
        }

        @Override
        public void onError(@Nullable String errorMessage) {
          request.finish(
              Places.error(
                  Places.FAILED, errorMessage == null ? "The geocoder failed." : errorMessage));
        }
      };
    }
  }

  /** The blocking part of a request before API 33. */
  interface Lookup {
    @Nullable
    List<Address> run() throws IOException;
  }

  /** A pending request: ends once, with a result or the timeout. */
  static final class Request {
    /** The engine of the calling isolate, or -1. */
    final long engine;

    private final ResultListener listener;
    private final AtomicBoolean done = new AtomicBoolean();

    /** Ends the request with code 4; removed from the main thread's queue once it ends. */
    final Runnable timeout = () -> finish(Places.error(Places.TIMEOUT, null));

    Request(long engine, @NonNull ResultListener listener) {
      this.engine = engine;
      this.listener = listener;
    }

    /** Runs {@code lookup} on this thread and ends with its result. */
    void run(@NonNull Lookup lookup) {
      if (done.get()) return;
      try {
        List<Address> addresses = lookup.run();
        finish(Places.encode(addresses));
      } catch (IOException | RuntimeException e) {
        finish(Places.error(Places.FAILED, String.valueOf(e.getMessage())));
      }
    }

    /** Sends {@code json}; later calls do nothing. */
    void finish(@NonNull String json) {
      if (end()) listener.onResult(json);
    }

    /** Ends without calling back; later calls do nothing. */
    void drop() {
      end();
    }

    /** Marks the request ended; false if it already was. */
    private boolean end() {
      if (!done.compareAndSet(false, true)) return false;
      MAIN.removeCallbacks(timeout);
      PENDING.remove(this);
      return true;
    }

    boolean isDone() {
      return done.get();
    }
  }
}
