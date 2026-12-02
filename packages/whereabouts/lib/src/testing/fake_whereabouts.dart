import 'dart:async';

import 'package:meta/meta.dart';

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';

/// Installs a [FakeWhereabouts].
abstract final class WhereaboutsTesting {
  /// Sends every `Whereabouts` call to [fake] until [reset]. Call it in
  /// `setUp`.
  static void install(FakeWhereabouts fake) =>
      WhereaboutsRegistry.install(fake);

  /// Goes back to the native implementation. Call it in `tearDown`.
  static void reset() => WhereaboutsRegistry.reset();
}

/// A call recorded by [FakeWhereabouts].
@immutable
final class WhereaboutsCall {
  /// Creates a record.
  const WhereaboutsCall(this.method, [this.argument]);

  /// `current`, `lastKnown`, `watch`, `updateWatch` or `stopWatch`.
  final String method;

  /// The [Accuracy] of `current`, the [WatchSettings] of `watch` and
  /// `updateWatch`, else null.
  final Object? argument;

  @override
  bool operator ==(Object other) =>
      other is WhereaboutsCall &&
      other.method == method &&
      other.argument == argument;

  @override
  int get hashCode => Object.hash(method, argument);

  @override
  String toString() =>
      'WhereaboutsCall($method${argument == null ? '' : ', $argument'})';
}

/// The options of one `Whereabouts.current` call, recorded by
/// [FakeWhereabouts.currentRequests].
@immutable
final class CurrentRequest {
  /// Creates a record.
  const CurrentRequest({
    required this.accuracy,
    required this.timeout,
    required this.maxAge,
    required this.promptTimeout,
  });

  /// The accuracy asked for.
  final Accuracy accuracy;

  /// The time left for the platform (the timeout minus the time spent on a
  /// cached position).
  final Duration timeout;

  /// The maximum age of a cached position, or null.
  final Duration? maxAge;

  /// How long a permission prompt may stay open (used on the web only).
  final Duration promptTimeout;

  @override
  bool operator ==(Object other) =>
      other is CurrentRequest &&
      other.accuracy == accuracy &&
      other.timeout == timeout &&
      other.maxAge == maxAge &&
      other.promptTimeout == promptTimeout;

  @override
  int get hashCode => Object.hash(accuracy, timeout, maxAge, promptTimeout);

  @override
  String toString() =>
      'CurrentRequest(${accuracy.name}, timeout: $timeout, maxAge: $maxAge, '
      'promptTimeout: $promptTimeout)';
}

/// A fake platform for app tests. Set what the code under test needs;
/// calling `Whereabouts.current` before [setCurrent], [setCurrentError] or
/// [onCurrent] throws a [StateError], so tests never reach the OS.
///
/// ```dart
/// late FakeWhereabouts fake;
/// setUp(() => WhereaboutsTesting.install(fake = FakeWhereabouts()));
/// tearDown(WhereaboutsTesting.reset);
///
/// test('shows updates', () async {
///   final events = <LocationEvent>[];
///   Whereabouts.watch().events.listen(events.add);
///   fake.emit(PositionUpdate(position));
///   ...
/// });
/// ```
///
/// The `SignalLost` of a watch's `WatchSettings.filter` follows Android
/// here: dropped positions no more than 30 seconds (or 3 intervals, plus
/// `maxUpdateDelay`) apart count as a row. Override [filterRowGap] for the
/// 30 seconds of iOS.
class FakeWhereabouts extends WhereaboutsPlatform {
  /// Creates a fake with no results set: `Whereabouts.current` throws until
  /// a test sets one, and `Whereabouts.lastKnown` returns null.
  FakeWhereabouts();

  Future<Position> Function(Accuracy accuracy, Duration timeout)? _current;
  final _watches = <_FakeWatch>[];
  final _calls = <WhereaboutsCall>[];
  final _currentRequests = <CurrentRequest>[];

  /// The time by which a watch's `WatchSettings.filter` measures the age of
  /// positions and when to send its `SignalLost`: `DateTime.now` by default.
  /// In `fakeAsync`, set it to `clock.now` (package:clock) so that `elapse`
  /// moves it.
  DateTime Function() clock = DateTime.now;

  @override
  DateTime now() => clock();

  /// What `Whereabouts.lastKnown` returns. Null by default.
  Position? lastKnownPosition;

  /// The error `Whereabouts.lastKnown` throws instead, if set.
  WhereaboutsException? lastKnownError;

  /// Every call, in order.
  List<WhereaboutsCall> get calls => List.unmodifiable(_calls);

  /// The options of every `current` call, in order.
  List<CurrentRequest> get currentRequests =>
      List.unmodifiable(_currentRequests);

  /// The settings of each running watch, oldest first.
  List<WatchSettings> get activeWatches => [
    for (final w in _watches) w.settings,
  ];

  /// Whether a watch is running.
  bool get isWatching => _watches.isNotEmpty;

  /// Makes `Whereabouts.current` return [position].
  void setCurrent(Position position) =>
      _current = (_, _) => Future.value(position);

  /// Makes `Whereabouts.current` throw [error].
  void setCurrentError(WhereaboutsException error) =>
      _current = (_, _) => Future.error(error);

  /// Makes `Whereabouts.current` return what [handler] returns, for example
  /// a future that never completes to test the timeout.
  void onCurrent(
    Future<Position> Function(Accuracy accuracy, Duration timeout) handler,
  ) => _current = handler;

  /// Sends [event] to every running watch.
  void emit(LocationEvent event) {
    for (final w in List.of(_watches)) {
      w.onEvent(event);
    }
  }

  /// Ends every running watch with [error].
  void emitError(WhereaboutsException error) {
    for (final w in List.of(_watches)) {
      _watches.remove(w);
      w.onError(error);
    }
  }

  /// How many times [method] was called.
  int callCount(String method) =>
      _calls.where((c) => c.method == method).length;

  /// Forgets the recorded calls and [currentRequests].
  void clearCalls() {
    _calls.clear();
    _currentRequests.clear();
  }

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
  }) {
    _calls.add(WhereaboutsCall('current', accuracy));
    _currentRequests.add(
      CurrentRequest(
        accuracy: accuracy,
        timeout: timeout,
        maxAge: maxAge,
        promptTimeout: promptTimeout,
      ),
    );
    final handler = _current;
    if (handler == null) {
      throw StateError(
        'FakeWhereabouts: no current position. Call setCurrent(...), '
        'setCurrentError(...) or onCurrent(...) in the test setup.',
      );
    }
    return handler(accuracy, timeout);
  }

  @override
  Future<Position?> lastKnown() async {
    _calls.add(const WhereaboutsCall('lastKnown'));
    final error = lastKnownError;
    if (error != null) throw error;
    return lastKnownPosition;
  }

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) {
    _calls.add(WhereaboutsCall('watch', settings));
    final w = _FakeWatch(this, settings, onEvent, onError);
    _watches.add(w);
    return w;
  }
}

final class _FakeWatch implements PlatformWatch {
  _FakeWatch(this.fake, this.settings, this.onEvent, this.onError);

  final FakeWhereabouts fake;
  WatchSettings settings;
  final void Function(LocationEvent event) onEvent;
  final void Function(WhereaboutsException error) onError;

  @override
  Future<void> update(WatchSettings settings) async {
    fake._calls.add(WhereaboutsCall('updateWatch', settings));
    this.settings = settings;
  }

  @override
  Future<void> stop() async {
    fake._calls.add(const WhereaboutsCall('stopWatch'));
    fake._watches.remove(this);
  }
}
