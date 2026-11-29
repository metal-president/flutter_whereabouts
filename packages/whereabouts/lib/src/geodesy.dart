import 'dart:math' as math;

import 'position.dart';

// WGS 84 ellipsoid.
const double _a = 6378137.0;
const double _f = 1 / 298.257223563;
const double _b = _a * (1 - _f);

/// Mean earth radius (IUGG, (2a + b) / 3), for the spherical fallback.
const double _meanRadius = 6371008.8;

const double _deg = math.pi / 180;

/// The geodesic between two points: distance in meters and initial bearing
/// in degrees (0..360).
typedef Geodesic = ({double distance, double bearing});

/// Solves the inverse geodesic problem on the WGS 84 ellipsoid with
/// Vincenty's formulae (1975). The result is accurate to about 1 mm.
///
/// Vincenty's iteration does not converge for nearly antipodal points
/// (less than about 0.5° from exact antipodes). For those the great circle
/// on a sphere of the mean earth radius is used instead, which is within
/// 0.5% of the ellipsoidal distance.
Geodesic inverseGeodesic(Coordinates from, Coordinates to) {
  _check(from, 'a');
  _check(to, 'b');
  if (from.latitude == to.latitude && from.longitude == to.longitude) {
    return (distance: 0, bearing: 0);
  }
  return _vincenty(from, to) ?? _sphere(from, to);
}

void _check(Coordinates c, String name) {
  if (!(c.latitude >= -90 && c.latitude <= 90) ||
      !(c.longitude >= -180 && c.longitude <= 180)) {
    throw ArgumentError.value(c, name, 'latitude or longitude out of range');
  }
}

Geodesic? _vincenty(Coordinates from, Coordinates to) {
  final l = (to.longitude - from.longitude) * _deg;
  final u1 = math.atan((1 - _f) * math.tan(from.latitude * _deg));
  final u2 = math.atan((1 - _f) * math.tan(to.latitude * _deg));
  final sinU1 = math.sin(u1), cosU1 = math.cos(u1);
  final sinU2 = math.sin(u2), cosU2 = math.cos(u2);

  var lambda = l;
  double sinLambda,
      cosLambda,
      sinSigma,
      cosSigma,
      sigma,
      cosSqAlpha,
      cos2SigmaM;
  for (var i = 0; ; i++) {
    if (i == 200) return null;
    sinLambda = math.sin(lambda);
    cosLambda = math.cos(lambda);
    final t1 = cosU2 * sinLambda;
    final t2 = cosU1 * sinU2 - sinU1 * cosU2 * cosLambda;
    sinSigma = math.sqrt(t1 * t1 + t2 * t2);
    // Distinct points with sin σ = 0 are antipodal.
    if (sinSigma == 0) return null;
    cosSigma = sinU1 * sinU2 + cosU1 * cosU2 * cosLambda;
    sigma = math.atan2(sinSigma, cosSigma);
    final sinAlpha = cosU1 * cosU2 * sinLambda / sinSigma;
    cosSqAlpha = 1 - sinAlpha * sinAlpha;
    // On the equator cos²α = 0.
    cos2SigmaM = cosSqAlpha == 0
        ? 0
        : cosSigma - 2 * sinU1 * sinU2 / cosSqAlpha;
    final c = _f / 16 * cosSqAlpha * (4 + _f * (4 - 3 * cosSqAlpha));
    final previous = lambda;
    lambda =
        l +
        (1 - c) *
            _f *
            sinAlpha *
            (sigma +
                c *
                    sinSigma *
                    (cos2SigmaM +
                        c * cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)));
    if (lambda.abs() > math.pi) return null;
    if ((lambda - previous).abs() < 1e-12) break;
  }

  final uSq = cosSqAlpha * (_a * _a - _b * _b) / (_b * _b);
  final bigA =
      1 + uSq / 16384 * (4096 + uSq * (-768 + uSq * (320 - 175 * uSq)));
  final bigB = uSq / 1024 * (256 + uSq * (-128 + uSq * (74 - 47 * uSq)));
  final deltaSigma =
      bigB *
      sinSigma *
      (cos2SigmaM +
          bigB /
              4 *
              (cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM) -
                  bigB /
                      6 *
                      cos2SigmaM *
                      (-3 + 4 * sinSigma * sinSigma) *
                      (-3 + 4 * cos2SigmaM * cos2SigmaM)));
  final distance = _b * bigA * (sigma - deltaSigma);
  final alpha1 = math.atan2(
    cosU2 * sinLambda,
    cosU1 * sinU2 - sinU1 * cosU2 * cosLambda,
  );
  return (distance: distance, bearing: _normalize(alpha1 / _deg));
}

Geodesic _sphere(Coordinates from, Coordinates to) {
  final phi1 = from.latitude * _deg, phi2 = to.latitude * _deg;
  final dPhi = phi2 - phi1;
  final dLambda = (to.longitude - from.longitude) * _deg;
  final h =
      math.pow(math.sin(dPhi / 2), 2) +
      math.cos(phi1) * math.cos(phi2) * math.pow(math.sin(dLambda / 2), 2);
  final distance =
      2 * _meanRadius * math.asin(math.min(1.0, math.sqrt(h.toDouble())));
  final bearing = math.atan2(
    math.sin(dLambda) * math.cos(phi2),
    math.cos(phi1) * math.sin(phi2) -
        math.sin(phi1) * math.cos(phi2) * math.cos(dLambda),
  );
  return (distance: distance, bearing: _normalize(bearing / _deg));
}

double _normalize(double degrees) {
  final d = degrees % 360;
  // -0.0 % 360 is -0.0; 360 can come out of rounding.
  return d == 0 || d == 360 ? 0 : d;
}
