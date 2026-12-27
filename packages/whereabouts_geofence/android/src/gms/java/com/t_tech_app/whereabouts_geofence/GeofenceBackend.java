package com.t_tech_app.whereabouts_geofence;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.os.Build;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.Geofence;
import com.google.android.gms.location.GeofenceStatusCodes;
import com.google.android.gms.location.GeofencingClient;
import com.google.android.gms.location.GeofencingEvent;
import com.google.android.gms.location.GeofencingRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import com.google.android.gms.tasks.Task;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.function.BiConsumer;
import java.util.function.Function;
import java.util.function.ToIntFunction;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Geofencing with Google Play services. Compiled when the Gradle property
 * {@code whereabouts.useGms} is {@code true} (the default). Main thread only.
 *
 * <p>The stored geofences are the truth; {@link #sync} brings the system's
 * registrations in line with them. With more geofences than the system allows,
 * the nearest ones are registered, plus a boundary region (see {@link
 * Rotation}); leaving the boundary chooses again.
 */
final class GeofenceBackend {
  static final boolean USES_GMS = true;

  /** The geofence limit of Google Play services for an app. */
  static final int SYSTEM_LIMIT = 100;

  /** How long a position for choosing the geofences is waited for. */
  static final long POSITION_MILLIS = 20_000;

  /** The clients of Google Play services. Replaced in tests. */
  static Function<Context, GeofencingClient> geofencing = LocationServices::getGeofencingClient;

  static Function<Context, FusedLocationProviderClient> positions =
      LocationServices::getFusedLocationProviderClient;

  /** The state of Google Play services, a {@link ConnectionResult}. Replaced in tests. */
  static ToIntFunction<Context> services =
      GoogleApiAvailability.getInstance()::isGooglePlayServicesAvailable;

  private GeofenceBackend() {}

  /**
   * Which add last stored each geofence, by id, also with the same content:
   * a failed add puts back only the geofences no later add stored again.
   */
  private static final Map<String, Long> generations = new HashMap<>();

  /**
   * Which add last changed the content of each geofence, by id: an exit check
   * counts only for the geofence it checked, not for another one that
   * replaced it meanwhile.
   */
  private static final Map<String, Long> contents = new HashMap<>();

  private static long lastGeneration;

  /** The initial triggers of a geofence with {@code initialTrigger}. */
  private static final int INITIAL =
      GeofencingRequest.INITIAL_TRIGGER_ENTER | GeofencingRequest.INITIAL_TRIGGER_DWELL;

  /** {@link #triggerAgain}: not to be registered again. */
  private static final int AS_IS = -1;

  /**
   * By how much, in meters, the circle of {@link #watch} grows at least when
   * the system reports its exit at once although the device is not outside
   * (see {@link #heldBack}).
   */
  static final double WIDER = 100;

  /**
   * Within how long an exit counts as reported at once: the system may take
   * minutes to report one in the background.
   */
  static final long AT_ONCE_MILLIS = 5 * 60_000;

  /** When this process last held back an exit, and the radius to watch then. */
  private static final class HeldBack {
    final long time = SystemClock.elapsedRealtime();
    final double radius;

    /** Whether the system reported the exit from that circle at once. */
    boolean left;

    HeldBack(double radius) {
      this.radius = radius;
    }

    boolean isWithin(long millis) {
      return SystemClock.elapsedRealtime() - time < millis;
    }
  }

  private static final Map<String, HeldBack> heldBackLast = new HashMap<>();

  /**
   * The {@link #watchId}s that this process registers and whose exit did not
   * come yet. One registered before is registered again: its exit may have
   * come just before the process ended, and the system reports it only once.
   */
  private static final Set<String> watching = new HashSet<>();

  /** Whether {@link #handle} looked for exits held back by earlier processes. */
  private static boolean lookedForHeld;

  /** How long a geofence that an add registered is left as it is. */
  static final long AS_IS_MILLIS = 60_000;

  /** How long after {@link #triggerAgain} the system may report twice. */
  static final long TWICE_MILLIS = 5 * 60_000;

  /**
   * Until when a geofence added again is left as it is, by id: this process
   * registered it for an add a moment ago, or its dwell time runs. Each
   * registration asks the system to report the initial state once more and
   * starts the dwell time again.
   */
  private static final Map<String, Long> asIsUntil = new HashMap<>();

  /**
   * The geofences that this process registered with {@link #INITIAL}, and of
   * which nothing came since.
   */
  private static final Set<String> unanswered = new HashSet<>();

  /** A running check of an exit. */
  private static final class Check {
    /** The {@link #content} of the geofence it checks. */
    final long content;

    Check(@NonNull String id) {
      content = content(id);
    }
  }

  /**
   * The running exit checks, by geofence. One no longer in it was settled by
   * a surely outside position, or a later check took its place.
   */
  private static final Map<String, Check> checking = new HashMap<>();

  /** Counts the calls of {@link #locationChanged}. */
  private static int locationChanges;

  private static void forget(@NonNull Iterable<String> ids) {
    for (String id : ids) {
      generations.remove(id);
      contents.remove(id);
      asIsUntil.remove(id);
      heldBackLast.remove(id);
      watching.remove(watchId(id));
      unanswered.remove(id);
    }
  }

  /**
   * Location was turned off or on: the system may have dropped the geofences
   * without telling the app, so the next add registers them again.
   */
  static void locationChanged() {
    locationChanges++;
    asIsUntil.clear();
    watching.clear();
  }

  private static boolean isChecking(@NonNull String id) {
    Check check = checking.get(id);
    return check != null && check.content == content(id);
  }

  private static long generation(@NonNull String id) {
    return generations.getOrDefault(id, 0L);
  }

  private static long content(@NonNull String id) {
    return contents.getOrDefault(id, 0L);
  }

  /** Puts {@code id} back to the number it had ({@code before}; 0: none). */
  private static void renumber(
      @NonNull Map<String, Long> numbers, @NonNull String id, long before) {
    if (before == 0) {
      numbers.remove(id);
    } else {
      numbers.put(id, before);
    }
  }

  /** {@code playServicesUnavailable} when Google Play services cannot be used, else null. */
  @Nullable
  static String unavailableReason(@NonNull Context context) {
    int status = services.applyAsInt(context);
    return status == ConnectionResult.SUCCESS ? null : "playServicesUnavailable";
  }

  /**
   * Runs {@code operation} in its turn (see {@link Serial}): the operations
   * that change the geofences run one at a time, each from start to end, so
   * that each starts from what the one before left. {@code result} ends the
   * turn.
   */
  private static void inTurn(
      @NonNull WhereaboutsGeofenceBridge.Result result, @NonNull Operation operation) {
    Serial.run(job(result, operation));
  }

  /** {@link #inTurn}, before the other waiting operations. */
  private static void inTurnFirst(
      @NonNull WhereaboutsGeofenceBridge.Result result, @NonNull Operation operation) {
    Serial.runFirst(job(result, operation));
  }

  @NonNull
  private static Serial.Job job(
      @NonNull WhereaboutsGeofenceBridge.Result result, @NonNull Operation operation) {
    return turn -> {
      // The request's own time limit starts again with its turn. A request
      // answered with a timeout meanwhile still runs: it may still take
      // effect (see GeofenceTimeoutException), as Dart's limit counts the
      // wait too.
      if (result instanceof WhereaboutsGeofenceBridge.Request request) request.restartTimeout();
      boolean[] answered = {false};
      WhereaboutsGeofenceBridge.Result end =
          (code, fields) -> {
            if (answered[0]) return;
            answered[0] = true;
            try {
              result.finish(code, fields);
            } finally {
              turn.end();
            }
          };
      // Answered also when the system never answers.
      turn.onTimeout(() -> end.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject()));
      operation.run(turn, end);
    };
  }

  /** An operation run in its turn; calls {@code result} once at the end. */
  private interface Operation {
    void run(@NonNull Serial.Turn turn, @NonNull WhereaboutsGeofenceBridge.Result result);
  }

  /** What an add changed, to put it back if the add fails. */
  private static final class Added {
    /** The ids it stored. */
    final Set<String> ids = new LinkedHashSet<>();

    /** Those of {@link #ids} that were stored with the same content. */
    final Set<String> same = new HashSet<>();

    /** The geofences stored before, in their order. */
    @NonNull final Map<String, GeofenceSpec> previous;

    /** Those registered before. */
    @NonNull final Set<String> monitored;

    /** The geofences whose exits were held back before. */
    @NonNull final Set<String> held;

    /** The geofences the rotation had left out before. */
    @NonNull final Set<String> leftOut;

    /** The last transitions before. */
    @NonNull final Map<String, String> last;

    /** {@link GeofenceBackend#unanswered} before. */
    final Set<String> unanswered = new HashSet<>(GeofenceBackend.unanswered);

    /** Those whose enter was asked for before, and when. */
    @NonNull final Map<String, Long> enterAsked;

    /** The numbers of {@link #ids} before, and as this add set them. */
    final Map<String, Long> generationsBefore = new HashMap<>();

    final Map<String, Long> contentsBefore = new HashMap<>();
    final Map<String, Long> generationsAfter = new HashMap<>();

    /** Reads the state before the add from {@code store}. */
    Added(@NonNull GeofenceStore store) {
      previous = store.geofences();
      monitored = store.monitored();
      held = store.heldExits();
      leftOut = store.leftOut();
      last = store.lastTransitions();
      enterAsked = store.enterAsked();
    }

    /** Whether {@code id} is still stored as this add left it. */
    boolean storedLast(@NonNull String id) {
      return generationsAfter.get(id) == generation(id);
    }
  }

  /**
   * Stores {@code specs}, replacing those with the same ids, and registers them.
   * One stored with the same content goes on, with its exit check and an exit
   * held back. It is registered again too, since the system may have dropped
   * it without telling the app, unless that was just done, and only asks for
   * what was not reported yet (see {@link #triggerAgain}). All or none: on failure the stored geofences
   * are put back.
   */
  static void add(
      @NonNull Context context,
      @NonNull List<GeofenceSpec> specs,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    inTurn(result, (turn, end) -> addNow(context, turn, specs, end));
  }

  private static void addNow(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @NonNull List<GeofenceSpec> specs,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    Added added = new Added(store);
    Map<String, GeofenceSpec> next = new LinkedHashMap<>(added.previous);
    for (GeofenceSpec spec : specs) {
      // Moved to the end: the newest for the "newest" rotation.
      next.remove(spec.id);
      next.put(spec.id, spec);
      added.ids.add(spec.id);
    }
    // Checked again here: adds that came together pass the bridge's check.
    if (next.size() > WhereaboutsGeofenceBridge.MAX_GEOFENCES) {
      result.finish(WhereaboutsGeofenceBridge.LIMIT, WhereaboutsGeofenceBridge.limit());
      return;
    }
    if (next.size() > SYSTEM_LIMIT && store.rotation().equals(Rotation.NONE)) {
      result.finish(
          WhereaboutsGeofenceBridge.LIMIT,
          WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
      return;
    }
    store.putGeofences(next);
    Set<String> fresh = new LinkedHashSet<>();
    for (String id : added.ids) {
      added.generationsBefore.put(id, generation(id));
      added.contentsBefore.put(id, content(id));
      long generation = ++lastGeneration;
      generations.put(id, generation);
      added.generationsAfter.put(id, generation);
      GeofenceSpec old = added.previous.get(id);
      if (old != null && old.sameAs(next.get(id))) {
        added.same.add(id);
      } else {
        contents.put(id, generation);
        asIsUntil.remove(id);
        heldBackLast.remove(id);
        unanswered.remove(id);
        fresh.add(id);
      }
    }
    // Replaced: whatever was known about being inside no longer holds.
    Set<String> held = new HashSet<>(added.held);
    if (held.removeAll(fresh)) store.putHeldExits(held);
    Map<String, String> last = new HashMap<>(added.last);
    if (last.keySet().removeAll(fresh)) store.putLastTransitions(last);
    Set<String> leftOut = new HashSet<>(added.leftOut);
    if (leftOut.removeAll(fresh)) store.putLeftOut(leftOut);
    Map<String, Long> enterAsked = new HashMap<>(added.enterAsked);
    if (enterAsked.keySet().removeAll(fresh)) store.putEnterAsked(enterAsked);
    position(
        context,
        needsPosition(store, next.size()),
        position ->
            syncNow(
                context,
                turn,
                position,
                fresh,
                added.same,
                Collections.emptySet(),
                false,
                true,
                (code, fields) -> {
                  if (code == WhereaboutsGeofenceBridge.OK) {
                    result.finish(code, fields);
                  } else if (turn.isCurrent()) {
                    putBack(context, turn, position, added, () -> result.finish(code, fields));
                  } else {
                    // Ran out of time (already answered with a timeout): put
                    // back in a turn of its own, before the waiting changes.
                    inTurnFirst(
                        (c, f) -> {},
                        (later, end) ->
                            putBack(
                                context,
                                later,
                                position,
                                added,
                                () -> end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject())));
                  }
                }));
  }

  /**
   * Puts back what a failed add replaced, in {@code turn}: the geofences
   * still as the add left them, with their exits held back and their
   * numbers from before. Those registered before the add that it
   * unregistered to make room are registered again without an initial
   * trigger too. Those it stored with the same content only get their place
   * in the order back.
   */
  private static void putBack(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @Nullable double[] position,
      @NonNull Added added,
      @NonNull Runnable done) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> now = store.geofences();
    Set<String> heldNow = store.heldExits();
    Set<String> kept = new HashSet<>();
    Set<String> replaced = new HashSet<>();
    Set<String> otherRegion = new HashSet<>();
    Set<String> removed = new HashSet<>();
    for (String id : added.ids) {
      if (!added.storedLast(id)) continue;
      GeofenceSpec old = added.previous.get(id);
      if (added.same.contains(id)) {
        kept.add(id);
      } else if (old != null) {
        // What came while the add ran holds, if it was for the same region.
        if (!old.hasRegionOf(now.get(id))) otherRegion.add(id);
        now.put(id, old);
        replaced.add(id);
        if (added.held.contains(id)) heldNow.add(id);
      } else {
        now.remove(id);
        removed.add(id);
      }
    }
    // Those the add unregistered to make room (nearest rotation), still
    // stored: the device did not enter them. (After a late failure, the
    // reconcile that follows registers them all again quietly.)
    Set<String> unregistered = new HashSet<>(added.monitored);
    unregistered.removeAll(store.monitored());
    for (String id : added.ids) if (!kept.contains(id)) unregistered.remove(id);
    unregistered.retainAll(now.keySet());
    // Unregistering them ended the exits held back; not those of geofences
    // whose exit came since.
    Map<String, String> last = store.lastTransitions();
    for (String id : unregistered) {
      if (added.held.contains(id) && !isChecking(id) && !"exit".equals(last.get(id))) {
        heldNow.add(id);
      }
    }
    store.putGeofences(inPreviousOrder(now, added));
    store.putHeldExits(heldNow);
    // Not entered either since the add made the rotation leave them out.
    Set<String> leftOut = store.leftOut();
    leftOut.removeIf(id -> added.previous.containsKey(id) && !added.leftOut.contains(id));
    Map<String, String> came = store.lastTransitions();
    for (String id : replaced) {
      if (added.leftOut.contains(id) && !isInside(came.get(id))) leftOut.add(id);
    }
    store.putLeftOut(leftOut);
    // The same geofences as before the add.
    for (String id : kept) renumber(generations, id, added.generationsBefore.get(id));
    for (String id : replaced) {
      renumber(generations, id, added.generationsBefore.get(id));
      renumber(contents, id, added.contentsBefore.get(id));
      // The system keeps the new one if registering this one again fails.
      asIsUntil.remove(id);
      // For another region, nothing is known then.
      String before = added.last.get(id);
      if (last.containsKey(id)) {
        if (otherRegion.contains(id)) last.remove(id);
      } else if (before != null) {
        last.put(id, before);
      }
    }
    last.keySet().removeAll(removed);
    store.putLastTransitions(last);
    Map<String, Long> enterAsked = store.enterAsked();
    for (String id : replaced) {
      unanswered.remove(id);
      Long asked = added.enterAsked.get(id);
      if (asked == null || isInside(came.get(id))) {
        enterAsked.remove(id);
      } else {
        enterAsked.put(id, asked);
      }
    }
    // Registered again as they were: without an initial trigger, since
    // nothing changed for them, unless their enter is still to come. (An exit
    // does not answer that: it may be of the region that failed.)
    Set<String> restored = new HashSet<>(replaced);
    restored.addAll(unregistered);
    for (String id : restored) {
      if (added.unanswered.contains(id) && !isInside(came.get(id))) {
        enterAsked.put(id, SystemClock.elapsedRealtime());
      }
    }
    store.putEnterAsked(enterAsked);
    forget(removed);
    syncNow(
        context,
        turn,
        position,
        Collections.emptySet(),
        Collections.emptySet(),
        restored,
        false,
        true,
        (c, f) -> done.run());
  }

  /**
   * The initial triggers that {@code spec}, just added again with the same
   * content, is registered with: only for what the system may not have
   * reported yet. If the device entered ({@code last} is the last transition),
   * the exit and the dwell, otherwise the enter. {@link #AS_IS} when it need
   * not be registered again (see {@link #asIsUntil}).
   */
  private static int triggerAgain(
      @NonNull GeofenceStore store,
      @NonNull GeofenceSpec spec,
      @Nullable String last,
      boolean held,
      boolean enterAsked,
      boolean registered) {
    long now = SystemClock.elapsedRealtime();
    if (registered && now < asIsUntil.getOrDefault(spec.id, 0L)) return AS_IS;
    // The check reports the exit, or registers the geofence again. (Not after
    // an exit: then an enter was missed, and is asked for below.)
    if (isChecking(spec.id) && !"exit".equals(last)) return 0;
    int trigger = 0;
    // An exit held back is checked again: the device may have gone on.
    if (held || "enter".equals(last) || "dwell".equals(last)) {
      trigger = GeofencingRequest.INITIAL_TRIGGER_EXIT;
      if (spec.dwellMillis > 0 && !"dwell".equals(last)) {
        trigger |= GeofencingRequest.INITIAL_TRIGGER_DWELL;
      }
    } else if (spec.initialTrigger || "exit".equals(last) || enterAsked) {
      // Known to be outside, or left out before: inside now is a real entry.
      trigger = INITIAL;
    }
    if (trigger != 0) store.putAskedAgain(spec.id, now);
    return trigger;
  }

  /**
   * The id under which a circle wider by the margin is registered while the
   * exit of geofence {@code id} is held back. The device may be between the
   * border and the margin then: the system told that it left the geofence and
   * will not say so again when it goes on, but it reports the exit from this
   * circle. (Not longer than the 100 characters allowed, for any id.)
   */
  static String watchId(@NonNull String id) {
    return WATCH_PREFIX + UUID.nameUUIDFromBytes(id.getBytes(StandardCharsets.UTF_8));
  }

  private static final String WATCH_PREFIX = Rotation.RESERVED_PREFIX + "margin:";

  /** Whether the exit of {@code spec} is held back and needs {@link #watch}. */
  private static boolean isWatched(@NonNull GeofenceSpec spec, @NonNull Set<String> held) {
    return spec.checkMargin > 0 && held.contains(spec.id);
  }

  /** The geofences of {@code all} that need {@link #watch}, by {@link #watchId}. */
  @NonNull
  private static Map<String, GeofenceSpec> watched(
      @NonNull Collection<GeofenceSpec> all, @NonNull Set<String> held) {
    Map<String, GeofenceSpec> result = new LinkedHashMap<>();
    for (GeofenceSpec spec : all) if (isWatched(spec, held)) result.put(watchId(spec.id), spec);
    return result;
  }

  /** The circle for {@link #watchId}: reports only the exit. */
  @NonNull
  private static Geofence watch(@NonNull GeofenceSpec spec) {
    HeldBack before = heldBackLast.get(spec.id);
    double radius = before != null ? before.radius : spec.radius + spec.checkMargin;
    return new Geofence.Builder()
        .setRequestId(watchId(spec.id))
        .setCircularRegion(spec.latitude, spec.longitude, (float) radius)
        .setExpirationDuration(Geofence.NEVER_EXPIRE)
        .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_EXIT)
        .build();
  }

  /**
   * The exit of {@code spec} is held back now: {@link #watch} is registered
   * again, larger by the margin. When the system reported the
   * exit from it ({@code trigger}) right after the last one was held back, it
   * takes the device for farther away than it is, and would report it again
   * and again: then the circle reaches past {@code trigger}, until the app
   * adds the geofence again.
   */
  private static void heldBack(@NonNull GeofenceSpec spec, @Nullable Location trigger) {
    if (spec.checkMargin <= 0) return;
    HeldBack before = heldBackLast.get(spec.id);
    double first = spec.radius + spec.checkMargin;
    double radius = before != null ? before.radius : first;
    if (before != null && before.left) {
      // By more each time, for a device far away that gets no position.
      radius += radius - first;
      if (trigger != null) {
        double lat = trigger.getLatitude();
        double lng = trigger.getLongitude();
        radius = Math.max(radius, Rotation.distance(lat, lng, spec.latitude, spec.longitude));
      }
      radius += WIDER;
    }
    heldBackLast.put(spec.id, new HeldBack(radius));
    watching.remove(watchId(spec.id));
  }

  /**
   * Brings the circles of {@link #watch} in line with the exits held back now,
   * before the other waiting changes.
   */
  private static void syncWatches(
      @NonNull Context context, @NonNull Delivery.Hold hold, @Nullable Location l) {
    hold.keep();
    if (l != null) {
      syncFirst(context, new double[] {l.getLatitude(), l.getLongitude()}, hold::done);
      return;
    }
    inTurn(
        (code, fields) -> hold.done(),
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          position(
              context,
              needsPosition(store, store.geofences().size()),
              position -> syncNow(context, turn, position, false, end));
        });
  }

  /** An add registered {@code spec} with {@code trigger}. */
  private static void registeredForAdd(@NonNull GeofenceSpec spec, int trigger) {
    long until = SystemClock.elapsedRealtime() + AS_IS_MILLIS;
    // With an initial enter, the dwell time counts from that event.
    boolean dwell = (trigger & INITIAL) == GeofencingRequest.INITIAL_TRIGGER_DWELL;
    // Not shorter than what an initial enter that came first has set.
    asIsUntil.merge(spec.id, dwell ? until + dwellMillis(spec) : until, Math::max);
  }

  private static int dwellMillis(@NonNull GeofenceSpec spec) {
    return (int) Math.min(spec.dwellMillis, Integer.MAX_VALUE);
  }

  /**
   * Whether {@code transition}, just received, is the {@code last} one (or
   * the exit being checked) once more, because the geofence was registered
   * again meanwhile.
   */
  private static boolean receivedTwice(
      @NonNull GeofenceStore store,
      @NonNull String id,
      @NonNull String transition,
      @Nullable String last) {
    boolean same =
        transition.equals(last)
            || (transition.equals("enter") && "dwell".equals(last))
            || (transition.equals("exit") && isChecking(id));
    if (!same) return false;
    // Negative after a restart of the device.
    long since = SystemClock.elapsedRealtime() - store.askedAgain(id);
    return since >= 0 && since < TWICE_MILLIS;
  }

  /**
   * Whether a geofence was just registered to ask for its enter ({@code
   * asked}: when, or null), which has not come: registered again, it asks
   * again.
   */
  private static boolean isAskedNow(@Nullable Long asked, @Nullable String last) {
    if (asked == null || isInside(last)) return false;
    long since = SystemClock.elapsedRealtime() - asked;
    return since >= 0 && since < TWICE_MILLIS;
  }

  /** Whether the device was inside as of the {@code last} transition. */
  private static boolean isInside(@Nullable String last) {
    return last != null && !last.equals("exit");
  }

  /**
   * {@code now} with the geofences that were there before the failed add
   * back in their places, for the newest rotation; those added since (a later
   * generation than the add's) after them.
   */
  @NonNull
  private static Map<String, GeofenceSpec> inPreviousOrder(
      @NonNull Map<String, GeofenceSpec> now, @NonNull Added added) {
    long since = Collections.max(added.generationsAfter.values());
    Map<String, GeofenceSpec> result = new LinkedHashMap<>();
    for (String id : added.previous.keySet()) {
      GeofenceSpec spec = now.get(id);
      if (spec != null && generation(id) <= since) result.put(id, spec);
    }
    for (Map.Entry<String, GeofenceSpec> e : now.entrySet()) {
      if (!result.containsKey(e.getKey())) result.put(e.getKey(), e.getValue());
    }
    return result;
  }

  /**
   * Whether {@code spec} is still the stored geofence that was checked: no
   * add or remove changed it since ({@code checked} holds the number of its
   * content then). Added again with the same content, it is.
   */
  private static boolean unchanged(
      @NonNull GeofenceSpec spec,
      @NonNull Map<String, Long> checked,
      @NonNull Map<String, GeofenceSpec> stored) {
    Long content = checked.get(spec.id);
    return content != null && content == content(spec.id) && stored.containsKey(spec.id);
  }

  /** Whether {@code spec} is {@link #unchanged} and registered. */
  private static boolean stillRegistered(
      @NonNull GeofenceSpec spec,
      @NonNull Map<String, Long> checked,
      @NonNull Map<String, GeofenceSpec> stored,
      @NonNull Set<String> monitored) {
    return unchanged(spec, checked, stored) && monitored.contains(spec.id);
  }

  /** Forgets the geofences with {@code ids} and unregisters them. */
  static void remove(
      @NonNull Context context,
      @NonNull List<String> ids,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    inTurn(
        result,
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          Map<String, GeofenceSpec> geofences = store.geofences();
          // Removed from the store first: a geofence the system still reports
          // is ignored.
          for (String id : ids) geofences.remove(id);
          store.putGeofences(geofences);
          forget(ids);
          if (unavailableReason(context) != null) {
            // Registered again from the start once the system can be used.
            store.markStale();
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          if (store.stale() != 0) {
            // The registrations are not known: only these are unregistered.
            // Registering the others from the start is left to the next
            // change or app start, so that a removal does not fail on them
            // (without permission, or with location off).
            List<String> unregister = new ArrayList<>(ids);
            for (String id : ids) unregister.add(watchId(id));
            turn.onTimeout(store::markStale);
            // Removed either way: the next change registers from the start.
            removeIds(
                context,
                unregister,
                (code, fields) -> end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject()));
            return;
          }
          position(
              context,
              needsPosition(store, geofences.size()),
              position ->
                  syncNow(
                      context,
                      turn,
                      position,
                      false,
                      (code, fields) -> {
                        // Removed also when the others cannot be registered
                        // without permission or with location off: the removed
                        // ones are unregistered, and the next change registers
                        // the others as chosen.
                        boolean removed =
                            code == WhereaboutsGeofenceBridge.PERMISSION_MISSING
                                || code == WhereaboutsGeofenceBridge.UNAVAILABLE;
                        if (removed) {
                          end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
                        } else {
                          end.finish(code, fields);
                        }
                      }));
        });
  }

  /** Forgets every geofence and unregisters them all. */
  static void removeAll(
      @NonNull Context context, @NonNull WhereaboutsGeofenceBridge.Result result) {
    inTurn(
        result,
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          forget(store.geofences().keySet());
          store.putGeofences(new LinkedHashMap<>());
          if (unavailableReason(context) != null) {
            store.markStale();
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          WhereaboutsGeofenceBridge.Result removed =
              (code, fields) -> {
                if (!turn.isCurrent()) {
                  // Removed after the next change started: see reconcile.
                  reconcile(context);
                } else if (code == WhereaboutsGeofenceBridge.OK) {
                  // The system has nothing.
                  store.putMonitored(Collections.emptySet(), null);
                  store.clearStale(store.stale());
                } else {
                  store.markStale();
                }
                // Forgotten either way; without permission or with location
                // off the next change unregisters them, as for remove.
                boolean refused =
                    code == WhereaboutsGeofenceBridge.PERMISSION_MISSING
                        || code == WhereaboutsGeofenceBridge.UNAVAILABLE;
                if (refused) {
                  end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
                } else {
                  end.finish(code, fields);
                }
              };
          turn.onTimeout(store::markStale);
          removeEverything(context, removed);
        });
  }

  /** Unregisters every geofence of the app. */
  private static void removeEverything(
      @NonNull Context context, @NonNull WhereaboutsGeofenceBridge.Result result) {
    try {
      complete(client(context).removeGeofences(pendingIntent(context)), result);
    } catch (SecurityException e) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  /**
   * Registers the stored geofences again, without initial triggers except for
   * those that the nearest rotation left out until now: the system may have
   * dropped them (restart, update). Failures (no permission,
   * location off) are ignored: the registrations count as unknown, so the
   * next change or app start registers them from the start.
   */
  static void registerAgain(@NonNull Context context, @NonNull Runnable done) {
    inTurn(
        (code, fields) -> done.run(),
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          Map<String, GeofenceSpec> geofences = store.geofences();
          if (geofences.isEmpty()
              && store.stale() == 0
              && store.monitored().isEmpty()
              && !store.hasBoundary()) {
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          if (unavailableReason(context) != null) {
            store.markStale();
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          if (refusal(context) != null) {
            // As in syncNow: the removed geofences are unregistered, and the
            // next change registers the others from the start.
            store.markStale();
            unregisterRemoved(
                context,
                turn,
                store,
                () -> end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject()));
            return;
          }
          position(
              context,
              needsPosition(store, geofences.size()),
              position -> syncNow(context, turn, position, true, end));
        });
  }

  /** Sets the rotation mode and chooses the monitored geofences again. */
  static void setRotation(
      @NonNull Context context,
      @NonNull String mode,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    inTurn(
        result,
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          int count = store.geofences().size();
          if (mode.equals(Rotation.NONE) && count > SYSTEM_LIMIT) {
            end.finish(
                WhereaboutsGeofenceBridge.LIMIT,
                WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
            return;
          }
          store.putRotation(mode);
          if (count == 0 || unavailableReason(context) != null) {
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          if (refusal(context) != null) {
            // Without permission, or with location or Google Location
            // Accuracy off, the setting is kept and the geofences are chosen
            // with the next change, as without Google Play services.
            end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
            return;
          }
          position(
              context,
              needsPosition(store, count),
              position ->
                  syncNow(
                      context,
                      turn,
                      position,
                      false,
                      (code, fields) -> {
                        // Also when location or the permission goes off
                        // meanwhile: the setting is kept and the next change
                        // chooses the geofences (from the start if Google
                        // Play services answered the refusal).
                        if (code == WhereaboutsGeofenceBridge.PERMISSION_MISSING
                            || code == WhereaboutsGeofenceBridge.UNAVAILABLE) {
                          end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
                        } else {
                          end.finish(code, fields);
                        }
                      }));
        });
  }

  /** Whether choosing needs the device's position: nearest rotation beyond the limit. */
  private static boolean needsPosition(@NonNull GeofenceStore store, int count) {
    return count > SYSTEM_LIMIT && store.rotation().equals(Rotation.NEAREST);
  }

  /**
   * Chooses the geofences again around {@code position}, in its turn, and
   * then runs {@code then}.
   */
  private static void syncQuietly(
      @NonNull Context context, @Nullable double[] position, @NonNull Runnable then) {
    inTurn(
        (code, fields) -> then.run(),
        (turn, end) -> syncNow(context, turn, position, false, end));
  }

  /** The newest position a waiting {@link #syncFirst} chooses around, or null. */
  @Nullable private static double[] boundaryPosition;

  /** What runs once the waiting {@link #syncFirst} is done. */
  private static final List<Runnable> boundaryDone = new ArrayList<>();

  /**
   * {@link #syncQuietly} before the other waiting changes: after leaving the
   * boundary, while the broadcast is still kept open. One that is waiting
   * already chooses around the newer position instead.
   */
  private static void syncFirst(
      @NonNull Context context, @NonNull double[] position, @NonNull Runnable then) {
    boolean waiting = boundaryPosition != null;
    boundaryPosition = position;
    boundaryDone.add(then);
    if (waiting) return;
    List<Runnable> done = new ArrayList<>();
    inTurnFirst(
        (code, fields) -> {
          for (Runnable r : done) r.run();
        },
        (turn, end) -> {
          double[] around = boundaryPosition;
          done.addAll(boundaryDone);
          boundaryPosition = null;
          boundaryDone.clear();
          syncNow(context, turn, around, false, end);
        });
  }

  /**
   * After a change ended once the next one had started (it ran out of time),
   * what the system has registered is not known: the registrations are
   * marked unknown, and a change of its own registers them from the start
   * (see {@link #syncNow}).
   */
  private static void reconcile(@NonNull Context context) {
    new GeofenceStore(context).markStale();
    inTurn(
        (code, fields) -> {},
        (turn, end) -> {
          GeofenceStore store = new GeofenceStore(context);
          position(
              context,
              needsPosition(store, store.geofences().size()),
              position ->
                  syncNow(
                      context,
                      turn,
                      position,
                      Collections.emptySet(),
                      Collections.emptySet(),
                      Collections.emptySet(),
                      false,
                      // Not again if this too runs out of time: the
                      // registrations stay marked unknown for the next
                      // change or app start.
                      false,
                      end));
        });
  }

  private static void syncNow(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @Nullable double[] position,
      boolean again,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    syncNow(
        context,
        turn,
        position,
        Collections.emptySet(),
        Collections.emptySet(),
        Collections.emptySet(),
        again,
        true,
        result);
  }

  /**
   * Registers the geofences that {@link Rotation} chooses and unregisters the
   * others, in {@code turn}. Stores nothing once the turn is over: then the
   * registrations are put in order again ({@link #reconcile}). When the
   * registrations are not known (marked by {@link GeofenceStore#markStale}),
   * it starts from the start: unregisters everything and registers the
   * chosen geofences, those not just added without initial triggers. Without
   * permission or with location off it only unregisters the removed geofences
   * and fails.
   *
   * @param fresh ids registered again even if already registered, with their
   *     own initialTrigger: geofences the app has just added.
   * @param same ids the app has just added again with the same content:
   *     registered again too, asking for what was not reported yet.
   * @param restored ids registered again even if already registered, without
   *     an initial trigger: geofences put back after a failed add.
   * @param again when true, the system may have dropped the registrations
   *     (restart, update): every chosen geofence is registered, without an
   *     initial trigger unless the nearest rotation left it out until now,
   *     and the others recorded are unregistered. On failure the
   *     registrations count as not known.
   * @param reconcileWhenLate whether to {@link #reconcile} when the turn ran
   *     out of time; otherwise the registrations are only marked unknown.
   */
  private static void syncNow(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @Nullable double[] position,
      @NonNull Set<String> fresh,
      @NonNull Set<String> same,
      @NonNull Set<String> restored,
      boolean again,
      boolean reconcileWhenLate,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (!turn.isCurrent()) {
      // Ran out of time before registering anything (waiting for a
      // position): the next change registers from the start what the store
      // has now.
      new GeofenceStore(context).markStale();
      result.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject());
      return;
    }
    GeofenceStore store = new GeofenceStore(context);
    Refusal refusal = refusal(context);
    if (refusal != null) {
      // Nothing could be registered: unregistering the chosen geofences first
      // would leave them unregistered, so only the removed ones are; the
      // next change chooses the others from what is recorded. When the
      // system may have lost some (after a restart, or a failed add that may
      // have replaced some before the put back), it registers from the start.
      if (again || !restored.isEmpty()) store.markStale();
      unregisterRemoved(context, turn, store, () -> result.finish(refusal.code, refusal.fields));
      return;
    }
    Map<String, GeofenceSpec> all = store.geofences();
    String mode = store.rotation();
    boolean nearest = mode.equals(Rotation.NEAREST);
    // Where the device is now, as far as known, not where it was.
    double[] known = position;
    if (position == null && nearest) position = store.lastCenter();
    Set<String> heldNow = store.heldExits();
    Map<String, GeofenceSpec> watches = watched(all.values(), heldNow);
    Set<String> first = new HashSet<>();
    for (GeofenceSpec spec : watches.values()) first.add(spec.id);
    Map<String, String> last = store.lastTransitions();
    Set<String> entered = new HashSet<>(last.keySet());
    entered.removeIf(id -> "exit".equals(last.get(id)));
    Rotation.Selection selection =
        Rotation.select(all.values(), SYSTEM_LIMIT, position, mode, first, entered);
    watches.values().removeIf(spec -> !selection.ids.contains(spec.id));
    int free = SYSTEM_LIMIT - selection.ids.size() - (selection.boundary == null ? 0 : 1);
    List<String> tooMany = new ArrayList<>(watches.keySet());
    tooMany.subList(0, Math.min(Math.max(free, 0), tooMany.size())).clear();
    watches.keySet().removeAll(tooMany);
    long stale = store.stale();
    boolean unknown = stale != 0;
    // If the system does not answer in time, what it has is not known.
    turn.onTimeout(store::markStale);
    boolean resync = again || unknown;
    // Marked first, so that a failure leaves the registrations unknown.
    long mark = resync && stale == 0 ? store.markStale() : stale;
    Set<String> recorded = store.monitored();
    // Those left out until now stay in the store until they are registered.
    Set<String> leftOut = nearest ? store.leftOut() : new HashSet<>();
    leftOut.removeAll(fresh);
    Set<String> leftOutNow = new LinkedHashSet<>();
    if (nearest) {
      for (GeofenceSpec spec : all.values()) {
        if (selection.ids.contains(spec.id)) continue;
        // Otherwise the device may have been inside all along.
        if (leftOut.contains(spec.id)
            || "exit".equals(last.get(spec.id))
            || (spec.initialTrigger && !isInside(last.get(spec.id)))
            || (known != null && Rotation.edge(spec, known[0], known[1]) > 0)) {
          leftOutNow.add(spec.id);
        }
      }
    }
    leftOut.addAll(leftOutNow);
    store.putLeftOut(leftOut);
    // What is registered and need not be again.
    Set<String> current = resync ? new HashSet<>() : recorded;

    // When unknown, everything is unregistered instead.
    List<String> gone = new ArrayList<>();
    if (!unknown) {
      for (String id : recorded) {
        if (!selection.ids.contains(id) && !watches.containsKey(id)) gone.add(id);
      }
      if (store.hasBoundary() && selection.boundary == null) gone.add(Rotation.BOUNDARY_ID);
    }
    // By initial trigger, those with INITIAL before those without one.
    Map<Integer, List<Geofence>> groups = new TreeMap<>(Collections.reverseOrder());
    boolean lastChanged = false;
    Map<String, Long> enterAsked = store.enterAsked();
    boolean enterAskedChanged = false;
    for (String id : selection.ids) {
      GeofenceSpec spec = all.get(id);
      if (spec == null) continue;
      int trigger;
      if (fresh.contains(id)) {
        trigger = spec.initialTrigger && !again ? INITIAL : 0;
      } else if (leftOut.contains(id) && !isInside(last.get(id))) {
        // Chosen now by the nearest rotation: if the device is inside, that is
        // a real entry, so it is reported.
        trigger = INITIAL;
        enterAsked.put(id, SystemClock.elapsedRealtime());
        enterAskedChanged = true;
        store.putAskedAgain(id, SystemClock.elapsedRealtime());
      } else if ((resync || restored.contains(id)) && isAskedNow(enterAsked.get(id), last.get(id))) {
        trigger = INITIAL;
        store.putAskedAgain(id, SystemClock.elapsedRealtime());
      } else if (restored.contains(id)) {
        trigger = 0;
      } else if (nearest && !resync && !recorded.contains(id)) {
        // The same for one whose exit did not come. When registering from
        // the start, or chosen by another mode, nothing is reported.
        trigger = INITIAL;
        lastChanged |= last.remove(id) != null;
        enterAsked.put(id, SystemClock.elapsedRealtime());
        enterAskedChanged = true;
      } else if (same.contains(id)) {
        trigger =
            triggerAgain(
                store,
                spec,
                last.get(id),
                heldNow.contains(id),
                enterAsked.containsKey(id),
                current.contains(id));
        if (trigger == AS_IS) continue;
      } else if (!current.contains(id)) {
        trigger = 0;
      } else {
        continue;
      }
      // Before the system answers: the enter may come first.
      if (trigger == INITIAL) unanswered.add(id);
      groups.computeIfAbsent(trigger, t -> new ArrayList<>()).add(build(spec));
    }
    List<Geofence> watch = new ArrayList<>();
    for (Map.Entry<String, GeofenceSpec> wanted : watches.entrySet()) {
      GeofenceSpec spec = wanted.getValue();
      HeldBack before = heldBackLast.get(spec.id);
      // Added again (not right after it was held back): not larger than needed.
      boolean isAdded =
          same.contains(spec.id) && (before == null || !before.isWithin(AS_IS_MILLIS));
      if (isAdded) heldBackLast.remove(spec.id);
      if (isAdded || !current.contains(wanted.getKey()) || !watching.contains(wanted.getKey())) {
        watch.add(watch(spec));
      }
    }
    if (lastChanged) store.putLastTransitions(last);
    if (enterAskedChanged) store.putEnterAsked(enterAsked);
    List<Geofence> boundary = new ArrayList<>();
    if (selection.boundary != null) {
      Rotation.Boundary b = selection.boundary;
      boundary.add(
          new Geofence.Builder()
              .setRequestId(Rotation.BOUNDARY_ID)
              .setCircularRegion(b.latitude, b.longitude, (float) b.radius)
              .setExpirationDuration(Geofence.NEVER_EXPIRE)
              .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_EXIT)
              .build());
    }
    // What is registered so far. When a step fails, this is stored, so that
    // the next change starts from what the system has.
    Set<String> registered = store.monitored();
    boolean[] boundaryRegistered = {store.hasBoundary()};
    Runnable late =
        () -> {
          if (reconcileWhenLate) {
            reconcile(context);
          } else {
            store.markStale();
          }
        };
    WhereaboutsGeofenceBridge.Result failed =
        (code, fields) -> {
          if (turn.isCurrent()) {
            store.putMonitored(registered, boundaryRegistered[0]);
            // Google Play services answered that geofencing is not available
            // or not permitted (location changed during the turn): its
            // documentation says to register the geofences again, which the
            // next change does once location is back.
            if (code == WhereaboutsGeofenceBridge.UNAVAILABLE
                || code == WhereaboutsGeofenceBridge.PERMISSION_MISSING) {
              store.markStale();
            }
          } else {
            late.run();
          }
          result.finish(code, fields);
        };
    WhereaboutsGeofenceBridge.Result removed =
        (code, fields) -> {
          if (code != WhereaboutsGeofenceBridge.OK) {
            failed.finish(code, fields);
            return;
          }
          if (unknown) {
            registered.clear();
            boundaryRegistered[0] = false;
          } else {
            registered.removeAll(gone);
            watching.removeAll(gone);
            if (gone.contains(Rotation.BOUNDARY_ID)) boundaryRegistered[0] = false;
          }
          if (!turn.isCurrent()) {
            // Out of time: no more changes after the next one started.
            failed.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject());
            return;
          }
          // Not monitored, so far away: no exit is held back any more.
          Set<String> held = store.heldExits();
          if (held.retainAll(selection.ids)) store.putHeldExits(held);
          addGroups(
              context,
              turn,
              groups.entrySet().iterator(),
              (trigger, id) -> {
                registered.add(id);
                if (fresh.contains(id) || same.contains(id)) {
                  registeredForAdd(all.get(id), trigger);
                } else {
                  asIsUntil.remove(id);
                }
              },
              (code2, fields2) -> {
                if (code2 != WhereaboutsGeofenceBridge.OK) {
                  failed.finish(code2, fields2);
                  return;
                }
                // With an initial exit: a device already outside (the position
                // was out of date) chooses again at once.
                addGroup(
                    context,
                    boundary,
                    GeofencingRequest.INITIAL_TRIGGER_EXIT,
                    (code3, fields3) -> {
                      if (code3 != WhereaboutsGeofenceBridge.OK) {
                        failed.finish(code3, fields3);
                        return;
                      }
                      if (!turn.isCurrent()) {
                        late.run();
                        result.finish(code3, fields3);
                        return;
                      }
                      Set<String> chosen = new LinkedHashSet<>(selection.ids);
                      // Also when refused below: the system may have an earlier
                      // one. (Whether to register it goes by `watching`.)
                      chosen.addAll(watches.keySet());
                      Set<String> asked = new HashSet<>();
                      for (Geofence g : watch) asked.add(g.getRequestId());
                      // Before the answer: its exit may come first.
                      watching.addAll(asked);
                      store.putMonitored(chosen, selection.boundary);
                      store.putLeftOut(leftOutNow);
                      if (resync) store.clearStale(mark);
                      // Last, and on their own: the geofences do not depend on
                      // them. When refused (other code of the app may use the
                      // regions), the next change tries again. The exit is
                      // asked for: the device may have gone on meanwhile.
                      addGroup(
                          context,
                          watch,
                          GeofencingRequest.INITIAL_TRIGGER_EXIT,
                          (code4, fields4) -> {
                            if (code4 != WhereaboutsGeofenceBridge.OK) watching.removeAll(asked);
                            if (!turn.isCurrent()) {
                              late.run();
                            } else if (code4 == WhereaboutsGeofenceBridge.UNAVAILABLE
                                || code4 == WhereaboutsGeofenceBridge.PERMISSION_MISSING) {
                              // As in failed.
                              store.markStale();
                            }
                            result.finish(code3, fields3);
                          });
                    });
              });
        };
    if (unknown) {
      removeEverything(context, removed);
    } else {
      removeIds(context, gone, removed);
    }
  }

  /** The failure the system gives for registrations it refuses. */
  private static final class Refusal {
    final int code;
    @NonNull final JSONObject fields;

    Refusal(int code, @NonNull JSONObject fields) {
      this.code = code;
      this.fields = fields;
    }
  }

  /**
   * The failure the system would give for registrations now, or null if it
   * takes them: no permission, location off, or Google Location Accuracy off
   * (the network provider disabled).
   */
  @Nullable
  private static Refusal refusal(@NonNull Context context) {
    // In the order the bridge checks an add.
    if (!WhereaboutsGeofenceBridge.serviceEnabled(context)) {
      return new Refusal(WhereaboutsGeofenceBridge.UNAVAILABLE, serviceDisabled());
    }
    String missing = WhereaboutsGeofenceBridge.missingPermission(context);
    return missing == null
        ? null
        : new Refusal(
            WhereaboutsGeofenceBridge.PERMISSION_MISSING,
            WhereaboutsGeofenceBridge.permission(missing));
  }

  /**
   * Unregisters the registered geofences that are no longer stored (removed),
   * and then runs {@code then}. When that fails they stay recorded, so that a
   * later change unregisters them.
   */
  private static void unregisterRemoved(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @NonNull GeofenceStore store,
      @NonNull Runnable then) {
    Set<String> recorded = store.monitored();
    Map<String, GeofenceSpec> all = store.geofences();
    List<String> removed = new ArrayList<>();
    Set<String> watches = watched(all.values(), store.heldExits()).keySet();
    for (String id : recorded) if (!all.containsKey(id) && !watches.contains(id)) removed.add(id);
    if (removed.isEmpty()) {
      then.run();
      return;
    }
    turn.onTimeout(store::markStale);
    removeIds(
        context,
        removed,
        (code, fields) -> {
          if (!turn.isCurrent()) {
            store.markStale();
          } else if (code == WhereaboutsGeofenceBridge.OK) {
            Set<String> left = store.monitored();
            left.removeAll(removed);
            store.putMonitored(left, store.hasBoundary());
          }
          then.run();
        });
  }

  @NonNull
  private static JSONObject serviceDisabled() {
    return WhereaboutsGeofenceBridge.put(
        WhereaboutsGeofenceBridge.message(
            "Geofencing is not available: location is off, or Google Location Accuracy is off."),
        "reason",
        "serviceDisabled");
  }

  private static void removeIds(
      @NonNull Context context,
      @NonNull List<String> ids,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (ids.isEmpty()) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    try {
      complete(client(context).removeGeofences(ids), result);
    } catch (SecurityException e) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  /**
   * Registers the geofences of {@code groups}, by initial trigger, one group
   * after the other in {@code turn}; {@code registered} gets each trigger and
   * id.
   */
  private static void addGroups(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @NonNull Iterator<Map.Entry<Integer, List<Geofence>>> groups,
      @NonNull BiConsumer<Integer, String> registered,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (!groups.hasNext()) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    Map.Entry<Integer, List<Geofence>> group = groups.next();
    int changes = locationChanges;
    addGroup(
        context,
        group.getValue(),
        group.getKey(),
        (code, fields) -> {
          if (code != WhereaboutsGeofenceBridge.OK) {
            result.finish(code, fields);
            return;
          }
          for (Geofence g : group.getValue()) {
            registered.accept(group.getKey(), g.getRequestId());
            // Location changed meanwhile: perhaps dropped already.
            if (changes != locationChanges) asIsUntil.remove(g.getRequestId());
          }
          if (!turn.isCurrent()) {
            result.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject());
            return;
          }
          addGroups(context, turn, groups, registered, result);
        });
  }

  private static void addGroup(
      @NonNull Context context,
      @NonNull List<Geofence> geofences,
      int initialTrigger,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (geofences.isEmpty()) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    GeofencingRequest request =
        new GeofencingRequest.Builder()
            .setInitialTrigger(initialTrigger)
            .addGeofences(geofences)
            .build();
    try {
      complete(client(context).addGeofences(request, pendingIntent(context)), result);
    } catch (SecurityException e) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  /** Receives a position, or null. */
  interface PositionCallback {
    void onPosition(@Nullable double[] position);
  }

  /**
   * The last known position, when {@code needed} (rotation). Without one, a
   * new position is asked for, and once it comes the geofences are chosen
   * again with it.
   */
  @SuppressLint("MissingPermission")
  private static void position(
      @NonNull Context context, boolean needed, @NonNull PositionCallback callback) {
    if (!needed) {
      callback.onPosition(null);
      return;
    }
    try {
      positions
          .apply(context)
          .getLastLocation()
          .addOnCompleteListener(
              t -> {
                Location l = t.isSuccessful() ? t.getResult() : null;
                if (l != null) {
                  callback.onPosition(new double[] {l.getLatitude(), l.getLongitude()});
                  return;
                }
                callback.onPosition(null);
                freshPosition(
                    context,
                    Priority.PRIORITY_BALANCED_POWER_ACCURACY,
                    POSITION_MILLIS,
                    fix -> {
                      if (fix != null) {
                        syncQuietly(
                            context, new double[] {fix.getLatitude(), fix.getLongitude()}, () -> {});
                      }
                    });
              });
    } catch (RuntimeException e) {
      callback.onPosition(null);
    }
  }

  /** Receives a fix, or null. */
  interface FixCallback {
    void onFix(@Nullable Location fix);
  }

  @SuppressLint("MissingPermission")
  private static void freshPosition(
      @NonNull Context context, int priority, long durationMillis, @NonNull FixCallback callback) {
    CurrentLocationRequest request =
        new CurrentLocationRequest.Builder()
            .setPriority(priority)
            .setDurationMillis(durationMillis)
            .setMaxUpdateAgeMillis(0)
            .build();
    try {
      positions
          .apply(context)
          .getCurrentLocation(request, null)
          .addOnCompleteListener(t -> callback.onFix(t.isSuccessful() ? t.getResult() : null));
    } catch (RuntimeException e) {
      callback.onFix(null);
    }
  }

  /** Receives the events of a broadcast, without {@code seq}; possibly none. */
  interface EventsCallback {
    void onEvents(@NonNull List<JSONObject> events);
  }

  /**
   * Handles a broadcast from Google Play services: chooses the geofences
   * again when the device left the boundary, checks exits with the
   * geofences' exit checks, and passes on one event for each triggering
   * geofence that is still stored and reports the transition. An enter of a
   * geofence whose exit was held back is not passed on: the device counted as
   * inside. {@code callback} is called once, without waiting for the
   * registrations to change; {@code hold} keeps the broadcast open for them.
   */
  static void handle(
      @NonNull Context context,
      @NonNull Intent intent,
      @NonNull Delivery.Hold hold,
      @NonNull EventsCallback callback) {
    GeofencingEvent event = GeofencingEvent.fromIntent(intent);
    // An error (GEOFENCE_NOT_AVAILABLE) means that the geofences must be
    // registered again, as the documentation of Google Play services says:
    // the next change, app start or device restart registers them from the
    // start.
    if (event != null && event.hasError()) new GeofenceStore(context).markStale();
    if (event == null || event.hasError()) {
      callback.onEvents(Collections.emptyList());
      return;
    }
    String transition =
        switch (event.getGeofenceTransition()) {
          case Geofence.GEOFENCE_TRANSITION_ENTER -> "enter";
          case Geofence.GEOFENCE_TRANSITION_EXIT -> "exit";
          case Geofence.GEOFENCE_TRANSITION_DWELL -> "dwell";
          default -> null;
        };
    List<Geofence> triggering = event.getTriggeringGeofences();
    if (transition == null || triggering == null) {
      callback.onEvents(Collections.emptyList());
      return;
    }
    Location location = event.getTriggeringLocation();
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> stored = store.geofences();
    Set<String> held = store.heldExits();
    Map<String, String> last = store.lastTransitions();
    Map<String, GeofenceSpec> watches = watched(stored.values(), held);
    boolean heldChanged = false;
    boolean boundary = false;
    List<GeofenceSpec> report = new ArrayList<>();
    List<GeofenceSpec> check = new ArrayList<>();
    Map<String, Long> checked = new HashMap<>();
    for (Geofence g : triggering) {
      if (Rotation.BOUNDARY_ID.equals(g.getRequestId())) {
        boundary = true;
        continue;
      }
      // The circle of an exit held back: an exit of its geofence. (Null when
      // it is no longer held back.)
      GeofenceSpec watch = watches.get(g.getRequestId());
      GeofenceSpec spec = watch != null ? watch : stored.get(g.getRequestId());
      if (spec == null) continue;
      unanswered.remove(spec.id);
      if (watch != null) {
        watching.remove(g.getRequestId());
        HeldBack before = heldBackLast.get(spec.id);
        if (before != null) before.left = before.isWithin(AT_ONCE_MILLIS);
        // Reported, or to be checked, with the same broadcast; or a check runs,
        // which registers the circle again if it holds the exit back.
        if (!held.contains(spec.id) || checked.containsKey(spec.id)) continue;
        if (isChecking(spec.id) && !surelyOutside(spec, location)) continue;
        // The system may report the exit of the geofence itself now too.
        store.putAskedAgain(spec.id, SystemClock.elapsedRealtime());
      }
      if (transition.equals("enter") && isChecking(spec.id)) {
        // Back inside before the check was done: neither is reported, unless
        // the app was told last that the device is outside.
        checking.remove(spec.id);
        if (held.remove(spec.id)) heldChanged = true;
        heldBackLast.remove(spec.id);
        if (!"exit".equals(last.get(spec.id))) {
          dwellStarts(spec);
          countsAsInside(last, spec.id);
          continue;
        }
      }
      boolean endsHeld = transition.equals("enter") && held.contains(spec.id);
      if (!endsHeld && receivedTwice(store, spec.id, transition, last.get(spec.id))) {
        // Settles a check that runs, which may get no position.
        if (!transition.equals("exit") || !isChecking(spec.id) || !surelyOutside(spec, location)) {
          continue;
        }
      }
      if (transition.equals("exit")) {
        asIsUntil.remove(spec.id);
      } else if (transition.equals("enter")) {
        dwellStarts(spec);
      }
      // (With a margin, an exit stays held back until it is reported, also
      // when the process ends during the check.)
      boolean stays = transition.equals("exit") && spec.checkMargin > 0;
      if (!transition.equals("dwell") && !stays && held.remove(spec.id)) {
        heldChanged = true;
        // Back inside after an exit that was held back: not reported.
        if (transition.equals("enter")) {
          heldBackLast.remove(spec.id);
          countsAsInside(last, spec.id);
          continue;
        }
      }
      if (transition.equals("exit")
          && spec.exit
          && spec.checkExit
          && !surelyOutside(spec, location)) {
        check.add(spec);
        checked.put(spec.id, content(spec.id));
        continue;
      }
      if (transition.equals("exit")) {
        checking.remove(spec.id);
        if (held.remove(spec.id)) heldChanged = true;
        heldBackLast.remove(spec.id);
      }
      last.put(spec.id, transition);
      if (spec.reports(transition)) report.add(spec);
    }
    if (heldChanged) store.putHeldExits(held);
    store.putLastTransitions(last);
    boolean ended = false;
    boolean missing = false;
    for (Map.Entry<String, GeofenceSpec> watch : watches.entrySet()) {
      String id = watch.getValue().id;
      if (!held.contains(id)) {
        ended = true;
      } else if (!lookedForHeld && !checked.containsKey(id) && !isChecking(id)) {
        missing |= !watching.contains(watch.getKey());
      }
    }
    lookedForHeld = true;
    if (ended || missing) syncWatches(context, hold, location);
    if (boundary) {
      // Chooses again meanwhile; the events do not wait for it.
      hold.keep();
      if (location != null) {
        syncFirst(
            context, new double[] {location.getLatitude(), location.getLongitude()}, hold::done);
      } else {
        freshPosition(
            context,
            Priority.PRIORITY_BALANCED_POWER_ACCURACY,
            POSITION_MILLIS,
            fix -> {
              if (fix == null) {
                hold.done();
              } else {
                syncFirst(
                    context, new double[] {fix.getLatitude(), fix.getLongitude()}, hold::done);
              }
            });
      }
    }
    confirm(context, hold, check, checked, location, report, transition, callback);
  }

  /** The device did not leave after all: a dwell that came still holds. */
  private static void countsAsInside(@NonNull Map<String, String> last, @NonNull String id) {
    if (!"dwell".equals(last.get(id))) last.put(id, "enter");
  }

  private static boolean surelyOutside(@NonNull GeofenceSpec spec, @Nullable Location l) {
    return l != null
        && l.hasAccuracy()
        && Rotation.surelyOutside(spec, l.getLatitude(), l.getLongitude(), l.getAccuracy());
  }

  /**
   * Checks the exits in {@code check} with a new precise position: reported
   * when it is past the margin outside the region, or when no position comes
   * and {@code reportIfUnknown} is set. Otherwise the exit is held back: the
   * device counts as inside, and the geofence is registered again so that the
   * system reports the next transition. With a margin, the device may be
   * outside already: {@link #watch} tells when it goes on.
   */
  private static void confirm(
      @NonNull Context context,
      @NonNull Delivery.Hold hold,
      @NonNull List<GeofenceSpec> check,
      @NonNull Map<String, Long> checked,
      @Nullable Location trigger,
      @NonNull List<GeofenceSpec> report,
      @NonNull String transition,
      @NonNull EventsCallback callback) {
    if (check.isEmpty()) {
      callback.onEvents(events(report, transition, trigger));
      return;
    }
    long timeout = 0;
    Map<String, Check> running = new HashMap<>();
    for (GeofenceSpec spec : check) {
      timeout = Math.max(timeout, spec.checkTimeoutMillis);
      running.put(spec.id, new Check(spec.id));
    }
    checking.putAll(running);
    freshPosition(
        context,
        Priority.PRIORITY_HIGH_ACCURACY,
        timeout,
        fix -> {
          List<GeofenceSpec> confirmed = new ArrayList<>();
          List<GeofenceSpec> rearm = new ArrayList<>();
          GeofenceStore store = new GeofenceStore(context);
          Map<String, GeofenceSpec> stored = store.geofences();
          Set<String> held = store.heldExits();
          Map<String, String> last = store.lastTransitions();
          boolean ended = false;
          boolean watch = false;
          for (GeofenceSpec spec : check) {
            if (!checking.remove(spec.id, running.get(spec.id))) continue;
            boolean outside =
                fix == null
                    ? spec.reportIfUnknown
                    : Rotation.outside(spec, fix.getLatitude(), fix.getLongitude());
            if (outside) {
              // Not reported when removed or replaced meanwhile.
              if (!unchanged(spec, checked, stored)) continue;
              confirmed.add(spec);
              heldBackLast.remove(spec.id);
              ended |= held.remove(spec.id);
            } else if (unchanged(spec, checked, stored) && !"exit".equals(last.get(spec.id))) {
              // Otherwise removed or replaced meanwhile, or the app was told
              // last that the device is outside: nothing to hold back. (rearm
              // drops it if it is no longer monitored then.)
              held.add(spec.id);
              rearm.add(spec);
              heldBack(spec, trigger);
              watch |= spec.checkMargin > 0;
            }
          }
          if (ended || !rearm.isEmpty()) store.putHeldExits(held);
          if (!rearm.isEmpty()) rearm(context, hold, rearm, checked);
          for (GeofenceSpec spec : confirmed) last.put(spec.id, transition);
          // The device counts as inside.
          for (GeofenceSpec spec : rearm) countsAsInside(last, spec.id);
          store.putLastTransitions(last);
          if (ended || watch) syncWatches(context, hold, fix != null ? fix : trigger);
          List<JSONObject> events = events(report, transition, trigger);
          events.addAll(events(confirmed, transition, fix != null ? fix : trigger));
          callback.onEvents(events);
        });
  }

  /** Entered: the dwell time runs, which registering it again would restart. */
  private static void dwellStarts(@NonNull GeofenceSpec spec) {
    if (spec.dwellMillis <= 0) return;
    long until = SystemClock.elapsedRealtime() + dwellMillis(spec) + AS_IS_MILLIS;
    asIsUntil.merge(spec.id, until, Math::max);
  }

  /**
   * Registers the geofences whose exits were held back again, without an
   * initial trigger: the system reports the next transition, an exit (checked
   * again) or an enter (not reported, since the device counts as inside).
   * In turn with the other changes, and only those still stored as they were
   * and registered.
   */
  private static void rearm(
      @NonNull Context context,
      @NonNull Delivery.Hold hold,
      @NonNull List<GeofenceSpec> specs,
      @NonNull Map<String, Long> checked) {
    hold.keep();
    Serial.run(
        turn -> {
          boolean[] released = {false};
          Runnable release =
              () -> {
                if (released[0]) return;
                released[0] = true;
                hold.done();
              };
          // Also when the system never answers.
          turn.onTimeout(release);
          GeofenceStore store = new GeofenceStore(context);
          Map<String, GeofenceSpec> stored = store.geofences();
          Set<String> monitored = store.monitored();
          List<Geofence> geofences = new ArrayList<>();
          Set<String> held = store.heldExits();
          boolean heldChanged = false;
          for (GeofenceSpec spec : specs) {
            if (stillRegistered(spec, checked, stored, monitored)) {
              geofences.add(build(spec));
              asIsUntil.remove(spec.id);
            } else if ((!stored.containsKey(spec.id) || !monitored.contains(spec.id))
                && held.remove(spec.id)) {
              // Removed, or no longer monitored: nothing is held back. (One
              // replaced meanwhile had its held exit cleared by the add.)
              heldChanged = true;
            }
          }
          if (heldChanged) store.putHeldExits(held);
          turn.onTimeout(store::markStale);
          addGroup(
              context,
              geofences,
              0,
              (code, fields) -> {
                try {
                  // Registered after the next change started: what the
                  // system has is not known.
                  if (!turn.isCurrent()) store.markStale();
                  turn.end();
                } finally {
                  release.run();
                }
              });
        });
  }

  @NonNull
  private static List<JSONObject> events(
      @NonNull List<GeofenceSpec> specs,
      @NonNull String transition,
      @Nullable Location l) {
    JSONObject location = location(l);
    long now = System.currentTimeMillis();
    List<JSONObject> result = new ArrayList<>();
    for (GeofenceSpec spec : specs) {
      try {
        JSONObject e =
            new JSONObject()
                .put("id", spec.id)
                .put("transition", transition)
                .put("timestamp", now);
        if (location != null) e.put("location", location);
        result.add(e);
      } catch (JSONException ignored) {
        // Only thrown for invalid numbers.
      }
    }
    return result;
  }

  @Nullable
  private static JSONObject location(@Nullable Location l) {
    if (l == null) return null;
    try {
      return new JSONObject()
          .put("latitude", l.getLatitude())
          .put("longitude", l.getLongitude())
          .put("accuracy", l.hasAccuracy() ? (Object) (double) l.getAccuracy() : JSONObject.NULL)
          .put("timestamp", l.getTime());
    } catch (JSONException e) {
      return null;
    }
  }

  @NonNull
  private static Geofence build(@NonNull GeofenceSpec spec) {
    // Both, also when not reported to the app: to know where the device is
    // when the geofence is added again.
    int transitions = Geofence.GEOFENCE_TRANSITION_ENTER | Geofence.GEOFENCE_TRANSITION_EXIT;
    Geofence.Builder builder =
        new Geofence.Builder()
            .setRequestId(spec.id)
            .setCircularRegion(spec.latitude, spec.longitude, (float) spec.radius)
            .setExpirationDuration(Geofence.NEVER_EXPIRE);
    if (spec.dwellMillis > 0) {
      transitions |= Geofence.GEOFENCE_TRANSITION_DWELL;
      builder.setLoiteringDelay(dwellMillis(spec));
    }
    return builder.setTransitionTypes(transitions).build();
  }

  @NonNull
  private static GeofencingClient client(@NonNull Context context) {
    return geofencing.apply(context);
  }

  /** The broadcast for {@link GeofenceReceiver}; mutable, the system adds the event. */
  @NonNull
  private static PendingIntent pendingIntent(@NonNull Context context) {
    int flags = PendingIntent.FLAG_UPDATE_CURRENT;
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags |= PendingIntent.FLAG_MUTABLE;
    Intent intent = new Intent(context, GeofenceReceiver.class);
    return PendingIntent.getBroadcast(context, 0, intent, flags);
  }

  private static void complete(
      @NonNull Task<Void> task, @NonNull WhereaboutsGeofenceBridge.Result result) {
    task.addOnCompleteListener(
        t -> {
          if (t.isSuccessful()) {
            result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
          } else {
            failed(t.getException(), result);
          }
        });
  }

  private static void failed(
      @Nullable Exception e, @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (e instanceof SecurityException) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
      return;
    }
    if (e instanceof ApiException api) {
      switch (api.getStatusCode()) {
        case GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE -> {
          result.finish(WhereaboutsGeofenceBridge.UNAVAILABLE, serviceDisabled());
          return;
        }
        case GeofenceStatusCodes.GEOFENCE_TOO_MANY_GEOFENCES -> {
          result.finish(
              WhereaboutsGeofenceBridge.LIMIT,
              WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
          return;
        }
        case GeofenceStatusCodes.GEOFENCE_INSUFFICIENT_LOCATION_PERMISSION -> {
          result.finish(
              WhereaboutsGeofenceBridge.PERMISSION_MISSING,
              WhereaboutsGeofenceBridge.permission("always"));
          return;
        }
        default -> {
          String text = GeofenceStatusCodes.getStatusCodeString(api.getStatusCode());
          result.finish(
              WhereaboutsGeofenceBridge.FAILED,
              WhereaboutsGeofenceBridge.message("Google Play services: " + text));
          return;
        }
      }
    }
    result.finish(
        WhereaboutsGeofenceBridge.FAILED,
        WhereaboutsGeofenceBridge.message(e == null ? "Geofencing failed." : e.toString()));
  }
}
