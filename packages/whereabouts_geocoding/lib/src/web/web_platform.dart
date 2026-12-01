import '../platform.dart';

/// Browsers have no geocoder: the web needs `Geocoding.provider`.
GeocodingPlatform createPlatform() => const UnavailablePlatform();
