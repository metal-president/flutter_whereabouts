import 'package:meta/meta.dart';

import 'accuracy.dart';
import 'position_filter.dart';

/// Settings of `Whereabouts.watch`.
@immutable
final class WatchSettings {
  /// Creates settings. [distanceFilter] must not be negative and
  /// [interval] must be positive.
  const WatchSettings({
    this.accuracy = Accuracy.high,
    this.distanceFilter = 0,
    this.interval = const Duration(seconds: 5),
    this.android = const AndroidWatchSettings(),
    this.ios = const IosWatchSettings(),
    this.filter = const PositionFilter(),
  });

  /// How accurate the positions should be.
  final Accuracy accuracy;

  /// The minimum movement, in meters, between two updates. 0 sends every
  /// update.
  ///
  /// The platforms apply it differently:
  ///
  /// - **iOS** (`CLLocationManager.distanceFilter`): an update is sent once
  ///   the device has moved this far from the last update. There is no time
  ///   interval on iOS, so [interval] is ignored there.
  /// - **Android** (`LocationRequest` `minUpdateDistanceMeters`): updates
  ///   come about every [interval] (faster when other apps ask for
  ///   positions, down to [AndroidWatchSettings.minUpdateInterval]), and
  ///   only if the device has moved this far since the last update. The
  ///   device keeps computing positions at [interval] even when it does not
  ///   move, so a distance filter alone saves little power; raise [interval]
  ///   to save power.
  final double distanceFilter;

  /// How often to update on Android (`LocationRequest` interval). Updates
  /// may come faster (see [AndroidWatchSettings.minUpdateInterval]) or
  /// slower. Ignored on iOS.
  final Duration interval;

  /// Android-only settings.
  final AndroidWatchSettings android;

  /// iOS-only settings.
  final IosWatchSettings ios;

  /// Which positions the watch drops before they reach its events: too
  /// inaccurate, too old, or too far from the last one to be real. The
  /// default drops none.
  ///
  /// The filter runs in Dart, after the platform's own [distanceFilter].
  /// When it drops every position that comes for 30 seconds, the watch sends
  /// a `SignalLost`, unless the platform has sent one; the next position it
  /// passes ends it. Positions come in a row while no more than 30 seconds
  /// pass between them (on Android, 3 [interval]s if longer, plus
  /// `AndroidWatchSettings.maxUpdateDelay`). A longer time without
  /// positions, as with a [distanceFilter] while the device does not move,
  /// starts a new row: only the platform knows whether positions should
  /// have come. So positions that come further apart than that, all
  /// dropped, send no `SignalLost`.
  final PositionFilter filter;

  /// Returns a copy with the given fields replaced.
  WatchSettings copyWith({
    Accuracy? accuracy,
    double? distanceFilter,
    Duration? interval,
    AndroidWatchSettings? android,
    IosWatchSettings? ios,
    PositionFilter? filter,
  }) => WatchSettings(
    accuracy: accuracy ?? this.accuracy,
    distanceFilter: distanceFilter ?? this.distanceFilter,
    interval: interval ?? this.interval,
    android: android ?? this.android,
    ios: ios ?? this.ios,
    filter: filter ?? this.filter,
  );

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() {
    if (!(distanceFilter >= 0) || distanceFilter.isInfinite) {
      throw ArgumentError.value(
        distanceFilter,
        'distanceFilter',
        'must be a finite number >= 0',
      );
    }
    if (interval <= Duration.zero) {
      throw ArgumentError.value(interval, 'interval', 'must be positive');
    }
    android.validate();
    filter.validate();
  }

  @override
  bool operator ==(Object other) =>
      other is WatchSettings &&
      other.accuracy == accuracy &&
      other.distanceFilter == distanceFilter &&
      other.interval == interval &&
      other.android == android &&
      other.ios == ios &&
      other.filter == filter;

  @override
  int get hashCode =>
      Object.hash(accuracy, distanceFilter, interval, android, ios, filter);

  @override
  String toString() =>
      'WatchSettings(accuracy: ${accuracy.name}, '
      'distanceFilter: $distanceFilter, interval: $interval, '
      '$android, $ios, $filter)';
}

/// Android-only settings of [WatchSettings].
@immutable
final class AndroidWatchSettings {
  /// Creates settings.
  const AndroidWatchSettings({
    this.minUpdateInterval,
    this.maxUpdateDelay = Duration.zero,
  });

  /// The fastest rate at which the app accepts updates, when other apps
  /// cause more frequent positions (`setMinUpdateIntervalMillis`). Null
  /// uses the platform default (half the interval with Google Play
  /// services).
  final Duration? minUpdateInterval;

  /// How long updates may be held back and delivered together, to save
  /// power (`setMaxUpdateDelayMillis`). [Duration.zero] delivers each update
  /// right away. Updates are batched only when this is at least twice the
  /// interval, and even then the system may deliver them one by one.
  final Duration maxUpdateDelay;

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() {
    final min = minUpdateInterval;
    if (min != null && min < Duration.zero) {
      throw ArgumentError.value(min, 'minUpdateInterval', 'must be >= 0');
    }
    if (maxUpdateDelay < Duration.zero) {
      throw ArgumentError.value(
        maxUpdateDelay,
        'maxUpdateDelay',
        'must be >= 0',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is AndroidWatchSettings &&
      other.minUpdateInterval == minUpdateInterval &&
      other.maxUpdateDelay == maxUpdateDelay;

  @override
  int get hashCode => Object.hash(minUpdateInterval, maxUpdateDelay);

  @override
  String toString() =>
      'AndroidWatchSettings(minUpdateInterval: $minUpdateInterval, '
      'maxUpdateDelay: $maxUpdateDelay)';
}

/// The kind of movement, which iOS uses to save power and to decide when to
/// pause updates (`CLActivityType`).
enum IosActivityType {
  /// Unknown movement (`.other`).
  other,

  /// Driving with turn-by-turn navigation (`.automotiveNavigation`).
  automotiveNavigation,

  /// Workouts such as running, walking or cycling (`.fitness`). iOS turns
  /// off indoor positioning for it.
  fitness,

  /// Navigation that does not follow roads, such as boats, trains or
  /// off-road vehicles (`.otherNavigation`).
  otherNavigation,

  /// Flying (`.airborne`).
  airborne,
}

/// iOS-only settings of [WatchSettings].
@immutable
final class IosWatchSettings {
  /// Creates settings.
  const IosWatchSettings({
    this.activityType = IosActivityType.other,
    this.pausesAutomatically = false,
  });

  /// The kind of movement (`CLLocationManager.activityType`).
  final IosActivityType activityType;

  /// Whether iOS may pause updates while the device does not move
  /// (`pausesLocationUpdatesAutomatically`). False by default here, although
  /// iOS defaults to true: iOS does not resume paused updates by itself. A
  /// pause is reported as `Paused(PauseReason.automatic)`.
  final bool pausesAutomatically;

  @override
  bool operator ==(Object other) =>
      other is IosWatchSettings &&
      other.activityType == activityType &&
      other.pausesAutomatically == pausesAutomatically;

  @override
  int get hashCode => Object.hash(activityType, pausesAutomatically);

  @override
  String toString() =>
      'IosWatchSettings(activityType: ${activityType.name}, '
      'pausesAutomatically: $pausesAutomatically)';
}
