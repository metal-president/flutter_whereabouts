import 'dart:async';

import 'exceptions.dart';
import 'geofence.dart';
import 'platform.dart';

/// Geofencing: events when the device enters or leaves regions, also while
/// the app is not running.
///
/// iOS uses Core Location region monitoring, Android the geofencing API of
/// Google Play services. This package never asks for permissions: geofences
/// need location at all times and precise location (see
/// [GeofencingCapabilities.requiresBackgroundPermission]); without them
/// [add] throws a [GeofencePermissionException].
///
/// Events go to the handler of [setBackgroundHandler], in the app's isolate
/// while it runs and in a background isolate otherwise, and to [events]
/// while it has listeners. The system keeps each event until Dart has
/// handled it.
///
/// Every future completes: the system's answer is awaited for at most
/// about 10 seconds, then a [GeofenceTimeoutException] is thrown. Errors are
/// [GeofenceException]s.
abstract final class Geofencing {
  /// What geofencing can do on this device: whether it is available, the
  /// limits, and which features are supported.
  static Future<GeofencingCapabilities> capabilities() =>
      GeofencingRegistry.platform.capabilities();

  /// Registers [geofence], replacing a registered one with the same id.
  ///
  /// When the registered one is equal to [geofence], it goes on: an
  /// [GeofenceTransition.enter] or [GeofenceTransition.dwell] already
  /// reported is not reported a second time, and an exit check in progress
  /// goes on. So this can be called every time the app starts. To find out
  /// again whether the device is inside, [remove] the geofence first, then
  /// add it with [Geofence.initialTrigger].
  ///
  /// Up to [GeofencingCapabilities.maxGeofences] geofences can be registered;
  /// beyond what the system monitors at a time, [setRotation] decides which
  /// ones it monitors.
  ///
  /// Throws [GeofencePermissionException] without location at all times or
  /// precise location, [GeofenceUnavailableException] when geofencing
  /// cannot be used, [GeofenceLimitException] over the limit and
  /// [GeofenceUnsupportedException] for a dwell time on iOS.
  static Future<void> add(Geofence geofence) => addAll([geofence]);

  /// Registers [geofences], replacing registered ones with the same ids;
  /// those equal to the registered ones go on (see [add]).
  /// Either all are added or none (see [add] for the errors).
  ///
  /// Throws an [ArgumentError] if two of them have the same id.
  static Future<void> addAll(Iterable<Geofence> geofences) async {
    final list = List<Geofence>.of(geofences);
    final ids = <String>{};
    for (final g in list) {
      if (!ids.add(g.id)) {
        throw ArgumentError.value(g.id, 'geofences', 'duplicate id');
      }
    }
    if (list.isEmpty) return;
    return GeofencingRegistry.platform.add(list);
  }

  /// Removes the geofence with [id]. Does nothing if there is none.
  static Future<void> remove(String id) => removeAll([id]);

  /// Removes the geofences with [ids], or every geofence of this package
  /// when [ids] is null. Unknown ids are ignored.
  static Future<void> removeAll([Iterable<String>? ids]) {
    if (ids == null) return GeofencingRegistry.platform.removeAll();
    final list = ids.toSet().toList();
    if (list.isEmpty) return Future.value();
    return GeofencingRegistry.platform.remove(list);
  }

  /// The geofences this package has registered, in no particular order.
  static Future<List<Geofence>> registered() async =>
      List.unmodifiable(await GeofencingRegistry.platform.registered());

  /// Sets how geofences beyond the system's limit are handled, for this app
  /// from now on (the setting is kept), and chooses the monitored geofences
  /// again. [GeofenceRotation.nearest] by default. On Android, while
  /// location, Google Location Accuracy or the permission is off, the
  /// setting is kept and the geofences are chosen with the next add,
  /// rotation change or app start.
  ///
  /// Throws [GeofenceLimitException] for [GeofenceRotation.none] when more
  /// geofences are registered than the system allows; the setting stays.
  static Future<void> setRotation(GeofenceRotation rotation) =>
      GeofencingRegistry.platform.setRotation(rotation);

  /// How geofences beyond the system's limit are handled.
  static Future<GeofenceRotation> rotation() =>
      GeofencingRegistry.platform.rotation();

  /// Geofence events, while this stream has listeners.
  ///
  /// Events that came while nothing could handle them (no listener and no
  /// handler) are delivered to the first listener, so they can be late:
  /// check [GeofenceEvent.timestamp]. A handler set after that does not get
  /// them: call [setBackgroundHandler] first.
  ///
  /// Each event goes to one isolate: when the app's isolate is listening or
  /// has a handler, events come here; otherwise they go to the background
  /// handler.
  static Stream<GeofenceEvent> get events => GeofencingRegistry.platform.events;

  /// Sets the function that handles every event, or clears it (null).
  ///
  /// [handler] must be a top-level or static function marked
  /// `@pragma('vm:entry-point')`: when the app is not running, the system
  /// starts it in the background and this package calls [handler] in a new
  /// isolate, without the app's UI. While the app runs and has called this
  /// method, [handler] runs in the app's isolate instead. Either way it is
  /// called once for each event, and the event is kept until it returns (or
  /// fails, or about 25 seconds have passed): if the app is ended before
  /// that, the event comes again.
  ///
  /// Call it every time the app starts, before listening to [events], for
  /// example in `main`: after an update of the app that renamed or moved
  /// [handler], it is not found before that, and the events wait for this
  /// call or the first listener. Call it with null when the app does not use
  /// a handler any more.
  ///
  /// Throws an [ArgumentError] if [handler] is not a top-level or static
  /// function.
  static Future<void> setBackgroundHandler(GeofenceHandler? handler) =>
      GeofencingRegistry.platform.setBackgroundHandler(handler);
}
