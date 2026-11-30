import 'dart:async';
import 'dart:ffi';

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'native_result.dart';

typedef _Callback = Void Function(
  Long,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
  Double,
);

/// The iOS platform: Core Location through the Swift `WhereaboutsBridge`.
final class IosWhereaboutsPlatform extends WhereaboutsPlatform {
  /// Creates the platform.
  const IosWhereaboutsPlatform();

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
  }) async {
    // maxAge is applied by Whereabouts.current through lastKnown.
    final result = await _call(
      (done) => ios.WhereaboutsBridge.current(
        accuracy.index,
        timeoutMillis: timeout.inMilliseconds,
        engine: currentEngineId(),
        done: done,
      ),
    );
    final position = decodeNativeResult(result, ios: true, timeout: timeout);
    return position ?? (throw LocationTimeoutException(timeout));
  }

  @override
  Future<Position?> lastKnown() async => decodeNativeResult(
    await _call(ios.WhereaboutsBridge.lastKnown),
    ios: true,
    timeout: Duration.zero,
  );

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) => throw const UnavailableException(
    UnavailableReason.unsupportedPlatform,
    'Watching positions is not implemented on iOS yet.',
  );
}

/// Calls [start] with a C callback and completes with what the bridge sends
/// to it. The bridge calls it exactly once, on any thread; the callable is
/// closed right then. If the engine goes away first, the bridge drops the
/// callback without calling it.
Future<NativeResult> _call(
  void Function(Pointer<NativeFunction<_Callback>> done) start,
) {
  final result = Completer<NativeResult>();
  late final NativeCallable<_Callback> callable;
  callable = NativeCallable<_Callback>.listener((
    int code,
    double v0,
    double v1,
    double v2,
    double v3,
    double v4,
    double v5,
    double v6,
    double v7,
    double v8,
    double v9,
    double v10,
    double v11,
    double v12,
    double v13,
  ) {
    callable.close();
    result.complete((
      code: code,
      values: [v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13],
      text: null,
    ));
  });
  try {
    start(callable.nativeFunction);
  } catch (_) {
    callable.close();
    rethrow;
  }
  return result.future;
}
