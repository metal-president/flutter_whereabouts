# whereabouts_geocoding

Forward and reverse geocoding for Flutter apps on iOS and Android, built on
FFI and JNI (no platform channels). On the web, and wherever you prefer
your own service, your app plugs in a provider.

- **Addresses from coordinates, coordinates from addresses** with the
  geocoder of the OS: Apple's on iOS, the platform `Geocoder` on Android.
- **No permission and no API key:** geocoding does not use the device's
  position.
- **Every call ends:** a timeout on every request, typed errors, and an
  empty list when nothing is found.
- **The language per request:** pass a `Locale`; concurrent requests in
  different languages do not mix.
- **Replaceable:** `Geocoding.provider` sends the calls to your own
  geocoder, on any platform.
- **Testable:** `package:whereabouts_geocoding/testing.dart` replaces the
  geocoder with a fake in app tests.

> **Status:** 0.1.x. Breaking changes come with a new minor version (0.2.0).

## Platform support

**Requirements:** Flutter 3.50+ (Dart 3.14+), iOS 15.0+, Android 7.0
(API 24)+.

| | iOS | Android | Web |
| --- | --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) | |
| Build | Swift Package Manager or CocoaPods | compileSdk 36 | |
| Geocoder | MapKit (iOS 26+), Core Location (earlier) | `android.location.Geocoder` | Your `GeocodingProvider` |
| `reverse`, `forward` | ✓ | ✓ (devices with a geocoder) | With a provider |

## Getting started

```bash
flutter pub add whereabouts_geocoding
```

No setup is needed: no Info.plist keys, no Android permissions and no
Google Play services library. The geocoders need a network connection.

## Usage

```dart
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

// The address at a coordinate.
final places = await Geocoding.reverse(35.6812, 139.7671);
print(places.firstOrNull?.formattedAddress);

// The coordinates of an address.
final matches = await Geocoding.forward('1 Infinite Loop, Cupertino');
for (final place in matches) {
  print('${place.latitude}, ${place.longitude}');
}
```

Each result is a `Place`: its coordinates, the whole address on one line
(`formattedAddress`, formatted for the language of the request) and the
parts of the address (`isoCountryCode`, `country`, `administrativeArea`,
`locality`, `thoroughfare`, `postalCode` and others). The parts the
geocoder did not report are null. Show `formattedAddress` to users instead
of joining the parts yourself: the order of the parts differs by country.

Pass `locale` for the language of the result, for example the app's:

```dart
Future<List<Place>> addressesIn(BuildContext context, double lat, double lng) =>
    Geocoding.reverse(lat, lng, locale: Localizations.localeOf(context));
```

Without `locale`, the device's language is used.

### Options

- `maxResults` (default 5): at most this many places. Reverse geocoding
  often returns a single place.
- `timeout` (default 10 seconds): the call ends with a
  `GeocodingTimeoutException` after it.

### Errors

Nothing found is not an error: the list is empty. Failures are
`GeocodingException`s:

```dart
try {
  final places = await Geocoding.forward('1-9-1 Marunouchi, Chiyoda, Tokyo');
  print(places.isEmpty ? 'Not found.' : places.first.formattedAddress);
} on GeocodingException catch (e) {
  switch (e) {
    case GeocodingUnavailableException(): // no geocoder: hide the feature
    case GeocodingNetworkException(): // offline: ask to check the connection
    case GeocodingRateLimitException(): // too many requests: wait
    case GeocodingTimeoutException(): // no answer in time: try again
    case GeocodingFailedException(): // another failure; see e.message
  }
}
```

`Geocoding.isAvailable()` tells whether geocoding can be used at all: it is
false on Android devices without a geocoder, and on the web without a
provider. The platforms answer at once; a provider has `timeout` (10 seconds
by default) to answer, after which the result is false.

### Your own provider

Implement `GeocodingProvider` to use another geocoder, for example a web
service, and set it once at startup. It then handles every call, on every
platform:

```dart
class MyGeocoder extends GeocodingProvider {
  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
  }) async {
    // Call your service and convert its answer.
    return [Place(latitude: latitude, longitude: longitude)];
  }

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
  }) async {
    return [];
  }
}

void main() {
  Geocoding.provider = MyGeocoder();
  runApp(const App());
}
```

