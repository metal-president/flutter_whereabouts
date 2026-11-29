import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';

/// The platform for the web.
WhereaboutsPlatform createPlatform() => const WebWhereaboutsPlatform();

/// The web platform: the browser's Geolocation API.
final class WebWhereaboutsPlatform extends WhereaboutsPlatform {
  /// Creates the platform.
  const WebWhereaboutsPlatform();

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
  }) {
    // Browsers expose geolocation only to secure contexts (HTTPS or
    // localhost).
    if (!web.window.isSecureContext ||
        !web.window.navigator.has('geolocation')) {
      return Future.error(
        const UnavailableException(
          UnavailableReason.unsupportedPlatform,
          'The Geolocation API needs a secure context (HTTPS or localhost).',
        ),
      );
    }
    final result = Completer<Position>();
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) {
        if (!result.isCompleted) result.complete(positionFromWeb(p));
      }).toJS,
      ((web.GeolocationPositionError e) {
        if (!result.isCompleted) {
          result.completeError(errorFromWeb(e.code, e.message, timeout));
        }
      }).toJS,
      web.PositionOptions(
        enableHighAccuracy: accuracy.index >= Accuracy.high.index,
        timeout: timeout.inMilliseconds,
        maximumAge: maxAge?.inMilliseconds ?? 0,
      ),
    );
    return result.future;
  }

  @override
  Future<Position?> lastKnown() => Future.error(
    const UnavailableException(
      UnavailableReason.unsupportedPlatform,
      'The web has no last known position; use current with maxAge.',
    ),
  );

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) => throw const UnavailableException(
    UnavailableReason.unsupportedPlatform,
    'Watching positions is not implemented on the web yet.',
  );
}

/// Converts a browser position. The Geolocation API reports the altitude
/// above the WGS 84 ellipsoid.
Position positionFromWeb(web.GeolocationPosition p) {
  final c = p.coords;
  final heading = c.heading;
  return Position(
    latitude: c.latitude,
    longitude: c.longitude,
    horizontalAccuracy: c.accuracy,
    timestamp: DateTime.fromMillisecondsSinceEpoch(p.timestamp, isUtc: true),
    ellipsoidalAltitude: c.altitude,
    ellipsoidalAltitudeAccuracy: c.altitudeAccuracy,
    speed: c.speed,
    // NaN while the device is not moving.
    heading: heading == null || heading.isNaN ? null : heading,
  );
}

/// The exception for a `GeolocationPositionError` code: 1 permission
/// denied, 2 position unavailable, 3 timeout.
WhereaboutsException errorFromWeb(int code, String message, Duration timeout) =>
    switch (code) {
      1 => PermissionMissingException(
        message.isEmpty ? 'Location permission is not granted.' : message,
      ),
      3 => LocationTimeoutException(timeout),
      _ => UnavailableException(
        UnavailableReason.noProvider,
        message.isEmpty ? 'The position is unavailable.' : message,
      ),
    };
