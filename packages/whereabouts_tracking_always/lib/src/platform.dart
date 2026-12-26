import 'dart:async';

import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

import 'end.dart';
import 'handler_feed.dart';
import 'platform_stub.dart' if (dart.library.ffi) 'native/native_platform.dart';
import 'settings.dart';

/// A function that handles the events of the watches of `TrackingAlways`
/// (see [HandlerScope]), also after the app has ended: a top-level or static
/// function marked `@pragma('vm:entry-point')`, so that it can also run in a
/// background isolate. See `TrackingAlways.setBackgroundHandler`.
typedef TrackingHandler = FutureOr<void> Function(LocationEvent event);

/// What a platform implements. Internal: apps use `TrackingAlways`, tests
/// use `FakeTrackingAlways`.
///
/// Rules for implementations:
/// - Every returned future completes.
/// - Errors are `TrackingException`s or `WhereaboutsException`s.
/// - [start] answers in a few seconds; the watch stops waiting after
///   `Tracking.startTimeout`.
/// - The arguments are already checked.
abstract class TrackingAlwaysPlatform {
  /// Allows subclasses.
  const TrackingAlwaysPlatform();

  /// Starts keeping the app running in the background, and tracking after
  /// the app has ended. [onEnd] reports that the platform ended the session
  /// on its own after it started, after which no callback follows and
  /// [TrackingSession.stop] need not be called.
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  });

  /// Stores [handler] (null to clear) for the events of the watches, also
  /// those that come while no app isolate runs the watch.
  Future<void> setBackgroundHandler(TrackingHandler? handler);

  /// Queues [event] of a watch that runs in this isolate for this isolate's
  /// handler, else the stored one: one call at a time, in order. Completes
  /// when the handler has, at most after the handler timeout; errors of the
  /// handler are reported, not thrown.
  Future<void> handle(LocationEvent event);

  /// Ends every watch and the tracking that goes on after the app has ended.
  Future<void> stop();

  /// Whether a watch, or tracking after the app has ended, runs.
  Future<bool> isRunning();

  /// How the tracking of the last watch ended, or null.
  Future<TrackingEnd?> lastEnd();
}

/// The platform for platforms without background tracking.
final class UnavailablePlatform extends TrackingAlwaysPlatform {
  /// Creates the platform.
  const UnavailablePlatform();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) => Future.error(
    const TrackingUnavailableException(
      TrackingUnavailableReason.unsupportedPlatform,
      'Background tracking is not implemented on this platform.',
    ),
  );

  @override
  Future<void> setBackgroundHandler(TrackingHandler? handler) async {}

  @override
  Future<void> handle(LocationEvent event) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<bool> isRunning() async => false;

  @override
  Future<TrackingEnd?> lastEnd() async => null;
}

/// Picks the platform implementation.
abstract final class TrackingAlwaysRegistry {
  static TrackingAlwaysPlatform? _override;

  /// The installed test platform, else the native one.
  static TrackingAlwaysPlatform get platform => _override ?? _native;

  static final TrackingAlwaysPlatform _native = createPlatform();

  /// Sends every call to [platform] until [reset]. For tests; use
  /// `TrackingAlwaysTesting.install` from
  /// `package:whereabouts_tracking_always/testing.dart`.
  static void install(TrackingAlwaysPlatform platform) => _override = platform;

  /// Goes back to the native implementation.
  static void reset() => _override = null;
}

/// Starts the sessions of the watches of `TrackingAlways` on the current
/// [TrackingAlwaysRegistry.platform], and sends their events to the handler
/// with [HandlerScope.allEvents] (see [HandlerFeed]).
final class AlwaysTrackingPlatform extends TrackingPlatform {
  /// Creates the adapter for watches with [always].
  const AlwaysTrackingPlatform(this.always);

  /// The settings of the watch.
  final AlwaysSettings always;

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) async {
    final platform = TrackingAlwaysRegistry.platform;
    FeedMember? member;
    var ended = false;
    final session = await platform.start(
      settings,
      tracking,
      always,
      onEnd: (error) {
        ended = true;
        member?.end();
        onEnd(error);
      },
    );
    // Only a session that has started takes part.
    if (!ended && always.handlerScope == HandlerScope.allEvents) {
      member = HandlerFeed.of(platform).add();
    }
    return _AlwaysSession(session, member);
  }
}

final class _AlwaysSession implements TrackingSession {
  _AlwaysSession(this._session, this._member);

  final TrackingSession _session;

  /// Where the events go, or null when only those after the app has ended
  /// go to the handler.
  final FeedMember? _member;

  @override
  Future<void> update(WatchSettings settings) => _session.update(settings);

  @override
  Future<void> updateNotification(ForegroundNotification notification) =>
      _session.updateNotification(notification);

  @override
  void onEvent(LocationEvent event) {
    _session.onEvent(event);
    _member?.onEvent(event);
  }

  @override
  Future<void> stop() {
    _member?.end();
    return _session.stop();
  }
}
