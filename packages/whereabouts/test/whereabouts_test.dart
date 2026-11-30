import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';

/// Like the web platform: bounds the timeout of `current` itself.
class _SelfTimedFake extends FakeWhereabouts {
  @override
  bool get handlesTimeout => true;
}

Position _position({DateTime? timestamp, double latitude = 35}) => Position(
  latitude: latitude,
  longitude: 139,
  horizontalAccuracy: 5,
  timestamp: timestamp ?? DateTime.now(),
);

void main() {
  group('without an implementation', () {
    test('every call fails with UnavailableException', () async {
      final unsupported = isA<UnavailableException>().having(
        (e) => e.reason,
        'reason',
        UnavailableReason.unsupportedPlatform,
      );
      await expectLater(Whereabouts.current(), throwsA(unsupported));
      await expectLater(Whereabouts.lastKnown(), throwsA(unsupported));
      await expectLater(
        Whereabouts.watch().events,
        emitsInOrder([emitsError(unsupported), emitsDone]),
      );
    });
  });

  group('with FakeWhereabouts', () {
    late FakeWhereabouts fake;

    setUp(() => WhereaboutsTesting.install(fake = FakeWhereabouts()));
    tearDown(WhereaboutsTesting.reset);

    group('current', () {
      test('returns the set position with the accuracy asked for', () async {
        final p = _position();
        fake.setCurrent(p);
        expect(await Whereabouts.current(accuracy: Accuracy.low), p);
        expect(fake.calls, [const WhereaboutsCall('current', Accuracy.low)]);
      });

      test('throws the set error', () async {
        fake.setCurrentError(const PermissionMissingException());
        await expectLater(
          Whereabouts.current(),
          throwsA(isA<PermissionMissingException>()),
        );
      });

      test('throws a StateError when nothing was set', () {
        expect(() => Whereabouts.current(), throwsStateError);
      });

      test('times out instead of waiting forever', () async {
        fake.onCurrent((_, _) => Completer<Position>().future);
        const timeout = Duration(milliseconds: 50);
        await expectLater(
          Whereabouts.current(timeout: timeout),
          throwsA(
            isA<LocationTimeoutException>().having(
              (e) => e.timeout,
              'timeout',
              timeout,
            ),
          ),
        );
      });

      test('passes the remaining time to the platform', () async {
        Duration? seen;
        fake.onCurrent((_, timeout) async {
          seen = timeout;
          return _position();
        });
        await Whereabouts.current(timeout: const Duration(seconds: 3));
        expect(seen, isNotNull);
        expect(seen! <= const Duration(seconds: 3), isTrue);
        expect(seen! > const Duration(seconds: 2), isTrue);
      });

      test('returns a recent cached position with maxAge', () async {
        final cached = _position(latitude: 1);
        fake
          ..lastKnownPosition = cached
          ..setCurrent(_position(latitude: 2));
        expect(
          await Whereabouts.current(maxAge: const Duration(minutes: 1)),
          cached,
        );
        expect(fake.callCount('current'), 0);
      });

      test('ignores a cached position older than maxAge', () async {
        final fresh = _position(latitude: 2);
        fake
          ..lastKnownPosition = _position(
            latitude: 1,
            timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
          )
          ..setCurrent(fresh);
        expect(
          await Whereabouts.current(maxAge: const Duration(minutes: 1)),
          fresh,
        );
      });

      test('ignores a cached position dated in the future', () async {
        final fresh = _position(latitude: 2);
        fake
          ..lastKnownPosition = _position(
            latitude: 1,
            timestamp: DateTime.now().add(const Duration(hours: 1)),
          )
          ..setCurrent(fresh);
        expect(
          await Whereabouts.current(maxAge: const Duration(minutes: 1)),
          fresh,
        );
      });

      test('times out with the full timeout when the cache is slow', () async {
        fake
          ..lastKnownPosition = null
          ..onCurrent((_, _) => Completer<Position>().future);
        const timeout = Duration(milliseconds: 50);
        await expectLater(
          Whereabouts.current(timeout: timeout, maxAge: Duration.zero),
          throwsA(
            isA<LocationTimeoutException>().having(
              (e) => e.timeout,
              'timeout',
              timeout,
            ),
          ),
        );
      });

      test('asks for a fresh position when there is no cache', () async {
        // The web has no last known position.
        final fresh = _position(latitude: 2);
        fake
          ..lastKnownError = const UnavailableException(
            UnavailableReason.unsupportedPlatform,
            'no cache',
          )
          ..setCurrent(fresh);
        expect(
          await Whereabouts.current(maxAge: const Duration(minutes: 1)),
          fresh,
        );
      });

      test(
        'a platform that bounds the timeout itself is not cut short',
        () async {
          final slow = _SelfTimedFake();
          WhereaboutsTesting.install(slow);
          final p = _position();
          slow.onCurrent(
            (_, _) =>
                Future.delayed(const Duration(milliseconds: 120), () => p),
          );
          expect(
            await Whereabouts.current(
              timeout: const Duration(milliseconds: 40),
            ),
            p,
          );
        },
      );

      test('passes every option to the platform', () async {
        fake
          ..lastKnownPosition = null
          ..setCurrent(_position());
        await Whereabouts.current(
          accuracy: Accuracy.low,
          maxAge: const Duration(seconds: 30),
          promptTimeout: const Duration(seconds: 90),
        );
        final request = fake.currentRequests.single;
        expect(request.accuracy, Accuracy.low);
        expect(request.maxAge, const Duration(seconds: 30));
        expect(request.promptTimeout, const Duration(seconds: 90));
        expect(request.timeout <= Whereabouts.defaultCurrentTimeout, isTrue);
        fake.clearCalls();
        expect(fake.currentRequests, isEmpty);
      });

      test('promptTimeout is 60 seconds by default', () async {
        fake.setCurrent(_position());
        await Whereabouts.current();
        expect(
          fake.currentRequests.single.promptTimeout,
          const Duration(seconds: 60),
        );
        expect(Whereabouts.defaultPromptTimeout, const Duration(seconds: 60));
      });

      test('rejects a non-positive promptTimeout', () {
        expect(
          () => Whereabouts.current(promptTimeout: Duration.zero),
          throwsArgumentError,
        );
        expect(fake.calls, isEmpty);
      });

      test('rejects a non-positive timeout', () {
        expect(
          () => Whereabouts.current(timeout: Duration.zero),
          throwsArgumentError,
        );
      });
    });

    test('lastKnown returns the set position or null', () async {
      expect(await Whereabouts.lastKnown(), isNull);
      final p = _position();
      fake.lastKnownPosition = p;
      expect(await Whereabouts.lastKnown(), p);
      fake.lastKnownError = const ServiceDisabledException();
      await expectLater(
        Whereabouts.lastKnown(),
        throwsA(isA<ServiceDisabledException>()),
      );
    });

    group('watch', () {
      test('starts on listen and stops on cancel', () async {
        final watch = Whereabouts.watch();
        expect(fake.isWatching, isFalse);
        final subscription = watch.events.listen((_) {});
        expect(fake.activeWatches, [const WatchSettings()]);
        await subscription.cancel();
        expect(fake.isWatching, isFalse);
        expect(watch.isEnded, isTrue);
        expect(fake.callCount('stopWatch'), 1);
      });

      test('delivers emitted events in order', () async {
        final p = _position();
        final watch = Whereabouts.watch();
        final events = <LocationEvent>[];
        final subscription = watch.events.listen(events.add);
        fake
          ..emit(PositionUpdate(p))
          ..emit(const Paused(PauseReason.automatic))
          ..emit(const Resumed())
          ..emit(const ServiceDisabled());
        await pumpEventQueue();
        expect(events, [
          PositionUpdate(p),
          const Paused(PauseReason.automatic),
          const Resumed(),
          const ServiceDisabled(),
        ]);
        await subscription.cancel();
      });

      test('update applies settings while running', () async {
        final watch = Whereabouts.watch();
        final subscription = watch.events.listen((_) {});
        const low = WatchSettings(accuracy: Accuracy.low, distanceFilter: 50);
        await watch.update(low);
        expect(watch.settings, low);
        expect(fake.activeWatches, [low]);
        expect(fake.calls.last, const WhereaboutsCall('updateWatch', low));
        await subscription.cancel();
      });

      test('update before listening is used at the start', () async {
        final watch = Whereabouts.watch();
        const low = WatchSettings(accuracy: Accuracy.low);
        await watch.update(low);
        expect(fake.callCount('updateWatch'), 0);
        final subscription = watch.events.listen((_) {});
        expect(fake.activeWatches, [low]);
        await subscription.cancel();
      });

      test('an error ends the watch', () async {
        final watch = Whereabouts.watch();
        final done = expectLater(
          watch.events,
          emitsInOrder([
            const ServiceDisabled(),
            emitsError(isA<PermissionMissingException>()),
            emitsDone,
          ]),
        );
        fake
          ..emit(const ServiceDisabled())
          ..emitError(const PermissionMissingException());
        await done;
        expect(watch.isEnded, isTrue);
        expect(fake.isWatching, isFalse);
        // Updating an ended watch does nothing.
        await watch.update(const WatchSettings(accuracy: Accuracy.low));
        expect(fake.callCount('updateWatch'), 0);
      });

      test('rejects invalid settings', () {
        expect(
          () => Whereabouts.watch(const WatchSettings(distanceFilter: -1)),
          throwsArgumentError,
        );
        final watch = Whereabouts.watch();
        expect(
          () => watch.update(const WatchSettings(interval: Duration.zero)),
          throwsArgumentError,
        );
      });
    });
  });
}
