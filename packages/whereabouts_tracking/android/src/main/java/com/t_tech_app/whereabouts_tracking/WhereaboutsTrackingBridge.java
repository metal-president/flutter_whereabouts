package com.t_tech_app.whereabouts_tracking;

import android.Manifest;
import android.app.ForegroundServiceStartNotAllowedException;
import android.app.Notification;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * Tracking sessions, called from Dart through JNIgen bindings.
 *
 * <p>Each tracking watch has a session. While at least one runs, {@link
 * TrackingService} runs as a location foreground service, showing the
 * notification of the oldest session; the positions come from the watches of
 * package:whereabouts, which keep receiving them while the service runs.
 * Everything runs on the main thread.
 */
@Keep
public final class WhereaboutsTrackingBridge {
  private WhereaboutsTrackingBridge() {}

  private static final String TAG = "whereabouts_tracking";

  /** Codes of {@link Listener}. */
  static final int STARTED = 0;

  static final int PERMISSION_MISSING = 1;
  static final int NOT_IN_FOREGROUND = 4;
  static final int NOTIFICATION_NOT_FOUND = 5;
  static final int SERVICE_FAILED = 6;
  static final int TASK_REMOVED = 10;
  static final int STOPPED_BY_SYSTEM = 11;

  /** Receives the codes of a session. */
  @Keep
  public interface Listener {
    /**
     * @param code the answer to {@link #start}: 0 started, 1 no location
     *     permission, 4 the app is not in the foreground, 5 the existing
     *     notification is not shown, 6 the service failed ({@code message}
     *     tells why). Any later code ends the session: 5 (after {@link
     *     #updateNotification}), 6, 10 the task was removed, 11 the system
     *     stopped the service.
     */
    void onEvent(int code, @Nullable String message);
  }

  static final Handler MAIN = new Handler(Looper.getMainLooper());

  @Nullable static Context context;

  private static final Map<Key, Session> sessions = new LinkedHashMap<>();

  /** The service once it runs in the foreground. */
  @Nullable private static TrackingService service;

  /** Whether the service was asked to start and has not started yet. */
  private static boolean requested;

  /** The session whose notification the service shows. */
  @Nullable private static Session owner;

  /** What the service shows. */
  @Nullable private static NotificationSpec shown;

  /**
   * Starts session {@code id} of {@code engine}: the answer goes to {@code
   * listener}. Each isolate numbers its own sessions, so a session is known by
   * its engine and its id together.
   *
   * @param engine the engine of the calling isolate ({@code
   *     PlatformDispatcher.engineId}), or -1.
   * @param existing whether {@code notificationId} names a notification the
   *     app shows; the channel, title, text and icon are then null.
   * @param stopOnTaskRemoved whether the session ends when the user removes
   *     the app from the recent apps screen.
   */
  public static void start(
      long id,
      long engine,
      @Nullable String channelId,
      @Nullable String channelName,
      @Nullable String title,
      @Nullable String text,
      @Nullable String icon,
      int notificationId,
      boolean existing,
      boolean stopOnTaskRemoved,
      @NonNull Listener listener) {
    NotificationSpec spec =
        new NotificationSpec(
            notificationId, existing, channelId, channelName, title, text, icon);
    Session session = new Session(new Key(engine, id), spec, stopOnTaskRemoved, listener);
    MAIN.post(() -> begin(session));
  }

  /** Shows another notification for session {@code id} of {@code engine}. */
  public static void updateNotification(
      long id,
      long engine,
      @Nullable String channelId,
      @Nullable String channelName,
      @Nullable String title,
      @Nullable String text,
      @Nullable String icon,
      int notificationId,
      boolean existing) {
    NotificationSpec spec =
        new NotificationSpec(
            notificationId, existing, channelId, channelName, title, text, icon);
    Key key = new Key(engine, id);
    MAIN.post(
        () -> {
          Session session = sessions.get(key);
          if (session == null) return;
          Context c = context;
          if (spec.existing && session != owner && c != null && spec.build(c) == null) {
            // Checked now, not only once the session shows its notification.
            sessions.remove(key);
            session.send(NOTIFICATION_NOT_FOUND, null);
            afterSessionsChanged();
            return;
          }
          session.spec = spec;
          if (service != null) refresh();
        });
  }

