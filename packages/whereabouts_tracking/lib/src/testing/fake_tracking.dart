import 'dart:async';

import 'package:whereabouts/whereabouts.dart';

import '../platform.dart';
import '../settings.dart';

/// Installs a [FakeTracking].
abstract final class TrackingTesting {
  /// Sends every `Tracking` call to [fake] until [reset]. Call it in `setUp`.
  static void install(FakeTracking fake) => TrackingRegistry.install(fake);

  /// Goes back to the platform. Call it in `tearDown`.
  static void reset() => TrackingRegistry.reset();
}

/// A fake of what keeps the app running in the background, for app tests:
/// it records the sessions that tracking watches start, and can fail or end
/// them as the system would. Nothing reaches the OS.
///
/// The positions of a tracking watch come from `Whereabouts.watch`; install
/// a `FakeWhereabouts` of `package:whereabouts/testing.dart` too, and send
/// positions with it.
///
/// ```dart
/// late FakeTracking tracking;
/// late FakeWhereabouts location;
/// setUp(() {
///   TrackingTesting.install(tracking = FakeTracking());
///   WhereaboutsTesting.install(location = FakeWhereabouts());
/// });
/// tearDown(() {
///   TrackingTesting.reset();
///   WhereaboutsTesting.reset();
/// });
///
/// test('shows the notification while recording', () async {
///   final subscription = Tracking.watch().events.listen((_) {});
///   await pumpEventQueue();
///   expect(tracking.activeSessions, hasLength(1));
///   await subscription.cancel();
///   expect(tracking.activeSessions, isEmpty);
/// });
/// ```
class FakeTracking extends TrackingPlatform {
  /// Creates a fake without sessions.
  FakeTracking();

  final _sessions = <FakeTrackingSession>[];
  Object? _startError;

  /// Makes the next session start fail with [error] (once), such as a
  /// `TrackingUnavailableException` of
  /// `TrackingUnavailableReason.notInForeground`; null clears it.
  void setStartError(Object? error) => _startError = error;

  /// Every session started so far, oldest first.
  List<FakeTrackingSession> get sessions => List.unmodifiable(_sessions);

  /// The sessions that are running.
  List<FakeTrackingSession> get activeSessions =>
      List.unmodifiable(_sessions.where((s) => !s.isEnded));

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) async {
    final error = _startError;
    if (error != null) {
      _startError = null;
      throw error;
    }
    final session = FakeTrackingSession(settings, tracking, onEnd);
    _sessions.add(session);
    return session;
  }

  /// Ends every running session as the platform would; see
  /// [FakeTrackingSession.end].
  void endAll([Object? error]) {
    for (final session in activeSessions) {
      session.end(error);
    }
  }
}

/// A session of [FakeTracking]: one running tracking watch.
class FakeTrackingSession implements TrackingSession {
  /// Creates a session; [FakeTracking.start] does.
  FakeTrackingSession(this._settings, this._tracking, this._onEnd);

  WatchSettings _settings;
  TrackingSettings _tracking;
  final SessionEndCallback _onEnd;
  bool _stopped = false;
  bool _endedByPlatform = false;

  /// The position settings, as last applied.
  WatchSettings get settings => _settings;

  /// The tracking settings, with the notification as last applied.
  TrackingSettings get tracking => _tracking;

  /// The notification shown on Android.
  ForegroundNotification get notification => _tracking.android.notification;

  /// Whether the watch stopped the session.
  bool get isStopped => _stopped;

  /// Whether the session has ended (stopped, or ended with [end]).
  bool get isEnded => _stopped || _endedByPlatform;

  /// Ends the session as the platform would: [error] null ends the watch
  /// without an error (as when the user removes the app from the recent
  /// apps screen on Android), otherwise the watch ends with [error]. Does
  /// nothing once the session has ended.
  void end([Object? error]) {
    if (isEnded) return;
    _endedByPlatform = true;
    _onEnd(error);
  }

  @override
  Future<void> update(WatchSettings settings) async {
    if (!isEnded) _settings = settings;
  }

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {
    if (isEnded) return;
    _tracking = _tracking.copyWith(
      android: _tracking.android.copyWith(notification: notification),
    );
  }

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> stop() async {
    _stopped = true;
  }
}
