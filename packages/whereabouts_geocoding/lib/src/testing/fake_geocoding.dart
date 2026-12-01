import 'dart:async';
import 'dart:ui' show Locale;

import 'package:meta/meta.dart';

import '../exceptions.dart';
import '../place.dart';
import '../platform.dart';

/// Installs a [FakeGeocoding].
abstract final class GeocodingTesting {
  /// Sends every `Geocoding` call to [fake] until [reset], also when
  /// `Geocoding.provider` is set. Call it in `setUp`.
  static void install(FakeGeocoding fake) => GeocodingRegistry.install(fake);

  /// Goes back to the provider or the platform's geocoder. Call it in
  /// `tearDown`.
  static void reset() => GeocodingRegistry.reset();
}

/// One `Geocoding.reverse` or `Geocoding.forward` call, recorded by
/// [FakeGeocoding.requests].
@immutable
final class GeocodingRequest {
  /// Creates a record.
  const GeocodingRequest({
    required this.method,
    this.latitude,
    this.longitude,
    this.address,
    required this.locale,
    required this.maxResults,
    required this.timeout,
  });

  /// `reverse` or `forward`.
  final String method;

  /// The latitude of `reverse`, else null.
  final double? latitude;

  /// The longitude of `reverse`, else null.
  final double? longitude;

  /// The address of `forward`, else null.
  final String? address;

  /// The locale asked for, or null.
  final Locale? locale;

  /// The maximum number of results asked for.
  final int maxResults;

  /// The timeout of the call.
  final Duration timeout;

  @override
  bool operator ==(Object other) =>
      other is GeocodingRequest &&
      other.method == method &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.address == address &&
      other.locale == locale &&
      other.maxResults == maxResults &&
      other.timeout == timeout;

  @override
  int get hashCode => Object.hash(
    method,
    latitude,
    longitude,
    address,
    locale,
    maxResults,
    timeout,
  );

  @override
  String toString() => method == 'reverse'
      ? 'GeocodingRequest(reverse, $latitude, $longitude, locale: $locale, '
            'maxResults: $maxResults, timeout: $timeout)'
      : 'GeocodingRequest(forward, $address, locale: $locale, '
            'maxResults: $maxResults, timeout: $timeout)';
}

/// A fake geocoder for app tests. Set what the code under test needs;
/// calling `Geocoding.reverse` or `Geocoding.forward` before a result is set
/// throws a [StateError], so tests never reach the OS.
///
/// ```dart
/// late FakeGeocoding fake;
/// setUp(() => GeocodingTesting.install(fake = FakeGeocoding()));
/// tearDown(GeocodingTesting.reset);
///
/// test('shows the address', () async {
///   fake.setReverse([Place(latitude: 35.68, longitude: 139.77)]);
///   ...
/// });
/// ```
class FakeGeocoding extends GeocodingPlatform {
  /// Creates a fake with no results set: `Geocoding.reverse` and
  /// `Geocoding.forward` throw until a test sets one, and
  /// `Geocoding.isAvailable` returns true.
  FakeGeocoding();

  Future<List<Place>> Function(
    double latitude,
    double longitude,
    Locale? locale,
  )?
  _reverse;
  Future<List<Place>> Function(String address, Locale? locale)? _forward;
  final _requests = <GeocodingRequest>[];

  /// What `Geocoding.isAvailable` returns. True by default.
  bool available = true;

  /// Every `reverse` and `forward` call, in order.
  List<GeocodingRequest> get requests => List.unmodifiable(_requests);

  /// Makes `Geocoding.reverse` return [places].
  void setReverse(List<Place> places) =>
      _reverse = (_, _, _) => Future.value(places);

  /// Makes `Geocoding.reverse` throw [error].
  void setReverseError(GeocodingException error) =>
      _reverse = (_, _, _) => Future.error(error);

  /// Makes `Geocoding.reverse` return what [handler] returns, for example a
  /// future that never completes to test the timeout.
  void onReverse(
    Future<List<Place>> Function(
      double latitude,
      double longitude,
      Locale? locale,
    )
    handler,
  ) => _reverse = handler;

  /// Makes `Geocoding.forward` return [places].
  void setForward(List<Place> places) =>
      _forward = (_, _) => Future.value(places);

  /// Makes `Geocoding.forward` throw [error].
  void setForwardError(GeocodingException error) =>
      _forward = (_, _) => Future.error(error);

  /// Makes `Geocoding.forward` return what [handler] returns.
  void onForward(
    Future<List<Place>> Function(String address, Locale? locale) handler,
  ) => _forward = handler;

  /// How many times [method] (`reverse` or `forward`) was called.
  int callCount(String method) =>
      _requests.where((r) => r.method == method).length;

  /// Forgets the recorded [requests].
  void clearRequests() => _requests.clear();

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) {
    _requests.add(
      GeocodingRequest(
        method: 'reverse',
        latitude: latitude,
        longitude: longitude,
        locale: locale,
        maxResults: maxResults,
        timeout: timeout,
      ),
    );
    final handler = _reverse;
    if (handler == null) {
      throw StateError(
        'FakeGeocoding: no reverse result. Call setReverse(...), '
        'setReverseError(...) or onReverse(...) in the test setup.',
      );
    }
    return handler(latitude, longitude, locale);
  }

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) {
    _requests.add(
      GeocodingRequest(
        method: 'forward',
        address: address,
        locale: locale,
        maxResults: maxResults,
        timeout: timeout,
      ),
    );
    final handler = _forward;
    if (handler == null) {
      throw StateError(
        'FakeGeocoding: no forward result. Call setForward(...), '
        'setForwardError(...) or onForward(...) in the test setup.',
      );
    }
    return handler(address, locale);
  }
}
