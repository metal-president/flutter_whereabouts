import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/testing.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/testing.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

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
  late FakeTrackingAlways tracking;
  late FakeWhereabouts location;

  setUp(() {
    _handled.clear();
    TrackingAlwaysTesting.install(tracking = FakeTrackingAlways());
    WhereaboutsTesting.install(location = FakeWhereabouts());
  });

  tearDown(() {
    TrackingAlwaysTesting.reset();
    WhereaboutsTesting.reset();
  });

  test('setBackgroundHandler stores the handler', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    expect(tracking.handler, same(_handler));
    await tracking.emit(PositionUpdate(_position(35)));
    expect(_handled, [PositionUpdate(_position(35))]);
    expect(tracking.handled, [PositionUpdate(_position(35))]);
    await TrackingAlways.setBackgroundHandler(null);
    expect(tracking.handler, isNull);
  });

  test('a watch starts a session with its settings', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    const settings = WatchSettings(distanceFilter: 5);
    const trackingSettings = TrackingSettings(
      android: AndroidTrackingSettings(stopOnTaskRemoved: false),
    );
    const always = AlwaysSettings(pending: PendingBuffer.storage);
    final recorder = _Recorder(
      TrackingAlways.watch(settings, trackingSettings, always),
    );
    await pumpEventQueue();
    final session = tracking.activeSessions.single;
    expect(session.settings, settings);
    expect(session.tracking, trackingSettings);
    expect(session.always, always);
    expect(location.activeWatches, [settings]);
    await recorder.subscription.cancel();
    expect(session.isStopped, isTrue);
    expect(location.isWatching, isFalse);
  });

  test('stop ends the watches and the tracking after the end', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    final recorder = _Recorder(TrackingAlways.watch());
    await pumpEventQueue();
    tracking.resumed = true;
    expect(await TrackingAlways.isRunning(), isTrue);
    await TrackingAlways.stop();
    await pumpEventQueue();
    expect(recorder.done, isTrue);
    expect(recorder.errors, isEmpty);
    expect(location.isWatching, isFalse);
    expect(await TrackingAlways.isRunning(), isFalse);
  });

  test('with allEvents, every event goes to the handler', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    final recorder = _Recorder(TrackingAlways.watch());
    await pumpEventQueue();
    location.emit(PositionUpdate(_position(35.1)));
    location.emit(const Paused(PauseReason.automatic));
    await pumpEventQueue();
    expect(_handled, [
      PositionUpdate(_position(35.1)),
      const Paused(PauseReason.automatic),
    ]);
    expect(recorder.events, _handled);
    await recorder.subscription.cancel();
  });

  test('the filter applies to the stream and to the handler', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    const settings = WatchSettings(filter: PositionFilter(maxAccuracy: 20));
    final recorder = _Recorder(TrackingAlways.watch(settings));
    await pumpEventQueue();
    expect(tracking.activeSessions.single.settings, settings);
    location
      ..emit(
        PositionUpdate(
          Position(
            latitude: 35,
            longitude: 139,
            horizontalAccuracy: 50,
            timestamp: DateTime.utc(2026, 12, 2),
          ),
        ),
      )
      ..emit(PositionUpdate(_position(35.1)));
    await pumpEventQueue();
    expect(_handled, [PositionUpdate(_position(35.1))]);
    expect(recorder.events, _handled);
    await recorder.subscription.cancel();
  });

  test('without a handler the watch fails as on the devices', () async {
    final recorder = _Recorder(TrackingAlways.watch());
    await pumpEventQueue();
    expect(
      recorder.errors.single,
      isA<TrackingUnavailableException>().having(
        (e) => e.reason,
        'reason',
        TrackingUnavailableReason.handlerMissing,
      ),
    );
  });

  test('a missing permission ends the watch', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    tracking.setStartError(
      const TrackingPermissionException(TrackingPermission.always, 'm'),
    );
    final recorder = _Recorder(TrackingAlways.watch());
    await pumpEventQueue();
    expect(recorder.errors.single, isA<TrackingPermissionException>());
    expect(recorder.done, isTrue);
  });

  test('a failing handler does not stop the stream', () async {
    final reported = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = previous);
    await TrackingAlways.setBackgroundHandler(_failingHandler);
    final recorder = _Recorder(TrackingAlways.watch());
    await pumpEventQueue();
    location.emit(PositionUpdate(_position(35.3)));
    location.emit(PositionUpdate(_position(35.4)));
    await pumpEventQueue();
    expect(recorder.events, hasLength(2));
    expect(reported, hasLength(2));
    await recorder.subscription.cancel();
  });

  test('with afterAppEnded, running events skip the handler', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    final recorder = _Recorder(
      TrackingAlways.watch(
        const WatchSettings(),
        const TrackingSettings(),
        const AlwaysSettings(handlerScope: HandlerScope.afterAppEnded),
      ),
    );
    await pumpEventQueue();
    location.emit(PositionUpdate(_position(35.5)));
    await pumpEventQueue();
    expect(_handled, isEmpty);
    expect(recorder.events, hasLength(1));
    await tracking.emit(PositionUpdate(_position(35.6)));
    expect(_handled, [PositionUpdate(_position(35.6))]);
    await recorder.subscription.cancel();
  });

  test('the notification can change while the watch runs', () async {
    await TrackingAlways.setBackgroundHandler(_handler);
    final watch = TrackingAlways.watch();
    final recorder = _Recorder(watch);
    await pumpEventQueue();
    const notification = ForegroundNotification(title: '3 km');
    await watch.updateNotification(notification);
    expect(tracking.activeSessions.single.notification, notification);
    await recorder.subscription.cancel();
  });

  test('lastEnd tells how the tracking ended', () async {
    expect(await TrackingAlways.lastEnd(), isNull);
    tracking.lastEndValue = TrackingEnd(
      TrackingEndReason.permissionMissing,
      DateTime.utc(2026, 12, 2),
    );
    expect(
      (await TrackingAlways.lastEnd())!.reason,
      TrackingEndReason.permissionMissing,
    );
  });
}

final _handled = <LocationEvent>[];

@pragma('vm:entry-point')
void _handler(LocationEvent event) => _handled.add(event);

@pragma('vm:entry-point')
void _failingHandler(LocationEvent event) => throw StateError('failed');
