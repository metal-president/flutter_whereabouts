## 0.1.2

- README: the Android setup declares `ACCESS_FINE_LOCATION` and
  `ACCESS_BACKGROUND_LOCATION`, without `ACCESS_COARSE_LOCATION`. Apps that
  declare it as well keep working.

## 0.1.1

- Android: `add`, `addAll`, `remove`, `removeAll`, `setRotation` and the
  package's own changes to the registered geofences run one at a time, each
  from start to end. Changes that overlapped (for example adding geofences
  while the device left the region around it) could start from out-of-date
  registrations, report an enter for a geofence the device had not entered,
  or leave geofences of a failed `add` behind. A geofence whose exit was
  held back and that was removed meanwhile is no longer registered again.
- Android: when registering fails part way, the registrations made so far
  are remembered, so that the next change starts from what the system has.
  When what the system has is not known (a change took too long, the app or
  device started with location, Google Location Accuracy or the permission
  off, or Google Play services reported that geofencing is not available),
  the next add, rotation change or app start with all of them on
  unregisters every geofence and registers the chosen ones again.
  Geofences could stay unregistered until the app started again.
  Registering again at app start also unregisters geofences the rotation
  no longer chooses; they stayed registered and counted toward the limit
  of 100.
- An exit confirmed by the exit check is no longer reported for a geofence
  removed or replaced while the check ran (on iOS: replaced), and no exit
  is held back for one that is no longer monitored.
- Android: a broadcast is kept open at most 50 seconds after it came. Events
  that came close together could keep earlier ones open longer, and Android
  ends an app that keeps a background broadcast open for a minute. The
  events of a broadcast that also left the region around the device no
  longer wait for the geofences to be chosen again.
- Android: a geofence whose only transition is a dwell time under a
  millisecond no longer crashes the app, when added and at every app start
  after. Dwell times are rounded up to whole milliseconds.
- Geofences put back after a failed `add` or `addAll` (the ones it would
  have replaced) no longer report an enter when the device is inside, and
  keep their exit held back while the rotation chooses them. On Android
  they keep their place for the `newest` rotation, and with the `nearest`
  rotation the geofences the call unregistered to make room are registered
  again without reporting an enter. On iOS, geofences
  removed or replaced while the failed call ran are left as they are, and
  when a geofence added again before the earlier add finished fails to
  start, both adds fail.
- iOS: an enter right after an exit, or after the geofence was added
  again, is reported also when the enter before it came from
  `initialTrigger` less than a minute earlier.
- The README says that the events that reach a background isolate together
  share the time the system gives the app.
- Android: a change made with location, Google Location Accuracy or the
  permission off no longer unregisters geofences that stay chosen before it
  fails; removed geofences are still unregistered. `setRotation` then
  keeps the setting and chooses the geofences with the next add, rotation
  change or app start, as it does without Google Play services.
  `capabilities` reports `serviceDisabled` with Google Location Accuracy
  off, as `add` already did.
- README: Android keeps geofences when Google Play services is updated; the
  README said it dropped them. It drops them when the app is force stopped.
  The README says what happens with location turned off.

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
