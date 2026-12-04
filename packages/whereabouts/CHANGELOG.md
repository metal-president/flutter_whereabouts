## 0.4.0

- **Breaking:** requires grant_location 0.4.1 (and grant 0.4.1). Apps that
  use grant_location 0.3.x or grant_location_gms 0.3.x move to 0.4.x with
  it; see their changelogs.
- README: the Android setup declares `ACCESS_FINE_LOCATION` alone, as
  grant_location 0.4.1 does. Apps that declare `ACCESS_COARSE_LOCATION` as
  well keep working.

## 0.3.2

- iOS: `SignalLost.since` is the time of the last position also after the
  updates start again (after `LocationWatch.update`, or once location
  services are turned back on). It was the time they started again; Android
  already reported the last position's time.

## 0.3.1

- `WatchSettings.filter` drops positions before they reach a watch's events:
  `PositionFilter` with `maxAccuracy` (meters), `maxAge` and `maxSpeed`
  (meters per second, compared with the last position passed, allowing for
  both accuracies). It runs in Dart, so iOS, Android and `FakeWhereabouts`
  behave the same, and `LocationWatch.update` changes it while the watch
  runs. When it drops every position that comes for 30 seconds, the watch
  sends `SignalLost`. By default nothing is dropped.
- `LocationWatch.update` no longer requests the updates again when only
  settings that the platform does not use change: the filter, and on iOS
  `interval` and `AndroidWatchSettings`, on Android `IosWatchSettings`.
  Equal settings still request them again.
- whereabouts_tracking_always applies the filter after the app has ended
  too from version 0.1.1; 0.1.0 applies it only while the app runs.

## 0.3.0

- **Breaking:** requires grant_location 0.3.0 (and grant 0.3.0). Apps that
  use grant_location 0.2.x or grant_location_gms 0.2.x move to 0.3.0 with it;
  see their changelogs.
- **Breaking:** Android: the Java package moves from `com.ttechapp.whereabouts`
  to `com.t_tech_app.whereabouts`, after the t-tech-app.com domain. Apps need
  no change (Flutter generates the plugin registration); keep rules that name
  the old package need the new name.
- `watch` follows location services with grant's `serviceStatusChanges`, so
  it gets the grant 0.3.0 fixes to that stream: watchers left running after a
  hot restart during development, and the first value read after an error.

## 0.1.1

- The package description on pub.dev no longer says it is in development.
- A short usage example for the Example tab on pub.dev.
- `FakeWhereabouts` has a documented constructor.

## 0.1.0

- First release.
- `Whereabouts.current` on iOS (Core Location), Android (Google Play
  services, or the platform `LocationManager` with `whereabouts.useGms=false`)
  and the web (Geolocation API), with a timeout on every platform.
- `Whereabouts.lastKnown` on iOS and Android.
- `Whereabouts.watch` on iOS and Android: position updates with pause,
  resume, signal-lost and location-services events, settings changed while
  running, and recovery after location services are turned back on.
- `Whereabouts.distanceBetween` and `bearingBetween` on the WGS 84
  ellipsoid.
- `FakeWhereabouts` for app tests (`package:whereabouts/testing.dart`).
- iOS builds with Swift Package Manager or CocoaPods.
- The README lists the platform limits, such as foreground location only,
  approximate location on Android and hot restart during development.
