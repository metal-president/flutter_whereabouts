import 'package:meta/meta.dart';

/// A transition that a [Geofence] reports.
enum GeofenceTransition {
  /// The device entered the region.
  enter,

  /// The device left the region.
  exit,

  /// The device stayed in the region for the geofence's `dwell` time.
  /// Android only.
  dwell,
}

/// How geofences beyond the system's limit are handled (iOS monitors 20
/// regions for an app, Android 100). Set with `Geofencing.setRotation`.
enum GeofenceRotation {
  /// The system monitors the geofences nearest to the device and the package
  /// swaps them as the device moves (the default). A geofence left out
  /// cannot be entered unnoticed: see the README.
  nearest,

  /// The system monitors the geofences added last; older ones stay
  /// registered but are not monitored until newer ones are removed, and
  /// transitions meanwhile are not reported. The device's position is not used.
  newest,

  /// No rotation: adding more geofences than the system allows throws a
  /// `GeofenceLimitException`.
  none,
}

/// How an exit is checked before it is reported, to filter false exits:
/// exits triggered by imprecise Wi-Fi or cell positions far from the real
/// one. On by default ([ExitCheck.new]); [ExitCheck.off] reports every exit
/// the system sends.
///
/// When the position that triggered the exit is not farther from the border
/// than its accuracy plus [margin], the package determines a new precise
/// position, for at most [timeout]. The exit is reported when that position
/// is at least [margin] outside the region. Otherwise it is not reported:
/// the device counts as still inside, and the system watches for the next
/// transition (an enter that would follow is not reported either). With a
/// [margin], it also watches a second circle, larger by the margin, so that a
/// device that stops between the border and the margin and then goes on is
/// noticed. That takes one more region meanwhile, so add fewer geofences than
/// the system's limit. When no position comes, [reportIfUnknown] decides.
@immutable
final class ExitCheck {
  /// Checks exits; the defaults suit most regions.
  ///
  /// - [margin]: how far outside the border, in meters, a position must be
  ///   to count as outside. Larger values filter more false exits and report
  ///   real ones later. 0 to 1000.
  /// - [timeout]: how long to wait for a precise position. 5 to 25 seconds,
  ///   within the background time iOS gives.
  /// - [reportIfUnknown]: whether to report the exit when no position comes.
  ///   False filters more false exits, but can drop real ones.
  ///
  /// The values are checked by `Geofence.circle`.
  const ExitCheck({
    this.margin = 0,
    this.timeout = const Duration(seconds: 20),
    this.reportIfUnknown = true,
  }) : enabled = true;

  const ExitCheck._off()
    : enabled = false,
      margin = 0,
      timeout = Duration.zero,
      reportIfUnknown = true;

  /// No check: every exit the system sends is reported.
  static const off = ExitCheck._off();

  /// The largest [margin]: 1000 meters.
  static const maxMargin = 1000.0;

  /// The shortest [timeout]: 5 seconds.
  static const minTimeout = Duration(seconds: 5);

  /// The longest [timeout]: 25 seconds.
  static const maxTimeout = Duration(seconds: 25);

  /// Whether exits are checked; false for [off].
  final bool enabled;

  /// How far outside the border a position must be, in meters.
  final double margin;

  /// How long a precise position is waited for.
  final Duration timeout;

  /// Whether an exit is reported when no position comes.
  final bool reportIfUnknown;

  @override
  bool operator ==(Object other) =>
      other is ExitCheck &&
      other.enabled == enabled &&
      other.margin == margin &&
      other.timeout == timeout &&
      other.reportIfUnknown == reportIfUnknown;

  @override
  int get hashCode => Object.hash(enabled, margin, timeout, reportIfUnknown);

  @override
  String toString() => enabled
      ? 'ExitCheck(margin: $margin, timeout: $timeout, '
            'reportIfUnknown: $reportIfUnknown)'
      : 'ExitCheck.off';
}

