import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking_always/src/native/native_always.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

final class _Bridge implements ReceiverBridge {
  final acknowledged = <int>[];
  void Function(String json)? onEvent;

  @override
  void storeHandles(int dispatcher, int handler) {}

  @override
  int handlerHandle() => 0;

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) => this.onEvent = onEvent;

  @override
  void stopReceiving(int receiver) {}

  @override
  void acknowledge(int seq) => acknowledged.add(seq);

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

Future<void> _failingHandler(LocationEvent event) async {
  _calls.add(event);
  throw StateError('failed');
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
}
