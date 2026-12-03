import 'dart:convert';

import '../exceptions.dart';
import '../geofence.dart';

/// Result codes shared by the Swift and Java bridges.
abstract final class NativeCode {
  static const ok = 0;
  static const permissionMissing = 1;
  static const unavailable = 2;
  static const limit = 3;
  static const timeout = 4;
  static const failed = 5;
}

/// How long the bridges wait for the system before answering with
/// [NativeCode.timeout].
const nativeTimeout = Duration(seconds: 10);

/// How long Dart waits for a bridge before giving up itself: a backstop
/// for a bridge that never answers.
const dartTimeout = Duration(seconds: 15);

/// The JSON array of [geofences] that the bridges' `add` takes.
///
/// Each geofence is an object: `id`, `latitude`, `longitude`, `radius`
/// (meters), `enter`, `exit`, `initialTrigger` (booleans), `dwellMillis` (-1
/// for none) and `exitCheck`: null when off, else an object with `margin`
/// (meters), `timeoutMillis` and `reportIfUnknown`.
String encodeGeofences(List<Geofence> geofences) => jsonEncode([
  for (final g in geofences)
    switch (g) {
      CircularGeofence() => {
        'id': g.id,
        'latitude': g.latitude,
        'longitude': g.longitude,
        'radius': g.radius,
        'enter': g.notifyOnEnter,
        'exit': g.notifyOnExit,
        'initialTrigger': g.initialTrigger,
        // Rounded up: a dwell time under a millisecond stays a dwell time.
        'dwellMillis': switch (g.dwell) {
          final dwell? => (dwell.inMicroseconds + 999) ~/ 1000,
          null => -1,
        },
        'exitCheck': g.exitCheck.enabled
            ? {
                'margin': g.exitCheck.margin,
                'timeoutMillis': g.exitCheck.timeout.inMilliseconds,
                'reportIfUnknown': g.exitCheck.reportIfUnknown,
              }
            : null,
      },
    },
]);

/// Decodes a bridge result: a JSON object with `code` ([NativeCode]) and,
/// depending on it, `missing` (`always` or `precise`), `reason` (a
/// [GeofenceUnavailableReason] name), `limit` or `message`. Returns the
/// object for [NativeCode.ok] and throws the [GeofenceException] it
/// reports otherwise.
Map<String, Object?> decodeResult(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw const GeofenceFailedException('The system sent an invalid result.');
  }
  if (decoded is! Map<String, Object?>) {
    throw const GeofenceFailedException('The system sent an invalid result.');
  }
  final message = decoded['message'];
  final text = message is String && message.isNotEmpty ? message : null;
  switch (decoded['code']) {
    case NativeCode.ok:
      return decoded;
    case NativeCode.permissionMissing:
      final missing = decoded['missing'] == 'precise'
          ? GeofencePermission.precise
          : GeofencePermission.always;
      throw GeofencePermissionException(
        missing,
        text ??
            (missing == GeofencePermission.precise
                ? 'Geofencing needs precise location.'
                : 'Geofencing needs location at all times.'),
      );
    case NativeCode.unavailable:
      final reason = _reason(decoded['reason']);
      throw GeofenceUnavailableException(
        reason ?? GeofenceUnavailableReason.notSupportedByDevice,
        text ?? 'Geofencing is unavailable.',
      );
    case NativeCode.limit:
      final limit = decoded['limit'];
      throw GeofenceLimitException(limit is int ? limit : 0);
    case NativeCode.timeout:
      throw GeofenceTimeoutException(nativeTimeout);
    case NativeCode.failed:
      throw GeofenceFailedException(text ?? 'The request failed.');
    default:
      throw GeofenceFailedException(
        'Unexpected result code ${decoded['code']}.',
      );
  }
}

/// The capabilities in a result's `capabilities` object, with the field
/// names of [GeofencingCapabilities] (`unavailableReason` as a name or
/// null).
GeofencingCapabilities decodeCapabilities(Map<String, Object?> result) {
  final c = result['capabilities'];
  if (c is! Map<String, Object?>) {
    throw const GeofenceFailedException('The system sent an invalid result.');
  }
  final max = c['maxGeofences'];
  final system = c['systemLimit'];
  final radius = _number(c['maxRadius']);
  return GeofencingCapabilities(
    unavailableReason: _reason(c['unavailableReason']),
    maxGeofences: max is int && max > 0 ? max : 0,
    systemLimit: system is int && system > 0 ? system : 0,
    maxRadius: radius != null && radius > 0 ? radius : null,
    supportsDwell: c['supportsDwell'] == true,
    requiresBackgroundPermission: c['requiresBackgroundPermission'] == true,
  );
}

