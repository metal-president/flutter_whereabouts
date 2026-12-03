package com.t_tech_app.whereabouts_geofence;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.os.Build;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.Geofence;
import com.google.android.gms.location.GeofenceStatusCodes;
import com.google.android.gms.location.GeofencingClient;
import com.google.android.gms.location.GeofencingEvent;
import com.google.android.gms.location.GeofencingRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import com.google.android.gms.tasks.Task;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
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

  private GeofenceBackend() {}

  /**
   * Which add or remove last changed each geofence, by id: an exit check
   * holds an exit back only for the geofence it checked, not for one added
   * again meanwhile.
   */
  private static final Map<String, Long> generations = new HashMap<>();

  private static long lastGeneration;

  private static void changed(@NonNull Iterable<String> ids) {
    for (String id : ids) generations.put(id, ++lastGeneration);
  }

  private static void forget(@NonNull Iterable<String> ids) {
    for (String id : ids) generations.remove(id);
  }

  private static long generation(@NonNull String id) {
    Long generation = generations.get(id);
    return generation == null ? 0 : generation;
  }

  /** {@code playServicesUnavailable} when Google Play services cannot be used, else null. */
  @Nullable
  static String unavailableReason(@NonNull Context context) {
    int status = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context);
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

  /**
   * Stores {@code specs}, replacing those with the same ids, and registers them.
   * All or none: on failure the stored geofences are put back.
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
    Map<String, GeofenceSpec> previous = store.geofences();
    Map<String, GeofenceSpec> next = new LinkedHashMap<>(previous);
    Set<String> ids = new LinkedHashSet<>();
    for (GeofenceSpec spec : specs) {
      // Moved to the end: the newest for the "newest" rotation.
      next.remove(spec.id);
      next.put(spec.id, spec);
      ids.add(spec.id);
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
    Map<String, Long> before = generations(ids);
    changed(ids);
    Map<String, Long> added = generations(ids);
    // Added again: whatever was known about being inside no longer holds.
    Set<String> held = store.heldExits();
    Set<String> wasHeld = new HashSet<>(held);
    wasHeld.retainAll(ids);
    if (held.removeAll(ids)) store.putHeldExits(held);
    // Registered before the add: those it unregisters to make room are
    // registered again quietly if it fails.
    Set<String> monitoredBefore = store.monitored();
    position(
        context,
        needsPosition(store, next.size()),
        position ->
            syncNow(
                context,
                turn,
                position,
                ids,
                Collections.emptySet(),
                false,
                true,
                (code, fields) -> {
                  if (code == WhereaboutsGeofenceBridge.OK) {
                    result.finish(code, fields);
                  } else if (turn.isCurrent()) {
                    putBack(
                        context,
                        turn,
                        position,
                        ids,
                        previous,
                        monitoredBefore,
                        wasHeld,
                        before,
                        added,
                        () -> result.finish(code, fields));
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
                                ids,
                                previous,
                                monitoredBefore,
                                wasHeld,
                                before,
                                added,
                                () -> end.finish(WhereaboutsGeofenceBridge.OK, new JSONObject())));
                  }
                }));
  }

  @NonNull
  private static Map<String, Long> generations(@NonNull Set<String> ids) {
    Map<String, Long> result = new HashMap<>();
    for (String id : ids) result.put(id, generation(id));
    return result;
  }

  /**
   * Puts back what a failed add replaced, in {@code turn}: the geofences
   * still as the add left them ({@code added}), with their exits held back
   * and their generations from {@code before}. Those registered before the
   * add ({@code monitoredBefore}) that it unregistered to make room are
   * registered again without an initial trigger too.
   */
  private static void putBack(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @Nullable double[] position,
      @NonNull Set<String> ids,
      @NonNull Map<String, GeofenceSpec> previous,
      @NonNull Set<String> monitoredBefore,
      @NonNull Set<String> wasHeld,
      @NonNull Map<String, Long> before,
      @NonNull Map<String, Long> added,
      @NonNull Runnable done) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> now = store.geofences();
    Set<String> heldNow = store.heldExits();
    Set<String> replaced = new HashSet<>();
    Set<String> removed = new HashSet<>();
    for (String id : ids) {
      Long generation = added.get(id);
      if (generation == null || generation != generation(id)) continue;
      GeofenceSpec old = previous.get(id);
      if (old != null) {
        now.put(id, old);
        replaced.add(id);
        if (wasHeld.contains(id)) heldNow.add(id);
      } else {
        now.remove(id);
        removed.add(id);
      }
    }
    // Those the add unregistered to make room (nearest rotation), still
    // stored: the device did not enter them. (After a late failure, the
    // reconcile that follows registers them all again quietly.)
    Set<String> unregistered = new HashSet<>(monitoredBefore);
    unregistered.removeAll(store.monitored());
    unregistered.removeAll(ids);
    unregistered.retainAll(now.keySet());
    store.putGeofences(inPreviousOrder(now, previous, added));
    store.putHeldExits(heldNow);
    // The same geofences as before the add.
    for (String id : replaced) {
      Long generation = before.get(id);
      if (generation == null || generation == 0) {
        generations.remove(id);
      } else {
        generations.put(id, generation);
      }
    }
    forget(removed);
    // Registered again as they were: without an initial trigger, since
    // nothing changed for them.
    Set<String> restored = new HashSet<>(replaced);
    restored.addAll(unregistered);
    syncNow(
        context,
        turn,
        position,
        Collections.emptySet(),
        restored,
        false,
        true,
        (c, f) -> done.run());
  }

  /**
   * {@code now} with the geofences that were there before the failed add
   * ({@code previous}) back in their places, for the newest rotation; those
   * added since (a later generation than the add's) after them.
   */
  @NonNull
  private static Map<String, GeofenceSpec> inPreviousOrder(
      @NonNull Map<String, GeofenceSpec> now,
      @NonNull Map<String, GeofenceSpec> previous,
      @NonNull Map<String, Long> added) {
    long since = 0;
    for (long generation : added.values()) since = Math.max(since, generation);
    Map<String, GeofenceSpec> result = new LinkedHashMap<>();
    for (String id : previous.keySet()) {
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
   * add or remove changed it since ({@code checked} holds its generation
   * then).
   */
  private static boolean unchanged(
      @NonNull GeofenceSpec spec,
      @NonNull Map<String, Long> checked,
      @NonNull Map<String, GeofenceSpec> stored) {
    Long generation = checked.get(spec.id);
    return generation != null
        && generation == generation(spec.id)
        && stored.containsKey(spec.id);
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
   * Registers the stored geofences again, without initial triggers: the
   * system may have dropped them (restart, update). Failures (no permission,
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
   * @param restored ids registered again even if already registered, without
   *     an initial trigger: geofences put back after a failed add.
   * @param again when true, the system may have dropped the registrations
   *     (restart, update): every chosen geofence is registered, without an
   *     initial trigger, and the others recorded are unregistered. On
   *     failure the registrations count as not known.
   * @param reconcileWhenLate whether to {@link #reconcile} when the turn ran
   *     out of time; otherwise the registrations are only marked unknown.
   */
  private static void syncNow(
      @NonNull Context context,
      @NonNull Serial.Turn turn,
      @Nullable double[] position,
      @NonNull Set<String> fresh,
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
    if (position == null && nearest) position = store.lastCenter();
    Rotation.Selection selection = Rotation.select(all.values(), SYSTEM_LIMIT, position, mode);
    long stale = store.stale();
    boolean unknown = stale != 0;
    // If the system does not answer in time, what it has is not known.
    turn.onTimeout(store::markStale);
    boolean resync = again || unknown;
    // Marked first, so that a failure leaves the registrations unknown.
    long mark = resync && stale == 0 ? store.markStale() : stale;
    Set<String> recorded = store.monitored();
    // What is registered and need not be again.
    Set<String> current = resync ? new HashSet<>() : recorded;

    // When unknown, everything is unregistered instead.
    List<String> gone = new ArrayList<>();
    if (!unknown) {
      for (String id : recorded) if (!selection.ids.contains(id)) gone.add(id);
      if (store.hasBoundary() && selection.boundary == null) gone.add(Rotation.BOUNDARY_ID);
    }
    List<Geofence> initial = new ArrayList<>();
    List<Geofence> quiet = new ArrayList<>();
    for (String id : selection.ids) {
      GeofenceSpec spec = all.get(id);
      if (spec == null) continue;
      if (fresh.contains(id)) {
        (spec.initialTrigger && !again ? initial : quiet).add(build(spec));
      } else if (restored.contains(id)) {
        quiet.add(build(spec));
      } else if (!current.contains(id)) {
        // Chosen now by the nearest rotation: if the device is inside, that is
        // a real entry, so it is reported. When registering from the start,
        // or chosen by another mode, nothing is reported.
        (resync || !nearest ? quiet : initial).add(build(spec));
      }
    }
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
          addGroup(
              context,
              initial,
              GeofencingRequest.INITIAL_TRIGGER_ENTER | GeofencingRequest.INITIAL_TRIGGER_DWELL,
              (code2, fields2) -> {
                if (code2 != WhereaboutsGeofenceBridge.OK) {
                  failed.finish(code2, fields2);
                  return;
                }
                for (Geofence g : initial) registered.add(g.getRequestId());
                if (!turn.isCurrent()) {
                  failed.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject());
                  return;
                }
                addGroup(
                    context,
                    quiet,
                    0,
                    (code3, fields3) -> {
                      if (code3 != WhereaboutsGeofenceBridge.OK) {
                        failed.finish(code3, fields3);
                        return;
                      }
                      for (Geofence g : quiet) registered.add(g.getRequestId());
                      if (!turn.isCurrent()) {
                        failed.finish(WhereaboutsGeofenceBridge.TIMEOUT, new JSONObject());
                        return;
                      }
                      // With an initial exit: a device already outside (the
                      // position was out of date) chooses again at once.
                      addGroup(
                          context,
                          boundary,
                          GeofencingRequest.INITIAL_TRIGGER_EXIT,
                          (code4, fields4) -> {
                            if (code4 != WhereaboutsGeofenceBridge.OK) {
                              failed.finish(code4, fields4);
                              return;
                            }
                            if (turn.isCurrent()) {
                              store.putMonitored(
                                  new LinkedHashSet<>(selection.ids), selection.boundary);
                              if (resync) store.clearStale(mark);
                            } else {
                              late.run();
                            }
                            result.finish(code4, fields4);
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
    for (String id : recorded) if (!all.containsKey(id)) removed.add(id);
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
      LocationServices.getFusedLocationProviderClient(context)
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
      LocationServices.getFusedLocationProviderClient(context)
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
      GeofenceSpec spec = stored.get(g.getRequestId());
      if (spec == null) continue;
      if (!transition.equals("dwell") && held.remove(spec.id)) {
        heldChanged = true;
        // Back inside after an exit that was held back: not reported.
        if (transition.equals("enter")) continue;
      }
      if (!spec.reports(transition)) continue;
      if (transition.equals("exit") && spec.checkExit && !surelyOutside(spec, location)) {
        check.add(spec);
        checked.put(spec.id, generation(spec.id));
      } else {
        report.add(spec);
      }
    }
    if (heldChanged) store.putHeldExits(held);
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
   * system reports the next transition.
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
    for (GeofenceSpec spec : check) timeout = Math.max(timeout, spec.checkTimeoutMillis);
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
          for (GeofenceSpec spec : check) {
            boolean outside =
                fix == null
                    ? spec.reportIfUnknown
                    : Rotation.outside(spec, fix.getLatitude(), fix.getLongitude());
            if (outside) {
              // Not reported when removed or replaced meanwhile.
              if (unchanged(spec, checked, stored)) confirmed.add(spec);
            } else if (unchanged(spec, checked, stored)) {
              // Otherwise removed or replaced meanwhile: nothing to hold
              // back. (rearm drops it if it is no longer monitored then.)
              held.add(spec.id);
              rearm.add(spec);
            }
          }
          if (!rearm.isEmpty()) {
            store.putHeldExits(held);
            rearm(context, hold, rearm, checked);
          }
          List<JSONObject> events = events(report, transition, trigger);
          events.addAll(events(confirmed, transition, fix != null ? fix : trigger));
          callback.onEvents(events);
        });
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
    int transitions = 0;
    if (spec.enter) transitions |= Geofence.GEOFENCE_TRANSITION_ENTER;
    if (spec.exit) transitions |= Geofence.GEOFENCE_TRANSITION_EXIT;
    Geofence.Builder builder =
        new Geofence.Builder()
            .setRequestId(spec.id)
            .setCircularRegion(spec.latitude, spec.longitude, (float) spec.radius)
            .setExpirationDuration(Geofence.NEVER_EXPIRE);
    if (spec.dwellMillis > 0) {
      transitions |= Geofence.GEOFENCE_TRANSITION_DWELL;
      builder.setLoiteringDelay((int) Math.min(spec.dwellMillis, Integer.MAX_VALUE));
    }
    return builder.setTransitionTypes(transitions).build();
  }

  @NonNull
  private static GeofencingClient client(@NonNull Context context) {
    return LocationServices.getGeofencingClient(context);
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
