## 0.2.0

- **Breaking:** requires whereabouts 0.4.0 and whereabouts_tracking 0.2.0,
  which require grant_location 0.4.1. Apps that use grant_location 0.3.x
  move to 0.4.x with it.

## 0.1.2

- iOS: a watch started while location services are off waits for them, as
  on Android and in whereabouts_tracking. It ended with a
  `TrackingPermissionException` of `TrackingPermission.always`. If the app
  does not have "always" once they are turned on, it ends with that error
  then (or `PermissionMissingException` without any location permission).
- iOS: when "always" is taken away while the app runs (changed to "while
  using the app"), the watch ends with a `TrackingPermissionException` of
  `TrackingPermission.always`, and `lastEnd()` reports
  `permissionMissing`. It went on until the app ended.
- iOS: the tracking after the app has ended no longer ends with
  `permissionMissing` when location services are turned off and on again:
  the permission is checked again a second later, as for a watch.
- Android: positions whose coordinates or accuracy are not finite numbers
  no longer stop the tracking after the app has ended; they are dropped, as
  for a watch. Other values that are not finite are left out.
- Android without Google Play services: the tracking after the app has
  ended uses the network provider when the app has only approximate
  location, which GPS does not allow.
- Android: when the tracking after the app has ended cannot get positions
  at all (no permission or no provider), the service and its notification
  stop and `lastEnd()` reports `failed`; the next app start or device
  restart tries again. The service ran on without positions.
- README: on iOS, the first positions after the system starts the app again
  can be coarse; it said they are.

## 0.1.1

- `WatchSettings.filter` (whereabouts 0.3.1) also applies after the app has
  ended: the filter is stored with the watch's settings, and the positions it
  drops do not reach the handler. While the app runs, it applies to the
  watch's events and the handler as for `Whereabouts.watch`.
- Android, with or without a filter: positions without an accuracy that
  come after the app has ended no longer reach the handler. They are not
  valid positions; 0.1.0 passed them with an accuracy of 0. A watch, and iOS
  after the app has ended, already leave them out.
- Requires whereabouts 0.3.1.

## 0.1.0

- First release: `TrackingAlways.watch`, tracking that goes on after the app
  has ended, with location at all times. Builds on whereabouts_tracking,
  whose API it exports: while the app runs, a watch works like one of
  `Tracking.watch`.
- After the app has ended, iOS starts it again after a significant location
  change or on leaving a 150 m region around the last position; Android
  restarts the foreground service, also after the app is removed from the
  recent apps screen (`stopOnTaskRemoved: false`) and after a restart of the
  device or an update of the app.
- The positions go to the handler of `TrackingAlways.setBackgroundHandler`,
  which handles every event of a watch (also while the app runs; or, with
  `AlwaysSettings(handlerScope: HandlerScope.afterAppEnded)`, only after the
  app has ended), in a background isolate after the app has ended. The
  positions after the app has ended wait for the handler in memory, or with
  `pending: PendingBuffer.storage` also on the device. The handler also gets
  `ServiceDisabled` / `ServiceEnabled` while the tracking goes on.
- `TrackingAlways.stop` and `TrackingAlways.isRunning` for the tracking that
  goes on, `TrackingAlways.lastEnd` (`TrackingEnd`) for why it ended.
- Errors: those of whereabouts_tracking, with
  `TrackingPermissionException` (location at all times) and
  `TrackingUnavailableReason.handlerMissing`.
- Android: Google Play services location after the app has ended, or the
  platform `LocationManager` with `whereabouts.useGms=false`.
- `package:whereabouts_tracking_always/testing.dart` with
  `FakeTrackingAlways` for app tests.
