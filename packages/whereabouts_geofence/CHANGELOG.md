## 0.1.0

- First release: circular geofences with enter and exit events on iOS (Core
  Location region monitoring) and Android (Google Play services), and dwell
  events on Android.
- Events while the app is not running: the handler of
  `Geofencing.setBackgroundHandler` runs in a background isolate. Events
  are kept until the handler has handled them.
- `Geofencing.events` for the events while the app runs.
- Up to 1,000 geofences: beyond the system's limit (iOS 20, Android 100),
  `Geofencing.setRotation` chooses which ones are monitored: the nearest
  ones, swapped as the device moves (the default), the newest ones, or no
  rotation.
- Exits are checked with a precise position before they are reported, to
  filter exits triggered by imprecise positions. On by default; `ExitCheck`
  tunes the margin, the timeout and what happens without a position, per
  geofence.
- `initialTrigger` behaves the same on both platforms; Android geofences
  are registered again after a restart, an app update and at every app
  start.
- Typed errors (`GeofenceException`) for a missing permission, the limit,
  unavailable geofencing, unsupported options and a timeout. `Geofencing.capabilities` tells the limits and what is
  supported.
- `package:whereabouts_geofence/testing.dart` with `FakeGeofencing` for app
  tests.
