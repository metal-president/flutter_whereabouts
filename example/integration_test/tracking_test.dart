// Calls the real background tracking of the OS on a device, simulator or
// emulator. The permission state is set from outside before the run and
// passed in:
//
//   flutter test integration_test/tracking_test.dart -d <device> --dart-define=EXPECT=granted
//   flutter test integration_test/tracking_test.dart -d <device> --dart-define=EXPECT=denied
//
// --dart-define=MANUAL=background instead runs a tracking watch for
// SECONDS seconds (default 180) and prints every event, to check by hand
// that positions keep coming while the app is in the background: send the
// app to the background, move the (simulated) position, and look for
// "background:" in the device log. MANUAL=plain does the same with a plain
// `Whereabouts.watch`, for comparison. With DELAY=<seconds>, the watch starts
// only after that delay, to check the error when it starts while the app is
// in the background.
//
// MANUAL=resume runs a watch of whereabouts_tracking_always and the example's
// handler, to check by hand that tracking goes on after the app has ended:
// end the app (iOS: `simctl terminate`, then move the simulated position a
// few kilometers; Android: crash or remove the app), and look for
// "background handler:" in the device log. It needs location at all times.
// With FAIL=<n>, the handler fails the first n times it is called in an
// isolate, to check with PENDING=storage that it gets those positions again.
//
// MANUAL=twice starts a watch of whereabouts_tracking_always, a second one
// 10 seconds later, and ends the second one after 10 more seconds. It prints
// what the streams and the handler get, to check by hand that the handler
// gets each position once. It needs location at all times.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';
import 'package:whereabouts_example/background_section.dart'
    show onBackgroundLocation;

const _expect = String.fromEnvironment('EXPECT', defaultValue: 'any');
const _manual = String.fromEnvironment('MANUAL');
const _seconds = int.fromEnvironment('SECONDS', defaultValue: 180);
const _delay = int.fromEnvironment('DELAY');
// PENDING=storage keeps the positions after the end on the device (resume).
const _pending = String.fromEnvironment('PENDING');

const _fail = int.fromEnvironment('FAIL');
var _handlerCalls = 0;

@pragma('vm:entry-point')
void _failingHandler(LocationEvent event) {
  if (++_handlerCalls <= _fail) {
    // ignore: avoid_print
    print('background handler: failure $_handlerCalls for $event');
    throw StateError('failure $_handlerCalls');
  }
  onBackgroundLocation(event);
}

const _tracking = TrackingSettings(
  android: AndroidTrackingSettings(
    notification: ForegroundNotification(title: 'whereabouts_tracking test'),
  ),
);

/// What the handler got with MANUAL=twice.
final _twice = <LocationEvent>[];

@pragma('vm:entry-point')
void _onTwice(LocationEvent event) {
  _twice.add(event);
  _printTwice('handler', event);
}

void _printTwice(String name, LocationEvent event) {
  final what = event is PositionUpdate
      ? event.position.timestamp.toIso8601String()
      : '$event';
  // ignore: avoid_print
  print('twice: ${DateTime.now().toIso8601String()} $name $what');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  if (_manual == 'twice') {
    test('manual twice', () async {
      await Future<void>.delayed(const Duration(seconds: _delay));
      await TrackingAlways.setBackgroundHandler(_onTwice);
      StreamSubscription<LocationEvent> start(String name) =>
          TrackingAlways.watch(const WatchSettings(), _tracking).events.listen(
            (event) => _printTwice(name, event),
            // ignore: avoid_print
            onError: (Object e) => print('twice: $name error $e'),
          );
      final first = start('first');
      await Future<void>.delayed(const Duration(seconds: 10));
      final second = start('second');
      await Future<void>.delayed(const Duration(seconds: 10));
      await second.cancel();
      // ignore: avoid_print
      print('twice: second cancelled');
      await Future<void>.delayed(const Duration(seconds: 5));
      await first.cancel();
      final positions = _twice.whereType<PositionUpdate>().toList();
      // ignore: avoid_print
      print(
        'twice: the handler got ${positions.length} positions, '
        '${positions.toSet().length} different ones',
      );
    }, timeout: const Timeout(Duration(seconds: _delay + 60)));
    return;
  }

  if (_manual.isNotEmpty) {
    test('manual $_manual', () async {
      // ignore: avoid_print
      if (_delay > 0) print('background: starting in $_delay s');
      await Future<void>.delayed(const Duration(seconds: _delay));
      if (_manual == 'resume') {
        await TrackingAlways.setBackgroundHandler(
          _fail > 0 ? _failingHandler : onBackgroundLocation,
        );
      }
      final events = _manual == 'plain'
          ? Whereabouts.watch().events
          : _manual == 'resume'
          ? TrackingAlways.watch(
              const WatchSettings(),
              _tracking.copyWith(
                android: _tracking.android.copyWith(stopOnTaskRemoved: false),
              ),
              AlwaysSettings(
                pending: _pending == 'storage'
                    ? PendingBuffer.storage
                    : PendingBuffer.memory,
              ),
            ).events
          : Tracking.watch(const WatchSettings(), _tracking).events;
      var count = 0;
      final subscription = events.listen(
        (event) {
          if (event is PositionUpdate) count++;
          // ignore: avoid_print
          print('background: ${DateTime.now().toIso8601String()} $event');
        },
        // ignore: avoid_print
        onError: (Object e) => print('background: error $e'),
        // ignore: avoid_print
        onDone: () => print('background: done'),
      );
      // ignore: avoid_print
      print('ready');
      await Future<void>.delayed(const Duration(seconds: _seconds));
      await subscription.cancel();
      // ignore: avoid_print
      print('background: $count positions');
    }, timeout: const Timeout(Duration(seconds: _seconds + 60)));
    return;
  }

  test('a tracking watch starts and stops', () async {
    final events = <LocationEvent>[];
    Object? error;
    var done = false;
    final watch = Tracking.watch(const WatchSettings(), _tracking);
    final subscription = watch.events.listen(
      events.add,
      onError: (Object e) => error = e,
      onDone: () => done = true,
    );
    final clock = Stopwatch()..start();
    while (events.whereType<PositionUpdate>().isEmpty &&
        error == null &&
        clock.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // ignore: avoid_print
    print('tracking watch: ${events.length} events, error $error');
    switch (_expect) {
      case 'granted':
        expect(error, isNull);
        expect(events.whereType<PositionUpdate>(), isNotEmpty);
      case 'denied':
        expect(error, isA<PermissionMissingException>());
        expect(done, isTrue);
    }
    await subscription.cancel();
    expect(watch.isEnded, isTrue);
  });

  test('a cancelled watch can start again', () async {
    for (var i = 0; i < 3; i++) {
      final subscription = Tracking.watch(
        const WatchSettings(),
        _tracking,
      ).events.listen((_) {}, onError: (Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await subscription.cancel();
    }
  });
}
