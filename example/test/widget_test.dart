import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_example/main.dart';

void main() {
  late FakeWhereabouts fake;

  setUp(() => WhereaboutsTesting.install(fake = FakeWhereabouts()));
  tearDown(WhereaboutsTesting.reset);

  testWidgets('shows the current position', (tester) async {
    fake.setCurrent(
      Position(
        latitude: 35.68,
        longitude: 139.76,
        horizontalAccuracy: 5,
        timestamp: DateTime.utc(2026, 11, 29),
      ),
    );
    await tester.pumpWidget(const ExampleApp());
    await tester.tap(find.text('Current position'));
    await tester.pumpAndSettle();
    expect(find.textContaining('35.68, 139.76'), findsOneWidget);
    expect(fake.calls.single, const WhereaboutsCall('current', Accuracy.high));
  });

  testWidgets('shows an error', (tester) async {
    fake.lastKnownError = const PermissionMissingException();
    await tester.pumpWidget(const ExampleApp());
    await tester.tap(find.text('Last known position'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PermissionMissingException'), findsOneWidget);
  });
}