/// A region to monitor. Create one with [Geofence.circle].
///
/// Geofences stay registered after the app ends, and on Android after the
/// device restarts, until they are removed.
@immutable
sealed class Geofence {
  const Geofence._({
    required this.id,
    required this.notifyOnEnter,
    required this.notifyOnExit,
    required this.initialTrigger,
    required this.dwell,
    required this.exitCheck,
  });

  /// A circle of [radius] meters around [latitude], [longitude].
  ///
  /// - [id] names the geofence: events carry it, and adding a different
  ///   geofence with the same id replaces this one. 1 to 100 characters.
  /// - [notifyOnEnter] and [notifyOnExit] choose the transitions to report.
  /// - [initialTrigger]: when true and the device is already inside the
  ///   region when the geofence is added, an [GeofenceTransition.enter]
  ///   event follows (and on Android a [GeofenceTransition.dwell] event
  ///   after [dwell]). When false, the first event comes with the next
  ///   transition. The same on iOS and Android. Adding an equal geofence
  ///   again reports only what was not reported yet (see `Geofencing.add`).
  /// - [dwell]: Android only. Also report [GeofenceTransition.dwell] once the
  ///   device has stayed inside for this long. Adding a geofence with a dwell
  ///   time on iOS throws a `GeofenceUnsupportedException`.
  /// - [exitCheck]: how an exit is checked before it is reported, to filter
  ///   false exits (see [ExitCheck]). On by default; [ExitCheck.off]
  ///   reports every exit the system sends.
  ///
  /// Use a radius of at least 100 to 150 meters: smaller regions trigger
  /// late or not at all (see the README).
  ///
  /// Throws an [ArgumentError] if [id] is empty, longer than 100 characters
  /// or starts with `whereabouts_geofence:` (reserved), a coordinate is out
  /// of range, [radius] is not a positive finite number, [dwell] is not
  /// positive, no transition is chosen, or [exitCheck] is out of range.
  factory Geofence.circle({
    required String id,
    required double latitude,
    required double longitude,
    required double radius,
    bool notifyOnEnter,
    bool notifyOnExit,
    bool initialTrigger,
    Duration? dwell,
    ExitCheck exitCheck,
  }) = CircularGeofence;

  /// The name of the geofence, unique in the app.
  final String id;

  /// Whether entering the region is reported.
  final bool notifyOnEnter;

  /// Whether leaving the region is reported.
  final bool notifyOnExit;

  /// Whether a device already inside the region when the geofence is added
  /// gets an enter event at once.
  final bool initialTrigger;

  /// How long the device must stay inside before a dwell event (Android
  /// only), or null for no dwell events. Kept in whole milliseconds, rounded
  /// up, so `Geofencing.registered` returns a dwell time under a millisecond
  /// as 1 ms.
  final Duration? dwell;

  /// How an exit is checked before it is reported.
  final ExitCheck exitCheck;
}

/// A circular [Geofence].
final class CircularGeofence extends Geofence {
  /// See [Geofence.circle].
  CircularGeofence({
    required super.id,
    required this.latitude,
    required this.longitude,
    required this.radius,
    super.notifyOnEnter = true,
    super.notifyOnExit = true,
    super.initialTrigger = false,
    super.dwell,
    super.exitCheck = const ExitCheck(),
  }) : super._() {
    if (id.isEmpty || id.length > maxIdLength) {
      throw ArgumentError.value(
        id,
        'id',
        'must be 1 to $maxIdLength characters',
      );
    }
    if (id.startsWith(reservedPrefix)) {
      throw ArgumentError.value(
        id,
        'id',
        'must not start with $reservedPrefix',
      );
    }
    if (!(latitude >= -90 && latitude <= 90)) {
      throw RangeError.range(latitude, -90, 90, 'latitude');
    }
    if (!(longitude >= -180 && longitude <= 180)) {
      throw RangeError.range(longitude, -180, 180, 'longitude');
    }
    if (!(radius > 0 && radius.isFinite)) {
      throw ArgumentError.value(radius, 'radius', 'must be positive');
    }
    if (dwell case final dwell? when dwell <= Duration.zero) {
      throw ArgumentError.value(dwell, 'dwell', 'must be positive');
    }
    if (exitCheck.enabled) {
      final margin = exitCheck.margin;
      if (!(margin >= 0 && margin <= ExitCheck.maxMargin)) {
        throw ArgumentError.value(margin, 'margin', 'must be 0 to 1000');
      }
      final timeout = exitCheck.timeout;
      if (timeout < ExitCheck.minTimeout || timeout > ExitCheck.maxTimeout) {
        throw ArgumentError.value(
          timeout,
          'timeout',
          'must be 5 to 25 seconds',
        );
      }
    }
    if (!notifyOnEnter && !notifyOnExit && dwell == null) {
      throw ArgumentError(
        'A geofence must report at least one transition: set notifyOnEnter, '
        'notifyOnExit or dwell.',
      );
    }
  }

