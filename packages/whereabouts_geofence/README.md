# whereabouts_geofence

Geofencing for Flutter apps on iOS and Android, built on FFI and JNI (no
platform channels): your app learns when the device enters or leaves a
region, also while the app is not running.

- **The system's geofencing:** Core Location region monitoring on iOS, the
  geofencing API of Google Play services on Android. The system watches the
  regions, so the app does not track the position itself.
- **Events while the app is not running:** the system starts the app in the
  background, and your handler runs in a background isolate.
- **No event lost on the way to Dart:** events are kept until your handler
  has handled them, and come again if the app is ended first.
- **More geofences than the system allows:** up to 1,000. By default the
  system monitors the ones nearest to the device, and the package swaps them
  as the device moves; the newest ones, or no rotation, can be chosen
  instead.
- **Fewer false exits:** an exit triggered by an imprecise position is
  checked with a precise one before it is reported. On by default, and
  tunable per geofence.
- **The same behavior on both platforms:** `initialTrigger` decides whether
  a device already inside gets an enter event; Android geofences are
  registered again after a restart or an update.
- **Typed errors:** a missing permission, the limit, unavailable
  geofencing and a timeout are told apart. Every call ends.
- **Testable:** `package:whereabouts_geofence/testing.dart` replaces the
  system with a fake that registers geofences and sends events in app tests.

> **Status:** 0.1.x. Breaking changes come with a new minor version (0.2.0).

## Platform support

**Requirements:** Flutter 3.50+, iOS 15.0+, Android 7.0 (API 24)+.

| | iOS | Android | Web |
| --- | --- | --- | --- |
| Minimum version | iOS 15.0 | Android 7.0 (API 24) | |
| Build | Swift Package Manager or CocoaPods | | |
| Geofencing | Core Location region monitoring | Google Play services | |
| Geofences | 1,000 | 1,000 | |
| Monitored by the system at a time | 20 | 100 | |
| Enter, exit | ✓ | ✓ | |
| Dwell | | ✓ | |
| Events while the app is not running | ✓ | ✓ | |

## Getting started

```bash
flutter pub add whereabouts_geofence
```

