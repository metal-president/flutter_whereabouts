## 0.0.1

- Package skeleton.
- API types: `Accuracy`, `Coordinates`, `Position`, `LocationEvent`,
  `WhereaboutsException`, `WatchSettings`.
- `Whereabouts.current` on iOS (Core Location), Android (Google Play
  services, or the platform `LocationManager` with `whereabouts.useGms=false`)
  and the web (Geolocation API), with a timeout on every platform.
- `Whereabouts.lastKnown` on iOS and Android.
- `Whereabouts.watch` on iOS and Android: position updates with pause,
  resume, signal-lost and location-services events, settings changed while
  running, and recovery after location services are turned back on.
- `IosWatchSettings.pausesAutomatically` is false by default.
- `Whereabouts.distanceBetween` and `bearingBetween` on the WGS 84
  ellipsoid.
- `FakeWhereabouts` for app tests (`package:whereabouts/testing.dart`).