  /// The longest [id]: 100 characters, the Android limit.
  static const maxIdLength = 100;

  /// Ids starting with this are reserved for the package.
  static const reservedPrefix = 'whereabouts_geofence:';

  /// Latitude of the center in degrees (WGS 84).
  final double latitude;

  /// Longitude of the center in degrees (WGS 84).
  final double longitude;

  /// Radius in meters.
  final double radius;

  @override
  bool operator ==(Object other) =>
      other is CircularGeofence &&
      other.id == id &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.radius == radius &&
      other.notifyOnEnter == notifyOnEnter &&
      other.notifyOnExit == notifyOnExit &&
      other.initialTrigger == initialTrigger &&
      other.dwell == dwell &&
      other.exitCheck == exitCheck;

  @override
  int get hashCode => Object.hash(
    id,
    latitude,
    longitude,
    radius,
    notifyOnEnter,
    notifyOnExit,
    initialTrigger,
    dwell,
    exitCheck,
  );

  @override
  String toString() =>
      'Geofence.circle($id, $latitude, $longitude, radius: $radius, '
      'enter: $notifyOnEnter, exit: $notifyOnExit, '
      'initialTrigger: $initialTrigger, dwell: $dwell, '
      'exitCheck: $exitCheck)';
}

/// The position known when a geofence event happened.
@immutable
final class GeofenceLocation {
  /// Creates a location.
  const GeofenceLocation({
    required this.latitude,
    required this.longitude,
    required this.horizontalAccuracy,
    required this.timestamp,
  });

  /// Latitude in degrees (WGS 84).
  final double latitude;

  /// Longitude in degrees (WGS 84).
  final double longitude;

  /// Horizontal accuracy in meters (68% confidence radius), or null when
  /// unknown. Named as in whereabouts' `Position`.
  final double? horizontalAccuracy;

  /// When the position was determined. It can be older than the event: on
  /// iOS it is the last position Core Location knew.
  final DateTime timestamp;

  @override
  bool operator ==(Object other) =>
      other is GeofenceLocation &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.horizontalAccuracy == horizontalAccuracy &&
      other.timestamp == timestamp;

  @override
  int get hashCode =>
      Object.hash(latitude, longitude, horizontalAccuracy, timestamp);

  @override
  String toString() =>
      'GeofenceLocation($latitude, $longitude, '
      'horizontalAccuracy: $horizontalAccuracy, '
      'timestamp: $timestamp)';
}

/// A transition of a registered geofence.
@immutable
final class GeofenceEvent {
  /// Creates an event.
  const GeofenceEvent({
    required this.id,
    required this.transition,
    required this.timestamp,
    this.location,
  });

  /// The [Geofence.id] of the geofence.
  final String id;

  /// What happened.
  final GeofenceTransition transition;

  /// When the app learned of the transition, not when the device crossed the
  /// border: the system reports it later, and one that happened while the
  /// system did not have the geofence is found out only when the geofence is
  /// added again. An event is kept until the app handles it, so it can be
  /// delivered later than this.
  final DateTime timestamp;

  /// The position that triggered the event (Android), or the last position
  /// known when it came (iOS); for an exit confirmed by its [ExitCheck],
  /// the position that confirmed it. Null when none is known.
  ///
  /// Exits triggered by imprecise positions are filtered by the
  /// geofence's [ExitCheck].
  final GeofenceLocation? location;

