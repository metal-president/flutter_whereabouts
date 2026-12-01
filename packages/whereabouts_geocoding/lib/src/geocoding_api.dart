import 'dart:async';
import 'dart:ui' show Locale;

import 'exceptions.dart';
import 'place.dart';
import 'platform.dart';
import 'provider.dart';

/// Forward and reverse geocoding.
///
/// iOS uses Apple's geocoder (MapKit on iOS 26+, Core Location before),
/// Android the platform `Geocoder`. Neither needs a location permission.
/// The web has no geocoder of its own: set [provider].
///
/// Every future completes: calls give up after `timeout` with a
/// [GeocodingTimeoutException]. Errors are [GeocodingException]s; nothing
/// found is an empty list.
abstract final class Geocoding {
  /// The default `timeout`: 10 seconds.
  static const defaultTimeout = Duration(seconds: 10);

  /// The default `maxResults`: 5.
  static const defaultMaxResults = 5;

  /// A geocoder to use instead of the platform's, on every platform; null
  /// (the default) for the platform's. The web needs one.
  static GeocodingProvider? get provider => GeocodingRegistry.provider;

  static set provider(GeocodingProvider? value) =>
      GeocodingRegistry.provider = value;

  /// Whether geocoding can be used: false on an Android device without a
  /// geocoder, and on the web or desktop without a [provider].
  ///
  /// A true result does not promise that a request succeeds: the geocoder
  /// still needs a network connection.
  ///
  /// The platforms answer at once; a [provider] may take longer, for example
  /// when it asks its service. Without an answer within [timeout], the result
  /// is false.
  ///
  /// Throws an [ArgumentError] if [timeout] is not positive.
  static Future<bool> isAvailable({Duration timeout = defaultTimeout}) async {
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'must be positive');
    }
    return GeocodingRegistry.platform.isAvailable().timeout(
      timeout,
      onTimeout: () => false,
    );
  }

  /// The addresses at [latitude], [longitude], most relevant first, at most
  /// [maxResults]. Often just one.
  ///
  /// [locale] is the language of the addresses; null for the device's
  /// language. It applies to this request only.
  ///
  /// Throws [GeocodingTimeoutException] after [timeout]. On iOS the time a
  /// request waits for earlier ones counts too: requests run one at a time.
  ///
  /// Throws an [ArgumentError] if a coordinate is out of range, or
  /// [maxResults] or [timeout] is not positive.
  static Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    Locale? locale,
    int maxResults = defaultMaxResults,
    Duration timeout = defaultTimeout,
  }) async {
    if (!(latitude >= -90 && latitude <= 90)) {
      throw RangeError.range(latitude, -90, 90, 'latitude');
    }
    if (!(longitude >= -180 && longitude <= 180)) {
      throw RangeError.range(longitude, -180, 180, 'longitude');
    }
    _checkOptions(maxResults, timeout);
    return _limit(
      GeocodingRegistry.platform.reverse(
        latitude,
        longitude,
        locale: locale,
        maxResults: maxResults,
        timeout: timeout,
      ),
      maxResults,
      timeout,
    );
  }

  /// The places that match [address] (an address or a place name), most
  /// relevant first, at most [maxResults].
  ///
  /// [locale] is the language of the results; null for the device's
  /// language. It applies to this request only.
  ///
  /// Throws [GeocodingTimeoutException] after [timeout]. On iOS the time a
  /// request waits for earlier ones counts too: requests run one at a time.
  ///
  /// Throws an [ArgumentError] if [address] is blank, or [maxResults] or
  /// [timeout] is not positive.
  static Future<List<Place>> forward(
    String address, {
    Locale? locale,
    int maxResults = defaultMaxResults,
    Duration timeout = defaultTimeout,
  }) async {
    if (address.trim().isEmpty) {
      throw ArgumentError.value(address, 'address', 'must not be blank');
    }
    _checkOptions(maxResults, timeout);
    return _limit(
      GeocodingRegistry.platform.forward(
        address,
        locale: locale,
        maxResults: maxResults,
        timeout: timeout,
      ),
      maxResults,
      timeout,
    );
  }

  static void _checkOptions(int maxResults, Duration timeout) {
    if (maxResults < 1) {
      throw ArgumentError.value(maxResults, 'maxResults', 'must be positive');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'must be positive');
    }
  }

  /// Stops waiting after [timeout] (the native side has its own timer; this
  /// also bounds a provider), and keeps at most [maxResults] places.
  static Future<List<Place>> _limit(
    Future<List<Place>> places,
    int maxResults,
    Duration timeout,
  ) async {
    final list = await places.timeout(
      timeout,
      onTimeout: () => throw GeocodingTimeoutException(timeout),
    );
    return List.unmodifiable(
      list.length > maxResults ? list.sublist(0, maxResults) : list,
    );
  }
}
