// Calls the real native code on a device, simulator or emulator. The
// permission state is set from outside before the run and passed in:
//
//   flutter test integration_test -d <device> --dart-define=EXPECT=granted
//   flutter test integration_test -d <device> --dart-define=EXPECT=denied
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:whereabouts/whereabouts.dart';

const _expect = String.fromEnvironment('EXPECT', defaultValue: 'any');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('current ends within its timeout', () async {
    final clock = Stopwatch()..start();
    Object result;
    try {
      result = await Whereabouts.current(timeout: const Duration(seconds: 20));
    } on WhereaboutsException catch (e) {
      result = e;
    }
    // ignore: avoid_print
    print('current: $result (${clock.elapsedMilliseconds} ms)');
    expect(clock.elapsed, lessThan(const Duration(seconds: 21)));
    switch (_expect) {
      case 'granted':
        expect(result, isA<Position>());
      case 'denied':
        expect(result, isA<PermissionMissingException>());
    }
  });

  test('lastKnown ends', () async {
    Object? result;
    try {
      result = await Whereabouts.lastKnown();
    } on WhereaboutsException catch (e) {
      result = e;
    }
    // ignore: avoid_print
    print('lastKnown: $result');
    if (_expect == 'denied') expect(result, isA<PermissionMissingException>());
    if (_expect == 'granted') expect(result, anyOf(isNull, isA<Position>()));
  });
}
