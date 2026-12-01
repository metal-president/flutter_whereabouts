import 'package:meta/meta.dart';

/// Why geocoding is unavailable, in [GeocodingUnavailableException].
enum GeocodingUnavailableReason {
  /// The platform has no geocoder of its own (the web, desktop) and no
  /// `Geocoding.provider` is set.
  unsupportedPlatform,

  /// Android: the device has no geocoder (`Geocoder.isPresent()` is false).
  noGeocoder,
}

/// An error of the whereabouts_geocoding API. Switch over the subclasses:
///
/// ```dart
/// try {
///   await Geocoding.forward('1-9-1 Marunouchi, Chiyoda, Tokyo');
/// } on GeocodingException catch (e) {
///   switch (e) {
///     case GeocodingUnavailableException(): // hide the feature
///     case GeocodingNetworkException(): // ask to check the connection
///     case GeocodingRateLimitException(): // try again later
///     case GeocodingTimeoutException(): // try again
///     case GeocodingFailedException(): // report e.message
///   }
/// }
/// ```
///
/// No result is not an error: the call returns an empty list.
@immutable
sealed class GeocodingException implements Exception {
  const GeocodingException(this.message);

  /// A description for developers. Not meant for users.
  final String message;
}

/// Geocoding cannot be used here, for the given [reason].
final class GeocodingUnavailableException extends GeocodingException {
  /// Creates the exception.
  const GeocodingUnavailableException(this.reason, super.message);

  /// Why geocoding is unavailable.
  final GeocodingUnavailableReason reason;

  @override
  String toString() =>
      'GeocodingUnavailableException(${reason.name}): $message';
}

/// The geocoding service could not be reached: the device is offline or
/// the connection failed.
final class GeocodingNetworkException extends GeocodingException {
  /// Creates the exception.
  const GeocodingNetworkException([
    super.message = 'The geocoding service could not be reached.',
  ]);

  @override
  String toString() => 'GeocodingNetworkException: $message';
}

/// The app sent too many requests in a short time, and the geocoding
/// service refused this one. Wait before trying again.
///
/// Apple limits the requests of each app; see the README.
final class GeocodingRateLimitException extends GeocodingException {
  /// Creates the exception.
  const GeocodingRateLimitException([
    super.message = 'Too many geocoding requests; try again later.',
  ]);

  @override
  String toString() => 'GeocodingRateLimitException: $message';
}

/// No answer came within [timeout].
final class GeocodingTimeoutException extends GeocodingException {
  /// Creates the exception.
  GeocodingTimeoutException(this.timeout)
    : super('No geocoding result within ${timeout.inMilliseconds} ms.');

  /// The time limit that passed.
  final Duration timeout;

  @override
  String toString() => 'GeocodingTimeoutException: $message';
}

/// The geocoder failed for another reason; see [message].
///
/// On Android every geocoder failure is reported this way: `Geocoder` does
/// not tell a network error from other errors.
final class GeocodingFailedException extends GeocodingException {
  /// Creates the exception.
  const GeocodingFailedException(super.message);

  @override
  String toString() => 'GeocodingFailedException: $message';
}
