## 0.2.0

- **Breaking:** requires whereabouts 0.4.0, which requires grant_location
  0.4.1. Apps that use grant_location 0.3.x move to 0.4.x with it.
- README: the Android setup declares `ACCESS_FINE_LOCATION` alone. Apps that
  declare `ACCESS_COARSE_LOCATION` as well keep working.

## 0.1.1

- Requires whereabouts 0.3.1: `WatchSettings.filter` drops positions before
  they reach a tracking watch's events, as for `Whereabouts.watch`.
- The README notes that on Android the app's own work after receiving
  positions with the screen off, such as uploads, may be delayed while the
  CPU sleeps.

## 0.1.0

- First release: `Tracking.watch`, position updates that go on while the app
  is in the background, with the settings and events of `Whereabouts.watch`
  (package:whereabouts) and "while using the app" permission.
- Android: a location foreground service runs while a tracking watch runs.
  Its notification is set with `ForegroundNotification` (channel, title,
  text, icon, id) and changed with `updateNotification`, or is a
  notification the app already shows (`ForegroundNotification.existing`).
  The watch ends when the app is removed from the recent apps screen,
  unless `stopOnTaskRemoved` is false.
- iOS: background location updates, with the location indicator
  (`showsIndicator`), a `CLBackgroundActivitySession` from iOS 17 and a
  `CLServiceSession` from iOS 18. The "always" location APIs are not
  referenced.
- The updates, the service and the notification stop when the subscription
  is cancelled or the Flutter engine goes away.
- Typed errors (sealed `TrackingException`): `TrackingUnavailableException`
  (a missing background mode, a start while the app is in the background, a
  missing notification, an unsupported platform), `TrackingTimeoutException`
  (a start without an answer within 10 seconds) and
  `TrackingFailedException`; location errors are those of whereabouts.
- `package:whereabouts_tracking/testing.dart` with `FakeTracking` for app
  tests.
