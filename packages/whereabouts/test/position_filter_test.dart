import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/internal.dart';
import 'package:whereabouts/whereabouts.dart';

final _now = DateTime.utc(2026, 12, 2, 12);

/// A position [north] meters north of 35° N 139° E, [seconds] after [_now].
Position _at({
  double north = 0,
  double seconds = 0,
  double accuracy = 5,
  DateTime? timestamp,
}) => Position(
  // One degree of latitude is about 110.95 km here.
  latitude: 35 + north / 110950,
  longitude: 139,
  horizontalAccuracy: accuracy,
  timestamp:
      timestamp ??
      _now.add(Duration(microseconds: (seconds * 1000000).round())),
);

void main() {
  group('PositionFilter', () {
    test('filters nothing by default', () {
      const filter = PositionFilter();
      expect(filter.maxAccuracy, isNull);
      expect(filter.maxAge, isNull);
      expect(filter.maxSpeed, isNull);
      expect(const WatchSettings().filter, filter);
    });

    test('is equal when every field is equal', () {
      const a = PositionFilter(
        maxAccuracy: 50,
        maxAge: Duration(seconds: 30),
        maxSpeed: 70,
      );
      const b = PositionFilter(
        maxAccuracy: 50,
        maxAge: Duration(seconds: 30),
        maxSpeed: 70,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const PositionFilter(maxAccuracy: 50)));
      expect(
        a.toString(),
        'PositionFilter(maxAccuracy: 50.0, maxAge: 0:00:30.000000, '
        'maxSpeed: 70.0)',
      );
    });

    test('validate rejects values that are not finite and positive', () {
      for (final filter in [
        const PositionFilter(maxAccuracy: 0),
        const PositionFilter(maxAccuracy: -1),
        const PositionFilter(maxAccuracy: double.nan),
        const PositionFilter(maxAccuracy: double.infinity),
        const PositionFilter(maxAge: Duration.zero),
        const PositionFilter(maxAge: Duration(seconds: -1)),
        const PositionFilter(maxSpeed: 0),
        const PositionFilter(maxSpeed: double.nan),
        const PositionFilter(maxSpeed: double.infinity),
      ]) {
        expect(filter.validate, throwsArgumentError, reason: '$filter');
        expect(
          () => WatchSettings(filter: filter).validate(),
          throwsArgumentError,
        );
        expect(
          () => Whereabouts.watch(WatchSettings(filter: filter)),
          throwsArgumentError,
        );
      }
      const PositionFilter(
        maxAccuracy: 0.1,
        maxAge: Duration(microseconds: 1),
        maxSpeed: 0.1,
      ).validate();
    });

    test('is part of WatchSettings', () {
      const filter = PositionFilter(maxAccuracy: 20);
      const settings = WatchSettings(filter: filter);
      expect(const WatchSettings().copyWith(filter: filter), settings);
      expect(settings.copyWith(accuracy: Accuracy.low).filter, filter);
      expect(settings, isNot(const WatchSettings()));
      expect(settings.hashCode, const WatchSettings(filter: filter).hashCode);
      expect(settings.toString(), contains('PositionFilter(maxAccuracy: 20.0'));
    });
  });

  group('PositionFilterState', () {
    late PositionFilterState state;

    setUp(() => state = PositionFilterState());

    bool accept(Position position, PositionFilter filter, {DateTime? now}) =>
        state.accept(position, filter, now: now ?? position.timestamp);

    test('passes everything without a filter', () {
      const none = PositionFilter();
      expect(accept(_at(accuracy: 5000), none), isTrue);
      expect(accept(_at(north: 100000, seconds: 1), none), isTrue);
      expect(
        accept(_at(seconds: 2), none, now: _now.add(const Duration(days: 1))),
        isTrue,
      );
    });

    test('drops positions less accurate than maxAccuracy', () {
      const filter = PositionFilter(maxAccuracy: 20);
      expect(accept(_at(accuracy: 20), filter), isTrue);
      expect(accept(_at(accuracy: 20.5), filter), isFalse);
      expect(accept(_at(accuracy: double.nan), filter), isFalse);
    });

    test('drops positions older than maxAge, or dated over a minute ahead', () {
      const filter = PositionFilter(maxAge: Duration(seconds: 10));
      bool acceptAged(Duration age) =>
          accept(_at(timestamp: _now.subtract(age)), filter, now: _now);
      expect(acceptAged(const Duration(seconds: 10)), isTrue);
      expect(acceptAged(const Duration(seconds: 11)), isFalse);
      expect(acceptAged(const Duration(seconds: -60)), isTrue);
      expect(acceptAged(const Duration(seconds: -61)), isFalse);
    });

    test('drops a jump faster than maxSpeed', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(), filter), isTrue);
      // 100 m in 10 s, less 10 m of accuracies: 9 m/s.
      expect(accept(_at(north: 100, seconds: 10), filter), isTrue);
      // 1 km in 1 s.
      expect(accept(_at(north: 1100, seconds: 11), filter), isFalse);
      // Compared with the last position passed, not with the dropped one.
      expect(accept(_at(north: 120, seconds: 12), filter), isTrue);
    });

    test('allows for the accuracies of both positions', () {
      const filter = PositionFilter(maxSpeed: 1);
      expect(accept(_at(accuracy: 60), filter), isTrue);
      // 100 m in 1 s, but within 60 + 50 m of accuracies.
      expect(accept(_at(north: 100, seconds: 1, accuracy: 50), filter), isTrue);
    });

    test('positions not later than the last one pass only within the '
        'accuracies, and do not replace it', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(seconds: 10), filter), isTrue);
      // The same time, 8 m away (accuracies 5 + 5 m).
      expect(accept(_at(north: 8, seconds: 10), filter), isTrue);
      // Earlier, 50 m away.
      expect(accept(_at(north: 50, seconds: 5), filter), isFalse);
      // Earlier, but close: passes, and the newer one stays the reference.
      expect(accept(_at(north: 2, seconds: 0), filter), isTrue);
      // About 100 m from the reference at 10 s, 1 s later: dropped, although
      // from the earlier position it would be under 10 m/s.
      expect(accept(_at(north: 110, seconds: 11), filter), isFalse);
    });

    test('positions that keep agreeing replace a wrong reference after '
        '10 s', () {
      const filter = PositionFilter(maxSpeed: 10);
      // A wrong first position, 5 km away; then positions once a second.
      expect(accept(_at(north: 5000), filter), isTrue);
      for (var t = 1; t <= 10; t++) {
        expect(
          accept(_at(north: t - 1.0, seconds: t.toDouble()), filter),
          isFalse,
        );
      }
      // The 11th position, 10 s after the first: the reference now.
      expect(accept(_at(north: 10, seconds: 11), filter), isTrue);
      expect(accept(_at(north: 11, seconds: 12), filter), isTrue);
      // The wrong place again is a jump now.
      expect(accept(_at(north: 5000, seconds: 13), filter), isFalse);
    });

    test('a wrong place that lasts a few seconds is dropped as a whole', () {
      const filter = PositionFilter(maxSpeed: 50);
      for (var t = 0; t <= 3; t++) {
        expect(
          accept(_at(north: t.toDouble(), seconds: t.toDouble()), filter),
          isTrue,
        );
      }
      // 2 km away for 5 s, as Wi-Fi positioning may report.
      for (var t = 4; t <= 8; t++) {
        expect(
          accept(_at(north: 2000, seconds: t.toDouble()), filter),
          isFalse,
        );
      }
      expect(accept(_at(north: 9, seconds: 9), filter), isTrue);
    });

    test('with positions 5 s apart, the third one replaces a wrong '
        'reference', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(north: 5000), filter), isTrue);
      expect(accept(_at(seconds: 5), filter), isFalse);
      expect(accept(_at(north: 5, seconds: 10), filter), isFalse);
      expect(accept(_at(north: 10, seconds: 15), filter), isTrue);
    });

    test('positions that keep agreeing replace a reference dated in the '
        'future', () {
      const filter = PositionFilter(maxSpeed: 10);
      // Dated a day ahead: later positions are dated before it.
      expect(
        accept(_at(timestamp: _now.add(const Duration(days: 1))), filter),
        isTrue,
      );
      expect(accept(_at(north: 20, seconds: 1), filter), isFalse);
      expect(accept(_at(north: 21, seconds: 6), filter), isFalse);
      expect(accept(_at(north: 22, seconds: 11), filter), isTrue);
      // 18 m less 10 m of accuracies in 2 s: compared with the one at 11 s.
      expect(accept(_at(north: 40, seconds: 13), filter), isTrue);
    });

    test('two dropped positions that disagree are both dropped', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(), filter), isTrue);
      expect(accept(_at(north: 5000, seconds: 1), filter), isFalse);
      expect(accept(_at(north: -5000, seconds: 2), filter), isFalse);
      // Agrees with the reference again.
      expect(accept(_at(north: 20, seconds: 3), filter), isTrue);
    });

    test('a position that disagrees starts the positions again', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(north: 5000), filter), isTrue);
      expect(accept(_at(seconds: 1), filter), isFalse);
      expect(accept(_at(north: 1, seconds: 6), filter), isFalse);
      expect(accept(_at(north: 3000, seconds: 7), filter), isFalse);
      // Would be the third over 10 s, but the one before disagrees.
      expect(accept(_at(north: 2, seconds: 11), filter), isFalse);
      expect(accept(_at(north: 3, seconds: 16), filter), isFalse);
      expect(accept(_at(north: 4, seconds: 21), filter), isTrue);
    });

    test('a position passed in between ends the positions that agree', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(), filter), isTrue);
      expect(accept(_at(north: 5000, seconds: 1), filter), isFalse);
      expect(accept(_at(north: 5001, seconds: 6), filter), isFalse);
      expect(accept(_at(north: 10, seconds: 7), filter), isTrue);
      // Would be the third over 10 s, but a position passed in between.
      expect(accept(_at(north: 5002, seconds: 11), filter), isFalse);
    });

    test('a jump delivered twice does not agree with itself', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(), filter), isTrue);
      final jump = _at(north: 5000, seconds: 1);
      expect(accept(jump, filter), isFalse);
      expect(accept(jump, filter), isFalse);
      // Dated the same as the dropped one: not a second position either.
      expect(accept(_at(north: 5001, seconds: 1), filter), isFalse);
      // The reference is still the first position.
      expect(accept(_at(north: 10, seconds: 2), filter), isTrue);
    });

    test('a position delivered again a moment later does not count', () {
      // iOS delivers a position again a few milliseconds later, dated a
      // millisecond later (from significant location changes).
      const filter = PositionFilter(maxSpeed: 50);
      expect(accept(_at(), filter), isTrue);
      expect(accept(_at(north: 2000, seconds: 20), filter), isFalse);
      expect(accept(_at(north: 2000, seconds: 20.001), filter), isFalse);
      // Would be the third over 10 s if the one delivered again counted.
      expect(accept(_at(north: 2010, seconds: 30), filter), isFalse);
      expect(accept(_at(north: 2020, seconds: 31), filter), isTrue);
    });

    test('a jump delivered again and positions faster than maxSpeed pass '
        'nothing', () {
      // As at 80 m/s with maxSpeed 50: every position disagrees with the one
      // before, except one delivered again.
      const filter = PositionFilter(maxSpeed: 50);
      expect(accept(_at(), filter), isTrue);
      for (var t = 1; t <= 60; t++) {
        expect(
          accept(_at(north: 80.0 * t, seconds: t.toDouble()), filter),
          isFalse,
        );
        expect(
          accept(_at(north: 80.0 * t, seconds: t + 0.001), filter),
          isFalse,
        );
      }
    });

    test('a dropped position dated in the future is replaced by the next', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(north: 5000), filter), isTrue);
      // 3000 km away, dated a day ahead: every later position is dated
      // before it.
      expect(
        accept(
          _at(north: 3000000, timestamp: _now.add(const Duration(days: 1))),
          filter,
        ),
        isFalse,
      );
      expect(accept(_at(seconds: 1), filter), isFalse);
      expect(accept(_at(north: 5, seconds: 6), filter), isFalse);
      expect(accept(_at(north: 10, seconds: 11), filter), isTrue);
    });

    test('positions less than a second after the one before do not '
        'count', () {
      const filter = PositionFilter(maxSpeed: 10);
      // A wrong first position, 5 km away; then positions twice a second.
      expect(accept(_at(north: 5000), filter), isTrue);
      expect(accept(_at(seconds: 1), filter), isFalse);
      expect(accept(_at(north: 1, seconds: 1.5), filter), isFalse);
      expect(accept(_at(north: 2, seconds: 2), filter), isFalse);
      // The third that counts, but only 1.5 s after the first.
      expect(accept(_at(north: 3, seconds: 2.5), filter), isFalse);
      expect(accept(_at(north: 4, seconds: 3), filter), isFalse);
      for (var t = 3.5; t < 11; t += 0.5) {
        expect(accept(_at(north: t, seconds: t), filter), isFalse);
      }
      expect(accept(_at(north: 11, seconds: 11), filter), isTrue);
    });

    test('positions dropped for accuracy or age in between do not end the '
        'positions that agree', () {
      const filter = PositionFilter(
        maxAccuracy: 50,
        maxAge: Duration(minutes: 1),
        maxSpeed: 10,
      );
      // A wrong first position, 15 km away.
      expect(accept(_at(north: 15000), filter), isTrue);
      // Good and coarse positions alternate, as Android may deliver them.
      expect(accept(_at(seconds: 1), filter), isFalse);
      expect(accept(_at(seconds: 2, accuracy: 100), filter), isFalse);
      expect(
        accept(
          _at(seconds: -120),
          filter,
          now: _now.add(const Duration(seconds: 3)),
        ),
        isFalse,
      );
      expect(accept(_at(north: 5, seconds: 6), filter), isFalse);
      expect(accept(_at(north: 7, seconds: 7, accuracy: 100), filter), isFalse);
      expect(accept(_at(north: 10, seconds: 11), filter), isTrue);
      expect(accept(_at(north: 15, seconds: 12), filter), isTrue);
    });

    test('an accuracy that is not a positive number counts as none', () {
      const filter = PositionFilter(maxSpeed: 10);
      expect(accept(_at(accuracy: double.nan), filter), isTrue);
      expect(accept(_at(north: 14, seconds: 1), filter), isTrue);
      expect(
        accept(_at(north: 100, seconds: 2, accuracy: double.nan), filter),
        isFalse,
      );
      // 25.5 m from the position at 1 s less its 5 m, in 2 s: 10.25 m/s;
      // within 10 m/s if the -1 counted as 1 m.
      expect(
        accept(_at(north: 39.5, seconds: 3, accuracy: -1), filter),
        isFalse,
      );
      // 24.5 m less 5 m in 2 s: 9.75 m/s; over 10 m/s if the -1 added to the
      // distance.
      expect(
        accept(_at(north: 38.5, seconds: 3, accuracy: -1), filter),
        isTrue,
      );
    });

    test('positions dropped for accuracy or age do not count', () {
      const filter = PositionFilter(maxAccuracy: 50, maxSpeed: 10);
      expect(accept(_at(), filter), isTrue);
      // Inaccurate: dropped before the speed is checked, not a reference.
      expect(
        accept(_at(north: 5000, seconds: 1, accuracy: 100), filter),
        isFalse,
      );
      expect(accept(_at(north: 10, seconds: 2), filter), isTrue);
    });

    test(
      'keeps the last position without maxSpeed, for a filter set later',
      () {
        expect(accept(_at(), const PositionFilter()), isTrue);
        expect(
          accept(_at(north: 5000, seconds: 1), const PositionFilter()),
          isTrue,
        );
        const filter = PositionFilter(maxSpeed: 10);
        // Compared with the 5 km position, the last one passed.
        expect(accept(_at(seconds: 2), filter), isFalse);
        expect(accept(_at(north: 5010, seconds: 3), filter), isTrue);
      },
    );
  });
}
