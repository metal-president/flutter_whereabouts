import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show Locale;

import 'package:objective_c/objective_c.dart' as objc;

import '../place.dart';
import '../platform.dart';
import 'engine.dart';
import 'ios_bindings.g.dart' as ios;
import 'native_result.dart';

/// The iOS platform: Apple's geocoder through the Swift
/// `WhereaboutsGeocodingBridge`.
final class IosGeocodingPlatform extends GeocodingPlatform {
  /// Creates the platform.
  const IosGeocodingPlatform();

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) async => decodeNativeResult(
    await _call(
      (port) => ios.WhereaboutsGeocodingBridge.reverse(
        latitude,
        longitude: longitude,
        locale: _locale(locale),
        maxResults: nativeMaxResults(maxResults),
        timeoutMillis: nativeTimeoutMillis(timeout),
        engine: currentEngineId(),
        port: port,
        post: _post,
      ),
    ),
    timeout: timeout,
    fallback: (latitude: latitude, longitude: longitude),
  );

  @override
  Future<List<Place>> forward(
    String address, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) async => decodeNativeResult(
    await _call(
      (port) => ios.WhereaboutsGeocodingBridge.forward(
        objc.NSString(address),
        locale: _locale(locale),
        maxResults: nativeMaxResults(maxResults),
        timeoutMillis: nativeTimeoutMillis(timeout),
        engine: currentEngineId(),
        port: port,
        post: _post,
      ),
    ),
    timeout: timeout,
  );
}

/// `Dart_PostCObject`, with which the Swift bridge posts its result to a Dart
/// port. After a hot restart the ports of the old isolate are closed, and a
/// post to them is dropped.
Pointer<NativeFunction<Int8 Function(Int64, Pointer<Void>)>> get _post =>
    NativeApi.postCObject.cast();

objc.NSString? _locale(Locale? locale) =>
    locale == null ? null : objc.NSString(locale.toLanguageTag());

/// Opens a port for the result of the Swift bridge (the UTF-8 bytes of a
/// JSON object), calls [start] with its native port number, and completes
/// with the JSON text. The port is closed once the result has come.
Future<String> _call(void Function(int port) start) {
  dropStaleRequests(ios.WhereaboutsGeocodingBridge.detach);
  final result = Completer<String>();
  late final RawReceivePort port;
  port = RawReceivePort((Object? message) {
    port.close();
    result.complete(
      message is Uint8List
          ? utf8.decode(message, allowMalformed: true)
          : '{"code":${NativeCode.failed}}',
    );
  }, 'whereabouts_geocoding');
  try {
    start(port.sendPort.nativePort);
  } catch (_) {
    port.close();
    rethrow;
  }
  return result.future;
}
