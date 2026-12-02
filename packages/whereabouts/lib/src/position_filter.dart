import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'geodesy.dart';
import 'position.dart';

/// How far in the future a position may be dated, for small differences
/// between the clock of the device and of the location source.
const positionClockSkew = Duration(minutes: 1);

/// Which positions a watch drops before they reach its events, in
/// `WatchSettings.filter`. Each field that is null checks nothing, so the
/// default `PositionFilter()` passes every position.
///
/// ```dart
/// const filter = PositionFilter(
///   maxAccuracy: 50, // meters
///   maxAge: Duration(seconds: 30),
///   maxSpeed: 70, // meters per second
/// );
/// ```
///
/// The filter runs in Dart, so it behaves the same on iOS, Android and in
/// tests with `FakeWhereabouts`. When it drops every position that comes for
/// 30 seconds, the watch sends a `SignalLost` (see `WatchSettings.filter`).
@immutable
final class PositionFilter {
  /// Creates a filter. The values that are set must be finite and greater
  /// than 0.
  const PositionFilter({this.maxAccuracy, this.maxAge, this.maxSpeed});

  /// Drops positions whose `Position.horizontalAccuracy` is larger than
  /// this, in meters, as the platform reports it: on Android the radius of
  /// 68% confidence, while iOS does not say.
  ///
  /// With only approximate location allowed, positions are accurate to a
  /// kilometer or more: a value below that drops all of them. Ask for
  /// precise location (with grant_location's `requestPrecise`, for example)
  /// or allow more.
  final double? maxAccuracy;

  /// Drops positions older than this when they arrive (now minus
  /// `Position.timestamp`). Positions dated up to a minute in the future
  /// (a small difference between clocks) are kept; positions dated later
  /// are dropped.
  ///
  /// - **iOS:** the first position of a watch can be one the device already
  ///   had, minutes old; this drops it.
  /// - **Android:** with `AndroidWatchSettings.maxUpdateDelay`, positions
  ///   are delivered in batches up to that late. A [maxAge] shorter than
  ///   `maxUpdateDelay` drops the older positions of each batch.
  final Duration? maxAge;

  /// Drops positions that would mean moving faster than this from the last
  /// position passed, in meters per second: jumps that the device cannot
  /// have made.
  ///
  /// The speed is the distance between the two positions less both
  /// horizontal accuracies, divided by the time between their timestamps,
  /// so that inaccurate positions close together are not taken for a jump.
  /// A position dated no later than the last one passed is dropped if it
  /// lies farther from it than both accuracies allow, and passed otherwise.
  ///
  /// So that a wrong position that was passed (the first one of a watch,
  /// for example) does not hold back every later one, dropped positions
  /// that keep agreeing with each other replace it: when at least 3 of
  /// them in a row, over at least 10 seconds, are each within [maxSpeed]
  /// of the one before, the newest is passed and later positions are
  /// compared with it. A wrong place that lasts a few seconds (from Wi-Fi
  /// or cell towers) is dropped as a whole. Positions dropped for
  /// [maxAccuracy] or [maxAge] in between do not count, and neither do
  /// positions dated less than a second after the one before, such as the
  /// same position delivered again.
  ///
  /// Leave room above the real top speed, for example 70 m/s (250 km/h)
  /// for a car.
  final double? maxSpeed;

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() {
    final maxAccuracy = this.maxAccuracy;
    if (maxAccuracy != null && !_isPositive(maxAccuracy)) {
      throw ArgumentError.value(
        maxAccuracy,
        'maxAccuracy',
        'must be a finite number > 0',
      );
    }
    final maxAge = this.maxAge;
    if (maxAge != null && maxAge <= Duration.zero) {
      throw ArgumentError.value(maxAge, 'maxAge', 'must be positive');
    }
    final maxSpeed = this.maxSpeed;
    if (maxSpeed != null && !_isPositive(maxSpeed)) {
      throw ArgumentError.value(
        maxSpeed,
        'maxSpeed',
        'must be a finite number > 0',
      );
    }
  }

  static bool _isPositive(double value) => value > 0 && value.isFinite;

  @override
  bool operator ==(Object other) =>
      other is PositionFilter &&
      other.maxAccuracy == maxAccuracy &&
      other.maxAge == maxAge &&
      other.maxSpeed == maxSpeed;

  @override
  int get hashCode =>
      Object.hash(PositionFilter, maxAccuracy, maxAge, maxSpeed);

