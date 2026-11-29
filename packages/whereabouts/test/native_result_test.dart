import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/src/native/native_result.dart';
import 'package:whereabouts/whereabouts.dart';

const _nan = double.nan;
const _timeout = Duration(seconds: 15);

List<double> _values({
  double flags = 0,
  double floor = _nan,
  double speed = 1.5,
  double altitudeMsl = 40,
}) => [
  35.68, // latitude
  139.76, // longitude
  5, // horizontal accuracy
  1795946816000, // 2026-11-29T10:06:56Z
  80, // ellipsoidal altitude
  3, // its accuracy
  altitudeMsl,
  3, // its accuracy
  speed,
  0.5, // speed accuracy
  90, // heading
  10, // heading accuracy
  flags,
  floor,
];

Position? _decode(
  int code, {
  List<double>? values,
  String? text,
  bool ios = true,
}) => decodeNativeResult(
  (code: code, values: values, text: text),
  ios: ios,
  timeout: _timeout,
);

void main() {
  group('a position', () {
    test('has every value, in UTC', () {
      final p = _decode(NativeCode.position, values: _values())!;
      expect(p.latitude, 35.68);
      expect(p.longitude, 139.76);
      expect(p.horizontalAccuracy, 5);
      expect(p.timestamp, DateTime.utc(2026, 11, 29, 10, 6, 56));
      expect(p.timestamp.isUtc, isTrue);
      expect(p.ellipsoidalAltitude, 80);
      expect(p.ellipsoidalAltitudeAccuracy, 3);
      expect(p.altitudeMsl, 40);
      expect(p.altitudeMslAccuracy, 3);
      expect(p.speed, 1.5);
      expect(p.speedAccuracy, 0.5);
      expect(p.heading, 90);
      expect(p.headingAccuracy, 10);
      expect(p.isMocked, isFalse);
    });

    test('maps NaN to null', () {
      final p = _decode(
        NativeCode.position,
        values: _values(speed: _nan, altitudeMsl: _nan),
      )!;
      expect(p.speed, isNull);
      expect(p.altitudeMsl, isNull);
      expect(p.floor, isNull);
    });

    test('iOS: source information, accessory and floor', () {
      final known = _decode(
        NativeCode.position,
        values: _values(
          flags: (NativeFlag.sourceInformation | NativeFlag.accessory)
              .toDouble(),
          floor: 3,
        ),
        text: 'ignored',
      )!;
      expect(known.isFromAccessory, isTrue);
      expect(known.isMocked, isFalse);
      expect(known.floor, 3);
      expect(known.provider, isNull);

      final simulated = _decode(
        NativeCode.position,
        values: _values(
          flags: (NativeFlag.sourceInformation | NativeFlag.mocked).toDouble(),
        ),
      )!;
      expect(simulated.isMocked, isTrue);
      expect(simulated.isFromAccessory, isFalse);

      // Without source information, the accessory is unknown.
      final unknown = _decode(NativeCode.position, values: _values())!;
      expect(unknown.isFromAccessory, isNull);
    });

    test('Android: provider and mock flag, no iOS-only values', () {
      final p = _decode(
        NativeCode.position,
        values: _values(
          flags: (NativeFlag.mocked | NativeFlag.accessory).toDouble(),
          floor: 2,
        ),
        text: 'fused',
        ios: false,
      )!;
      expect(p.provider, 'fused');
      expect(p.isMocked, isTrue);
      expect(p.isFromAccessory, isNull);
      expect(p.floor, isNull);
    });
  });

  group('watch events', () {
    LocationEvent? event(int code, {List<double>? values, bool ios = true}) =>
        decodeWatchEvent((code: code, values: values, text: null), ios: ios);

    test('map to LocationEvent', () {
      expect(
        event(NativeCode.position, values: _values()),
        isA<PositionUpdate>().having(
          (e) => e.position.latitude,
          'latitude',
          35.68,
        ),
      );
      expect(event(NativeCode.paused), const Paused(PauseReason.automatic));
      expect(
        event(NativeCode.pausedBySystem),
        const Paused(PauseReason.system),
      );
      expect(event(NativeCode.resumed), const Resumed());
      expect(
        event(NativeCode.signalLost, values: [1795946816000]),
        SignalLost(DateTime.utc(2026, 11, 29, 10, 6, 56)),
      );
    });

    test('a position with invalid values is dropped', () {
      final values = _values()..[0] = 91;
      expect(event(NativeCode.position, values: values), isNull);
    });

    test('signal lost without a time uses now', () {
      final before = DateTime.now().toUtc();
      final e =
          event(NativeCode.signalLost, values: [double.nan]) as SignalLost;
      expect(e.since.isBefore(before), isFalse);
    });

    test('errors end the watch', () {
      expect(
        () => event(NativeCode.permissionMissing),
        throwsA(isA<PermissionMissingException>()),
      );
      expect(
        () => event(NativeCode.playServicesUnavailable, ios: false),
        throwsA(isA<UnavailableException>()),
      );
      expect(
        () => event(NativeCode.none),
        throwsA(isA<UnavailableException>()),
      );
      expect(() => event(99), throwsA(isA<UnavailableException>()));
    });
  });

  group('codes', () {
    test('no position known is null', () {
      expect(_decode(NativeCode.none), isNull);
    });

    test('map to exceptions', () {
      expect(
        () => _decode(NativeCode.permissionMissing),
        throwsA(isA<PermissionMissingException>()),
      );
      expect(
        () => _decode(NativeCode.missingUsageDescription),
        throwsA(
          isA<PermissionMissingException>().having(
            (e) => e.message,
            'message',
            contains('NSLocationWhenInUseUsageDescription'),
          ),
        ),
      );
      expect(
        () => _decode(NativeCode.serviceDisabled),
        throwsA(isA<ServiceDisabledException>()),
      );
      expect(
        () => _decode(NativeCode.noFix),
        throwsA(
          isA<LocationTimeoutException>().having(
            (e) => e.timeout,
            'timeout',
            _timeout,
          ),
        ),
      );
      expect(
        () => _decode(
          NativeCode.playServicesUnavailable,
          text: 'Google Play services: SERVICE_UPDATING',
          ios: false,
        ),
        throwsA(
          isA<UnavailableException>()
              .having(
                (e) => e.reason,
                'reason',
                UnavailableReason.playServicesUnavailable,
              )
              .having((e) => e.message, 'message', contains('UPDATING')),
        ),
      );
      expect(
        () => _decode(NativeCode.noProvider, ios: false),
        throwsA(
          isA<UnavailableException>().having(
            (e) => e.reason,
            'reason',
            UnavailableReason.noProvider,
          ),
        ),
      );
    });

    test('an iOS error carries the Core Location code', () {
      expect(
        () => _decode(NativeCode.error, values: [2, ...List.filled(13, _nan)]),
        throwsA(
          isA<UnavailableException>()
              .having((e) => e.reason, 'reason', UnavailableReason.other)
              .having((e) => e.message, 'message', contains('error 2')),
        ),
      );
    });

    test('an Android error carries its message', () {
      expect(
        () => _decode(NativeCode.error, text: 'boom', ios: false),
        throwsA(
          isA<UnavailableException>().having(
            (e) => e.message,
            'message',
            'boom',
          ),
        ),
      );
    });

    test('an unknown code or a short position is an error, not a crash', () {
      expect(() => _decode(42), throwsA(isA<UnavailableException>()));
      expect(
        () => _decode(NativeCode.position, values: [1, 2]),
        throwsA(isA<UnavailableException>()),
      );
    });

    test('a position with invalid values is an error, not a crash', () {
      final values = _values();
      for (final (index, value) in [
        (0, 91.0), // latitude
        (0, -180.0), // latitude of an invalid Core Location coordinate
        (1, double.nan), // longitude
        (2, -1.0), // horizontal accuracy: negative means invalid on iOS
        (2, double.infinity),
        (3, 1e17), // timestamp beyond what DateTime holds
        (3, double.nan),
      ]) {
        final broken = [...values]..[index] = value;
        expect(
          () => _decode(NativeCode.position, values: broken),
          throwsA(isA<UnavailableException>()),
          reason: 'value $value at $index',
        );
        // lastKnown treats it as no position.
        expect(
          decodeNativeResult(
            (code: NativeCode.position, values: broken, text: null),
            ios: true,
            timeout: Duration.zero,
            invalidAsNone: true,
          ),
          isNull,
        );
      }
    });

    test('infinite optional values are unknown', () {
      final values = _values(speed: double.infinity)..[13] = double.infinity;
      final p = _decode(NativeCode.position, values: values)!;
      expect(p.speed, isNull);
      expect(p.floor, isNull);
    });
  });
}
