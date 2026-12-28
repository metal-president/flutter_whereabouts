import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PluginUtilities;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geofence/src/native/ios_platform.dart';
import 'package:whereabouts_geofence/src/native/native_geofencing.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

final class _Bridge implements GeofenceBridge {
  final log = <String>[];
  final receivers = <int, void Function(String)>{};
  final results = <BridgeRequest, String>{};
  int dispatcher = 0;
  int handler = 0;
  bool failAcknowledge = false;

  @override
  Future<String> request(BridgeRequest request, String? argument) {
    log.add('${request.name} $argument');
    return Future.value(results[request] ?? '{"code":0}');
  }

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) {
    log.add('start headless: $headless');
    receivers[receiver] = onEvent;
  }

  @override
  void stopReceiving(int receiver) {
    log.add('stop');
    receivers.remove(receiver);
  }

  @override
  void acknowledge(int seq) {
    if (failAcknowledge) throw StateError('no bridge');
    log.add('ack $seq');
  }

  @override
  void storeHandles(int dispatcher, int handler) {
    this.dispatcher = dispatcher;
    this.handler = handler;
    log.add('handles');
  }

  @override
  int handlerHandle() => handler;

  void send(int seq, String id, [String transition = 'enter']) {
    final event = jsonEncode({
      'seq': seq,
      'id': id,
      'transition': transition,
      'timestamp': 0,
    });
    for (final r in receivers.values.toList()) {
      r(event);
    }
  }
}

final class _Platform extends NativeGeofencing {
  _Platform(this.bridge);

  @override
  final _Bridge bridge;
}

final _handled = <String>[];

