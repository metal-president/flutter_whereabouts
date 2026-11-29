## 0.0.1

- Package skeleton.
- API types: `Accuracy`, `Coordinates`, `Position`, `LocationEvent`,
  `WhereaboutsException`, `WatchSettings`.
- `Whereabouts.current`, `lastKnown`, `watch` and `requestServiceEnable`,
  without a platform implementation yet (they fail with
  `UnavailableException`).
- `Whereabouts.distanceBetween` and `bearingBetween` on the WGS 84
  ellipsoid.
- `FakeWhereabouts` for app tests (`package:whereabouts/testing.dart`).
