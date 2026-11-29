import 'dart:async';

import 'package:grant_location/grant_location.dart' show grant, GrantLocation;
import 'package:jni/jni.dart';

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';
import 'android_bindings.g.dart' as android;
import 'android_watch.dart';
import 'engine.dart';
import 'service_tracking.dart';
import 'native_result.dart';

/// The Android platform: Google Play services or the platform
/// `LocationManager` (picked at build time) through the Java
/// `WhereaboutsBridge`.
final class AndroidWhereaboutsPlatform extends WhereaboutsPlatform {
  /// Creates the platform.
  const AndroidWhereaboutsPlatform();

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
  }) async {
    await checkServiceStatusOf(grant.location.serviceStatus);
    final result = await _call(
      (listener) => android.WhereaboutsBridge.current(
        accuracy.index,
        timeout.inMilliseconds,
        maxAge?.inMilliseconds ?? 0,
        currentEngineId(),
        listener,
      ),
    );
    final position = decodeNativeResult(result, ios: false, timeout: timeout);
    return position ?? (throw LocationTimeoutException(timeout));
  }

  @override
  Future<Position?> lastKnown() async => decodeNativeResult(
    await _call(
      (listener) =>
          android.WhereaboutsBridge.lastKnown(currentEngineId(), listener),
    ),
    ios: false,
    timeout: Duration.zero,
    invalidAsNone: true,
  );

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) => ServiceTrackingWatch(
    settings: settings,
    serviceStatus: grant.location.serviceStatusChanges,
    start: (onEvent, onError) =>
        AndroidPlatformWatch(settings, onEvent: onEvent, onError: onError),
    onEvent: onEvent,
    onError: onError,
  );
}

/// Calls [start] with a listener and completes with what the bridge sends
/// to it. The bridge calls it exactly once, on the main thread.
Future<NativeResult> _call(
  void Function(android.WhereaboutsBridge$ResultListener listener) start,
) {
  dropStaleRequests(android.WhereaboutsBridge.detach);
  final result = Completer<NativeResult>();
  late final android.WhereaboutsBridge$ResultListener listener;
  listener = android.WhereaboutsBridge$ResultListener.implement(
    android.$WhereaboutsBridge$ResultListener(
      onResult: (code, values, text) {
        List<double>? list;
        if (values != null) {
          list = [for (var i = 0; i < values.length; i++) values[i]];
          values.release();
        }
        result.complete((
          code: code,
          values: list,
          text: text?.toDartString(releaseOriginal: true),
        ));
        // Called once: the Dart reference is no longer needed.
        listener.release();
      },
      onResult$async: true,
    ),
  );
  start(listener);
  return result.future;
}
