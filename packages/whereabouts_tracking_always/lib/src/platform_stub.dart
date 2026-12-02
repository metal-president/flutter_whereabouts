import 'platform.dart';

/// Platforms without `dart:ffi` (the web) have no background tracking.
TrackingAlwaysPlatform createPlatform() => const UnavailablePlatform();
