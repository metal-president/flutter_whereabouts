import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geocoding/testing.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

Place _place(double latitude, [String? address]) =>
    Place(latitude: latitude, longitude: 139.77, formattedAddress: address);

final class _Provider extends GeocodingProvider {
  final calls = <String>[];
  List<Place> places = [];
  bool available = true;
  Future<List<Place>>? pending;

  Future<bool>? availability;

  @override
  Future<bool> isAvailable() => availability ?? Future.value(available);

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
  }) {
    calls.add('reverse $latitude $longitude $locale $maxResults');
    return pending ?? Future.value(places);
  }

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
  }) {
    calls.add('forward $address $locale $maxResults');
    return pending ?? Future.value(places);
  }
}

void main() {
  group('with the fake', () {
    late FakeGeocoding fake;

    setUp(() => GeocodingTesting.install(fake = FakeGeocoding()));
    tearDown(GeocodingTesting.reset);

    test('reverse returns the places and records the request', () async {
      fake.setReverse([_place(35.68, 'Tokyo')]);
      final places = await Geocoding.reverse(
        35.68,
        139.77,
        locale: const Locale('ja'),
        maxResults: 2,
        timeout: const Duration(seconds: 3),
      );
      expect(places, [_place(35.68, 'Tokyo')]);
      expect(
        fake.requests.single,
        const GeocodingRequest(
          method: 'reverse',
          latitude: 35.68,
          longitude: 139.77,
          locale: Locale('ja'),
          maxResults: 2,
          timeout: Duration(seconds: 3),
        ),
      );
    });

    test('forward returns the places with the defaults', () async {
      fake.setForward([_place(35.68)]);
      expect(await Geocoding.forward('Tokyo'), [_place(35.68)]);
      expect(
        fake.requests.single,
        const GeocodingRequest(
          method: 'forward',
          address: 'Tokyo',
          locale: null,
          maxResults: Geocoding.defaultMaxResults,
          timeout: Geocoding.defaultTimeout,
        ),
      );
      expect(fake.callCount('forward'), 1);
      expect(fake.callCount('reverse'), 0);
    });

    test('errors reach the caller', () async {
      fake
        ..setReverseError(const GeocodingRateLimitException())
        ..setForwardError(const GeocodingNetworkException());
      await expectLater(
        Geocoding.reverse(0, 0),
        throwsA(isA<GeocodingRateLimitException>()),
      );
      await expectLater(
        Geocoding.forward('x'),
        throwsA(isA<GeocodingNetworkException>()),
      );
    });

    test('keeps at most maxResults places', () async {
      fake.setForward([_place(1), _place(2), _place(3)]);
      final places = await Geocoding.forward('x', maxResults: 2);
      expect(places, [_place(1), _place(2)]);
      expect(() => places.add(_place(4)), throwsUnsupportedError);
    });

    test('a call without a result set is a StateError', () async {
      await expectLater(Geocoding.reverse(0, 0), throwsStateError);
      await expectLater(Geocoding.forward('x'), throwsStateError);
    });

    test('isAvailable', () async {
      expect(await Geocoding.isAvailable(), isTrue);
      fake.available = false;
      expect(await Geocoding.isAvailable(), isFalse);
    });

    test('gives up after the timeout', () async {
      fake.onReverse((_, _, _) => Completer<List<Place>>().future);
      const timeout = Duration(milliseconds: 50);
      final clock = Stopwatch()..start();
      await expectLater(
        Geocoding.reverse(0, 0, timeout: timeout),
        throwsA(
          isA<GeocodingTimeoutException>().having(
            (e) => e.timeout,
            'timeout',
            timeout,
          ),
        ),
      );
      expect(clock.elapsed, greaterThanOrEqualTo(timeout));
    });

    test('the fake wins over a provider', () async {
      final provider = _Provider();
      Geocoding.provider = provider;
      addTearDown(() => Geocoding.provider = null);
      fake.setForward([_place(1)]);
      expect(await Geocoding.forward('x'), [_place(1)]);
      expect(provider.calls, isEmpty);
    });

    test('clearRequests', () async {
      fake.setForward(const []);
      await Geocoding.forward('x');
      fake.clearRequests();
      expect(fake.requests, isEmpty);
    });
  });

  group('arguments', () {
    test('rejects coordinates out of range', () async {
      await expectLater(Geocoding.reverse(91, 0), throwsRangeError);
      await expectLater(Geocoding.reverse(0, -181), throwsRangeError);
      await expectLater(Geocoding.reverse(double.nan, 0), throwsRangeError);
    });

    test('rejects a blank address', () async {
      await expectLater(Geocoding.forward('  '), throwsArgumentError);
    });

    test('rejects a non-positive maxResults or timeout', () async {
      await expectLater(
        Geocoding.forward('x', maxResults: 0),
        throwsArgumentError,
      );
      await expectLater(
        Geocoding.reverse(0, 0, timeout: Duration.zero),
        throwsArgumentError,
      );
    });
  });

  group('with a provider', () {
    late _Provider provider;

    setUp(() => Geocoding.provider = provider = _Provider());
    tearDown(() => Geocoding.provider = null);

    test('receives the calls', () async {
      provider.places = [_place(1)];
      expect(await Geocoding.reverse(1, 2, locale: const Locale('en', 'US')), [
        _place(1),
      ]);
      expect(await Geocoding.forward('x', maxResults: 3), [_place(1)]);
      expect(provider.calls, ['reverse 1.0 2.0 en_US 5', 'forward x null 3']);
    });

    test('isAvailable', () async {
      expect(await Geocoding.isAvailable(), isTrue);
      provider.available = false;
      expect(await Geocoding.isAvailable(), isFalse);
    });

    test('isAvailable is false when the provider does not answer', () async {
      provider.availability = Completer<bool>().future;
      const timeout = Duration(milliseconds: 50);
      final clock = Stopwatch()..start();
      expect(await Geocoding.isAvailable(timeout: timeout), isFalse);
      expect(clock.elapsed, greaterThanOrEqualTo(timeout));
      await expectLater(
        Geocoding.isAvailable(timeout: Duration.zero),
        throwsArgumentError,
      );
    });

    test('is cut to maxResults', () async {
      provider.places = [_place(1), _place(2)];
      expect(await Geocoding.forward('x', maxResults: 1), [_place(1)]);
    });

    test('is bounded by the timeout', () async {
      provider.pending = Completer<List<Place>>().future;
      await expectLater(
        Geocoding.forward('x', timeout: const Duration(milliseconds: 50)),
        throwsA(isA<GeocodingTimeoutException>()),
      );
    });
  });

  group('Place', () {
    test('rejects coordinates out of range', () {
      expect(() => Place(latitude: 90.1, longitude: 0), throwsRangeError);
      expect(() => Place(latitude: 0, longitude: 180.1), throwsRangeError);
    });

    test('equality covers every field', () {
      Place build({String? postalCode}) => Place(
        latitude: 1,
        longitude: 2,
        formattedAddress: 'a',
        name: 'b',
        isoCountryCode: 'JP',
        country: 'c',
        administrativeArea: 'd',
        subAdministrativeArea: 'e',
        locality: 'f',
        subLocality: 'g',
        thoroughfare: 'h',
        subThoroughfare: 'i',
        postalCode: postalCode,
      );
      expect(build(postalCode: 'j'), build(postalCode: 'j'));
      expect(build(postalCode: 'j').hashCode, build(postalCode: 'j').hashCode);
      expect(build(postalCode: 'j'), isNot(build()));
    });

    test('toString shows the coordinates and the address', () {
      expect(_place(1, 'Tokyo').toString(), 'Place(1.0, 139.77, Tokyo)');
    });
  });
}
