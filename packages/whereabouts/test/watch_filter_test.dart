import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/src/native/ios_platform.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';

/// A fake with the gap of iOS.
class _IosGapFake extends FakeWhereabouts {
  @override
  Duration filterRowGap(WatchSettings settings) =>
      const IosWhereaboutsPlatform().filterRowGap(settings);
}

/// The time of the watch, moved by [_elapse].
var _now = DateTime.now().toUtc();

/// Lets [duration] pass for the watch.
Future<void> _elapse(Duration duration) async {
  _now = _now.add(duration);
  await pumpEventQueue();
}

/// A position [north] meters north of 35° N 139° E, [secondsAgo] old.
Position _at({double north = 0, double accuracy = 5, int secondsAgo = 0}) =>
    Position(
      latitude: 35 + north / 110950,
      longitude: 139,
      horizontalAccuracy: accuracy,
      timestamp: _now.subtract(Duration(seconds: secondsAgo)),
    );

const _accurate = WatchSettings(filter: PositionFilter(maxAccuracy: 20));

void main() {
  late FakeWhereabouts fake;

  setUp(() {
    _now = DateTime.now().toUtc();
    WhereaboutsTesting.install(fake = FakeWhereabouts()..clock = () => _now);
  });
  tearDown(() {
    WhereaboutsTesting.reset();
  });

  /// Listens to a watch with [settings]; the events go to the list.
  (LocationWatch, StreamSubscription<LocationEvent>, List<LocationEvent>)
  listen([WatchSettings settings = const WatchSettings()]) {
    final watch = Whereabouts.watch(settings);
    final events = <LocationEvent>[];
    final subscription = watch.events.listen(events.add, onError: (_) {});
    return (watch, subscription, events);
  }

  group('without a filter', () {
    test('passes every position and sends no SignalLost', () async {
      final (_, subscription, events) = listen();
      final far = _at(north: 100000, accuracy: 5000, secondsAgo: 3600);
      fake.emit(PositionUpdate(far));
      await _elapse(const Duration(minutes: 2));
      expect(events, [PositionUpdate(far)]);
      await subscription.cancel();
    });
  });

  group('with a filter', () {
    test('drops positions and passes other events unchanged', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at(accuracy: 10);
      final since = DateTime.utc(2026);
      for (final event in [
        PositionUpdate(_at(accuracy: 50)),
        PositionUpdate(good),
        const Paused(PauseReason.system),
        const Resumed(),
        const ServiceDisabled(),
        const ServiceEnabled(),
        SignalLost(since),
      ]) {
        fake.emit(event);
      }
      await pumpEventQueue();
      expect(events, [
        PositionUpdate(good),
        const Paused(PauseReason.system),
        const Resumed(),
        const ServiceDisabled(),
        const ServiceEnabled(),
        SignalLost(since),
      ]);
      await subscription.cancel();
    });

    test('drops old positions with maxAge', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          filter: PositionFilter(maxAge: Duration(seconds: 30)),
        ),
      );
      final recent = _at(secondsAgo: 1);
      fake
        ..emit(PositionUpdate(_at(secondsAgo: 120)))
        ..emit(PositionUpdate(recent));
      await pumpEventQueue();
      expect(events, [PositionUpdate(recent)]);
      await subscription.cancel();
    });

    test('drops jumps with maxSpeed', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(filter: PositionFilter(maxSpeed: 50)),
      );
      final first = _at(secondsAgo: 2);
      final next = _at(north: 20, secondsAgo: 1);
      fake
        ..emit(PositionUpdate(first))
        ..emit(PositionUpdate(_at(north: 10000, secondsAgo: 1)))
        ..emit(PositionUpdate(next));
      await pumpEventQueue();
      expect(events, [PositionUpdate(first), PositionUpdate(next)]);
      await subscription.cancel();
    });

    test('combines the checks', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          filter: PositionFilter(
            maxAccuracy: 20,
            maxAge: Duration(seconds: 30),
            maxSpeed: 50,
          ),
        ),
      );
      final first = _at(secondsAgo: 5);
      final last = _at(north: 30, secondsAgo: 1);
      fake
        ..emit(PositionUpdate(first))
        ..emit(PositionUpdate(_at(accuracy: 100, secondsAgo: 4)))
        ..emit(PositionUpdate(_at(secondsAgo: 60)))
        ..emit(PositionUpdate(_at(north: 5000, secondsAgo: 3)))
        ..emit(PositionUpdate(last));
      await pumpEventQueue();
      expect(events, [PositionUpdate(first), PositionUpdate(last)]);
      await subscription.cancel();
    });

    test('update changes the filter while the watch runs, keeping its '
        'state', () async {
      final (watch, subscription, events) = listen();
      final first = _at(secondsAgo: 3);
      fake.emit(PositionUpdate(first));
      await pumpEventQueue();

      const strict = WatchSettings(
        filter: PositionFilter(maxAccuracy: 20, maxSpeed: 50),
      );
      await watch.update(strict);
      expect(watch.settings, strict);
      expect(fake.activeWatches, [strict]);
      // Compared with the position passed before the filter was set.
      final jump = _at(north: 10000, secondsAgo: 2);
      final inaccurate = _at(north: 10, accuracy: 30, secondsAgo: 2);
      final near = _at(north: 10, secondsAgo: 1);
      fake
        ..emit(PositionUpdate(jump))
        ..emit(PositionUpdate(inaccurate))
        ..emit(PositionUpdate(near));
      await pumpEventQueue();
      expect(events, [PositionUpdate(first), PositionUpdate(near)]);

      await watch.update(const WatchSettings());
      fake.emit(PositionUpdate(inaccurate));
      await pumpEventQueue();
      expect(events.last, PositionUpdate(inaccurate));
      await subscription.cancel();
    });

    test('a filter set before the start applies from the start', () async {
      final watch = Whereabouts.watch();
      await watch.update(_accurate);
      final events = <LocationEvent>[];
      final subscription = watch.events.listen(events.add);
      expect(fake.activeWatches, [_accurate]);
      fake.emit(PositionUpdate(_at(accuracy: 50)));
      await pumpEventQueue();
      expect(events, isEmpty);
      await subscription.cancel();
    });
  });

  group('SignalLost from the filter', () {
    /// Emits a position dropped by [_accurate] every [step] for [duration].
    Future<void> dropFor(
      Duration duration, {
      Duration step = const Duration(seconds: 1),
    }) async {
      for (var t = Duration.zero; t <= duration; t += step) {
        fake.emit(PositionUpdate(_at(accuracy: 100)));
        if (t < duration) await _elapse(step);
      }
      await pumpEventQueue();
    }

    test('comes once after 30 s of dropped positions, with the time '
        'of the last position passed', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at(secondsAgo: 2);
      fake.emit(PositionUpdate(good));
      await _elapse(const Duration(seconds: 1));
      await dropFor(const Duration(seconds: 29));
      expect(events, [PositionUpdate(good)]);
      await dropFor(const Duration(seconds: 1));
      expect(events, [PositionUpdate(good), SignalLost(good.timestamp)]);
      await dropFor(const Duration(seconds: 30));
      expect(events, hasLength(2));

      // The next position passed ends it; the next row sends another.
      final again = _at();
      fake.emit(PositionUpdate(again));
      await dropFor(const Duration(seconds: 30));
      expect(events, [
        PositionUpdate(good),
        SignalLost(good.timestamp),
        PositionUpdate(again),
        SignalLost(again.timestamp),
      ]);
      await subscription.cancel();
    });

    test('dates it with the newest position passed', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          filter: PositionFilter(maxAccuracy: 20, maxSpeed: 50),
        ),
      );
      final newer = _at(secondsAgo: 1);
      // Earlier but close: passes without being the newest.
      final older = _at(north: 2, secondsAgo: 5);
      fake
        ..emit(PositionUpdate(newer))
        ..emit(PositionUpdate(older));
      await dropFor(const Duration(seconds: 30));
      expect(events, [
        PositionUpdate(newer),
        PositionUpdate(older),
        SignalLost(newer.timestamp),
      ]);
      await subscription.cancel();
    });

    test('dates it no later than the time a position passed', () async {
      final (_, subscription, events) = listen(_accurate);
      final future = Position(
        latitude: 35,
        longitude: 139,
        horizontalAccuracy: 5,
        timestamp: _now.add(const Duration(days: 1)),
      );
      final before = _now;
      fake.emit(PositionUpdate(future));
      await pumpEventQueue();
      final after = _now;
      await dropFor(const Duration(seconds: 30));
      expect(events.first, PositionUpdate(future));
      final since = (events.last as SignalLost).since;
      expect(since.isBefore(before), isFalse);
      expect(since.isAfter(after), isFalse);
      await subscription.cancel();
    });

    test('dates it from the start when nothing has passed', () async {
      final before = _now;
      final (_, subscription, events) = listen(_accurate);
      final after = _now;
      await dropFor(const Duration(seconds: 30));
      expect(events, [isA<SignalLost>()]);
      final since = (events.single as SignalLost).since;
      expect(since.isBefore(before), isFalse);
      expect(since.isAfter(after), isFalse);
      await subscription.cancel();
    });

    test('does not come for positions dropped before a time without '
        'positions', () async {
      final (_, subscription, events) = listen(_accurate);
      // As iOS with a distance filter: an old position dropped at the start,
      // then none while the device does not move.
      fake.emit(PositionUpdate(_at(accuracy: 100)));
      await _elapse(const Duration(minutes: 5));
      final good = _at();
      fake.emit(PositionUpdate(good));
      await dropFor(const Duration(seconds: 10));
      await _elapse(const Duration(minutes: 5));
      // Moves again: the row starts with the next position dropped.
      fake.emit(PositionUpdate(_at(accuracy: 100)));
      await _elapse(const Duration(seconds: 29));
      expect(events, [PositionUpdate(good)]);
      await dropFor(const Duration(seconds: 30));
      expect(events, [PositionUpdate(good), SignalLost(good.timestamp)]);
      await subscription.cancel();
    });

    test('does not come for one position dropped between intervals', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          interval: Duration(minutes: 1),
          filter: PositionFilter(maxAccuracy: 20),
        ),
      );
      final first = _at();
      fake.emit(PositionUpdate(first));
      await _elapse(const Duration(minutes: 1));
      fake.emit(PositionUpdate(_at(accuracy: 100)));
      await _elapse(const Duration(minutes: 1));
      final next = _at();
      fake.emit(PositionUpdate(next));
      await _elapse(const Duration(minutes: 5));
      expect(events, [PositionUpdate(first), PositionUpdate(next)]);
      await subscription.cancel();
    });

    test('comes for every position dropped over 3 intervals', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          interval: Duration(minutes: 1),
          filter: PositionFilter(maxAccuracy: 20),
        ),
      );
      await dropFor(
        const Duration(minutes: 1),
        step: const Duration(minutes: 1),
      );
      expect(events, [isA<SignalLost>()]);
      await subscription.cancel();
    });

    test('counts the time the device sleeps', () async {
      final (_, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 20));
      // Asleep for 15 s: no timer runs, but the time counts.
      _now = _now.add(const Duration(seconds: 15));
      fake.emit(PositionUpdate(_at(accuracy: 100)));
      await pumpEventQueue();
      expect(events, [isA<SignalLost>()]);
      await subscription.cancel();
    });

    test('starts a new row when the clock is set back', () async {
      final (_, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 20));
      _now = _now.subtract(const Duration(hours: 1));
      await dropFor(const Duration(seconds: 29));
      expect(events, isEmpty);
      await dropFor(const Duration(seconds: 1));
      expect(events, [isA<SignalLost>()]);
      await subscription.cancel();
    });

    test(
      'uses the gap of the platform: on iOS, 30 s whatever the interval',
      () async {
        expect(
          const IosWhereaboutsPlatform().filterRowGap(
            const WatchSettings(
              interval: Duration(minutes: 1),
              android: AndroidWatchSettings(
                maxUpdateDelay: Duration(minutes: 2),
              ),
            ),
          ),
          const Duration(seconds: 30),
        );
        expect(
          FakeWhereabouts().filterRowGap(
            const WatchSettings(
              interval: Duration(minutes: 1),
              android: AndroidWatchSettings(
                maxUpdateDelay: Duration(minutes: 2),
              ),
            ),
          ),
          const Duration(minutes: 5),
        );
        WhereaboutsTesting.install(fake = _IosGapFake()..clock = () => _now);
        final (_, subscription, events) = listen(
          const WatchSettings(
            interval: Duration(minutes: 1),
            filter: PositionFilter(maxAccuracy: 20),
          ),
        );
        // A minute apart: a new row each time on iOS.
        await dropFor(
          const Duration(minutes: 3),
          step: const Duration(minutes: 1),
        );
        expect(events, isEmpty);
        await subscription.cancel();
      },
    );

    test('does not come for the older positions of a batch', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          android: AndroidWatchSettings(maxUpdateDelay: Duration(minutes: 2)),
          filter: PositionFilter(maxAge: Duration(seconds: 60)),
        ),
      );
      final first = _at();
      fake.emit(PositionUpdate(first));
      // Android with maxUpdateDelay: a batch every 2 minutes.
      await _elapse(const Duration(minutes: 2));
      final recent = [_at(secondsAgo: 30), _at(secondsAgo: 1)];
      for (final position in [
        for (var s = 115; s > 60; s -= 5) _at(secondsAgo: s),
        ...recent,
      ]) {
        fake.emit(PositionUpdate(position));
      }
      await _elapse(const Duration(minutes: 1));
      expect(events, [
        PositionUpdate(first),
        PositionUpdate(recent[0]),
        PositionUpdate(recent[1]),
      ]);
      await subscription.cancel();
    });

    test('comes for batches dropped as a whole', () async {
      final (_, subscription, events) = listen(
        const WatchSettings(
          android: AndroidWatchSettings(maxUpdateDelay: Duration(minutes: 2)),
          filter: PositionFilter(maxAge: Duration(seconds: 10)),
        ),
      );
      for (var batch = 0; batch < 2; batch++) {
        await _elapse(const Duration(minutes: 2));
        for (var s = 115; s > 10; s -= 5) {
          fake.emit(PositionUpdate(_at(secondsAgo: s)));
        }
      }
      await pumpEventQueue();
      expect(events, [isA<SignalLost>()]);
      await subscription.cancel();
    });

    test('does not pass the platform\'s again for the positions it '
        'dropped', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at();
      final native = SignalLost(good.timestamp);
      fake
        ..emit(PositionUpdate(good))
        ..emit(native)
        // The platform counts it as a position and can lose the signal again.
        ..emit(PositionUpdate(_at(accuracy: 100)))
        ..emit(SignalLost(DateTime.now()));
      await pumpEventQueue();
      expect(events, [PositionUpdate(good), native]);
      await _elapse(const Duration(minutes: 1));
      await subscription.cancel();
    });

    test('passes the platform\'s again with no position in between, '
        'as without a filter', () async {
      final (_, subscription, events) = listen(_accurate);
      final first = SignalLost(DateTime.utc(2026));
      final second = SignalLost(DateTime.utc(2026, 1, 2));
      fake
        ..emit(first)
        ..emit(second);
      await pumpEventQueue();
      expect(events, [first, second]);
      await subscription.cancel();
    });

    test('comes again after Resumed or ServiceEnabled', () async {
      final started = _now;
      final (_, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 30));
      expect(events, [isA<SignalLost>()]);
      fake
        ..emit(const Paused(PauseReason.system))
        ..emit(const Resumed());
      await dropFor(const Duration(seconds: 30));
      expect(events, hasLength(4));
      expect(events.last, isA<SignalLost>());
      fake
        ..emit(const ServiceDisabled())
        ..emit(const ServiceEnabled());
      await pumpEventQueue();
      // The platform's is passed too after them, dated with the start: no
      // position has passed.
      fake.emit(SignalLost(DateTime.utc(2026)));
      await _elapse(const Duration(minutes: 1));
      expect(events.last, SignalLost(started));
      await subscription.cancel();
    });

    test('does not repeat one the platform sent', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at();
      final native = SignalLost(DateTime.utc(2026));
      fake
        ..emit(PositionUpdate(good))
        ..emit(native);
      await dropFor(const Duration(seconds: 40));
      expect(events, [PositionUpdate(good), native]);
      await _elapse(const Duration(minutes: 1));
      await subscription.cancel();
    });

    test('dates the platform\'s with the last position passed', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at(secondsAgo: 1);
      fake.emit(PositionUpdate(good));
      await dropFor(const Duration(seconds: 20));
      // The platform dates it with the last position it delivered: dropped.
      fake.emit(SignalLost(_now));
      await pumpEventQueue();
      expect(events, [PositionUpdate(good), SignalLost(good.timestamp)]);
      await subscription.cancel();
    });

    test('dates the platform\'s with the start before a position '
        'passed', () async {
      final started = _now;
      final (_, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 5));
      fake.emit(SignalLost(_now));
      await pumpEventQueue();
      expect(events, [SignalLost(started)]);
      await subscription.cancel();
    });

    test('drops the platform\'s after its own', () async {
      final (_, subscription, events) = listen(_accurate);
      final good = _at();
      fake.emit(PositionUpdate(good));
      await dropFor(const Duration(seconds: 30));
      fake.emit(SignalLost(DateTime.utc(2026)));
      await pumpEventQueue();
      expect(events, [PositionUpdate(good), SignalLost(good.timestamp)]);

      // After a position passes, the platform's comes again.
      final next = _at();
      final native = SignalLost(next.timestamp);
      fake
        ..emit(PositionUpdate(next))
        ..emit(native);
      await pumpEventQueue();
      expect(events.last, native);
      await subscription.cancel();
    });

    test('a pause ends the row', () async {
      final (_, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 20));
      fake
        ..emit(const Paused(PauseReason.system))
        ..emit(const Resumed());
      await dropFor(const Duration(seconds: 20));
      expect(events, [const Paused(PauseReason.system), const Resumed()]);
      await _elapse(const Duration(minutes: 1));
      await subscription.cancel();
    });

    test('stops when update removes the filter', () async {
      final (watch, subscription, events) = listen(_accurate);
      await dropFor(const Duration(seconds: 20));
      await watch.update(const WatchSettings());
      await _elapse(const Duration(seconds: 15));
      // Set again: a new row.
      await watch.update(_accurate);
      await dropFor(const Duration(seconds: 20));
      expect(events, isEmpty);
      await dropFor(const Duration(seconds: 10));
      expect(events, [isA<SignalLost>()]);
      await subscription.cancel();
    });
  });
}
