package com.t_tech_app.whereabouts_geofence;

import android.content.Context;
import android.content.SharedPreferences;
import android.provider.Settings;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * The state kept across app starts and device restarts, in shared preferences:
 * the geofences (registered again when the system has dropped them), the
 * events not yet acknowledged and the callback handles.
 */
final class GeofenceStore {
  static final String NAME = "whereabouts_geofence";

  /** At most this many events are kept; older ones are dropped. */
  static final int MAX_EVENTS = 100;

  private final SharedPreferences prefs;

  /** Counts the starts of the device. */
  private final int bootCount;

  GeofenceStore(@NonNull Context context) {
    bootCount =
        Settings.Global.getInt(context.getContentResolver(), Settings.Global.BOOT_COUNT, 0);
    prefs = context.getSharedPreferences(NAME, Context.MODE_PRIVATE);
  }

  /** The registered geofences by id, in the order they were added. */
  @NonNull
  Map<String, GeofenceSpec> geofences() {
    Map<String, GeofenceSpec> result = new LinkedHashMap<>();
    for (JSONObject o : objects("geofences")) {
      GeofenceSpec spec = GeofenceSpec.parse(o);
      if (spec != null) result.put(spec.id, spec);
    }
    return result;
  }

  void putGeofences(@NonNull Map<String, GeofenceSpec> geofences) {
    JSONArray array = new JSONArray();
    for (GeofenceSpec spec : geofences.values()) {
      try {
        array.put(spec.toJson());
      } catch (JSONException ignored) {
        // Only thrown for invalid numbers, which parse() refuses.
      }
    }
    prefs.edit().putString("geofences", array.toString()).apply();
    Set<String> held = heldExits();
    if (held.retainAll(geofences.keySet())) putHeldExits(held);
    Set<String> leftOut = leftOut();
    if (leftOut.retainAll(geofences.keySet())) putLeftOut(leftOut);
    Map<String, Long> enterAsked = enterAsked();
    if (enterAsked.keySet().retainAll(geofences.keySet())) putEnterAsked(enterAsked);
    Map<String, String> last = lastTransitions();
    if (last.keySet().retainAll(geofences.keySet())) putLastTransitions(last);
    JSONObject asked = askedAgain();
    boolean changed = false;
    for (Iterator<String> it = asked.keys(); it.hasNext(); ) {
      if (geofences.containsKey(it.next())) continue;
      it.remove();
      changed = true;
    }
    if (changed) prefs.edit().putString("askedAgain", asked.toString()).apply();
  }

  /** The ids of the geofences registered with the system (all of them without rotation). */
  @NonNull
  Set<String> monitored() {
    return ids("monitored");
  }

  /** The rotation mode: {@code nearest} (the default), {@code newest} or {@code none}. */
  @NonNull
  String rotation() {
    String mode = prefs.getString("rotation", Rotation.NEAREST);
    return Rotation.isMode(mode) ? mode : Rotation.NEAREST;
  }

  void putRotation(@NonNull String mode) {
    prefs.edit().putString("rotation", mode).apply();
  }

  /**
   * The geofences whose exit the check did not confirm: the device counts as
   * inside, so the next enter is not reported.
   */
  @NonNull
  Set<String> heldExits() {
    return ids("heldExits");
  }

  void putHeldExits(@NonNull Set<String> ids) {
    prefs.edit().putString("heldExits", new JSONArray(ids).toString()).commit();
  }

  /**
   * The geofences that the nearest rotation left out while the device was
   * outside, or with an initial trigger to come, each until it is
   * registered. (Empty after an update from a version that did not store
   * them.)
   */
  @NonNull
  Set<String> leftOut() {
    return ids("leftOut");
  }

  /**
   * The geofences registered to ask for their enter while the device was not
   * known to be inside since, so an enter that comes is to be reported. By
   * id, when that was (time since the device started; a time long ago if that
   * was before it restarted).
   */
  @NonNull
  Map<String, Long> enterAsked() {
    boolean isKnown = prefs.getInt("enterAskedBoot", 0) == bootCount;
    JSONObject asked = object("enterAsked");
    Map<String, Long> result = new LinkedHashMap<>();
    for (Iterator<String> it = asked.keys(); it.hasNext(); ) {
      String id = it.next();
      result.put(id, isKnown ? asked.optLong(id, LONG_AGO) : LONG_AGO);
    }
    return result;
  }

  void putEnterAsked(@NonNull Map<String, Long> asked) {
    prefs
        .edit()
        .putString("enterAsked", new JSONObject(asked).toString())
        .putInt("enterAskedBoot", bootCount)
        .apply();
  }

  private static final long LONG_AGO = Integer.MIN_VALUE;

  @NonNull
  private JSONObject object(@NonNull String key) {
    try {
      return new JSONObject(prefs.getString(key, "{}"));
    } catch (JSONException e) {
      // A damaged value counts as empty.
      return new JSONObject();
    }
  }

  void putLeftOut(@NonNull Set<String> ids) {
    prefs.edit().putString("leftOut", new JSONArray(ids).toString()).apply();
  }

  /**
   * The last transition ({@code enter}, ...) of each geofence, by id, also
   * those not reported to the app; none since it was added or replaced: not
   * in the map. An exit counts once its check is done.
   */
  @NonNull
  Map<String, String> lastTransitions() {
    Map<String, String> result = new LinkedHashMap<>();
    try {
      JSONObject o = new JSONObject(prefs.getString("lastTransitions", "{}"));
      for (Iterator<String> it = o.keys(); it.hasNext(); ) {
        String id = it.next();
        result.put(id, o.getString(id));
      }
    } catch (JSONException ignored) {
      // A damaged value counts as empty.
    }
    return result;
  }

