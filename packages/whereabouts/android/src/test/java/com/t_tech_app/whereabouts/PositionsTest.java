package com.t_tech_app.whereabouts;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.location.Location;
import android.os.Build;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
public class PositionsTest {
  private static Location full() {
    Location l = new Location("fused");
    l.setLatitude(35.68);
    l.setLongitude(139.76);
    l.setAccuracy(5f);
    l.setTime(1795946816000L);
    l.setAltitude(80);
    l.setVerticalAccuracyMeters(3f);
    l.setSpeed(1.5f);
    l.setSpeedAccuracyMetersPerSecond(0.5f);
    l.setBearing(90f);
    l.setBearingAccuracyDegrees(10f);
    return l;
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
  public void encodesEveryValue() {
    Location l = full();
    l.setMslAltitudeMeters(40);
    l.setMslAltitudeAccuracyMeters(4f);
    double[] v = Positions.encode(l);
    assertEquals(14, v.length);
    assertEquals(35.68, v[0], 1e-9);
    assertEquals(139.76, v[1], 1e-9);
    assertEquals(5, v[2], 1e-6);
    assertEquals(1795946816000.0, v[3], 0);
    assertEquals(80, v[4], 1e-9);
    assertEquals(3, v[5], 1e-6);
    assertEquals(40, v[6], 1e-9);
    assertEquals(4, v[7], 1e-6);
    assertEquals(1.5, v[8], 1e-6);
    assertEquals(0.5, v[9], 1e-6);
    assertEquals(90, v[10], 1e-6);
    assertEquals(10, v[11], 1e-6);
    assertEquals(0, v[12], 0);
    assertTrue(Double.isNaN(v[13]));
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.N)
  public void leavesMissingValuesNaNOnOldVersions() {
    Location l = new Location("gps");
    l.setLatitude(1);
    l.setLongitude(2);
    l.setTime(1000);
    double[] v = Positions.encode(l);
    assertTrue(Double.isNaN(v[2])); // no accuracy
    assertTrue(Double.isNaN(v[4])); // no altitude
    assertTrue(Double.isNaN(v[5])); // vertical accuracy needs API 26
    assertTrue(Double.isNaN(v[6])); // MSL altitude needs API 34
    assertTrue(Double.isNaN(v[8])); // no speed
    assertTrue(Double.isNaN(v[10])); // no bearing
  }

  @Test
  @Config(sdk = Build.VERSION_CODES.S)
  public void flagsMockPositions() {
    Location l = full();
    l.setMock(true);
    assertEquals(Positions.MOCKED, Positions.encode(l)[12], 0);
  }
}
