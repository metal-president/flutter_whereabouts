import 'dart:math';

import 'package:jni/jni.dart';
import 'package:whereabouts/whereabouts.dart';

import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

import '../settings.dart';
import 'android_bindings.g.dart' as android;
import 'engine.dart';
import 'native_always.dart';
import 'native_session.dart';

// Starts at random: isolates without an engine id share engine -1, and a
// session is known by its engine and its id.
int _nextId = Random.secure().nextInt(1 << 32) + 1;

/// The Android platform: a location foreground service through the Java
/// `WhereaboutsTrackingAlwaysBridge`.
final class AndroidTrackingAlwaysPlatform extends NativeTrackingAlways {
  /// Creates the platform.
  AndroidTrackingAlwaysPlatform();

  @override
  late final ReceiverBridge receiverBridge = _AndroidReceiverBridge();

  @override
  Future<TrackingSession> start(
    WatchSettings settings,
    TrackingSettings tracking,
    AlwaysSettings always, {
    required SessionEndCallback onEnd,
  }) {
    startFilterAgain();
    dropStaleRequests(android.WhereaboutsTrackingAlwaysBridge.detach);
    final id = _nextId++;
    final engine = currentEngineId();
    late final android.WhereaboutsTrackingAlwaysBridge$Listener listener;
    late final NativeSessionState state;
    state = NativeSessionState(
      session: () => _AndroidSession(id, engine, state),
      onEnd: onEnd,
      // Codes that still arrive are ignored; the Dart reference is no longer
      // needed.
      close: () => listener.release(),
    );
    listener = android.WhereaboutsTrackingAlwaysBridge$Listener.implement(
      android.$WhereaboutsTrackingAlwaysBridge$Listener(
        onEvent: (code, message) =>
            state.receive(code, message?.toDartString(releaseOriginal: true)),
        onEvent$async: true,
      ),
    );
    final n = _NotificationArgs(tracking.android.notification);
    try {
      android.WhereaboutsTrackingAlwaysBridge.start(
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
        always.pending == PendingBuffer.storage,
        settings.accuracy.index,
        settings.distanceFilter,
        settings.interval.inMilliseconds,
        settings.android.minUpdateInterval?.inMilliseconds ?? -1,
        settings.android.maxUpdateDelay.inMilliseconds,
        settings.filter.maxAccuracy ?? 0,
        settings.filter.maxAge?.inMicroseconds ?? 0,
        settings.filter.maxSpeed ?? 0,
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
  Future<void> update(WatchSettings settings) async {
    if (_state.isEnded) return;
    // Kept for the tracking after the app has ended.
    android.WhereaboutsTrackingAlwaysBridge.update(
      _id,
      _engine,
      settings.accuracy.index,
      settings.distanceFilter,
      settings.interval.inMilliseconds,
      settings.android.minUpdateInterval?.inMilliseconds ?? -1,
      settings.android.maxUpdateDelay.inMilliseconds,
      settings.filter.maxAccuracy ?? 0,
      settings.filter.maxAge?.inMicroseconds ?? 0,
      settings.filter.maxSpeed ?? 0,
    );
  }

  @override
  Future<void> updateNotification(ForegroundNotification notification) async {
    if (_state.isEnded) return;
    final n = _NotificationArgs(notification);
    try {
      android.WhereaboutsTrackingAlwaysBridge.updateNotification(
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
      android.WhereaboutsTrackingAlwaysBridge.stop(_id, _engine);
    }
  }
}

final class _AndroidReceiverBridge implements ReceiverBridge {
  _AndroidReceiverBridge() {
    dropStaleRequests(android.WhereaboutsTrackingAlwaysBridge.detach);
  }

  final _listeners =
      <int, android.WhereaboutsTrackingAlwaysBridge$EventListener>{};

  @override
  void storeHandles(int dispatcher, int handler) =>
      android.WhereaboutsTrackingAlwaysBridge.storeHandles(dispatcher, handler);

  @override
  int handlerHandle() =>
      android.WhereaboutsTrackingAlwaysBridge.handlerHandle();

  @override
  void startReceiving(
    int receiver, {
    required bool headless,
    required void Function(String json) onEvent,
  }) {
    final listener =
        android.WhereaboutsTrackingAlwaysBridge$EventListener.implement(
          android.$WhereaboutsTrackingAlwaysBridge$EventListener(
            onEvent: (json) =>
                onEvent(json.toDartString(releaseOriginal: true)),
            onEvent$async: true,
          ),
        );
    _listeners[receiver] = listener;
    android.WhereaboutsTrackingAlwaysBridge.startReceiving(
      receiver,
      currentEngineId(),
      headless,
      listener,
    );
  }

  @override
  void stopReceiving(int receiver) {
    android.WhereaboutsTrackingAlwaysBridge.stopReceiving(receiver);
    _listeners.remove(receiver)?.release();
  }

  @override
  void acknowledge(int seq) =>
      android.WhereaboutsTrackingAlwaysBridge.acknowledge(seq);

  @override
  void failed(int seq, int attempts) =>
      android.WhereaboutsTrackingAlwaysBridge.failed(seq, attempts);

  @override
  void handlerMissing(int receiver, int handle) {
    android.WhereaboutsTrackingAlwaysBridge.handlerMissing(receiver, handle);
    _listeners.remove(receiver)?.release();
  }

  @override
  void stopAll() => android.WhereaboutsTrackingAlwaysBridge.stopAll();

  @override
  bool isRunning() => android.WhereaboutsTrackingAlwaysBridge.isRunning;

  @override
  String? lastEnd() => android.WhereaboutsTrackingAlwaysBridge.lastEnd()
      ?.toDartString(releaseOriginal: true);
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
