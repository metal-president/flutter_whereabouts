package com.t_tech_app.whereabouts;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.location.Priority;
import org.junit.Test;

public class GmsBackendTest {
  @Test
  public void usesGms() {
    assertTrue(LocationBackend.USES_GMS);
  }

  @Test
  public void usesThePlatformOnlyWithoutPlayServices() {
    // Not installed or not genuine: the platform LocationManager.
    assertTrue(LocationBackend.usesPlatformInstead(ConnectionResult.SERVICE_MISSING));
    assertTrue(LocationBackend.usesPlatformInstead(ConnectionResult.SERVICE_INVALID));
    // Solvable on the device: reported as unavailable.
    assertFalse(LocationBackend.usesPlatformInstead(ConnectionResult.SUCCESS));
    assertFalse(LocationBackend.usesPlatformInstead(ConnectionResult.SERVICE_UPDATING));
    assertFalse(
        LocationBackend.usesPlatformInstead(ConnectionResult.SERVICE_VERSION_UPDATE_REQUIRED));
    assertFalse(LocationBackend.usesPlatformInstead(ConnectionResult.SERVICE_DISABLED));
  }

  @Test
  public void mapsAccuracyToPriority() {
    assertEquals(Priority.PRIORITY_LOW_POWER, LocationBackend.priority(0));
    assertEquals(Priority.PRIORITY_LOW_POWER, LocationBackend.priority(1));
    assertEquals(Priority.PRIORITY_BALANCED_POWER_ACCURACY, LocationBackend.priority(2));
    assertEquals(Priority.PRIORITY_HIGH_ACCURACY, LocationBackend.priority(3));
    assertEquals(Priority.PRIORITY_HIGH_ACCURACY, LocationBackend.priority(4));
  }
}
