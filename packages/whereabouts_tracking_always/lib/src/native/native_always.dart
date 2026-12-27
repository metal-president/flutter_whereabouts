import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show PluginUtilities;

import 'package:flutter/foundation.dart';
import 'package:whereabouts/internal.dart';
import 'package:whereabouts/whereabouts.dart';

import '../end.dart';
import '../platform.dart';
import 'callback_lookup.dart';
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

  /// Records that the handler has failed [attempts] times for the event
  /// [seq], which it gets again: the count stays with the event, on the
  /// device and for another receiver.
  void failed(int seq, int attempts);

  /// Stops sending events to [receiver], the background isolate, and ends
  /// it: the stored handler [handle] was not found. The events it has not
  /// acknowledged wait for an app isolate or another handler.
  void handlerMissing(int receiver, int handle);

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
/// An event that is kept on the device (`PendingBuffer.storage`) is
/// acknowledged once the handler has handled it, or has failed
/// [maxAttempts] times; the events behind it wait meanwhile.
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

  /// How long a handler may run before the event counts as failed.
  static const handlerTimeout = Duration(seconds: 25);

  /// How many times the handler gets an event that is kept on the device
  /// before it is dropped.
  static const maxAttempts = 3;

  /// How long to wait after the first and the second failure. Short: the
  /// events behind wait too, and iOS may suspend the app soon.
  static const _retryDelays = [Duration(seconds: 1), Duration(seconds: 5)];

  /// How many events may wait for the handler; beyond it, the oldest are
  /// dropped (a handler slower than the positions come). Those kept on the
  /// device count apart: others do not push them out, as they are deleted
  /// there when dropped.
  static const maxPending = 1000;

  TrackingHandler? _handler;
  bool _headless = false;
  int? _receiver;
  final _jobs = ListQueue<_Job>();
  bool _draining = false;

  /// The highest `seq` received.
  int _lastSeq = 0;

  /// The highest `seq` received when the tracking was last stopped: the
  /// handler does not get these events again.
  int _stoppedSeq = 0;

  /// The handle that [_storedHandler] looked up last, 0 for none.
  int _lookedUp = 0;

  /// What that handle was found to be.
  TrackingHandler? _found;

  /// The handle of the stored handler that was not found, which has been
  /// reported: it is not looked up again.
  int? _missingReported;

  /// Completes to end the wait for the next attempt early.
  Completer<void>? _retryWait;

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
  Future<void> stop() async {
    receiverBridge.stopAll();
    _stopRetries(_lastSeq);
  }

  /// The events up to [seq] are not handled again: the tracking was stopped.
  void _stopRetries(int seq) {
    _stoppedSeq = max(_stoppedSeq, seq);
    _endRetryWait();
  }

  void _endRetryWait() {
    final wait = _retryWait;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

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
      _endRetryWait();
    }
  }

  void _onEvent(String json) {
    final receiver = _receiver;
    final (:seq, :event, :filter, :received, :attempts, :stopped) = decodeEvent(
      json,
    );
    if (stopped) {
      _stopRetries(seq ?? _lastSeq);
      return;
    }
    if (seq != null) _lastSeq = max(_lastSeq, seq);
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
        final handler = event == null ? null : await _currentHandler();
        // Stopped meanwhile: the bridge sends the event elsewhere.
        if (_receiver != receiver || receiver == null) return;
        if (event != null) {
          if (handler == null) {
            _handlerMissing(receiver);
            return;
          }
          if (seq != null && attempts != null) {
            final isDone = await _runHandlerKept(
              handler,
              event,
              receiver,
              seq,
              attempts,
            );
            if (!isDone) return;
          } else {
            await _runHandler(handler, event);
          }
        }
        acknowledge();
      },
      // Dropped behind a slow handler: the bridge forgets it too.
      onDropped: acknowledge,
      kept: attempts != null,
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
        final handler = await _currentHandler();
        if (handler != null) await _runHandler(handler, event);
      } finally {
        done.complete();
      }
    }, onDropped: done.complete);
    return done.future;
  }

  /// Queues [run]; [onDropped] is called instead if it is dropped. [kept]
  /// tells whether the event is kept on the device.
  void _enqueue(
    Future<void> Function() run, {
    void Function()? onDropped,
    bool kept = false,
  }) {
    final job = (run: run, onDropped: onDropped, kept: kept);
    _jobs.add(job);
    if (_jobs.length > maxPending) {
      final alike = _jobs.where((other) => other.kept == kept);
      if (alike.length > maxPending) {
        final oldest = alike.first;
        _jobs.remove(oldest);
        oldest.onDropped?.call();
      }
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

  // The reports are without the event: apps may send them off the device.

  Future<void> _runHandler(TrackingHandler handler, LocationEvent event) async {
    try {
      await Future.sync(() => handler(event)).timeout(handlerTimeout);
    } catch (error, stack) {
      _report(error, stack, 'while handling a location event');
    }
  }

  /// Runs the handler for [event], which is kept on the device and for which
  /// it has failed [failures] times before, until it succeeds or has failed
  /// [maxAttempts] times. Returns whether the event is done; if not, it goes
  /// to another receiver.
  Future<bool> _runHandlerKept(
    TrackingHandler handler,
    LocationEvent event,
    int receiver,
    int seq,
    int failures,
  ) async {
    // Completes with any attempt, also one that goes on after its time was
    // over: the event is done then.
    final success = Completer<void>();
    while (true) {
      final attempt = Future.sync(() => handler(event)).then((_) {
        if (!success.isCompleted) success.complete();
      });
      try {
        await attempt.timeout(handlerTimeout);
        return true;
      } catch (error, stack) {
        // An earlier attempt has completed meanwhile. This one was waited for
        // still, as the handler gets one event at a time.
        if (success.isCompleted) return true;
        failures++;
        final dropped = failures >= maxAttempts;
        _report(
          error,
          stack,
          dropped
              ? 'while handling a location event, dropped after $failures '
                    'failed attempts'
              : 'while handling a location event',
        );
        if (dropped) return true;
      }
      if (_receiver == receiver && seq > _stoppedSeq) {
        receiverBridge.failed(seq, failures);
        final wait = _retryWait = Completer<void>();
        final timer = Timer(_retryDelays[failures - 1], _endRetryWait);
        await Future.any([success.future, wait.future]);
        timer.cancel();
        _retryWait = null;
        if (success.isCompleted) return true;
      }
      // The app may have set another handler meanwhile, or cleared it.
      final next = await _currentHandler();
      // Another receiver gets it.
      if (_receiver != receiver) return false;
      if (seq <= _stoppedSeq || success.isCompleted) return true;
      if (next == null) {
        _handlerMissing(receiver);
        return false;
      }
      handler = next;
    }
  }

  /// The background isolate has no handler: it was not found, or cleared.
  /// The events wait until the app sets one.
  void _handlerMissing(int receiver) {
    _receiver = null;
    // Not the one stored now, which the app may have set meanwhile.
    receiverBridge.handlerMissing(receiver, _lookedUp);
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

  /// The handler set in this isolate, else the stored one; null if there is
  /// none, or it is not found.
  Future<TrackingHandler?> _currentHandler() async =>
      _handler ?? await _storedHandler() ?? _handler;

  /// The stored handler, or null if there is none, or it is not found: in an
  /// update of the app, it was renamed or moved.
  Future<TrackingHandler?> _storedHandler() async {
    final raw = receiverBridge.handlerHandle();
    if (raw == _lookedUp && _found != null) return _found;
    _lookedUp = raw;
    _found = null;
    if (raw == 0 || raw == _missingReported) return null;
    final function = await lookUpCallback(raw);
    if (function is TrackingHandler) return _found = function;
    _missingReported = raw;
    _report(
      StateError(
        'The handler of TrackingAlways.setBackgroundHandler was not found: '
        'was it renamed or moved in an update of the app? Its events wait '
        'until the app calls setBackgroundHandler again.',
      ),
      StackTrace.current,
      'while looking for the handler of the location events',
    );
    return null;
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
///
/// An event that is kept on the device has `attempts`: how many times the
/// handler has failed for it. `type` can also be `stopped`: not an event,
/// but the tracking was stopped after the event `seq`.
@visibleForTesting
BridgeMessage decodeEvent(String json) {
  BridgeMessage message({
    int? seq,
    LocationEvent? event,
    PositionFilter? filter,
    DateTime? received,
    int? attempts,
    bool stopped = false,
  }) => (
    seq: seq,
    event: event,
    filter: filter,
    received: received,
    attempts: attempts,
    stopped: stopped,
  );
  final Object? parsed;
  try {
    parsed = jsonDecode(json);
  } on FormatException {
    return message();
  }
  if (parsed is! Map<String, Object?>) return message();
  final decoded = parsed;
  final seqValue = decoded['seq'];
  final seq = seqValue is num ? seqValue.toInt() : null;
  final attempts = switch (decoded['attempts']) {
    final int attempts => max(attempts, 0),
    _ => null,
  };
  switch (decoded['type']) {
    case 'stopped':
      return message(seq: seq, stopped: true);
    case 'serviceDisabled':
      return message(
        seq: seq,
        event: const ServiceDisabled(),
        attempts: attempts,
      );
    case 'serviceEnabled':
      return message(
        seq: seq,
        event: const ServiceEnabled(),
        attempts: attempts,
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
    return message(seq: seq);
  }
  final DateTime timestamp;
  try {
    timestamp = DateTime.fromMillisecondsSinceEpoch(time.round(), isUtc: true);
  } on RangeError {
    return message(seq: seq);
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
  return message(
    seq: seq,
    attempts: attempts,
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

/// What [decodeEvent] reads from a message of the bridges.
typedef BridgeMessage = ({
  int? seq,
  LocationEvent? event,
  PositionFilter? filter,
  DateTime? received,
  int? attempts,
  bool stopped,
});

typedef _Job = ({
  Future<void> Function() run,
  void Function()? onDropped,
  bool kept,
});
