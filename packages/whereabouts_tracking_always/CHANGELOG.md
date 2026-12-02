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
