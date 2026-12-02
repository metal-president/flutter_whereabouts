import 'dart:async';

import 'package:whereabouts/whereabouts.dart';

import 'exceptions.dart';
import 'platform.dart';
import 'settings.dart';

/// Position updates that go on while the app is in the background, on iOS
/// and Android, with "while using the app" permission.
///
/// The positions come from `Whereabouts.watch` of `package:whereabouts`,
/// with the same settings and events. This package keeps the app running
/// while it is in the background: a foreground service with a notification
/// on Android, background location updates on iOS. For tracking that goes
/// on after the app has ended, see `whereabouts_tracking_always`.
abstract final class Tracking {
  /// How long a watch waits for the system to start keeping the app running:
  /// 10 seconds. After that, it ends with a [TrackingTimeoutException].
  static const startTimeout = Duration(seconds: 10);

  /// Creates a tracking watch with [settings] (the position settings) and
  /// [tracking] (how it runs in the background). Updates start when
  /// [TrackingWatch.events] is listened to, which must happen while the app
  /// is in the foreground, and stop when the subscription is cancelled.
  ///
  /// Throws an [ArgumentError] if a setting is out of range.
  static TrackingWatch watch([
    WatchSettings settings = const WatchSettings(),
    TrackingSettings tracking = const TrackingSettings(),
  ]) => createTrackingWatch(settings, tracking, TrackingRegistry.platform);
}

/// Creates a watch whose sessions [platform] starts. Exported by
/// `internal.dart` for whereabouts_tracking_always; apps use
/// [Tracking.watch].
///
/// Throws an [ArgumentError] if a setting is out of range.
TrackingWatch createTrackingWatch(
  WatchSettings settings,
  TrackingSettings tracking,
  TrackingPlatform platform,
) {
  settings.validate();
  tracking.validate();
  return TrackingWatch._(settings, tracking, platform);
}

/// A watch of position updates that goes on in the background, created by
/// [Tracking.watch] (or `TrackingAlways.watch`).
///
/// ```dart
/// final watch = Tracking.watch(
///   const WatchSettings(distanceFilter: 10),
///   const TrackingSettings(
///     android: AndroidTrackingSettings(
///       notification: ForegroundNotification(title: 'Recording your route'),
///     ),
///   ),
/// );
/// final subscription = watch.events.listen((event) {
///   if (event case PositionUpdate(:final position)) print(position);
/// });
/// // Later: stop the updates, the foreground service and its notification.
/// await subscription.cancel();
/// ```
final class TrackingWatch {
  TrackingWatch._(this._settings, this._tracking, this._platform) {
    _controller = StreamController(
      onListen: () => _starting = _start(),
      onCancel: _stop,
    );
  }

  final TrackingPlatform _platform;
  late final StreamController<LocationEvent> _controller;
  WatchSettings _settings;
  TrackingSettings _tracking;
  TrackingSession? _session;
  Future<void>? _starting;
  LocationWatch? _watch;
  StreamSubscription<LocationEvent>? _subscription;
  bool _ended = false;

  /// The events, as those of `LocationWatch.events`. A single-subscription
  /// stream: listening starts the updates, cancelling the subscription stops
  /// them.
  ///
  /// An error that ends the watch comes as an error, after which the stream
  /// closes: a [TrackingException] when the watch cannot run in the
  /// background, a `WhereaboutsException` (such as
  /// `PermissionMissingException`) for location itself. On Android the
  /// stream also closes, without an error, when the user removes the app
  /// from the recent apps screen and
  /// [AndroidTrackingSettings.stopOnTaskRemoved] is true, and for a watch of
  /// `TrackingAlways`, after `TrackingAlways.stop`.
  Stream<LocationEvent> get events => _controller.stream;

  /// The current position settings.
  WatchSettings get settings => _settings;

  /// The current tracking settings.
  TrackingSettings get tracking => _tracking;

  /// Whether the watch has ended (cancelled or closed).
  bool get isEnded => _ended;

  /// Applies [settings] without stopping the updates, like
  /// `LocationWatch.update`. Before [events] is listened to, the settings are
  /// kept for the start. After the watch has ended, this does nothing.
  ///
  /// Throws an [ArgumentError] if [settings] has a value out of range.
  Future<void> update(WatchSettings settings) async {
    settings.validate();
    if (_ended) return;
    _settings = settings;
    await Future.wait([?_watch?.update(settings), ?_session?.update(settings)]);
  }

  /// Shows [notification] as the notification of the Android foreground
  /// service. Does nothing on iOS. Before [events] is listened to, the
  /// notification is kept for the start. After the watch has ended, this
  /// does nothing.
  ///
  /// With [ForegroundNotification.existing], the notification must be shown
  /// by the app; otherwise the watch ends with a
  /// [TrackingUnavailableException] of
  /// [TrackingUnavailableReason.notificationNotFound].
  ///
  /// Throws an [ArgumentError] if [notification] has a value out of range.
  Future<void> updateNotification(ForegroundNotification notification) async {
    notification.validate();
    if (_ended) return;
    _tracking = _tracking.copyWith(
      android: _tracking.android.copyWith(notification: notification),
    );
    await _session?.updateNotification(notification);
  }

  Future<void> _start() async {
    final settings = _settings;
    final notification = _tracking.android.notification;
    final TrackingSession session;
    try {
      final starting = _platform.start(settings, _tracking, onEnd: _onEnd);
      session = await starting.timeout(
        Tracking.startTimeout,
        onTimeout: () {
          // A session that starts late is stopped at once.
          unawaited(starting.then((s) => s.stop(), onError: (Object _) {}));
          throw TrackingTimeoutException(Tracking.startTimeout);
        },
      );
    } on Object catch (e) {
      _fail(
        e is TrackingException || e is WhereaboutsException
            ? e
            : TrackingFailedException('$e'),
      );
      return;
    }
    if (_ended) {
      // Cancelled (or ended) while the session was starting.
      await session.stop();
      return;
    }
    _session = session;
    final watch = Whereabouts.watch(_settings);
    _watch = watch;
    _subscription = watch.events.listen(
      _onEvent,
      onError: (Object error) => _fail(error, stopWatch: false),
      onDone: () => _fail(null, stopWatch: false),
    );
    // The settings or the notification may have changed while the session
    // was starting.
    if (_settings != settings) await session.update(_settings);
    if (_tracking.android.notification != notification) {
      await session.updateNotification(_tracking.android.notification);
    }
  }

  void _onEvent(LocationEvent event) {
    if (_ended) return;
    _session?.onEvent(event);
    _controller.add(event);
  }

  void _onEnd(Object? error) {
    if (_ended) return;
    _session = null;
    _fail(error);
  }

  /// Ends the watch: adds [error] if there is one and closes the stream.
  /// [stopWatch] is false when the position watch has ended by itself.
  void _fail(Object? error, {bool stopWatch = true}) {
    if (_ended) return;
    _ended = true;
    final subscription = _subscription;
    final session = _session;
    _subscription = null;
    _watch = null;
    _session = null;
    if (stopWatch) unawaited(subscription?.cancel());
    unawaited(session?.stop());
    if (error != null) _controller.addError(error);
    unawaited(_controller.close());
  }

  Future<void> _stop() async {
    _ended = true;
    // A session that is still starting is stopped by _start once it has
    // started; wait for that.
    await _starting;
    final subscription = _subscription;
    final session = _session;
    _subscription = null;
    _watch = null;
    _session = null;
    await subscription?.cancel();
    await session?.stop();
  }
}
