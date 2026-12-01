import 'dart:async';
import 'dart:ui' show Locale;

import 'package:jni/jni.dart';

import '../place.dart';
import '../platform.dart';
import 'android_bindings.g.dart' as android;
import 'engine.dart';
import 'native_result.dart';

/// The Android platform: the platform `Geocoder` through the Java
/// `WhereaboutsGeocodingBridge`.
final class AndroidGeocodingPlatform extends GeocodingPlatform {
  /// Creates the platform.
  const AndroidGeocodingPlatform();

  @override
  Future<bool> isAvailable() async =>
      android.WhereaboutsGeocodingBridge.isAvailable;

  @override
  Future<List<Place>> reverse(
    double latitude,
    double longitude, {
    required Locale? locale,
    required int maxResults,
    required Duration timeout,
  }) async => decodeNativeResult(
    await _call(
      locale,
      (tag, listener) => android.WhereaboutsGeocodingBridge.reverse(
        latitude,
        longitude,
        tag,
        nativeMaxResults(maxResults),
        nativeTimeoutMillis(timeout),
        currentEngineId(),
        listener,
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
  }) async {
    final text = address.toJString();
    try {
      return decodeNativeResult(
        await _call(
          locale,
          (tag, listener) => android.WhereaboutsGeocodingBridge.forward(
            text,
            tag,
            nativeMaxResults(maxResults),
            nativeTimeoutMillis(timeout),
            currentEngineId(),
            listener,
          ),
        ),
        timeout: timeout,
      );
    } finally {
      text.release();
    }
  }
}

/// Calls [start] with the language tag of [locale] and a listener, and
/// completes with the JSON text the bridge sends to it. The bridge calls it
/// exactly once.
Future<String> _call(
  Locale? locale,
  void Function(
    JString? tag,
    android.WhereaboutsGeocodingBridge$ResultListener listener,
  )
  start,
) {
  dropStaleRequests(android.WhereaboutsGeocodingBridge.detach);
  final result = Completer<String>();
  late final android.WhereaboutsGeocodingBridge$ResultListener listener;
  listener = android.WhereaboutsGeocodingBridge$ResultListener.implement(
    android.$WhereaboutsGeocodingBridge$ResultListener(
      onResult: (json) {
        result.complete(json.toDartString(releaseOriginal: true));
        // Called once: the Dart reference is no longer needed.
        listener.release();
      },
      onResult$async: true,
    ),
  );
  final tag = locale?.toLanguageTag().toJString();
  try {
    start(tag, listener);
  } catch (_) {
    listener.release();
    rethrow;
  } finally {
    tag?.release();
  }
  return result.future;
}
