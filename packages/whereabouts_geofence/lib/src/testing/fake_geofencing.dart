import 'dart:async';

import 'package:flutter/foundation.dart';

import '../exceptions.dart';
import '../geofence.dart';
import '../platform.dart';

/// Installs a [FakeGeofencing].
abstract final class GeofencingTesting {
  /// Sends every `Geofencing` call to [fake] until [reset]. Call it in
  /// `setUp`.
  static void install(FakeGeofencing fake) => GeofencingRegistry.install(fake);

  /// Goes back to the platform. Call it in `tearDown`.
  static void reset() => GeofencingRegistry.reset();
}

/// A fake geofencing system for app tests: it keeps the added geofences in
/// memory, and [emit] sends events as the system would. Nothing reaches the
/// OS.
///
/// ```dart
/// late FakeGeofencing fake;
/// setUp(() => GeofencingTesting.install(fake = FakeGeofencing()));
/// tearDown(GeofencingTesting.reset);
///
/// test('greets at home', () async {
///   await Geofencing.add(
///     Geofence.circle(id: 'home', latitude: 35.68, longitude: 139.76, radius: 150),
///   );
///   await fake.emit(GeofenceEvent(
///     id: 'home',
///     transition: GeofenceTransition.enter,
///     timestamp: DateTime.now(),
///   ));
///   ...
/// });
/// ```
class FakeGeofencing extends GeofencingPlatform {
  /// Creates a fake with no geofences, no handler and [capabilities] that
  /// look like Android's.
  FakeGeofencing();

  final _geofences = <String, Geofence>{};
  final _controller = StreamController<GeofenceEvent>.broadcast(sync: true);
  GeofenceException? _addError;

  /// What `Geofencing.capabilities` returns. Its `maxGeofences` is also
  /// enforced by `Geofencing.add` (and `systemLimit` with
  /// [GeofenceRotation.none]), and dwell times are refused when
  /// `supportsDwell` is false. Android-like by default.
  GeofencingCapabilities capabilitiesValue = const GeofencingCapabilities(
    unavailableReason: null,
    maxGeofences: 1000,
    systemLimit: 100,
    maxRadius: null,
    supportsDwell: true,
    requiresBackgroundPermission: true,
  );

  /// The rotation mode set with `Geofencing.setRotation`.
  GeofenceRotation rotationValue = GeofenceRotation.nearest;

  /// The handler set with `Geofencing.setBackgroundHandler`, or null. Any
  /// function is accepted here, also a closure.
  GeofenceHandler? handler;

  /// The registered geofences by id.
  Map<String, Geofence> get geofences => Map.unmodifiable(_geofences);

  /// Makes `Geofencing.add` throw [error] (null to succeed again), for
  /// example a [GeofencePermissionException].
  void setAddError(GeofenceException? error) => _addError = error;

  /// Delivers [event] as the system would: to the [handler] (awaited), then
  /// to `Geofencing.events`. The geofence need not be registered.
  ///
  /// What the handler throws is reported to `FlutterError.onError`, as on the
  /// devices, and not thrown here. So a failing `expect` in the handler does
  /// not fail the test: check what the handler did after this call, or set
  /// `FlutterError.onError` in the test.
  Future<void> emit(GeofenceEvent event) async {
    try {
      await handler?.call(event);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'whereabouts_geofence',
          context: ErrorDescription('while handling a geofence event'),
        ),
      );
    } finally {
      _controller.add(event);
    }
  }

  @override
  Future<GeofencingCapabilities> capabilities() async => capabilitiesValue;

  @override
  Future<void> add(List<Geofence> geofences) async {
    if (_addError case final error?) throw error;
    final caps = capabilitiesValue;
    if (caps.unavailableReason case final reason?) {
      throw GeofenceUnavailableException(reason, 'FakeGeofencing: $reason.');
    }
    if (!caps.supportsDwell && geofences.any((g) => g.dwell != null)) {
      throw const GeofenceUnsupportedException(
        'FakeGeofencing: dwell is not supported.',
      );
    }
    final ids = {..._geofences.keys, for (final g in geofences) g.id};
    if (ids.length > caps.maxGeofences) {
      throw GeofenceLimitException(caps.maxGeofences);
    }
    if (rotationValue == GeofenceRotation.none &&
        ids.length > caps.systemLimit) {
      throw GeofenceLimitException(caps.systemLimit);
    }
    for (final g in geofences) {
      _geofences[g.id] = g;
    }
  }

  @override
  Future<void> remove(List<String> ids) async => ids.forEach(_geofences.remove);

  @override
  Future<void> removeAll() async => _geofences.clear();

  @override
  Future<List<Geofence>> registered() async => _geofences.values.toList();

  @override
  Stream<GeofenceEvent> get events => _controller.stream;

  @override
  Future<void> setRotation(GeofenceRotation rotation) async {
    if (rotation == GeofenceRotation.none &&
        _geofences.length > capabilitiesValue.systemLimit) {
      throw GeofenceLimitException(capabilitiesValue.systemLimit);
    }
    rotationValue = rotation;
  }

  @override
  Future<GeofenceRotation> rotation() async => rotationValue;

  @override
  Future<void> setBackgroundHandler(GeofenceHandler? handler) async =>
      this.handler = handler;
}