The provider returns an empty list when nothing is found and throws a
`GeocodingException` for a failure. `Geocoding` applies `timeout` and
`maxResults` to it. Set `Geocoding.provider = null` to go back to the
platform's geocoder.

The package includes no provider for a web service, so it sends nothing to
a service of its choosing.

## Testing

`package:whereabouts_geocoding/testing.dart` replaces the geocoder with a
fake, so app tests reproduce results and errors without the OS or a
network. Calling `reverse` or `forward` before the test sets a result
throws, so tests never reach the OS.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geocoding/testing.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

void main() {
  late FakeGeocoding fake;

  setUp(() => GeocodingTesting.install(fake = FakeGeocoding()));
  tearDown(GeocodingTesting.reset);

  test('finds an address', () async {
    fake.setReverse([
      Place(latitude: 35.68, longitude: 139.77, formattedAddress: 'Tokyo'),
    ]);
    final places = await Geocoding.reverse(35.68, 139.77);
    expect(places.single.formattedAddress, 'Tokyo');
    expect(fake.requests.single.method, 'reverse');
  });

  test('reports a rate limit', () async {
    fake.setForwardError(const GeocodingRateLimitException());
    await expectLater(
      Geocoding.forward('Tokyo'),
      throwsA(isA<GeocodingRateLimitException>()),
    );
  });
}
```

The fake also takes handlers (`onReverse`, `onForward`, for example to test
a timeout), sets the result of `isAvailable` (`available`), and records
every request with its options (`requests`, `callCount`). It takes the
place of `Geocoding.provider` while installed.

## Platform limits

- Geocoding sends the coordinates or the address to the geocoding service
  of the platform (Apple, or the provider of the Android device's
  geocoder), which needs a network connection.
- What a geocoder finds differs by platform and country. Android also
  finds landmarks and businesses by name; Apple's geocoder finds addresses
  and the names of cities and areas, not landmarks or businesses. To search
  for places by name everywhere, use a place search service through a
  provider.
- Calls work from other isolates of the app too, for example ones started
  with `Isolate.run`.
- During development, the results of requests still running when you hot
  restart are dropped. Requests started from other isolates (such as
  `Isolate.run`) are not: on iOS they keep their place in the queue until
  they end or time out.

### iOS

- Apple limits how many geocoding requests an app may send in a short
  time. whereabouts_geocoding sends one request at a time, in order; a
  request that waits for earlier ones keeps its `timeout`. When Apple
  refuses a request, the call throws `GeocodingRateLimitException`.
  Geocode in response to the user rather than for many coordinates in a
  row, and cache the results you need again.
- Before iOS 26, Core Location reports a refused request and a network
  failure with the same error. While the device is online it is reported as
  `GeocodingRateLimitException`, and while it is offline as
  `GeocodingNetworkException`.
- On iOS 26+, the address parts other than the country and the city come
  from MapKit's placemark, which iOS 26 deprecates; `formattedAddress`
  comes from MapKit's address representations.

### Android

- Some devices have no geocoder (`Geocoder.isPresent()` is false), for
  example some devices without Google Play services. There `isAvailable` is false
  and calls throw `GeocodingUnavailableException`. Some devices also leave
  parts such as the country code empty.
- Android does not tell a network failure from other failures: every
  geocoder failure is a `GeocodingFailedException`, with the geocoder's
  message.
- Android 13 (API 33) and later use the asynchronous `Geocoder` methods;
  earlier versions run the blocking ones on a worker thread, never on the
  main thread.

### Web

- Browsers have no geocoder. Without `Geocoding.provider`, `isAvailable` is
  false and calls throw `GeocodingUnavailableException`.

## Privacy

- The package includes a privacy manifest (`PrivacyInfo.xcprivacy`). It
  collects no data and does no tracking, so the manifest declares nothing.
- The coordinates and addresses you geocode go to the platform's geocoding
  service (or to your provider). If your app sends them to a service of
  your own, declare that in your app's privacy manifest and in the App
  Privacy details in App Store Connect.

## Support policy

- Versions follow [semantic versioning](https://semver.org). Until 1.0.0, a
  minor version (0.x.0) may contain breaking changes; the changelog lists
  them.
- The minimum versions in [Platform support](#platform-support) change only
  in a new minor (before 1.0.0) or major version, as a breaking change.
- Fixes, including security fixes, are released for the latest version.

## License

MIT
