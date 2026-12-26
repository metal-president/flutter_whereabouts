package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = android.os.Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class RotationTest {
  /** A geofence {@code km} kilometers north of (0, 0). */
  static GeofenceSpec north(String id, double km, double radius) {
    return new GeofenceSpec(id, km / 111.195, 0, radius, true, true, false, -1, true, 0, 20_000, true);
  }

  @Test
  public void everythingFitsWithoutBoundary() {
    List<GeofenceSpec> all = List.of(north("a", 1, 100), north("b", 2, 100));
    Rotation.Selection s = Rotation.select(all, 2, new double[] {0, 0});
    assertEquals(List.of("a", "b"), new ArrayList<>(s.ids));
    assertNull(s.boundary);
  }

  @Test
  public void theNearestEdgesAreChosenAndTheBoundaryReachesTheNext() {
    List<GeofenceSpec> all =
        List.of(
            north("far", 50, 100),
            north("near", 1, 100),
            // Center 3 km away, but its edge is the nearest after "near".
            north("big", 3, 2500),
            north("mid", 2, 100));
    Rotation.Selection s = Rotation.select(all, 3, new double[] {0, 0});
    // "big" first: its edge is 500 m away, the edge of "near" 900 m.
    assertEquals(List.of("big", "near"), new ArrayList<>(s.ids));
    assertNotNull(s.boundary);
    // Reaches the edge of "mid": 2 km minus its radius.
    assertEquals(1900, s.boundary.radius, 2);
    assertEquals(0, s.boundary.latitude, 0);
  }

  @Test
  public void theBoundaryHasAMinimumAndMaximumRadius() {
    List<GeofenceSpec> close =
        List.of(north("a", 0.1, 50), north("b", 0.12, 50), north("c", 0.13, 50));
    Rotation.Selection s = Rotation.select(close, 2, new double[] {0, 0});
    assertEquals(Rotation.MIN_BOUNDARY, s.boundary.radius, 0);

    List<GeofenceSpec> far =
        List.of(north("a", 1, 100), north("b", 1000, 100), north("c", 2000, 100));
    s = Rotation.select(far, 2, new double[] {0, 0});
    assertEquals(Rotation.MAX_BOUNDARY, s.boundary.radius, 0);
  }

  @Test
  public void withoutAPositionTheFirstOnesAreChosen() {
    List<GeofenceSpec> all = List.of(north("a", 5, 100), north("b", 1, 100), north("c", 2, 100));
    Rotation.Selection s = Rotation.select(all, 2, null);
    assertEquals(List.of("a"), new ArrayList<>(s.ids));
    assertNull(s.boundary);
  }

  @Test
  public void thoseWithAnExitHeldBackAreChosenFirst() {
    List<GeofenceSpec> all =
        List.of(
            north("a", 1, 100),
            north("b", 2, 100),
            north("c", 3, 100),
            north("d", 4, 100),
            north("e", 5, 100));
    double[] here = {0, 0};
    // One region for "c", "a", the boundary, and the exit of "c" each.
    Rotation.Selection s = Rotation.select(all, 4, here, Rotation.NEAREST, Set.of("c"), Set.of());
    assertEquals(List.of("c", "a"), new ArrayList<>(s.ids));
    assertEquals(1900, s.boundary.radius, 2);
    // One left out is farther than others left out: they must not be entered
    // unnoticed.
    s = Rotation.select(all, 2, here, Rotation.NEAREST, Set.of("c", "d"), Set.of());
    assertEquals(List.of("c"), new ArrayList<>(s.ids));
    assertEquals(900, s.boundary.radius, 2);
    s = Rotation.select(all, 3, null, Rotation.NEAREST, Set.of("c"), Set.of());
    assertEquals(List.of("c", "a"), new ArrayList<>(s.ids));
  }

  @Test
  public void newestChoosesTheLastAddedWithoutBoundary() {
    List<GeofenceSpec> all =
        List.of(north("a", 1, 100), north("b", 2, 100), north("c", 3, 100), north("d", 4, 100));
    Rotation.Selection s = Rotation.select(all, 2, new double[] {0, 0}, Rotation.NEWEST, Set.of(), Set.of());
    assertEquals(List.of("c", "d"), new ArrayList<>(s.ids));
    assertNull(s.boundary);
    s = Rotation.select(all, 2, null, Rotation.NONE, Set.of(), Set.of());
    assertEquals(List.of("a", "b"), new ArrayList<>(s.ids));
    assertTrue(Rotation.isMode("newest"));
    assertFalse(Rotation.isMode("farthest"));
  }

  @Test
  public void distancesAndOutsideChecks() {
    assertEquals(111_195, Rotation.distance(0, 0, 1, 0), 10);
    GeofenceSpec home = north("home", 0, 200);
    // 300 m away with 50 m accuracy: surely outside.
    assertTrue(Rotation.surelyOutside(home, 300 / 111_195.0, 0, 50));
    // 300 m away with 150 m accuracy: could be inside.
    assertFalse(Rotation.surelyOutside(home, 300 / 111_195.0, 0, 150));
    assertTrue(Rotation.edge(home, 0, 0) < 0);
  }

  @Test
  public void theMarginWidensWhatCountsAsInside() throws Exception {
    GeofenceSpec spec =
        GeofenceSpec.parse(
            StoreTest.spec("m")
                .put("latitude", 0)
                .put("longitude", 0)
                .put("radius", 200)
                .put("exitCheck", new JSONObject().put("margin", 100)));
    double lat250 = 250 / 111_195.0;
    double lat350 = 350 / 111_195.0;
    assertFalse(Rotation.outside(spec, lat250, 0));
    assertTrue(Rotation.outside(spec, lat350, 0));
    assertFalse(Rotation.surelyOutside(spec, lat350, 0, 60));
    assertTrue(Rotation.surelyOutside(spec, lat350, 0, 40));
  }

  @Test
  public void reservedIdsAreRefused() throws Exception {
    assertNull(GeofenceSpec.parse(StoreTest.spec(Rotation.BOUNDARY_ID)));
    GeofenceSpec checked =
        GeofenceSpec.parse(
            StoreTest.spec("a")
                .put(
                    "exitCheck",
                    new JSONObject()
                        .put("margin", 50)
                        .put("timeoutMillis", 99_000)
                        .put("reportIfUnknown", false)));
    assertTrue(checked.checkExit);
    assertEquals(50, checked.checkMargin, 0);
    assertEquals(25_000, checked.checkTimeoutMillis);
    assertFalse(checked.reportIfUnknown);
    assertFalse(GeofenceSpec.parse(StoreTest.spec("b")).checkExit);
    GeofenceSpec again = GeofenceSpec.parse(checked.toJson());
    assertEquals(50, again.checkMargin, 0);
  }

  /** Geofences of 100 m, {@code north[i]} meters north of the device. */
  private static List<GeofenceSpec> at(double... north) throws Exception {
    List<GeofenceSpec> all = new ArrayList<>();
    for (int i = 0; i < north.length; i++) {
      all.add(
          GeofenceSpec.parse(
              new JSONObject()
                  .put("id", "g" + i)
                  .put("latitude", 35 + north[i] / 111_195)
                  .put("longitude", 139)
                  .put("radius", 100)));
    }
    return all;
  }

  private static Set<String> chosen(List<GeofenceSpec> all, int available, String... held) {
    Rotation.Selection s =
        Rotation.select(all, available, new double[] {35, 139}, "nearest", Set.of(held), Set.of());
    assertTrue(s.ids.size() + (s.boundary == null ? 0 : 1) <= available);
    return s.ids;
  }

  @Test
  public void makesRoomForThoseWithAnExitHeldBack() throws Exception {
    List<GeofenceSpec> all = at(120, 3000, 4000, 5000);
    assertEquals(Set.of("g0"), chosen(all, 3, "g0"));
    Rotation.Selection s =
        Rotation.select(all, 3, new double[] {35, 139}, "nearest", Set.of("g0"), Set.of());
    assertEquals(2900, s.boundary.radius, 5);
  }

  @Test
  public void leavesNoneOutForAnExitHeldBackWhenAllFit() throws Exception {
    List<GeofenceSpec> all = at(120, 3000, 4000, 5000);
    assertEquals(Set.of("g0", "g1", "g2", "g3"), chosen(all, 5, "g0"));
    assertEquals(Set.of("g0", "g1", "g2", "g3"), chosen(all, 4, "g0"));
  }

  @Test
  public void leavesNoneOutThatIsHeldOrThatTheDeviceIsIn() throws Exception {
    // Inside g3; no room for a region more for each held.
    assertEquals(
        Set.of("g0", "g1", "g2", "g3"),
        chosen(at(120, 130, 140, 10, 9000, 9000), 5, "g0", "g1", "g2"));
  }

  @Test
  public void leavesNoneOutThatWasEnteredLast() throws Exception {
    List<GeofenceSpec> all = at(120, 3000, 4000, 5000);
    double[] here = {35, 139};
    Rotation.Selection s =
        Rotation.select(all, 3, here, "nearest", Set.of("g0"), Set.of("g3"));
    assertEquals(Set.of("g0", "g3"), s.ids);
    assertEquals(2900, s.boundary.radius, 5);
    // Without an exit held back, only the distance counts.
    s = Rotation.select(all, 3, here, "nearest", Set.of(), Set.of("g3"));
    assertEquals(Set.of("g0", "g1"), s.ids);
  }

  @Test
  public void withoutRotationMakesNoRoom() throws Exception {
    List<GeofenceSpec> all = at(120, 3000, 4000);
    for (String mode : List.of("none", "newest")) {
      assertEquals(
          2, Rotation.select(all, 2, new double[] {35, 139}, mode, Set.of("g0"), Set.of()).ids.size());
    }
  }
}
