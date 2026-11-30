import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../accuracy.dart';
import '../events.dart';
import '../exceptions.dart';
import '../fix_check.dart';
import '../platform.dart';
import '../position.dart';
import '../settings.dart';
import 'prompt_timeout.dart';

/// The platform for the web.
WhereaboutsPlatform createPlatform() => const WebWhereaboutsPlatform();

/// The web platform: the browser's Geolocation API.
final class WebWhereaboutsPlatform extends WhereaboutsPlatform {
  /// Creates the platform.
  const WebWhereaboutsPlatform();

  /// The browser's timeout starts once the user has answered the permission
  /// prompt, so this platform bounds the timeout itself.
  @override
  bool get handlesTimeout => true;

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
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
    late final PromptTimeout limits;
    void finish(void Function() complete) {
      if (result.isCompleted) return;
      limits.cancel();
      complete();
    }

    // The user has a limited time to answer the permission prompt; the
    // timeout starts once they have, like the browser's own.
    limits = PromptTimeout(
      timeout: timeout,
      promptLimit: promptTimeout,
      onTimeout: (limit) =>
          finish(() => result.completeError(LocationTimeoutException(limit))),
    );
    unawaited(_followPermission(limits, () => result.isCompleted));
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) {
        finish(() {
          final position = positionFromWeb(p);
          if (position != null) {
            result.complete(position);
          } else {
            result.completeError(invalidWebPosition);
          }
        });
      }).toJS,
      ((web.GeolocationPositionError e) {
        finish(
          () => result.completeError(errorFromWeb(e.code, e.message, timeout)),
        );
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

/// Tells [limits] whether the geolocation permission prompt is open. The
/// prompt limit runs from the start, so the request ends even if the
/// Permissions API never answers; once the permission is known to be decided
/// (or the API is missing), the timeout takes over.
Future<void> _followPermission(
  PromptTimeout limits,
  bool Function() done,
) async {
  limits.promptOpen();
  final web.PermissionStatus status;
  try {
    status = await web.window.navigator.permissions
        .query({'name': 'geolocation'}.jsify()! as JSObject)
        .toDart;
  } catch (_) {
    limits.decided();
    return;
  }
  if (status.state != 'prompt') {
    limits.decided();
    return;
  }
  status.onchange = ((web.Event _) {
    if (done() || status.state != 'prompt') {
      status.onchange = null;
      if (!done()) limits.decided();
    }
  }).toJS;
}

/// The error for a browser position whose values are out of range.
const invalidWebPosition = UnavailableException(
  UnavailableReason.other,
  'The browser reported a position with invalid values.',
);

/// Converts a browser position, or returns null if its values are out of
/// range (see [isValidFix]). The Geolocation API reports the altitude above
/// the WGS 84 ellipsoid.
Position? positionFromWeb(web.GeolocationPosition p) {
  final c = p.coords;
  if (!isValidFix(
    latitude: c.latitude,
    longitude: c.longitude,
    accuracy: c.accuracy,
    timestampMillis: p.timestamp,
  )) {
    return null;
  }
  return Position(
    latitude: c.latitude,
    longitude: c.longitude,
    horizontalAccuracy: c.accuracy,
    timestamp: DateTime.fromMillisecondsSinceEpoch(p.timestamp, isUtc: true),
    ellipsoidalAltitude: finiteOrNull(c.altitude),
    ellipsoidalAltitudeAccuracy: finiteOrNull(c.altitudeAccuracy),
    speed: finiteOrNull(c.speed),
    // Null while stationary (NaN in older browsers).
    heading: finiteOrNull(c.heading),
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
