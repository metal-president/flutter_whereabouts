import 'dart:async';

import 'exceptions.dart';
import 'geofence.dart';
import 'platform_stub.dart' if (dart.library.ffi) 'native/native_platform.dart';

/// A function that handles geofence events: a top-level or static function
/// marked `@pragma('vm:entry-point')`, so that it can also run in a
/// background isolate. See `Geofencing.setBackgroundHandler`.
typedef GeofenceHandler = FutureOr<void> Function(GeofenceEvent event);

/// What a platform implements. Internal: apps use `Geofencing`, tests use
/// `FakeGeofencing`.
///
/// Rules for implementations:
/// - Every returned future completes; the native ones have their own
///   timeouts.
/// - Errors are [GeofenceException]s.
/// - The arguments are already checked by `Geofencing`.
abstract class GeofencingPlatform {
  /// Allows subclasses.
  const GeofencingPlatform();

  /// What geofencing can do here.
  Future<GeofencingCapabilities> capabilities();

  /// Registers [geofences], replacing those with the same ids. All or none.
  Future<void> add(List<Geofence> geofences);

  /// Removes the geofences with [ids]; unknown ids are ignored.
  Future<void> remove(List<String> ids);

  /// Removes every geofence of this package.
  Future<void> removeAll();

  /// The registered geofences.
  Future<List<Geofence>> registered();

  /// Events while a listener is attached.
  Stream<GeofenceEvent> get events;

  /// Sets how geofences beyond the system's limit are handled.
  Future<void> setRotation(GeofenceRotation rotation);

  /// How geofences beyond the system's limit are handled.
  Future<GeofenceRotation> rotation();

  /// Stores [handler] (null to clear) for every later event.
  Future<void> setBackgroundHandler(GeofenceHandler? handler);
}

/// The platform for platforms without geofencing.
final class UnavailablePlatform extends GeofencingPlatform {
  /// Creates the platform.
  const UnavailablePlatform();

  static const _error = GeofenceUnavailableException(
    GeofenceUnavailableReason.unsupportedPlatform,
    'This platform has no geofencing.',
  );

  @override
  Future<GeofencingCapabilities> capabilities() async =>
      const GeofencingCapabilities(
        unavailableReason: GeofenceUnavailableReason.unsupportedPlatform,
        maxGeofences: 0,
        systemLimit: 0,
        maxRadius: null,
        supportsDwell: false,
        requiresBackgroundPermission: false,
      );

  @override
  Future<void> add(List<Geofence> geofences) => Future.error(_error);

  @override
  Future<void> remove(List<String> ids) async {}

  @override
  Future<void> removeAll() async {}

  @override
  Future<List<Geofence>> registered() async => const [];

  @override
  Stream<GeofenceEvent> get events => const Stream.empty();

  @override
  Future<void> setRotation(GeofenceRotation rotation) async {}

  @override
  Future<GeofenceRotation> rotation() async => GeofenceRotation.nearest;

  @override
  Future<void> setBackgroundHandler(GeofenceHandler? handler) =>
      Future.error(_error);
}

/// Picks the platform implementation.
abstract final class GeofencingRegistry {
  static GeofencingPlatform? _override;

  /// The installed test platform, else the native one.
  static GeofencingPlatform get platform => _override ?? _native;

  static final GeofencingPlatform _native = createPlatform();

  /// Sends every call to [platform] until [reset]. For tests; use
  /// `GeofencingTesting.install` from
  /// `package:whereabouts_geofence/testing.dart`.
  static void install(GeofencingPlatform platform) => _override = platform;

  /// Goes back to the native implementation.
  static void reset() => _override = null;
}
