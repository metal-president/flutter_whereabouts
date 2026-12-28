# whereabouts_tracking_always

Background location tracking for Flutter apps on iOS and Android that goes
on after the app has ended, built on FFI and JNI (no platform channels).
For work tracking or an all-day log, where a gap in the record is not
acceptable even when the system ends the app. Needs location at all times.

It builds on [whereabouts_tracking](https://pub.dev/packages/whereabouts_tracking):
while the app runs, a watch of `TrackingAlways` works like one of
`Tracking.watch`, with the same settings, notification and errors. On top
of that:

- **Goes on after the app has ended:** when the system ends the app, iOS
  starts it again once the device moves, and Android restarts the
  foreground service. On Android it also goes on after the app is removed
  from the recent apps screen (if you ask) and after a restart of the
  device or an update of the app.
- **A handler for the positions:** a top-level function gets the events,
  also in a background isolate after the app has ended. By default it gets
  every event, so the app stores positions in one place.
- **Your choice of storage:** the positions that come after the app has
  ended wait for the handler in memory, or also on the device.
- **Knows how it ended:** `isRunning()` tells whether tracking goes on,
  `lastEnd()` why and when it stopped (stopped, task removed, permission
  taken away, failed).
- **Testable:** `package:whereabouts_tracking_always/testing.dart` replaces
  the system with a fake that also sends events to the handler.

> **Status:** 0.2.x. Breaking changes come with a new minor version (0.3.0).

## Choosing a package

| | whereabouts_tracking | whereabouts_tracking_always |
| --- | --- | --- |
| Tracking goes on | while the app runs, in the foreground or the background | also after the app has ended: the system ends it, or the user swipes it away (Android, with `stopOnTaskRemoved: false`) |
| Positions after the app has ended | none | to a handler, in a background isolate |
| Permission | "While using the app" | "Always" (iOS), background location (Android 10+) |
| Store review | Google Play: the foreground service declaration | Google Play: also the background location declaration and review; App Store: the "always" usage description |
| Stops when | the subscription is cancelled, or the app ends | the subscription is cancelled, or `TrackingAlways.stop()` |

Most apps need only whereabouts_tracking: a run, a ride, a navigation, a
delivery shift. Choose this package when the record must go on even if the
system ends the app, and the app can explain to the user (and to the
stores) why it needs location at all times.

## Platform support

**Requirements:** Flutter 3.50+, iOS 15.0+, Android 7.0 (API 24)+.

| | iOS | Android | Web |
| --- | --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) | |
| Build | Swift Package Manager or CocoaPods | | |
| After the app has ended | Started again after a 150 m move or a significant location change | Service restarted; also after removal from the recent apps screen and after a restart | |
| Permission needed | "Always" | Background location (Android 10+) | |

## Getting started

```bash
flutter pub add whereabouts whereabouts_tracking_always
```

