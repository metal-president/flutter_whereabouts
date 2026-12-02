/// Fakes for app tests: record and end tracking sessions without the OS.
///
/// ```dart
/// late FakeTracking fake;
/// setUp(() => TrackingTesting.install(fake = FakeTracking()));
/// tearDown(TrackingTesting.reset);
/// ```
///
/// Positions come from `package:whereabouts/testing.dart`.
library;

export 'src/testing/fake_tracking.dart';