  /** Empty after a restart of the device, whose times start again. */
  @NonNull
  private JSONObject askedAgain() {
    if (prefs.getInt("askedAgainBoot", 0) != bootCount) return new JSONObject();
    try {
      return new JSONObject(prefs.getString("askedAgain", "{}"));
    } catch (JSONException e) {
      return new JSONObject();
    }
  }

  /**
   * When geofence {@code id}, added again, was registered with an initial
   * trigger (time since the device started), or a time long ago.
   */
  long askedAgain(@NonNull String id) {
    return askedAgain().optLong(id, Integer.MIN_VALUE);
  }

  void putAskedAgain(@NonNull String id, long time) {
    try {
      String times = askedAgain().put(id, time).toString();
      prefs.edit().putString("askedAgain", times).putInt("askedAgainBoot", bootCount).apply();
    } catch (JSONException ignored) {
      // Only thrown for invalid numbers.
    }
  }

  /** Stores {@link #lastTransitions}; no enter is asked for any more of those inside. */
  void putLastTransitions(@NonNull Map<String, String> transitions) {
    Map<String, Long> asked = enterAsked();
    if (asked.keySet().removeIf(id -> !"exit".equals(transitions.getOrDefault(id, "exit")))) {
      putEnterAsked(asked);
    }
    prefs.edit().putString("lastTransitions", new JSONObject(transitions).toString()).apply();
  }

  /** Whether a boundary region is registered. */
  boolean hasBoundary() {
    return prefs.getBoolean("boundary", false);
  }

  /**
   * Where the device was when the geofences were last chosen (the center of
   * the boundary), or null.
   */
  @Nullable
  double[] lastCenter() {
    if (!prefs.contains("centerLat")) return null;
    return new double[] {
      Double.longBitsToDouble(prefs.getLong("centerLat", 0)),
      Double.longBitsToDouble(prefs.getLong("centerLng", 0))
    };
  }

  void putMonitored(@NonNull Set<String> ids, @Nullable Rotation.Boundary boundary) {
    SharedPreferences.Editor editor =
        prefs
            .edit()
            .putString("monitored", new JSONArray(ids).toString())
            .putBoolean("boundary", boundary != null);
    if (boundary != null) {
      editor
          .putLong("centerLat", Double.doubleToRawLongBits(boundary.latitude))
          .putLong("centerLng", Double.doubleToRawLongBits(boundary.longitude));
    }
    editor.apply();
  }

  /**
   * Stores the registered geofences after a change that stopped part way;
   * {@code boundary}: whether the boundary region, whose center is kept, is
   * still registered.
   */
  void putMonitored(@NonNull Set<String> ids, boolean boundary) {
    prefs
        .edit()
        .putString("monitored", new JSONArray(ids).toString())
        .putBoolean("boundary", boundary)
        .apply();
  }

  /**
   * Nonzero while what the system has registered is not known (a change
   * ended after its time, or the system could not be used): then the next
   * change unregisters everything and registers the chosen geofences again.
   */
  long stale() {
    return prefs.getLong("stale", 0);
  }

  /** Marks the registrations as not known; returns the new mark. */
  long markStale() {
    long mark = stale() + 1;
    prefs.edit().putLong("stale", mark).apply();
    return mark;
  }

  /**
   * Clears the mark after registering from the start, unless it was marked
   * again meanwhile.
   */
  void clearStale(long mark) {
    if (stale() == mark) prefs.edit().putLong("stale", 0).apply();
  }

  /** The events not yet acknowledged, oldest first; each has a {@code seq}. */
  @NonNull
  List<JSONObject> events() {
    return objects("events");
  }

  /** Keeps {@code events}, numbering them. */
  void addEvents(@NonNull List<JSONObject> events) {
    List<JSONObject> all = events();
    long seq = prefs.getLong("nextSeq", 1);
    for (JSONObject event : events) {
      all.add(WhereaboutsGeofenceBridge.put(event, "seq", seq++));
    }
    while (all.size() > MAX_EVENTS) all.remove(0);
    putEvents(all, seq);
  }

  void removeEvent(long seq) {
    List<JSONObject> all = events();
    all.removeIf(e -> e.optLong("seq", -1) == seq);
    putEvents(all, prefs.getLong("nextSeq", 1));
  }

  private void putEvents(@NonNull List<JSONObject> events, long nextSeq) {
    // commit, not apply: an event must be on disk before the system may end
    // the process.
    prefs
        .edit()
        .putString("events", new JSONArray(events).toString())
        .putLong("nextSeq", nextSeq)
        .commit();
  }

  long dispatcher() {
    return prefs.getLong("dispatcher", 0);
  }

  long handler() {
    return prefs.getLong("handler", 0);
  }

  void putHandles(long dispatcher, long handler) {
    prefs.edit().putLong("dispatcher", dispatcher).putLong("handler", handler).apply();
  }

  @NonNull
  private Set<String> ids(@NonNull String key) {
    Set<String> result = new LinkedHashSet<>();
    try {
      JSONArray array = new JSONArray(prefs.getString(key, "[]"));
      for (int i = 0; i < array.length(); i++) result.add(array.getString(i));
    } catch (JSONException ignored) {
      // A damaged value counts as empty.
    }
    return result;
  }

  @NonNull
  private List<JSONObject> objects(@NonNull String key) {
    List<JSONObject> result = new ArrayList<>();
    try {
      JSONArray array = new JSONArray(prefs.getString(key, "[]"));
      for (int i = 0; i < array.length(); i++) {
        JSONObject o = array.optJSONObject(i);
        if (o != null) result.add(o);
      }
    } catch (JSONException ignored) {
      // A damaged value counts as empty.
    }
    return result;
  }
}