Geofences need location at all times ("Always" on iOS, background location
on Android 10 and later) and precise location. whereabouts_geofence does not
ask for permissions: ask before adding geofences, for example with
[grant_location_always](https://pub.dev/packages/grant_location_always):

<!-- snippet: skip -->
```dart
import 'package:grant_location_always/grant_location_always.dart';

final result = await grant.locationAlways.request();
```

Without the permissions, `Geofencing.add` throws a
`GeofencePermissionException`.

### iOS

Add the usage descriptions to your app's `ios/Runner/Info.plist`. iOS shows
them when the app asks for location permission:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Tells you when you arrive home.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Tells you when you arrive home, also when the app is closed.</string>
```

No background mode is needed: iOS launches the app for region events by
itself.

### Android

Add the location permissions to
`android/app/src/main/AndroidManifest.xml`. Precise location
(`ACCESS_FINE_LOCATION`) is needed:

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION" />
```

The package adds `RECEIVE_BOOT_COMPLETED` to your app's manifest to register
the geofences again after the device restarts. It uses Google Play services
location; to build without it, see [Android](#android-1) in the platform
limits.

## Usage

Set a handler when the app starts, then add geofences:

```dart
import 'package:flutter/widgets.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

// Runs for every event, also in the background: a top-level function.
@pragma('vm:entry-point')
Future<void> onGeofence(GeofenceEvent event) async {
  print('${event.id}: ${event.transition.name} at ${event.timestamp}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Geofencing.setBackgroundHandler(onGeofence);
  runApp(const App());
}

Future<void> watchHome() async {
  await Geofencing.add(
    Geofence.circle(
      id: 'home',
      latitude: 35.6812,
      longitude: 139.7671,
      radius: 150,
      initialTrigger: true,
    ),
  );
}
```

Geofences stay registered until you remove them, also after the app ends:

```dart
await Geofencing.remove('home');
await Geofencing.removeAll(); // every geofence of this package
final geofences = await Geofencing.registered();
```

Adding a geofence with the id of a registered one replaces it. When all its
settings are the same too, it goes on: an `enter` or `dwell` already reported
is not reported a second time, and an [exit check](#exit-check) in progress
goes on. So an app can add its geofences every time it starts. To find out
again whether the device is inside, remove the geofence and then add it with
`initialTrigger`.

`Geofencing.addAll` adds several at once: all of them or none.

### Events

Every event goes to the handler once: in the app's isolate while the app
runs, and in a background isolate when the system started the app for the
event. To update the screen while the app runs, also listen to
`Geofencing.events`:

```dart
final subscription = Geofencing.events.listen((event) {
  print('${event.id}: ${event.transition.name}');
});
```

A `GeofenceEvent` has the geofence `id`, the `transition` (`enter`, `exit`
or `dwell`), the `timestamp` when the app learned of it, and the `location`
that triggered it when known (on iOS, the last position Core Location
knew), with its `horizontalAccuracy`. The device crossed the border earlier
than the `timestamp`: the system reports a transition some time later, and
one that it missed is found out only when the geofence is added again. Exits
triggered by imprecise positions are filtered by the
[exit check](#exit-check).

The handler:

- must be a top-level or static function marked
  `@pragma('vm:entry-point')`; `setBackgroundHandler` throws an
  `ArgumentError` for a closure;
- runs in a separate isolate in the background, without the app's state
  and UI: read what it needs from storage;
- has about 25 seconds per event. In a background isolate the system
  gives the app limited time, so events that come together share it. The
  event is kept until the handler returns, throws, or runs out of time; if
  the app is ended before that, the event comes again. So handle an event
  twice without harm: it has the same `id`, `transition` and `timestamp`;
- reports what it throws to `FlutterError.onError` of its isolate, which
  prints it to the device's log by default, also in release builds. Keep
  positions out of the exceptions: that of an HTTP request, for example,
  can contain its URL.

Call `setBackgroundHandler` every time the app starts, before you listen to
`Geofencing.events`, and with `null` when the app does not use a handler any
more. Events that come without a handler wait for one, or for the first
listener of `Geofencing.events`: a handler set after that does not get them.
The call with `null` does not clear them.

When an update of the app renames the handler, moves it to another file or
removes it, the stored one is not found until the app has started once and
made that call. Events that come before wait in the same way, and
`FlutterError.onError` gets an error.

On iOS, plugins with platform channels used by the background handler need
to be registered with the background engine. Add to
`ios/Runner/AppDelegate.swift`, in
`application(_:didFinishLaunchingWithOptions:)`:

```swift
WhereaboutsGeofencePlugin.setPluginRegistrantCallback { registry in
  GeneratedPluginRegistrant.register(with: registry)
}
```

and `import whereabouts_geofence` at the top. Plugins built on FFI, such as
this one, need no registration. On Android, plugins are registered with the
background engine automatically.

### Options

- `notifyOnEnter`, `notifyOnExit` (default `true`): the transitions to
  report.
- `initialTrigger` (default `false`): when the device is already inside
  the region when the geofence is added, report `enter` at once (and, on
  Android, `dwell` after the dwell time). When false, the first event comes
  with the next transition. Adding the same geofence again reports only
  what was not reported yet.
- `dwell` (Android only): also report `dwell` once the device has stayed
  inside for this long. When the app starts and adds the geofence again
  during that time, the time starts again, so `dwell` comes later, once. On
  iOS, adding a geofence with a dwell time throws
  `GeofenceUnsupportedException`.
- `exitCheck` (default `ExitCheck()`): how an exit is checked before it is
  reported; see [Exit check](#exit-check). `ExitCheck.off` reports every
  exit the system sends.

Ids are 1 to 100 characters; ids starting with `whereabouts_geofence:` are
reserved.

### Exit check

The system sometimes reports an exit because of an imprecise Wi-Fi or cell
position, while the device is still inside. By default each exit is
checked before it is reported:

1. When the position that triggered the exit is farther from the border
   than its accuracy plus `margin`, the exit is reported at once.
2. Otherwise the package determines a new precise position, for at most
   `timeout`. The exit is reported when that position is at least `margin`
   outside the region.
3. When the position is not, the exit is held back: the device counts as
   still inside, and the enter that may follow is not reported either. The
   system goes on watching, and the next exit is checked again. With a
   `margin`, it also watches a second circle, larger by the margin, until the
   exit is reported or the device is back inside. So the exit comes when the
   device goes on from between the border and the margin, also while the app
   is not running.
4. When no position comes, `reportIfUnknown` decides.

```dart
// Report an exit only 50 m past the border.
final office = Geofence.circle(
  id: 'office',
  latitude: 35.68,
  longitude: 139.76,
  radius: 200,
  exitCheck: const ExitCheck(margin: 50),
);
```

| Setting | Default | Range | Effect |
| --- | --- | --- | --- |
| `margin` | 0 m | 0–1000 m | Larger: fewer false exits, real exits reported later. |
| `timeout` | 20 s | 5–25 s | How long to wait for a precise position. |
| `reportIfUnknown` | `true` | | `false`: fewer false exits, but a real exit can be lost when no position comes. |

The system reports leaving the second circle as roughly as leaving any
other, so with a `margin` the exit can come some way past it. The circle
takes one of the [regions the system allows](#more-geofences-than-the-system-allows)
while the exit is held back. When none is free, an exit held back can be
lost, so with a `margin` add fewer geofences than the limit. (Above the limit,
the `nearest` rotation makes room for the circle.)

An exit that needs a new position is reported up to `timeout` later, and
costs one precise position fix. On iOS, an exit is lost if the app ends
during that time. Use `ExitCheck.off` to report every exit
the system sends, with no position fix.

### More geofences than the system allows

iOS monitors at most 20 regions for an app and Android 100. You can add up
to 1,000 geofences; `Geofencing.setRotation` chooses which ones the system
monitors when there are more:

```dart
await Geofencing.setRotation(GeofenceRotation.newest);
```

- `GeofenceRotation.nearest` (the default): the geofences nearest to the
  device (by the distance to their border), plus one more region around the
  device that reaches the nearest geofence left out. When the device leaves
  that region, the package determines its position and chooses again, so a
  geofence left out cannot be entered unnoticed. A geofence chosen while the
  device is inside it reports `enter`, since the device has entered it
  since it was left out.
- `GeofenceRotation.newest`: the geofences added last (adding a geofence
  again makes it the newest). Older ones stay registered and are monitored
  again once newer ones are removed. Transitions meanwhile are not reported:
  when the device leaves one and comes back before it is monitored again, no
  event tells so. The device's position is not used.
- `GeofenceRotation.none`: no rotation. Adding more geofences than the
  system allows throws `GeofenceLimitException`, as does switching to
  `none` with too many registered.

The setting is kept for the app and applies at once.

- With `nearest`, the swaps need a position: the package asks for one when
  the device leaves the region around it (and, when no position is known
  yet, after adding geofences). Until one is known, the first geofences
  added are monitored.
- Regions of other packages in the app count toward the system's limit and
  leave fewer for the swaps; when too few are left, `GeofenceLimitException`
  is thrown.
- `Geofencing.registered` lists every geofence, monitored now or not.

### Capabilities

```dart
final capabilities = await Geofencing.capabilities();
if (capabilities.isAvailable) {
  print('Up to ${capabilities.maxGeofences} geofences');
} else {
  print('Unavailable: ${capabilities.unavailableReason}');
}
```

It also tells how many regions the system monitors at a time
(`systemLimit`), the largest radius (iOS), whether dwell is supported, and
whether location at all times is needed.

### Errors

Failures are `GeofenceException`s:

```dart
try {
  await Geofencing.add(
    Geofence.circle(id: 'office', latitude: 35.68, longitude: 139.76, radius: 200),
  );
} on GeofenceException catch (e) {
  switch (e) {
    case GeofencePermissionException(): // ask for e.missing, then try again
    case GeofenceUnavailableException(): // e.reason: hide the feature
    case GeofenceLimitException(): // too many geofences
    case GeofenceUnsupportedException(): // a dwell time on iOS
    case GeofenceTimeoutException(): // no answer in 10 seconds: try again
    case GeofenceFailedException(): // another failure; see e.message
  }
}
```

`GeofenceUnavailableException.reason` tells why: no geofencing on this
platform, no Google Play services, a device that cannot monitor regions, or
location services (or, on Android, Google Location Accuracy) turned off.

## Testing

`package:whereabouts_geofence/testing.dart` replaces the system with a
fake. It keeps the added geofences in memory and sends the events you give
it, to the handler and then to `Geofencing.events`. What the handler throws
is reported to `FlutterError.onError`, as on the devices, so check what it
did after `emit` instead of with an `expect` in the handler:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geofence/testing.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

void main() {
  late FakeGeofencing fake;

  setUp(() => GeofencingTesting.install(fake = FakeGeofencing()));
  tearDown(GeofencingTesting.reset);

  test('reports arriving home', () async {
    await Geofencing.add(
      Geofence.circle(id: 'home', latitude: 35.68, longitude: 139.76, radius: 150),
    );
    expect(fake.geofences.keys, ['home']);

    final events = <GeofenceEvent>[];
    final subscription = Geofencing.events.listen(events.add);
    await fake.emit(
      GeofenceEvent(
        id: 'home',
        transition: GeofenceTransition.enter,
        timestamp: DateTime.now(),
      ),
    );
    expect(events.single.id, 'home');
    await subscription.cancel();
  });

  test('reports a missing permission', () async {
    fake.setAddError(
      const GeofencePermissionException(GeofencePermission.always, 'no'),
    );
    await expectLater(
      Geofencing.add(
        Geofence.circle(id: 'home', latitude: 35.68, longitude: 139.76, radius: 150),
      ),
      throwsA(isA<GeofencePermissionException>()),
    );
  });
}
```

`capabilitiesValue` sets what `capabilities` returns; the fake enforces its
`maxGeofences` and `supportsDwell` (and `systemLimit` with
`GeofenceRotation.none`). `rotationValue` holds the rotation mode. The handler set with
`setBackgroundHandler` is in `fake.handler`; the fake accepts closures.

## Platform limits

- **Radius:** use at least 100 to 150 meters. The system uses Wi-Fi and
  cell positions to save power, so smaller regions trigger late, or not at
  all.
- **Delays:** events can come minutes after the transition: on Android 8
  and later while the app is in the background, and on iOS after the
  device has moved some distance past the border.
- **Limits:** up to 1,000 geofences; adding more throws
  `GeofenceLimitException`. Beyond the system's limit, only some of them are
  monitored at a time (see
  [More geofences than the system allows](#more-geofences-than-the-system-allows)).
- **Kept events:** at most 100 unhandled events are kept; older ones are
  dropped.
- **Test on a device:** simulators and emulators trigger geofences
  unreliably. On the Android emulator, Google Play services sees a simulated
  position only while an app asks for location updates, and only with
  Google Location Accuracy turned on. Use the fake for app tests.
- **Hot restart:** during development, events sent to the isolate that a
  hot restart replaces come again in the new one.

### iOS

- Region monitoring needs the Always authorization and precise location;
  with approximate location iOS turns it off.
- iOS has no dwell events.
- iOS often reports the same transition twice. The same one again within
  5 minutes, with no opposite one in between, is not reported: when the device
  comes back and leaves again within that time and iOS misses the enter, the
  second exit does not come.
- When the app is not running, iOS launches it in the background for an
  event, and gives it about 10 seconds (the package asks for more time
  while the handler runs). No Flutter engine of the app's UI starts then:
  the handler runs in a background engine.
- Regions stay registered after the app ends and after the device
  restarts.
- After the device restarts, the stored geofences and the handler cannot be
  read until it is unlocked for the first time. Events that come before that
  are delivered after the unlock, with the time at which they came. If the
  app ends before the unlock, they are lost.

### Android

- Geofencing needs Google Play services. Without it, and in apps built
  with `whereabouts.useGms=false` in `android/gradle.properties` (the
  property that also builds whereabouts without Google Play services),
  `capabilities` reports `playServicesUnavailable` and `add` throws
  `GeofenceUnavailableException`.
- Android drops geofences when the device restarts, when the app is
  updated or force stopped, and when the data of Google Play services is
  cleared. The package registers them again after a restart, after an
  update and whenever the app starts. Geofences added again this way do not
  use `initialTrigger`. A transition while they were dropped is reported only
  if your app adds the same geofence again, and only if an earlier transition
  came or the geofence has `initialTrigger`.
- With location, or Google Location Accuracy, turned off, adding geofences
  throws `GeofenceUnavailableException` with `serviceDisabled`, and removing
  them still works. With rotation, geofences it chooses meanwhile are
  registered with the next add, rotation change or app start. Google's
  documentation says the system may drop the geofences while location is
  off; when it reports that, the package registers them again with the next
  add, rotation change or app start after location is back. If the device
  restarts while location is off, the same applies.
- Clearing the app's data removes its geofences.

### Web

- Browsers have no geofencing. `capabilities` reports
  `unsupportedPlatform` and `add` throws `GeofenceUnavailableException`.

## Privacy

- The package includes a privacy manifest (`PrivacyInfo.xcprivacy`). It
  collects no data and does no tracking, so the manifest declares nothing.
- The geofences and the unhandled events are stored on the device only,
  and sent nowhere: on iOS in `Library/Application Support/whereabouts_geofence/`,
  on Android in the shared preferences file `whereabouts_geofence.xml`. Like
  the rest of the app's data, they are part of iCloud and Android backups.
  To leave them out, exclude that folder from backup on iOS
  (`isExcludedFromBackup`) and that file in your Android backup rules
  (`<exclude domain="sharedpref" path="whereabouts_geofence.xml"/>`). After
  a restore, the package registers the geofences again when the app starts
  with the permissions granted.
- The package determines the device's position only to check exits and to
  swap geofences beyond the system's limit, and keeps it nowhere but in the
  events it delivers.

## Support policy

- Versions follow [semantic versioning](https://semver.org). Until 1.0.0, a
  minor version (0.x.0) may contain breaking changes; the changelog lists
  them.
- The minimum versions in [Platform support](#platform-support) change only
  in a new minor (before 1.0.0) or major version, as a breaking change.
- Fixes, including security fixes, are released for the latest version.

## License

MIT
