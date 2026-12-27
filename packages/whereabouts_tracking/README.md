# whereabouts_tracking

Background location tracking for Flutter apps on iOS and Android, built on
FFI and JNI (no platform channels): position updates that go on while the
app is in the background, for example to record a run or a delivery route.
"While using the app" permission is enough.

- **The same positions as [whereabouts](https://pub.dev/packages/whereabouts):**
  a tracking watch is a `Whereabouts.watch` with the same settings and
  events (`PositionUpdate`, `Paused`, `Resumed`, `SignalLost`,
  `ServiceDisabled`, `ServiceEnabled`), including the change of settings
  while it runs and the return after location services were off.
- **Keeps running in the background:** a location foreground service with a
  notification on Android, background location updates on iOS. From
  iOS 17 and iOS 18, the background activity session and the service session
  of Core Location are used as well, without an option: they only make the
  updates in the background more reliable.
- **Your notification:** set its channel, title, text and icon, change them
  while the watch runs, or use a notification that your app already shows.
- **Stops cleanly:** cancelling the subscription stops the updates, the
  foreground service and its notification. So does the end of the Flutter
  engine, and on Android, by default, removing the app from the recent apps
  screen. Nothing keeps running after the last watch.
- **Typed errors:** a missing permission, a missing background mode, a start
  while the app is in the background and a timeout are told apart. Every
  call ends.
- **Testable:** `package:whereabouts_tracking/testing.dart` replaces the
  system with a fake, together with the fake of whereabouts.

> **Status:** 0.2.x. Breaking changes come with a new minor version (0.3.0).

## Choosing a package

Tracking ends when the app ends. To go on after the system or the user has
ended the app, use
[whereabouts_tracking_always](https://pub.dev/packages/whereabouts_tracking_always),
which builds on this package and needs location at all times:

| | whereabouts_tracking | whereabouts_tracking_always |
| --- | --- | --- |
| Tracking goes on | while the app runs, in the foreground or the background | also after the app has ended |
| Positions after the app has ended | none | to a handler, in a background isolate |
| Permission | "While using the app" | "Always" (iOS), background location (Android 10+) |
| Store review | Google Play: the foreground service declaration | Google Play: also the background location declaration and review; App Store: the "always" usage description |

Most apps need only this package: a run, a ride, a navigation, a delivery
shift, a walk recorded while the user keeps the app. The user grants "while
using the app" more readily, the store review is lighter, and tracking ends
when the user ends the app, as most users expect. This package never
references the "always" location APIs.

## Platform support

**Requirements:** Flutter 3.50+, iOS 15.0+, Android 7.0 (API 24)+.

| | iOS | Android | Web |
| --- | --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) | |
| Build | Swift Package Manager or CocoaPods | | |
| Kept running by | Background location updates | A location foreground service | |
| Shown to the user | The location indicator | A notification | |
| Permission needed | "While using the app" | Location (coarse or fine) | |

## Getting started

```bash
flutter pub add whereabouts whereabouts_tracking
```

whereabouts_tracking does not ask for permissions: ask for location
before starting a tracking watch, for example with
[grant_location](https://pub.dev/packages/grant_location). "While using the
app" is enough: the watch starts while the app is in the foreground, and the
system lets it go on in the background. Without the permission, the watch
ends with a `PermissionMissingException`.

<!-- snippet: skip -->
```dart
import 'package:grant_location/grant_location.dart';

final result = await grant.location.request();
```

### iOS

Add the usage description and the location background mode to your app's
`ios/Runner/Info.plist` (in Xcode: Signing & Capabilities, Background
Modes, Location updates):

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Records your route while you run.</string>
<key>UIBackgroundModes</key>
<array>
  <string>location</string>
</array>
```

Without the background mode, the watch ends with a
`TrackingUnavailableException` of
`TrackingUnavailableReason.backgroundModeMissing` (iOS would otherwise stop
the app).

### Android

Add the location permission your app uses to
`android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
```

`ACCESS_FINE_LOCATION` alone is enough: Android 12 and later add
`ACCESS_COARSE_LOCATION` to every app that declares it. An app that uses
approximate location only declares `ACCESS_COARSE_LOCATION` instead.

The package adds its foreground service and the two permissions it needs,
`FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_LOCATION`, to your app's
manifest. They are granted at install time. Background location
(`ACCESS_BACKGROUND_LOCATION`) is not needed.

On Android 13 and later, the notification shows only with the notification
permission, for example from
[grant_notifications](https://pub.dev/packages/grant_notifications).
Without it, the watch still runs, and the app is listed in the task
manager of the notification shade instead.

Give the notification an icon: a white shape on a transparent background,
in `android/app/src/main/res/drawable/`. Android draws other icons, such as
the app's launcher icon, as a white square.

## Usage

Start the watch while the app is in the foreground, for example when the
user taps "Start recording":

```dart
import 'dart:async';

import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

StreamSubscription<LocationEvent>? subscription;

void startRecording() {
  if (subscription != null) return; // Already recording.
  final watch = Tracking.watch(
    const WatchSettings(accuracy: Accuracy.high, distanceFilter: 10),
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(
          channelId: 'recording',
          channelName: 'Route recording',
          title: 'Recording your route',
          icon: 'ic_stat_route',
        ),
      ),
    ),
  );
  subscription = watch.events.listen(
    (event) {
      if (event case PositionUpdate(:final position)) print(position);
    },
    onError: (Object error) => print(error),
    onDone: () => subscription = null, // Ended: can start again.
  );
}

