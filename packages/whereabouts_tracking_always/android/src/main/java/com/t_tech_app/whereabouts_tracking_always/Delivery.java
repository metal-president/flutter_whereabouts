package com.t_tech_app.whereabouts_tracking_always;

import android.content.Context;
import android.location.Location;
import android.os.Build;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Sends the positions of the tracking after the app has ended to a Dart
 * receiver: an app isolate with a handler if there is one, else the
 * background isolate, which is started for them. Positions wait until
 * acknowledged (at most {@link #LIMIT}, the oldest are dropped first): in
 * memory, and with persist also in a file of the app's no-backup files, so that
 * they reach the handler after the app has ended again. Main thread only.
 */
final class Delivery {
  private Delivery() {}

  /** Starts and stops the background isolate. */
  interface Background {
    boolean start(@NonNull Context context, long dispatcher);

    void stop();
  }

  static final int LIMIT = 1000;

  static Background background = new BackgroundEngine();

  private static final String TAG = "whereabouts_tracking_always";
  private static final String FILE = "whereabouts_tracking_always_pending.json";

  private static final class Event {
    final long seq;

    /** What a receiver gets: {@link #fields} with the seq. */
    String json;

    /**
     * The position without its seq, as kept in the file, with "attempts" once
     * the handler has failed for it.
     */
    final JSONObject fields;

    /**
     * Whether it was read from the device, or came while {@link #persist} was
     * set: it stays on the device until handled, whatever persist says now.
     */
    final boolean kept;

    Event(long seq, JSONObject fields, boolean kept) throws JSONException {
      this.seq = seq;
      this.fields = fields;
      this.kept = kept;
      json = json();
    }

    void setAttempts(int attempts) throws JSONException {
      fields.put("attempts", attempts);
      json = json();
    }

    /** With "attempts" if it is kept: Dart tries those again. */
    private String json() throws JSONException {
      JSONObject event = new JSONObject(fields.toString()).put("seq", seq);
      if (kept) {
        event.put("attempts", fields.optInt("attempts"));
      } else {
        event.remove("attempts");
      }
      return event.toString();
    }
  }

  private static final class Receiver {
    final long id;
    final long engine;
    final boolean headless;
    final WhereaboutsTrackingAlwaysBridge.EventListener listener;

    Receiver(
        long id, long engine, boolean headless, WhereaboutsTrackingAlwaysBridge.EventListener listener) {
      this.id = id;
      this.engine = engine;
      this.headless = headless;
      this.listener = listener;
    }
  }

  private static final ArrayDeque<Event> queue = new ArrayDeque<>();
  private static final List<Receiver> receivers = new ArrayList<>();
  private static long nextSeq = 1;
  @Nullable private static Long current;
  private static boolean engineStarted;
  private static boolean tracking;

  /** Whether the app asked to keep the waiting positions on the device. */
  private static boolean persist;

  private static boolean loaded;
  private static boolean saveScheduled;

  /**
   * The events sent to the current receiver and not acknowledged yet; the
   * receiver acknowledges each one, also those it drops (or it goes away).
   */
  private static final Set<Long> inFlight = new HashSet<>();

  @Nullable private static Context context;

  /**
   * The stored handler that the background isolate did not find: the isolate
   * is not started for it again in this process.
   */
  private static long missingHandler;

  /** Writes the file away from the main thread. */
  private static final ExecutorService WRITER = Executors.newSingleThreadExecutor();

  static void enqueue(@NonNull Context c, @NonNull Location location) {
    enqueue(c, location, null);
  }

  /**
   * Queues {@code location}, with the position filter that Dart applies to it
   * ({@link TrackingConfig#filterJson}), if any, and the time it arrived, from
   * which the filter measures its age however long it waits. A location
   * without an accuracy, or with coordinates or an accuracy that are not
   * finite numbers, is not valid and is dropped, as for a watch.
   */
  static void enqueue(
      @NonNull Context c, @NonNull Location location, @Nullable JSONObject filter) {
    if (!location.hasAccuracy()
        || !isFinite(location.getLatitude())
        || !isFinite(location.getLongitude())
        || !isFinite(location.getAccuracy())) {
      return;
    }
    JSONObject fields = fields(location);
    if (filter != null) {
      try {
        fields.put("filter", filter).put("received", System.currentTimeMillis());
      } catch (JSONException e) {
        throw new IllegalStateException(e);
      }
    }
    enqueue(c, fields);
  }

  /** Queues that location services were turned on or off. */
  static void enqueueServiceChange(@NonNull Context c, boolean enabled) {
    try {
      enqueue(c, new JSONObject().put("type", enabled ? "serviceEnabled" : "serviceDisabled"));
    } catch (JSONException e) {
      throw new IllegalStateException(e);
    }
  }

  private static void enqueue(Context c, JSONObject fields) {
    context = c.getApplicationContext();
    tracking = true;
    Event event = event(fields, persist);
    if (event != null) queue.add(event);
    trim();
    scheduleSave();
    flush();
  }

  @Nullable
  private static Event event(JSONObject fields, boolean kept) {
    long seq = nextSeq++;
    try {
      return new Event(seq, fields, kept);
    } catch (JSONException e) {
      return null;
    }
  }

  private static void trim() {
    // The oldest go; one sent and not acknowledged yet is not waited for.
    while (queue.size() > LIMIT) inFlight.remove(queue.removeFirst().seq);
  }

  /**
   * Queues the positions kept on the device, once per process, and keeps the
   * waiting ones there from now on if {@code keep}. They go to a receiver if one
   * is there, else once one is or the tracking sends the next position; a
   * launch does not start the background isolate by itself, so that the app
   * isolate can take them. A file that cannot be read is left alone and read
   * again later; one whose content is broken never can be, and is removed.
   */
  static void loadPending(@NonNull Context c, boolean keep) {
    context = c.getApplicationContext();
    persist = keep;
    if (loaded) return;
    File file = file(c);
    // Left by a process that ended while it wrote.
    WRITER.execute(() -> temp(file).delete());
    if (!file.exists()) {
      loaded = true;
      return;
    }
    // Only the type of an exception is logged: the message of a JSONException
    // contains the text it could not parse, with the positions.
    String text;
    try {
      text = read(file);
    } catch (IOException e) {
      Log.w(
          TAG,
          "Could not read the positions kept on the device: " + e.getClass().getSimpleName() + ".");
      return;
    }
    loaded = true;
    // All or none, so that no position is queued from a broken file.
    List<JSONObject> saved = new ArrayList<>();
    try {
      JSONArray array = new JSONArray(text);
      for (int i = 0; i < array.length(); i++) saved.add(array.getJSONObject(i));
    } catch (JSONException e) {
      Log.w(
          TAG,
          "Removed the positions kept on the device, which were broken: "
              + e.getClass().getSimpleName()
              + ".");
      WRITER.execute(() -> delete(file));
      return;
    }
    // Before those that came until the file could be read, which are newer.
    for (int i = saved.size() - 1; i >= 0; i--) {
      Event event = event(saved.get(i), true);
      if (event != null) queue.addFirst(event);
    }
    trim();
    if (!receivers.isEmpty()) flush();
  }

  /** Forgets the waiting positions, also those on the device. */
  static void clear(@NonNull Context c) {
    // The receiver does not try the events it has again; it acknowledges them
    // still.
    if (!inFlight.isEmpty()) {
      for (Receiver r : receivers) {
        if (current != null && r.id == current) {
          r.listener.onEvent("{\"type\":\"stopped\",\"seq\":" + (nextSeq - 1) + "}");
        }
      }
    }
    queue.clear();
    loaded = true;
    File file = file(c);
    WRITER.execute(() -> delete(file));
    stopIfDone();
  }

  private static String read(File file) throws IOException {
    try (FileInputStream in = new FileInputStream(file)) {
      ByteArrayOutputStream bytes = new ByteArrayOutputStream();
      byte[] buffer = new byte[8192];
      for (int n; (n = in.read(buffer)) != -1; ) bytes.write(buffer, 0, n);
      return new String(bytes.toByteArray(), StandardCharsets.UTF_8);
    }
  }

  private static File file(Context c) {
    return new File(c.getNoBackupFilesDir(), FILE);
  }

  /** The file that {@link #write} writes before it takes the place of {@code file}. */
  private static File temp(File file) {
    return new File(file.getPath() + ".tmp");
  }

  private static void delete(File file) {
    file.delete();
    temp(file).delete();
  }

  /** Saves the waiting positions within a second, at most once a second. */
  private static void scheduleSave() {
    if (saveScheduled) return;
    saveScheduled = true;
    WhereaboutsTrackingAlwaysBridge.MAIN.postDelayed(
        () -> {
          saveScheduled = false;
          save();
        },
        1000);
  }

  private static void save() {
    Context c = context;
    if (c == null) return;
    // Never written over before it was read: it may hold positions still.
    if (!loaded) loadPending(c, persist);
    if (!loaded) return;
    File file = file(c);
    JSONArray saved = new JSONArray();
    for (Event event : queue) {
      if (persist || event.kept) saved.put(event.fields);
    }
    if (saved.length() == 0) {
      // Nothing to keep, or not asked to: no file.
      WRITER.execute(() -> delete(file));
      return;
    }
    String text = saved.toString();
    WRITER.execute(() -> write(file, text));
  }

  private static void write(File file, String text) {
    File temp = temp(file);
    try (FileOutputStream out = new FileOutputStream(temp)) {
      out.write(text.getBytes(StandardCharsets.UTF_8));
    } catch (IOException e) {
      Log.w(TAG, "Could not keep the positions on the device.", e);
      temp.delete();
      return;
    }
    if (!temp.renameTo(file)) {
      Log.w(TAG, "Could not keep the positions on the device.");
      temp.delete();
    }
  }

  static void addReceiver(
      long id, long engine, boolean headless, WhereaboutsTrackingAlwaysBridge.EventListener listener) {
    // The background isolate was stopped before its registration came: its
    // engine is gone.
    if (headless && !engineStarted) return;
    // Not removeReceiver: with no receiver left for a moment, it would start
    // the background isolate.
    receivers.removeIf(r -> r.id == id);
    if (current != null && current == id) receiverGone();
    receivers.add(new Receiver(id, engine, headless, listener));
    flush();
    stopIfDone();
  }

  static void removeReceiver(long id) {
    receivers.removeIf(r -> r.id == id);
    if (current != null && current == id) receiverGone();
    flush();
    stopIfDone();
  }

  static void removeReceivers(long engine) {
    receivers.removeIf(r -> r.engine == engine);
    if (current != null && receivers.stream().noneMatch(r -> r.id == current)) receiverGone();
    flush();
    stopIfDone();
  }

  /** The current receiver is gone: its events go to the next one. */
  private static void receiverGone() {
    current = null;
    inFlight.clear();
  }

  static void acknowledge(long seq) {
    inFlight.remove(seq);
    for (Iterator<Event> it = queue.iterator(); it.hasNext(); ) {
      if (it.next().seq == seq) {
        it.remove();
        scheduleSave();
        break;
      }
    }
    stopIfDone();
  }

  /**
   * The handler has failed {@code attempts} times for the event {@code seq};
   * the receiver tries it again and acknowledges it later.
   */
  static void failed(long seq, int attempts) {
    for (Event event : queue) {
      if (event.seq != seq) continue;
      try {
        event.setAttempts(attempts);
      } catch (JSONException e) {
        throw new IllegalStateException(e);
      }
      scheduleSave();
      return;
    }
  }

  /**
   * The background isolate, {@code id}, did not find the stored handler
   * {@code handler}: it ends, and the waiting events stay for an app isolate,
   * or for a background isolate once another handler is stored.
   */
  static void handlerMissing(long id, long handler) {
    if (receivers.stream().noneMatch(r -> r.id == id && r.headless)) return;
    missingHandler = handler;
    receivers.removeIf(r -> r.id == id);
    if (current != null && current == id) receiverGone();
    engineStarted = false;
    background.stop();
    flush();
  }

  /** The tracking stopped: the background isolate ends once it is done. */
  static void trackingEnded() {
    tracking = false;
    stopIfDone();
  }

  private static void flush() {
    // The current receiver keeps the events while it is there, so that no
    // event is handled twice; a new one is chosen only when it is gone: an
    // app isolate with a handler first, else the background isolate.
    Receiver target = null;
    for (Receiver r : receivers) {
      if (current != null && r.id == current) {
        target = r;
        break;
      }
    }
    if (target == null) {
      for (Receiver r : receivers) {
        if (!r.headless) {
          target = r;
          break;
        }
        if (target == null) target = r;
      }
    }
    if (target == null) {
      if (!queue.isEmpty()) startBackground();
      return;
    }
    if (current == null || current != target.id) {
      current = target.id;
      inFlight.clear();
    }
    for (Event event : new ArrayList<>(queue)) {
      // Sent already.
      if (!inFlight.add(event.seq)) continue;
      target.listener.onEvent(event.json);
    }
  }

  private static void startBackground() {
    Context c = context;
    if (engineStarted || c == null) return;
    long dispatcher = ResumeStore.dispatcher(c);
    if (dispatcher == 0) return;
    if (missingHandler != 0 && missingHandler == ResumeStore.handler(c)) return;
    engineStarted = background.start(c, dispatcher);
  }

  /**
   * Ends the background isolate once nothing is left for it: no tracking, no
   * waiting event, and no event it is still handling (a handler that called
   * stop keeps it until its events are done).
   */
  private static void stopIfDone() {
    if (!engineStarted || tracking || !queue.isEmpty() || !inFlight.isEmpty()) return;
    engineStarted = false;
    receivers.removeIf(r -> r.headless);
    background.stop();
  }

  /** Forgets everything, for tests. */
  static void reset() {
    queue.clear();
    receivers.clear();
    nextSeq = 1;
    current = null;
    engineStarted = false;
    tracking = false;
    persist = false;
    loaded = false;
    saveScheduled = false;
    inFlight.clear();
    context = null;
    missingHandler = 0;
  }

  /** Writes the waiting positions now and waits for it, for tests. */
  static void saveNow() throws Exception {
    save();
    awaitWriter();
  }

  /** Waits for the writes and deletions so far, without a new one, for tests. */
  static void awaitWriter() throws Exception {
    WRITER.submit(() -> {}).get();
  }

  /** The number of queued positions, for tests. */
  static int queued() {
    return queue.size();
  }

  /**
   * A location as the fields of a Dart event (see {@code decodeEvent}). The
   * coordinates and the accuracy are finite ({@link #enqueue}); other values
   * that are not finite numbers are left out, as JSON has no such numbers.
   */
  static JSONObject fields(@NonNull Location l) {
    try {
      JSONObject o = new JSONObject();
      o.put("lat", l.getLatitude());
      o.put("lng", l.getLongitude());
      o.put("acc", l.getAccuracy());
      o.put("time", l.getTime());
      if (l.hasAltitude()) putFinite(o, "alt", l.getAltitude());
      if (l.hasSpeed()) putFinite(o, "speed", l.getSpeed());
      if (l.hasBearing()) putFinite(o, "heading", l.getBearing());
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        if (l.hasVerticalAccuracy()) putFinite(o, "altAcc", l.getVerticalAccuracyMeters());
        if (l.hasSpeedAccuracy()) putFinite(o, "speedAcc", l.getSpeedAccuracyMetersPerSecond());
        if (l.hasBearingAccuracy()) putFinite(o, "headingAcc", l.getBearingAccuracyDegrees());
      }
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
        if (l.hasMslAltitude()) putFinite(o, "msl", l.getMslAltitudeMeters());
        if (l.hasMslAltitudeAccuracy()) putFinite(o, "mslAcc", l.getMslAltitudeAccuracyMeters());
      }
      o.put("mock", isMock(l));
      o.putOpt("provider", l.getProvider());
      return o;
    } catch (JSONException e) {
      throw new IllegalStateException(e);
    }
  }

  private static boolean isFinite(double value) {
    return !Double.isNaN(value) && !Double.isInfinite(value);
  }

  private static void putFinite(JSONObject o, String name, double value) throws JSONException {
    if (isFinite(value)) o.put(name, value);
  }

  @SuppressWarnings("deprecation")
  private static boolean isMock(Location l) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return l.isMock();
    return l.isFromMockProvider();
  }
}
