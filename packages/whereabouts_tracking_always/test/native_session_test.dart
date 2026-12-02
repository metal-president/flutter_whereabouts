import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/src/native/native_session.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

final class _Session implements TrackingSession {
  @override
  Future<void> stop() async {}

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> update(WatchSettings settings) async {}

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {}
}

void main() {
  group('errorOf', () {
    test('maps every code', () {
      expect(errorOf(NativeCode.started, null), isNull);
      expect(errorOf(NativeCode.taskRemoved, null), isNull);
      expect(
        errorOf(NativeCode.permissionMissing, null),
        isA<PermissionMissingException>(),
      );
      expect(
        errorOf(NativeCode.missingUsageDescription, null),
        isA<PermissionMissingException>().having(
          (e) => e.message,
          'message',
          contains('NSLocationWhenInUseUsageDescription'),
        ),
      );
      TrackingUnavailableReason? reason(int code) =>
          (errorOf(code, null) as TrackingUnavailableException?)?.reason;
      expect(
        reason(NativeCode.backgroundModeMissing),
        TrackingUnavailableReason.backgroundModeMissing,
      );
      expect(
        reason(NativeCode.notInForeground),
        TrackingUnavailableReason.notInForeground,
      );
      expect(
        reason(NativeCode.notificationNotFound),
        TrackingUnavailableReason.notificationNotFound,
      );
      expect(
        reason(NativeCode.handlerMissing),
        TrackingUnavailableReason.handlerMissing,
      );
      expect(
        errorOf(NativeCode.backgroundPermissionMissing, null),
        isA<TrackingPermissionException>().having(
          (e) => e.missing,
          'missing',
          TrackingPermission.always,
        ),
      );
      expect(
        errorOf(NativeCode.stoppedBySystem, null),
        isA<TrackingFailedException>(),
      );
      expect(errorOf(99, null), isA<TrackingFailedException>());
      expect(errorOf(NativeCode.stopped, null), isNull);
      expect(
        (errorOf(
          NativeCode.serviceFailed,
          'why',
        ) as TrackingFailedException).message,
        'why',
      );
    });
  });

  group('NativeSessionState', () {
    late List<Object?> ends;
    late int closes;
    late NativeSessionState state;

    setUp(() {
      ends = [];
      closes = 0;
      state = NativeSessionState(
        session: _Session.new,
        onEnd: ends.add,
        close: () => closes++,
      );
    });

    test('the first code starts the session', () async {
      state.receive(NativeCode.started, null);
      expect(await state.started, isA<_Session>());
      expect(state.isEnded, isFalse);
      expect(closes, 0);
    });

    test('a failure before the start fails it and closes', () async {
      state.receive(NativeCode.notInForeground, null);
      await expectLater(
        state.started,
        throwsA(
          isA<TrackingUnavailableException>().having(
            (e) => e.reason,
            'reason',
            TrackingUnavailableReason.notInForeground,
          ),
        ),
      );
      expect(state.isEnded, isTrue);
      expect(closes, 1);
      expect(ends, isEmpty);
    });

    test('an end without an error before the start ends it cleanly', () async {
      state.receive(NativeCode.stopped, null);
      await state.started;
      expect(ends, [null]);
      expect(closes, 1);
      expect(state.isEnded, isTrue);
    });

    test('a later code ends the session through onEnd', () async {
      state.receive(NativeCode.started, null);
      await state.started;
      state.receive(NativeCode.started, null);
      expect(ends, isEmpty);
      state.receive(NativeCode.taskRemoved, null);
      expect(ends, [null]);
      expect(closes, 1);
      state.receive(NativeCode.stoppedBySystem, null);
      expect(ends, [null]);
    });

    test('a later failure is passed to onEnd', () async {
      state.receive(NativeCode.started, null);
      await state.started;
      state.receive(NativeCode.permissionMissing, null);
      expect(ends.single, isA<PermissionMissingException>());
    });

    test('stop closes once and silences later codes', () async {
      state.receive(NativeCode.started, null);
      await state.started;
      expect(state.stop(), isTrue);
      expect(state.stop(), isFalse);
      state.receive(NativeCode.taskRemoved, null);
      expect(ends, isEmpty);
      expect(closes, 1);
    });
  });
}
