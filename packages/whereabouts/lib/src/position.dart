import 'package:meta/meta.dart';

/// A point on the WGS 84 ellipsoid, in degrees.
@immutable
final class Coordinates {
  /// Creates coordinates. [latitude] must be in -90..90 and [longitude] in
  /// -180..180.
  const Coordinates(this.latitude, this.longitude)
    : assert(latitude >= -90 && latitude <= 90, 'latitude out of range'),
      assert(longitude >= -180 && longitude <= 180, 'longitude out of range');

  /// Latitude in degrees, positive north of the equator.
  final double latitude;

  /// Longitude in degrees, positive east of Greenwich.
  final double longitude;

  @override
  bool operator ==(Object other) =>
      other is Coordinates &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => 'Coordinates($latitude, $longitude)';
}

/// A position reported by the device.
///
/// Values the device did not report are null. Accuracies are in meters,
/// except [headingAccuracy], which is in degrees. Android and the web define
/// them at 68% confidence; iOS states it for the vertical accuracy only.
@immutable
final class Position {
  /// Creates a position. [timestamp] is stored in UTC.
  Position({
    required this.latitude,
    required this.longitude,
    required this.horizontalAccuracy,
    required DateTime timestamp,
    this.ellipsoidalAltitude,
    this.ellipsoidalAltitudeAccuracy,
    this.altitudeMsl,
    this.altitudeMslAccuracy,
    this.speed,
    this.speedAccuracy,
    this.heading,
    this.headingAccuracy,
    this.isMocked = false,
    this.provider,
    this.isFromAccessory,
    this.floor,
  }) : timestamp = timestamp.toUtc() {
    if (!(latitude >= -90 && latitude <= 90)) {
      throw RangeError.range(latitude, -90, 90, 'latitude');
    }
    if (!(longitude >= -180 && longitude <= 180)) {
      throw RangeError.range(longitude, -180, 180, 'longitude');
    }
  }

  /// Latitude in degrees (WGS 84), positive north of the equator.
  final double latitude;

  /// Longitude in degrees (WGS 84), positive east of Greenwich.
  final double longitude;

  /// Accuracy of [latitude] and [longitude], in meters.
  final double horizontalAccuracy;

  /// When the device determined the position, in UTC.
  final DateTime timestamp;

  /// Height above the WGS 84 ellipsoid, in meters.
  ///
  /// iOS: `CLLocation.ellipsoidalAltitude`. Android: `Location.getAltitude()`.
  final double? ellipsoidalAltitude;

  /// Accuracy of [ellipsoidalAltitude], in meters.
  ///
  /// iOS: `verticalAccuracy`. Android: `getVerticalAccuracyMeters()`
  /// (API 26+).
  final double? ellipsoidalAltitudeAccuracy;

  /// Height above mean sea level, in meters.
  ///
  /// iOS: `CLLocation.altitude`. Android: `getMslAltitudeMeters()` (API 34+);
  /// null on older versions.
  final double? altitudeMsl;

  /// Accuracy of [altitudeMsl], in meters.
  ///
  /// iOS: `verticalAccuracy`. Android: `getMslAltitudeAccuracyMeters()`
  /// (API 34+).
  final double? altitudeMslAccuracy;

  /// Speed over ground, in meters per second.
  final double? speed;

  /// Accuracy of [speed], in meters per second.
  final double? speedAccuracy;

  /// Direction of travel in degrees clockwise from true north (0..360).
  /// This is the course of the device, not the compass heading.
  final double? heading;

  /// Accuracy of [heading], in degrees.
  final double? headingAccuracy;

  /// Whether the position was simulated, such as by a mock location app or
  /// the simulator.
  ///
  /// iOS: `CLLocationSourceInformation.isSimulatedBySoftware`. Android:
  /// `Location.isMock()` (API 31+) or `isFromMockProvider()`.
  final bool isMocked;

  /// The Android location provider, such as `fused`, `gps` or `network`.
  /// Null on iOS.
  final String? provider;

  /// Whether an external accessory produced the position. iOS only
  /// (`CLLocationSourceInformation.isProducedByAccessory`); null on
  /// Android.
  final bool? isFromAccessory;

  /// The floor of the building, where known. iOS only (`CLLocation.floor`);
  /// null on Android.
  final int? floor;

  /// The latitude and longitude.
  Coordinates get coordinates => Coordinates(latitude, longitude);

  @override
  bool operator ==(Object other) =>
      other is Position &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.horizontalAccuracy == horizontalAccuracy &&
      other.timestamp == timestamp &&
      other.ellipsoidalAltitude == ellipsoidalAltitude &&
      other.ellipsoidalAltitudeAccuracy == ellipsoidalAltitudeAccuracy &&
      other.altitudeMsl == altitudeMsl &&
      other.altitudeMslAccuracy == altitudeMslAccuracy &&
      other.speed == speed &&
      other.speedAccuracy == speedAccuracy &&
      other.heading == heading &&
      other.headingAccuracy == headingAccuracy &&
      other.isMocked == isMocked &&
      other.provider == provider &&
      other.isFromAccessory == isFromAccessory &&
      other.floor == floor;

  @override
  int get hashCode => Object.hash(
    latitude,
    longitude,
    horizontalAccuracy,
    timestamp,
    ellipsoidalAltitude,
    ellipsoidalAltitudeAccuracy,
    altitudeMsl,
    altitudeMslAccuracy,
    speed,
    speedAccuracy,
    heading,
    headingAccuracy,
    isMocked,
    provider,
    isFromAccessory,
    floor,
  );

  @override
  String toString() {
    final parts = [
      '$latitude, $longitude',
      '±${horizontalAccuracy}m',
      timestamp.toIso8601String(),
      if (ellipsoidalAltitude != null)
        'ellipsoidalAltitude: $ellipsoidalAltitude'
            '${_pm(ellipsoidalAltitudeAccuracy)}',
      if (altitudeMsl != null)
        'altitudeMsl: $altitudeMsl${_pm(altitudeMslAccuracy)}',
      if (speed != null) 'speed: $speed${_pm(speedAccuracy)}',
      if (heading != null) 'heading: $heading${_pm(headingAccuracy)}',
      if (isMocked) 'mocked',
      if (provider != null) 'provider: $provider',
      if (isFromAccessory != null) 'isFromAccessory: $isFromAccessory',
      if (floor != null) 'floor: $floor',
    ];
    return 'Position(${parts.join(', ')})';
  }

  static String _pm(double? accuracy) => accuracy == null ? '' : ' ±$accuracy';
}
