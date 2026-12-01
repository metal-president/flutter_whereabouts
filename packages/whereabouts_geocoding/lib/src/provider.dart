import 'dart:ui' show Locale;

import 'place.dart';

/// A geocoder that an app supplies, for example one that calls a web
/// service. Set it as `Geocoding.provider` to use it instead of the
/// platform's geocoder, on any platform. The web has no geocoder of its
/// own, so it needs one.
///
/// ```dart
/// class MyGeocoder extends GeocodingProvider {
///   @override
///   Future<List<Place>> reverse(
///     double latitude,
///     double longitude, {
///     required Locale? locale,
///     required int maxResults,
///   }) async => [/* places from your service */];
///
///   @override
///   Future<List<Place>> forward(
///     String address, {
///     required Locale? locale,
///     required int maxResults,
///   }) async => [/* places from your service */];
/// }
/// ```
///
/// Rules for implementations:
/// - Return an empty list when nothing is found.
/// - Throw a `GeocodingException` for a failure, so apps handle every
///   provider the same way. Other errors reach the caller unchanged.
/// - `Geocoding` applies the timeout and cuts the list to `maxResults`;
///   a provider does not need to.
abstract class GeocodingProvider {
  /// Allows subclasses.
  const GeocodingProvider();

  /// Whether the provider can geocode right now. True by default.
  Future<bool> isAvailable() async => true;

  /// The places at [latitude], [longitude], most relevant first, at most
  /// [maxResults]. [locale] is the language of the result; null for the
  /// provider's default.
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
  });

  /// The places that match [address], most relevant first, at most
  /// [maxResults]. [locale] is the language of the result; null for the
  /// provider's default.
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
  });
}
