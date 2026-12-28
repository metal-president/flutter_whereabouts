package com.t_tech_app.whereabouts_geofence;

import android.Manifest;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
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
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Geofencing, called from Dart through JNIgen bindings.
 *
 * <p>Every request ends with exactly one message to its listener, on the main
 * thread, at the latest after 10 seconds: a JSON object with {@code code} (0
 * ok, 1 permission missing, 2 unavailable, 3 limit, 4 timeout, 5 failed) and,
 * depending on it, {@code missing}, {@code reason}, {@code limit} or {@code
 * message}. The work is done by {@code GeofenceBackend}: Google Play services,
 * or nothing when the app is built with {@code whereabouts.useGms=false}.
 * Permissions are only checked, never requested.
 */
@Keep
public final class WhereaboutsGeofenceBridge {
  private WhereaboutsGeofenceBridge() {}

  static final int OK = 0;
  static final int PERMISSION_MISSING = 1;
  static final int UNAVAILABLE = 2;
  static final int LIMIT = 3;
  static final int TIMEOUT = 4;
  static final int FAILED = 5;

  /**
   * How many geofences the package keeps. More than the system allows are
   * rotated (see {@link Rotation}).
   */
  static final int MAX_GEOFENCES = 1000;

  /** How long a request waits for Google Play services. */
  static final long TIMEOUT_MILLIS = 10_000;

  /** Receives a request result or an event, as JSON. */
  @Keep
  public interface Listener {
    void onMessage(@NonNull String json);
  }

  static final Handler MAIN = new Handler(Looper.getMainLooper());

  @Nullable static Context context;

  private static final Set<Request> pending = new HashSet<>();

  /** Called with the application context before any other call. */
  static void init(@NonNull Context c) {
    if (context != null) return;
    context = c.getApplicationContext();
    // Sent by the system only, so it needs no exported flag.
    context.registerReceiver(
        new BroadcastReceiver() {
          @Override
          public void onReceive(Context receiverContext, Intent intent) {
            GeofenceBackend.locationChanged();
          }
        },
        new IntentFilter(LocationManager.PROVIDERS_CHANGED_ACTION));
  }

