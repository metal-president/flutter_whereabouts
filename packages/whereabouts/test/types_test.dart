import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';

Position _position({double latitude = 35.0, double? speed}) => Position(
  latitude: latitude,
  longitude: 139.0,
  horizontalAccuracy: 5,
  timestamp: DateTime.utc(2026, 11, 29, 9),
  altitudeMsl: 40,
  speed: speed,
  provider: 'fused',
);

// Compile-time checks: a missing case makes these switches fail to compile.
String _describeEvent(LocationEvent event) => switch (event) {
  PositionUpdate() => 'position',
  Paused(:final reason) => 'paused ${reason.name}',
  Resumed() => 'resumed',
  SignalLost() => 'signal lost',
  ServiceDisabled() => 'service disabled',
  ServiceEnabled() => 'service enabled',
};

String _describeError(WhereaboutsException error) => switch (error) {
  PermissionMissingException() => 'permission',
  ServiceDisabledException() => 'service',
  LocationTimeoutException(:final timeout) => 'timeout $timeout',
  UnavailableException(:final reason) => 'unavailable ${reason.name}',
};

void main() {
  group('Position', () {
    test('is equal when every field is equal', () {
      expect(_position(), _position());
      expect(_position().hashCode, _position().hashCode);
      expect(_position(), isNot(_position(latitude: 35.1)));
      expect(_position(), isNot(_position(speed: 1)));
    });

    test('stores the timestamp in UTC', () {
      final local = DateTime(2026, 11, 29, 18);
      final p = Position(
        latitude: 0,
        longitude: 0,
        horizontalAccuracy: 1,
        timestamp: local,
      );
      expect(p.timestamp.isUtc, isTrue);
      expect(p.timestamp, local.toUtc());
    });

    test('rejects out-of-range coordinates', () {
      expect(() => _position(latitude: 91), throwsRangeError);
      expect(
        () => Position(
          latitude: 0,
          longitude: double.nan,
          horizontalAccuracy: 1,
          timestamp: DateTime.utc(2026),
        ),
        throwsRangeError,
      );
    });

    test('toString shows the reported values only', () {
      final s = _position().toString();
      expect(s, contains('35.0, 139.0'));
      expect(s, contains('altitudeMsl: 40.0'));
      expect(s, contains('provider: fused'));
      expect(s, isNot(contains('speed')));
      expect(s, isNot(contains('floor')));
    });

    test('coordinates', () {
      expect(_position().coordinates, const Coordinates(35.0, 139.0));
    });
  });

  group('LocationEvent', () {
    test('covers every subclass in a switch', () {
      expect(_describeEvent(PositionUpdate(_position())), 'position');
      expect(
        _describeEvent(const Paused(PauseReason.automatic)),
        'paused automatic',
      );
      expect(_describeEvent(const Resumed()), 'resumed');
      expect(_describeEvent(SignalLost(DateTime.utc(2026))), 'signal lost');
      expect(_describeEvent(const ServiceDisabled()), 'service disabled');
      expect(_describeEvent(const ServiceEnabled()), 'service enabled');
    });

    test('has value equality', () {
      expect(PositionUpdate(_position()), PositionUpdate(_position()));
      expect(
        const Paused(PauseReason.system),
        const Paused(PauseReason.system),
      );
      expect(
        const Paused(PauseReason.system),
        isNot(const Paused(PauseReason.automatic)),
      );
      expect(SignalLost(DateTime.utc(2026)), SignalLost(DateTime.utc(2026)));
      expect(const ServiceDisabled(), isNot(const ServiceEnabled()));
    });
  });

  group('WhereaboutsException', () {
    test('covers every subclass in a switch', () {
      expect(_describeError(const PermissionMissingException()), 'permission');
      expect(_describeError(const ServiceDisabledException()), 'service');
      expect(
        _describeError(LocationTimeoutException(const Duration(seconds: 1))),
        'timeout 0:00:01.000000',
      );
      expect(
        _describeError(
          const UnavailableException(
            UnavailableReason.playServicesUnavailable,
            'disconnected',
          ),
        ),
        'unavailable playServicesUnavailable',
      );
    });
  });

  group('WatchSettings', () {
    test('has value equality and copyWith', () {
      const s = WatchSettings();
      expect(s, const WatchSettings());
      expect(s.copyWith(distanceFilter: 10), isNot(s));
      expect(s.copyWith(distanceFilter: 10).distanceFilter, 10);
      expect(
        s.copyWith(ios: const IosWatchSettings(pausesAutomatically: false)),
        const WatchSettings(ios: IosWatchSettings(pausesAutomatically: false)),
      );
    });

    test('validate rejects out-of-range values', () {
      expect(
        () => const WatchSettings(distanceFilter: -1).validate(),
        throwsArgumentError,
      );
      expect(
        () => const WatchSettings(distanceFilter: double.nan).validate(),
        throwsArgumentError,
      );
      expect(
        () => const WatchSettings(interval: Duration.zero).validate(),
        throwsArgumentError,
      );
      expect(
        () => const WatchSettings(
          android: AndroidWatchSettings(maxUpdateDelay: Duration(seconds: -1)),
        ).validate(),
        throwsArgumentError,
      );
      const WatchSettings().validate();
    });
  });
}