  @override
  bool operator ==(Object other) =>
      other is GeofenceEvent &&
      other.id == id &&
      other.transition == transition &&
      other.timestamp == timestamp &&
      other.location == location;

  @override
  int get hashCode => Object.hash(id, transition, timestamp, location);

  @override
  String toString() =>
      'GeofenceEvent($id, ${transition.name}, $timestamp, location: '
      '$location)';
}

/// Why geofencing is unavailable, in `GeofencingCapabilities` and
/// `GeofenceUnavailableException`.
enum GeofenceUnavailableReason {
  /// The platform has no geofencing (the web, desktop).
  unsupportedPlatform,

  /// Android: Google Play services is missing, disabled or out of date, or
  /// the app was built without it (`whereabouts.useGms=false`).
  playServicesUnavailable,

  /// The device cannot monitor regions.
  notSupportedByDevice,

  /// Location services are turned off, or, on Android, Google Location
  /// Accuracy is turned off.
  serviceDisabled,
}

/// A permission that geofencing needs and the app does not have, in
/// `GeofencePermissionException`.
enum GeofencePermission {
  /// Location at all times: iOS "Always", Android
  /// `ACCESS_FINE_LOCATION` plus, on Android 10 and later,
  /// `ACCESS_BACKGROUND_LOCATION`.
  always,

  /// Precise location: the user granted only approximate location (iOS
  /// reduced accuracy, Android `ACCESS_COARSE_LOCATION` only).
  precise,
}

/// What geofencing can do on this device, from
/// `Geofencing.capabilities`.
@immutable
final class GeofencingCapabilities {
  /// Creates capabilities.
  const GeofencingCapabilities({
    required this.unavailableReason,
    required this.maxGeofences,
    required this.systemLimit,
    required this.maxRadius,
    required this.supportsDwell,
    required this.requiresBackgroundPermission,
  });

  /// Why geofences cannot be added, or null when they can.
  ///
  /// Permissions are not part of it: `Geofencing.add` reports a missing
  /// permission.
  final GeofenceUnavailableReason? unavailableReason;

  /// Whether geofences can be added (no [unavailableReason]).
  bool get isAvailable => unavailableReason == null;

  /// How many geofences this package keeps: 1000 on iOS and Android, 0
  /// where geofencing is unavailable.
  final int maxGeofences;

  /// How many regions the system monitors for the app at a time: 20 on iOS,
  /// 100 on Android, also counting those of other packages; 0 where
  /// geofencing is unavailable.
  ///
  /// With more geofences than that, the package has the system monitor the
  /// ones nearest to the device, and swaps them as the device moves (see the
  /// README).
  final int systemLimit;

  /// The largest radius in meters, or null when the system does not say
  /// (Android). iOS: `CLLocationManager.maximumRegionMonitoringDistance`.
  final double? maxRadius;

  /// Whether `Geofence.dwell` is supported: true on Android only.
  final bool supportsDwell;

  /// Whether geofences need location at all times: true on iOS and on
  /// Android 10 and later.
  final bool requiresBackgroundPermission;

  @override
  bool operator ==(Object other) =>
      other is GeofencingCapabilities &&
      other.unavailableReason == unavailableReason &&
      other.maxGeofences == maxGeofences &&
      other.systemLimit == systemLimit &&
      other.maxRadius == maxRadius &&
      other.supportsDwell == supportsDwell &&
      other.requiresBackgroundPermission == requiresBackgroundPermission;

  @override
  int get hashCode => Object.hash(
    unavailableReason,
    maxGeofences,
    systemLimit,
    maxRadius,
    supportsDwell,
    requiresBackgroundPermission,
  );

  @override
  String toString() =>
      'GeofencingCapabilities(unavailable: ${unavailableReason?.name}, '
      'maxGeofences: $maxGeofences, systemLimit: $systemLimit, '
      'maxRadius: $maxRadius, '
      'supportsDwell: $supportsDwell, '
      'requiresBackgroundPermission: $requiresBackgroundPermission)';
}
