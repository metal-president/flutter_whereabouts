package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.os.Build;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class StoreTest {
  private Context context;

  @Before
  public void setUp() {
    context = RuntimeEnvironment.getApplication();
    context.getSharedPreferences(GeofenceStore.NAME, Context.MODE_PRIVATE).edit().clear().commit();
  }

  static JSONObject spec(String id) throws Exception {
    return new JSONObject()
        .put("id", id)
        .put("latitude", 35.68)
        .put("longitude", 139.76)
        .put("radius", 150.0)
        .put("enter", true)
        .put("exit", false)
        .put("initialTrigger", true)
        .put("dwellMillis", 60000);
  }

  @Test
  public void specParsesAndRoundTrips() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(spec("home"));
    assertNotNull(spec);
    assertEquals("home", spec.id);
    assertTrue(spec.enter);
    assertFalse(spec.exit);
    assertTrue(spec.initialTrigger);
    assertEquals(60000, spec.dwellMillis);
    assertTrue(spec.reports("enter"));
    assertFalse(spec.reports("exit"));
    assertTrue(spec.reports("dwell"));
    assertFalse(spec.reports("other"));
    GeofenceSpec again = GeofenceSpec.parse(spec.toJson());
    assertNotNull(again);
    assertEquals(spec.radius, again.radius, 0);
  }

  @Test
  public void specRefusesInvalidValues() throws Exception {
    assertNull(GeofenceSpec.parse(spec("")));
    assertNull(GeofenceSpec.parse(spec("x".repeat(101))));
    assertNull(GeofenceSpec.parse(spec("a").put("latitude", 91)));
    assertNull(GeofenceSpec.parse(spec("a").put("longitude", -181)));
    assertNull(GeofenceSpec.parse(spec("a").put("radius", 0)));
    JSONObject noRadius = spec("a");
    noRadius.remove("radius");
    assertNull(GeofenceSpec.parse(noRadius));
    assertEquals(-1, GeofenceSpec.parse(spec("a").put("dwellMillis", 0)).dwellMillis);
  }

  @Test
  public void specWithOnlyADwellUnderAMillisecondKeepsIt() throws Exception {
    // As 0.1.0 stored it: no enter, no exit, and the dwell time lost.
    GeofenceSpec spec =
        GeofenceSpec.parse(spec("a").put("enter", false).put("dwellMillis", -1));
    assertEquals(1, spec.dwellMillis);
    assertTrue(spec.reports("dwell"));
  }

  @Test
  public void storeKeepsGeofencesInOrder() throws Exception {
    GeofenceStore store = new GeofenceStore(context);
    assertTrue(store.geofences().isEmpty());
    Map<String, GeofenceSpec> map = new LinkedHashMap<>();
    map.put("b", GeofenceSpec.parse(spec("b")));
    map.put("a", GeofenceSpec.parse(spec("a")));
    store.putGeofences(map);
    assertEquals(List.of("b", "a"), new ArrayList<>(new GeofenceStore(context).geofences().keySet()));
  }

  @Test
  public void storeNumbersAndCapsEvents() throws Exception {
    GeofenceStore store = new GeofenceStore(context);
    List<JSONObject> events = new ArrayList<>();
    for (int i = 0; i < GeofenceStore.MAX_EVENTS + 5; i++) {
      events.add(new JSONObject().put("id", "e" + i));
    }
    store.addEvents(events);
    List<JSONObject> kept = store.events();
    assertEquals(GeofenceStore.MAX_EVENTS, kept.size());
    assertEquals("e5", kept.get(0).getString("id"));
    assertEquals(6, kept.get(0).getLong("seq"));

    store.removeEvent(6);
    assertEquals(GeofenceStore.MAX_EVENTS - 1, store.events().size());
    store.addEvents(List.of(new JSONObject().put("id", "next")));
    List<JSONObject> after = store.events();
    assertEquals(GeofenceStore.MAX_EVENTS + 6, after.get(after.size() - 1).getLong("seq"));
  }

  @Test
  public void heldExitsFollowTheGeofences() throws Exception {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> map = new LinkedHashMap<>();
    map.put("a", GeofenceSpec.parse(spec("a")));
    map.put("b", GeofenceSpec.parse(spec("b")));
    store.putGeofences(map);
    store.putHeldExits(new java.util.HashSet<>(List.of("a", "b")));
    map.remove("a");
    store.putGeofences(map);
    assertEquals(java.util.Set.of("b"), store.heldExits());
  }

  @Test
  public void storeKeepsHandles() {
    GeofenceStore store = new GeofenceStore(context);
    assertEquals(0, store.handler());
    store.putHandles(11, 22);
    assertEquals(11, new GeofenceStore(context).dispatcher());
    assertEquals(22, new GeofenceStore(context).handler());
  }
}
