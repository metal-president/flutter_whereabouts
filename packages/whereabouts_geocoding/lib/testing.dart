/// Fakes for app tests: reproduce geocoding results and errors without the
/// OS or a network.
///
/// ```dart
/// late FakeGeocoding fake;
/// setUp(() => GeocodingTesting.install(fake = FakeGeocoding()));
/// tearDown(GeocodingTesting.reset);
/// ```
library;

export 'src/testing/fake_geocoding.dart';
