import 'dart:async';
import 'dart:ui' show PluginUtilities;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking_always/src/handler_feed.dart';
import 'package:whereabouts_tracking_always/src/native/native_always.dart';
import 'package:whereabouts_tracking_always/src/platform.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

final class _Bridge implements ReceiverBridge {
  final acknowledged = <int>[];

  /// The failures recorded, as (seq, attempts).
  final failures = <(int, int)>[];

  /// The handles that were not found.
  final missing = <int>[];
  int handle = 0;

  /// Stored by another isolate right after [handle] was read.
  int? nextHandle;
  int receivers = 0;
  void Function(String json)? onEvent;

  @override
  void storeHandles(int dispatcher, int handler) {}

  @override
  int handlerHandle() {
    final stored = handle;
    handle = nextHandle ?? handle;
    return stored;
  }

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) {
    receivers++;
    this.onEvent = onEvent;
  }

  @override
  void stopReceiving(int receiver) {}

  @override
  void acknowledge(int seq) => acknowledged.add(seq);

  @override
  void failed(int seq, int attempts) => failures.add((seq, attempts));

  @override
  void handlerMissing(int receiver, int handle) => missing.add(handle);

  @override
  void stopAll() {}

  @override
  bool isRunning() => false;

  @override
  String? lastEnd() => null;
}

final class _Session implements TrackingSession {
  @override
  Future<void> update(WatchSettings settings) async {}

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {}

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> stop() async {}
}

final class _Platform extends NativeTrackingAlways {
  final bridge = _Bridge();

  @override
  ReceiverBridge get receiverBridge => bridge;

  /// As the Android and iOS platforms do.
  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) async {
    startFilterAgain();
    return _Session();
  }
}

final _calls = <LocationEvent>[];
var _gate = Completer<void>();

Future<void> _slowHandler(LocationEvent event) async {
  _calls.add(event);
  await _gate.future;
}

Future<void> _handler(LocationEvent event) async => _calls.add(event);

@pragma('vm:entry-point')
Future<void> _failingHandler(LocationEvent event) async {
  _calls.add(event);
  throw StateError('failed');
}

/// What the next calls of [_scriptedHandler] do; once empty, it succeeds.
final _script = <Future<void> Function()>[];

@pragma('vm:entry-point')
Future<void> _scriptedHandler(LocationEvent event) async {
  _calls.add(event);
  if (_script.isNotEmpty) await _script.removeAt(0)();
}

Future<void> _fail() async => throw StateError('failed');

/// The timestamps of the handler's calls, in milliseconds.
List<int> get _times => [
  for (final e in _calls)
    (e as PositionUpdate).position.timestamp.millisecondsSinceEpoch,
];

/// The position of a watch with the time [milliseconds].
PositionUpdate _at(int milliseconds) => PositionUpdate(
  Position(
    latitude: 35 + milliseconds / 1000,
    longitude: 139.76,
    horizontalAccuracy: 5,
    timestamp: DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true),
  ),
);

/// An event of the bridge that is kept on the device, with the time [seq].
String _kept(int seq, {int attempts = 0}) =>
    '{"seq":$seq,"attempts":$attempts,"lat":35.6812,"lng":139.7671,"acc":5,'
    '"time":$seq}';

