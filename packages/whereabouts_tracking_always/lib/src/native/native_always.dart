import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show CallbackHandle, PluginUtilities;

import 'package:flutter/foundation.dart';
import 'package:whereabouts/whereabouts.dart';

import '../end.dart';
import '../platform.dart';
import 'dispatcher.dart';

/// What the Swift and Java bridges offer for the tracking that goes on after
/// the app has ended, wrapped by [NativeTrackingAlways].
abstract interface class ReceiverBridge {
  /// Stores the callback handles of the dispatcher and the handler (0 and 0
  /// to clear them).
  void storeHandles(int dispatcher, int handler);

  /// The stored handler's callback handle, or 0.
  int handlerHandle();

  /// Sends the events of the tracking after the app has ended to [onEvent]
  /// as JSON messages, until [stopReceiving] with the same [receiver], or
  /// until the engine goes away.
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

  /// Ends every session and the tracking after the app has ended.
  void stopAll();

  /// Whether a session or the tracking after the app has ended runs.
  bool isRunning();

  /// How the tracking last ended, as JSON, or null.
  String? lastEnd();
}

/// The platform for iOS and Android: sessions come from the subclasses, the
/// tracking after the app has ended from a [ReceiverBridge].
///
/// Event delivery: this isolate receives the events of the tracking after the
/// app has ended while a handler is set here, or when it is the background
/// isolate the bridge started. Each event runs the handler (this isolate's,
/// else the stored one) and is then acknowledged. Events are handled one at
/// a time, in order. The events of a watch that runs in this
/// isolate go through [handle] too.
abstract base class NativeTrackingAlways extends TrackingAlwaysPlatform {
  /// Creates the platform.
  NativeTrackingAlways();

  /// The bridge; created on first use.
  @protected
  ReceiverBridge get receiverBridge;

  /// How long a handler may run before the event is acknowledged anyway.
  static const handlerTimeout = Duration(seconds: 25);

  /// How many events may wait for the handler; beyond it, the oldest are
  /// dropped (a handler slower than the positions come).
  static const maxPending = 1000;

  TrackingHandler? _handler;
  bool _headless = false;
  int? _receiver;
  final _jobs = ListQueue<_Job>();
  bool _draining = false;

  @override
  Future<void> setBackgroundHandler(TrackingHandler? handler) async {
    if (handler == null) {
      receiverBridge.storeHandles(0, 0);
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
      whereaboutsTrackingAlwaysDispatcher,
    )!;
    receiverBridge.storeHandles(dispatcher.toRawHandle(), handle.toRawHandle());
    _handler = handler;
    _updateReceiving();
  }

  @override
  Future<void> stop() async => receiverBridge.stopAll();

  @override
  Future<bool> isRunning() async => receiverBridge.isRunning();

  @override
  Future<TrackingEnd?> lastEnd() async => decodeEnd(receiverBridge.lastEnd());

  /// Receives the events in the background isolate that the bridge started.
  void runInBackground() {
    _headless = true;
    _updateReceiving();
  }

  void _updateReceiving() {
    final wanted = _headless || _handler != null;
    final receiver = _receiver;
    if (wanted && receiver == null) {
      final id = Random.secure().nextInt(1 << 32) + 1;
      _receiver = id;
      receiverBridge.startReceiving(id, headless: _headless, onEvent: _onEvent);
    } else if (!wanted && receiver != null) {
      _receiver = null;
      receiverBridge.stopReceiving(receiver);
    }
  }

  void _onEvent(String json) {
    final receiver = _receiver;
    final (:seq, :event) = decodeEvent(json);
    void acknowledge() {
      if (seq != null && receiver != null && _receiver == receiver) {
        receiverBridge.acknowledge(seq);
      }
    }

    _enqueue(
      () async {
        // Stopped meanwhile: the bridge sends the event elsewhere.
        if (_receiver != receiver || receiver == null) return;
        if (event != null) await _runHandler(event);
        acknowledge();
      },
      // Dropped behind a slow handler: the bridge forgets it too.
      onDropped: acknowledge,
    );
  }

  /// Queues [event] for the handler, behind the events of the tracking after
  /// the app has ended that this isolate receives: one handler call at a
  /// time in this isolate, in order.
  @override
  Future<void> handle(LocationEvent event) {
    final done = Completer<void>();
    _enqueue(() async {
      try {
        await _runHandler(event);
      } finally {
        done.complete();
      }
    }, onDropped: done.complete);
    return done.future;
  }

  /// Queues [run]; [onDropped] is called instead if it is dropped.
  void _enqueue(Future<void> Function() run, {void Function()? onDropped}) {
    _jobs.add((run: run, onDropped: onDropped));
    while (_jobs.length > maxPending) {
      _jobs.removeFirst().onDropped?.call();
    }
    if (!_draining) unawaited(_drain());
  }

  Future<void> _drain() async {
    _draining = true;
    while (_jobs.isNotEmpty) {
      final job = _jobs.removeFirst();
      try {
        await job.run();
      } catch (error, stack) {
        // One event failing does not stop the next ones.
        _report(error, stack, 'while receiving a background event');
      }
    }
    _draining = false;
  }

  Future<void> _runHandler(LocationEvent event) async {
    final handler = _handler ?? _storedHandler();
    if (handler == null) return;
    try {
      await Future.sync(() => handler(event)).timeout(handlerTimeout);
    } catch (error, stack) {
      _report(error, stack, 'while handling $event');
    }
  }

  void _report(Object error, StackTrace stack, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'whereabouts_tracking_always',
        context: ErrorDescription(context),
      ),
    );
  }

  TrackingHandler? _storedHandler() {
    final raw = receiverBridge.handlerHandle();
    if (raw == 0) return null;
    final function = PluginUtilities.getCallbackFromHandle(
      CallbackHandle.fromRawHandle(raw),
    );
    return function is TrackingHandler ? function : null;
  }
}

