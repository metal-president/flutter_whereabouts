import 'dart:async';

import 'accuracy.dart';
import 'events.dart';
import 'exceptions.dart';
import 'geodesy.dart';
import 'platform.dart';
import 'position.dart';
import 'settings.dart';

/// Location on iOS and Android.
///
/// Every future completes: calls that wait for the device give up after a
/// time limit with a [LocationTimeoutException]. Errors are
/// [WhereaboutsException]s.
abstract final class Whereabouts {
  /// The default `timeout` of [current]: 15 seconds.
  ///
  /// On iOS a single position (`requestLocation`) can take several seconds
  /// while the device works towards the requested accuracy; the default
  /// leaves room for that.
  static const defaultCurrentTimeout = Duration(seconds: 15);

  /// The default `promptTimeout` of [current]: 60 seconds.
  static const defaultPromptTimeout = Duration(seconds: 60);

  /// How long [lastKnown] waits for the device: 5 seconds.
  static const lastKnownTimeout = Duration(seconds: 5);

  /// Determines the current position.
  ///
  /// With [maxAge], a cached position no older than [maxAge] is returned
  /// right away when there is one (whatever its accuracy). A cached position
  /// dated more than a minute in the future (a wrong clock) is not used. On
  /// the web, the browser uses only a cached position determined with the
  /// same accuracy setting.
  ///
  /// Throws [LocationTimeoutException] if no position comes within
  /// [timeout], which includes the time spent on the cached position. On
  /// the web, [timeout] starts once the user has answered the browser's
  /// permission prompt, which the user has [promptTimeout] to answer
  /// (otherwise [LocationTimeoutException] too). iOS and Android ignore
  /// [promptTimeout]: whereabouts shows no permission prompt there.
  ///
  /// Throws an [ArgumentError] if [timeout] or [promptTimeout] is not
  /// positive, or [maxAge] is negative.
  static Future<Position> current({
    Accuracy accuracy = Accuracy.high,
    Duration timeout = defaultCurrentTimeout,
    Duration? maxAge,
    Duration promptTimeout = defaultPromptTimeout,
  }) async {
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'must be positive');
    }
    if (promptTimeout <= Duration.zero) {
      throw ArgumentError.value(
        promptTimeout,
        'promptTimeout',
        'must be positive',
      );
    }
    if (maxAge != null && maxAge < Duration.zero) {
      throw ArgumentError.value(maxAge, 'maxAge', 'must be >= 0');
    }
    final platform = WhereaboutsRegistry.platform;
    final clock = Stopwatch()..start();
    if (maxAge != null) {
      try {
        final cached = await _limit(
          platform.lastKnown(),
          timeout < lastKnownTimeout ? timeout : lastKnownTimeout,
        );
        if (cached != null && _isRecent(cached, maxAge)) return cached;
      } on WhereaboutsException {
        // No cached position (in time, or at all on the web): ask for a
        // fresh one with what is left. Its error is the one reported.
      }
    }
    final remaining = timeout - clock.elapsed;
    if (remaining <= Duration.zero) throw LocationTimeoutException(timeout);
    final position = platform.current(
      accuracy: accuracy,
      timeout: remaining,
      maxAge: maxAge,
      promptTimeout: promptTimeout,
    );
    // A platform that bounds the timeout itself is not cut short, for
    // example while the browser's permission prompt is open.
    return platform.handlesTimeout
        ? position
        : _limit(position, remaining, reported: timeout);
  }

  /// Whether [position] is no older than [maxAge] and not dated later than
  /// [_clockSkew] in the future.
  static bool _isRecent(Position position, Duration maxAge) {
    final age = DateTime.now().toUtc().difference(position.timestamp);
    return age <= maxAge && age >= -_clockSkew;
  }

  /// How far in the future a cached position may be dated, for small
  /// differences between the clock of the device and of the location source.
  static const _clockSkew = Duration(minutes: 1);

  /// The last position the device knows, without determining a new one, or
  /// null when there is none. It may be old; check
  /// [Position.timestamp].
  ///
  /// Throws [LocationTimeoutException] after [lastKnownTimeout].
  static Future<Position?> lastKnown() =>
      _limit(WhereaboutsRegistry.platform.lastKnown(), lastKnownTimeout);

  /// Creates a watch of position updates with [settings]. Updates start
  /// when [LocationWatch.events] is listened to and stop when the
  /// subscription is cancelled.
  ///
  /// Throws an [ArgumentError] if [settings] has a value out of range.
  static LocationWatch watch([WatchSettings settings = const WatchSettings()]) {
    settings.validate();
    return LocationWatch._(settings);
  }

  /// The distance between [a] and [b] in meters, along the shortest path on
  /// the WGS 84 ellipsoid (Vincenty's formulae, accurate to about 1 mm).
  ///
  /// For nearly antipodal points, where those formulae do not converge, the
  /// result comes from a sphere and is within 0.5%.
  ///
  /// Throws an [ArgumentError] if a latitude or longitude is out of range.
  static double distanceBetween(Coordinates a, Coordinates b) =>
      inverseGeodesic(a, b).distance;

  /// The initial bearing from [a] to [b] along the shortest path on the
  /// WGS 84 ellipsoid, in degrees clockwise from true north (0 inclusive to
  /// 360 exclusive). The bearing changes along the way; this is the one at
  /// [a]. 0 when [a] and [b] are the same point.
  ///
  /// Throws an [ArgumentError] if a latitude or longitude is out of range.
  static double bearingBetween(Coordinates a, Coordinates b) =>
      inverseGeodesic(a, b).bearing;

  static Future<T> _limit<T>(
    Future<T> future,
    Duration limit, {
    Duration? reported,
  }) => future.timeout(
    limit,
    onTimeout: () => throw LocationTimeoutException(reported ?? limit),
  );
}

