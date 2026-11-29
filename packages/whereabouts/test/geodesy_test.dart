import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';

double _dms(int d, int m, double s) => d + m / 60 + s / 3600;

void main() {
  group('distanceBetween and bearingBetween', () {
    test("Vincenty's (1975) Flinders Peak to Buninyong line", () {
      final flindersPeak = Coordinates(
        -_dms(37, 57, 3.72030),
        _dms(144, 25, 29.52440),
      );
      final buninyong = Coordinates(
        -_dms(37, 39, 10.15610),
        _dms(143, 55, 35.38390),
      );
      expect(
        Whereabouts.distanceBetween(flindersPeak, buninyong),
        closeTo(54972.271, 0.001),
      );
      expect(
        Whereabouts.bearingBetween(flindersPeak, buninyong),
        closeTo(_dms(306, 52, 5.37), 1e-5),
      );
    });

    test('one degree of longitude on the equator', () {
      const a = Coordinates(0, 0);
      const b = Coordinates(0, 1);
      // a * pi / 180 for the WGS 84 semi-major axis.
      expect(Whereabouts.distanceBetween(a, b), closeTo(111319.4908, 0.001));
      expect(Whereabouts.bearingBetween(a, b), closeTo(90, 1e-9));
      expect(Whereabouts.bearingBetween(b, a), closeTo(270, 1e-9));
    });

    test('equator to the north pole is the WGS 84 quarter meridian', () {
      const a = Coordinates(0, 0);
      const b = Coordinates(90, 0);
      expect(Whereabouts.distanceBetween(a, b), closeTo(10001965.7293, 0.001));
      expect(Whereabouts.bearingBetween(a, b), closeTo(0, 1e-9));
      expect(Whereabouts.bearingBetween(b, a), closeTo(180, 1e-9));
    });

    test('is symmetric in distance', () {
      const tokyo = Coordinates(35.6812, 139.7671);
      const osaka = Coordinates(34.7025, 135.4959);
      expect(
        Whereabouts.distanceBetween(tokyo, osaka),
        closeTo(Whereabouts.distanceBetween(osaka, tokyo), 1e-6),
      );
    });

    test('is 0 for the same point', () {
      const a = Coordinates(35.6812, 139.7671);
      expect(Whereabouts.distanceBetween(a, a), 0);
      expect(Whereabouts.bearingBetween(a, a), 0);
    });

    test('bearing stays in 0 (inclusive) to 360 (exclusive)', () {
      const center = Coordinates(10, 10);
      for (final (lat, lon) in [
        (11.0, 10.0),
        (10.0, 11.0),
        (9.0, 10.0),
        (10.0, 9.0),
        (11.0, 9.999999),
      ]) {
        final bearing = Whereabouts.bearingBetween(
          center,
          Coordinates(lat, lon),
        );
        expect(bearing, greaterThanOrEqualTo(0));
        expect(bearing, lessThan(360));
      }
    });

    test('exact antipodes fall back to the sphere, within 0.5%', () {
      const a = Coordinates(0, 0);
      const b = Coordinates(0, 180);
      // Half the WGS 84 meridian: the shortest path runs over a pole.
      const ellipsoidal = 20003931.4586;
      final distance = Whereabouts.distanceBetween(a, b);
      expect((distance - ellipsoidal).abs() / ellipsoidal, lessThan(0.005));
    });

    test('nearly antipodal points give a finite result', () {
      const a = Coordinates(0, 0);
      const b = Coordinates(0.5, 179.7);
      final distance = Whereabouts.distanceBetween(a, b);
      expect(distance, inInclusiveRange(19.9e6, 20.02e6));
      final bearing = Whereabouts.bearingBetween(a, b);
      expect(bearing, greaterThanOrEqualTo(0));
      expect(bearing, lessThan(360));
    });
  });
}