/// Decodes an event of the bridges: a JSON object with `seq` and, for a
/// position, `lat`, `lng`, `acc` and `time` (milliseconds since 1970, UTC),
/// and optionally `alt`, `altAcc`, `msl`, `mslAcc`, `speed`, `speedAcc`,
/// `heading`, `headingAcc`, `mock`, `provider`, `accessory` and `floor`.
/// A position with values out of range has a null event; it is still
/// acknowledged.
@visibleForTesting
({int? seq, LocationEvent? event}) decodeEvent(String json) {
  final Object? parsed;
  try {
    parsed = jsonDecode(json);
  } on FormatException {
    return (seq: null, event: null);
  }
  if (parsed is! Map<String, Object?>) return (seq: null, event: null);
  final decoded = parsed;
  final seqValue = decoded['seq'];
  final seq = seqValue is num ? seqValue.toInt() : null;
  switch (decoded['type']) {
    case 'serviceDisabled':
      return (seq: seq, event: const ServiceDisabled());
    case 'serviceEnabled':
      return (seq: seq, event: const ServiceEnabled());
  }
  double? number(String key) {
    final value = decoded[key];
    return value is num && value.isFinite ? value.toDouble() : null;
  }

  final latitude = number('lat');
  final longitude = number('lng');
  final accuracy = number('acc');
  final time = number('time');
  if (latitude == null ||
      longitude == null ||
      accuracy == null ||
      time == null ||
      latitude.abs() > 90 ||
      longitude.abs() > 180 ||
      accuracy < 0) {
    return (seq: seq, event: null);
  }
  final DateTime timestamp;
  try {
    timestamp = DateTime.fromMillisecondsSinceEpoch(time.round(), isUtc: true);
  } on RangeError {
    return (seq: seq, event: null);
  }
  final position = Position(
    latitude: latitude,
    longitude: longitude,
    horizontalAccuracy: accuracy,
    timestamp: timestamp,
    ellipsoidalAltitude: number('alt'),
    ellipsoidalAltitudeAccuracy: number('altAcc'),
    altitudeMsl: number('msl'),
    altitudeMslAccuracy: number('mslAcc'),
    speed: number('speed'),
    speedAccuracy: number('speedAcc'),
    heading: number('heading'),
    headingAccuracy: number('headingAcc'),
    isMocked: decoded['mock'] == true,
    provider: switch (decoded['provider']) {
      final String provider => provider,
      _ => null,
    },
    isFromAccessory: switch (decoded['accessory']) {
      final bool accessory => accessory,
      _ => null,
    },
    floor: number('floor')?.toInt(),
  );
  return (seq: seq, event: PositionUpdate(position));
}

/// Decodes how the tracking last ended: a JSON object with
/// `reason` and `time` (milliseconds since 1970, UTC), or null.
@visibleForTesting
TrackingEnd? decodeEnd(String? json) {
  if (json == null) return null;
  final Object? parsed;
  try {
    parsed = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (parsed is! Map<String, Object?>) return null;
  final reason = TrackingEndReason.values.asNameMap()[parsed['reason']];
  final time = parsed['time'];
  if (reason == null || time is! num) return null;
  return TrackingEnd(
    reason,
    DateTime.fromMillisecondsSinceEpoch(time.round(), isUtc: true),
  );
}

typedef _Job = ({Future<void> Function() run, void Function()? onDropped});
