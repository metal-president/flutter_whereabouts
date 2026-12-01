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
