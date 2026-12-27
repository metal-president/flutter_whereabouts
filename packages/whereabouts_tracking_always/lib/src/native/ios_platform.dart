import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:math';

import 'package:objective_c/objective_c.dart' as objc;
import 'package:whereabouts/whereabouts.dart';

import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

import '../settings.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'native_always.dart';
import 'native_session.dart';

// Starts at random: isolates without an engine id share engine -1, and a
// session is known by its engine and its id.
int _nextId = Random.secure().nextInt(1 << 32) + 1;

/// The iOS platform: background location updates through the Swift
/// `WhereaboutsTrackingAlwaysBridge`.
final class IosTrackingAlwaysPlatform extends NativeTrackingAlways {
  /// Creates the platform.
  IosTrackingAlwaysPlatform();

  @override
  late final ReceiverBridge receiverBridge = _IosReceiverBridge();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) {
    startFilterAgain();
    dropStaleRequests(ios.WhereaboutsTrackingAlwaysBridge.detach);
    final id = _nextId++;
    final engine = currentEngineId();
    late final RawReceivePort port;
    late final NativeSessionState state;
    state = NativeSessionState(
      session: () => _IosSession(id, engine, state),
      onEnd: onEnd,
      close: () => port.close(),
    );
    port = RawReceivePort((Object? message) {
      state.receive(message is int ? message : NativeCode.serviceFailed, null);
    }, 'whereabouts_tracking_always');
    try {
      ios.WhereaboutsTrackingAlwaysBridge.start(
        id,
        engine: engine,
        accuracy: settings.accuracy.index,
        distanceFilter: settings.distanceFilter,
        activityType: settings.ios.activityType.index,
        pausesAutomatically: settings.ios.pausesAutomatically,
        showsIndicator: tracking.ios.showsIndicator,
        persistPending: always.pending == PendingBuffer.storage,
        maxAccuracy: settings.filter.maxAccuracy ?? 0,
        maxAge: settings.filter.maxAge?.inMicroseconds ?? 0,
        maxSpeed: settings.filter.maxSpeed ?? 0,
        port: port.sendPort.nativePort,
        post: _post,
      );
    } catch (_) {
      state.stop();
      rethrow;
    }
    return state.started;
  }
}

final class _IosSession implements TrackingSession {
  _IosSession(this._id, this._engine, this._state);

  final int _id;

  /// The engine of this isolate: the bridge knows a session by its engine
  /// and its id, since every isolate numbers its own sessions.
  final int _engine;
  final NativeSessionState _state;

  @override
  Future<void> update(WatchSettings settings) async {
    if (_state.isEnded) return;
    ios.WhereaboutsTrackingAlwaysBridge.update(
      _id,
      engine: _engine,
      accuracy: settings.accuracy.index,
      distanceFilter: settings.distanceFilter,
      activityType: settings.ios.activityType.index,
      pausesAutomatically: settings.ios.pausesAutomatically,
      maxAccuracy: settings.filter.maxAccuracy ?? 0,
      maxAge: settings.filter.maxAge?.inMicroseconds ?? 0,
      maxSpeed: settings.filter.maxSpeed ?? 0,
    );
  }

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {}

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> stop() async {
    // Returns once the bridge posts nothing more; the port closes after.
    ios.WhereaboutsTrackingAlwaysBridge.stop(_id, engine: _engine);
    _state.stop();
  }
}

final class _IosReceiverBridge implements ReceiverBridge {
  _IosReceiverBridge() {
    dropStaleRequests(ios.WhereaboutsTrackingAlwaysBridge.detach);
  }

  final _receivers = <int, RawReceivePort>{};

  @override
  void storeHandles(int dispatcher, int handler) =>
      ios.WhereaboutsTrackingAlwaysBridge.storeHandles(
        dispatcher,
        handler: handler,
      );

  @override
  int handlerHandle() => ios.WhereaboutsTrackingAlwaysBridge.handlerHandle();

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
    }, 'whereabouts_tracking_always events');
    _receivers[receiver] = port;
    try {
      ios.WhereaboutsTrackingAlwaysBridge.startReceiving(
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
    ios.WhereaboutsTrackingAlwaysBridge.stopReceiving(receiver);
    _receivers.remove(receiver)?.close();
  }

  @override
  void acknowledge(int seq) =>
      ios.WhereaboutsTrackingAlwaysBridge.acknowledge(seq);

  @override
  void failed(int seq, int attempts) =>
      ios.WhereaboutsTrackingAlwaysBridge.failed(seq, attempts: attempts);

  @override
  void handlerMissing(int receiver, int handle) {
    ios.WhereaboutsTrackingAlwaysBridge.handlerMissing(
      receiver,
      handler: handle,
    );
    _receivers.remove(receiver)?.close();
  }

  @override
  void stopAll() => ios.WhereaboutsTrackingAlwaysBridge.stopAll();

  @override
  bool isRunning() => ios.WhereaboutsTrackingAlwaysBridge.isRunning();

  @override
  String? lastEnd() =>
      ios.WhereaboutsTrackingAlwaysBridge.lastEnd()?.toDartString();
}

/// `Dart_PostCObject`, with which the Swift bridge posts to a Dart port.
/// After a hot restart the ports of the old isolate are closed, and a post
/// to them is dropped.
Pointer<NativeFunction<Int8 Function(Int64, Pointer<Void>)>> get _post =>
    NativeApi.postCObject.cast();
