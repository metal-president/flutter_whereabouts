import 'dart:math';

import 'package:jni/jni.dart';
import 'package:whereabouts/whereabouts.dart';

import '../platform.dart';
import '../settings.dart';
import 'android_bindings.g.dart' as android;
import 'engine.dart';
import 'native_session.dart';

// Starts at random: isolates without an engine id share engine -1, and a
// session is known by its engine and its id.
int _nextId = Random.secure().nextInt(1 << 32) + 1;

/// The Android platform: a location foreground service through the Java
/// `WhereaboutsTrackingBridge`.
final class AndroidTrackingPlatform extends TrackingPlatform {
  /// Creates the platform.
  const AndroidTrackingPlatform();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking, {
    required SessionEndCallback onEnd,
  }) {
    dropStaleRequests(android.WhereaboutsTrackingBridge.detach);
    final id = _nextId++;
    final engine = currentEngineId();
    late final android.WhereaboutsTrackingBridge$Listener listener;
    late final NativeSessionState state;
    state = NativeSessionState(
      session: () => _AndroidSession(id, engine, state),
      onEnd: onEnd,
      // Codes that still arrive are ignored; the Dart reference is no longer
      // needed.
      close: () => listener.release(),
    );
    listener = android.WhereaboutsTrackingBridge$Listener.implement(
      android.$WhereaboutsTrackingBridge$Listener(
        onEvent: (code, message) =>
            state.receive(code, message?.toDartString(releaseOriginal: true)),
        onEvent$async: true,
      ),
    );
    final n = _NotificationArgs(tracking.android.notification);
    try {
      android.WhereaboutsTrackingBridge.start(
        id,
        engine,
        n.channelId,
        n.channelName,
        n.title,
        n.text,
        n.icon,
        n.id,
        n.existing,
        tracking.android.stopOnTaskRemoved,
        listener,
      );
    } catch (_) {
      state.stop();
      rethrow;
    } finally {
      n.release();
    }
    return state.started;
  }
}

final class _AndroidSession implements TrackingSession {
  _AndroidSession(this._id, this._engine, this._state);

  final int _id;

  /// The engine of this isolate: the bridge knows a session by its engine
  /// and its id, since every isolate numbers its own sessions.
  final int _engine;
  final NativeSessionState _state;

  @override
  Future<void> update(WatchSettings settings) async {}

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {
    if (_state.isEnded) return;
    final n = _NotificationArgs(notification);
    try {
      android.WhereaboutsTrackingBridge.updateNotification(
        _id,
        _engine,
        n.channelId,
        n.channelName,
        n.title,
        n.text,
        n.icon,
        n.id,
        n.existing,
      );
    } finally {
      n.release();
    }
  }

  @override
  void onEvent(LocationEvent event) {}

  @override
  Future<void> stop() async {
    if (_state.stop()) {
      android.WhereaboutsTrackingBridge.stop(_id, _engine);
    }
  }
}

/// The Java arguments of a notification.
final class _NotificationArgs {
  _NotificationArgs(ForegroundNotification notification)
    : id = notification.id,
      existing = notification is ExistingForegroundNotification {
    if (notification case final NewForegroundNotification n) {
      channelId = n.channelId.toJString();
      channelName = n.channelName.toJString();
      title = n.title?.toJString();
      text = n.text?.toJString();
      icon = n.icon?.toJString();
    }
  }

  final int id;
  final bool existing;
  JString? channelId;
  JString? channelName;
  JString? title;
  JString? text;
  JString? icon;

  void release() {
    for (final s in [channelId, channelName, title, text, icon]) {
      s?.release();
    }
  }
}
