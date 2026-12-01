/// Fakes for app tests: register geofences and send events without the OS.
///
/// ```dart
/// late FakeGeofencing fake;
/// setUp(() => GeofencingTesting.install(fake = FakeGeofencing()));
/// tearDown(GeofencingTesting.reset);
/// ```
library;

export 'src/testing/fake_geofencing.dart';