Set up the app as for
[whereabouts_tracking](https://pub.dev/packages/whereabouts_tracking#getting-started)
(the usage description, the location background mode, the location
permissions and the notification), then add what tracking after the app
has ended needs.

The package does not ask for permissions. Ask for location at all times
before starting a watch, for example with
[grant_location_always](https://pub.dev/packages/grant_location_always).
Without it, the watch ends with a `TrackingPermissionException` of
`TrackingPermission.always`.

### iOS

Add the "always" usage description to `ios/Runner/Info.plist`:

```xml
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Records your route, also when the app is closed.</string>
```

### Android

Add the background location permission (Android 10 and later) to
`android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION" />
```

The package adds its own foreground service, `FOREGROUND_SERVICE`,
`FOREGROUND_SERVICE_LOCATION` and `RECEIVE_BOOT_COMPLETED` (to go on after
the device restarts) to your app's manifest. While the app has ended,
Google Play services location provides the positions; to build without it,
add `whereabouts.useGms=false` to your app's `android/gradle.properties`, as
for whereabouts.

## Usage

Set the handler when the app starts, then start the watch while the app is
in the foreground. By default (`HandlerScope.allEvents`), every event of the
watch goes to the handler: while the app runs (the stream gets it too), and
after the app has ended, when there is no stream. Store the positions in the
handler, and use the stream for the screen:

```dart
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

// Runs for the events of the watch (by default all of them), also in a
// background isolate after the app has ended: a top-level function.
@pragma('vm:entry-point')
Future<void> onLocation(LocationEvent event) async {
  if (event case PositionUpdate(:final position)) {
    // Store it, for example in your database.
    print(position);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await TrackingAlways.setBackgroundHandler(onLocation);
  runApp(const App());
}

StreamSubscription<LocationEvent>? subscription;

void startRecording() {
  if (subscription != null) return; // Already recording.
  final watch = TrackingAlways.watch(
    const WatchSettings(distanceFilter: 10),
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(title: 'Recording your route'),
      ),
    ),
  );
  subscription = watch.events.listen(
    (event) {
      // Update the screen; the handler stores the position.
    },
    onError: (Object error) => print(error),
    onDone: () => subscription = null, // Ended: can start again.
  );
}

// Stops the watch, and the tracking that goes on after the app has ended.
Future<void> stopRecording() async {
  final running = subscription;
  subscription = null;
  await TrackingAlways.stop();
  await running?.cancel();
}
```

`package:whereabouts_tracking_always/whereabouts_tracking_always.dart`
exports the API of whereabouts_tracking too: `TrackingSettings`,
`ForegroundNotification`, `TrackingWatch` and the errors. See its README
for the notification and the other settings.

To handle the events in the app's own way while its isolate runs (in the
stream only), and pass to the handler only those that come once that
isolate has gone, set `handlerScope: HandlerScope.afterAppEnded`. The app
then stores the stream's events itself for as long as its isolate runs, also
in the background:

```dart
const always = AlwaysSettings(handlerScope: HandlerScope.afterAppEnded);
```

### More than one watch

One watch is enough for a recording: keep its subscription, and start only
while there is none, as above. When several watches of `TrackingAlways` run
at once, each stream gets the events of its own watch, and the handler gets
those of one watch only, so that it stores each position once:

- Of the watches with `HandlerScope.allEvents`, the one that started last
  sends its events to the handler, from its first new position on. Until
  then, while it is paused or has lost the signal, and again after it has
  ended, the one that started before it does. A watch that fails to start,
  or gets no position, changes nothing.
- When the watch that sends the events changes, the record goes on where it
  was: the handler does not get positions determined before the last one it
  got. (A watch that starts when no other runs begins a new record.) It also
  gets `Resumed` or `Paused`, and `ServiceEnabled` or
  `ServiceDisabled`, if that differs between the two watches.
- What the other watches get meanwhile reaches only their streams. Give the
  watches the same settings, or use one: when the one that sends the events
  gets fewer positions (`distanceFilter`, `maxUpdateDelay`, `filter`), the
  handler does too, and positions that the system still holds back for
  `maxUpdateDelay` when the watch changes do not reach it.
- Watches with `HandlerScope.afterAppEnded` do not count.
- This holds within one Flutter engine. In an app with several engines, a
  watch in each of them sends its events to its own engine's handler.

### When it goes on

- **iOS:** when the system ends the app, iOS starts it again in the
  background once the device leaves a 150 m region around its last position,
  or after a significant location change (500 m or more), so there is
  a gap before the first position. Updates then go on with the watch's
  settings.
- **Android:** when the system ends the app, it restarts the foreground
  service, with the same notification. The tracking also goes on when the
  Flutter engine ends, for example after the app is removed from the recent
  apps screen with `stopOnTaskRemoved: false`, and after the device restarts
  or the app is updated.

### How it ends

- `TrackingAlways.stop()` ends it, together with every watch of
  `TrackingAlways`; the handler can call it too.
- A new watch takes over: the tracking ends, and the positions go to the new
  watch's stream.
  A watch of whereabouts_tracking does not: the two run side by side.
- Cancelling the watch's subscription ends it. When the app has ended, there
  is no subscription to cancel: use `stop()`.
- It also ends when location at all times is taken away, when the user
  removes the app from the recent apps screen (Android, with
  `stopOnTaskRemoved`, the default), or when the system does not let it go
  on.

`TrackingAlways.isRunning()` tells whether tracking goes on, for example to
show that recording continues when the app is opened again.
`TrackingAlways.lastEnd()` tells why and when it last ended, so that the app
can tell the user that recording stopped:

```dart
final end = await TrackingAlways.lastEnd();
if (end != null && end.reason != TrackingEndReason.stopped) {
  // For example: "Recording stopped at 10:42 because location at all times
  // was turned off."
}
```

### The handler

The handler gets the events one at a time, in order: the next one waits
until its future completes, at most 25 seconds, after which it starts
anyway. The stream does not wait for the handler. Up to 1,000 events wait
for a slow handler; beyond that the oldest are dropped. Right after the app
is opened again, the background isolate may still be handling the positions
from while the app had ended, alongside a new watch's handler calls.

The same position can come twice: the system gives a new watch the position
it determined last, which the handler may have from before. That happens when
a watch starts after the last one has ended, and when the watch of the opened
app takes over from the tracking after the app had ended. Such a position has
the same coordinates and the same `timestamp` (on iOS sometimes a millisecond
later): where one row per position matters, compare it with the last one
stored.

What the handler throws is reported to `FlutterError.onError` of its
isolate, which prints it to the device's log by default, also in release
builds. Keep positions out of the exceptions: that of an HTTP request, for
example, can contain its URL.

While tracking goes on after the app has ended, the handler also gets
`ServiceDisabled` and `ServiceEnabled` when location services are turned off
and on again.

The watch's `WatchSettings.filter` (see whereabouts) applies after the app
has ended too: it is stored with the watch's settings, and the positions it
drops do not reach the handler. `maxAge` counts until a position arrived on
the device, so positions that wait for the handler are not dropped for
waiting. `maxSpeed` compares with the last position passed in the same
isolate and watch, so after the app has ended, and with each new watch, it
starts again with the first position. On iOS, when the system starts the
app again after it has ended, the first positions can be coarse: a small
`maxAccuracy` drops those, and the handler gets positions once ones within
it come. With approximate location, or a low `accuracy`, they may never
come. The filter applies as positions arrive, before they wait for the
handler, so a position dropped later because too many wait still counts as
the last one passed. The filter sends no `SignalLost` after the app has
ended.

The positions that come after the app has ended wait for the handler in
memory by default (`PendingBuffer.memory`): nothing is written to the
device, and those not yet handled are lost if the system ends the app
again. One for which the handler fails (it throws, or runs for more than 25
seconds) is not handled again. With `pending: PendingBuffer.storage`, they
are also kept on the device until handled, and reach the handler after the
next start:

```dart
const always = AlwaysSettings(pending: PendingBuffer.storage);
```

The handler then gets a position for which it fails again, 1 second later
and once more 5 seconds after that. The ones behind it wait, so the order
stays. After three failures, counted also across starts of the app, the
position is dropped. Each failure is reported to `FlutterError.onError`, and
the third report says that the position was dropped. This covers a database
that cannot be opened for a moment, not a longer outage: while the handler
goes on failing, the positions are lost one by one, each after its three
failures. Store them on the device in the handler, and upload them from
there. `TrackingAlways.stop()` ends the attempts.

The events that a running watch sends to the handler are not kept on the
device, and it gets them once. They too wait behind a position that is
handled again, and are lost if the app ends meanwhile.

The handler can get a position twice, also in memory, when its isolate ends
before it is done, for example when the app is closed. With
`PendingBuffer.storage`, also when it stored the position but failed after
that, or when the app ended before it was done; and a handler that needs more
than 25 seconds is not stopped, but gets the same position again meanwhile,
up to three times, also when it succeeds in the end. Store a position only if
none with its `timestamp` is stored yet; for the one that a new watch
repeats, see above.

When an update of the app renames or moves the handler, the background
isolate does not find it any more. The positions then wait, in memory or
also on the device, until the app calls `setBackgroundHandler` again.

After the app has ended, the positions go to an app isolate that has set a
handler, else to a background isolate that the package starts for them.

On iOS, a handler that uses plugins with platform channels needs those
plugins registered with the background engine, in
`application(_:didFinishLaunchingWithOptions:)` of `AppDelegate.swift`
(plugins built on FFI or JNI, like this one, need nothing):

```swift
WhereaboutsTrackingAlwaysPlugin.setPluginRegistrantCallback { registry in
  GeneratedPluginRegistrant.register(with: registry)
}
```

### Errors

The errors are those of whereabouts_tracking, and two more:

```dart
void onError(Object error) {
  switch (error) {
    case TrackingPermissionException(missing: TrackingPermission.always):
      // Ask for location at all times.
      break;
    case TrackingUnavailableException(
      reason: TrackingUnavailableReason.handlerMissing,
    ):
      // Call TrackingAlways.setBackgroundHandler first.
      break;
    default:
      // See whereabouts_tracking.
      break;
  }
}
```

## Testing

`package:whereabouts_tracking_always/testing.dart` replaces the system with
a fake that records the sessions of the watches, can end them, and sends
events to the handler. The positions of a running watch come from the fake
of `package:whereabouts/testing.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/testing.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

final stored = <LocationEvent>[];

@pragma('vm:entry-point')
void onLocation(LocationEvent event) => stored.add(event);

void main() {
  late FakeTrackingAlways tracking;
  late FakeWhereabouts location;

  setUp(() {
    stored.clear();
    TrackingAlwaysTesting.install(tracking = FakeTrackingAlways());
    WhereaboutsTesting.install(location = FakeWhereabouts());
  });
  tearDown(() {
    TrackingAlwaysTesting.reset();
    WhereaboutsTesting.reset();
  });

  final position = Position(
    latitude: 35.68,
    longitude: 139.76,
    horizontalAccuracy: 5,
    timestamp: DateTime.utc(2026, 12, 2),
  );

  test('stores the positions of the watch', () async {
    await TrackingAlways.setBackgroundHandler(onLocation);
    final subscription = TrackingAlways.watch().events.listen((_) {});
    await pumpEventQueue();
    location.emit(PositionUpdate(position));
    await pumpEventQueue();
    expect(stored, [PositionUpdate(position)]);
    await subscription.cancel();
  });

  test('stores the positions after the app has ended', () async {
    await TrackingAlways.setBackgroundHandler(onLocation);
    await tracking.emit(PositionUpdate(position));
    expect(stored, [PositionUpdate(position)]);
  });
}
```

`FakeTrackingAlways.emit()` sends an event to the handler, as after the app
has ended; `handled` lists the events the handler got. `resumed` makes
`TrackingAlways.isRunning()` report tracking after the app has ended, and
`lastEndValue` sets what `TrackingAlways.lastEnd()` returns.

## How it works

While the app runs, the package keeps the app running as whereabouts_tracking
does, with its own foreground service on Android and its own location
manager on iOS. The watch's settings are stored on the device.

- **iOS:** the location manager also monitors significant location changes
  and a region of 150 m around the last position. When iOS starts the app
  again for one of them, a small Objective-C class (`+load`) resumes the
  updates before any Flutter engine runs.
- **Android:** the foreground service is sticky. When it is restarted, or
  the engine of the watch ends, it requests location updates itself (Google
  Play services, or the platform `LocationManager`). A receiver resumes the
  tracking after the device restarts or the app is updated.

In both cases the positions go to the handler, in a headless engine if no
app isolate runs.

## When tracking stops

| What happens | whereabouts_tracking | whereabouts_tracking_always |
| --- | --- | --- |
| The app goes to the background | Goes on | Goes on |
| The screen is locked | Goes on | Goes on |
| iOS: the device stays still, with `pausesAutomatically: true` | Pauses (`Paused`) | Pauses (`Paused`) |
| Location services are turned off | Waits (`ServiceDisabled`), goes on when turned on | The same; after the app has ended, the handler gets the events |
| The subscription is cancelled, or `TrackingAlways.stop()` | Stops | Stops |
| The system ends the app (low memory) | Stops | Goes on: iOS starts the app again after a 150 m move or a significant location change; Android restarts the service |
| The user swipes the app away: iOS | Stops | Stops; iOS may start the app again for a location change |
| The user swipes the app away: Android | Stops (`stopOnTaskRemoved: true`, the default) | Stops with the default; goes on with `stopOnTaskRemoved: false` |
| The device restarts, or the app is updated | Stops | iOS: started again for a location change; Android: goes on |
| Location permission is taken away | Stops with an error | Stops; `TrackingAlways.lastEnd()` tells why |
| The user force-stops the app (Android settings) | Stops | Stops until the app is opened |

## Platform limits

The limits of whereabouts_tracking apply, and these:

### iOS

- iOS starts the app again after the system has ended it; after the user
  has swiped it away, iOS may not start it again until the user opens it.
- After the device restarts, the tracking goes on once the device has been
  unlocked for the first time and the app runs: the stored settings cannot
  be read before.
- iOS starts the app again only while Background App Refresh is on, for
  the app and for the device. Low Power Mode turns it off.
- The package monitors one region (150 m around the last position) to start
  the app again sooner. It counts toward the limit of 20 regions per app,
  which whereabouts_geofence and other packages share.
- The package also monitors significant location changes. iOS keeps this
  monitoring once for the whole app: when a watch or
  `TrackingAlways.stop()` ends it, it also ends for the app's own code and
  other packages, and when those stop it, it ends for the package. Start it
  again where it is still needed.
- App Review asks why the app needs location at all times: say so in the
  review notes and in the usage description.

### Android

- After the user stops the app from its settings (force stop), nothing
  restarts until the user opens it.
- Android 11: when the app is opened after it has been closed or in the
  background for a minute or more and then crashes within about a minute,
  the system restarts the service but may stop it again before it starts.
  The tracking then does not go on until the user opens the app again, the
  device restarts or the app is updated, and `TrackingAlways.lastEnd()`
  does not report the stop. The package does not work around this.
- When the app targets Android 13 or later and the user restricts its
  background battery use, the tracking does not resume after the device
  restarts until the user opens the app.
- Google Play reviews apps with background location: declare its use in
  the Play Console, with a short video.
- If the app also runs a watch of whereabouts_tracking at the same time,
  each package shows its own notification: give them different ids.

### Web

Not supported: `TrackingAlways.watch` ends with a
`TrackingUnavailableException` of
`TrackingUnavailableReason.unsupportedPlatform`.

## Privacy

- The package includes a privacy manifest (`PrivacyInfo.xcprivacy`). It
  collects no data and does no tracking, so the manifest declares nothing.
- The package sends nothing anywhere: the positions go only to the app's
  watch or handler.
- The watch's settings and the handler's callback handle are stored on the
  device while tracking goes on: on iOS in
  `Library/Application Support/whereabouts_tracking_always/`, on Android in
  the shared preferences file `whereabouts_tracking_always.xml`. Why and
  when that tracking last ended (`lastEnd`) is kept there too. No position
  is stored by default: positions waiting for the handler stay in memory.
  With `pending: PendingBuffer.storage`, those that came after the app had
  ended are also kept on the device until the handler has handled them, in
  a file excluded from backups: on iOS in
  `Library/Application Support/whereabouts_tracking_always/pending.json`
  (readable after the first unlock), on Android in the app's no-backup files
  (`whereabouts_tracking_always_pending.json`). `TrackingAlways.stop()`
  removes it.

## Support policy

- Versions follow [semantic versioning](https://semver.org). Until 1.0.0, a
  minor version (0.x.0) may contain breaking changes; the changelog lists
  them.
- The minimum versions in [Platform support](#platform-support) change only
  in a new minor (before 1.0.0) or major version, as a breaking change.
- Fixes, including security fixes, are released for the latest version.

## License

MIT
