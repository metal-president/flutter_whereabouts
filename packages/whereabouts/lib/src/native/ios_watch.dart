import 'dart:ffi';
import 'dart:isolate';

import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../settings.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'ios_port.dart';
import 'native_result.dart';

int _nextId = 1;

/// A watch through `WhereaboutsBridge.startWatch` on iOS.
///
/// The bridge posts the events to a port, which stays open while the watch
/// runs. `stopWatch` returns once the bridge posts nothing more, and the
/// port is closed right after; an event that ends the watch closes it too.
/// After a hot restart the port of the old isolate is closed, so the events
/// of a watch it left running are dropped.
final class IosPlatformWatch implements PlatformWatch {
  /// Starts the watch.
  IosPlatformWatch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) : _id = _nextId++,
       _engine = currentEngineId(),
       _settings = settings {
    _port = RawReceivePort((Object? message) {
      if (_closed) return;
      final LocationEvent? event;
      try {
        event = decodeWatchEvent(iosResult(message), ios: true);
      } on WhereaboutsException catch (e) {
        // The bridge stops before it sends an error; stopping again is
        // harmless and keeps both sides in step.
        ios.WhereaboutsBridge.stopWatch(_id, engine: _engine);
        _close();
        onError(e);
        return;
      }
      // A position with invalid values is dropped.
      if (event != null) onEvent(event);
    }, 'whereabouts watch');
    try {
      dropStaleRequests(ios.WhereaboutsBridge.detach);
      ios.WhereaboutsBridge.startWatch(
        _id,
        engine: _engine,
        accuracy: settings.accuracy.index,
        distanceFilter: settings.distanceFilter,
        activityType: settings.ios.activityType.index,
        pausesAutomatically: settings.ios.pausesAutomatically,
        port: _port.sendPort.nativePort,
        post: iosPost,
      );
    } catch (_) {
      _close();
      rethrow;
    }
  }

  final int _id;

  /// The engine of this isolate: the bridge knows a watch by its engine and
  /// its id, since every isolate numbers its own watches.
  final int _engine;
  late final RawReceivePort _port;
  bool _closed = false;

  /// The settings last applied.
  WatchSettings _settings;

  @override
  Future<void> update(WatchSettings settings) async {
    if (_closed) return;
    final previous = _settings;
    // The filter runs in Dart and iOS ignores the interval and the Android
    // settings: a change of them alone does not request the updates again,
    // which would restart them. Equal settings do request them again, as
    // after ServiceEnabled.
    if (settings != previous &&
        settings.copyWith(
              filter: previous.filter,
              interval: previous.interval,
              android: previous.android,
            ) ==
            previous) {
      _settings = settings;
      return;
    }
    ios.WhereaboutsBridge.updateWatch(
      _id,
      engine: _engine,
      accuracy: settings.accuracy.index,
      distanceFilter: settings.distanceFilter,
      activityType: settings.ios.activityType.index,
      pausesAutomatically: settings.ios.pausesAutomatically,
    );
    _settings = settings;
  }

  @override
  Future<void> stop() async {
    if (_closed) return;
    ios.WhereaboutsBridge.stopWatch(_id, engine: _engine);
    _close();
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _port.close();
  }
}
