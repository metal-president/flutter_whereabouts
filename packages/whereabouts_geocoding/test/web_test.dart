@TestOn('browser')
library;

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

final class _Provider extends GeocodingProvider {
  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
  }) async => [Place(latitude: latitude, longitude: longitude)];

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
  }) async => [Place(latitude: 1, longitude: 2, formattedAddress: address)];
}

void main() {
  test('the web has no geocoder of its own', () async {
    expect(await Geocoding.isAvailable(), isFalse);
    await expectLater(
      Geocoding.forward('Tokyo'),
      throwsA(
        isA<GeocodingUnavailableException>().having(
          (e) => e.reason,
          'reason',
          GeocodingUnavailableReason.unsupportedPlatform,
        ),
      ),
    );
  });

  test('a provider makes it available', () async {
    Geocoding.provider = _Provider();
    addTearDown(() => Geocoding.provider = null);
    expect(await Geocoding.isAvailable(), isTrue);
    expect(await Geocoding.reverse(1, 2), [Place(latitude: 1, longitude: 2)]);
    expect(await Geocoding.forward('Tokyo'), [
      Place(latitude: 1, longitude: 2, formattedAddress: 'Tokyo'),
    ]);
  });
}
