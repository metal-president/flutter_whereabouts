package com.t_tech_app.whereabouts;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.content.Context;
import android.location.LocationManager;
import android.location.LocationRequest;
import android.os.Build;
import org.robolectric.RuntimeEnvironment;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLocationManager;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.S)
public class PlatformLocationTest {
  private Context context;
  private LocationManager lm;
  private ShadowLocationManager shadow;

  @Before
  public void setUp() {
    context = RuntimeEnvironment.getApplication();
    lm = (LocationManager) context.getSystemService(Context.LOCATION_SERVICE);
    shadow = shadowOf(lm);
  }

  private void grant(String... permissions) {
    shadowOf((Application) context).grantPermissions(permissions);
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.R)
  public void picksGpsForHighAccuracyWithFinePermission() {
    grant(Manifest.permission.ACCESS_FINE_LOCATION);
    shadow.setProviderEnabled(LocationManager.GPS_PROVIDER, true);
    shadow.setProviderEnabled(LocationManager.NETWORK_PROVIDER, true);
    assertEquals(LocationManager.GPS_PROVIDER, PlatformLocation.provider(context, lm, 3));
    assertEquals(LocationManager.NETWORK_PROVIDER, PlatformLocation.provider(context, lm, 2));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.R)
  public void approximateOnlyNeverPicksGps() {
    grant(Manifest.permission.ACCESS_COARSE_LOCATION);
    shadow.setProviderEnabled(LocationManager.GPS_PROVIDER, true);
    shadow.setProviderEnabled(LocationManager.NETWORK_PROVIDER, false);
    assertNull(PlatformLocation.provider(context, lm, 4));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.S)
  public void prefersTheFusedProviderFromAndroid12() {
    grant(Manifest.permission.ACCESS_FINE_LOCATION);
    shadow.setProviderEnabled(LocationManager.FUSED_PROVIDER, true);
    shadow.setProviderEnabled(LocationManager.GPS_PROVIDER, true);
    assertEquals(LocationManager.FUSED_PROVIDER, PlatformLocation.provider(context, lm, 4));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.S)
  public void mapsAccuracyToQuality() {
    assertEquals(LocationRequest.QUALITY_LOW_POWER, PlatformLocation.quality(0));
    assertEquals(LocationRequest.QUALITY_BALANCED_POWER_ACCURACY, PlatformLocation.quality(2));
    assertEquals(LocationRequest.QUALITY_HIGH_ACCURACY, PlatformLocation.quality(4));
  }
}
