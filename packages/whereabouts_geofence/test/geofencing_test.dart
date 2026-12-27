import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geofence/testing.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

Geofence _circle(String id, {Duration? dwell}) => Geofence.circle(
  id: id,
  latitude: 35.68,
  longitude: 139.76,
  radius: 150,
  dwell: dwell,
);

GeofenceEvent _event(String id, GeofenceTransition t) =>
    GeofenceEvent(id: id, transition: t, timestamp: DateTime.utc(2026, 12, 1));

void main() {
  group('Geofence.circle', () {
    test('has defaults and value equality', () {
      final a = _circle('home');
      expect(a, isA<CircularGeofence>());
      expect(a.notifyOnEnter, isTrue);
      expect(a.notifyOnExit, isTrue);
      expect(a.initialTrigger, isFalse);
      expect(a.dwell, isNull);
      expect(a.exitCheck, const ExitCheck());
      expect(a.exitCheck.enabled, isTrue);
      expect(ExitCheck.off.enabled, isFalse);
      expect(ExitCheck.off.toString(), 'ExitCheck.off');
      expect(a, _circle('home'));
      expect(a.hashCode, _circle('home').hashCode);
      expect(a, isNot(_circle('work')));
      expect(a.toString(), contains('home'));
    });

    test('checks its arguments', () {
      Geofence make({
        String id = 'a',
        double latitude = 0,
        double longitude = 0,
        double radius = 100,
        bool enter = true,
        bool exit = true,
        Duration? dwell,
      }) => Geofence.circle(
        id: id,
        latitude: latitude,
        longitude: longitude,
        radius: radius,
        notifyOnEnter: enter,
        notifyOnExit: exit,
        dwell: dwell,
      );
      expect(() => make(id: ''), throwsArgumentError);
      expect(() => make(id: 'x' * 101), throwsArgumentError);
      expect(() => make(id: 'whereabouts_geofence:x'), throwsArgumentError);
      expect(make(id: 'x' * 100).id.length, 100);
      expect(() => make(latitude: 91), throwsRangeError);
      expect(() => make(latitude: double.nan), throwsRangeError);
      expect(() => make(longitude: -181), throwsRangeError);
      expect(() => make(radius: 0), throwsArgumentError);
      expect(() => make(radius: double.infinity), throwsArgumentError);
      expect(() => make(radius: double.nan), throwsArgumentError);
      expect(() => make(dwell: Duration.zero), throwsArgumentError);
      expect(() => make(enter: false, exit: false), throwsArgumentError);
      Geofence check(ExitCheck c) => Geofence.circle(
        id: 'a',
        latitude: 0,
        longitude: 0,
        radius: 100,
        exitCheck: c,
      );
      expect(() => check(const ExitCheck(margin: -1)), throwsArgumentError);
      expect(() => check(const ExitCheck(margin: 1001)), throwsArgumentError);
      expect(
        () => check(const ExitCheck(timeout: Duration(seconds: 4))),
        throwsArgumentError,
      );
      expect(
        () => check(const ExitCheck(timeout: Duration(seconds: 26))),
        throwsArgumentError,
      );
      expect(check(ExitCheck.off).exitCheck, ExitCheck.off);
      expect(
        make(
          enter: false,
          exit: false,
          dwell: const Duration(minutes: 1),
        ).dwell,
        const Duration(minutes: 1),
      );
    });
  });

  group('with the fake', () {
    late FakeGeofencing fake;

    setUp(() => GeofencingTesting.install(fake = FakeGeofencing()));
    tearDown(GeofencingTesting.reset);

    test('adds, replaces, lists and removes geofences', () async {
      await Geofencing.add(_circle('home'));
      await Geofencing.addAll([_circle('work'), _circle('gym')]);
      expect(fake.geofences.keys, unorderedEquals(['home', 'work', 'gym']));
      expect((await Geofencing.registered()).length, 3);

      await Geofencing.remove('gym');
      await Geofencing.removeAll(['work', 'unknown']);
      expect(fake.geofences.keys, ['home']);

      await Geofencing.removeAll();
      expect(await Geofencing.registered(), isEmpty);
    });

    test('registered returns an unmodifiable list', () async {
      await Geofencing.add(_circle('home'));
      final list = await Geofencing.registered();
      expect(() => list.add(_circle('x')), throwsUnsupportedError);
    });

    test('addAll refuses duplicate ids and does nothing when empty', () async {
      expect(
        () => Geofencing.addAll([_circle('a'), _circle('a')]),
        throwsArgumentError,
      );
      await Geofencing.addAll(const []);
      expect(fake.geofences, isEmpty);
    });

    test('add reports the limit, missing support and errors', () async {
      fake.capabilitiesValue = const GeofencingCapabilities(
        unavailableReason: null,
        maxGeofences: 2,
        systemLimit: 2,
        maxRadius: null,
        supportsDwell: false,
        requiresBackgroundPermission: true,
      );
      await Geofencing.addAll([_circle('a'), _circle('b')]);
      await expectLater(
        Geofencing.add(_circle('c')),
        throwsA(
          isA<GeofenceLimitException>().having((e) => e.limit, 'limit', 2),
        ),
      );
      // Replacing does not count twice.
      await Geofencing.add(_circle('a'));
      await expectLater(
        Geofencing.add(_circle('a', dwell: const Duration(minutes: 1))),
        throwsA(isA<GeofenceUnsupportedException>()),
      );

      fake.setAddError(
        const GeofencePermissionException(GeofencePermission.always, 'no'),
      );
      await expectLater(
        Geofencing.add(_circle('a')),
        throwsA(
          isA<GeofencePermissionException>().having(
            (e) => e.missing,
            'missing',
            GeofencePermission.always,
          ),
        ),
      );
    });

    test('add reports an unavailable platform', () async {
      fake.capabilitiesValue = const GeofencingCapabilities(
        unavailableReason: GeofenceUnavailableReason.playServicesUnavailable,
        maxGeofences: 0,
        systemLimit: 0,
        maxRadius: null,
        supportsDwell: false,
        requiresBackgroundPermission: false,
      );
      expect((await Geofencing.capabilities()).isAvailable, isFalse);
      await expectLater(
        Geofencing.add(_circle('a')),
        throwsA(
          isA<GeofenceUnavailableException>().having(
            (e) => e.reason,
            'reason',
            GeofenceUnavailableReason.playServicesUnavailable,
          ),
        ),
      );
    });

    test('rotation is kept and none enforces the system limit', () async {
      expect(await Geofencing.rotation(), GeofenceRotation.nearest);
      await Geofencing.setRotation(GeofenceRotation.newest);
      expect(await Geofencing.rotation(), GeofenceRotation.newest);
      expect(fake.rotationValue, GeofenceRotation.newest);

      fake.capabilitiesValue = const GeofencingCapabilities(
        unavailableReason: null,
        maxGeofences: 1000,
        systemLimit: 2,
        maxRadius: null,
        supportsDwell: true,
        requiresBackgroundPermission: true,
      );
      await Geofencing.addAll([_circle('a'), _circle('b'), _circle('c')]);
      await expectLater(
        Geofencing.setRotation(GeofenceRotation.none),
        throwsA(isA<GeofenceLimitException>()),
      );
      expect(await Geofencing.rotation(), GeofenceRotation.newest);
      await Geofencing.remove('c');
      await Geofencing.setRotation(GeofenceRotation.none);
      await expectLater(
        Geofencing.add(_circle('c')),
        throwsA(
          isA<GeofenceLimitException>().having((e) => e.limit, 'limit', 2),
        ),
      );
    });

    test('emit calls the handler, then the stream', () async {
      final log = <String>[];
      await Geofencing.setBackgroundHandler((event) async {
        log.add('handler ${event.id}');
      });
      final sub = Geofencing.events.listen((e) => log.add('stream ${e.id}'));
      await fake.emit(_event('home', GeofenceTransition.enter));
      expect(log, ['handler home', 'stream home']);
      await sub.cancel();

      await Geofencing.setBackgroundHandler(null);
      expect(fake.handler, isNull);
    });

    test('emit reports what the handler throws and goes on', () async {
      final previous = FlutterError.onError;
      final errors = <FlutterErrorDetails>[];
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previous);

      final events = <String>[];
      final sub = Geofencing.events.listen((e) => events.add(e.id));
      await Geofencing.setBackgroundHandler((_) async => throw StateError('a'));
      await fake.emit(_event('home', GeofenceTransition.enter));
      await Geofencing.setBackgroundHandler((_) => throw StateError('b'));
      await fake.emit(_event('work', GeofenceTransition.enter));
      expect(events, ['home', 'work']);
      expect(errors.map((e) => '${e.exception}'), [
        'Bad state: a',
        'Bad state: b',
      ]);
      expect(errors.first.library, 'whereabouts_geofence');
      await sub.cancel();
    });
  });

  group('exceptions', () {
    test('describe themselves', () {
      expect(
        const GeofencePermissionException(
          GeofencePermission.precise,
          'm',
        ).toString(),
        'GeofencePermissionException(precise): m',
      );
      expect(
        const GeofenceUnavailableException(
          GeofenceUnavailableReason.serviceDisabled,
          'm',
        ).toString(),
        'GeofenceUnavailableException(serviceDisabled): m',
      );
      expect(const GeofenceLimitException(20).message, contains('20'));
      expect(
        GeofenceTimeoutException(const Duration(seconds: 1)).message,
        contains('1000'),
      );
      expect(
        const GeofenceUnsupportedException('m').toString(),
        'GeofenceUnsupportedException: m',
      );
      expect(
        const GeofenceFailedException('m').toString(),
        'GeofenceFailedException: m',
      );
    });
  });
}
