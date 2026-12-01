import 'dart:async';

import 'package:jni/jni.dart';

import 'android_bindings.g.dart' as android;
import 'engine.dart';
import 'native_geofencing.dart';

/// The Android platform: the geofencing API of Google Play services through
/// the Java `WhereaboutsGeofenceBridge`.
final class AndroidGeofencing extends NativeGeofencing {
  /// Creates the platform.
  AndroidGeofencing();

  @override
  late final GeofenceBridge bridge = _AndroidBridge();
}

final class _AndroidBridge implements GeofenceBridge {
  _AndroidBridge() {
    dropStaleRequests(android.WhereaboutsGeofenceBridge.detach);
  }

  final _receivers = <int, android.WhereaboutsGeofenceBridge$Listener>{};

  @override
  Future<String> request(BridgeRequest request, String? argument) {
    final result = Completer<String>();
    late final android.WhereaboutsGeofenceBridge$Listener listener;
    listener = android.WhereaboutsGeofenceBridge$Listener.implement(
      android.$WhereaboutsGeofenceBridge$Listener(
        onMessage: (json) {
          result.complete(json.toDartString(releaseOriginal: true));
          // Called once: the Dart reference is no longer needed.
          listener.release();
        },
        onMessage$async: true,
      ),
    );
    final text = argument?.toJString();
    try {
      final engine = currentEngineId();
      switch (request) {
        case BridgeRequest.capabilities:
          android.WhereaboutsGeofenceBridge.capabilities(engine, listener);
        case BridgeRequest.add:
          android.WhereaboutsGeofenceBridge.add(text!, engine, listener);
        case BridgeRequest.remove:
          android.WhereaboutsGeofenceBridge.remove(text!, engine, listener);
        case BridgeRequest.removeAll:
          android.WhereaboutsGeofenceBridge.removeAll(engine, listener);
        case BridgeRequest.registered:
          android.WhereaboutsGeofenceBridge.registered(engine, listener);
        case BridgeRequest.setRotation:
          android.WhereaboutsGeofenceBridge.setRotation(
            text!,
            engine,
            listener,
          );
        case BridgeRequest.rotation:
          android.WhereaboutsGeofenceBridge.rotation(engine, listener);
      }
    } catch (_) {
      listener.release();
      rethrow;
    } finally {
      text?.release();
    }
    return result.future;
  }

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) {
    final listener = android.WhereaboutsGeofenceBridge$Listener.implement(
      android.$WhereaboutsGeofenceBridge$Listener(
        onMessage: (json) {
          final text = json.toDartString(releaseOriginal: true);
          if (_receivers.containsKey(receiver)) onEvent(text);
        },
        onMessage$async: true,
      ),
    );
    _receivers[receiver] = listener;
    try {
      android.WhereaboutsGeofenceBridge.startReceiving(
        receiver,
        currentEngineId(),
        headless,
        listener,
      );
    } catch (_) {
      _receivers.remove(receiver);
      listener.release();
      rethrow;
    }
  }

  @override
  void stopReceiving(int receiver) {
    android.WhereaboutsGeofenceBridge.stopReceiving(receiver);
    // Messages that still arrive are ignored.
    _receivers.remove(receiver)?.release();
  }

  @override
  void acknowledge(int seq) =>
      android.WhereaboutsGeofenceBridge.acknowledge(seq);

  @override
  void storeHandles(int dispatcher, int handler) =>
      android.WhereaboutsGeofenceBridge.storeHandles(dispatcher, handler);

  @override
  int handlerHandle() => android.WhereaboutsGeofenceBridge.handlerHandle();
}
