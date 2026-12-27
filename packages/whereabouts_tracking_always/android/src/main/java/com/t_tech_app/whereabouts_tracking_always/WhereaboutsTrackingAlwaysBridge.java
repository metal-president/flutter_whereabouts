package com.t_tech_app.whereabouts_tracking_always;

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
import org.json.JSONObject;

/**
 * Sessions of TrackingAlways, called from Dart through JNIgen bindings.
 *
 * <p>Each watch has a session. While at least one runs, {@link
 * TrackingAlwaysService} runs as a location foreground service, showing
 * the notification of the oldest session; the positions come from the watches
 * of package:whereabouts, which keep receiving them while the service runs.
 *
 * <p>A session's settings are stored. Once no isolate runs it any
 * more (its engine ended, or the system ended the app and restarted the
 * service, or the device restarted), the service goes on with location updates
 * of its own and sends the positions to a Dart receiver ({@link Delivery}).
 * Everything runs on the main thread.
 */
@Keep
public final class WhereaboutsTrackingAlwaysBridge {
  private WhereaboutsTrackingAlwaysBridge() {}

  private static final String TAG = "whereabouts_tracking_always";

  /** Codes of {@link Listener}. */
  static final int STARTED = 0;

  static final int PERMISSION_MISSING = 1;
  static final int NOT_IN_FOREGROUND = 4;
  static final int NOTIFICATION_NOT_FOUND = 5;
  static final int SERVICE_FAILED = 6;
  static final int BACKGROUND_PERMISSION_MISSING = 7;
  static final int HANDLER_MISSING = 8;
  static final int TASK_REMOVED = 10;
  static final int STOPPED_BY_SYSTEM = 11;
  static final int STOPPED = 12;

  /** Receives the codes of a session. */
  @Keep
  public interface Listener {
    /**
     * @param code the answer to {@link #start}: 0 started, 1 no location
     *     permission, 4 the app is not in the foreground, 5 the existing
     *     notification is not shown, 6 the service failed ({@code message}
     *     tells why), 7 no background location permission, 8 no handler. Any
     *     later code ends the session: 5 (after
     *     {@link #updateNotification}), 6, 10 the task was removed, 11 the
     *     system stopped the service, 12 {@link #stopAll}.
     */
    void onEvent(int code, @Nullable String message);
  }

  /** Receives the events of the tracking after the app has ended. */
  @Keep
  public interface EventListener {
    /**
     * {@code json}: a JSON object with {@code seq} and the position, or one of
     * the {@code type} {@code stopped} after {@link #stopAll}.
     */
    void onEvent(@NonNull String json);
  }

  static final Handler MAIN = new Handler(Looper.getMainLooper());

  @Nullable static Context context;

  private static final Map<Key, Session> sessions = new LinkedHashMap<>();

  /** The service once it runs in the foreground. */
  @Nullable private static TrackingAlwaysService service;

  /** Whether the service was asked to start and has not started yet. */
  private static boolean requested;

  /** The session whose notification the service shows (null: the tracker's). */
  @Nullable private static Session owner;

  /** What the service shows. */
  @Nullable private static NotificationSpec shown;

  /** The location updates of the tracking after the app has ended. */
  @Nullable private static LocationSource.Updates tracker;

  /** Whether the service was asked to start for the tracking after the app has ended. */
  private static boolean resumeRequested;

  /**
   * Whether the service was started with {@code startForegroundService}, which
   * requires it to promote itself whatever happens.
   */
  private static boolean foregroundRequired;