/// A watch of position updates, created by [Whereabouts.watch].
///
/// ```dart
/// final watch = Whereabouts.watch();
/// final subscription = watch.events.listen((event) {
///   if (event case PositionUpdate(:final position)) print(position);
/// });
/// // Later: change the settings while running, then stop.
/// await watch.update(const WatchSettings(accuracy: Accuracy.low));
/// await subscription.cancel();
/// ```
final class LocationWatch {
  LocationWatch._(this._settings) {
    _controller = StreamController(onListen: _start, onCancel: _stop);
  }

  late final StreamController<LocationEvent> _controller;
  WatchSettings _settings;
  PlatformWatch? _session;
  bool _ended = false;

  /// The events. A single-subscription stream: listening starts the
  /// updates, cancelling the subscription stops them.
  ///
  /// A [WhereaboutsException] that ends the watch (such as a revoked
  /// permission) comes as an error, after which the stream closes. Turning
  /// location services off does not end it: see [ServiceDisabled].
  Stream<LocationEvent> get events => _controller.stream;

  /// The current settings.
  WatchSettings get settings => _settings;

  /// Whether the watch has ended (cancelled or closed after an error).
  bool get isEnded => _ended;

  /// Applies [settings] without stopping the updates. Before [events] is
  /// listened to, the settings are kept for the start. After the watch has
  /// ended, this does nothing.
  ///
  /// Throws an [ArgumentError] if [settings] has a value out of range.
  Future<void> update(WatchSettings settings) async {
    settings.validate();
    if (_ended) return;
    _settings = settings;
    await _session?.update(settings);
  }

  void _start() {
    try {
      _session = WhereaboutsRegistry.platform.watch(
        _settings,
        onEvent: (event) {
          if (!_ended) _controller.add(event);
        },
        onError: _fail,
      );
    } on WhereaboutsException catch (e) {
      _fail(e);
    } catch (e) {
      // A failure of the native bridge still ends the stream.
      _fail(UnavailableException(UnavailableReason.other, '$e'));
    }
  }

  void _fail(WhereaboutsException error) {
    if (_ended) return;
    _ended = true;
    _session = null;
    _controller
      ..addError(error)
      ..close();
  }

  Future<void> _stop() async {
    _ended = true;
    final session = _session;
    _session = null;
    await session?.stop();
  }
}