// Stops the updates, the foreground service and its notification.
Future<void> stopRecording() async {
  final running = subscription;
  subscription = null;
  await running?.cancel();
}
```

Keep the subscription, and start only while there is none, as above: each
watch runs on its own, so a second one delivers the positions a second
time, and the updates and the notification go on until every watch has been
cancelled.

The events are those of `Whereabouts.watch`; see
[whereabouts](https://pub.dev/packages/whereabouts) for the settings and
the events, including `WatchSettings.filter`, which drops inaccurate, old
or jumping positions. `watch.update(settings)` changes the settings while
the watch runs.

### The notification (Android)

Android shows a notification while a foreground service runs. Without
settings, its title is the app's name, on a channel named "Location" with
low importance (no sound). `ForegroundNotification` sets:

- `channelId` and `channelName`: the channel, created with low importance
  if the app has not created one with that id. Create the channel yourself
  for other settings.
- `title`, `text` and `icon` (the name of a drawable resource of the app).
- `id`: the notification id; pick one that no other notification of the
  app uses. If the app also runs a watch of whereabouts_tracking_always,
  give the two watches different ids.

Tapping the notification opens the app. Change it while the watch runs:

<!-- snippet: skip -->
```dart
await watch.updateNotification(
  const ForegroundNotification(
    channelId: 'recording',
    channelName: 'Route recording',
    title: 'Recording your route',
    text: '3.2 km',
    icon: 'ic_stat_route',
  ),
);
```

To show a notification of your own instead, post it without a tag
(`NotificationManager.notify(id, notification)`) before the watch starts,
and pass its id:

```dart
const settings = TrackingSettings(
  android: AndroidTrackingSettings(
    notification: ForegroundNotification.existing(1001),
  ),
);
```

That notification becomes the foreground service's, so your app can keep
updating it with the same id, and it is removed when the watch ends. A
notification posted with a tag cannot be used: Android's foreground
service takes an id only. If no notification with the id is shown, the watch
ends with `TrackingUnavailableReason.notificationNotFound`.

When several tracking watches run at once, the notification of the oldest
one is shown.

### When the app is removed from the recent apps screen (Android)

By default the watch ends: its stream closes without an error, and the
service stops. With `stopOnTaskRemoved: false`, the watch goes on as long as
the Flutter engine that started it runs. In most apps the engine ends with
the activity, which ends the watch anyway; only apps that keep their engine
(a cached engine) keep receiving positions. To go on after the engine has
ended, use whereabouts_tracking_always.

### Errors

The stream ends with an error when the watch cannot go on:

```dart
void onError(Object error) {
  switch (error) {
    case PermissionMissingException():
      // Ask for location.
      break;
    case TrackingUnavailableException(:final reason):
      switch (reason) {
        case TrackingUnavailableReason.unsupportedPlatform:
          // The web or desktop: hide the feature.
          break;
        case TrackingUnavailableReason.backgroundModeMissing:
          // iOS: add the location background mode.
          break;
        case TrackingUnavailableReason.notInForeground:
          // Start the watch while the app is in the foreground.
          break;
        case TrackingUnavailableReason.notificationNotFound:
          // Android: show the notification first.
          break;
        case TrackingUnavailableReason.handlerMissing:
          // whereabouts_tracking_always only.
          break;
      }
    case TrackingTimeoutException():
      // The system did not answer: try again.
      break;
    case TrackingFailedException():
      // The service failed or the system stopped it; see its message.
      break;
    case TrackingPermissionException():
      // whereabouts_tracking_always only.
      break;
    case WhereaboutsException():
      // Other errors of whereabouts.
      break;
  }
}
```

Turning location services off does not end the watch: `ServiceDisabled`
and `ServiceEnabled` events come instead.

## Testing

`package:whereabouts_tracking/testing.dart` replaces the system with a
fake that records the sessions of tracking watches and can end them.
The positions come from the fake of `package:whereabouts/testing.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/testing.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

