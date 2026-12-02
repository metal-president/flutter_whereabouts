import 'dart:async';

import 'accuracy.dart';
import 'events.dart';
import 'exceptions.dart';
import 'geodesy.dart';
import 'platform.dart';
import 'position.dart';
import 'position_filter.dart';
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
  /// [positionClockSkew] in the future.
  static bool _isRecent(Position position, Duration maxAge) {
    final age = DateTime.now().toUtc().difference(position.timestamp);
    return age <= maxAge && age >= -positionClockSkew;
  }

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

  /// How long [WatchSettings.filter] may drop positions in a row before
  /// the watch sends a [SignalLost]: 30 seconds.
  static const _filterSilence = Duration(seconds: 30);

  /// The platform of the watch, from the start.
  late final WhereaboutsPlatform _platform;

  final _filterState = PositionFilterState();

  /// When the updates started.
  DateTime? _startedAt;

  /// The timestamp of the newest position passed, or the time it passed if
  /// it was dated later; never moves back.
  DateTime? _lastPassed;

  /// When the first and the newest of the positions dropped in a row came
  /// (wall-clock time). A position passed, [Resumed] or [ServiceEnabled]
  /// ends the row, and so does a time without positions longer than the
  /// platform's `WhereaboutsPlatform.filterRowGap`.
  DateTime? _rowStart;
  DateTime? _rowLast;

  /// Whether a [SignalLost] was sent since the last position passed (or the
  /// last [Resumed] or [ServiceEnabled]).
  bool _signalLost = false;

  /// Whether that [SignalLost] came from the filter, not the platform.
  bool _signalLostByFilter = false;

  /// Whether a position was dropped since that [SignalLost]. The platform
  /// counts the dropped positions as positions: its next [SignalLost] would
  /// repeat the one sent.
  bool _droppedSinceSignalLost = false;

  /// Whether a position was dropped since the last one passed: the
  /// platform dates its [SignalLost] with the last position it delivered,
  /// which the app did not get.
  bool _droppedSincePassed = false;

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
    if (filtersNothing(settings.filter)) _endRow();
    await _session?.update(settings);
  }

  void _start() {
    final platform = WhereaboutsRegistry.platform;
    _platform = platform;
    _startedAt = platform.now().toUtc();
    try {
      _session = platform.watch(_settings, onEvent: _onEvent, onError: _fail);
    } on WhereaboutsException catch (e) {
      _fail(e);
    } catch (e) {
      // A failure of the native bridge still ends the stream.
      _fail(UnavailableException(UnavailableReason.other, '$e'));
    }
  }

  void _onEvent(LocationEvent event) {
    if (_ended) return;
    switch (event) {
      case PositionUpdate(:final position):
        final passes = _filterState.accept(
          position,
          _settings.filter,
          now: _platform.now(),
        );
        if (!passes) {
          _dropped();
          return;
        }
        // The newest position passed (one dated before it can pass too), but
        // not later than now, in case of a position dated in the future.
        final now = _platform.now().toUtc();
        final dated = position.timestamp.isAfter(now)
            ? now
            : position.timestamp;
        final last = _lastPassed;
        if (last == null || dated.isAfter(last)) _lastPassed = dated;
        _droppedSincePassed = false;
        _resetSignalLost();
      case SignalLost():
        // Already reported: by the filter, or by the platform before the
        // positions that the filter dropped.
        if (_signalLostByFilter || (_signalLost && _droppedSinceSignalLost)) {
          return;
        }
        _signalLost = true;
        _droppedSinceSignalLost = false;
        if (_droppedSincePassed) {
          // Dated with the last position the app got.
          _controller.add(SignalLost(_lastPassed ?? _startedAt!));
          return;
        }
      case Paused() || ServiceDisabled():
        break;
      // The updates start again: as on the platform, the next lost signal
      // is reported again.
      case Resumed() || ServiceEnabled():
        _resetSignalLost();
    }
    _controller.add(event);
  }

  /// The filter dropped a position. When it has dropped the positions that
  /// came for [_filterSilence], none longer than the platform's
  /// `WhereaboutsPlatform.filterRowGap` after the one before, the watch
  /// sends [SignalLost]. A longer time without positions (as with a
  /// distance filter while the device does not move) starts a new row: only
  /// the platform knows whether positions should have come. The positions
  /// of a batch come at once, so dropping its older ones does not count as
  /// a lost signal. Decided as the positions come, in wall-clock time, so
  /// that the time the device sleeps counts too.
  void _dropped() {
    _droppedSinceSignalLost = true;
    _droppedSincePassed = true;
    final now = _platform.now();
    final start = _rowStart;
    final last = _rowLast;
    // Also a new row if the clock was set back.
    if (start == null ||
        last == null ||
        now.isBefore(last) ||
        now.difference(last) > _platform.filterRowGap(_settings)) {
      _rowStart = now;
    } else if (now.difference(start) >= _filterSilence) {
      _sendSignalLost();
    }
    _rowLast = now;
  }

  void _endRow() {
    _rowStart = null;
    _rowLast = null;
  }

  /// Sends [SignalLost] for the positions the filter dropped, once per
  /// silence.
  void _sendSignalLost() {
    if (_signalLost) return;
    _signalLost = true;
    _signalLostByFilter = true;
    _droppedSinceSignalLost = false;
    _controller.add(SignalLost(_lastPassed ?? _startedAt!));
  }

  /// After a position passed, [Resumed] or [ServiceEnabled]: the positions
  /// dropped start a new row, and the next lost signal is reported again.
  void _resetSignalLost() {
    _endRow();
    _signalLost = false;
    _signalLostByFilter = false;
    _droppedSinceSignalLost = false;
  }

  void _fail(WhereaboutsException error) {
    if (_ended) return;
    _ended = true;
    _endRow();
    _session = null;
    _controller
      ..addError(error)
      ..close();
  }

  Future<void> _stop() async {
    _ended = true;
    _endRow();
    final session = _session;
    _session = null;
    await session?.stop();
  }
}
