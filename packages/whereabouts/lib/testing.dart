/// Fakes for app tests: reproduce positions, events and errors without the
/// OS.
///
/// ```dart
/// late FakeWhereabouts fake;
/// setUp(() => WhereaboutsTesting.install(fake = FakeWhereabouts()));
/// tearDown(WhereaboutsTesting.reset);
/// ```
library;

export 'src/testing/fake_whereabouts.dart';
