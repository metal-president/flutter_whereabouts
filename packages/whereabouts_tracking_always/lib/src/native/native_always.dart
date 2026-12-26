import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show CallbackHandle, PluginUtilities;

import 'package:flutter/foundation.dart';
import 'package:whereabouts/internal.dart';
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
///
/// The positions of the tracking after the app has ended carry the
/// `WatchSettings.filter` of their watch: those it drops are acknowledged
/// without running the handler. The filter keeps its state (the last
/// position passed) per isolate, and starts again with a new session or a
/// new receiver. It applies as the events arrive, before they wait: one
/// dropped later as one of the oldest of more than [maxPending] still
/// counts as passed. It sends no `SignalLost`: the
/// tracking after the app has ended sends none either.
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

  /// The filter of the positions of the tracking after the app has ended.
  var _filterState = PositionFilterState();

  /// Starts the filter again, for a new session in [start]: its positions
  /// are not compared with those of an earlier session, which may have
  /// ended far away.
  @protected
  void startFilterAgain() => _filterState = PositionFilterState();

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
      // The bridge sends the events that a previous receiver did not
      // acknowledge again, which the filter may have passed already: it
      // starts again.
      startFilterAgain();
      receiverBridge.startReceiving(id, headless: _headless, onEvent: _onEvent);
    } else if (!wanted && receiver != null) {
      _receiver = null;
      receiverBridge.stopReceiving(receiver);
    }
  }

  void _onEvent(String json) {
    final receiver = _receiver;
    final (:seq, :event, :filter, :received) = decodeEvent(json);
    void acknowledge() {
      if (seq != null && receiver != null && _receiver == receiver) {
        receiverBridge.acknowledge(seq);
      }
    }

    // Filtered in order, as a watch does, with the age at the time the
    // position arrived on the device; also without a filter, so that the
    // last position passed is known.
    if (event is PositionUpdate &&
        !_filterState.accept(
          event.position,
          filter ?? const PositionFilter(),
          now: received ?? DateTime.now(),
        )) {
      // Dropped by the filter of its watch: handled.
      acknowledge();
      return;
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
      // Without the event: apps may send the report off the device.
      _report(error, stack, 'while handling a location event');
    }
  }

  void _report(Object error, StackTrace stack, String context) {
    try {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'whereabouts_tracking_always',
          context: ErrorDescription(context),
        ),
      );
    } catch (error, stack) {
      // The app's FlutterError.onError threw. That must not keep the next
      // events from the handler.
      Zone.current.handleUncaughtError(error, stack);
    }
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
/// `heading`, `headingAcc`, `mock`, `provider`, `accessory` and `floor`,
/// and `filter`: the `WatchSettings.filter` of the watch, an object with
/// `maxAccuracy`, `maxAge` (microseconds) and `maxSpeed`, each only when
/// set, with `received`: when the position arrived on the device
/// (milliseconds since 1970). A position with values out of range has a null
/// event; it is still acknowledged.
@visibleForTesting
({int? seq, LocationEvent? event, PositionFilter? filter, DateTime? received})
decodeEvent(String json) {
  const none = (seq: null, event: null, filter: null, received: null);
  final Object? parsed;
  try {
    parsed = jsonDecode(json);
  } on FormatException {
    return none;
  }
  if (parsed is! Map<String, Object?>) return none;
  final decoded = parsed;
  final seqValue = decoded['seq'];
  final seq = seqValue is num ? seqValue.toInt() : null;
  switch (decoded['type']) {
    case 'serviceDisabled':
      return (
        seq: seq,
        event: const ServiceDisabled(),
        filter: null,
        received: null,
      );
    case 'serviceEnabled':
      return (
        seq: seq,
        event: const ServiceEnabled(),
        filter: null,
        received: null,
      );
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
    return (seq: seq, event: null, filter: null, received: null);
  }
  final DateTime timestamp;
  try {
    timestamp = DateTime.fromMillisecondsSinceEpoch(time.round(), isUtc: true);
  } on RangeError {
    return (seq: seq, event: null, filter: null, received: null);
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
  final receivedValue = number('received');
  DateTime? received;
  if (receivedValue != null) {
    try {
      received = DateTime.fromMillisecondsSinceEpoch(
        receivedValue.round(),
        isUtc: true,
      );
    } on RangeError {
      received = null;
    }
  }
  return (
    seq: seq,
    event: PositionUpdate(position),
    filter: _decodeFilter(decoded['filter']),
    received: received,
  );
}

/// The filter of an event, or null when it has none. Values that are not
/// positive finite numbers are left out.
PositionFilter? _decodeFilter(Object? value) {
  if (value is! Map<String, Object?>) return null;
  double? positive(String key) {
    final number = value[key];
    return number is num && number > 0 && number.isFinite
        ? number.toDouble()
        : null;
  }

  final maxAccuracy = positive('maxAccuracy');
  final maxAge = positive('maxAge');
  final maxSpeed = positive('maxSpeed');
  if (maxAccuracy == null && maxAge == null && maxSpeed == null) return null;
  return PositionFilter(
    maxAccuracy: maxAccuracy,
    maxAge: maxAge == null ? null : Duration(microseconds: maxAge.round()),
    maxSpeed: maxSpeed,
  );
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
