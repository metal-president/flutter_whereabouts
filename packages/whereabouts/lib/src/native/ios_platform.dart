import 'dart:async';

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'ios_port.dart';
import 'native_result.dart';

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
      (port) => ios.WhereaboutsBridge.current(
        accuracy.index,
        timeoutMillis: timeout.inMilliseconds,
        engine: currentEngineId(),
        port: port,
        post: iosPost,
      ),
    );
    final position = decodeNativeResult(result, ios: true, timeout: timeout);
    return position ?? (throw LocationTimeoutException(timeout));
  }

  @override
  Future<Position?> lastKnown() async => decodeNativeResult(
    await _call((port) => ios.WhereaboutsBridge.lastKnown(port, post: iosPost)),
    ios: true,
    timeout: Duration.zero,
    invalidAsNone: true,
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

/// Calls [start] with the native port for the result, after ending the requests a
/// hot restart left behind.
Future<NativeResult> _call(void Function(int port) start) {
  dropStaleRequests(ios.WhereaboutsBridge.detach);
  return iosCall(start);
}
