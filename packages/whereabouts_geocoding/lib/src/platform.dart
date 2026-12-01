import 'dart:ui' show Locale;

import 'exceptions.dart';
import 'place.dart';
import 'platform_stub.dart'
    if (dart.library.js_interop) 'web/web_platform.dart'
    if (dart.library.ffi) 'native/native_platform.dart';
import 'provider.dart';

/// What a platform implements. Internal: apps use `Geocoding`, tests use
/// `FakeGeocoding`.
///
/// Rules for implementations:
/// - Every returned future completes, within `timeout` for [reverse] and
///   [forward]; `Geocoding` also stops waiting after it.
/// - Errors are [GeocodingException]s.
abstract class GeocodingPlatform {
  /// Allows subclasses.
  const GeocodingPlatform();

  /// Whether the platform can geocode.
  Future<bool> isAvailable();

  /// Reverse geocoding.
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  });

  /// Forward geocoding.
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  });
}

/// The platform for platforms without a geocoder: unavailable.
final class UnavailablePlatform extends GeocodingPlatform {
  /// Creates the platform.
  const UnavailablePlatform();

  static const _error = GeocodingUnavailableException(
    GeocodingUnavailableReason.unsupportedPlatform,
    'This platform has no geocoder. Set Geocoding.provider.',
  );

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) => Future.error(_error);

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) => Future.error(_error);
}

/// A [GeocodingProvider] as a platform. `Geocoding` applies the timeout.
final class ProviderPlatform extends GeocodingPlatform {
  /// Wraps [provider].
  const ProviderPlatform(this.provider);

  /// The app's provider.
  final GeocodingProvider provider;

  @override
  Future<bool> isAvailable() => provider.isAvailable();

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) => provider.reverse(
    latitude,
    longitude,
    locale: locale,
    maxResults: maxResults,
  );

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) => provider.forward(address, locale: locale, maxResults: maxResults);
}

/// Picks the platform implementation.
abstract final class GeocodingRegistry {
  static GeocodingPlatform? _override;

  /// The app's provider, used instead of the native platform. Set through
  /// `Geocoding.provider`.
  static GeocodingProvider? provider;

  /// The installed test platform, else the app's provider, else the native
  /// one.
  static GeocodingPlatform get platform {
    if (_override case final override?) return override;
    if (provider case final provider?) return ProviderPlatform(provider);
    return _native;
  }

  static final GeocodingPlatform _native = createPlatform();

  /// Sends every call to [platform] until [reset], whatever the provider.
  /// For tests; use `GeocodingTesting.install` from
  /// `package:whereabouts_geocoding/testing.dart`.
  static void install(GeocodingPlatform platform) => _override = platform;

  /// Goes back to the provider or the native implementation.
  static void reset() => _override = null;
}
