import 'dart:async';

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

final class _Platform extends NativeTrackingAlways {
  final bridge = _Bridge();

  @override
  ReceiverBridge get receiverBridge => bridge;

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) => throw UnimplementedError();
}

final _calls = <LocationEvent>[];
var _gate = Completer<void>();

Future<void> _slowHandler(LocationEvent event) async {
  _calls.add(event);
  await _gate.future;
}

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
}
