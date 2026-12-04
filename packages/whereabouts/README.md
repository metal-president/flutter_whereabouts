# whereabouts

Location for Flutter apps on iOS, Android and the web, built on FFI and JNI
(no platform channels).

- **One call for a position:** `current` with a timeout on every platform,
  or the position the device already knows.
- **Position updates** on iOS and Android, which go on while location
  services are turned off and on.
- **With or without Google Play services** on Android, chosen at build time.
- **Testable:** `package:whereabouts/testing.dart` replaces the platform
  with a fake in app tests.

Background tracking, geofencing and geocoding are separate packages:

- [`whereabouts_tracking`](https://pub.dev/packages/whereabouts_tracking):
  position updates that go on while the app is in the background, with
  "while using the app" permission.
- [`whereabouts_tracking_always`](https://pub.dev/packages/whereabouts_tracking_always):
  tracking that goes on after the app has ended, with "always" permission.
- [`whereabouts_geofence`](https://pub.dev/packages/whereabouts_geofence):
  geofencing, with events while the app is not running.
- [`whereabouts_geocoding`](https://pub.dev/packages/whereabouts_geocoding):
  forward and reverse geocoding (addresses ↔ coordinates).

> **Status:** 0.4.x. Breaking changes come with a new minor version (0.5.0).

## Platform support

**Requirements:** Flutter 3.50+, iOS 15.0+, Android 7.0 (API 24)+. On the
web, pages must be served over HTTPS (or from localhost).

| | iOS | Android | Web |
| --- | --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) | Browsers with the Geolocation API |
| Build | Swift Package Manager or CocoaPods | | |
| Location source | Core Location | Google Play services (default) or the platform `LocationManager` | Geolocation API |
| `current` | ✓ | ✓ | ✓ |
| `lastKnown` | ✓ | ✓ | |
| `watch` | ✓ | ✓ | |

## Getting started

```bash
flutter pub add whereabouts
```

whereabouts does not ask for the location permission and does not turn
location services on. Ask with a permission package before calling, for
example [grant_location](https://pub.dev/packages/grant_location):

```dart
import 'package:grant_location/grant_location.dart';

final result = await grant.location.request();
if (result.status.isUsable) {
  final position = await Whereabouts.current();
}
```

Without the permission, calls throw `PermissionMissingException`; with
location services off, `ServiceDisabledException`. On Android,
[grant_location_gms](https://pub.dev/packages/grant_location_gms) asks the
user to turn location services on with the Google Play services dialog.

### iOS

Add a usage description to your app's `ios/Runner/Info.plist`. iOS shows it
when it asks the user for location permission:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Shows your position on the map.</string>
```

For privacy declarations, see [Privacy](#privacy).

### Android

Add the location permission your app uses to
`android/app/src/main/AndroidManifest.xml`. The package declares none, so
the app chooses which one it asks for:

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
```

`ACCESS_FINE_LOCATION` alone is enough: Android 12 and later add
`ACCESS_COARSE_LOCATION` to every app that declares it. An app that uses
approximate location only declares `ACCESS_COARSE_LOCATION` instead.

Google Play services location is used by default. To build without it, add
this line to your app's `android/gradle.properties`:

```properties
whereabouts.useGms=false
```

## Usage

```dart
import 'package:whereabouts/whereabouts.dart';

try {
  final position = await Whereabouts.current();
  print('${position.latitude}, ${position.longitude}');
} on PermissionMissingException {
  // Ask for the location permission, then try again.
} on ServiceDisabledException {
  // Ask the user to turn location services on.
} on LocationTimeoutException {
  // No position in time: try again, or use lastKnown.
} on WhereaboutsException catch (e) {
  print(e);
}
```

`current` gives up after `timeout`, 15 seconds by default, with a
`LocationTimeoutException`; it never waits forever. On iOS a single
position can take several seconds while the device works towards the
requested `accuracy`; if that takes too long, iOS returns a less accurate
position.

With `maxAge`, `current` returns a position the device already has, if it
is no older than `maxAge`, instead of determining a new one:

```dart
// A position from the last minute is good enough.
final recent = await Whereabouts.current(maxAge: const Duration(minutes: 1));

// What the device already knows, or null; it may be old.
final last = await Whereabouts.lastKnown();
print('${recent.timestamp} ${last?.timestamp}');
```

### Watching positions

`watch` returns a `LocationWatch`. Updates start when you listen to its
`events` and stop when you cancel the subscription:

```dart
final watch = Whereabouts.watch(
  const WatchSettings(accuracy: Accuracy.high, distanceFilter: 10),
);
final subscription = watch.events.listen(
  (event) {
    switch (event) {
      case PositionUpdate(:final position):
        print('${position.latitude}, ${position.longitude}');
      case ServiceDisabled():
        print('Location services are off; waiting for them.');
      case SignalLost(:final since):
        print('No position since $since.');
      case Paused() || Resumed() || ServiceEnabled():
        break;
    }
  },
  onError: (Object error) {
    // A WhereaboutsException, such as PermissionMissingException, ends the
    // watch.
  },
);

// Change the settings while it runs, without subscribing again.
await watch.update(const WatchSettings(accuracy: Accuracy.low));

await subscription.cancel();
```

Turning location services off does not end a watch: it sends
`ServiceDisabled`, then `ServiceEnabled` and new positions once they are
back on, also when they were off at the start.

`distanceFilter` means slightly different things on each platform:

- **iOS**: a position is sent once the device has moved that far from the
  last one. iOS has no time interval, so `interval` is ignored.
- **Android**: positions come about every `interval` (faster when other
  apps ask for positions, down to `minUpdateInterval`), and only if the
  device has moved that far. The device still determines positions every
  `interval` while it does not move, so raise `interval` to save power.

### Filtering positions

`WatchSettings.filter` drops positions before they reach `events`: too
inaccurate, too old, or too far from the last one to be real. Each value
that is set checks one thing; by default nothing is dropped:

```dart
final watch = Whereabouts.watch(
  const WatchSettings(
    filter: PositionFilter(
      maxAccuracy: 50, // meters
      maxAge: Duration(seconds: 30),
      maxSpeed: 70, // meters per second, about 250 km/h
    ),
  ),
);
```

- `maxAccuracy` drops positions whose `horizontalAccuracy` is larger, as
  the platform reports it: on Android the radius of 68% confidence, while
  iOS does not say. With only approximate location allowed, positions are
  accurate to a kilometer or more, so a smaller `maxAccuracy` drops all of
  them. Ask for precise location, for example with
  `grant.location.requestPrecise()` of grant_location, or allow more.
- `maxAge` drops positions older than that when they arrive, such as the
  position iOS may already have when a watch starts. On Android, with
  `maxUpdateDelay`, positions come in batches up to that late: a smaller
  `maxAge` drops the older positions of each batch.
- `maxSpeed` drops jumps: positions that would mean moving faster than
  that from the last position passed, beyond what the accuracies of both
  allow. A wrong place that lasts a few seconds is dropped as a whole.
  When dropped positions keep agreeing with each other (at least 3, over
  at least 10 seconds), the newest one is passed, so a wrong position
  passed earlier does not hold back the later ones for long.

The filter runs in Dart, so it behaves the same on iOS, Android and with
`FakeWhereabouts`, and `update` changes it while the watch runs. When it
drops every position that comes for 30 seconds, the watch sends
`SignalLost` (unless the platform has sent one). A longer time without
positions than 30 seconds (on Android, 3 intervals if longer, plus
`maxUpdateDelay`), as with a `distanceFilter` while the device does not
move, starts the 30 seconds again: only the platform knows whether
positions should have come. So with a `distanceFilter`, positions that come
further apart than that and are all dropped send no `SignalLost`, as the
platform sends none without positions then. In tests with `fakeAsync`, set
`FakeWhereabouts.clock` to `clock.now` of package:clock so that `elapse`
counts.

[`whereabouts_tracking_always`](https://pub.dev/packages/whereabouts_tracking_always)
applies the filter after the app has ended too from version 0.1.1; 0.1.0
applies it only while the app runs.

## Testing

`package:whereabouts/testing.dart` replaces the platform with a fake, so app
tests reproduce positions, events and errors without the OS. Calling
`Whereabouts.current` before the test sets a result throws, so tests never
reach the OS.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';

void main() {
  late FakeWhereabouts fake;

  setUp(() => WhereaboutsTesting.install(fake = FakeWhereabouts()));
  tearDown(WhereaboutsTesting.reset);

  test('reports a missing permission', () async {
    fake.setCurrentError(const PermissionMissingException());
    await expectLater(
      Whereabouts.current(),
      throwsA(isA<PermissionMissingException>()),
    );
  });

  test('receives position updates', () async {
    final position = Position(
      latitude: 35.68,
      longitude: 139.76,
      horizontalAccuracy: 5,
      timestamp: DateTime.now(),
    );
    final events = <LocationEvent>[];
    final subscription = Whereabouts.watch().events.listen(events.add);
    fake.emit(PositionUpdate(position));
    await pumpEventQueue();
    expect(events, [PositionUpdate(position)]);
    await subscription.cancel();
  });
}
```

`FakeWhereabouts` also sets the last known position (`lastKnownPosition`),
a handler for `current` (`onCurrent`, for example to test a timeout),
records the options of each `current` call (`currentRequests`), ends
watches with an error (`emitError`), shows the running watches and their
settings (`activeWatches`), and records every call (`calls`, `callCount`).

## Platform limits

- Calls from isolates without a Flutter engine (for example started with
  `Isolate.spawn`) are not supported.
- During development, the results of requests and watches still running
  when you hot restart are dropped. Their native work ends once the
  restarted app first calls whereabouts; until then, a watch keeps the
  device determining positions.

### iOS

- Foreground ("when in use") location only: the package does not use the
  "always" authorization APIs. For updates in the background, see
  [`whereabouts_tracking`](https://pub.dev/packages/whereabouts_tracking)
  and [`whereabouts_tracking_always`](https://pub.dev/packages/whereabouts_tracking_always).
- iOS can pause updates while the device does not move, but does not resume
  them by itself, so whereabouts keeps updates running by default. With
  `IosWatchSettings(pausesAutomatically: true)`, a pause is reported as
  `Paused` and the updates stay paused until you watch again.
- `SignalLost` comes when Core Location cannot determine a position, or
  when no position comes for 30 seconds without a distance filter.
- While location services are off, iOS may show its own alert asking the
  user to turn them on when a watch runs.

### Android

- The package declares no foreground service, so it does not keep location
  running in the background by itself. For that, see
  [`whereabouts_tracking`](https://pub.dev/packages/whereabouts_tracking)
  and [`whereabouts_tracking_always`](https://pub.dev/packages/whereabouts_tracking_always).
- `SignalLost` comes when Google Play services reports location unavailable
  for 5 seconds or one interval, whichever is longer, or when the first
  position does not come within 30 seconds. Without Play services, it comes
  when no position comes for 30 seconds (or 3 intervals) without a distance
  filter.
- While Google Play services cannot be used for a while (for example while
  it updates), `watch` sends `Paused` and then `Resumed` once it can; only a
  device with no way to determine positions ends the watch.
- On devices without Google Play services (not installed or not genuine),
  the platform `LocationManager` is used instead. While Play services is
  updating, disabled or outdated, calls throw `UnavailableException`.
- With only approximate location allowed, a new position can take a long
  time to come, with or without Google Play services: `current` may end
  with `LocationTimeoutException`, and a watch may send its first position
  late. Pass `maxAge` to accept a recent position, or use `lastKnown`.

### Web

- Browsers allow the Geolocation API only on HTTPS pages (or localhost);
  elsewhere `current` throws `UnavailableException`.
- The `timeout` of `current` starts once the user has answered the
  permission prompt, so a slow answer does not end the request. The user
  has `promptTimeout` (60 seconds by default) to answer; after that,
  `current` throws `LocationTimeoutException`. iOS and Android ignore
  `promptTimeout`, since whereabouts shows no permission prompt there.
- There is no last known position: `lastKnown` throws
  `UnavailableException`. Use `current` with `maxAge` instead.
- `watch` is not available: its stream ends with `UnavailableException`.

## Privacy

- The package includes a privacy manifest (`PrivacyInfo.xcprivacy`).
- whereabouts does not send or store positions outside the device, so the
  manifest declares no collected data, and the package does no tracking.
- If your app sends positions to a server, declare that in your app's own
  privacy manifest and in the App Privacy details in App Store Connect.
- Your app needs the usage description from [iOS](#ios).

## Support policy

- Versions follow [semantic versioning](https://semver.org). Until 1.0.0, a
  minor version (0.x.0) may contain breaking changes; the changelog lists
  them.
- The minimum versions in [Platform support](#platform-support) change only
  in a new minor (before 1.0.0) or major version, as a breaking change.
- Fixes, including security fixes, are released for the latest version.

## License

MIT