  /** Whether a session or the tracker runs; read from any thread. */
  private static volatile boolean running;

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
   * @param persistPending whether the positions waiting for the
   *     handler after the app has ended are kept on the device.
   * @param accuracy 0 lowest, 1 low, 2 balanced, 3 high, 4 best: the position
   *     settings are stored for the tracking after the app has ended.
   * @param minIntervalMillis -1 for the default.
   * @param maxAccuracy the position filter, applied in Dart to the positions
   *     of the tracking after the app has ended: meters, 0 for no limit.
   * @param maxAgeMicros microseconds, 0 for no limit.
   * @param maxSpeed meters per second, 0 for no limit.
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
      boolean persistPending,
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      double maxAccuracy,
      long maxAgeMicros,
      double maxSpeed,
      @NonNull Listener listener) {
    NotificationSpec spec =
        new NotificationSpec(
            notificationId, existing, channelId, channelName, title, text, icon);
    TrackingConfig config =
        new TrackingConfig(
            accuracy,
            distanceFilter,
            intervalMillis,
            minIntervalMillis,
            maxDelayMillis,
            spec,
            persistPending,
            stopOnTaskRemoved,
            maxAccuracy,
            maxAgeMicros,
            maxSpeed);
    Session session =
        new Session(new Key(engine, id), spec, stopOnTaskRemoved, config, listener);
    MAIN.post(() -> begin(session));
  }

  /**
   * Applies new position settings and a new position filter (as in {@link
   * #start}) to session {@code id} of {@code engine}.
   */
  public static void update(
      long id,
      long engine,
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      double maxAccuracy,
      long maxAgeMicros,
      double maxSpeed) {
    Key key = new Key(engine, id);
    MAIN.post(
        () -> {
          Session session = sessions.get(key);
          if (session == null) return;
          session.config =
              session.config.withPosition(
                  accuracy,
                  distanceFilter,
                  intervalMillis,
                  minIntervalMillis,
                  maxDelayMillis,
                  maxAccuracy,
                  maxAgeMicros,
                  maxSpeed);
          if (session == newest()) storeResume(session);
        });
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
            restoreResume("failed");
            afterSessionsChanged();
            return;
          }
          session.spec = spec;
          session.config = session.config.withNotification(spec);
          if (session == newest()) storeResume(session);
          if (service != null) refresh();
        });
  }

  /** Ends session {@code id} of {@code engine} without a callback. */
  public static void stop(long id, long engine) {
    Key key = new Key(engine, id);
    MAIN.post(
        () -> {
          Session session = sessions.remove(key);
          if (session == null) return;
          // The watch ended as asked: no tracking after the app has ended for
          // it.
          restoreResume();
          afterSessionsChanged();
        });
  }

  /**
   * Ends the sessions and receivers of {@code engine} without callbacks: the
   * isolate that started them is gone (the engine went away, or a hot restart
   * replaced the isolate). The tracking goes on after the app has ended.
   * Other engines' sessions go on.
   */
  public static void detach(long engine) {
    MAIN.post(() -> onEngineGone(engine));
  }

  /** Ends every session (code 12) and the tracking after the app has ended. */
  public static void stopAll() {
    // Reported at once (isRunning, lastEnd); the work follows on the main
    // thread. Recorded only if tracking was set up.
    running = false;
    Context early = context;
    if (early != null && ResumeStore.active(early) != null) {
      ResumeStore.recordEnd(early, "stopped");
    }
    MAIN.post(
        () -> {
          List<Session> ended = new ArrayList<>(sessions.values());
          sessions.clear();
          stopTracker();
          Context c = context;
          if (c != null) {
            // A session that started after the check above stored its
            // settings meanwhile.
            if (ResumeStore.active(c) != null) ResumeStore.recordEnd(c, "stopped");
            Delivery.clear(c);
          }
          for (Session session : ended) session.send(STOPPED, null);
          afterSessionsChanged();
        });
  }

  /**
   * Why and when the tracking last ended, as JSON ({@code
   * {"reason": "stopped" | "taskRemoved" | "permissionMissing" | "failed",
   * "time": ms}}), or null.
   */
  @Nullable
  public static String lastEnd() {
    Context c = context;
    return c == null ? null : ResumeStore.lastEnd(c);
  }

  /** Whether a session or the tracking after the app has ended runs. */
  public static boolean isRunning() {
    return running;
  }

  /** Stores the callback handles of the Dart dispatcher and handler. */
  public static void storeHandles(long dispatcher, long handler) {
    Context c = context;
    if (c != null) ResumeStore.setHandles(c, dispatcher, handler);
  }

  /** The stored handler's callback handle, or 0. */
  public static long handlerHandle() {
    Context c = context;
    return c == null ? 0 : ResumeStore.handler(c);
  }

  /**
   * Sends the events of the tracking after the app has ended to {@code
   * listener} until {@link #stopReceiving}.
   */
  public static void startReceiving(
      long receiver, long engine, boolean headless, @NonNull EventListener listener) {
    MAIN.post(() -> Delivery.addReceiver(receiver, engine, headless, listener));
  }

  /** Stops sending events to {@code receiver}; its unacknowledged ones go on. */
  public static void stopReceiving(long receiver) {
    MAIN.post(() -> Delivery.removeReceiver(receiver));
  }

  /** Marks the event {@code seq} as handled. */
  public static void acknowledge(long seq) {
    MAIN.post(() -> Delivery.acknowledge(seq));
  }

  /**
   * Records that the handler has failed {@code attempts} times for the event
   * {@code seq}, which it gets again.
   */
  public static void failed(long seq, int attempts) {
    MAIN.post(() -> Delivery.failed(seq, attempts));
  }

  /**
   * Ends the background isolate, {@code receiver}, which did not find the
   * stored handler {@code handler}; its unacknowledged events wait.
   */
  public static void handlerMissing(long receiver, long handler) {
    MAIN.post(() -> Delivery.handlerMissing(receiver, handler));
  }

  static void onEngineGone(long engine) {
    boolean removed = false;
    boolean goesOnAfterTaskRemoved = false;
    for (Iterator<Session> it = sessions.values().iterator(); it.hasNext(); ) {
      Session session = it.next();
      if (session.key.engine != engine) continue;
      it.remove();
      removed = true;
      if (!session.stopOnTaskRemoved) goesOnAfterTaskRemoved = true;
    }
    Delivery.removeReceivers(engine);
    if (!removed) return;
    Session newest = newest();
    if (newest != null) {
      // The tracking after the app has ended uses the newest session left.
      storeResume(newest);
    } else {
      // The isolate is gone while it ran the last session: the tracking goes
      // on without it (once the service runs, if it is still starting), with
      // the newest session's settings. Removing the app from the recent apps
      // screen (which can also end the engine first) ends it only if none of
      // the engine's sessions asked to go on, as when the task is removed
      // while they run.
      Context c = context;
      TrackingConfig config = c == null ? null : ResumeStore.active(c);
      if (goesOnAfterTaskRemoved && config != null && config.stopOnTaskRemoved) {
        ResumeStore.setActive(c, config.withStopOnTaskRemoved(false));
      }
      if (service != null) {
        startTracker();
      } else if (requested && config != null) {
        // The service is still starting: it starts the tracking.
        resumeRequested = true;
      }
    }
    afterSessionsChanged();
  }

  /** Called when an app engine starts: resumes tracking left over. */
  static void onAppStart() {
    Context c = context;
    if (c != null) {
      // Positions kept on the device before the app ended go to the handler.
      TrackingConfig stored = ResumeStore.active(c);
      Delivery.loadPending(c, stored != null && stored.persistPending);
    }
    if (c == null || !sessions.isEmpty() || tracker != null || service != null || requested) {
      return;
    }
    if (ResumeStore.active(c) == null) return;
    if (!hasBackgroundPermission(c)) {
      // The permission was taken away while the app had ended.
      ResumeStore.recordEnd(c, "permissionMissing");
      return;
    }
    try {
      if (c.startService(new Intent(c, TrackingAlwaysService.class)) != null) {
        requested = true;
        resumeRequested = true;
        updateRunning();
      }
    } catch (IllegalStateException | SecurityException e) {
      // In the background: the system restarts the service, or the next app
      // start resumes.
    }
  }

  /** Called after the device restarted or the app was updated. */
  static void resumeAfterRestart(@NonNull Context c) {
    if (context == null) context = c;
    if (service != null || requested) return;
    if (ResumeStore.active(c) == null) return;
    if (!hasBackgroundPermission(c)) {
      ResumeStore.recordEnd(c, "permissionMissing");
      return;
    }
    try {
      Intent intent = new Intent(c, TrackingAlwaysService.class);
      // Allowed from these broadcasts; the service promotes itself at once.
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        c.startForegroundService(intent);
        foregroundRequired = true;
      } else {
        c.startService(intent);
      }
      requested = true;
      resumeRequested = true;
      updateRunning();
    } catch (IllegalStateException | SecurityException e) {
      Log.w(TAG, "Could not resume background location.", e);
    }
  }

  private static void begin(Session session) {
    Context c = context;
    if (c == null) {
      session.send(SERVICE_FAILED, "The plugin is not attached to an engine.");
      return;
    }
    int refused = refusal(c, session);
    if (refused != STARTED) {
      session.send(refused, null);
      return;
    }
    // A session with the same key that is still running (an isolate without
    // an engine id reusing an id) is replaced. Only once this one can start:
    // isolates without an engine id share engine -1, so the key may be
    // another running isolate's.
    sessions.remove(session.key);
    sessions.put(session.key, session);
    // A new session takes over from the tracking after the app has ended.
    storeResume(session);
    stopTracker();
    updateRunning();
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
      if (c.startService(new Intent(c, TrackingAlwaysService.class)) == null) {
        // The app's manifest has no such service (removed when merging).
        failPending(SERVICE_FAILED, "TrackingAlwaysService is not in the app's manifest.");
        return;
      }
      requested = true;
    } catch (IllegalStateException | SecurityException e) {
      // Android 8+ refuses to start a service while the app is in the
      // background.
      failPending(NOT_IN_FOREGROUND, null);
    }
  }

  /** Why {@code session} cannot start, or {@link #STARTED} if it can. */
  private static int refusal(Context c, Session session) {
    if (!hasLocationPermission(c)) return PERMISSION_MISSING;
    if (!hasBackgroundPermission(c)) return BACKGROUND_PERMISSION_MISSING;
    if (ResumeStore.handler(c) == 0) return HANDLER_MISSING;
    if (session.spec.build(c) == null) return NOTIFICATION_NOT_FOUND;
    return STARTED;
  }

  static boolean hasLocationPermission(Context c) {
    return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            == PackageManager.PERMISSION_GRANTED
        || c.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
  }

  /** Location at all times: background location from Android 10. */
  static boolean hasBackgroundPermission(Context c) {
    if (!hasLocationPermission(c)) return false;
    return Build.VERSION.SDK_INT < Build.VERSION_CODES.Q
        || c.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            == PackageManager.PERMISSION_GRANTED;
  }

  /** Called by the service for every start command. */
  static void onServiceStarted(@NonNull TrackingAlwaysService started) {
    if (started == service) return;
    if (context == null) context = started.getApplicationContext();
    requested = false;
    resumeRequested = false;
    boolean mustPromote = foregroundRequired;
    foregroundRequired = false;
    Context c = started;
    // Without a session: the system restarted the service, or the app or the
    // device started again, for the tracking after the app has ended.
    boolean resuming = sessions.isEmpty();
    Session first = null;
    NotificationSpec spec;
    Notification notification;
    if (resuming) {
      TrackingConfig resume = ResumeStore.active(c);
      if (resume != null && !hasBackgroundPermission(c)) {
        // The permission was revoked (which ends the app): it cannot go on.
        ResumeStore.recordEnd(c, "permissionMissing");
        resume = null;
      }
      if (resume == null) {
        // Started with startForegroundService: Android requires the service to
        // promote itself even when it stops at once.
        if (mustPromote) promoteBriefly(started);
        started.finish();
        updateRunning();
        return;
      }
      spec = resume.notification;
      notification = spec.build(c);
      if (notification == null) {
        // The app's own notification is gone: show the package's instead.
        spec = packageNotification(spec.id);
        notification = spec.build(c);
      }
    } else {
      while (true) {
        first = first();
        if (first == null) {
          // Every session ended while the service was starting.
          started.finish();
          return;
        }
        spec = first.spec;
        notification = spec.build(c);
        if (notification != null) break;
        sessions.remove(first.key);
        first.send(NOTIFICATION_NOT_FOUND, null);
        updateRunning();
      }
    }
    try {
      started.promote(spec.id, notification);
    } catch (RuntimeException e) {
      Log.w(TAG, "The foreground service could not start.", e);
      // Kept for the next try: the next app start resumes.
      if (resuming) ResumeStore.recordFailure(started, "failed");
      failPending(failureCode(started, e), e.toString());
      started.finish();
      return;
    }
    service = started;
    owner = first;
    shown = spec;
    if (resuming) {
      startTracker();
      return;
    }
    for (Session session : new ArrayList<>(sessions.values())) {
      if (session.started) continue;
      session.started = true;
      session.send(STARTED, null);
    }
  }

  private static void promoteBriefly(TrackingAlwaysService started) {
    NotificationSpec spec = packageNotification(DEFAULT_NOTIFICATION_ID);
    Notification notification = spec.build(started);
    if (notification == null) return;
    try {
      started.promote(spec.id, notification);
    } catch (RuntimeException e) {
      Log.w(TAG, "The foreground service could not start.", e);
    }
  }

  /** The default notification id of Dart's {@code ForegroundNotification}. */
  private static final int DEFAULT_NOTIFICATION_ID = 0x77686562;

  private static NotificationSpec packageNotification(int id) {
    return new NotificationSpec(id, false, null, null, null, null, null);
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
  static void onTaskRemoved(@NonNull TrackingAlwaysService removed) {
    List<Session> ended = new ArrayList<>();
    for (Iterator<Session> it = sessions.values().iterator(); it.hasNext(); ) {
      Session session = it.next();
      if (session.stopOnTaskRemoved) {
        it.remove();
        ended.add(session);
      }
    }
    if (ended.isEmpty()) {
      stopTrackerOnTaskRemoved(removed);
      return;
    }
    // Ended as asked: no tracking after the app has ended for them.
    restoreResume("taskRemoved");
    updateRunning();
    if (removed == service) refresh();
    for (Session session : ended) session.send(TASK_REMOVED, null);
  }

  /**
   * Ends the tracking after the app has ended when the user removes the app
   * from the recent apps screen, if its watch asked for that.
   */
  private static void stopTrackerOnTaskRemoved(TrackingAlwaysService removed) {
    if (tracker == null || !sessions.isEmpty()) return;
    TrackingConfig config = ResumeStore.active(removed);
    if (config == null || !config.stopOnTaskRemoved) return;
    stopTracker();
    ResumeStore.recordEnd(removed, "taskRemoved");
    if (removed == service) refresh();
  }

  /** Whether the service should be restarted after the system ends it. */
  static boolean shouldRestart(@NonNull Context c) {
    return ResumeStore.active(c) != null;
  }

  /** Called by the service when it is destroyed. */
  static void onServiceDestroyed(@NonNull TrackingAlwaysService destroyed, boolean finishing) {
    if (destroyed == service) {
      service = null;
      owner = null;
      shown = null;
    }
    if (finishing) return;
    // The system stopped the service: the sessions cannot go on, and the
    // tracking after the app has ended waits for the service to restart.
    requested = false;
    stopTracker();
    List<Session> ended = new ArrayList<>(sessions.values());
    sessions.clear();
    updateRunning();
    for (Session session : ended) session.send(STOPPED_BY_SYSTEM, null);
  }

  private static void storeResume(Session session) {
    Context c = context;
    if (c != null) ResumeStore.setActive(c, session.config);
  }

  /**
   * Stores the settings of the newest session that still runs, or none: after
   * a session ended.
   */
  private static void restoreResume() {
    restoreResume("stopped");
  }

  /** {@link #restoreResume()}, recording {@code reason} when none is left. */
  private static void restoreResume(String reason) {
    Session newest = newest();
    Context c = context;
    if (newest != null) {
      storeResume(newest);
    } else if (c != null) {
      ResumeStore.recordEnd(c, reason);
    }
  }

  /** Starts the tracking after the app has ended, if its settings are stored. */
  private static void startTracker() {
    Context c = context;
    if (tracker != null || c == null) return;
    TrackingConfig config = ResumeStore.active(c);
    if (config == null) return;
    Context app = c.getApplicationContext();
    Delivery.loadPending(app, config.persistPending);
    JSONObject filter = config.filterJson();
    LocationSource.Updates[] started = new LocationSource.Updates[1];
    LocationSource.Updates updates =
        LocationSource.create(
            app,
            location -> Delivery.enqueue(app, location, filter),
            () -> {
              if (tracker != null && tracker == started[0]) trackerFailed(app);
            });
    if (!updates.start(config)) {
      trackerFailed(app);
      return;
    }
    started[0] = updates;
    tracker = updates;
    ServiceState.start(app, enabled -> Delivery.enqueueServiceChange(app, enabled));
    updateRunning();
  }

  /**
   * The tracking after the app has ended cannot get positions: the service
   * stops, and the settings stay for the next try (the next app start or
   * system restart).
   */
  private static void trackerFailed(@NonNull Context app) {
    ResumeStore.recordFailure(app, "failed");
    stopTracker();
    refresh();
    updateRunning();
  }

  private static void stopTracker() {
    LocationSource.Updates updates = tracker;
    if (updates == null) return;
    tracker = null;
    updates.stop();
    Context c = context;
    if (c != null) ServiceState.stop(c);
    Delivery.trackingEnded();
    updateRunning();
  }

  private static void updateRunning() {
    running = !sessions.isEmpty() || tracker != null || (requested && resumeRequested);
  }

  /** After sessions ended without a callback of the service. */
  private static void afterSessionsChanged() {
    updateRunning();
    if (service != null) refresh();
  }

  /**
   * Brings the running service in line with the sessions and the tracker: stops
   * it when neither is left, and shows the notification of the oldest session,
   * else the stored one of the tracker.
   */
  private static void refresh() {
    TrackingAlwaysService current = service;
    if (current == null) return;
    Context c = current;
    while (true) {
      Session first = first();
      NotificationSpec spec;
      if (first != null) {
        spec = first.spec;
      } else if (tracker != null) {
        TrackingConfig config = ResumeStore.active(c);
        spec = config == null ? shown : config.notification;
      } else {
        spec = null;
      }
      if (spec == null) {
        service = null;
        owner = null;
        shown = null;
        current.finish();
        return;
      }
      if (first == owner && spec.equals(shown)) return;
      Notification notification = spec.build(c);
      if (notification == null) {
        if (first != null) {
          sessions.remove(first.key);
          first.send(NOTIFICATION_NOT_FOUND, null);
          updateRunning();
          continue;
        }
        // The tracker's notification was the app's own, now gone: show the
        // package's instead.
        spec = packageNotification(spec.id);
        notification = spec.build(c);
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
        // watch runs, or after the app has ended (tracker), it stays the
        // app's.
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

  /** The session that started last, or null. */
  @Nullable
  private static Session newest() {
    Session newest = null;
    for (Session session : sessions.values()) newest = session;
    return newest;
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
    if (!failed.isEmpty()) restoreResume("failed");
    updateRunning();
    for (Session session : failed) session.send(code, message);
  }

  /** Forgets every session, for tests. */
  static void reset() {
    sessions.clear();
    service = null;
    requested = false;
    owner = null;
    shown = null;
    if (tracker != null) tracker.stop();
    tracker = null;
    Context c = context;
    if (c != null) ServiceState.stop(c);
    resumeRequested = false;
    foregroundRequired = false;
    running = false;
  }

  /** The number of sessions, for tests. */
  static int sessionCount() {
    return sessions.size();
  }

  /** The running service, for tests. */
  @Nullable
  static TrackingAlwaysService service() {
    return service;
  }

  /** Whether the tracking after the app has ended runs, for tests. */
  static boolean isTracking() {
    return tracker != null;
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

  /** One background watch. */
  static final class Session {
    final Key key;
    final boolean stopOnTaskRemoved;
    final Listener listener;
    NotificationSpec spec;
    TrackingConfig config;
    boolean started;

    Session(
        Key key,
        NotificationSpec spec,
        boolean stopOnTaskRemoved,
        TrackingConfig config,
        Listener listener) {
      this.key = key;
      this.spec = spec;
      this.stopOnTaskRemoved = stopOnTaskRemoved;
      this.config = config;
      this.listener = listener;
    }

    void send(int code, @Nullable String message) {
      listener.onEvent(code, message);
    }
  }
}
