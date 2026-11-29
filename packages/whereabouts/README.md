# whereabouts

Location for Flutter apps on iOS and Android, built on FFI and JNI (no
platform channels).

> **Status:** 0.0.x, in development. This version defines the API but has
> no iOS or Android implementation yet: every call fails with
> `UnavailableException`. Do not depend on it until a release lists its
> features in the changelog.

## Platform support

**Requirements:** Flutter 3.50+ (Dart 3.14+), iOS 15.0+, Android 7.0
(API 24)+.

| | iOS | Android |
| --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) |
| Build | Swift Package Manager only (no CocoaPods) | compileSdk 36, Android Gradle Plugin 9 |
| Location source | Core Location | Google Play services (default) or the platform `LocationManager` |

## Getting started

```bash
flutter pub add whereabouts
```

### iOS

Add a usage description to your app's `ios/Runner/Info.plist`. iOS shows it
when it asks the user for location permission:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Shows your position on the map.</string>
```

For privacy declarations, see [Privacy](#privacy).

### Android

Add the location permissions your app uses to
`android/app/src/main/AndroidManifest.xml`. The package declares none, so
the app chooses which ones it asks for:

```xml
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
```

Google Play services location is used by default. To build without it, add
this line to your app's `android/gradle.properties`:

```properties
whereabouts.useGms=false
```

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
a handler for `current` (`onCurrent`, for example to test a timeout), ends
watches with an error (`emitError`), shows the running watches and their
settings (`activeWatches`), and records every call (`calls`, `callCount`).

## Platform limits

### iOS

- Foreground ("when in use") location only: the package does not use the
  "always" authorization APIs.

### Android

- The package declares no foreground service, so it does not keep location
  running in the background by itself.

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
