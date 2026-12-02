/// Fakes for app tests: record and end the sessions of `TrackingAlways`
/// without the OS, and send events to the handler.
///
/// ```dart
/// late FakeTrackingAlways fake;
/// setUp(() => TrackingAlwaysTesting.install(fake = FakeTrackingAlways()));
/// tearDown(TrackingAlwaysTesting.reset);
/// ```
///
/// Positions come from `package:whereabouts/testing.dart`.
library;

export 'src/testing/fake_tracking_always.dart';
