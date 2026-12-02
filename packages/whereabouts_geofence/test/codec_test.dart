import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geofence/src/native/codec.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

void main() {
  test('geofences survive the round trip', () {
    final geofences = [
      Geofence.circle(
        id: 'home "1"',
        latitude: 35.68,
        longitude: 139.76,
        radius: 150.5,
        notifyOnExit: false,
        initialTrigger: true,
        dwell: const Duration(minutes: 5),
        exitCheck: const ExitCheck(
          margin: 30,
          timeout: Duration(seconds: 10),
          reportIfUnknown: false,
        ),
      ),
      Geofence.circle(id: 'work', latitude: -1, longitude: -2, radius: 200),
    ];
    final json = encodeGeofences(geofences);
    final decoded = jsonDecode(json) as List;
    expect(decoded.first, {
      'id': 'home "1"',
      'latitude': 35.68,
      'longitude': 139.76,
      'radius': 150.5,
      'enter': true,
      'exit': false,
      'initialTrigger': true,
      'dwellMillis': 300000,
      'exitCheck': {
        'margin': 30.0,
        'timeoutMillis': 10000,
        'reportIfUnknown': false,
      },
    });
    expect((decoded.last as Map)['exitCheck'], {
      'margin': 0.0,
      'timeoutMillis': 20000,
      'reportIfUnknown': true,
    });
    expect((decoded.last as Map)['dwellMillis'], -1);
    expect(decodeGeofences({'geofences': decoded}), geofences);
  });

  test('a dwell time under a millisecond is rounded up', () {
    final json = encodeGeofences([
      Geofence.circle(
        id: 'a',
        latitude: 0,
        longitude: 0,
        radius: 100,
        notifyOnEnter: false,
        notifyOnExit: false,
        dwell: const Duration(microseconds: 500),
      ),
      Geofence.circle(
        id: 'b',
        latitude: 0,
        longitude: 0,
        radius: 100,
        dwell: const Duration(microseconds: 1001),
      ),
    ]);
    final decoded = jsonDecode(json) as List;
    expect((decoded.first as Map)['dwellMillis'], 1);
    expect((decoded.last as Map)['dwellMillis'], 2);
  });

  test('invalid geofences are dropped', () {
    expect(
      decodeGeofences({
        'geofences': [
          {'id': 'a', 'latitude': 0, 'longitude': 0},
          {'id': '', 'latitude': 0, 'longitude': 0, 'radius': 1, 'enter': true},
          {'id': 'b', 'latitude': 0, 'longitude': 0, 'radius': 1},
          'x',
          {'id': 'c', 'latitude': 0, 'longitude': 0, 'radius': 1, 'exit': true},
        ],
      }).map((g) => g.id),
      ['c'],
    );
    expect(decodeGeofences({'geofences': 1}), isEmpty);
  });

  group('decodeResult', () {
    test('returns the object for ok', () {
      expect(decodeResult('{"code":0,"x":1}'), {'code': 0, 'x': 1});
    });

    test('throws the reported errors', () {
      expect(
        () => decodeResult('{"code":1,"missing":"precise"}'),
        throwsA(
          isA<GeofencePermissionException>().having(
            (e) => e.missing,
            'missing',
            GeofencePermission.precise,
          ),
        ),
      );
      expect(
        () => decodeResult('{"code":1}'),
        throwsA(
          isA<GeofencePermissionException>().having(
            (e) => e.missing,
            'missing',
            GeofencePermission.always,
          ),
        ),
      );
      expect(
        () => decodeResult(
          '{"code":2,"reason":"serviceDisabled","message":"off"}',
        ),
        throwsA(
          isA<GeofenceUnavailableException>()
              .having(
                (e) => e.reason,
                'reason',
                GeofenceUnavailableReason.serviceDisabled,
              )
              .having((e) => e.message, 'message', 'off'),
        ),
      );
      expect(
        () => decodeResult('{"code":3,"limit":20}'),
        throwsA(
          isA<GeofenceLimitException>().having((e) => e.limit, 'limit', 20),
        ),
      );
      expect(
        () => decodeResult('{"code":4}'),
        throwsA(isA<GeofenceTimeoutException>()),
      );
      expect(
        () => decodeResult('{"code":5,"message":"m"}'),
        throwsA(
          isA<GeofenceFailedException>().having((e) => e.message, 'm', 'm'),
        ),
      );
      expect(
        () => decodeResult('{"code":99}'),
        throwsA(isA<GeofenceFailedException>()),
      );
      expect(
        () => decodeResult('not json'),
        throwsA(isA<GeofenceFailedException>()),
      );
      expect(() => decodeResult('[]'), throwsA(isA<GeofenceFailedException>()));
    });
  });

  test('decodeCapabilities', () {
    expect(
      decodeCapabilities({
        'capabilities': {
          'unavailableReason': null,
          'maxGeofences': 20,
          'systemLimit': 20,
          'maxRadius': 1000.0,
          'supportsDwell': false,
          'requiresBackgroundPermission': true,
        },
      }),
      const GeofencingCapabilities(
        unavailableReason: null,
        maxGeofences: 20,
        systemLimit: 20,
        maxRadius: 1000,
        supportsDwell: false,
        requiresBackgroundPermission: true,
      ),
    );
    final c = decodeCapabilities({
      'capabilities': {
        'unavailableReason': 'playServicesUnavailable',
        'maxGeofences': 100,
        'maxRadius': null,
        'supportsDwell': true,
      },
    });
    expect(
      c.unavailableReason,
      GeofenceUnavailableReason.playServicesUnavailable,
    );
    expect(c.isAvailable, isFalse);
    expect(c.maxRadius, isNull);
    expect(c.requiresBackgroundPermission, isFalse);
    expect(
      () => decodeCapabilities({}),
      throwsA(isA<GeofenceFailedException>()),
    );
  });

  group('decodeEvent', () {
    test('reads an event with a location', () {
      final (:seq, :event) = decodeEvent(
        jsonEncode({
          'seq': 7,
          'id': 'home',
          'transition': 'exit',
          'timestamp': 1764547200000,
          'location': {
            'latitude': 35.0,
            'longitude': 139.0,
            'accuracy': 12.5,
            'timestamp': 1764547199000,
          },
        }),
      );
      expect(seq, 7);
      expect(
        event,
        GeofenceEvent(
          id: 'home',
          transition: GeofenceTransition.exit,
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            1764547200000,
            isUtc: true,
          ),
          location: GeofenceLocation(
            latitude: 35,
            longitude: 139,
            horizontalAccuracy: 12.5,
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              1764547199000,
              isUtc: true,
            ),
          ),
        ),
      );
    });

    test('drops invalid parts', () {
      final (seq: _, :event) = decodeEvent(
        '{"seq":1,"id":"a","transition":"dwell","timestamp":0,'
        '"location":{"latitude":95,"longitude":0,"timestamp":0}}',
      );
      expect(event!.transition, GeofenceTransition.dwell);
      expect(event.location, isNull);

      final noAccuracy = decodeEvent(
        '{"seq":1,"id":"a","transition":"enter","timestamp":0,'
        '"location":{"latitude":1,"longitude":2,"accuracy":null,'
        '"timestamp":0}}',
      ).event;
      expect(noAccuracy!.location!.horizontalAccuracy, isNull);
    });

    test('keeps the seq of an invalid event', () {
      final bad = decodeEvent('{"seq":3,"id":"a","transition":"x"}');
      expect(bad.seq, 3);
      expect(bad.event, isNull);
      expect(decodeEvent('nope'), (seq: null, event: null));
    });
  });
}
