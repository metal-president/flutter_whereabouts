import 'package:meta/meta.dart';

import 'position.dart';

/// Why position updates were paused.
enum PauseReason {
  /// iOS paused updates because the device was not moving
  /// (`pausesLocationUpdatesAutomatically`). iOS does not resume paused
  /// updates by itself.
  automatic,

  /// The system stopped delivering updates for a while, for example while
  /// Google Play services is updating on Android. A [Resumed] event follows
  /// once they run again.
  system,
}

/// An event of `LocationWatch.events`. Switch over the subclasses:
///
/// ```dart
/// switch (event) {
///   case PositionUpdate(:final position): print(position);
///   case Paused(:final reason): print('paused: $reason');
///   case Resumed(): print('resumed');
///   case SignalLost(:final since): print('no signal since $since');
///   case ServiceDisabled(): print('location services off');
///   case ServiceEnabled(): print('location services on');
/// }
/// ```
@immutable
sealed class LocationEvent {
  const LocationEvent();
}

/// A new position.
final class PositionUpdate extends LocationEvent {
  /// Creates the event.
  const PositionUpdate(this.position);

  /// The position.
  final Position position;

  @override
  bool operator ==(Object other) =>
      other is PositionUpdate && other.position == position;

  @override
  int get hashCode => position.hashCode;

  @override
  String toString() => 'PositionUpdate($position)';
}

/// Updates are paused; a [Resumed] event follows when they start again.
final class Paused extends LocationEvent {
  /// Creates the event.
  const Paused(this.reason);

  /// Why updates are paused.
  final PauseReason reason;

  @override
  bool operator ==(Object other) => other is Paused && other.reason == reason;

  @override
  int get hashCode => Object.hash(Paused, reason);

  @override
  String toString() => 'Paused(${reason.name})';
}

/// Updates started again after [Paused].
final class Resumed extends LocationEvent {
  /// Creates the event.
  const Resumed();

  @override
  bool operator ==(Object other) => other is Resumed;

  @override
  int get hashCode => (Resumed).hashCode;

  @override
  String toString() => 'Resumed()';
}

/// No position could be determined for a while, for example indoors or in
/// a tunnel. The next [PositionUpdate] ends it.
final class SignalLost extends LocationEvent {
  /// Creates the event.
  SignalLost(DateTime since) : since = since.toUtc();

  /// The time of the last position, in UTC. Before the first position it is
  /// the time the watch started, or that of the event.
  final DateTime since;

  @override
  bool operator ==(Object other) => other is SignalLost && other.since == since;

  @override
  int get hashCode => Object.hash(SignalLost, since);

  @override
  String toString() => 'SignalLost(${since.toIso8601String()})';
}

/// The user turned location services off. The watch stays open and sends
/// [ServiceEnabled] when they are turned on again.
final class ServiceDisabled extends LocationEvent {
  /// Creates the event.
  const ServiceDisabled();

  @override
  bool operator ==(Object other) => other is ServiceDisabled;

  @override
  int get hashCode => (ServiceDisabled).hashCode;

  @override
  String toString() => 'ServiceDisabled()';
}

/// Location services were turned on again after [ServiceDisabled].
final class ServiceEnabled extends LocationEvent {
  /// Creates the event.
  const ServiceEnabled();

  @override
  bool operator ==(Object other) => other is ServiceEnabled;

  @override
  int get hashCode => (ServiceEnabled).hashCode;

  @override
  String toString() => 'ServiceEnabled()';
}
