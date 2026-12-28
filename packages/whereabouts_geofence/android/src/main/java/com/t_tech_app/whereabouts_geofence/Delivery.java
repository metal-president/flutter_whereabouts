package com.t_tech_app.whereabouts_geofence;

import android.content.Context;
import android.os.SystemClock;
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

  /**
   * How long after it came a broadcast may be kept open at most: Android
   * ends an app that keeps a background broadcast open for a minute.
   */
  static final long BROADCAST_MILLIS = 50_000;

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

  /**
   * A broadcast kept open ({@code goAsync}): ended once its events are
   * handled (or after {@link #HOLD_MILLIS}) and the work it started is done,
   * and at the latest {@link #BROADCAST_MILLIS} after it came.
   */
  static final class Hold {
    private final Runnable finish;
    private final long deadline;
    private final Runnable timeout = this::finishNow;
    private final Runnable release = this::end;
    /** Work started for the broadcast and not done yet. */
    private int working;
    private boolean endWanted;
    private boolean ended;

    private Hold(@NonNull Runnable finish) {
      this.finish = finish;
      deadline = SystemClock.uptimeMillis() + BROADCAST_MILLIS;
      live.add(this);
      WhereaboutsGeofenceBridge.MAIN.postAtTime(timeout, deadline);
    }

    /** Keeps the broadcast open for work started for it, until {@link #done}. */
    void keep() {
      if (!ended) working++;
    }

    /** Work started with {@link #keep} is done. */
    void done() {
      if (working > 0) working--;
      if (working == 0 && endWanted) finishNow();
    }

    /**
     * Ends the broadcast once the work started for it is done; later calls do
     * nothing.
     */
    void end() {
      if (ended) return;
      if (working > 0) {
        endWanted = true;
        return;
      }
      finishNow();
    }

    private void finishNow() {
      if (ended) return;
      ended = true;
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(timeout);
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(release);
      held.remove(this);
      live.remove(this);
      finish.run();
    }

    /** Ends the broadcast after {@code millis}, if before its deadline. */
    private void endIn(long millis) {
      if (ended) return;
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(release);
      long at = SystemClock.uptimeMillis() + millis;
      if (at < deadline) WhereaboutsGeofenceBridge.MAIN.postAtTime(release, at);
    }
  }

  /**
   * Starts keeping a broadcast open, when it comes: {@code finish} ends it
   * ({@code PendingResult.finish}).
   */
  @NonNull
  static Hold hold(@NonNull Runnable finish) {
    return new Hold(finish);
  }

  /** Every broadcast kept open. */
  private static final List<Hold> live = new ArrayList<>();

  /** The broadcasts kept open for their events. */
  private static final List<Hold> held = new ArrayList<>();
  private static boolean backgroundRunning;

  /**
   * The stored handler when the background isolate was started (0 once the
   * app stores one, or none), and the one that it did not find: in an update
   * of the app, it was renamed or moved.
   */
  private static long backgroundHandler;

  private static long missingHandler;

  private static final Runnable endBackground = Delivery::endBackground;

  /**
   * Keeps {@code events} and delivers them; {@code hold} is ended once they
   * are, after {@link #HOLD_MILLIS} at most.
   */
  static void record(
      @NonNull Context context, @NonNull List<JSONObject> events, @Nullable Hold hold) {
    new GeofenceStore(context).addEvents(events);
    if (hold != null && !hold.ended) {
      if (!held.contains(hold)) held.add(hold);
      hold.endIn(HOLD_MILLIS);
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

  /**
   * Stops sending events to the receiver {@code id}. From the background
   * isolate: it did not find the stored handler, so it is ended.
   */
  static void stopReceiving(@Nullable Context context, long id) {
    Receiver receiver = receivers.remove(id);
    if (receiver == null) return;
    inflight.values().removeIf(r -> r == id);
    if (receiver.headless) {
      // Not started for that handler again: the events wait for the app.
      missingHandler = backgroundHandler;
      // The broadcasts stay open if another isolate gets the events now.
      stopBackground();
    }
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

  /** The app stored a handler, or none. */
  static void handlerChanged() {
    backgroundHandler = 0;
    missingHandler = 0;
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
      boolean missing = missingHandler != 0 && missingHandler == store.handler();
      if (dispatcher != 0 && !missing && !backgroundRunning) {
        backgroundHandler = store.handler();
        beginBackground(context, dispatcher);
      }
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
    if (stopBackground()) release();
  }

  /** Returns whether it ran. */
  private static boolean stopBackground() {
    WhereaboutsGeofenceBridge.MAIN.removeCallbacks(endBackground);
    if (!backgroundRunning) return false;
    backgroundRunning = false;
    for (Iterator<Receiver> it = receivers.values().iterator(); it.hasNext(); ) {
      Receiver r = it.next();
      if (r.headless) {
        it.remove();
        inflight.values().removeIf(id -> id == r.id);
      }
    }
    background.stop();
    return true;
  }

  /** Lets the held broadcasts end. */
  private static void release() {
    for (Hold hold : new ArrayList<>(held)) hold.end();
  }

  /** Forgets all state. For tests. */
  static void reset() {
    receivers.clear();
    inflight.clear();
    for (Hold hold : new ArrayList<>(live)) {
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(hold.timeout);
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(hold.release);
    }
    live.clear();
    held.clear();
    backgroundRunning = false;
    backgroundHandler = 0;
    missingHandler = 0;
    background = new BackgroundEngine();
  }
}
