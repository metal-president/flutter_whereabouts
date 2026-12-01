import 'dart:convert';

import '../exceptions.dart';
import '../place.dart';

/// Result codes shared by the Swift and Java bridges.
abstract final class NativeCode {
  static const places = 0;
  static const noGeocoder = 1;
  static const network = 2;
  static const rateLimit = 3;
  static const timeout = 4;
  static const failed = 5;
}

/// [maxResults] for the bridges, which take a 32-bit integer on Android.
/// `Geocoding` cuts the list to the full count.
int nativeMaxResults(int maxResults) =>
    maxResults > _int32Max ? _int32Max : maxResults;

/// [timeout] in milliseconds for the bridges' timers, at most about 24 days
/// (larger values overflow them). `Geocoding` keeps its own timer for
/// longer timeouts.
int nativeTimeoutMillis(Duration timeout) =>
    timeout.inMilliseconds > _int32Max ? _int32Max : timeout.inMilliseconds;

const _int32Max = 0x7fffffff;

/// Turns a bridge result into places, or throws the [GeocodingException] it
/// reports.
///
/// A result is a JSON object: `code` ([NativeCode]), `places` (for code 0)
/// and an optional `message`. Each place has `latitude` and `longitude` and
/// optional strings named like the fields of [Place].
///
/// A place without valid coordinates takes [fallback] when given (reverse
/// geocoding: the coordinates asked for), and is dropped otherwise.
/// [timeout] is reported by a [GeocodingTimeoutException].
List<Place> decodeNativeResult(
  String json, {
  required Duration timeout,
  ({double latitude, double longitude})? fallback,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw const GeocodingFailedException(
      'The geocoder sent an invalid result.',
    );
  }
  if (decoded is! Map<String, Object?>) {
    throw const GeocodingFailedException(
      'The geocoder sent an invalid result.',
    );
  }
  final message = decoded['message'];
  final text = message is String && message.isNotEmpty ? message : null;
  switch (decoded['code']) {
    case NativeCode.places:
      final places = decoded['places'];
      if (places is! List) return const [];
      return [
        for (final place in places)
          if (place is Map<String, Object?>) ?_place(place, fallback),
      ];
    case NativeCode.noGeocoder:
      throw GeocodingUnavailableException(
        GeocodingUnavailableReason.noGeocoder,
        text ?? 'This device has no geocoder.',
      );
    case NativeCode.network:
      throw text == null
          ? const GeocodingNetworkException()
          : GeocodingNetworkException(text);
    case NativeCode.rateLimit:
      throw text == null
          ? const GeocodingRateLimitException()
          : GeocodingRateLimitException(text);
    case NativeCode.timeout:
      throw GeocodingTimeoutException(timeout);
    case NativeCode.failed:
      throw GeocodingFailedException(text ?? 'Geocoding failed.');
    default:
      throw GeocodingFailedException(
        'Unexpected result code ${decoded['code']}.',
      );
  }
}

Place? _place(
  Map<String, Object?> v,
  ({double latitude, double longitude})? fallback,
) {
  var latitude = _number(v['latitude']);
  var longitude = _number(v['longitude']);
  if (latitude == null ||
      longitude == null ||
      latitude.abs() > 90 ||
      longitude.abs() > 180) {
    if (fallback == null) return null;
    (:latitude, :longitude) = fallback;
  }
  String? text(String key) {
    final value = v[key];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  return Place(
    latitude: latitude,
    longitude: longitude,
    formattedAddress: text('formattedAddress'),
    name: text('name'),
    isoCountryCode: text('isoCountryCode')?.toUpperCase(),
    country: text('country'),
    administrativeArea: text('administrativeArea'),
    subAdministrativeArea: text('subAdministrativeArea'),
    locality: text('locality'),
    subLocality: text('subLocality'),
    thoroughfare: text('thoroughfare'),
    subThoroughfare: text('subThoroughfare'),
    postalCode: text('postalCode'),
  );
}

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;
