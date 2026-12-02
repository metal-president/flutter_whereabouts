/// Background tracking for Flutter apps on iOS and Android: position updates
/// that go on while the app is in the background, with "while using the
/// app" permission.
///
/// ```dart
/// import 'package:whereabouts/whereabouts.dart';
/// import 'package:whereabouts_tracking/whereabouts_tracking.dart';
///
/// final watch = Tracking.watch(
///   const WatchSettings(distanceFilter: 10),
///   const TrackingSettings(
///     android: AndroidTrackingSettings(
///       notification: ForegroundNotification(title: 'Recording your route'),
///     ),
///   ),
/// );
/// final subscription = watch.events.listen((event) {
///   if (event case PositionUpdate(:final position)) print(position);
/// });
/// ```
library;

export 'src/exceptions.dart';
export 'src/settings.dart';
export 'src/tracking_api.dart' hide createTrackingWatch;
