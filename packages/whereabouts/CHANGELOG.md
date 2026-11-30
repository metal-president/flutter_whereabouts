## 0.0.1

- Package skeleton.
- API types: `Accuracy`, `Coordinates`, `Position`, `LocationEvent`,
  `WhereaboutsException`, `WatchSettings`.
- `Whereabouts.current` on iOS (Core Location), Android (Google Play
  services, or the platform `LocationManager` with `whereabouts.useGms=false`)
  and the web (Geolocation API), with a timeout on every platform.
- `Whereabouts.lastKnown` on iOS and Android.
- `Whereabouts.watch`, without a platform implementation yet (it fails with
  `UnavailableException`).
- `Whereabouts.distanceBetween` and `bearingBetween` on the WGS 84
  ellipsoid.
- `FakeWhereabouts` for app tests (`package:whereabouts/testing.dart`).
