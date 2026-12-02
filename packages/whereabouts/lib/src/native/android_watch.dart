import 'package:jni/jni.dart';

import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../settings.dart';
import 'android_bindings.g.dart' as android;
import 'engine.dart';
import 'native_result.dart';

int _nextId = 1;

/// A watch through `WhereaboutsBridge.startWatch` on Android. Events that
/// arrive after [stop] are ignored.
final class AndroidPlatformWatch implements PlatformWatch {
  /// Starts the watch.
  AndroidPlatformWatch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) : _id = _nextId++,
       _engine = currentEngineId(),
       _settings = settings {
    dropStaleRequests(android.WhereaboutsBridge.detach);
    _listener = android.WhereaboutsBridge$ResultListener.implement(
      android.$WhereaboutsBridge$ResultListener(
        onResult: (code, values, text) {
          List<double>? list;
          if (values != null) {
            list = [for (var i = 0; i < values.length; i++) values[i]];
            values.release();
          }
          final message = text?.toDartString(releaseOriginal: true);
          if (_ended) return;
          final LocationEvent? event;
          try {
            event = decodeWatchEvent((
              code: code,
              values: list,
              text: message,
            ), ios: false);
          } on WhereaboutsException catch (e) {
            // The bridge stops before it sends an error; stopping again is
            // harmless and keeps both sides in step.
            _end();
            onError(e);
            return;
          }
          // A position with invalid values is dropped.
          if (event != null) onEvent(event);
        },
        onResult$async: true,
      ),
    );
    android.WhereaboutsBridge.startWatch(
      _id,
      _engine,
      settings.accuracy.index,
      settings.distanceFilter,
      settings.interval.inMilliseconds,
      settings.android.minUpdateInterval?.inMilliseconds ?? -1,
      settings.android.maxUpdateDelay.inMilliseconds,
      _listener,
    );
  }

  final int _id;
  late final android.WhereaboutsBridge$ResultListener _listener;

  /// The engine of this isolate: the bridge knows a watch by its engine and
  /// its id, since every isolate numbers its own watches.
  final int _engine;
  bool _ended = false;

  /// The settings last applied.
  WatchSettings _settings;

  @override
  Future<void> update(WatchSettings settings) async {
    if (_ended) return;
    final previous = _settings;
    // The filter runs in Dart and Android ignores the iOS settings: a change
    // of them alone does not request the updates again, which would restart
    // them. Equal settings do request them again, as after ServiceEnabled.
    if (settings != previous &&
        settings.copyWith(filter: previous.filter, ios: previous.ios) ==
            previous) {
      _settings = settings;
      return;
    }
    android.WhereaboutsBridge.updateWatch(
      _id,
      _engine,
      settings.accuracy.index,
      settings.distanceFilter,
      settings.interval.inMilliseconds,
      settings.android.minUpdateInterval?.inMilliseconds ?? -1,
      settings.android.maxUpdateDelay.inMilliseconds,
    );
    _settings = settings;
  }

  @override
  Future<void> stop() async => _end();

  void _end() {
    if (_ended) return;
    _ended = true;
    android.WhereaboutsBridge.stopWatch(_id, _engine);
    // Events that still arrive are ignored; the Dart reference is no longer
    // needed.
    _listener.release();
  }
}
