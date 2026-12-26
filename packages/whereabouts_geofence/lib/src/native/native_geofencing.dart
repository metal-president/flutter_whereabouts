import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show CallbackHandle, PluginUtilities;

import 'package:flutter/foundation.dart';

import '../exceptions.dart';
import '../geofence.dart';
import '../platform.dart';
import 'codec.dart';
import 'dispatcher.dart';

/// What the Swift and Java bridges offer, wrapped by [NativeGeofencing].
abstract interface class GeofenceBridge {
  /// Starts a request and completes with its JSON result. [argument] is
  /// the JSON argument of `add` and `remove`, else null.
  Future<String> request(BridgeRequest request, String? argument);

  /// Sends the events to [onEvent] as JSON messages until [stopReceiving]
  /// with the same [receiver] number, or until the engine goes away.
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  });

  /// Stops sending events to [receiver]. Events it has not acknowledged go
  /// to another receiver.
  void stopReceiving(int receiver);

  /// Marks the event [seq] as handled: the bridge forgets it.
  void acknowledge(int seq);

  /// Stores the callback handles of the dispatcher and the handler (0 and 0
  /// to clear them).
  void storeHandles(int dispatcher, int handler);

  /// The stored handler's callback handle, or 0.
  int handlerHandle();
}

/// A request of [GeofenceBridge.request].
enum BridgeRequest {
  capabilities,
  add,
  remove,
  removeAll,
  registered,
  setRotation,
  rotation,
}

/// The platform for iOS and Android, on top of a [GeofenceBridge].
///
/// Event delivery: this isolate receives events while [events] has
/// listeners, a handler is set here, or it is the background isolate. Each
/// event runs the handler (this isolate's, else the stored one), goes to
/// [events] and is then acknowledged. Events are handled one at a time, in
/// order.
abstract base class NativeGeofencing extends GeofencingPlatform {
  /// Creates the platform.
  NativeGeofencing();

  /// The bridge; created on first use.
  @protected
  GeofenceBridge get bridge;

  /// How long a handler may run before the event is acknowledged anyway.
  static const handlerTimeout = Duration(seconds: 25);

  late final _controller = StreamController<GeofenceEvent>.broadcast(
    onListen: _updateReceiving,
    onCancel: _updateReceiving,
  );
  GeofenceHandler? _handler;
  bool _headless = false;
  int? _receiver;
  Future<void> _queue = Future.value();

  @override
  Future<GeofencingCapabilities> capabilities() async =>
      decodeCapabilities(await _request(BridgeRequest.capabilities, null));

  @override
  Future<void> add(List<Geofence> geofences) async {
    checkGeofences(geofences);
    await _request(BridgeRequest.add, encodeGeofences(geofences));
  }

  /// Throws for geofences this platform cannot register.
  @protected
  void checkGeofences(List<Geofence> geofences) {}

  @override
  Future<void> remove(List<String> ids) async {
    await _request(BridgeRequest.remove, jsonEncode(ids));
  }

  @override
  Future<void> removeAll() async {
    await _request(BridgeRequest.removeAll, null);
  }

  @override
  Future<List<Geofence>> registered() async =>
      decodeGeofences(await _request(BridgeRequest.registered, null));

  @override
  Stream<GeofenceEvent> get events => _controller.stream;

  @override
  Future<void> setRotation(GeofenceRotation rotation) async {
    await _request(BridgeRequest.setRotation, rotation.name);
  }

  @override
  Future<GeofenceRotation> rotation() async {
    final result = await _request(BridgeRequest.rotation, null);
    return GeofenceRotation.values.asNameMap()[result['rotation']] ??
        GeofenceRotation.nearest;
  }

  @override
  Future<void> setBackgroundHandler(GeofenceHandler? handler) async {
    if (handler == null) {
      bridge.storeHandles(0, 0);
      _handler = null;
      _updateReceiving();
      return;
    }
    final handle = PluginUtilities.getCallbackHandle(handler);
    if (handle == null) {
      throw ArgumentError.value(
        handler,
        'handler',
        'must be a top-level or static function',
      );
    }
    final dispatcher = PluginUtilities.getCallbackHandle(
      whereaboutsGeofenceDispatcher,
    )!;
    bridge.storeHandles(dispatcher.toRawHandle(), handle.toRawHandle());
    _handler = handler;
    _updateReceiving();
  }

  /// Receives the events in the background isolate that the bridge started.
  void runInBackground() {
    _headless = true;
    _updateReceiving();
  }

  Future<Map<String, Object?>> _request(
    BridgeRequest request,
    String? argument,
  ) async {
    final json = await bridge
        .request(request, argument)
        .timeout(
          dartTimeout,
          onTimeout: () => throw GeofenceTimeoutException(dartTimeout),
        );
    return decodeResult(json);
  }

  void _updateReceiving() {
    final wanted = _headless || _handler != null || _controller.hasListener;
    final receiver = _receiver;
    if (wanted && receiver == null) {
      final id = Random.secure().nextInt(1 << 32) + 1;
      _receiver = id;
      bridge.startReceiving(id, headless: _headless, onEvent: _onEvent);
    } else if (!wanted && receiver != null) {
      _receiver = null;
      bridge.stopReceiving(receiver);
    }
  }

  void _onEvent(String json) {
    final receiver = _receiver;
    _queue = _queue.then((_) async {
      try {
        // Stopped meanwhile: the bridge sends the event elsewhere.
        if (_receiver != receiver || receiver == null) return;
        final (:seq, :event) = decodeEvent(json);
        if (event != null) await _handle(event);
        if (seq != null && _receiver == receiver) bridge.acknowledge(seq);
      } catch (error, stack) {
        // One event failing does not stop the next ones.
        _report(error, stack, 'while receiving a geofence event');
      }
    });
  }

  Future<void> _handle(GeofenceEvent event) async {
    final handler = _handler ?? _storedHandler();
    if (handler != null) {
      try {
        await Future.sync(() => handler(event)).timeout(handlerTimeout);
      } catch (error, stack) {
        // Without the event: apps may send the report off the device.
        _report(error, stack, 'while handling a geofence event');
      }
    }
    _controller.add(event);
  }

  void _report(Object error, StackTrace stack, String context) {
    try {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'whereabouts_geofence',
          context: ErrorDescription(context),
        ),
      );
    } catch (error, stack) {
      // The app's FlutterError.onError threw. That must not keep the next
      // events from the handler.
      Zone.current.handleUncaughtError(error, stack);
    }
  }

  GeofenceHandler? _storedHandler() {
    final raw = bridge.handlerHandle();
    if (raw == 0) return null;
    final function = PluginUtilities.getCallbackFromHandle(
      CallbackHandle.fromRawHandle(raw),
    );
    return function is GeofenceHandler ? function : null;
  }
}