  /** Ends session {@code id} of {@code engine} without a callback. */
  public static void stop(long id, long engine) {
    Key key = new Key(engine, id);
    MAIN.post(
        () -> {
          if (sessions.remove(key) != null) afterSessionsChanged();
        });
  }

  /**
   * Ends the sessions of {@code engine} without callbacks: the isolate that
   * started them is gone (the engine went away, or a hot restart replaced the
   * isolate). Other engines' sessions go on.
   */
  public static void detach(long engine) {
    MAIN.post(() -> onEngineGone(engine));
  }

  static void onEngineGone(long engine) {
    boolean removed = false;
    for (Iterator<Session> it = sessions.values().iterator(); it.hasNext(); ) {
      if (it.next().key.engine != engine) continue;
      it.remove();
      removed = true;
    }
    if (removed) afterSessionsChanged();
  }

  private static void begin(Session session) {
    Context c = context;
    if (c == null) {
      session.send(SERVICE_FAILED, "The plugin is not attached to an engine.");
      return;
    }
    if (!hasLocationPermission(c)) {
      session.send(PERMISSION_MISSING, null);
      return;
    }
    if (session.spec.build(c) == null) {
      session.send(NOTIFICATION_NOT_FOUND, null);
      return;
    }
    // A session with the same key that is still running (an isolate without
    // an engine id reusing an id) is replaced.
    sessions.remove(session.key);
    sessions.put(session.key, session);
    if (service != null) {
      session.started = true;
      session.send(STARTED, null);
      refresh();
      return;
    }
    if (requested) return;
    try {
      // startService, not startForegroundService: the service promotes itself
      // right away, and a failure to do so (the app went to the background
      // meanwhile) is reported instead of crashing the app.
      if (c.startService(new Intent(c, TrackingService.class)) == null) {
        // The app's manifest has no such service (removed when merging).
        failPending(SERVICE_FAILED, "TrackingService is not in the app's manifest.");
        return;
      }
      requested = true;
    } catch (IllegalStateException | SecurityException e) {
      // Android 8+ refuses to start a service while the app is in the
      // background.
      failPending(NOT_IN_FOREGROUND, null);
    }
  }

  static boolean hasLocationPermission(Context c) {
    return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            == PackageManager.PERMISSION_GRANTED
        || c.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
  }

  /** Called by the service for every start command. */
  static void onServiceStarted(@NonNull TrackingService started) {
    if (started == service) return;
    if (context == null) context = started.getApplicationContext();
    requested = false;
    Context c = started;
    Session first;
    NotificationSpec spec;
    Notification notification;
    while (true) {
      first = first();
      if (first == null) {
        // Every session ended while the service was starting, or the system
        // restarted the service without them.
        started.finish();
        return;
      }
      spec = first.spec;
      notification = spec.build(c);
      if (notification != null) break;
      sessions.remove(first.key);
      first.send(NOTIFICATION_NOT_FOUND, null);
    }
    try {
      started.promote(spec.id, notification);
    } catch (RuntimeException e) {
      Log.w(TAG, "The foreground service could not start.", e);
      failPending(failureCode(started, e), e.toString());
      started.finish();
      return;
    }
    service = started;
    owner = first;
    shown = spec;
    for (Session session : new ArrayList<>(sessions.values())) {
      if (session.started) continue;
      session.started = true;
      session.send(STARTED, null);
    }
  }

