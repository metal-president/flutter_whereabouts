// Calls the real geocoder on a device, simulator or emulator. Needs a network
// connection; no permission.
//
//   flutter test integration_test/geocoding_test.dart -d <device>
import 'dart:isolate';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('is available', () async {
    expect(await Geocoding.isAvailable(), isTrue);
  });

  test('reverse finds the address of Tokyo Station', () async {
    final places = await Geocoding.reverse(
      35.6812,
      139.7671,
      locale: const Locale('en'),
    );
    // ignore: avoid_print
    print('reverse en: ${places.map(_dump).join('\n')}');
    expect(places, isNotEmpty);
    expect(places.first.isoCountryCode, 'JP');
    expect(places.first.formattedAddress, isNotNull);
  });

  test('the locale applies per request', () async {
    final results = await Future.wait([
      Geocoding.reverse(35.6812, 139.7671, locale: const Locale('ja')),
      Geocoding.reverse(35.6812, 139.7671, locale: const Locale('en')),
    ]);
    // ignore: avoid_print
    print('ja: ${_dump(results[0].first)}\nen: ${_dump(results[1].first)}');
    expect(results[0].first.country, '日本');
    expect(results[1].first.country, 'Japan');
  });

  test('forward finds an address', () async {
    final places = await Geocoding.forward(
      '東京都千代田区丸の内1丁目9',
      locale: const Locale('ja'),
      maxResults: 3,
    );
    // ignore: avoid_print
    print('forward: ${places.map(_dump).join('\n')}');
    expect(places, isNotEmpty);
    expect(places.length, lessThanOrEqualTo(3));
    expect(places.first.latitude, closeTo(35.68, 0.05));
    expect(places.first.longitude, closeTo(139.77, 0.05));
  });

  test('works from an isolate without an engine', () async {
    final places = await Isolate.run(
      () => Geocoding.reverse(35.6812, 139.7671, locale: const Locale('en')),
    );
    expect(places, isNotEmpty);
    expect(places.first.isoCountryCode, 'JP');
  });

  test('nothing found is an empty list', () async {
    final places = await Geocoding.forward('zzqxv qqzzx vvqxz 0000000');
    expect(places, isEmpty);
  });

  test('a short timeout ends the call', () async {
    final clock = Stopwatch()..start();
    await expectLater(
      Geocoding.forward(
        'Shinjuku Station',
        timeout: const Duration(milliseconds: 1),
      ),
      throwsA(isA<GeocodingTimeoutException>()),
    );
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
  });
}

String _dump(Place p) => [
  p.formattedAddress,
  '${p.latitude},${p.longitude}',
  'name=${p.name}',
  'cc=${p.isoCountryCode}',
  'country=${p.country}',
  'admin=${p.administrativeArea}',
  'subAdmin=${p.subAdministrativeArea}',
  'locality=${p.locality}',
  'subLocality=${p.subLocality}',
  'street=${p.thoroughfare}',
  'number=${p.subThoroughfare}',
  'postal=${p.postalCode}',
].join(' | ');