/// The geofences in a result's `geofences` array, in the format of
/// [encodeGeofences]. Invalid entries are dropped.
List<Geofence> decodeGeofences(Map<String, Object?> result) {
  final list = result['geofences'];
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (item is Map<String, Object?>) ?_geofence(item),
  ];
}

Geofence? _geofence(Map<String, Object?> v) {
  final id = v['id'];
  final latitude = _number(v['latitude']);
  final longitude = _number(v['longitude']);
  final radius = _number(v['radius']);
  final dwell = v['dwellMillis'];
  if (id is! String || latitude == null || longitude == null) return null;
  if (radius == null) return null;
  try {
    return CircularGeofence(
      id: id,
      latitude: latitude,
      longitude: longitude,
      radius: radius,
      notifyOnEnter: v['enter'] == true,
      notifyOnExit: v['exit'] == true,
      initialTrigger: v['initialTrigger'] == true,
      dwell: dwell is int && dwell > 0 ? Duration(milliseconds: dwell) : null,
      exitCheck: _exitCheck(v['exitCheck']),
    );
  } on ArgumentError {
    return null;
  }
}

/// An event message of a bridge: a JSON object with `seq` (the number to
/// acknowledge it with), `id`, `transition` (`enter`, `exit` or `dwell`),
/// `timestamp` (milliseconds since 1970) and an optional `location`
/// (`latitude`, `longitude`, `accuracy`, `timestamp`).
///
/// Returns null for a message that is not valid; its `seq`, when readable,
/// is still returned so that it can be acknowledged.
({int? seq, GeofenceEvent? event}) decodeEvent(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return (seq: null, event: null);
  }
  if (decoded is! Map<String, Object?>) return (seq: null, event: null);
  final seq = decoded['seq'];
  final id = decoded['id'];
  final transition = switch (decoded['transition']) {
    'enter' => GeofenceTransition.enter,
    'exit' => GeofenceTransition.exit,
    'dwell' => GeofenceTransition.dwell,
    _ => null,
  };
  final time = _time(decoded['timestamp']);
  final seqValue = seq is int ? seq : null;
  if (id is! String || transition == null || time == null) {
    return (seq: seqValue, event: null);
  }
  return (
    seq: seqValue,
    event: GeofenceEvent(
      id: id,
      transition: transition,
      timestamp: time,
      location: _location(decoded['location']),
    ),
  );
}

ExitCheck _exitCheck(Object? value) {
  if (value is! Map<String, Object?>) return ExitCheck.off;
  final margin = _number(value['margin']) ?? 0;
  final timeout = value['timeoutMillis'];
  return ExitCheck(
    margin: margin.clamp(0, ExitCheck.maxMargin).toDouble(),
    timeout: timeout is int
        ? Duration(
            milliseconds: timeout.clamp(
              ExitCheck.minTimeout.inMilliseconds,
              ExitCheck.maxTimeout.inMilliseconds,
            ),
          )
        : const Duration(seconds: 20),
    reportIfUnknown: value['reportIfUnknown'] != false,
  );
}

GeofenceLocation? _location(Object? value) {
  if (value is! Map<String, Object?>) return null;
  final latitude = _number(value['latitude']);
  final longitude = _number(value['longitude']);
  final time = _time(value['timestamp']);
  if (latitude == null || longitude == null || time == null) return null;
  if (latitude.abs() > 90 || longitude.abs() > 180) return null;
  final accuracy = _number(value['accuracy']);
  return GeofenceLocation(
    latitude: latitude,
    longitude: longitude,
    horizontalAccuracy: accuracy != null && accuracy >= 0 ? accuracy : null,
    timestamp: time,
  );
}

GeofenceUnavailableReason? _reason(Object? name) => switch (name) {
  'unsupportedPlatform' => GeofenceUnavailableReason.unsupportedPlatform,
  'playServicesUnavailable' =>
    GeofenceUnavailableReason.playServicesUnavailable,
  'notSupportedByDevice' => GeofenceUnavailableReason.notSupportedByDevice,
  'serviceDisabled' => GeofenceUnavailableReason.serviceDisabled,
  _ => null,
};

DateTime? _time(Object? value) {
  final ms = _number(value);
  if (ms == null || ms.abs() > 8.64e15) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms.round(), isUtc: true);
}

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;
