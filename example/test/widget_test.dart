import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_example/main.dart';

void main() {
  testWidgets('shows the title', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    expect(find.text('whereabouts example'), findsOneWidget);
  });
}
