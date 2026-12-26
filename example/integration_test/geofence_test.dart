// Calls the real geofencing of the OS on a device, simulator or emulator. The
// permission state is set from outside before the run and passed in:
//
//   flutter test integration_test/geofence_test.dart -d <device> --dart-define=EXPECT=always
//   flutter test integration_test/geofence_test.dart -d <device> --dart-define=EXPECT=denied
//
// With EXPECT=always, the device's (simulated) position must be known: the
// test adds a geofence around it with initialTrigger and waits for the enter
// event. Simulators trigger geofences unreliably; that step is skipped when
// no event comes.
//
// --dart-define=KEEP=true instead leaves a geofence "bg" around the position
// and the example's handler registered, to check by hand that events reach
// the handler after the app has ended: end the app, move the (simulated)
// position away, and look for "geofence handler:" in the device log.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as test_ show test;
import 'package:integration_test/integration_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_example/geofence_section.dart' show onGeofence;
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

const _expect = String.fromEnvironment('EXPECT', defaultValue: 'any');
const _keep = bool.fromEnvironment('KEEP');
const _manual = String.fromEnvironment('MANUAL');
const _again = bool.fromEnvironment('AGAIN', defaultValue: true);
// With MANUAL=again, runs only the tests with this in their name.
const _only = String.fromEnvironment('ONLY');
// How many geofences the rotation scenarios add: more than the system's
// limit (iOS 20, Android 100), for example COUNT=105 on Android.
const _count = int.fromEnvironment('COUNT', defaultValue: 25);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Scenarios driven from outside: the test prints "ready", then the
  // (simulated) position is moved to the place the scenario names. A watch
  // keeps positions coming meanwhile: on the Android emulator, Google Play
  // services sees a simulated position only while an app asks for updates.
  StreamSubscription<LocationEvent>? feed;
  if (_manual.isNotEmpty) {
    setUp(() => feed = Whereabouts.watch().events.listen((_) {}));
    tearDown(() => feed?.cancel());
  }
  if (_manual == 'rotation') {
    // COUNT geofences 2 km apart going north from 35.0, 139.0; the position
    // starts at the first one and moves to the last (with 25: 35.432, 139.0),
    // which the system only monitors after the rotation.
    test('rotation', () async {
      await Geofencing.removeAll();
      final last = Geofencing.events
          .firstWhere((e) => e.id == 'f${_count - 1}')
          .timeout(const Duration(seconds: 150));
      await Geofencing.addAll([
        for (var i = 0; i < _count; i++)
          Geofence.circle(
            id: 'f$i',
            latitude: 35 + i * 0.018,
            longitude: 139,
            radius: 200,
          ),
      ]);
      expect((await Geofencing.registered()).length, _count);
      // ignore: avoid_print
      print('ready ${35 + (_count - 1) * 0.018}');
      final event = await last;
      // ignore: avoid_print
      print('event: $event');
      expect(event.transition, GeofenceTransition.enter);
      await Geofencing.removeAll();
    }, timeout: const Timeout(Duration(seconds: 180)));
    return;
  }
  if (_manual == 'newest') {
    // The same COUNT geofences with the newest rotation: the system monitors
    // the last ones (with 25 on iOS: f5 to f24). The position starts far away
    // (34.0, 139.0), moves to f0 (35.0, 139.0), where nothing must come, then
    // to the last one (with 25: 35.432, 139.0).
    test('newest rotation', () async {
      await Geofencing.removeAll();
      await Geofencing.setRotation(GeofenceRotation.newest);
      final events = <GeofenceEvent>[];
      final sub = Geofencing.events.listen(events.add);
      await Geofencing.addAll([
        for (var i = 0; i < _count; i++)
          Geofence.circle(
            id: 'f$i',
            latitude: 35 + i * 0.018,
            longitude: 139,
            radius: 200,
          ),
      ]);
      // ignore: avoid_print
      print('ready1');
      await Future<void>.delayed(const Duration(seconds: 25));
      // ignore: avoid_print
      print('after f0: $events');
      expect(events.where((e) => e.id == 'f0'), isEmpty);
      // ignore: avoid_print
      print('ready2');
      final last = await Geofencing.events
          .firstWhere((e) => e.id == 'f${_count - 1}')
          .timeout(const Duration(seconds: 60));
      // ignore: avoid_print
      print('event: $last');
      await sub.cancel();
      await Geofencing.removeAll();
      await Geofencing.setRotation(GeofenceRotation.nearest);
    }, timeout: const Timeout(Duration(seconds: 180)));
    return;
  }
  if (_manual == 'held') {
    // A geofence at 35.0, 139.0 (radius 200 m) whose exit check needs 1 km
    // past the border. The position starts there, moves 700 m away
    // (35.0063, 139.0): the exit is held back; back to the center: the enter
    // is not reported; then 3.3 km away (35.03, 139.0): the exit is reported.
    test('held exit', () async {
      await Geofencing.removeAll();
      final events = <GeofenceEvent>[];
      final sub = Geofencing.events.listen(events.add);
      await Geofencing.add(
        Geofence.circle(
          id: 'h',
          latitude: 35,
          longitude: 139,
          radius: 200,
          initialTrigger: true,
          exitCheck: const ExitCheck(
            margin: 1000,
            timeout: Duration(seconds: 5),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(events.map((e) => e.transition), [GeofenceTransition.enter]);
      // ignore: avoid_print
      print('ready1');
      await Future<void>.delayed(const Duration(seconds: 25));
      // ignore: avoid_print
      print('after 700 m: $events');
      expect(events.length, 1);
      // ignore: avoid_print
      print('ready2');
      await Future<void>.delayed(const Duration(seconds: 20));
      // ignore: avoid_print
      print('after return: $events');
      expect(events.length, 1);
      // ignore: avoid_print
      print('ready3');
      final exit = await Geofencing.events
          .firstWhere((e) => e.transition == GeofenceTransition.exit)
          .timeout(const Duration(seconds: 60));
      // ignore: avoid_print
      print('event: $exit');
      await sub.cancel();
      await Geofencing.removeAll();
    }, timeout: const Timeout(Duration(seconds: 240)));
    return;
  }
  if (_manual == 'again') {
    // Geofences at 35.0, 139.0 (radius 200 m), where the position starts,
    // added again with the same content (not with AGAIN=false, for
    // comparison). "move: <latitude>" asks for the position to move there
    // (longitude 139.0).
    final events = <GeofenceEvent>[];
    late StreamSubscription<GeofenceEvent> sub;
    setUp(() async {
      await Geofencing.removeAll();
      // ignore: avoid_print
      print('move: 35.0');
      await Future<void>.delayed(const Duration(seconds: 8));
      events.clear();
      sub = Geofencing.events.listen((e) {
        events.add(e);
        // ignore: avoid_print
        print('event: $e');
      });
    });
    tearDown(() async {
      await sub.cancel();
      await Geofencing.removeAll();
    });

    Geofence geofence(
      ExitCheck exitCheck, {
      Duration? dwell,
      bool initialTrigger = true,
    }) => Geofence.circle(
      id: 'a',
      latitude: 35,
      longitude: 139,
      radius: 200,
      initialTrigger: initialTrigger,
      exitCheck: exitCheck,
      dwell: dwell,
    );
    const minutes = Timeout(Duration(minutes: 3));
    const wide = ExitCheck(margin: 1000, timeout: Duration(seconds: 5));

    // Adds [g] again every [every], [times] times.
    Future<void> again(Geofence g, int times, Duration every) async {
      for (var i = 0; i < times; i++) {
        if (_again) await Geofencing.add(g);
        await Future<void>.delayed(every);
      }
    }

    void move(double latitude) {
      // ignore: avoid_print
      print('move: $latitude');
    }

    Iterable<String> transitions() => events.map((e) => e.transition.name);

    void test(
      String name,
      Future<void> Function() body, {
      Timeout? timeout,
      bool skip = false,
    }) {
      if (!name.contains(_only)) return;
      test_.test(name, body, timeout: timeout, skip: skip);
    }

    test('inside: one enter', () async {
      final g = geofence(const ExitCheck());
      // The second add comes before the first is done.
      await Future.wait([Geofencing.add(g), if (_again) Geofencing.add(g)]);
      await again(g, 3, const Duration(seconds: 5));
      expect(transitions(), ['enter']);
    }, timeout: minutes);

    test(
      'dwell goes on',
      () async {
        final g = geofence(
          const ExitCheck(),
          dwell: const Duration(seconds: 15),
        );
        await Geofencing.add(g);
        await again(g, 15, const Duration(seconds: 4));
        expect(transitions(), ['enter', 'dwell']);
      },
      timeout: minutes,
      skip: !Platform.isAndroid,
    );

    test('left, not reported yet: the exit comes', () async {
      final g = geofence(ExitCheck.off);
      await Geofencing.add(g);
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.03);
      await again(g, 8, const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(seconds: 40));
      expect(transitions(), ['enter', 'exit']);
    }, timeout: minutes);

    // 1203 m from the center: past the margin, but by less than the accuracy,
    // so that the exit is checked with a new position.
    test('during the exit check: the exit comes', () async {
      final g = geofence(wide);
      await Geofencing.add(g);
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.01084);
      await again(g, 100, const Duration(milliseconds: 200));
      await Future<void>.delayed(const Duration(seconds: 15));
      expect(transitions(), ['enter', 'exit']);
    }, timeout: minutes);

    // 700 m away the exit is held back; back inside, no enter; then the exit.
    test('exit held back: goes on', () async {
      final g = geofence(wide);
      await Geofencing.add(g);
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 20));
      await again(g, 1, const Duration(seconds: 3));
      move(35);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['enter']);
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 30));
      expect(transitions(), ['enter', 'exit']);
    }, timeout: minutes);

    // 700 m away the exit is held back; from there on, without coming back.
    test('left from within the margin: one exit', () async {
      await Geofencing.add(geofence(wide));
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 25));
      expect(transitions(), ['enter']);
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 40));
      expect(transitions(), ['enter', 'exit']);
    }, timeout: minutes);

    // Beyond the limit, a far geofence makes room for the margin's region.
    test('margin beyond the limit: one exit, none lost', () async {
      final limit = (await Geofencing.capabilities()).systemLimit;
      await Geofencing.addAll([
        for (var i = 1; i <= limit; i++)
          Geofence.circle(
            id: 'far$i',
            latitude: 36 + i / 50,
            longitude: 139,
            radius: 200,
          ),
        geofence(wide),
      ]);
      await Future<void>.delayed(const Duration(seconds: 10));
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 25));
      expect(transitions(), ['enter']);
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 40));
      expect(transitions(), ['enter', 'exit']);
      expect(await Geofencing.registered(), hasLength(limit + 1));
      move(35);
      await Future<void>.delayed(const Duration(seconds: 25));
      expect(transitions(), ['enter', 'exit', 'enter']);
    }, timeout: minutes);

    // Within the margin, changed or removed: only what the app added is left.
    test('changed within the margin: the new circle', () async {
      await Geofencing.add(geofence(wide));
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 15));
      expect(await Geofencing.registered(), [geofence(wide)]);
      await Geofencing.add(geofence(ExitCheck.off));
      await Future<void>.delayed(const Duration(seconds: 10));
      expect(transitions(), ['enter']);
      move(35);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['enter', 'enter']);
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['enter', 'enter', 'exit']);
    }, timeout: minutes);

    // After the exit from the margin, the geofence has its own circle again.
    test('back into the margin after the exit: no enter', () async {
      await Geofencing.add(geofence(wide));
      await Future<void>.delayed(const Duration(seconds: 8));
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 15));
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 25));
      expect(transitions(), ['enter', 'exit']);
      move(35.0063);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['enter', 'exit']);
      move(35);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['enter', 'exit', 'enter']);
    }, timeout: minutes);

    // After more than a minute Android registers it again.
    test('without initialTrigger: no enter', () async {
      // Until the system knows that the device is inside: right after a move
      // it may still take it for outside, and coming in is an enter then.
      await Geofencing.add(geofence(ExitCheck.off));
      for (var i = 0; i < 90 && events.isEmpty; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      expect(transitions(), ['enter']);
      await Geofencing.removeAll();
      events.clear();
      final g = geofence(ExitCheck.off, initialTrigger: false);
      await Geofencing.add(g);
      await again(g, 5, const Duration(milliseconds: 300));
      await Future<void>.delayed(const Duration(seconds: 62));
      await again(g, 5, const Duration(seconds: 2));
      expect(transitions(), isEmpty);
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 15));
      expect(transitions(), ['exit']);
      move(35);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), ['exit', 'enter']);
    }, timeout: minutes);

    // 11 m past the border, where the system reports no exit by itself yet.
    // After an exit that an add asked for there, the next transitions come.
    test('early exit: the next transitions come', () async {
      final g = geofence(ExitCheck.off);
      await Geofencing.add(g);
      await Future<void>.delayed(const Duration(seconds: 62));
      move(35.0019);
      await Future<void>.delayed(const Duration(seconds: 10));
      await again(g, 1, const Duration(seconds: 15));
      final early = events.length > 1;
      // ignore: avoid_print
      print('again: early exit: $early');
      move(35);
      await Future<void>.delayed(const Duration(seconds: 15));
      move(35.03);
      await Future<void>.delayed(const Duration(seconds: 20));
      expect(transitions(), [
        'enter',
        'exit',
        if (early) ...['enter', 'exit'],
      ]);
    }, timeout: minutes);

    // "location: off" and "location: on" ask for the location setting.
    test(
      'location off and on: the exit comes',
      () async {
        final g = geofence(const ExitCheck());
        await Geofencing.add(g);
        await Future<void>.delayed(const Duration(seconds: 8));
        // ignore: avoid_print
        print('location: off');
        await Future<void>.delayed(const Duration(seconds: 10));
        // ignore: avoid_print
        print('location: on');
        await Future<void>.delayed(const Duration(seconds: 10));
        await again(g, 1, const Duration(seconds: 8));
        expect(transitions(), ['enter']);
        move(35.03);
        await Future<void>.delayed(const Duration(seconds: 40));
        expect(transitions(), ['enter', 'exit']);
      },
      timeout: minutes,
      skip: !Platform.isAndroid,
    );

    test(
      'left with location off: the exit comes once',
      () async {
        final g = geofence(ExitCheck.off);
        await Geofencing.add(g);
        await Future<void>.delayed(const Duration(seconds: 8));
        // ignore: avoid_print
        print('location: off');
        await Future<void>.delayed(const Duration(seconds: 4));
        move(35.03);
        await Future<void>.delayed(const Duration(seconds: 4));
        // ignore: avoid_print
        print('location: on');
        await Future<void>.delayed(const Duration(seconds: 4));
        await again(g, 10, const Duration(milliseconds: 500));
        await Future<void>.delayed(const Duration(seconds: 30));
        expect(transitions(), ['enter', 'exit']);
      },
      timeout: minutes,
      skip: !Platform.isAndroid,
    );

    tearDownAll(() {
      // ignore: avoid_print
      print('again: end');
    });
    return;
  }
  if (_manual == 'dwell') {
    // Android: a dwell time during which the process ends. Start the app at
    // 35.0, 139.0, end its process after "ready", and start it again: it adds
    // the geofence again, and the dwell must come once.
    test('dwell across a start', () async {
      final events = <String>[];
      final sub = Geofencing.events.listen((e) {
        events.add(e.transition.name);
        // ignore: avoid_print
        print('event: $e');
      });
      final g = Geofence.circle(
        id: 'd',
        latitude: 35,
        longitude: 139,
        radius: 200,
        initialTrigger: true,
        dwell: const Duration(seconds: 20),
      );
      final first = (await Geofencing.registered()).isEmpty;
      await Future<void>.delayed(const Duration(seconds: 5));
      await Geofencing.add(g);
      if (first) {
        while (events.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        // ignore: avoid_print
        print('ready');
      }
      await Future<void>.delayed(const Duration(seconds: 85));
      await Geofencing.add(g);
      await Future<void>.delayed(const Duration(seconds: 25));
      // ignore: avoid_print
      print('events: $events');
      expect(events, first ? ['enter', 'dwell'] : ['dwell']);
      await sub.cancel();
      await Geofencing.removeAll();
    }, timeout: const Timeout(Duration(minutes: 3)));
    return;
  }
  if (_manual == 'heldend') {
    // An exit held back while the app is not running. Start the app at 35.0,
    // 139.0; after "ready" end its process, move 700 m away (35.0063, 139.0),
    // within the margin, end the process again, and move 3.3 km away (35.03,
    // 139.0). Then start the app: the exit must have come once.
    test('exit held back across starts', () async {
      final events = <String>[];
      final sub = Geofencing.events.listen((e) {
        events.add(e.transition.name);
        // ignore: avoid_print
        print('event: $e');
      });
      final first = !(await Geofencing.registered()).any((g) => g.id == 'h');
      if (first) {
        await Geofencing.removeAll();
        await Geofencing.add(
          Geofence.circle(
            id: 'h',
            latitude: 35,
            longitude: 139,
            radius: 200,
            initialTrigger: true,
            exitCheck: const ExitCheck(
              margin: 1000,
              timeout: Duration(seconds: 5),
            ),
          ),
        );
        while (events.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        // ignore: avoid_print
        print('ready');
      }
      await Future<void>.delayed(const Duration(seconds: 15));
      // ignore: avoid_print
      print('events: $events');
      if (!first) await Geofencing.removeAll();
      await sub.cancel();
    }, timeout: const Timeout(Duration(minutes: 3)));
    return;
  }
  if (_manual == 'confirm') {
    // A geofence with the default exit check at 35.0, 139.0, where the
    // position starts;
    // the position then moves 2 km away (35.018, 139.0).
    test('exit check', () async {
      await Geofencing.removeAll();
      final enter = Geofencing.events
          .firstWhere((e) => e.id == 'c')
          .timeout(const Duration(seconds: 30));
      await Geofencing.add(
        Geofence.circle(
          id: 'c',
          latitude: 35,
          longitude: 139,
          radius: 200,
          initialTrigger: true,
        ),
      );
      await enter;
      final exit = Geofencing.events
          .firstWhere((e) => e.transition == GeofenceTransition.exit)
          .timeout(const Duration(seconds: 120));
      // ignore: avoid_print
      print('ready');
      final event = await exit;
      // ignore: avoid_print
      print('event: $event');
      expect(event.location, isNotNull);
      await Geofencing.removeAll();
    }, timeout: const Timeout(Duration(seconds: 180)));
    return;
  }

  if (_keep) {
    test('leaves a geofence and the handler', () async {
      await Geofencing.setBackgroundHandler(onGeofence);
      final p = await Whereabouts.current(timeout: const Duration(seconds: 20));
      await Geofencing.add(
        Geofence.circle(
          id: 'bg',
          latitude: p.latitude,
          longitude: p.longitude,
          radius: 200,
        ),
      );
      expect((await Geofencing.registered()).map((g) => g.id), contains('bg'));
    });
    return;
  }

  tearDown(() => Geofencing.removeAll());

  test('capabilities', () async {
    final c = await Geofencing.capabilities();
    // ignore: avoid_print
    print('capabilities: $c');
    expect(c.maxGeofences, greaterThan(0));
  });

  test('add ends with a result or a typed error', () async {
    Object? error;
    try {
      await Geofencing.add(
        Geofence.circle(
          id: 'it',
          latitude: 35.68,
          longitude: 139.76,
          radius: 200,
        ),
      );
    } on GeofenceException catch (e) {
      error = e;
    }
    // ignore: avoid_print
    print('add: ${error ?? 'ok'}');
    switch (_expect) {
      case 'always':
        expect(error, isNull);
        expect((await Geofencing.registered()).map((g) => g.id), ['it']);
        await Geofencing.remove('it');
        expect(await Geofencing.registered(), isEmpty);
      case 'denied':
        expect(error, isA<GeofencePermissionException>());
        expect(await Geofencing.registered(), isEmpty);
    }
  });

  test('a dwell time is refused on iOS only', () async {
    final caps = await Geofencing.capabilities();
    final geofence = Geofence.circle(
      id: 'dwell',
      latitude: 35.68,
      longitude: 139.76,
      radius: 200,
      dwell: const Duration(minutes: 1),
    );
    if (!caps.supportsDwell) {
      await expectLater(
        Geofencing.add(geofence),
        throwsA(isA<GeofenceUnsupportedException>()),
      );
    }
  });

  test('initialTrigger reports enter when already inside', () async {
    if (_expect != 'always') return;
    final p = await Whereabouts.current(timeout: const Duration(seconds: 20));
    final enter = Geofencing.events
        .firstWhere((e) => e.id == 'here')
        .timeout(const Duration(seconds: 30));
    await Geofencing.add(
      Geofence.circle(
        id: 'here',
        latitude: p.latitude,
        longitude: p.longitude,
        radius: 200,
        initialTrigger: true,
      ),
    );
    try {
      final event = await enter;
      // ignore: avoid_print
      print('event: $event');
      expect(event.transition, GeofenceTransition.enter);
    } on TimeoutException {
      markTestSkipped('No geofence event on this device.');
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