void main() {
  late FakeTracking tracking;
  late FakeWhereabouts location;

  setUp(() {
    TrackingTesting.install(tracking = FakeTracking());
    WhereaboutsTesting.install(location = FakeWhereabouts());
  });
  tearDown(() {
    TrackingTesting.reset();
    WhereaboutsTesting.reset();
  });

  test('records positions in the background', () async {
    final positions = <Position>[];
    final subscription = Tracking.watch().events.listen((event) {
      if (event case PositionUpdate(:final position)) positions.add(position);
    });
    await pumpEventQueue();
    expect(tracking.activeSessions, hasLength(1));

    location.emit(
      PositionUpdate(
        Position(
          latitude: 35.68,
          longitude: 139.76,
          horizontalAccuracy: 5,
          timestamp: DateTime.now(),
        ),
      ),
    );
    await pumpEventQueue();
    expect(positions, hasLength(1));

    await subscription.cancel();
    expect(tracking.activeSessions, isEmpty);
  });

  test('reports a start from the background', () async {
    tracking.setStartError(
      const TrackingUnavailableException(
        TrackingUnavailableReason.notInForeground,
        'not in the foreground',
      ),
    );
    final errors = <Object>[];
    Tracking.watch().events.listen((_) {}, onError: errors.add);
    await pumpEventQueue();
    expect(errors.single, isA<TrackingUnavailableException>());
  });
}
```

`FakeTrackingSession.end()` ends a session as the system would: without an
error (as when the app is removed from the recent apps screen) or with one.

## How it works

- **iOS:** the positions come from the watch of whereabouts. While a
  tracking watch runs, the package keeps a second location manager with
  `allowsBackgroundLocationUpdates`, which asks for the lowest accuracy and
  pauses like the watch (`pausesAutomatically`, `activityType`). iOS keeps
  the app running while it updates, and the watch's own updates go on
  meanwhile. From iOS 17 a `CLBackgroundActivitySession`, and from iOS 18 a
  `CLServiceSession` for "when in use" authorization, run alongside. The
  service session is created only when the app has the permission, since it
  can otherwise show the permission prompt.
- **Android:** the positions come from the watch of whereabouts. While a
  tracking watch runs, a foreground service of type `location` runs, which
  keeps the app's access to location while it is in the background. The
  service starts as the first watch starts and stops with the last one.

## When tracking stops

| What happens | Tracking |
| --- | --- |
| The app goes to the background | Goes on |
| The screen is locked | Goes on |
| iOS: the device stays still, with `pausesAutomatically: true` | Pauses (`Paused`) |
| Location services are turned off | Waits (`ServiceDisabled`), goes on when turned on |
| The subscription is cancelled | Stops |
| The system ends the app (low memory) | Stops |
| The user swipes the app away | Stops (Android: with `stopOnTaskRemoved: true`, the default) |
| The device restarts, or the app is updated | Stops |
| Location permission is taken away | Stops with an error |

whereabouts_tracking_always goes on in more of these cases; see its README.
Some device makers stop apps in the background even with a foreground
service; see [Android](#android-1) below.

## Platform limits

### iOS

- With "while using the app" permission, iOS shows the location indicator
  (a blue pill or a symbol in the Dynamic Island) while the app uses
  location in the background, whatever `IosTrackingSettings.showsIndicator`
  says; with "always" permission, the setting decides.
- With `IosWatchSettings(pausesAutomatically: true)`, iOS may pause the
  updates while the device does not move (a `Paused` event), and the app
  may then be suspended. iOS does not resume paused updates by itself, so
  the default, `false`, suits recording.
- A watch started while the app is in the background ends with
  `TrackingUnavailableReason.notInForeground`: iOS keeps an app running only
  for location updates started in the foreground.
- The updates stop when the user ends the app from the app switcher or the
  system ends it.
- The simulator does not show how long iOS keeps an app running in the
  background on a device; check on a device, with the screen locked.
- App Review asks why the app uses location in the background: say so in
  the review notes, and give the user a clear way to start and stop.

### Android

- A location foreground service can start only while the user sees the app.
  A watch started from the background (for example from a push message or a
  background isolate) ends with `TrackingUnavailableReason.notInForeground`.
- Some device makers end apps in the background even with a foreground
  service. Ask the user to exempt the app from battery optimization when
  recording for a long time, for example with
  [grant_battery_optimization](https://pub.dev/packages/grant_battery_optimization).
- From Android 14, the user can dismiss the notification; the watch goes on.
- Work the app does after receiving positions while the screen is off, such
  as uploads, may be delayed while the CPU sleeps; to make sure it runs, hand
  it to Android's WorkManager or similar.
- Google Play asks apps with a location foreground service to declare its
  use in the Play Console (the foreground service declaration), with a short
  video.
- The updates stop when the system or the user ends the app: the service
  does not restart by itself.

### Web

Not supported: `Tracking.watch` ends with a `TrackingUnavailableException`
of `TrackingUnavailableReason.unsupportedPlatform`.

## Privacy

- The package includes a privacy manifest (`PrivacyInfo.xcprivacy`). It
  collects no data and does no tracking, so the manifest declares nothing.
- The package sends nothing anywhere and stores nothing: the positions go
  only to the app's watch.

## Support policy

- Versions follow [semantic versioning](https://semver.org). Until 1.0.0, a
  minor version (0.x.0) may contain breaking changes; the changelog lists
  them.
- The minimum versions in [Platform support](#platform-support) change only
  in a new minor (before 1.0.0) or major version, as a breaking change.
- Fixes, including security fixes, are released for the latest version.

## License

MIT