  /**
   * What geofencing can do: {@code capabilities} with {@code unavailableReason},
   * {@code maxGeofences}, {@code maxRadius}, {@code supportsDwell} and {@code
   * requiresBackgroundPermission}.
   *
   * @param engine the engine of the calling isolate ({@code
   *     PlatformDispatcher.engineId}), or -1.
   */
  public static void capabilities(long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          try {
            JSONObject c = new JSONObject();
            String reason = unavailableReason(context);
            c.put("unavailableReason", reason == null ? JSONObject.NULL : reason);
            c.put("maxGeofences", MAX_GEOFENCES);
            c.put("systemLimit", GeofenceBackend.SYSTEM_LIMIT);
            c.put("maxRadius", JSONObject.NULL);
            c.put("supportsDwell", true);
            c.put("requiresBackgroundPermission", Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q);
            request.finish(OK, new JSONObject().put("capabilities", c));
          } catch (JSONException e) {
            request.finish(FAILED, message(e.toString()));
          }
        });
  }

  /**
   * Registers the geofences of the JSON array {@code json} ({@code id}, {@code
   * latitude}, {@code longitude}, {@code radius}, {@code enter}, {@code exit},
   * {@code initialTrigger}, {@code dwellMillis}), replacing those with the same
   * ids. All or none.
   */
  public static void add(@NonNull String json, long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          List<GeofenceSpec> specs = new ArrayList<>();
          try {
            JSONArray array = new JSONArray(json);
            for (int i = 0; i < array.length(); i++) {
              GeofenceSpec spec = GeofenceSpec.parse(array.getJSONObject(i));
              if (spec == null) throw new JSONException("invalid geofence");
              specs.add(spec);
            }
          } catch (JSONException e) {
            request.finish(FAILED, message("Invalid geofences."));
            return;
          }
          Context c = context;
          String reason = unavailableReason(c);
          if (reason != null) {
            request.finish(UNAVAILABLE, unavailable(reason));
            return;
          }
          String missing = missingPermission(c);
          if (missing != null) {
            request.finish(PERMISSION_MISSING, permission(missing));
            return;
          }
          Set<String> ids = new HashSet<>(new GeofenceStore(c).geofences().keySet());
          for (GeofenceSpec spec : specs) ids.add(spec.id);
          if (ids.size() > MAX_GEOFENCES) {
            request.finish(LIMIT, limit());
            return;
          }
          GeofenceBackend.add(c, specs, request);
        });
  }

  /** Removes the geofences whose ids are in the JSON array {@code json}. */
  public static void remove(@NonNull String json, long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          List<String> ids = new ArrayList<>();
          try {
            JSONArray array = new JSONArray(json);
            for (int i = 0; i < array.length(); i++) ids.add(array.getString(i));
          } catch (JSONException e) {
            request.finish(FAILED, message("Invalid ids."));
            return;
          }
          GeofenceBackend.remove(context, ids, request);
        });
  }

  /** Removes every geofence of this package. */
  public static void removeAll(long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          GeofenceBackend.removeAll(context, request);
        });
  }

  /** The registered geofences: {@code geofences}, in the format of {@link #add}. */
  public static void registered(long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          try {
            JSONArray array = new JSONArray();
            for (GeofenceSpec spec : new GeofenceStore(context).geofences().values()) {
              array.put(spec.toJson());
            }
            request.finish(OK, new JSONObject().put("geofences", array));
          } catch (JSONException e) {
            request.finish(FAILED, message(e.toString()));
          }
        });
  }

  /**
   * Sets the rotation mode ({@code nearest}, {@code newest} or {@code none})
   * and chooses the monitored geofences again. {@code none} with more
   * geofences than the system allows fails with code 3, and the mode stays.
   */
  public static void setRotation(@NonNull String mode, long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          if (!Rotation.isMode(mode)) {
            request.finish(FAILED, message("Invalid rotation mode."));
            return;
          }
          GeofenceBackend.setRotation(context, mode, request);
        });
  }

  /** The rotation mode: {@code rotation}. */
  public static void rotation(long engine, @NonNull Listener listener) {
    MAIN.post(
        () -> {
          Request request = start(engine, listener);
          if (request == null) return;
          request.finish(
              OK, put(new JSONObject(), "rotation", new GeofenceStore(context).rotation()));
        });
  }

  /**
   * Sends events to {@code listener} until {@link #stopReceiving} or {@link
   * #detach}. Each message is an event: {@code seq}, {@code id}, {@code
   * transition} ({@code enter}, {@code exit} or {@code dwell}), {@code
   * timestamp} (milliseconds since 1970) and an optional {@code location}
   * ({@code latitude}, {@code longitude}, {@code accuracy}, {@code timestamp}).
   *
   * @param receiver a number the caller chose for this receiver.
   * @param engine the engine of the calling isolate, or -1.
   * @param headless whether the caller is the background isolate.
   */
  public static void startReceiving(
      long receiver, long engine, boolean headless, @NonNull Listener listener) {
    MAIN.post(() -> Delivery.startReceiving(context, receiver, engine, headless, listener));
  }

  /** Stops sending events to {@code receiver}; its unacknowledged events go elsewhere. */
  public static void stopReceiving(long receiver) {
    MAIN.post(() -> Delivery.stopReceiving(context, receiver));
  }

  /** Forgets the event {@code seq}: Dart has handled it. */
  public static void acknowledge(long seq) {
    MAIN.post(() -> Delivery.acknowledge(context, seq));
  }

  /** Stores the callback handles of the Dart dispatcher and handler; 0 and 0 clear them. */
  public static void storeHandles(long dispatcher, long handler) {
    Context c = context;
    if (c == null) return;
    // Before this returns: handlerHandle reads it from the same isolate.
    new GeofenceStore(c).putHandles(dispatcher, handler);
    // No delivery here: the isolate that set the handler starts receiving
    // right after, and the events go to it.
    MAIN.post(Delivery::handlerChanged);
  }

  /** The stored handler's callback handle, or 0. */
  public static long handlerHandle() {
    Context c = context;
    return c == null ? 0 : new GeofenceStore(c).handler();
  }

  /**
   * Drops the requests and receivers of {@code engine}: the isolate behind them
   * is gone. Their events go to another receiver.
   */
  public static void detach(long engine) {
    if (Looper.myLooper() == Looper.getMainLooper()) {
      onEngineGone(engine);
    } else {
      MAIN.post(() -> onEngineGone(engine));
    }
  }

  static void onEngineGone(long engine) {
    if (engine == -1) return;
    for (Request request : new ArrayList<>(pending)) {
      if (request.engine == engine) request.drop();
    }
    Delivery.detach(context, engine);
  }

  /** Why geofences cannot be added, or null. */
  @Nullable
  static String unavailableReason(@Nullable Context c) {
    if (c == null) return "notSupportedByDevice";
    String reason = GeofenceBackend.unavailableReason(c);
    if (reason != null) return reason;
    return serviceEnabled(c) ? null : "serviceDisabled";
  }

  /** {@code always}, {@code precise} or null. */
  @Nullable
  static String missingPermission(@NonNull Context c) {
    boolean fine = granted(c, Manifest.permission.ACCESS_FINE_LOCATION);
    boolean coarse = granted(c, Manifest.permission.ACCESS_COARSE_LOCATION);
    if (!fine && coarse) return "precise";
    if (!fine) return "always";
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        && !granted(c, Manifest.permission.ACCESS_BACKGROUND_LOCATION)) {
      return "always";
    }
    return null;
  }

  private static boolean granted(@NonNull Context c, @NonNull String permission) {
    return c.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
  }

  /**
   * Whether geofencing can work: location is on and, where the network provider
   * exists, it is on too. Google Play services needs it for geofencing; it is
   * off with Google Location Accuracy off, or below P in "device only" mode.
   */
  static boolean serviceEnabled(@NonNull Context c) {
    LocationManager lm = (LocationManager) c.getSystemService(Context.LOCATION_SERVICE);
    if (lm == null) return false;
    boolean on =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
            ? lm.isLocationEnabled()
            : lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
                || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER);
    return on
        && (!lm.getAllProviders().contains(LocationManager.NETWORK_PROVIDER)
            || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER));
  }

  @NonNull
  static JSONObject message(@NonNull String text) {
    return put(new JSONObject(), "message", text);
  }

  @NonNull
  static JSONObject unavailable(@NonNull String reason) {
    String text =
        switch (reason) {
          case "playServicesUnavailable" ->
              GeofenceBackend.USES_GMS
                  ? "Google Play services is unavailable."
                  : "The app was built without Google Play services.";
          case "serviceDisabled" -> "Location services are off.";
          default -> "This device cannot monitor geofences.";
        };
    return put(message(text), "reason", reason);
  }

  @NonNull
  static JSONObject permission(@NonNull String missing) {
    String text =
        missing.equals("precise")
            ? "Geofencing needs ACCESS_FINE_LOCATION."
            : Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                ? "Geofencing needs ACCESS_FINE_LOCATION and ACCESS_BACKGROUND_LOCATION."
                : "Geofencing needs ACCESS_FINE_LOCATION.";
    return put(message(text), "missing", missing);
  }

  @NonNull
  static JSONObject limit() {
    return put(new JSONObject(), "limit", MAX_GEOFENCES);
  }

  @NonNull
  static JSONObject put(@NonNull JSONObject o, @NonNull String key, @NonNull Object value) {
    try {
      o.put(key, value);
    } catch (JSONException ignored) {
      // Only thrown for invalid numbers.
    }
    return o;
  }

  @Nullable
  private static Request start(long engine, @NonNull Listener listener) {
    Request request = new Request(engine, listener);
    if (context == null) {
      request.finish(UNAVAILABLE, unavailable("notSupportedByDevice"));
      return null;
    }
    pending.add(request);
    MAIN.postDelayed(request.timeout, TIMEOUT_MILLIS);
    return request;
  }

  /** The result of a backend call. */
  interface Result {
    void finish(int code, @NonNull JSONObject fields);
  }

  /** A pending request: answers once. */
  static final class Request implements Result {
    final long engine;
    private final Listener listener;
    final Runnable timeout = () -> finish(TIMEOUT, new JSONObject());
    private boolean done;

    Request(long engine, @NonNull Listener listener) {
      this.engine = engine;
      this.listener = listener;
    }

    @Override
    public void finish(int code, @NonNull JSONObject fields) {
      if (done) return;
      done = true;
      pending.remove(this);
      MAIN.removeCallbacks(timeout);
      listener.onMessage(put(fields, "code", code).toString());
    }

    /**
     * Starts the time limit again: when the request's turn comes, after it
     * waited for the one before it.
     */
    void restartTimeout() {
      if (done) return;
      MAIN.removeCallbacks(timeout);
      MAIN.postDelayed(timeout, TIMEOUT_MILLIS);
    }

    /** Ends without an answer: the isolate is gone. */
    void drop() {
      done = true;
      pending.remove(this);
      MAIN.removeCallbacks(timeout);
    }
  }
}