/// Collects what is reported to [FlutterError.onError] while [body] runs.
Future<List<FlutterErrorDetails>> _reports(Future<void> Function() body) async {
  final errors = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = errors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

/// Waits, at most 10 seconds, until [test] is true.
Future<void> _until(bool Function() test) async {
  for (var i = 0; i < 1000 && !test(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(test(), isTrue);
}

/// A position event of the bridge, [north] meters north of 35° N 139° E.
String _position(
  int seq, {
  required int time,
  double north = 0,
  double accuracy = 5,
  String? filter,
  int? received,
}) =>
    '{"seq":$seq,"lat":${35 + north / 110950},"lng":139,"acc":$accuracy,'
    '"time":$time${filter == null ? '' : ',"filter":$filter'}'
    '${received == null ? '' : ',"received":$received'}}';

void main() {
  setUp(() {
    _calls.clear();
    _script.clear();
    _gate = Completer<void>();
  });

  test('handle completes for events dropped behind a slow handler', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_slowHandler);
    const event = ServiceEnabled();
    // The first runs; maxPending more wait; the rest push out the oldest.
    final futures = [
      for (var i = 0; i < NativeTrackingAlways.maxPending + 3; i++)
        platform.handle(event),
    ];
    await pumpEventQueue();
    expect(_calls, hasLength(1));
    var completed = 0;
    for (final f in futures) {
      unawaited(f.then((_) => completed++));
    }
    await pumpEventQueue();
    // The two oldest waiting events were dropped; their futures complete.
    expect(completed, 2);
    _gate.complete();
    await Future.wait(futures);
    expect(_calls, hasLength(NativeTrackingAlways.maxPending + 1));
  });

  test('a dropped event of the bridge is acknowledged', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_slowHandler);
    final bridge = platform.bridge;
    // The first runs; maxPending more wait; one more pushes out seq 2.
    for (var seq = 1; seq <= NativeTrackingAlways.maxPending + 2; seq++) {
      bridge.onEvent!('{"seq":$seq,"type":"serviceEnabled"}');
    }
    await pumpEventQueue();
    expect(bridge.acknowledged, [2]);
    _gate.complete();
    await pumpEventQueue(times: 5000);
    expect(bridge.acknowledged, hasLength(NativeTrackingAlways.maxPending + 2));
  });

  test('the report of a failing handler contains no position', () async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previous);

    final platform = _Platform();
    await platform.setBackgroundHandler(_failingHandler);
    platform.bridge.onEvent!(
      '{"seq":1,"lat":35.6812,"lng":139.7671,"acc":5,"time":1700000000000}',
    );
    await pumpEventQueue();
    expect('${_calls.single}', contains('35.6812, 139.7671'));
    final report = errors.single;
    expect(report.exception, isA<StateError>());
    expect('${report.context}', 'while handling a location event');
    expect(report.toString(), isNot(contains('35.6812')));
    expect(report.toString(), isNot(contains('139.7671')));
    expect(platform.bridge.acknowledged, [1]);
  });

  test('events go on when FlutterError.onError throws', () async {
    final previous = FlutterError.onError;
    addTearDown(() => FlutterError.onError = previous);
    final uncaught = <Object>[];
    final platform = _Platform();
    await platform.setBackgroundHandler(_failingHandler);
    FlutterError.onError = (_) => throw UnsupportedError('not ready');
    runZonedGuarded(() {
      for (var seq = 1; seq <= 3; seq++) {
        platform.bridge.onEvent!('{"seq":$seq,"type":"serviceEnabled"}');
      }
      unawaited(platform.handle(const ServiceDisabled()));
    }, (error, _) => uncaught.add(error));
    await pumpEventQueue();
    expect(_calls, hasLength(4));
    expect(platform.bridge.acknowledged, [1, 2, 3]);
    // Not hidden either.
    expect(uncaught, List.filled(4, isA<UnsupportedError>()));
  });

  test('positions dropped by the filter of their watch are acknowledged '
      'without the handler', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_handler);
    final bridge = platform.bridge;
    final now = DateTime.now().millisecondsSinceEpoch;
    const filter = '{"maxAccuracy":20,"maxAge":60000000,"maxSpeed":50}';
    for (final json in [
      _position(1, time: now - 3000, filter: filter),
      // Inaccurate.
      _position(2, time: now - 2500, accuracy: 100, filter: filter),
      // 10 km in a second.
      _position(3, time: now - 2000, north: 10000, filter: filter),
      // Two minutes old.
      _position(4, time: now - 120000, filter: filter),
      '{"seq":5,"type":"serviceDisabled"}',
      _position(6, time: now - 1000, north: 20, filter: filter),
      // Without a filter: passes, compared with nothing.
      _position(7, time: now, north: 10000, accuracy: 100),
    ]) {
      bridge.onEvent!(json);
    }
    await pumpEventQueue();
    expect(bridge.acknowledged, unorderedEquals([1, 2, 3, 4, 5, 6, 7]));
    expect(_calls, hasLength(4));
    expect(
      (_calls[0] as PositionUpdate).position.timestamp.millisecondsSinceEpoch,
      now - 3000,
    );
    expect(_calls[1], const ServiceDisabled());
    expect(
      (_calls[2] as PositionUpdate).position.timestamp.millisecondsSinceEpoch,
      now - 1000,
    );
    expect((_calls[3] as PositionUpdate).position.horizontalAccuracy, 100);
  });

  test('the filter compares with the last position passed, also one '
      'without a filter', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_handler);
    final bridge = platform.bridge;
    final now = DateTime.now().millisecondsSinceEpoch;
    const filter = '{"maxSpeed":50}';
    bridge
      ..onEvent!(_position(1, time: now - 2000, north: 10000))
      ..onEvent!(_position(2, time: now - 1000, filter: filter))
      ..onEvent!(_position(3, time: now, north: 10010, filter: filter));
    await pumpEventQueue();
    expect(bridge.acknowledged, unorderedEquals([1, 2, 3]));
    expect(
      [for (final e in _calls) (e as PositionUpdate).position.timestamp],
      [
        DateTime.fromMillisecondsSinceEpoch(now - 2000, isUtc: true),
        DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
      ],
    );
  });

  test('the age counts until the position arrived on the device, not until '
      'it reached Dart', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_handler);
    final bridge = platform.bridge;
    final now = DateTime.now().millisecondsSinceEpoch;
    const hour = 3600000;
    const filter = '{"maxAge":30000000}';
    bridge
      // Kept on the device for an hour: 1 s old when it arrived.
      ..onEvent!(
        _position(
          1,
          time: now - hour,
          filter: filter,
          received: now - hour + 1000,
        ),
      )
      // 31 s old when it arrived.
      ..onEvent!(
        _position(
          2,
          time: now - hour,
          filter: filter,
          received: now - hour + 31000,
        ),
      );
    await pumpEventQueue();
    expect(bridge.acknowledged, unorderedEquals([1, 2]));
    expect(_calls, hasLength(1));
  });

  test(
    'a new receiver starts the filter again, for the events sent again',
    () async {
      final platform = _Platform();
      await platform.setBackgroundHandler(_handler);
      final bridge = platform.bridge;
      final now = DateTime.now().millisecondsSinceEpoch;
      const filter = '{"maxSpeed":50}';
      bridge
        ..onEvent!(_position(1, time: now - 10000, filter: filter))
        ..onEvent!(_position(2, time: now, north: 400, filter: filter));
      await pumpEventQueue();
      expect(_calls, hasLength(2));
      // Another receiver gets the first one again: older than the last one
      // passed and far from it, but not dropped.
      await platform.setBackgroundHandler(null);
      await platform.setBackgroundHandler(_handler);
      bridge.onEvent!(_position(1, time: now - 10000, filter: filter));
      await pumpEventQueue();
      expect(_calls, hasLength(3));
    },
  );

  test('a new session starts the filter again', () async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_handler);
    final bridge = platform.bridge;
    final now = DateTime.now().millisecondsSinceEpoch;
    const filter = '{"maxSpeed":70}';
    // The first session ends here; a later one starts 1,000 km away, sooner
    // than 70 m/s allows.
    bridge.onEvent!(_position(1, time: now - 3600000, filter: filter));
    await platform.start(
      const WatchSettings(),
      const TrackingSettings(),
      const AlwaysSettings(),
      onEnd: (_) {},
    );
    bridge.onEvent!(_position(2, time: now, north: 1000000, filter: filter));
    await pumpEventQueue();
    expect(_calls, hasLength(2));
    expect(bridge.acknowledged, [1, 2]);
  });

  group('an event kept on the device', () {
    const second = Duration(seconds: 1);
    late _Platform platform;
    late _Bridge bridge;

    setUp(() async {
      platform = _Platform();
      bridge = platform.bridge;
      await platform.setBackgroundHandler(_scriptedHandler);
    });

    testWidgets('is handled again after a failure, before the next ones', (
      tester,
    ) async {
      _script.add(_fail);
      final errors = await _reports(() async {
        bridge
          ..onEvent!(_kept(1))
          ..onEvent!(_kept(2));
        await tester.pump();
        expect(_times, [1]);
        expect(bridge.failures, [(1, 1)]);
        expect(bridge.acknowledged, isEmpty);
        await tester.pump(second);
        await tester.pump();
      });
      expect(_times, [1, 1, 2]);
      expect(bridge.acknowledged, [1, 2]);
      expect('${errors.single.context}', 'while handling a location event');
    });

    testWidgets('and handled again comes before those of two watches, which '
        'come once each', (tester) async {
      final feed = HandlerFeed.of(platform);
      final first = feed.add();
      _script.add(_fail);
      final errors = await _reports(() async {
        bridge.onEvent!(_kept(1));
        first.onEvent(_at(2));
        await tester.pump();
        // Starts and takes over while the failed one waits.
        final second = feed.add()
          ..onEvent(_at(2))
          ..onEvent(_at(3));
        first.onEvent(_at(3));
        second.end();
        first.onEvent(_at(4));
        expect(_times, [1]);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      });
      expect(_times, [1, 1, 2, 3, 4]);
      expect(bridge.acknowledged, [1]);
      expect(errors, hasLength(1));
    });

    testWidgets('is not handled again after TrackingAlways.stop, and a watch '
        'started then begins a new record', (tester) async {
      TrackingAlwaysRegistry.install(platform);
      addTearDown(TrackingAlwaysRegistry.reset);
      HandlerFeed.of(platform)
        ..add()
        ..add().onEvent(_at(5));
      await tester.pump();
      _calls.clear();
      _script.add(_fail);
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump();
        await TrackingAlways.stop();
        // The system gives a new watch the position it determined last.
        HandlerFeed.of(platform).add().onEvent(_at(5));
        await tester.pump(const Duration(seconds: 10));
      });
      expect(_times, [1, 5]);
      expect(bridge.acknowledged, [1]);
    });

    testWidgets('is dropped after three failures, and the next one handled', (
      tester,
    ) async {
      _script.addAll([_fail, _fail, _fail]);
      final errors = await _reports(() async {
        bridge
          ..onEvent!(_kept(1))
          ..onEvent!(_kept(2));
        await tester.pump();
        await tester.pump(second);
        expect(_times, [1, 1]);
        await tester.pump(second * 4);
        expect(_times, [1, 1]);
        await tester.pump(second);
        await tester.pump();
      });
      expect(_times, [1, 1, 1, 2]);
      expect(bridge.failures, [(1, 1), (1, 2)]);
      expect(bridge.acknowledged, [1, 2]);
      expect(errors, hasLength(3));
      expect(
        '${errors.last.context}',
        'while handling a location event, dropped after 3 failed attempts',
      );
      for (final error in errors) {
        expect(error.toString(), isNot(contains('35.6812')));
        expect(error.toString(), isNot(contains('139.7671')));
      }
    });

    testWidgets('is handled again also when FlutterError.onError throws', (
      tester,
    ) async {
      _script.addAll([_fail, _fail, _fail]);
      final uncaught = <Object>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (_) => throw StateError('reporter down');
      addTearDown(() => FlutterError.onError = previous);
      await runZonedGuarded(() async {
        bridge
          ..onEvent!(_kept(1))
          ..onEvent!(_kept(2));
        await tester.pump();
        await tester.pump(second);
        await tester.pump(second * 5);
        await tester.pump();
      }, (error, _) => uncaught.add(error));
      FlutterError.onError = previous;
      expect(_times, [1, 1, 1, 2]);
      expect(bridge.failures, [(1, 1), (1, 2)]);
      expect(bridge.acknowledged, [1, 2]);
      expect(uncaught, hasLength(3));
    });

    testWidgets('that failed in an earlier process has fewer attempts left', (
      tester,
    ) async {
      _script.addAll([_fail, _fail]);
      final errors = await _reports(() async {
        bridge.onEvent!(_kept(1, attempts: 2));
        await tester.pump();
      });
      expect(_times, [1]);
      expect(bridge.acknowledged, [1]);
      expect('${errors.single.context}', contains('dropped'));
    });

    testWidgets('is handled once more with a count beyond the limit', (
      tester,
    ) async {
      bridge.onEvent!(_kept(1, attempts: 7));
      await tester.pump();
      expect(_times, [1]);
      expect(bridge.acknowledged, [1]);
    });

    testWidgets('is handled again when the handler runs too long', (
      tester,
    ) async {
      final slow = Completer<void>();
      _script.add(() => slow.future);
      final errors = await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump(NativeTrackingAlways.handlerTimeout);
        expect(bridge.failures, [(1, 1)]);
        await tester.pump(second);
      });
      expect(_times, [1, 1]);
      expect(bridge.acknowledged, [1]);
      expect(errors.single.exception, isA<TimeoutException>());
      slow.complete();
      await tester.pump();
      expect(bridge.acknowledged, [1]);
    });

    testWidgets('is done when a handler that ran too long still completes '
        'before the next attempt', (tester) async {
      final slow = Completer<void>();
      _script.add(() => slow.future);
      await _reports(() async {
        bridge
          ..onEvent!(_kept(1))
          ..onEvent!(_kept(2));
        await tester.pump(NativeTrackingAlways.handlerTimeout);
        slow.complete();
        await tester.pump();
      });
      expect(_times, [1, 2]);
      expect(bridge.acknowledged, [1, 2]);
    });

    testWidgets('is done when a handler that ran too long completes during '
        'the next attempt', (tester) async {
      final slow = Completer<void>();
      final last = Completer<void>();
      _script.addAll([() => slow.future, () => last.future]);
      final errors = await _reports(() async {
        bridge.onEvent!(_kept(1, attempts: 1));
        await tester.pump(NativeTrackingAlways.handlerTimeout);
        await tester.pump(second * 5);
        expect(_times, [1, 1]);
        bridge.onEvent!(_kept(2));
        slow.complete();
        await tester.pump();
        // The attempt that still runs is waited for: one event at a time.
        expect(_times, [1, 1]);
        last.completeError(StateError('already stored'));
        await tester.pump();
      });
      expect(_times, [1, 1, 2]);
      expect(bridge.acknowledged, [1, 2]);
      expect(errors.single.exception, isA<TimeoutException>());
    });

    testWidgets('is not handled again after stop', (tester) async {
      _script.addAll([_fail, _fail]);
      await _reports(() async {
        bridge
          ..onEvent!(_kept(1))
          ..onEvent!(_kept(2));
        await tester.pump();
        await platform.stop();
        await tester.pump();
        await tester.pump(second * 10);
      });
      // The one behind it gets its one call, as without a failure.
      expect(_times, [1, 2]);
      expect(bridge.acknowledged, [1, 2]);
      // A new watch: its events are handled again.
      _script.add(_fail);
      await _reports(() async {
        bridge.onEvent!(_kept(3));
        await tester.pump();
        await tester.pump(second);
      });
      expect(_times, [1, 2, 3, 3]);
    });

    testWidgets('is not handled again after a stop from another isolate', (
      tester,
    ) async {
      _script.add(_fail);
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump();
        bridge.onEvent!('{"type":"stopped","seq":1}');
        await tester.pump();
        expect(bridge.acknowledged, [1]);
        await tester.pump(second * 10);
      });
      expect(_times, [1]);
    });

    testWidgets('is not handled again when the handler calls stop and fails', (
      tester,
    ) async {
      _script.add(() async {
        await platform.stop();
        throw StateError('failed');
      });
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump();
        await tester.pump(second * 10);
      });
      expect(_times, [1]);
      expect(bridge.acknowledged, [1]);
    });

    testWidgets('goes to the next receiver when this one ends while it '
        'waits', (tester) async {
      _script.add(_fail);
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump();
        await platform.setBackgroundHandler(null);
        await tester.pump(second * 10);
      });
      expect(_times, [1]);
      expect(bridge.acknowledged, isEmpty);
      // The bridge sends it again.
      await platform.setBackgroundHandler(_scriptedHandler);
      bridge.onEvent!(_kept(1, attempts: 1));
      await tester.pump();
      expect(_times, [1, 1]);
      expect(bridge.acknowledged, [1]);
    });

    testWidgets('is not pushed out by the events of a running watch', (
      tester,
    ) async {
      final slow = Completer<void>();
      _script.add(() => slow.future);
      bridge
        ..onEvent!(_kept(1))
        ..onEvent!(_kept(2));
      for (var i = 0; i < NativeTrackingAlways.maxPending + 5; i++) {
        unawaited(platform.handle(const ServiceEnabled()));
      }
      await tester.pump();
      expect(bridge.acknowledged, isEmpty);
      slow.complete();
      await tester.pump();
      expect(bridge.acknowledged, [1, 2]);
      expect(_calls, hasLength(2 + NativeTrackingAlways.maxPending));
    });

    testWidgets('leaves no timer behind', (tester) async {
      _script.add(_fail);
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await tester.pump();
        await platform.stop();
        await tester.pump();
      });
      // testWidgets fails with a pending timer.
    });
  });

  testWidgets('an event that is only in memory is handled once', (
    tester,
  ) async {
    final platform = _Platform();
    await platform.setBackgroundHandler(_scriptedHandler);
    _script.add(_fail);
    await _reports(() async {
      platform.bridge.onEvent!(_position(1, time: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
    });
    expect(_times, [1]);
    expect(platform.bridge.failures, isEmpty);
    expect(platform.bridge.acknowledged, [1]);
  });

  group('in the background isolate, without a handler', () {
    for (final (name, event) in [
      ('kept on the device', _kept),
      ('only in memory', (int seq) => _position(seq, time: seq)),
    ]) {
      test('events $name wait, and the handler is reported missing', () async {
        final platform = _Platform()..runInBackground();
        // Of a function that no longer exists.
        final bridge = platform.bridge..handle = 987654321;
        final errors = await _reports(() async {
          bridge
            ..onEvent!(event(1))
            ..onEvent!(event(2));
          await pumpEventQueue();
        });
        expect(bridge.acknowledged, isEmpty);
        expect(bridge.missing, [987654321]);
        expect('${errors.single.exception}', contains('was not found'));
      });
    }

    test('events of a watch are reported once', () async {
      final platform = _Platform()..bridge.handle = 987654321;
      final errors = await _reports(() async {
        await platform.handle(const ServiceDisabled());
        await platform.handle(const ServiceEnabled());
      });
      expect('${errors.single.exception}', contains('was not found'));
    });

    test('the handler reported missing is the one looked up, not one stored '
        'meanwhile', () async {
      final platform = _Platform()..runInBackground();
      final bridge = platform.bridge
        ..handle = 987654321
        ..nextHandle = 123;
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await pumpEventQueue();
      });
      expect(bridge.missing, [987654321]);
    });

    test('after a failure, the handler stored by then is called', () async {
      int handleOf(TrackingHandler handler) =>
          PluginUtilities.getCallbackHandle(handler)!.toRawHandle();
      final platform = _Platform()..runInBackground();
      final bridge = platform.bridge..handle = handleOf(_failingHandler);
      await _reports(() async {
        bridge.onEvent!(_kept(1));
        await _until(() => bridge.failures.isNotEmpty);
        bridge.handle = handleOf(_scriptedHandler);
        await _until(() => bridge.acknowledged.isNotEmpty);
      });
      expect(_calls, hasLength(2));
      expect(bridge.failures, [(1, 1)]);
      expect(bridge.acknowledged, [1]);

      // Cleared: not called again, and the event waits.
      bridge.handle = handleOf(_failingHandler);
      await _reports(() async {
        bridge.onEvent!(_kept(2));
        await _until(() => bridge.failures.length == 2);
        bridge.handle = 0;
        await _until(() => bridge.missing.isNotEmpty);
      });
      expect(_calls, hasLength(3));
      expect(bridge.missing, [0]);
      expect(bridge.acknowledged, [1]);
    });

    test('a handler that was cleared is not reported', () async {
      final platform = _Platform()..runInBackground();
      final errors = await _reports(() async {
        platform.bridge.onEvent!(_kept(1));
        await pumpEventQueue();
      });
      expect(platform.bridge.acknowledged, isEmpty);
      expect(platform.bridge.missing, [0]);
      expect(errors, isEmpty);
    });
  });
}
