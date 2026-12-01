package com.t_tech_app.whereabouts_geocoding;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;

import android.location.Address;
import android.os.Build;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class PlacesTest {
  static Address tokyoStation() {
    Address a = new Address(Locale.JAPAN);
    a.setLatitude(35.6812);
    a.setLongitude(139.7671);
    a.setAddressLine(0, "日本、〒100-0005 東京都千代田区丸の内１丁目９");
    a.setFeatureName("東京駅");
    a.setCountryCode("JP");
    a.setCountryName("日本");
    a.setAdminArea("東京都");
    a.setSubAdminArea("");
    a.setLocality("千代田区");
    a.setSubLocality("丸の内");
    a.setThoroughfare("１丁目");
    a.setSubThoroughfare("９");
    a.setPostalCode("100-0005");
    return a;
  }

  @Test
  public void encodesEveryField() throws Exception {
    JSONObject result = new JSONObject(Places.encode(Collections.singletonList(tokyoStation())));
    assertEquals(Places.PLACES, result.getInt("code"));
    JSONArray places = result.getJSONArray("places");
    assertEquals(1, places.length());
    JSONObject p = places.getJSONObject(0);
    assertEquals(35.6812, p.getDouble("latitude"), 1e-9);
    assertEquals(139.7671, p.getDouble("longitude"), 1e-9);
    assertEquals("日本、〒100-0005 東京都千代田区丸の内１丁目９", p.getString("formattedAddress"));
    assertEquals("東京駅", p.getString("name"));
    assertEquals("JP", p.getString("isoCountryCode"));
    assertEquals("日本", p.getString("country"));
    assertEquals("東京都", p.getString("administrativeArea"));
    assertEquals("千代田区", p.getString("locality"));
    assertEquals("丸の内", p.getString("subLocality"));
    assertEquals("１丁目", p.getString("thoroughfare"));
    assertEquals("９", p.getString("subThoroughfare"));
    assertEquals("100-0005", p.getString("postalCode"));
    // Empty parts are left out.
    assertFalse(p.has("subAdministrativeArea"));
  }

  @Test
  public void leavesOutUnknownCoordinates() throws Exception {
    Address a = new Address(Locale.US);
    a.setCountryCode("US");
    JSONObject p = Places.encodeAddress(a);
    assertFalse(p.has("latitude"));
    assertFalse(p.has("longitude"));
    assertEquals("US", p.getString("isoCountryCode"));
  }

  @Test
  public void leavesOutANameThatIsOnlyANumber() throws Exception {
    for (String number : new String[] {"9", "９", "1-9", "１－９", "９−１", "9‐1"}) {
      Address a = tokyoStation();
      a.setFeatureName(number);
      assertFalse(number, Places.encodeAddress(a).has("name"));
    }
    Address same = tokyoStation();
    same.setFeatureName("９");
    same.setSubThoroughfare(" ９ ");
    assertNull(Places.name(same));
    Address landmark = tokyoStation();
    landmark.setFeatureName(" 東京駅 ");
    assertEquals("東京駅", Places.name(landmark));
  }

  @Test
  public void joinsAddressLines() {
    Address a = new Address(Locale.US);
    a.setAddressLine(0, "1 Infinite Loop");
    a.setAddressLine(1, " ");
    a.setAddressLine(2, "Cupertino, CA 95014 ");
    assertEquals("1 Infinite Loop, Cupertino, CA 95014", Places.lines(a));
    assertNull(Places.lines(new Address(Locale.US)));
  }

  @Test
  public void encodesNoAddressesAsAnEmptyList() throws Exception {
    List<String> results =
        Arrays.asList(Places.encode(null), Places.encode(Collections.<Address>emptyList()));
    for (String json : results) {
      JSONObject result = new JSONObject(json);
      assertEquals(Places.PLACES, result.getInt("code"));
      assertEquals(0, result.getJSONArray("places").length());
    }
  }

  @Test
  public void encodesErrors() throws Exception {
    JSONObject withMessage = new JSONObject(Places.error(Places.FAILED, "grpc failed"));
    assertEquals(Places.FAILED, withMessage.getInt("code"));
    assertEquals("grpc failed", withMessage.getString("message"));
    JSONObject without = new JSONObject(Places.error(Places.TIMEOUT, null));
    assertEquals(Places.TIMEOUT, without.getInt("code"));
    assertFalse(without.has("message"));
  }
}
