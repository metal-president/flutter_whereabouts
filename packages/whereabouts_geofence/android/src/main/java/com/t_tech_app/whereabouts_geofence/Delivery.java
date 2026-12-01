package com.t_tech_app.whereabouts_geofence;

import android.content.BroadcastReceiver;
import android.content.Context;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.json.JSONObject;

/**
 * Hands the kept events to Dart. Main thread only.
 *
 * <p>Each event goes to one receiver: the most recent receiver of an app
 * isolate, else the background isolate. Without any receiver, the background
 * isolate is started when a handler is stored; otherwise the events wait for a
 * receiver. An event is kept until it is acknowledged; events sent to a
 * receiver that goes away are sent again.
 */
final class Delivery {
  private Delivery() {}

  /** How long a broadcast is kept open for the background isolate. */
  static final long HOLD_MILLIS = 25_000;

  /** How long the background isolate may run. */
  static final long BACKGROUND_MILLIS = 60_000;

  /** Starts and ends the background isolate; replaced in tests. */
  interface Background {
    boolean start(@NonNull Context context, long dispatcher);

    void stop();
  }

  static Background background = new BackgroundEngine();

  private static final class Receiver {
    final long id;
    final long engine;
    final boolean headless;
    final WhereaboutsGeofenceBridge.Listener listener;

    Receiver(long id, long engine, boolean headless, WhereaboutsGeofenceBridge.Listener listener) {
      this.id = id;
      this.engine = engine;
      this.headless = headless;
      this.listener = listener;
    }
  }

  /** In the order they started. */
  private static final LinkedHashMap<Long, Receiver> receivers = new LinkedHashMap<>();

  /** Events sent and not yet acknowledged: seq to receiver. */
  private static final Map<Long, Long> inflight = new HashMap<>();

  private static final List<BroadcastReceiver.PendingResult> held = new ArrayList<>();
  private static boolean backgroundRunning;

  private static final Runnable endBackground = Delivery::endBackground;
  private static final Runnable release = Delivery::release;

  /** Keeps {@code events} and delivers them; {@code result} is finished once they are. */
  static void record(
      @NonNull Context context,
      @NonNull List<JSONObject> events,
      @Nullable BroadcastReceiver.PendingResult result) {
    new GeofenceStore(context).addEvents(events);
    if (result != null) {
      held.add(result);
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(release);
      WhereaboutsGeofenceBridge.MAIN.postDelayed(release, HOLD_MILLIS);
    }
    deliver(context);
  }

  static void startReceiving(
      @Nullable Context context,
      long id,
      long engine,
      boolean headless,
      @NonNull WhereaboutsGeofenceBridge.Listener listener) {
    receivers.remove(id);
    receivers.put(id, new Receiver(id, engine, headless, listener));
    deliver(context);
  }

  static void stopReceiving(@Nullable Context context, long id) {
    if (receivers.remove(id) == null) return;
    inflight.values().removeIf(r -> r == id);
    deliver(context);
  }

  static void detach(@Nullable Context context, long engine) {
    boolean changed = false;
    for (Iterator<Receiver> it = receivers.values().iterator(); it.hasNext(); ) {
      Receiver r = it.next();
      if (r.engine == engine) {
        it.remove();
        inflight.values().removeIf(id -> id == r.id);
        changed = true;
      }
    }
    if (changed) deliver(context);
  }

  static void acknowledge(@Nullable Context context, long seq) {
    inflight.remove(seq);
    if (context == null) return;
    GeofenceStore store = new GeofenceStore(context);
    store.removeEvent(seq);
    if (store.events().isEmpty()) drained();
  }

  /** Sends the events not yet sent, or starts the background isolate. */
  static void deliver(@Nullable Context context) {
    if (context == null) return;
    GeofenceStore store = new GeofenceStore(context);
    List<JSONObject> events = store.events();
    if (events.isEmpty()) {
      drained();
      return;
    }
    Receiver target = null;
    for (Receiver r : receivers.values()) {
      if (target == null || !r.headless || target.headless) target = r;
    }
    if (target == null) {
      long dispatcher = store.dispatcher();
      if (dispatcher != 0 && !backgroundRunning) beginBackground(context, dispatcher);
      if (!backgroundRunning) release();
      return;
    }
    for (JSONObject event : events) {
      long seq = event.optLong("seq", -1);
      if (seq < 0 || inflight.containsKey(seq)) continue;
      inflight.put(seq, target.id);
      target.listener.onMessage(event.toString());
    }
  }

  private static void beginBackground(@NonNull Context context, long dispatcher) {
    boolean started;
    try {
      started = background.start(context, dispatcher);
    } catch (RuntimeException e) {
      started = false;
    }
    if (!started) return;
    backgroundRunning = true;
    WhereaboutsGeofenceBridge.MAIN.removeCallbacks(endBackground);
    WhereaboutsGeofenceBridge.MAIN.postDelayed(endBackground, BACKGROUND_MILLIS);
  }

  /** Every event is acknowledged. */
  private static void drained() {
    release();
    if (backgroundRunning) endBackground();
  }

  private static void endBackground() {
    WhereaboutsGeofenceBridge.MAIN.removeCallbacks(endBackground);
    if (!backgroundRunning) return;
    backgroundRunning = false;
    for (Iterator<Receiver> it = receivers.values().iterator(); it.hasNext(); ) {
      Receiver r = it.next();
      if (r.headless) {
        it.remove();
        inflight.values().removeIf(id -> id == r.id);
      }
    }
    background.stop();
    release();
  }

  /** Lets the held broadcasts end. */
  private static void release() {
    WhereaboutsGeofenceBridge.MAIN.removeCallbacks(release);
    for (BroadcastReceiver.PendingResult result : held) result.finish();
    held.clear();
  }

  /** Forgets all state. For tests. */
  static void reset() {
    receivers.clear();
    inflight.clear();
    held.clear();
    backgroundRunning = false;
    background = new BackgroundEngine();
  }
}
