import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

void main() {
  test('defaults', () {
    const settings = AlwaysSettings();
    expect(settings.handlerScope, HandlerScope.allEvents);
    expect(settings.pending, PendingBuffer.memory);
  });

  test('copyWith and equality', () {
    const settings = AlwaysSettings();
    final scoped = settings.copyWith(handlerScope: HandlerScope.afterAppEnded);
    expect(scoped.handlerScope, HandlerScope.afterAppEnded);
    expect(scoped.pending, PendingBuffer.memory);
    expect(scoped, isNot(settings));
    final stored = settings.copyWith(pending: PendingBuffer.storage);
    expect(stored.pending, PendingBuffer.storage);
    expect(stored, isNot(settings));
    expect(stored, const AlwaysSettings(pending: PendingBuffer.storage));
    expect(
      stored.hashCode,
      const AlwaysSettings(pending: PendingBuffer.storage).hashCode,
    );
  });

  test('toString', () {
    expect(
      const AlwaysSettings().toString(),
      'AlwaysSettings(handlerScope: allEvents, pending: memory)',
    );
  });

  test('TrackingEnd keeps the time in UTC', () {
    final end = TrackingEnd(
      TrackingEndReason.stopped,
      DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    expect(end.time.isUtc, isTrue);
    expect(
      end,
      TrackingEnd(
        TrackingEndReason.stopped,
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      ),
    );
    expect(end.toString(), 'TrackingEnd(stopped, 2023-11-14T22:13:20.000Z)');
  });
}
