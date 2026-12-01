import 'platform.dart';

/// Platforms without `dart:ffi` or JavaScript interop have no geocoder.
GeocodingPlatform createPlatform() => const UnavailablePlatform();
