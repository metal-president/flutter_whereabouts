package com.t_tech_app.whereabouts_geofence;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.function.Predicate;

/**
 * Chooses which geofences the system monitors when there are more than it
 * allows, by the app's rotation mode:
 *
 * <ul>
 *   <li>{@code nearest}: the ones nearest to the device, plus a boundary region
 *       around the device that reaches the nearest geofence left out. Leaving
 *       the boundary is the cue to choose again, so a geofence left out cannot
 *       be entered unnoticed.
 *   <li>{@code newest}: the ones added last.
 *   <li>{@code none}: no rotation; adding more than the system allows fails.
 * </ul>
 */
final class Rotation {
  private Rotation() {}

  /** The request id of the boundary region; refused as a geofence id. */
  static final String BOUNDARY_ID = "whereabouts_geofence:boundary";

  /** The ids starting with this are reserved for the package. */
  static final String RESERVED_PREFIX = "whereabouts_geofence:";

  /** The smallest boundary radius in meters: smaller regions trigger badly. */
  static final double MIN_BOUNDARY = 100;

  /** The largest boundary radius in meters. */
  static final double MAX_BOUNDARY = 100_000;

  static final String NEAREST = "nearest";
  static final String NEWEST = "newest";
  static final String NONE = "none";

  /** Whether {@code mode} is a rotation mode. */
  static boolean isMode(@Nullable String mode) {
    return NEAREST.equals(mode) || NEWEST.equals(mode) || NONE.equals(mode);
  }

  /** The mean radius of the Earth in meters. */
  private static final double EARTH = 6_371_008.8;

  /** The boundary region: a circle around the device. */
  static final class Boundary {
    final double latitude;
    final double longitude;
    final double radius;

    Boundary(double latitude, double longitude, double radius) {
      this.latitude = latitude;
      this.longitude = longitude;
      this.radius = radius;
    }
  }

  /** The result of {@link #select}. */
  static final class Selection {
    /** The ids to monitor, nearest first (or in the given order without a position). */
    final Set<String> ids;

    /** The boundary region, or null when every geofence fits or no position is known. */
    @Nullable final Boundary boundary;

    Selection(@NonNull Set<String> ids, @Nullable Boundary boundary) {
      this.ids = ids;
      this.boundary = boundary;
    }
  }

  /** {@link #select} with the {@code nearest} mode. */
  @NonNull
  static Selection select(
      @NonNull Collection<GeofenceSpec> all, int available, @Nullable double[] position) {
    return select(all, available, position, NEAREST, Set.of(), Set.of());
  }

  /**
   * Chooses the geofences to monitor.
   *
   * @param all the geofences, in the order they were added.
   * @param available how many regions the system monitors for the app.
   * @param position latitude and longitude of the device, or null when unknown:
   *     then {@code nearest} chooses the first geofences in {@code all}, without
   *     a boundary.
   * @param mode {@code nearest}, {@code newest} or {@code none} (which chooses
   *     the first ones, if ever there are too many).
   * @param held the ids of geofences whose exit is still to come although the
   *     device may be outside, and which want one more region each for that.
   *     When it has to leave some out anyway, {@code nearest} chooses them
   *     before the others and leaves out more for that, but none which is held
   *     or which the device is in. When all fit, none is left out for that.
   * @param entered the ids of geofences entered last: their exit is to come,
   *     also when the position is outside already.
   */
  @NonNull
  static Selection select(
      @NonNull Collection<GeofenceSpec> all,
      int available,
      @Nullable double[] position,
      @NonNull String mode,
      @NonNull Set<String> held,
      @NonNull Set<String> entered) {
    boolean nearest = mode.equals(NEAREST);
    if (all.size() <= available) return all(all);
    if (!nearest) {
      Set<String> ids = new LinkedHashSet<>();
      List<GeofenceSpec> order = new ArrayList<>(all);
      int count = Math.max(available, 0);
      int from = mode.equals(NEWEST) ? order.size() - count : 0;
      for (int i = from; i < from + count; i++) ids.add(order.get(i).id);
      return new Selection(ids, null);
    }
    // One region is kept for the boundary.
    int slots = Math.max(available - 1, 0);
    List<GeofenceSpec> order = new ArrayList<>(all);
    Comparator<GeofenceSpec> heldFirst = Comparator.comparing(spec -> !held.contains(spec.id));
    if (position == null) {
      order.sort(heldFirst);
      return new Selection(ids(order.subList(0, slots)), null);
    }
    double lat = position[0];
    double lng = position[1];
    int extra = held.size();
    Predicate<GeofenceSpec> isKept =
        spec ->
            extra > 0
                && (held.contains(spec.id)
                    || entered.contains(spec.id)
                    || edge(spec, lat, lng) <= 0);
    order.sort(
        heldFirst
            .thenComparing(spec -> !isKept.test(spec))
            .thenComparingDouble(spec -> edge(spec, lat, lng)));
    int keep = (int) order.stream().filter(isKept).count();
    slots = Math.max(slots - extra, Math.min(keep, slots));
    double reach = MAX_BOUNDARY;
    for (GeofenceSpec spec : order.subList(slots, order.size())) {
      reach = Math.min(reach, edge(spec, lat, lng));
    }
    double radius = Math.max(reach, MIN_BOUNDARY);
    return new Selection(ids(order.subList(0, slots)), new Boundary(lat, lng, radius));
  }

  @NonNull
  private static Selection all(@NonNull Collection<GeofenceSpec> all) {
    return new Selection(ids(all), null);
  }

  @NonNull
  private static Set<String> ids(@NonNull Collection<GeofenceSpec> specs) {
    Set<String> ids = new LinkedHashSet<>();
    for (GeofenceSpec spec : specs) ids.add(spec.id);
    return ids;
  }

  /** The distance from the device to the border of {@code spec}; negative inside. */
  static double edge(@NonNull GeofenceSpec spec, double lat, double lng) {
    return distance(lat, lng, spec.latitude, spec.longitude) - spec.radius;
  }

  /** The great-circle distance in meters (haversine). */
  static double distance(double lat1, double lng1, double lat2, double lng2) {
    double p1 = Math.toRadians(lat1);
    double p2 = Math.toRadians(lat2);
    double dp = p2 - p1;
    double dl = Math.toRadians(lng2 - lng1);
    double a =
        Math.sin(dp / 2) * Math.sin(dp / 2)
            + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) * Math.sin(dl / 2);
    return 2 * EARTH * Math.asin(Math.min(1, Math.sqrt(a)));
  }

  /**
   * Whether a position proves the device is outside {@code spec}: the
   * position is farther from the border than its accuracy plus the margin of
   * the exit check.
   */
  static boolean surelyOutside(
      @NonNull GeofenceSpec spec, double lat, double lng, double accuracy) {
    return edge(spec, lat, lng) - Math.max(accuracy, 0) > spec.checkMargin;
  }

  /** Whether a precise position counts as outside {@code spec}: past the margin. */
  static boolean outside(@NonNull GeofenceSpec spec, double lat, double lng) {
    return edge(spec, lat, lng) > spec.checkMargin;
  }
}
