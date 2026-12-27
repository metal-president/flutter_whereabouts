import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show CallbackHandle, PluginUtilities;

/// The function with the callback handle [handle], or null if the app does
/// not have it any more: an update of the app renamed or moved it.
///
/// When the library of the function is gone, the engine ends the running Dart
/// code with an error that Dart cannot catch. Called directly, this would
/// also end the loop that runs the microtasks: no future of the isolate would
/// complete any more. So the lookup runs as a message of its own, which is
/// all that ends, and the next message tells the result.
Future<Function?> lookUpCallback(int handle) {
  final result = Completer<Function?>();
  Function? function;
  late final RawReceivePort port;
  port = RawReceivePort((Object? isLookup) {
    if (isLookup == true) {
      try {
        function = PluginUtilities.getCallbackFromHandle(
          CallbackHandle.fromRawHandle(handle),
        );
      } catch (_) {
        // Thrown when only the function is gone, not its library.
      }
      return;
    }
    port.close();
    result.complete(function);
  }, 'whereabouts_tracking_always lookup');
  port.sendPort
    ..send(true)
    ..send(false);
  return result.future;
}
