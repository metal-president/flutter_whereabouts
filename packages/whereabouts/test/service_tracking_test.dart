import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:grant_location/grant_location.dart' show ServiceStatus;
import 'package:whereabouts/src/native/service_tracking.dart';
import 'package:whereabouts/src/platform.dart';
import 'package:whereabouts/whereabouts.dart';

/// A native watch whose events the test sends.
final class _Native implements PlatformWatch {
  late void Function(LocationEvent event) onEvent;
  late void Function(WhereaboutsException error) onError;
  final updates = <WatchSettings>[];
  var stopped = false;

  @override
  Future<void> update(WatchSettings settings) async => updates.add(settings);

  @override
  Future<void> stop() async => stopped = true;
}

void main() {
  late StreamController<ServiceStatus> service;
  late _Native native;
  late List<Object> received;
  late ServiceTrackingWatch watch;
  const settings = WatchSettings(distanceFilter: 10);

  SignalLost signalLost() => SignalLost(DateTime.utc(2026));

  setUp(() {
    service = StreamController<ServiceStatus>();
    native = _Native();
    received = [];
    watch = ServiceTrackingWatch(
      settings: settings,
      serviceStatus: service.stream,
      start: (onEvent, onError) => native
        ..onEvent = onEvent
        ..onError = onError,
      onEvent: received.add,
      onError: received.add,
    );
  });

  tearDown(() => service.close());

  test('passes native events through while location services are on', () async {
    service.add(ServiceStatus.enabled);
    await pumpEventQueue();
    native.onEvent(signalLost());
    native.onEvent(const Resumed());
    expect(received, [signalLost(), const Resumed()]);
  });

  test('reports location services off and on, and registers again', () async {
    service.add(ServiceStatus.enabled);
    service.add(ServiceStatus.disabled);
    await pumpEventQueue();
    // No position is expected while off.
    native.onEvent(signalLost());
    service.add(ServiceStatus.disabled);
    service.add(ServiceStatus.enabled);
    await pumpEventQueue();
    expect(received, [const ServiceDisabled(), const ServiceEnabled()]);
    expect(native.updates, [settings]);
  });

  test('reports location services off at the start', () async {
    service.add(ServiceStatus.disabled);
    await pumpEventQueue();
    expect(received, [const ServiceDisabled()]);
    expect(native.updates, isEmpty);
  });

  test('registers again with the latest settings', () async {
    service.add(ServiceStatus.disabled);
    await pumpEventQueue();
    const low = WatchSettings(accuracy: Accuracy.low);
    await watch.update(low);
    service.add(ServiceStatus.enabled);
    await pumpEventQueue();
    expect(native.updates, [low, low]);
  });

  test('ends when the device cannot determine its location', () async {
    service.add(ServiceStatus.notAvailable);
    await pumpEventQueue();
    expect(native.stopped, isTrue);
    expect(received.single, isA<UnavailableException>());
    service.add(ServiceStatus.disabled);
    native.onEvent(const Resumed());
    await pumpEventQueue();
    expect(received, hasLength(1));
  });

  test('an error of the native watch ends it and stops following', () async {
    native.onError(const PermissionMissingException());
    service.add(ServiceStatus.disabled);
    await pumpEventQueue();
    expect(received.single, isA<PermissionMissingException>());
    expect(service.hasListener, isFalse);
  });

  test('stop stops the native watch and the service stream', () async {
    await watch.stop();
    expect(native.stopped, isTrue);
    expect(service.hasListener, isFalse);
    native.onEvent(const Resumed());
    expect(received, isEmpty);
  });

  test('an error of the service stream does not end the watch', () async {
    service.addError(StateError('no status'));
    await pumpEventQueue();
    native.onEvent(const Resumed());
    expect(received, [const Resumed()]);
  });

  group('checkServiceStatus', () {
    test('throws for location services off or unavailable', () {
      expect(
        () => checkServiceStatus(ServiceStatus.disabled),
        throwsA(isA<ServiceDisabledException>()),
      );
      expect(
        () => checkServiceStatus(ServiceStatus.notAvailable),
        throwsA(
          isA<UnavailableException>().having(
            (e) => e.reason,
            'reason',
            UnavailableReason.noProvider,
          ),
        ),
      );
    });

    test('goes ahead when the status cannot be read', () async {
      await checkServiceStatusOf(() => Future.error(StateError('no status')));
      await expectLater(
        checkServiceStatusOf(() async => ServiceStatus.disabled),
        throwsA(isA<ServiceDisabledException>()),
      );
    });

    test('lets other statuses through', () {
      checkServiceStatus(ServiceStatus.enabled);
      checkServiceStatus(ServiceStatus.unknown);
      checkServiceStatus(ServiceStatus.unsupported);
    });
  });
}
