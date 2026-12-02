import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/src/platform.dart';
import 'package:whereabouts_tracking/testing.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

Position _position(double latitude) => Position(
  latitude: latitude,
  longitude: 139.76,
  horizontalAccuracy: 5,
  timestamp: DateTime.utc(2026, 12, 2),
);

/// Listens to [watch] and records what comes.
final class _Recorder {
  _Recorder(TrackingWatch watch) {
    subscription = watch.events.listen(
      events.add,
      onError: errors.add,
      onDone: () => done = true,
    );
  }

  late final StreamSubscription<LocationEvent> subscription;
  final events = <LocationEvent>[];
  final errors = <Object>[];
  var done = false;
}

void main() {
  late FakeTracking tracking;
  late FakeWhereabouts location;

  setUp(() {
    TrackingTesting.install(tracking = FakeTracking());
    WhereaboutsTesting.install(location = FakeWhereabouts());
  });

  tearDown(() {
    TrackingTesting.reset();
    WhereaboutsTesting.reset();
  });

  test('nothing starts before listening', () async {
    Tracking.watch();
    await pumpEventQueue();
    expect(tracking.sessions, isEmpty);
    expect(location.isWatching, isFalse);
  });

  test('listening starts the session, then the watch', () async {
    const settings = WatchSettings(accuracy: Accuracy.best, distanceFilter: 5);
    const trackingSettings = TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(title: 'Recording'),
        stopOnTaskRemoved: false,
      ),
      ios: IosTrackingSettings(showsIndicator: false),
    );
    final watch = Tracking.watch(settings, trackingSettings);
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    expect(tracking.activeSessions, hasLength(1));
    final session = tracking.activeSessions.single;
    expect(session.settings, settings);
    expect(session.tracking, trackingSettings);
    expect(location.activeWatches, [settings]);

    location.emit(PositionUpdate(_position(35.68)));
    location.emit(const Paused(PauseReason.automatic));
    await pumpEventQueue();
    expect(recorder.events, [
      PositionUpdate(_position(35.68)),
      const Paused(PauseReason.automatic),
    ]);
    await recorder.subscription.cancel();
  });

  test('cancelling stops the watch and the session', () async {
    final watch = Tracking.watch();
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    await recorder.subscription.cancel();
    expect(location.isWatching, isFalse);
    expect(tracking.activeSessions, isEmpty);
    expect(tracking.sessions.single.isStopped, isTrue);
    expect(watch.isEnded, isTrue);
  });

  test('a session that fails to start ends the watch with its error', () async {
    tracking.setStartError(
      const TrackingUnavailableException(
        TrackingUnavailableReason.notInForeground,
        'not in the foreground',
      ),
    );
    final recorder = _Recorder(Tracking.watch());
    await pumpEventQueue();
    expect(recorder.errors, [
      const TrackingUnavailableException(
        TrackingUnavailableReason.notInForeground,
        'not in the foreground',
      ),
    ]);
    expect(recorder.done, isTrue);
    expect(location.isWatching, isFalse);
  });

  test('a location error of the start ends the watch', () async {
    tracking.setStartError(const PermissionMissingException());
    final recorder = _Recorder(Tracking.watch());
    await pumpEventQueue();
    expect(recorder.errors.single, isA<PermissionMissingException>());
    expect(recorder.done, isTrue);
  });

  test(
    'an unexpected error of the start is a TrackingFailedException',
    () async {
      tracking.setStartError(StateError('boom'));
      final recorder = _Recorder(Tracking.watch());
      await pumpEventQueue();
      expect(recorder.errors.single, isA<TrackingFailedException>());
    },
  );

  test('an error of the watch ends the session', () async {
    final recorder = _Recorder(Tracking.watch());
    await pumpEventQueue();
    location.emitError(const PermissionMissingException());
    await pumpEventQueue();
    expect(recorder.errors.single, isA<PermissionMissingException>());
    expect(recorder.done, isTrue);
    expect(tracking.activeSessions, isEmpty);
  });

  test('a session ended without an error closes the stream', () async {
    final watch = Tracking.watch();
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    tracking.endAll();
    await pumpEventQueue();
    expect(recorder.errors, isEmpty);
    expect(recorder.done, isTrue);
    expect(location.isWatching, isFalse);
    expect(watch.isEnded, isTrue);
  });

  test('a session ended with an error ends the watch with it', () async {
    final recorder = _Recorder(Tracking.watch());
    await pumpEventQueue();
    const error = TrackingFailedException('stopped');
    tracking.endAll(error);
    await pumpEventQueue();
    expect(recorder.errors, [error]);
    expect(recorder.done, isTrue);
    expect(location.isWatching, isFalse);
  });

  test('update applies to the watch and the session', () async {
    final watch = Tracking.watch();
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    const changed = WatchSettings(
      accuracy: Accuracy.low,
      ios: IosWatchSettings(pausesAutomatically: true),
    );
    await watch.update(changed);
    expect(watch.settings, changed);
    expect(location.activeWatches, [changed]);
    expect(tracking.activeSessions.single.settings, changed);
    await recorder.subscription.cancel();
  });

  test('settings changed before listening are used at the start', () async {
    final watch = Tracking.watch();
    const changed = WatchSettings(accuracy: Accuracy.low);
    await watch.update(changed);
    const notification = ForegroundNotification(title: 'Changed');
    await watch.updateNotification(notification);
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    expect(location.activeWatches, [changed]);
    final session = tracking.activeSessions.single;
    expect(session.settings, changed);
    expect(session.notification, notification);
    await recorder.subscription.cancel();
  });

  test('updateNotification applies to the session', () async {
    final watch = Tracking.watch(
      const WatchSettings(),
      const TrackingSettings(
        android: AndroidTrackingSettings(stopOnTaskRemoved: false),
      ),
    );
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    const notification = ForegroundNotification.existing(42);
    await watch.updateNotification(notification);
    expect(tracking.activeSessions.single.notification, notification);
    expect(watch.tracking.android.notification, notification);
    expect(watch.tracking.android.stopOnTaskRemoved, isFalse);
    await recorder.subscription.cancel();
  });

  test('cancelling while the session starts stops it once started', () async {
    final starting = Completer<void>();
    final platform = _SlowPlatform(starting.future);
    TrackingTesting.install(platform);
    final recorder = _Recorder(Tracking.watch());
    await pumpEventQueue();
    var cancelled = false;
    final cancel = recorder.subscription.cancel().then((_) => cancelled = true);
    await pumpEventQueue();
    expect(cancelled, isFalse, reason: 'cancel waits for the start');
    starting.complete();
    await cancel;
    expect(platform.inner.sessions.single.isStopped, isTrue);
    expect(location.isWatching, isFalse);
  });

  test('update and cancel after the end do nothing', () async {
    final watch = Tracking.watch();
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    await recorder.subscription.cancel();
    await watch.update(const WatchSettings(accuracy: Accuracy.low));
    await watch.updateNotification(const ForegroundNotification(title: 'x'));
    expect(watch.settings, const WatchSettings());
    expect(
      tracking.sessions.single.notification,
      const ForegroundNotification(),
    );
  });

  test('invalid settings throw an ArgumentError', () {
    expect(
      () => Tracking.watch(const WatchSettings(distanceFilter: -1)),
      throwsArgumentError,
    );
    expect(
      () => Tracking.watch(
        const WatchSettings(),
        const TrackingSettings(
          android: AndroidTrackingSettings(
            notification: ForegroundNotification(id: 0),
          ),
        ),
      ),
      throwsArgumentError,
    );
    final watch = Tracking.watch();
    expect(
      () => watch.updateNotification(const ForegroundNotification.existing(0)),
      throwsArgumentError,
    );
    expect(
      () => watch.update(const WatchSettings(interval: Duration.zero)),
      throwsArgumentError,
    );
  });

  testWidgets('a start that does not answer times out and stops later', (
    tester,
  ) async {
    final starting = Completer<void>();
    final platform = _SlowPlatform(starting.future);
    TrackingTesting.install(platform);
    final errors = <Object>[];
    Tracking.watch().events.listen((_) {}, onError: errors.add);
    await tester.pump(Tracking.startTimeout);
    expect(errors.single, isA<TrackingTimeoutException>());
    starting.complete();
    await tester.pump();
    expect(platform.inner.sessions.single.isStopped, isTrue);
  });

  test('the stream allows one listener', () {
    final watch = Tracking.watch();
    watch.events.listen((_) {});
    expect(() => watch.events.listen((_) {}), throwsStateError);
  });

  test('the filter of the settings applies to the events', () async {
    const settings = WatchSettings(filter: PositionFilter(maxAccuracy: 20));
    final watch = Tracking.watch(settings);
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    expect(location.activeWatches, [settings]);
    expect(tracking.activeSessions.single.settings, settings);
    final inaccurate = Position(
      latitude: 35.68,
      longitude: 139.76,
      horizontalAccuracy: 50,
      timestamp: DateTime.utc(2026, 12, 2),
    );
    location
      ..emit(PositionUpdate(inaccurate))
      ..emit(PositionUpdate(_position(35.68)));
    await pumpEventQueue();
    expect(recorder.events, [PositionUpdate(_position(35.68))]);

    // update changes it for the watch and the session.
    const none = WatchSettings();
    await watch.update(none);
    expect(location.activeWatches, [none]);
    expect(tracking.activeSessions.single.settings, none);
    location.emit(PositionUpdate(inaccurate));
    await pumpEventQueue();
    expect(recorder.events.last, PositionUpdate(inaccurate));
    await recorder.subscription.cancel();
  });
}

/// A platform whose sessions start once [ready] completes.
final class _SlowPlatform extends FakeTracking {
  _SlowPlatform(this.ready);

  final Future<void> ready;
  final inner = FakeTracking();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) async {
    await ready;
    return inner.start(settings, tracking, onEnd: onEnd);
  }
}
