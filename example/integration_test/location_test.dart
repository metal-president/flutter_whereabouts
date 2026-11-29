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

  test('watch delivers events and stops', () async {
    final events = <LocationEvent>[];
    Object? error;
    var done = false;
    final watch = Whereabouts.watch();
    final subscription = watch.events.listen(
      events.add,
      onError: (Object e) => error = e,
      onDone: () => done = true,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (events.whereType<PositionUpdate>().isEmpty &&
        error == null &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // ignore: avoid_print
    print('watch: ${events.take(3).toList()} error: $error done: $done');
    if (_expect == 'granted') {
      expect(events.whereType<PositionUpdate>(), isNotEmpty);
      await watch.update(
        const WatchSettings(accuracy: Accuracy.low, distanceFilter: 50),
      );
      expect(watch.isEnded, isFalse);
    }
    if (_expect == 'denied') {
      expect(error, isA<PermissionMissingException>());
      expect(done, isTrue);
    }
    await subscription.cancel();
    final count = events.length;
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(events.length, count);
    expect(watch.isEnded, isTrue);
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
