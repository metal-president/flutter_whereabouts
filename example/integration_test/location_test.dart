// Calls the real native code on a device, simulator or emulator. The
// permission state is set from outside before the run and passed in:
//
//   flutter test integration_test -d <device> --dart-define=EXPECT=granted
//   flutter test integration_test -d <device> --dart-define=EXPECT=denied
//
// With EXPECT=granted, the filter test needs positions that keep coming:
// move the simulated position of the simulator or emulator along a route
// (for example with `simctl location start`, or `adb emu geo fix` repeated
// every second). On a device that does not move, it fails.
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

  test('a watch with a filter delivers positions', () async {
    const filter = PositionFilter(
      maxAccuracy: 1000,
      maxAge: Duration(minutes: 1),
      maxSpeed: 70,
    );
    final positions = <Position>[];
    final others = <LocationEvent>[];
    Object? error;
    final watch = Whereabouts.watch(const WatchSettings(filter: filter));
    final subscription = watch.events.listen(
      (event) => switch (event) {
        PositionUpdate(:final position) => positions.add(position),
        _ => others.add(event),
      },
      onError: (Object e) => error = e,
    );
    addTearDown(subscription.cancel);
    Future<void> waitFor(int count) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (positions.length < count &&
          error == null &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    await waitFor(3);
    // A change of the filter alone keeps the updates running.
    await watch.update(
      const WatchSettings(filter: PositionFilter(maxAccuracy: 500)),
    );
    final before = positions.length;
    await waitFor(before + 2);
    // ignore: avoid_print
    print(
      'filtered watch: ${positions.length} positions, '
      '${positions.length - before} after the update, others: $others, '
      'error: $error',
    );
    if (_expect == 'granted') {
      expect(error, isNull);
      expect(positions.length, greaterThanOrEqualTo(before + 2));
      expect(before, greaterThanOrEqualTo(3));
      expect(others.whereType<SignalLost>(), isEmpty);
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
