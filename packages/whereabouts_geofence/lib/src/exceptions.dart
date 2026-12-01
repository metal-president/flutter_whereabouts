import 'package:meta/meta.dart';

import 'geofence.dart';

/// An error of the whereabouts_geofence API. Switch over the subclasses:
///
/// ```dart
/// try {
///   await Geofencing.add(
///     Geofence.circle(id: 'home', latitude: 35.68, longitude: 139.76, radius: 150),
///   );
/// } on GeofenceException catch (e) {
///   switch (e) {
///     case GeofencePermissionException(): // ask for e.missing
///     case GeofenceUnavailableException(): // hide the feature
///     case GeofenceLimitException(): // remove other geofences first
///     case GeofenceUnsupportedException(): // e.g. dwell on iOS
///     case GeofenceTimeoutException(): // try again
///     case GeofenceFailedException(): // report e.message
///   }
/// }
/// ```
@immutable
sealed class GeofenceException implements Exception {
  const GeofenceException(this.message);

  /// A description for developers. Not meant for users.
  final String message;
}

/// The app lacks a permission that geofencing needs. This package never
/// asks for permissions: ask for [missing], then try again.
final class GeofencePermissionException extends GeofenceException {
  /// Creates the exception.
  const GeofencePermissionException(this.missing, super.message);

  /// What is missing.
  final GeofencePermission missing;

  @override
  String toString() => 'GeofencePermissionException(${missing.name}): $message';
}

/// Geofencing cannot be used here, for the given [reason].
final class GeofenceUnavailableException extends GeofenceException {
  /// Creates the exception.
  const GeofenceUnavailableException(this.reason, super.message);

  /// Why geofencing is unavailable.
  final GeofenceUnavailableReason reason;

  @override
  String toString() => 'GeofenceUnavailableException(${reason.name}): $message';
}

/// Adding the geofences would go over the limit of [limit] geofences
/// (`GeofencingCapabilities.maxGeofences`), or the system has no room left
/// for them because other packages of the app use its regions. Nothing was
/// added.
final class GeofenceLimitException extends GeofenceException {
  /// Creates the exception.
  const GeofenceLimitException(this.limit)
    : super('At most $limit geofences can be registered.');

  /// The limit that was reached.
  final int limit;

  @override
  String toString() => 'GeofenceLimitException: $message';
}

/// The geofence asks for something this platform cannot do, such as a
/// dwell time on iOS. Nothing was added.
final class GeofenceUnsupportedException extends GeofenceException {
  /// Creates the exception.
  const GeofenceUnsupportedException(super.message);

  @override
  String toString() => 'GeofenceUnsupportedException: $message';
}

/// The system did not answer within [timeout]. The request may still take
/// effect; `Geofencing.registered` tells what is registered.
final class GeofenceTimeoutException extends GeofenceException {
  /// Creates the exception.
  GeofenceTimeoutException(this.timeout)
    : super('No answer from the system within ${timeout.inMilliseconds} ms.');

  /// The time limit that passed.
  final Duration timeout;

  @override
  String toString() => 'GeofenceTimeoutException: $message';
}

/// The system refused the request for another reason; see [message].
final class GeofenceFailedException extends GeofenceException {
  /// Creates the exception.
  const GeofenceFailedException(super.message);

  @override
  String toString() => 'GeofenceFailedException: $message';
}