@pragma('vm:entry-point')
Future<void> _topLevelHandler(GeofenceEvent event) async {
  _handled.add('top ${event.id}');
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Bridge bridge;
  late _Platform platform;

  setUp(() {
    bridge = _Bridge();
    platform = _Platform(bridge);
    _handled.clear();
  });

  test('requests decode their results', () async {
    bridge.results[BridgeRequest.capabilities] = jsonEncode({
      'code': 0,
      'capabilities': {
        'unavailableReason': null,
        'maxGeofences': 100,
        'maxRadius': null,
        'supportsDwell': true,
        'requiresBackgroundPermission': true,
      },
    });
    expect((await platform.capabilities()).maxGeofences, 100);

    await platform.add([
      Geofence.circle(id: 'a', latitude: 1, longitude: 2, radius: 100),
    ]);
    await platform.remove(['a', 'b"']);
    await platform.removeAll();
    expect(bridge.log.skip(1), [
      startsWith('add [{"id":"a"'),
      r'remove ["a","b\""]',
      'removeAll null',
    ]);

    await platform.setRotation(GeofenceRotation.newest);
    expect(bridge.log.last, 'setRotation newest');
    bridge.results[BridgeRequest.rotation] = '{"code":0,"rotation":"none"}';
    expect(await platform.rotation(), GeofenceRotation.none);
    bridge.results[BridgeRequest.rotation] = '{"code":0,"rotation":"x"}';
    expect(await platform.rotation(), GeofenceRotation.nearest);

    bridge.results[BridgeRequest.add] = '{"code":3,"limit":100}';
    await expectLater(
      platform.add([
        Geofence.circle(id: 'a', latitude: 1, longitude: 2, radius: 100),
      ]),
      throwsA(isA<GeofenceLimitException>()),
    );
  });

  test('receives events while the stream has listeners', () async {
    final events = <String>[];
    final sub = platform.events.listen((e) => events.add(e.id));
    expect(bridge.log, ['start headless: false']);

    bridge.send(1, 'home');
    bridge.send(2, 'work', 'exit');
    await _settle();
    await _settle();
    expect(events, ['home', 'work']);
    expect(bridge.log, ['start headless: false', 'ack 1', 'ack 2']);

    await sub.cancel();
    expect(bridge.log.last, 'stop');
    expect(bridge.receivers, isEmpty);
  });

  test('runs the handler before the stream, then acknowledges', () async {
    final log = <String>[];
    await platform.setBackgroundHandler(_topLevelHandler);
    expect(bridge.handler, isNot(0));
    expect(bridge.dispatcher, isNot(0));
    final sub = platform.events.listen((e) => log.add('stream ${e.id}'));

    bridge.send(5, 'home');
    await _settle();
    await _settle();
    expect(_handled, ['top home']);
    expect(log, ['stream home']);
    expect(bridge.log.last, 'ack 5');

    // Still receiving for the handler after the listener leaves.
    await sub.cancel();
    expect(bridge.log.last, isNot('stop'));

    await platform.setBackgroundHandler(null);
    expect(bridge.handler, 0);
    expect(bridge.log.last, 'stop');
  });

  test('runs the stored handler when this isolate has none', () async {
    final first = _Platform(_Bridge());
    await first.setBackgroundHandler(_topLevelHandler);
    bridge.handler = first.bridge.handler;

    final sub = platform.events.listen((_) {});
    bridge.send(1, 'a');
    await _settle();
    await _settle();
    expect(_handled, ['top a']);
    await sub.cancel();
  });

  group('when the stored handler is not found', () {
    /// Runs [body] and returns what was reported.
    Future<List<FlutterErrorDetails>> reports(
      Future<void> Function() body,
    ) async {
      final errors = <FlutterErrorDetails>[];
      final before = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        await body();
      } finally {
        FlutterError.onError = before;
      }
      return errors;
    }

    // Of a function that no longer exists.
    setUp(() => bridge.handler = 987654321);

    test('the events still go to the listeners in the app', () async {
      final events = <String>[];
      final sub = platform.events.listen((e) => events.add(e.id));
      final errors = await reports(() async {
        bridge
          ..send(1, 'a')
          ..send(2, 'b');
        await pumpEventQueue();
      });
      expect(events, ['a', 'b']);
      expect(bridge.log, ['start headless: false', 'ack 1', 'ack 2']);
      expect('${errors.single.exception}', contains('was not found'));
      await sub.cancel();
    });

    test('a handler that the app sets handles the next events', () async {
      final sub = platform.events.listen((_) {});
      await reports(() async {
        bridge.send(1, 'a');
        await pumpEventQueue();
        await platform.setBackgroundHandler(_topLevelHandler);
        bridge.send(2, 'b');
        await pumpEventQueue();
      });
      expect(_handled, ['top b']);
      await sub.cancel();
    });

    test(
      'a handler set before the app listens gets the waiting events too',
      () async {
        final events = <String>[];
        await platform.setBackgroundHandler(_topLevelHandler);
        final sub = platform.events.listen((e) => events.add(e.id));
        final errors = await reports(() async {
          bridge.send(1, 'a');
          await pumpEventQueue();
        });
        expect(_handled, ['top a']);
        expect(events, ['a']);
        expect(errors, isEmpty);
        await sub.cancel();
      },
    );

    test('a handler that the app sets during the lookup is called', () async {
      final sub = platform.events.listen((_) {});
      await reports(() async {
        bridge.send(1, 'a');
        await Future<void>.value();
        await platform.setBackgroundHandler(_topLevelHandler);
        await pumpEventQueue();
      });
      expect(_handled, ['top a']);
      await sub.cancel();
    });

    for (final (name, next, handled) in [
      ('replaces', _topLevelHandler, ['top a']),
      ('removes', null, <String>[]),
    ]) {
      test('the stored handler is not called when the app $name it during the '
          'lookup', () async {
        bridge.handler = PluginUtilities.getCallbackHandle(_failingHandler)!
            .toRawHandle();
        final events = <String>[];
        final sub = platform.events.listen((e) => events.add(e.id));
        final errors = await reports(() async {
          bridge.send(1, 'a');
          await Future<void>.value();
          await platform.setBackgroundHandler(next);
          await pumpEventQueue();
        });
        expect(errors, isEmpty);
        expect(events, ['a']);
        expect(_handled, handled);
        await sub.cancel();
      });
    }

    test('an event is not handled twice when the app listens again during the '
        'lookup', () async {
      final events = <String>[];
      final sub = platform.events.listen((_) {});
      await reports(() async {
        bridge.send(1, 'a');
        await Future<void>.value();
        await sub.cancel();
        platform.events.listen((e) => events.add(e.id));
        // As the bridge does for a new receiver.
        bridge.send(1, 'a');
        await pumpEventQueue();
      });
      expect(events, ['a']);
      expect(bridge.log.where((l) => l.startsWith('ack')), ['ack 1']);
    });

    test('the background isolate keeps the events and ends', () async {
      platform.runInBackground();
      final errors = await reports(() async {
        bridge
          ..send(1, 'a')
          ..send(2, 'b');
        await pumpEventQueue();
      });
      expect(bridge.log, ['start headless: true', 'stop']);
      expect('${errors.single.exception}', contains('was not found'));
    });

    test('the background isolate keeps the events when the app removes the '
        'handler', () async {
      platform.runInBackground();
      bridge.handler = 0;
      final errors = await reports(() async {
        bridge.send(1, 'a');
        await pumpEventQueue();
      });
      expect(bridge.log, ['start headless: true', 'stop']);
      expect(errors, isEmpty);
    });
  });

  test('a failing handler still acknowledges the event', () async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previous);

    await platform.setBackgroundHandler(_failingHandler);
    bridge.send(9, 'x');
    await _settle();
    await _settle();
    expect(errors.single.exception, isA<StateError>());
    expect(bridge.log.last, 'ack 9');
    await platform.setBackgroundHandler(null);
  });

  test('the report of a failing handler contains no position', () async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previous);

    final events = <GeofenceEvent>[];
    final sub = platform.events.listen(events.add);
    await platform.setBackgroundHandler(_failingHandler);
    for (final r in bridge.receivers.values.toList()) {
      r(
        '{"seq":9,"id":"a","transition":"enter","timestamp":0,'
        '"location":{"latitude":35.6812,"longitude":139.7671,"timestamp":0}}',
      );
    }
    await _settle();
    await _settle();
    expect('${events.single}', contains('35.6812, 139.7671'));
    final report = errors.single;
    expect('${report.context}', 'while handling a geofence event');
    expect(report.toString(), isNot(contains('35.6812')));
    expect(report.toString(), isNot(contains('139.7671')));
    await platform.setBackgroundHandler(null);
    await sub.cancel();
  });

  test('every event is handled when FlutterError.onError throws', () async {
    final previous = FlutterError.onError;
    addTearDown(() => FlutterError.onError = previous);
    final uncaught = <Object>[];
    final events = <String>[];
    final sub = platform.events.listen((e) => events.add(e.id));
    await platform.setBackgroundHandler(_failingHandler);
    bridge.log.clear();
    FlutterError.onError = (_) => throw UnsupportedError('not ready');
    runZonedGuarded(() {
      bridge.send(1, 'a');
      bridge.send(2, 'b');
      bridge.send(3, 'c');
    }, (error, _) => uncaught.add(error));
    await pumpEventQueue();
    expect(events, ['a', 'b', 'c']);
    expect(bridge.log, ['ack 1', 'ack 2', 'ack 3']);
    // Not hidden either.
    expect(uncaught, List.filled(3, isA<UnsupportedError>()));
    await platform.setBackgroundHandler(null);
    await sub.cancel();
  });

  test('an event is handled when acknowledging the one before fails', () async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = previous);

    await platform.setBackgroundHandler(_topLevelHandler);
    bridge.failAcknowledge = true;
    bridge.send(1, 'a');
    await pumpEventQueue();
    bridge.failAcknowledge = false;
    bridge.send(2, 'b');
    await pumpEventQueue();
    expect(_handled, ['top a', 'top b']);
    expect(bridge.log.last, 'ack 2');
    expect(errors.single.exception, isA<StateError>());
    await platform.setBackgroundHandler(null);
  });

  test('an invalid event is acknowledged without handling', () async {
    final events = <GeofenceEvent>[];
    final sub = platform.events.listen(events.add);
    for (final r in bridge.receivers.values) {
      r('{"seq":4,"id":"a","transition":"nope","timestamp":0}');
    }
    await _settle();
    expect(events, isEmpty);
    expect(bridge.log.last, 'ack 4');
    await sub.cancel();
  });

  test('closures are refused as handlers', () async {
    await expectLater(
      platform.setBackgroundHandler((_) {}),
      throwsArgumentError,
    );
    expect(bridge.handler, 0);
  });

  test('the background isolate receives as headless', () {
    platform.runInBackground();
    expect(bridge.log, ['start headless: true']);
  });

  test('iOS refuses dwell times', () {
    expect(
      () => IosGeofencing().checkGeofences([
        Geofence.circle(
          id: 'a',
          latitude: 0,
          longitude: 0,
          radius: 100,
          dwell: const Duration(minutes: 1),
        ),
      ]),
      throwsA(isA<GeofenceUnsupportedException>()),
    );
  });
}

@pragma('vm:entry-point')
void _failingHandler(GeofenceEvent event) => throw StateError('boom');
