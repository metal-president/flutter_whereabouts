/// How accurate a position should be. Higher accuracy uses more power.
///
/// Each value maps to these platform settings:
///
/// | Accuracy | iOS `desiredAccuracy` | Android, Google Play services `Priority` | Android, platform `LocationRequest` quality |
/// | --- | --- | --- | --- |
/// | [lowest] | `kCLLocationAccuracyThreeKilometers` | `PRIORITY_LOW_POWER` | `QUALITY_LOW_POWER` |
/// | [low] | `kCLLocationAccuracyKilometer` | `PRIORITY_LOW_POWER` | `QUALITY_LOW_POWER` |
/// | [balanced] | `kCLLocationAccuracyHundredMeters` | `PRIORITY_BALANCED_POWER_ACCURACY` | `QUALITY_BALANCED_POWER_ACCURACY` |
/// | [high] | `kCLLocationAccuracyNearestTenMeters` | `PRIORITY_HIGH_ACCURACY` | `QUALITY_HIGH_ACCURACY` |
/// | [best] | `kCLLocationAccuracyBest` | `PRIORITY_HIGH_ACCURACY` | `QUALITY_HIGH_ACCURACY` |
///
/// The platform `LocationRequest` qualities apply from Android 12 (API 31);
/// older versions pick the GPS or network provider instead.
///
/// When the user grants only approximate location (iOS reduced accuracy,
/// Android `ACCESS_COARSE_LOCATION`), positions are approximate whatever the
/// requested accuracy.
enum Accuracy {
  /// City level (about 3 km on iOS).
  lowest,

  /// Neighborhood level (about 1 km on iOS).
  low,

  /// Block level (about 100 m).
  balanced,

  /// Street level (about 10 m on iOS).
  high,

  /// The best the device can do.
  best,
}
