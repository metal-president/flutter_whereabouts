import 'package:meta/meta.dart';

import 'settings.dart';

/// An error of whereabouts_tracking (and whereabouts_tracking_always) that
/// ends a tracking watch. Errors about location itself, such as a missing
/// location permission, are `WhereaboutsException`s of
/// `package:whereabouts`. Switch over the subclasses:
///
/// ```dart
/// void onError(Object error) {
///   switch (error) {
///     case TrackingPermissionException(:final missing): // ask for missing
///     case TrackingUnavailableException(:final reason): // see reason
///     case TrackingTimeoutException(): // try again
///     case TrackingFailedException(:final message): // report message
///   }
/// }
/// ```
@immutable
sealed class TrackingException implements Exception {
  const TrackingException(this.message);

  /// A description for developers. Not meant for users.
  final String message;
}

/// A permission that tracking needs and the app does not have, in
/// [TrackingPermissionException].
enum TrackingPermission {
  /// Location at all times, for whereabouts_tracking_always: iOS "Always",
  /// Android `ACCESS_BACKGROUND_LOCATION` on Android 10 and later.
  always,
}

/// The app lacks a permission that the watch needs. The packages never ask
/// for permissions: ask for [missing], then start again.
final class TrackingPermissionException extends TrackingException {
  /// Creates the exception.
  const TrackingPermissionException(this.missing, super.message);

  /// What is missing.
  final TrackingPermission missing;

  @override
  bool operator ==(Object other) =>
      other is TrackingPermissionException &&
      other.missing == missing &&
      other.message == message;

  @override
  int get hashCode => Object.hash(missing, message);

  @override
  String toString() => 'TrackingPermissionException(${missing.name}): $message';
}

/// Why a tracking watch cannot run, in [TrackingUnavailableException].
enum TrackingUnavailableReason {
  /// The platform has no background tracking (the web, desktop).
  unsupportedPlatform,

  /// iOS: the app's `Info.plist` has no `location` entry in
  /// `UIBackgroundModes`. Add the "Location updates" background mode in
  /// Xcode.
  backgroundModeMissing,

  /// The watch was started while the app was not in the foreground. Android
  /// lets an app start a location foreground service only while the user
  /// sees the app, and iOS would not keep the app running.
  notInForeground,

  /// Android: [ForegroundNotification.existing] names a notification that
  /// the app does not show.
  notificationNotFound,

  /// whereabouts_tracking_always: no handler is set; call
  /// `TrackingAlways.setBackgroundHandler` first.
  handlerMissing,
}

/// A tracking watch cannot run here, for the given [reason].
final class TrackingUnavailableException extends TrackingException {
  /// Creates the exception.
  const TrackingUnavailableException(this.reason, super.message);

  /// Why the watch cannot run.
  final TrackingUnavailableReason reason;

  @override
  bool operator ==(Object other) =>
      other is TrackingUnavailableException &&
      other.reason == reason &&
      other.message == message;

  @override
  int get hashCode => Object.hash(reason, message);

  @override
  String toString() => 'TrackingUnavailableException(${reason.name}): $message';
}

/// The system did not answer the start of a tracking watch within
/// [timeout].
final class TrackingTimeoutException extends TrackingException {
  /// Creates the exception.
  TrackingTimeoutException(this.timeout)
    : super('No answer from the system within ${timeout.inMilliseconds} ms.');

  /// The time limit that passed.
  final Duration timeout;

  @override
  bool operator ==(Object other) =>
      other is TrackingTimeoutException && other.timeout == timeout;

  @override
  int get hashCode => Object.hash(TrackingTimeoutException, timeout);

  @override
  String toString() => 'TrackingTimeoutException: $message';
}

/// The foreground service could not start, or the system stopped what kept
/// the app running; see [message].
final class TrackingFailedException extends TrackingException {
  /// Creates the exception.
  const TrackingFailedException(super.message);

  @override
  bool operator ==(Object other) =>
      other is TrackingFailedException && other.message == message;

  @override
  int get hashCode => Object.hash(TrackingFailedException, message);

  @override
  String toString() => 'TrackingFailedException: $message';
}
