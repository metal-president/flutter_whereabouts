import 'dart:async';

import 'package:whereabouts/whereabouts.dart';

import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

/// Codes the Swift and Java bridges send for a session.
abstract final class NativeCode {
  /// The session started.
  static const started = 0;

  /// No location permission.
  static const permissionMissing = 1;

  /// iOS: `Info.plist` has no `NSLocationWhenInUseUsageDescription`.
  static const missingUsageDescription = 2;

  /// iOS: `Info.plist` has no `location` background mode.
  static const backgroundModeMissing = 3;

  /// The app is not in the foreground.
  static const notInForeground = 4;

  /// Android: the existing notification is not shown.
  static const notificationNotFound = 5;

  /// The foreground service failed; a message may follow.
  static const serviceFailed = 6;

  /// Location at all times is missing.
  static const backgroundPermissionMissing = 7;

  /// No handler is set.
  static const handlerMissing = 8;

  /// Android: ended because the task was removed.
  static const taskRemoved = 10;

  /// The system stopped the session.
  static const stoppedBySystem = 11;

  /// Ended by `TrackingAlways.stop`.
  static const stopped = 12;
}

/// The error for [code], or null for [NativeCode.started],
/// [NativeCode.taskRemoved] and [NativeCode.stopped].
Object? errorOf(int code, String? message) => switch (code) {
  NativeCode.started || NativeCode.taskRemoved || NativeCode.stopped => null,
  NativeCode.permissionMissing => const PermissionMissingException(),
  NativeCode.missingUsageDescription => const PermissionMissingException(
    'Add NSLocationWhenInUseUsageDescription to ios/Runner/Info.plist '
    'with a sentence that tells the user why the app needs location.',
  ),
  NativeCode.backgroundModeMissing => const TrackingUnavailableException(
    TrackingUnavailableReason.backgroundModeMissing,
    'Add the "Location updates" background mode (UIBackgroundModes: '
    'location) to ios/Runner/Info.plist.',
  ),
  NativeCode.notInForeground => const TrackingUnavailableException(
    TrackingUnavailableReason.notInForeground,
    'Start tracking while the app is in the foreground.',
  ),
  NativeCode.notificationNotFound => const TrackingUnavailableException(
    TrackingUnavailableReason.notificationNotFound,
    'The app shows no notification with the id of '
    'ForegroundNotification.existing (posted without a tag).',
  ),
  NativeCode.backgroundPermissionMissing => const TrackingPermissionException(
    TrackingPermission.always,
    'TrackingAlways needs location at all times: "always" on iOS, '
    'ACCESS_BACKGROUND_LOCATION on Android 10 and later.',
  ),
  NativeCode.handlerMissing => const TrackingUnavailableException(
    TrackingUnavailableReason.handlerMissing,
    'TrackingAlways needs a handler: call '
    'TrackingAlways.setBackgroundHandler first.',
  ),
  NativeCode.serviceFailed => TrackingFailedException(
    message ?? 'The foreground service failed.',
  ),
  NativeCode.stoppedBySystem => const TrackingFailedException(
    'The system stopped background tracking.',
  ),
  _ => TrackingFailedException('Unexpected code $code.'),
};

/// Follows the codes of one native session: the first one completes
/// [started] (with the session or an error), the later ones end the session
/// through `onEnd`.
final class NativeSessionState {
  /// Creates the state; [close] releases the native resources (port,
  /// listener) once nothing more is expected.
  NativeSessionState({
    required this._session,
    required this.onEnd,
    required this.close,
  });

  final TrackingSession Function() _session;

  /// Reports an end after the start.
  final SessionEndCallback onEnd;

  /// Releases the native resources.
  final void Function() close;

  final _started = Completer<TrackingSession>();
  bool _ended = false;

  /// Completes with the session once it has started.
  Future<TrackingSession> get started => _started.future;

  /// Whether the session has ended (failed, stopped or ended by the
  /// platform).
  bool get isEnded => _ended;

  /// Handles a code of the bridge.
  void receive(int code, String? message) {
    if (_ended) return;
    final error = errorOf(code, message);
    if (!_started.isCompleted) {
      if (code == NativeCode.started) {
        _started.complete(_session());
        return;
      }
      _end();
      if (error == null) {
        // Ended without an error before it started, as by
        // TrackingAlways.stop: the watch closes without an error.
        _started.complete(_session());
        onEnd(null);
        return;
      }
      _started.completeError(error);
      return;
    }
    if (code == NativeCode.started) return;
    _end();
    onEnd(error);
  }

  /// Ends the session without a callback; returns whether it was running.
  bool stop() {
    if (_ended) return false;
    _end();
    return true;
  }

  void _end() {
    _ended = true;
    close();
  }
}
