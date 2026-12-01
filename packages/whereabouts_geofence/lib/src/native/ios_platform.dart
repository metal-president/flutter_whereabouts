import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:objective_c/objective_c.dart' as objc;

import '../exceptions.dart';
import '../geofence.dart';
import 'codec.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'native_geofencing.dart';

/// The iOS platform: Core Location region monitoring through the Swift
/// `WhereaboutsGeofenceBridge`.
final class IosGeofencing extends NativeGeofencing {
  /// Creates the platform.
  IosGeofencing();

  @override
  late final GeofenceBridge bridge = _IosBridge();

  @override
  void checkGeofences(List<Geofence> geofences) {
    for (final g in geofences) {
      if (g.dwell != null) {
        throw GeofenceUnsupportedException(
          'iOS has no dwell events; remove the dwell time of "${g.id}".',
        );
      }
    }
  }
}

final class _IosBridge implements GeofenceBridge {
  _IosBridge() {
    dropStaleRequests(ios.WhereaboutsGeofenceBridge.detach);
  }

  final _receivers = <int, RawReceivePort>{};

  @override
  Future<String> request(BridgeRequest request, String? argument) =>
      _call((port) {
        switch (request) {
          case BridgeRequest.capabilities:
            ios.WhereaboutsGeofenceBridge.capabilities(port, post: _post);
          case BridgeRequest.add:
            ios.WhereaboutsGeofenceBridge.add(
              objc.NSString(argument!),
              port: port,
              post: _post,
            );
          case BridgeRequest.remove:
            ios.WhereaboutsGeofenceBridge.remove(
              objc.NSString(argument!),
              port: port,
              post: _post,
            );
          case BridgeRequest.removeAll:
            ios.WhereaboutsGeofenceBridge.removeAll(port, post: _post);
          case BridgeRequest.registered:
            ios.WhereaboutsGeofenceBridge.registered(port, post: _post);
          case BridgeRequest.setRotation:
            ios.WhereaboutsGeofenceBridge.setRotation(
              objc.NSString(argument!),
              port: port,
              post: _post,
            );
          case BridgeRequest.rotation:
            ios.WhereaboutsGeofenceBridge.rotation(port, post: _post);
        }
      });

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) {
    final port = RawReceivePort((Object? message) {
      if (message is Uint8List) {
        onEvent(utf8.decode(message, allowMalformed: true));
      }
    }, 'whereabouts_geofence events');
    _receivers[receiver] = port;
    try {
      ios.WhereaboutsGeofenceBridge.startReceiving(
        receiver,
        engine: currentEngineId(),
        headless: headless,
        port: port.sendPort.nativePort,
        post: _post,
      );
    } catch (_) {
      _receivers.remove(receiver);
      port.close();
      rethrow;
    }
  }

  @override
  void stopReceiving(int receiver) {
    // An event posted meanwhile is dropped with the port, and the bridge
    // sends it to another receiver.
    ios.WhereaboutsGeofenceBridge.stopReceiving(receiver);
    _receivers.remove(receiver)?.close();
  }

  @override
  void acknowledge(int seq) => ios.WhereaboutsGeofenceBridge.acknowledge(seq);

  @override
  void storeHandles(int dispatcher, int handler) =>
      ios.WhereaboutsGeofenceBridge.storeHandles(dispatcher, handler: handler);

  @override
  int handlerHandle() => ios.WhereaboutsGeofenceBridge.handlerHandle();
}

/// `Dart_PostCObject`, with which the Swift bridge posts to a Dart port.
/// After a hot restart the ports of the old isolate are closed, and a post
/// to them is dropped.
Pointer<NativeFunction<Int8 Function(Int64, Pointer<Void>)>> get _post =>
    NativeApi.postCObject.cast();

/// Opens a port for one result of the Swift bridge (the UTF-8 bytes of a
/// JSON object), calls [start] with its native port number, and completes
/// with the JSON text. The port is closed once the result has come.
Future<String> _call(void Function(int port) start) {
  final result = Completer<String>();
  late final RawReceivePort port;
  port = RawReceivePort((Object? message) {
    port.close();
    result.complete(
      message is Uint8List
          ? utf8.decode(message, allowMalformed: true)
          : '{"code":${NativeCode.failed}}',
    );
  }, 'whereabouts_geofence');
  try {
    start(port.sendPort.nativePort);
  } catch (_) {
    port.close();
    rethrow;
  }
  return result.future;
}
