import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/testing.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

import '../end.dart';
import '../platform.dart';
import '../settings.dart';

/// Installs a [FakeTrackingAlways].
abstract final class TrackingAlwaysTesting {
  /// Sends every `TrackingAlways` call to [fake] until [reset]. Call it in
  /// `setUp`.
  static void install(FakeTrackingAlways fake) =>
      TrackingAlwaysRegistry.install(fake);

  /// Goes back to the platform. Call it in `tearDown`.
  static void reset() => TrackingAlwaysRegistry.reset();
}

/// A fake of what keeps the app running in the background and after it has
/// ended, for app tests: it records the sessions that the watches of
/// `TrackingAlways` start, can fail or end them as the system would, and
/// sends events to the handler. Nothing reaches the OS.
///
/// The positions of a watch come from `Whereabouts.watch`; install a
/// `FakeWhereabouts` of `package:whereabouts/testing.dart` too, and send
/// positions with it. Send what comes after the app has ended with [emit].
///
/// ```dart
/// late FakeTrackingAlways tracking;
/// late FakeWhereabouts location;
/// setUp(() {
///   TrackingAlwaysTesting.install(tracking = FakeTrackingAlways());
///   WhereaboutsTesting.install(location = FakeWhereabouts());
/// });
/// tearDown(() {
///   TrackingAlwaysTesting.reset();
///   WhereaboutsTesting.reset();
/// });
///
/// test('stores the positions that come after the app has ended', () async {
///   await TrackingAlways.setBackgroundHandler(onLocation);
///   await tracking.emit(PositionUpdate(position));
///   expect(await loadStoredPositions(), [position]);
/// });
/// ```
class FakeTrackingAlways extends TrackingAlwaysPlatform {
  /// Creates a fake without sessions.
  FakeTrackingAlways();

  final _sessions = <FakeTrackingAlwaysSession>[];

  Object? _startError;

  /// Makes the next session start fail with [error] (once), such as a
  /// `TrackingPermissionException` of `TrackingPermission.always`; null
  /// clears it.
  void setStartError(Object? error) => _startError = error;

  /// Every session started so far, oldest first.
  List<FakeTrackingAlwaysSession> get sessions => List.unmodifiable(_sessions);

  /// The sessions that are running.
  List<FakeTrackingAlwaysSession> get activeSessions =>
      List.unmodifiable(_sessions.where((s) => !s.isEnded));

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) async {
    final error = _startError;
    if (error != null) {
      _startError = null;
      throw error;
    }
    if (_handler == null) {
      // As on the devices.
      throw const TrackingUnavailableException(
        TrackingUnavailableReason.handlerMissing,
        'TrackingAlways needs a handler: call '
        'TrackingAlways.setBackgroundHandler first.',
      );
    }
    final session = FakeTrackingAlwaysSession._(
      settings,
      tracking,
      always,
      onEnd,
    );
    _sessions.add(session);
    return session;
  }

  TrackingHandler? _handler;

  /// The handler set with `TrackingAlways.setBackgroundHandler`.
  TrackingHandler? get handler => _handler;

  /// Whether tracking goes on after the app has ended, as
  /// `TrackingAlways.isRunning` reports it besides the running sessions.
  /// `TrackingAlways.stop` sets it to false.
  bool resumed = false;

  @override
  Future<void> setBackgroundHandler(TrackingHandler? handler) async {
    _handler = handler;
  }

  /// The events sent to the handler (by [emit], and of the watches with
  /// `HandlerScope.allEvents`: with several, those of one at a time, as on
  /// the devices), in order.
  List<LocationEvent> get handled => List.unmodifiable(_handled);
  final _handled = <LocationEvent>[];

  /// Sends [event] to the handler, as the platform does after the app has
  /// ended, and waits for it. Does nothing but record it without a handler.
  /// The event is sent as it is: the `WatchSettings.filter` that the
  /// platform applies to those positions is not applied here. A handler that
  /// fails is reported and not called again, also for a watch with
  /// `PendingBuffer.storage`: send the event again to test that.
  Future<void> emit(LocationEvent event) => handle(event);

  @override
  Future<void> handle(LocationEvent event) async {
    _handled.add(event);
    try {
      await _handler?.call(event);
    } catch (error, stack) {
      // Reported, not thrown, as on the devices.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'whereabouts_tracking_always',
        ),
      );
    }
  }

  @override
  Future<void> stop() async {
    resumed = false;
    endAll();
  }

  @override
  Future<bool> isRunning() async => resumed || activeSessions.isNotEmpty;

  /// What `TrackingAlways.lastEnd` returns. Null by default.
  TrackingEnd? lastEndValue;

  @override
  Future<TrackingEnd?> lastEnd() async => lastEndValue;

  /// Ends every running session as the platform would; see
  /// [FakeTrackingSession.end].
  void endAll([Object? error]) {
    for (final session in activeSessions) {
      session.end(error);
    }
  }
}

/// A session of [FakeTrackingAlways]: one running watch.
final class FakeTrackingAlwaysSession extends FakeTrackingSession {
  FakeTrackingAlwaysSession._(
    WatchSettings settings,
    TrackingSettings tracking,
    this.always,
    SessionEndCallback onEnd,
  ) : super(settings, tracking, onEnd);

  /// How the handler gets the events.
  final AlwaysSettings always;
}
