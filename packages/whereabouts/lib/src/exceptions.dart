import 'package:meta/meta.dart';

/// Why location is unavailable, in [UnavailableException].
enum UnavailableReason {
  /// The platform has no implementation (for example the web or desktop),
  /// or it is not implemented yet.
  unsupportedPlatform,

  /// Google Play services is missing, outdated, disabled or disconnected.
  playServicesUnavailable,

  /// The device has no location provider that can serve the request.
  noProvider,

  /// Any other reason; see [WhereaboutsException.message].
  other,
}

/// An error of the whereabouts API. Switch over the subclasses:
///
/// ```dart
/// try {
///   await Whereabouts.current();
/// } on WhereaboutsException catch (e) {
///   switch (e) {
///     case PermissionMissingException(): // ask for permission
///     case ServiceDisabledException(): // ask to turn location on
///     case LocationTimeoutException(): // try again later
///     case UnavailableException(:final reason): // report reason
///   }
/// }
/// ```
@immutable
sealed class WhereaboutsException implements Exception {
  const WhereaboutsException(this.message);

  /// A description for developers. Not meant for users.
  final String message;
}

/// The app has no location permission.
final class PermissionMissingException extends WhereaboutsException {
  /// Creates the exception.
  const PermissionMissingException([
    super.message = 'Location permission is not granted.',
  ]);

  @override
  String toString() => 'PermissionMissingException: $message';
}

/// Location services are turned off on the device.
final class ServiceDisabledException extends WhereaboutsException {
  /// Creates the exception.
  const ServiceDisabledException([
    super.message = 'Location services are disabled.',
  ]);

  @override
  String toString() => 'ServiceDisabledException: $message';
}

/// No position was determined within [timeout].
///
/// Named so that it does not clash with `TimeoutException` of `dart:async`.
final class LocationTimeoutException extends WhereaboutsException {
  /// Creates the exception.
  LocationTimeoutException(this.timeout)
    : super('No position within ${timeout.inMilliseconds} ms.');

  /// The time limit that passed.
  final Duration timeout;

  @override
  String toString() => 'LocationTimeoutException: $message';
}

/// Location cannot be used right now, for the given [reason].
final class UnavailableException extends WhereaboutsException {
  /// Creates the exception.
  const UnavailableException(this.reason, super.message);

  /// Why location is unavailable.
  final UnavailableReason reason;

  @override
  String toString() => 'UnavailableException(${reason.name}): $message';
}
