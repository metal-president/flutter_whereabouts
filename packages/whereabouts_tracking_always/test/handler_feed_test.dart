import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/src/handler_feed.dart';
import 'package:whereabouts_tracking_always/testing.dart';

/// A position [second] seconds after the start.
PositionUpdate _p(int second, {double accuracy = 5}) => PositionUpdate(
  Position(
    latitude: 35 + second / 1000,
    longitude: 139.76,
    horizontalAccuracy: accuracy,
    timestamp: DateTime.utc(2026, 12, 2).add(Duration(seconds: second)),
  ),
);

void main() {
  late FakeTrackingAlways platform;
  late HandlerFeed feed;

  setUp(() => feed = HandlerFeed.of(platform = FakeTrackingAlways()));

  List<LocationEvent> given() => platform.handled;

  test('one watch: every event, also equal ones', () {
    feed.add()
      ..onEvent(_p(1))
      ..onEvent(_p(1))
      ..onEvent(const ServiceDisabled())
      ..onEvent(const ServiceEnabled());
    expect(given(), [
      _p(1),
      _p(1),
      const ServiceDisabled(),
      const ServiceEnabled(),
    ]);
  });

  test('a new watch takes over with its first position, without a gap', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add();
    a.onEvent(_p(2));
    b.onEvent(SignalLost(DateTime.utc(2026, 12, 2)));
    a.onEvent(_p(3));
    // The system gives the new watch the last position it knows.
    b.onEvent(_p(3));
    a.onEvent(_p(4));
    b.onEvent(_p(4));
    b.onEvent(_p(5));
    a.onEvent(_p(5));
    expect(given(), [_p(1), _p(2), _p(3), _p(4), _p(5)]);
  });

  test('a new watch that ends before its first position changes nothing', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add();
    a.onEvent(_p(2));
    b.end();
    a.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), _p(3)]);
  });

  test('a position the ended watch did not deliver is not lost', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(1));
    a.onEvent(_p(2));
    b.end();
    a.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), _p(3)]);
  });

  test('a position the ended watch delivered is not repeated', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()
      ..onEvent(_p(1))
      ..onEvent(_p(2));
    b.end();
    a.onEvent(_p(2));
    a.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), _p(3)]);
  });

  test('a batch of positions given already is not repeated', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add();
    for (var i = 1; i <= 5; i++) {
      b.onEvent(_p(i));
    }
    b.end();
    for (var i = 2; i <= 6; i++) {
      a.onEvent(_p(i));
    }
    expect(given(), [for (var i = 1; i <= 6; i++) _p(i)]);
  });

  test('a batch from before the last position given is left out', () {
    // As with a distance filter: only some of the positions.
    feed.add()
      ..onEvent(_p(10))
      ..onEvent(_p(20));
    final b = feed.add();
    for (var i = 1; i <= 22; i++) {
      b.onEvent(_p(i));
    }
    expect(given(), [_p(10), _p(20), _p(21), _p(22)]);
  });

  test('an old position is not given when the source ends', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    a.onEvent(_p(3));
    b
      ..onEvent(_p(4))
      ..end();
    a.onEvent(_p(5));
    expect(given(), [_p(1), _p(2), _p(4), _p(5)]);
  });

  test('a clock set back does not hold positions back', () {
    final start = DateTime.utc(2026, 12, 2);
    feed.clock = () => start.add(const Duration(seconds: 1000));
    final a = feed.add()..onEvent(_p(1000));
    feed.clock = () => start.add(const Duration(seconds: 10));
    feed.add()
      ..onEvent(_p(1000))
      ..onEvent(_p(10))
      ..onEvent(_p(11))
      ..end();
    a
      ..onEvent(_p(11))
      ..onEvent(_p(12));
    expect(given(), [_p(1000), _p(10), _p(11), _p(12)]);
  });

  test('after a clock set back, a new watch repeats nothing', () {
    final start = DateTime.utc(2026, 12, 2);
    feed.clock = () => start.add(const Duration(seconds: 1000));
    final a = feed.add()..onEvent(_p(1000));
    feed.clock = () => start.add(const Duration(seconds: 11));
    a
      ..onEvent(_p(10))
      ..onEvent(_p(11));
    feed.add()
      ..onEvent(_p(11))
      ..onEvent(_p(12));
    expect(given(), [_p(1000), _p(10), _p(11), _p(12)]);
  });

  test('a clock set back does not repeat what another watch held', () {
    final start = DateTime.utc(2026, 12, 2);
    feed.clock = () => start.add(const Duration(seconds: 995));
    final a = feed.add();
    final b = feed.add()..onEvent(_p(995));
    // Both watches get each position, the older one first or last.
    a.onEvent(_p(995));
    a.onEvent(_p(996));
    feed.clock = () => start.add(const Duration(seconds: 11));
    b
      ..onEvent(_p(10))
      ..onEvent(_p(11));
    a.onEvent(_p(11));
    b.end();
    a.onEvent(_p(12));
    expect(given(), [_p(995), _p(10), _p(11), _p(12)]);
  });

  test('a clock minutes behind the positions repeats nothing', () {
    feed.clock = () =>
        DateTime.utc(2026, 12, 2).subtract(const Duration(minutes: 5));
    final a = feed.add();
    final b = feed.add();
    for (var i = 1; i <= 5; i++) {
      a.onEvent(_p(i));
      b.onEvent(_p(i));
    }
    b.end();
    a.onEvent(_p(6));
    expect(given(), [for (var i = 1; i <= 6; i++) _p(i)]);
  });

  test('of three watches, one with nothing new holds none back', () {
    final a = feed.add()..onEvent(_p(1));
    // As with a large distance filter: only the last known position.
    final b = feed.add()..onEvent(_p(1));
    final c = feed.add()..onEvent(_p(2));
    c.end();
    a
      ..onEvent(_p(3))
      ..onEvent(_p(4));
    b.onEvent(_p(5));
    expect(given(), [for (var i = 1; i <= 5; i++) _p(i)]);
  });

  test('a watch that did not report yet does not turn the services on', () {
    final a = feed.add()
      ..onEvent(_p(1))
      ..onEvent(const ServiceDisabled());
    final b = feed.add();
    a.end();
    expect(given(), [_p(1), const ServiceDisabled()]);
    b
      ..onEvent(const ServiceDisabled())
      ..onEvent(const ServiceEnabled())
      ..onEvent(_p(2));
    expect(given().last, _p(2));
    expect(given().whereType<ServiceEnabled>(), hasLength(1));
  });

  test('a running watch takes over before a paused one', () {
    final a = feed.add()..onEvent(_p(1));
    feed.add()
      ..onEvent(_p(1))
      ..onEvent(const Paused(PauseReason.automatic));
    final c = feed.add()..onEvent(_p(2));
    c.end();
    a.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), _p(3)]);
  });

  test('a position delivered again a moment later is not repeated', () {
    final first = _p(1);
    final again = PositionUpdate(
      Position(
        latitude: first.position.latitude,
        longitude: first.position.longitude,
        horizontalAccuracy: 5,
        timestamp: first.position.timestamp.add(
          const Duration(milliseconds: 1),
        ),
      ),
    );
    feed.add().onEvent(first);
    feed.add()
      ..onEvent(again)
      ..onEvent(_p(2));
    expect(given(), [first, _p(2)]);
  });

  test('while the source has no signal, another watch goes on', () {
    final a = feed.add()..onEvent(_p(1));
    // As with a filter that drops the positions indoors.
    final b = feed.add()..onEvent(_p(2));
    final lost = SignalLost(DateTime.utc(2026, 12, 2));
    b.onEvent(lost);
    a
      ..onEvent(_p(3))
      ..onEvent(_p(4));
    b.onEvent(_p(5));
    a.onEvent(_p(5));
    expect(given(), [_p(1), _p(2), lost, _p(3), _p(4), _p(5)]);
  });

  test('a clock behind the positions does not repeat a batch', () {
    feed.clock = () => DateTime.utc(2026, 12, 2);
    final a = feed.add();
    for (var i = 1; i <= 5; i++) {
      a.onEvent(_p(i));
    }
    final b = feed.add();
    for (var i = 1; i <= 6; i++) {
      b.onEvent(_p(i));
    }
    expect(given(), [for (var i = 1; i <= 6; i++) _p(i)]);
  });

  test('an old position given to a new watch does not take over', () {
    final a = feed.add()..onEvent(_p(10));
    final b = feed.add()..onEvent(_p(5));
    a.onEvent(_p(11));
    b.onEvent(_p(12));
    a.onEvent(_p(12));
    expect(given(), [_p(10), _p(11), _p(12)]);
  });

  test('the newest counts, not the last, when positions come late', () {
    feed.add()
      ..onEvent(_p(5))
      ..onEvent(_p(3));
    feed.add()
      ..onEvent(_p(5))
      ..onEvent(_p(6));
    expect(given(), [_p(5), _p(3), _p(6)]);
  });

  test('while the source is paused, another watch goes on', () {
    const paused = Paused(PauseReason.automatic);
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()
      ..onEvent(_p(2))
      ..onEvent(paused);
    a
      ..onEvent(_p(2))
      ..onEvent(_p(3))
      ..onEvent(_p(4));
    b
      ..onEvent(const Resumed())
      ..onEvent(_p(5));
    a.onEvent(_p(6));
    expect(given(), [
      _p(1),
      _p(2),
      paused,
      const Resumed(),
      _p(3),
      _p(4),
      _p(5),
    ]);
  });

  test('a handler that stops while a watch takes over gets no more', () async {
    await platform.setBackgroundHandler((event) {
      if (event == _p(3)) feed.endAll();
    });
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    a
      ..onEvent(_p(3))
      ..onEvent(const ServiceDisabled());
    b.end();
    expect(given(), [_p(1), _p(2), _p(3)]);
    // Nothing is left for the next recording.
    feed.add().onEvent(_p(4));
    feed.add().onEvent(_p(5));
    expect(given(), [_p(1), _p(2), _p(3), _p(4), _p(5)]);
  });

  test('within one watch, positions are never left out', () {
    feed.add()
      ..onEvent(_p(5))
      ..onEvent(_p(3))
      ..onEvent(_p(3));
    expect(given(), [_p(5), _p(3), _p(3)]);
  });

  test('the newest that has a position takes over from an ended one', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    final c = feed.add()..onEvent(_p(3));
    final waiting = feed.add();
    c.end();
    b.onEvent(_p(4));
    a.onEvent(_p(5));
    b.end();
    a.onEvent(_p(6));
    waiting.onEvent(_p(7));
    a.onEvent(_p(8));
    // 5 was the last position when b ended.
    expect(given(), [_p(1), _p(2), _p(3), _p(4), _p(5), _p(6), _p(7)]);
  });

  test('location services off and on reach the handler once', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    for (final event in [const ServiceDisabled(), const ServiceEnabled()]) {
      a.onEvent(event);
      b.onEvent(event);
    }
    expect(given(), [
      _p(1),
      _p(2),
      const ServiceDisabled(),
      const ServiceEnabled(),
    ]);
  });

  // A watch that starts once location services are on again says nothing
  // about them.
  test('a watch started after location services came on again ends off', () {
    final a = feed.add()
      ..onEvent(_p(1))
      ..onEvent(const ServiceDisabled());
    final b = feed.add()..onEvent(_p(2));
    a.onEvent(const ServiceEnabled());
    b.onEvent(_p(3));
    expect(given(), [
      _p(1),
      const ServiceDisabled(),
      const ServiceEnabled(),
      _p(2),
      _p(3),
    ]);
  });

  test('the same when the other watch ends before the first position', () {
    final a = feed.add()
      ..onEvent(_p(1))
      ..onEvent(const ServiceDisabled());
    final b = feed.add();
    a.end();
    // The position from before is left out, and tells nothing.
    b.onEvent(_p(1));
    expect(given(), [_p(1), const ServiceDisabled()]);
    b.onEvent(_p(2));
    expect(given(), [
      _p(1),
      const ServiceDisabled(),
      const ServiceEnabled(),
      _p(2),
    ]);
  });

  test('without a position yet, any watch can take over', () {
    final a = feed.add();
    final b = feed.add();
    final c = feed.add();
    a.end();
    b.onEvent(_p(1));
    b.onEvent(_p(2));
    c.onEvent(_p(3));
    b.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), _p(3)]);
  });

  test('a late position does not end location services off', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()
      ..onEvent(_p(2))
      ..onEvent(const ServiceDisabled());
    a
      ..onEvent(const ServiceDisabled())
      ..onEvent(_p(3));
    b.end();
    a.onEvent(const ServiceEnabled());
    expect(given(), [
      _p(1),
      _p(2),
      const ServiceDisabled(),
      _p(3),
      const ServiceEnabled(),
    ]);
  });

  test('a lost signal of another watch is not told', () {
    const paused = Paused(PauseReason.automatic);
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()
      ..onEvent(_p(2))
      ..onEvent(paused);
    a.onEvent(SignalLost(DateTime.utc(2026, 12, 2)));
    b.end();
    a.onEvent(_p(3));
    expect(given(), [_p(1), _p(2), paused, const Resumed(), _p(3)]);
  });

  test('when every watch ends, none takes over', () {
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    a.onEvent(_p(3));
    b.onEvent(const Paused(PauseReason.automatic));
    feed.endAll();
    b.end();
    a
      ..onEvent(_p(4))
      ..end();
    expect(given(), [_p(1), _p(2), const Paused(PauseReason.automatic)]);
  });

  test('taking over from a paused watch resumes', () {
    const paused = Paused(PauseReason.automatic);
    final a = feed.add()
      ..onEvent(_p(1))
      ..onEvent(paused);
    final b = feed.add()..onEvent(_p(2));
    b.onEvent(paused);
    a.onEvent(const Resumed());
    b.end();
    a.onEvent(_p(3));
    expect(given(), [
      _p(1),
      paused,
      const Resumed(),
      _p(2),
      paused,
      const Resumed(),
      _p(3),
    ]);
  });

  test('a watch that is paused tells so when it takes over', () {
    const paused = Paused(PauseReason.automatic);
    final a = feed.add()..onEvent(_p(1));
    final b = feed.add()..onEvent(_p(2));
    a
      ..onEvent(_p(3))
      ..onEvent(paused);
    b.end();
    a.onEvent(const Resumed());
    expect(given(), [_p(1), _p(2), _p(3), paused, const Resumed()]);
  });

  test('an ended watch gives nothing more, and nothing stays', () {
    final a = feed.add()..onEvent(_p(1));
    a
      ..end()
      ..end()
      ..onEvent(_p(2));
    feed.add().onEvent(_p(1));
    expect(given(), [_p(1), _p(1)]);
  });
}
