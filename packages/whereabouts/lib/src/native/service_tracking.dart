import 'dart:async';

import 'package:grant_location/grant_location.dart' show ServiceStatus;

import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../settings.dart';

/// Throws if the service status read by [read] says a position cannot be
/// determined. If it cannot be read, the request goes ahead: the platform
/// reports location services off itself.
Future<void> checkServiceStatusOf(Future<ServiceStatus> Function() read) async {
  final ServiceStatus status;
  try {
    status = await read();
  } catch (_) {
    return;
  }
  checkServiceStatus(status);
}

/// Throws if [status] says a position cannot be determined: location
/// services off, or no location hardware.
void checkServiceStatus(ServiceStatus status) {
  switch (status) {
    case ServiceStatus.disabled:
      throw const ServiceDisabledException();
    case ServiceStatus.notAvailable:
      throw const UnavailableException(
        UnavailableReason.noProvider,
        'The device cannot determine its location.',
      );
    case ServiceStatus.enabled ||
        ServiceStatus.unknown ||
        ServiceStatus.unsupported:
      return;
  }
}

/// A native watch together with the state of location services.
///
/// The state comes from a stream of service statuses (the location service
/// status of `package:grant_location`), whose first value is the current one:
///
/// - turned off: [ServiceDisabled]; [SignalLost] events of the native watch
///   are dropped while off, since no position is expected;
/// - turned on again: [ServiceEnabled], and the native watch registers its
///   updates again (updates registered while location services were off may
///   not be delivered otherwise);
/// - no location hardware ([ServiceStatus.notAvailable]): the watch ends
///   with an [UnavailableException].
final class ServiceTrackingWatch implements PlatformWatch {
  /// Starts the native watch with [start] and follows [serviceStatus].
  ServiceTrackingWatch({
    required this._settings,
    required Stream<ServiceStatus> serviceStatus,
    required PlatformWatch Function(
      void Function(LocationEvent event) onEvent,
      void Function(WhereaboutsException error) onError,
    )
    start,
    required this._onEvent,
    required this._onError,
  }) {
    _native = start(_nativeEvent, _fail);
    if (_ended) return;
    _subscription = serviceStatus.listen(
      _serviceStatus,
      // Without a service status, the watch goes on as if location services
      // were on.
      onError: (Object _) {},
    );
  }

  final void Function(LocationEvent event) _onEvent;
  final void Function(WhereaboutsException error) _onError;
  WatchSettings _settings;
  late final PlatformWatch _native;
  StreamSubscription<ServiceStatus>? _subscription;
  bool _serviceOff = false;
  bool _ended = false;

  void _nativeEvent(LocationEvent event) {
    if (_ended) return;
    if (_serviceOff && event is SignalLost) return;
    _onEvent(event);
  }

  void _serviceStatus(ServiceStatus status) {
    if (_ended) return;
    switch (status) {
      case ServiceStatus.disabled:
        if (_serviceOff) return;
        _serviceOff = true;
        _onEvent(const ServiceDisabled());
      case ServiceStatus.notAvailable:
        unawaited(_native.stop());
        _fail(
          const UnavailableException(
            UnavailableReason.noProvider,
            'The device cannot determine its location.',
          ),
        );
      case ServiceStatus.enabled ||
          ServiceStatus.unknown ||
          ServiceStatus.unsupported:
        if (!_serviceOff) return;
        _serviceOff = false;
        _onEvent(const ServiceEnabled());
        unawaited(_native.update(_settings));
    }
  }

  void _fail(WhereaboutsException error) {
    if (_ended) return;
    _ended = true;
    unawaited(_subscription?.cancel());
    _onError(error);
  }

  @override
  Future<void> update(WatchSettings settings) {
    _settings = settings;
    return _ended ? Future.value() : _native.update(settings);
  }

  @override
  Future<void> stop() async {
    if (_ended) return;
    _ended = true;
    await _subscription?.cancel();
    await _native.stop();
  }
}
