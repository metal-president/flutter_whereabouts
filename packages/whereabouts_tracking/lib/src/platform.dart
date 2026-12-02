import 'package:whereabouts/whereabouts.dart';

import 'exceptions.dart';
import 'platform_stub.dart' if (dart.library.ffi) 'native/native_platform.dart';
import 'settings.dart';

/// Reports that the platform ended a session on its own: [error] is null
/// when it ended as asked by the settings (Android:
/// [AndroidTrackingSettings.stopOnTaskRemoved]), else why it failed: a
/// [TrackingException] or a `WhereaboutsException`.
typedef SessionEndCallback = void Function(Object? error);

/// What keeps the app running in the background for one watch: the
/// Android foreground service, the iOS background location updates.
abstract interface class TrackingSession {
  /// Applies new position settings (iOS pauses with the watch).
  Future<void> update(WatchSettings settings);

  /// Shows [notification] instead (Android).
  Future<void> updateNotification(ForegroundNotification notification);

  /// Called for every event of the watch, before it goes to the stream.
  void onEvent(LocationEvent event);

  /// Ends the session. Called once; no callback follows.
  Future<void> stop();
}

/// What starts the sessions of tracking watches. Internal: apps use
/// `Tracking`, tests use `FakeTracking`; whereabouts_tracking_always brings
/// its own.
///
/// Rules for implementations:
/// - Every returned future completes.
/// - Errors are [TrackingException]s or `WhereaboutsException`s.
/// - The arguments are already checked.
/// - [start] answers in a few seconds; the watch stops waiting after
///   `Tracking.startTimeout`.
abstract class TrackingPlatform {
  /// Allows subclasses.
  const TrackingPlatform();

  /// Starts keeping the app running in the background. [onEnd] reports that
  /// the platform ended the session on its own after it started, after
  /// which no callback follows and [TrackingSession.stop] need not be
  /// called.
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  });
}

/// The platform for platforms without background tracking.
final class UnavailablePlatform extends TrackingPlatform {
  /// Creates the platform.
  const UnavailablePlatform();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) => Future.error(
    const TrackingUnavailableException(
      TrackingUnavailableReason.unsupportedPlatform,
      'Background tracking is not implemented on this platform.',
    ),
  );
}

/// Picks the platform implementation.
abstract final class TrackingRegistry {
  static TrackingPlatform? _override;

  /// The installed test platform, else the native one.
  static TrackingPlatform get platform => _override ?? _native;

  static final TrackingPlatform _native = createPlatform();

  /// Sends every call to [platform] until [reset]. For tests; use
  /// `TrackingTesting.install` from `package:whereabouts_tracking/testing.dart`.
  static void install(TrackingPlatform platform) => _override = platform;

  /// Goes back to the native implementation.
  static void reset() => _override = null;
}
