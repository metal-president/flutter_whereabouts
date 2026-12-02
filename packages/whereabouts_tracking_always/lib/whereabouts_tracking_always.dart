/// Background location tracking for Flutter apps on iOS and Android that
/// goes on after the app has ended, with location at all times. Builds on
/// whereabouts_tracking, whose API this library exports too.
///
/// ```dart
/// import 'package:whereabouts/whereabouts.dart';
/// import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';
///
/// @pragma('vm:entry-point')
/// Future<void> onLocation(LocationEvent event) async {
///   if (event case PositionUpdate(:final position)) print(position);
/// }
///
/// Future<void> startRecording() async {
///   await TrackingAlways.setBackgroundHandler(onLocation);
///   final watch = TrackingAlways.watch(
///     const WatchSettings(distanceFilter: 10),
///     const TrackingSettings(
///       android: AndroidTrackingSettings(
///         notification: ForegroundNotification(title: 'Recording your route'),
///       ),
///     ),
///   );
///   watch.events.listen((event) {});
/// }
/// ```
library;

export 'package:whereabouts_tracking/whereabouts_tracking.dart';

export 'src/end.dart';
export 'src/platform.dart' show TrackingHandler;
export 'src/settings.dart';
export 'src/tracking_always_api.dart';
