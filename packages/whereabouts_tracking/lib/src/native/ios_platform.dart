import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';

import 'package:whereabouts/whereabouts.dart';

import '../platform.dart';
import '../settings.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'native_session.dart';

// Starts at random: isolates without an engine id share engine -1, and a
// session is known by its engine and its id.
int _nextId = Random.secure().nextInt(1 << 32) + 1;

/// The iOS platform: background location updates through the Swift
/// `WhereaboutsTrackingBridge`.
final class IosTrackingPlatform extends TrackingPlatform {
  /// Creates the platform.
  const IosTrackingPlatform();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) {
    dropStaleRequests(ios.WhereaboutsTrackingBridge.detach);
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
    }, 'whereabouts_tracking');
    try {
      ios.WhereaboutsTrackingBridge.start(
        id,
        engine: engine,
        activityType: settings.ios.activityType.index,
        pausesAutomatically: settings.ios.pausesAutomatically,
        showsIndicator: tracking.ios.showsIndicator,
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
    ios.WhereaboutsTrackingBridge.update(
      _id,
      engine: _engine,
      activityType: settings.ios.activityType.index,
      pausesAutomatically: settings.ios.pausesAutomatically,
    );
  }

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {}

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> stop() async {
    // Returns once the bridge posts nothing more; the port closes after.
    ios.WhereaboutsTrackingBridge.stop(_id, engine: _engine);
    _state.stop();
  }
}

/// `Dart_PostCObject`, with which the Swift bridge posts to a Dart port.
/// After a hot restart the ports of the old isolate are closed, and a post
/// to them is dropped.
Pointer<NativeFunction<Int8 Function(Int64, Pointer<Void>)>> get _post =>
    NativeApi.postCObject.cast();