  /** The code for a failure of {@code startForeground}. */
  static int failureCode(Context c, RuntimeException e) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        && e instanceof ForegroundServiceStartNotAllowedException) {
      return NOT_IN_FOREGROUND;
    }
    if (e instanceof SecurityException) {
      // Android 14+ also refuses a location foreground service while the app
      // is in the background, with a SecurityException.
      return hasLocationPermission(c) ? NOT_IN_FOREGROUND : PERMISSION_MISSING;
    }
    return SERVICE_FAILED;
  }

  /** Called by the service when the user removes the app's task. */
  static void onTaskRemoved(@NonNull TrackingService removed) {
    List<Session> ended = new ArrayList<>();
    for (Iterator<Session> it = sessions.values().iterator(); it.hasNext(); ) {
      Session session = it.next();
      if (session.stopOnTaskRemoved) {
        it.remove();
        ended.add(session);
      }
    }
    if (ended.isEmpty()) return;
    if (removed == service) refresh();
    for (Session session : ended) session.send(TASK_REMOVED, null);
  }

  /** Called by the service when it is destroyed. */
  static void onServiceDestroyed(@NonNull TrackingService destroyed, boolean finishing) {
    if (destroyed == service) {
      service = null;
      owner = null;
      shown = null;
    }
    if (finishing) return;
    // The system stopped the service: the sessions cannot go on.
    requested = false;
    List<Session> ended = new ArrayList<>(sessions.values());
    sessions.clear();
    for (Session session : ended) session.send(STOPPED_BY_SYSTEM, null);
  }

  /** After sessions ended without a callback of the service. */
  private static void afterSessionsChanged() {
    if (service != null) refresh();
  }

  /**
   * Brings the running service in line with the sessions: stops it when none
   * is left, and shows the notification of the oldest session.
   */
  private static void refresh() {
    TrackingService current = service;
    if (current == null) return;
    Context c = current;
    while (true) {
      Session first = first();
      if (first == null) {
        service = null;
        owner = null;
        shown = null;
        current.finish();
        return;
      }
      NotificationSpec spec = first.spec;
      if (first == owner && spec.equals(shown)) return;
      Notification notification = spec.build(c);
      if (notification == null) {
        sessions.remove(first.key);
        first.send(NOTIFICATION_NOT_FOUND, null);
        continue;
      }
      NotificationSpec previous = shown;
      Session previousOwner = owner;
      if (previous != null && previous.id == spec.id) {
        // The same id: an update of the foreground notification.
        notificationManager(c).notify(spec.id, notification);
      } else {
        try {
          current.promote(spec.id, notification);
        } catch (RuntimeException e) {
          // The notification cannot change while the app is in the
          // background; the previous one stays.
          Log.w(TAG, "The notification could not change.", e);
          owner = first;
          return;
        }
        // The previous notification is no longer the service's: remove it.
        // The app's own is removed only when its watch has ended; while that
        // watch runs, it stays the app's.
        if (previous != null
            && (!previous.existing
                || (previousOwner != null && !sessions.containsValue(previousOwner)))) {
          notificationManager(c).cancel(previous.id);
        }
      }
      owner = first;
      shown = spec;
      return;
    }
  }

  private static NotificationManager notificationManager(Context c) {
    return (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
  }

  @Nullable
  private static Session first() {
    Iterator<Session> it = sessions.values().iterator();
    return it.hasNext() ? it.next() : null;
  }

  /** Ends the sessions that have not started with {@code code}. */
  private static void failPending(int code, @Nullable String message) {
    List<Session> failed = new ArrayList<>();
    for (Iterator<Session> it = sessions.values().iterator(); it.hasNext(); ) {
      Session session = it.next();
      if (!session.started) {
        it.remove();
        failed.add(session);
      }
    }
    for (Session session : failed) session.send(code, message);
  }

  /** Forgets every session, for tests. */
  static void reset() {
    sessions.clear();
    service = null;
    requested = false;
    owner = null;
    shown = null;
  }

  /** The number of sessions, for tests. */
  static int sessionCount() {
    return sessions.size();
  }

  /** The running service, for tests. */
  @Nullable
  static TrackingService service() {
    return service;
  }

  /** A session: the engine of the isolate that started it and its id there. */
  static final class Key {
    final long engine;
    final long id;

    Key(long engine, long id) {
      this.engine = engine;
      this.id = id;
    }

    @Override
    public boolean equals(Object o) {
      return o instanceof Key && ((Key) o).engine == engine && ((Key) o).id == id;
    }

    @Override
    public int hashCode() {
      return Objects.hash(engine, id);
    }
  }

  /** One tracking watch. */
  static final class Session {
    final Key key;
    final boolean stopOnTaskRemoved;
    final Listener listener;
    NotificationSpec spec;
    boolean started;

    Session(Key key, NotificationSpec spec, boolean stopOnTaskRemoved, Listener listener) {
      this.key = key;
      this.spec = spec;
      this.stopOnTaskRemoved = stopOnTaskRemoved;
      this.listener = listener;
    }

    void send(int code, @Nullable String message) {
      listener.onEvent(code, message);
    }
  }
}
