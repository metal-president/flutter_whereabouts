package com.t_tech_app.whereabouts_geocoding;

import android.location.Address;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Encodes geocoding results for Dart as JSON. */
final class Places {
  private Places() {}

  static final int PLACES = 0;
  static final int NO_GEOCODER = 1;
  static final int TIMEOUT = 4;
  static final int FAILED = 5;

  /**
   * A result with {@code addresses}: {@code {"code": 0, "places": [...]}}. Each place has {@code
   * latitude} and {@code longitude} when known, and the address parts that are not empty.
   */
  @NonNull
  static String encode(@Nullable List<Address> addresses) {
    try {
      JSONArray places = new JSONArray();
      if (addresses != null) {
        for (Address address : addresses) {
          if (address != null) places.put(encodeAddress(address));
        }
      }
      return new JSONObject().put("code", PLACES).put("places", places).toString();
    } catch (JSONException e) {
      return error(FAILED, "The result could not be encoded.");
    }
  }

  @NonNull
  static JSONObject encodeAddress(@NonNull Address address) throws JSONException {
    JSONObject place = new JSONObject();
    if (address.hasLatitude() && address.hasLongitude()) {
      // JSONObject rejects NaN and infinities; Dart drops such coordinates.
      double latitude = address.getLatitude();
      double longitude = address.getLongitude();
      if (isFinite(latitude) && isFinite(longitude)) {
        place.put("latitude", latitude).put("longitude", longitude);
      }
    }
    put(place, "formattedAddress", lines(address));
    put(place, "name", name(address));
    put(place, "isoCountryCode", address.getCountryCode());
    put(place, "country", address.getCountryName());
    put(place, "administrativeArea", address.getAdminArea());
    put(place, "subAdministrativeArea", address.getSubAdminArea());
    put(place, "locality", address.getLocality());
    put(place, "subLocality", address.getSubLocality());
    put(place, "thoroughfare", address.getThoroughfare());
    put(place, "subThoroughfare", address.getSubThoroughfare());
    put(place, "postalCode", address.getPostalCode());
    return place;
  }

  /**
   * The feature name, or null when it is only the building or block number (such as "9"), which
   * some geocoders give for a plain street address.
   */
  @Nullable
  static String name(@NonNull Address address) {
    String name = address.getFeatureName();
    if (name == null) return null;
    String trimmed = name.trim();
    String number = address.getSubThoroughfare();
    if (number != null && trimmed.equals(number.trim())) return null;
    boolean digits = !trimmed.isEmpty();
    for (int i = 0; i < trimmed.length(); i++) {
      char c = trimmed.charAt(i);
      if (!Character.isDigit(c) && !isDash(c)) digits = false;
    }
    return digits ? null : trimmed;
  }

  /** Hyphens and dashes that join the numbers of a block or building. */
  private static boolean isDash(char c) {
    return c == '-' || c == '\uFF0D' || c == '\u2212' || (c >= '\u2010' && c <= '\u2015');
  }

  /** The address lines joined with ", ", or null when there are none. */
  @Nullable
  static String lines(@NonNull Address address) {
    StringBuilder text = new StringBuilder();
    for (int i = 0; i <= address.getMaxAddressLineIndex(); i++) {
      String line = address.getAddressLine(i);
      if (line == null || line.trim().isEmpty()) continue;
      if (text.length() > 0) text.append(", ");
      text.append(line.trim());
    }
    return text.length() == 0 ? null : text.toString();
  }

  /** An error result: {@code {"code": code, "message": message}}. */
  @NonNull
  static String error(int code, @Nullable String message) {
    try {
      JSONObject object = new JSONObject().put("code", code);
      if (message != null) object.put("message", message);
      return object.toString();
    } catch (JSONException e) {
      return "{\"code\":" + FAILED + "}";
    }
  }

  private static void put(@NonNull JSONObject place, @NonNull String key, @Nullable String value)
      throws JSONException {
    if (value != null && !value.trim().isEmpty()) place.put(key, value);
  }

  private static boolean isFinite(double value) {
    return !Double.isNaN(value) && !Double.isInfinite(value);
  }
}