  @override
  String toString() =>
      'PositionFilter(maxAccuracy: $maxAccuracy, maxAge: $maxAge, '
      'maxSpeed: $maxSpeed)';
}

/// Whether [filter] passes every position.
bool filtersNothing(PositionFilter filter) =>
    filter.maxAccuracy == null &&
    filter.maxAge == null &&
    filter.maxSpeed == null;

/// Applies a [PositionFilter] to the positions of one watch, in the order
/// they arrive. Keeps the last position passed for `maxSpeed`, also while
/// the filter checks nothing, so that a filter set later compares with it.
///
/// Exported by `package:whereabouts/internal.dart` for the packages built on
/// whereabouts; apps use `WatchSettings.filter`.
final class PositionFilterState {
  /// Creates the state of a watch that has passed no position yet.
  PositionFilterState();

  /// The newest position passed.
  Position? _reference;

  /// The first and the newest of the positions dropped for their speed
  /// that agree with each other, one after the other, and how many there
  /// are; null since the last position passed.
  Position? _runFirst;
  Position? _runLast;
  int _runCount = 0;

  /// How much later than the newest of those positions the next one must
  /// be dated to count: iOS delivers a position again a few milliseconds
  /// later, dated a millisecond later (from significant location changes,
  /// for example), while fixes come once a second.
  static const _runGap = Duration(seconds: 1);

  /// How many positions dropped for their speed must agree, over at least
  /// [_runSpan], before the newest one is passed: a wrong place (from Wi-Fi
  /// or cell towers) often lasts a few seconds.
  static const _runPositions = 3;
  static const _runSpan = Duration(seconds: 10);

  /// Whether [position], arriving at [now], passes [filter]. A position
  /// that passes becomes the one later positions are compared with (unless
  /// it is dated before that one).
  bool accept(
    Position position,
    PositionFilter filter, {
    required DateTime now,
  }) {
    final maxAccuracy = filter.maxAccuracy;
    if (maxAccuracy != null && !(position.horizontalAccuracy <= maxAccuracy)) {
      return false;
    }
    final maxAge = filter.maxAge;
    if (maxAge != null) {
      final age = now.difference(position.timestamp);
      if (age > maxAge || age < -positionClockSkew) return false;
    }
    final maxSpeed = filter.maxSpeed;
    final reference = _reference;
    if (maxSpeed != null &&
        reference != null &&
        !_isReachable(reference, position, maxSpeed)) {
      final last = _runLast;
      final later = last == null
          ? null
          : position.timestamp.difference(last.timestamp);
      // Dated less than [_runGap] after the newest one, such as the same one
      // delivered again: does not count.
      if (later != null && !later.isNegative && later < _runGap) {
        return false;
      }
      // Dated before the newest one (dated in the future, for example), or
      // disagreeing with it: starts the positions again.
      if (last == null ||
          later!.isNegative ||
          !_isReachable(last, position, maxSpeed)) {
        _runFirst = position;
        _runLast = position;
        _runCount = 1;
        return false;
      }
      _runLast = position;
      _runCount++;
      if (_runCount < _runPositions ||
          position.timestamp.difference(_runFirst!.timestamp) < _runSpan) {
        return false;
      }
      // The positions agree with each other but not with the reference: the
      // reference was the wrong one.
      _reference = position;
      _endRun();
      return true;
    }
    _endRun();
    if (reference == null ||
        !position.timestamp.isBefore(reference.timestamp)) {
      _reference = position;
    }
    return true;
  }

  void _endRun() {
    _runFirst = null;
    _runLast = null;
    _runCount = 0;
  }

  /// Whether [to] can follow [from] without moving faster than [maxSpeed],
  /// beyond what their accuracies allow.
  static bool _isReachable(Position from, Position to, double maxSpeed) {
    final distance = inverseGeodesic(from.coordinates, to.coordinates).distance;
    final moved = math.max(
      0.0,
      distance -
          _slack(from.horizontalAccuracy) -
          _slack(to.horizontalAccuracy),
    );
    final seconds =
        to.timestamp.difference(from.timestamp).inMicroseconds /
        Duration.microsecondsPerSecond;
    // Not later than [from]: only a position within the accuracies agrees.
    if (seconds <= 0) return moved <= 0;
    return moved / seconds <= maxSpeed;
  }

  /// An accuracy that is not a positive number counts as none.
  static double _slack(double accuracy) => accuracy > 0 ? accuracy : 0;
}
