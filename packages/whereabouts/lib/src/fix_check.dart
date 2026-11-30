/// Checks of the values a platform reports for a position, so that a
/// broken or spoofed value never becomes a [Position] (whose constructor
/// throws for coordinates out of range).
library;

import 'position.dart';

/// The largest timestamp a `DateTime` can hold, in milliseconds.
const maxTimestampMillis = 8640000000000000;

/// Whether these values make a usable position: coordinates in range,
/// a finite accuracy of at least 0 and a timestamp a `DateTime` can hold.
bool isValidFix({
  required double latitude,
  required double longitude,
  required double accuracy,
  required num timestampMillis,
}) =>
    latitude >= -90 &&
    latitude <= 90 &&
    longitude >= -180 &&
    longitude <= 180 &&
    accuracy >= 0 &&
    accuracy.isFinite &&
    timestampMillis.isFinite &&
    timestampMillis.abs() <= maxTimestampMillis;

/// [value] if it is a finite number, else null.
double? finiteOrNull(double? value) =>
    value != null && value.isFinite ? value : null;
