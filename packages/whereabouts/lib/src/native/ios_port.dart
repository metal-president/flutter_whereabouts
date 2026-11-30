import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'native_result.dart';

/// `Dart_PostCObject`, with which the Swift bridge posts its results to a
/// Dart port. After a hot restart the ports of the old isolate are closed,
/// and a post to them is dropped: the bridge never calls into an isolate that
/// no longer exists.
Pointer<NativeFunction<Int8 Function(Int64, Pointer<Void>)>> get iosPost =>
    NativeApi.postCObject.cast();

/// Decodes a message of the Swift bridge: a list of 15 doubles, the result
/// code and then the position values. Anything else is an unknown code.
NativeResult iosResult(Object? message) {
  if (message is! List<double> || message.length < 15) {
    return (code: -1, values: null, text: null);
  }
  return (code: message[0].toInt(), values: message.sublist(1, 15), text: null);
}

/// Opens a port for one result of the Swift bridge, calls [start] with its
/// native port number, and completes with the result. The port is closed
/// once the result has come.
Future<NativeResult> iosCall(void Function(int port) start) {
  final result = Completer<NativeResult>();
  late final RawReceivePort port;
  port = RawReceivePort((Object? message) {
    port.close();
    result.complete(iosResult(message));
  }, 'whereabouts');
  try {
    start(port.sendPort.nativePort);
  } catch (_) {
    port.close();
    rethrow;
  }
  return result.future;
}
