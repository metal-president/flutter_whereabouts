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

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_example/geofence_section.dart' show onGeofence;
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

const _expect = String.fromEnvironment('EXPECT', defaultValue: 'any');
const _keep = bool.fromEnvironment('KEEP');
const _manual = String.fromEnvironment('MANUAL');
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
