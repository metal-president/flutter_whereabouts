import 'package:meta/meta.dart';

/// Why the tracking of the last watch of `TrackingAlways` ended, in
/// [TrackingEnd].
enum TrackingEndReason {
  /// As asked: `TrackingAlways.stop`, or the watch's subscription was
  /// cancelled.
  stopped,

  /// Android: the user removed the app from the recent apps screen, with
  /// `AndroidTrackingSettings.stopOnTaskRemoved`.
  taskRemoved,

  /// Location at all times is no longer granted.
  permissionMissing,

  /// The system did not let the tracking go on, for example the foreground
  /// service could not start again.
  failed,
}

/// How the tracking of the last watch of `TrackingAlways` ended, from
/// `TrackingAlways.lastEnd`.
@immutable
final class TrackingEnd {
  /// Creates the record. [time] is stored in UTC.
  TrackingEnd(this.reason, DateTime time) : time = time.toUtc();

  /// Why it ended.
  final TrackingEndReason reason;

  /// When it ended, in UTC.
  final DateTime time;

  @override
  bool operator ==(Object other) =>
      other is TrackingEnd && other.reason == reason && other.time == time;

  @override
  int get hashCode => Object.hash(reason, time);

  @override
  String toString() => 'TrackingEnd(${reason.name}, ${time.toIso8601String()})';
}
