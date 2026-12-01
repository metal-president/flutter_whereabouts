import 'platform.dart';

/// Platforms without `dart:ffi` (the web) have no geofencing.
GeofencingPlatform createPlatform() => const UnavailablePlatform();
