package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.content.Context;
import android.location.LocationManager;
import android.os.Build;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class BridgeTest {
  private Application app;

  static final class Result implements WhereaboutsGeofenceBridge.Listener {
    final List<String> messages = new ArrayList<>();

    @Override
    public void onMessage(String json) {
      messages.add(json);
    }

    JSONObject await() throws Exception {
      shadowOf(Looper.getMainLooper()).idle();
      assertEquals(1, messages.size());
      return new JSONObject(messages.get(0));
    }
  }

  @Before
  public void setUp() {
    app = RuntimeEnvironment.getApplication();
    app.getSharedPreferences(GeofenceStore.NAME, Context.MODE_PRIVATE).edit().clear().commit();
    WhereaboutsGeofenceBridge.context = app;
    Delivery.reset();
  }

  @Test
  public void missingPermissionTellsWhatToAskFor() {
    assertEquals("always", WhereaboutsGeofenceBridge.missingPermission(app));
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_COARSE_LOCATION);
    assertEquals("precise", WhereaboutsGeofenceBridge.missingPermission(app));
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    assertEquals("always", WhereaboutsGeofenceBridge.missingPermission(app));
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_BACKGROUND_LOCATION);
    assertNull(WhereaboutsGeofenceBridge.missingPermission(app));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.P)
  public void beforeAndroid10FineLocationIsEnough() {
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    assertNull(WhereaboutsGeofenceBridge.missingPermission(app));
  }

  @Test
  public void serviceNeedsLocationAndTheNetworkProvider() {
    LocationManager manager = (LocationManager) app.getSystemService(Context.LOCATION_SERVICE);
    shadowOf(manager).setLocationEnabled(true);
    shadowOf(manager).setProviderEnabled(LocationManager.GPS_PROVIDER, true);
    shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, true);
    assertTrue(WhereaboutsGeofenceBridge.serviceEnabled(app));
    // Google Location Accuracy off.
    shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, false);
    assertFalse(WhereaboutsGeofenceBridge.serviceEnabled(app));
    shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, true);
    shadowOf(manager).setLocationEnabled(false);
    assertFalse(WhereaboutsGeofenceBridge.serviceEnabled(app));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.O)
  public void beforeAndroid9DeviceOnlyModeIsOff() {
    LocationManager manager = (LocationManager) app.getSystemService(Context.LOCATION_SERVICE);
    shadowOf(manager).setProviderEnabled(LocationManager.GPS_PROVIDER, true);
    shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, true);
    assertTrue(WhereaboutsGeofenceBridge.serviceEnabled(app));
    shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, false);
    assertFalse(WhereaboutsGeofenceBridge.serviceEnabled(app));
  }

  @Test
  public void withoutANetworkProviderLocationIsEnough() {
    LocationManager manager = (LocationManager) app.getSystemService(Context.LOCATION_SERVICE);
    shadowOf(manager).setLocationEnabled(true);
    shadowOf(manager).removeProvider(LocationManager.NETWORK_PROVIDER);
    assertTrue(WhereaboutsGeofenceBridge.serviceEnabled(app));
  }

  @Test
  public void capabilitiesReportMissingPlayServices() throws Exception {
    // Robolectric has no Google Play services app.
    Result result = new Result();
    WhereaboutsGeofenceBridge.capabilities(1, result);
    JSONObject json = result.await();
    assertEquals(0, json.getInt("code"));
    JSONObject c = json.getJSONObject("capabilities");
    assertEquals("playServicesUnavailable", c.getString("unavailableReason"));
    assertEquals(1000, c.getInt("maxGeofences"));
    assertEquals(GeofenceBackend.SYSTEM_LIMIT, c.getInt("systemLimit"));
    assertTrue(c.isNull("maxRadius"));
    assertTrue(c.getBoolean("supportsDwell"));
    assertTrue(c.getBoolean("requiresBackgroundPermission"));
  }

  @Test
  public void addIsUnavailableWithoutPlayServices() throws Exception {
    Result result = new Result();
    JSONArray specs = new JSONArray().put(StoreTest.spec("home"));
    WhereaboutsGeofenceBridge.add(specs.toString(), 1, result);
    JSONObject json = result.await();
    assertEquals(WhereaboutsGeofenceBridge.UNAVAILABLE, json.getInt("code"));
    assertEquals("playServicesUnavailable", json.getString("reason"));
    assertTrue(new GeofenceStore(app).geofences().isEmpty());
  }

  @Test
  public void addRefusesInvalidJson() throws Exception {
    Result result = new Result();
    WhereaboutsGeofenceBridge.add("[{\"id\":\"\"}]", 1, result);
    assertEquals(WhereaboutsGeofenceBridge.FAILED, result.await().getInt("code"));
  }

  @Test
  public void removeAndRegisteredUseTheStore() throws Exception {
    java.util.Map<String, GeofenceSpec> map = new java.util.LinkedHashMap<>();
    map.put("a", GeofenceSpec.parse(StoreTest.spec("a")));
    map.put("b", GeofenceSpec.parse(StoreTest.spec("b")));
    new GeofenceStore(app).putGeofences(map);

    Result listed = new Result();
    WhereaboutsGeofenceBridge.registered(1, listed);
    assertEquals(2, listed.await().getJSONArray("geofences").length());

    Result removed = new Result();
    WhereaboutsGeofenceBridge.remove("[\"a\",\"x\"]", 1, removed);
    assertEquals(0, removed.await().getInt("code"));
    assertEquals(List.of("b"), new ArrayList<>(new GeofenceStore(app).geofences().keySet()));

    Result all = new Result();
    WhereaboutsGeofenceBridge.removeAll(1, all);
    assertEquals(0, all.await().getInt("code"));
    assertTrue(new GeofenceStore(app).geofences().isEmpty());
  }

  @Test
  public void rotationIsStored() throws Exception {
    Result initial = new Result();
    WhereaboutsGeofenceBridge.rotation(1, initial);
    assertEquals("nearest", initial.await().getString("rotation"));

    Result set = new Result();
    WhereaboutsGeofenceBridge.setRotation("newest", 1, set);
    assertEquals(0, set.await().getInt("code"));
    assertEquals("newest", new GeofenceStore(app).rotation());

    Result bad = new Result();
    WhereaboutsGeofenceBridge.setRotation("farthest", 1, bad);
    assertEquals(WhereaboutsGeofenceBridge.FAILED, bad.await().getInt("code"));
  }

  @Test
  public void handlesAreStored() {
    WhereaboutsGeofenceBridge.storeHandles(3, 4);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(4, WhereaboutsGeofenceBridge.handlerHandle());
  }

  @Test
  public void aStoredHandlerIsReadBackAtOnce() {
    WhereaboutsGeofenceBridge.storeHandles(5, 6);
    assertEquals(6, WhereaboutsGeofenceBridge.handlerHandle());
    WhereaboutsGeofenceBridge.storeHandles(0, 0);
    assertEquals(0, WhereaboutsGeofenceBridge.handlerHandle());
  }
}
