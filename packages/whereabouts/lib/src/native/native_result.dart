import '../events.dart';
import '../exceptions.dart';
import '../fix_check.dart';
import '../position.dart';

/// Result codes shared by the Swift and Java bridges.
abstract final class NativeCode {
  static const position = 0;
  static const permissionMissing = 1;
  static const serviceDisabled = 2;
  static const noFix = 3;
  static const missingUsageDescription = 4;
  static const error = 5;
  static const none = 6;
  static const playServicesUnavailable = 7;
  static const noProvider = 8;

  // Watch events.
  static const paused = 20;
  static const pausedBySystem = 21;
  static const resumed = 22;
  static const signalLost = 23;
}

/// Flag bits of the bridges' flags value.
abstract final class NativeFlag {
  /// iOS: `CLLocation.sourceInformation` is known.
  static const sourceInformation = 1;

  /// The position is simulated (iOS) or from a mock provider (Android).
  static const mocked = 2;

  /// iOS: an external accessory produced the position.
  static const accessory = 4;
}

/// What a bridge sent back: a code, the position values (NaN when unknown)
/// and a text (the Android provider, or an error message).
typedef NativeResult = ({int code, List<double>? values, String? text});

/// Turns a bridge result into a position, null (code 6, no position known)
/// or a thrown [WhereaboutsException].
///
/// A position with values out of range (see [isValidFix]) is null when
/// [invalidAsNone] is true, and otherwise an [UnavailableException].
///
/// The values are, in order: latitude, longitude, horizontal accuracy,
/// timestamp (milliseconds since 1970, UTC), ellipsoidal altitude, its
/// accuracy, altitude above mean sea level, its accuracy, speed, speed
/// accuracy, heading, heading accuracy, flags ([NativeFlag]), floor.
///
/// [ios] picks the meaning of the platform-only fields; [timeout] is
/// reported by a [LocationTimeoutException].
Position? decodeNativeResult(
  NativeResult result, {
  required bool ios,
  required Duration timeout,
  bool invalidAsNone = false,
}) {
  final values = result.values;
  switch (result.code) {
    case NativeCode.position when values != null && values.length >= 14:
      final position = _position(
        values,
        ios: ios,
        provider: ios ? null : result.text,
      );
      if (position != null || invalidAsNone) return position;
      throw invalidPosition;
    case NativeCode.none:
      return null;
    case NativeCode.permissionMissing:
      throw const PermissionMissingException();
    case NativeCode.serviceDisabled:
      throw const ServiceDisabledException();
    case NativeCode.noFix:
      throw LocationTimeoutException(timeout);
    case NativeCode.missingUsageDescription:
      throw const PermissionMissingException(
        'Add NSLocationWhenInUseUsageDescription to ios/Runner/Info.plist '
        'with a sentence that tells the user why the app needs location.',
      );
    case NativeCode.playServicesUnavailable:
      throw UnavailableException(
        UnavailableReason.playServicesUnavailable,
        result.text ?? 'Google Play services is not available.',
      );
    case NativeCode.noProvider:
      throw const UnavailableException(
        UnavailableReason.noProvider,
        'No location provider is enabled for this request.',
      );
    case NativeCode.error:
      final detail = values == null || values.isEmpty ? null : values.first;
      throw UnavailableException(
        UnavailableReason.other,
        result.text ??
            (detail == null || detail.isNaN
                ? 'Location failed.'
                : 'Core Location error ${detail.toInt()}.'),
      );
    default:
      throw UnavailableException(
        UnavailableReason.other,
        'Unexpected result code ${result.code}.',
      );
  }
}

/// Turns a bridge result of a watch into an event, or throws the
/// [WhereaboutsException] that ends the watch. A position with values out of
/// range is null: the watch drops it and goes on.
LocationEvent? decodeWatchEvent(NativeResult result, {required bool ios}) {
  final values = result.values;
  double? first() => values == null || values.isEmpty || values.first.isNaN
      ? null
      : values.first;
  switch (result.code) {
    case NativeCode.paused:
      return const Paused(PauseReason.automatic);
    case NativeCode.pausedBySystem:
      return const Paused(PauseReason.system);
    case NativeCode.resumed:
      return const Resumed();
    case NativeCode.signalLost:
      final since = first();
      return SignalLost(
        since == null
            ? DateTime.now().toUtc()
            : DateTime.fromMillisecondsSinceEpoch(since.round(), isUtc: true),
      );
    case NativeCode.none:
      throw const UnavailableException(
        UnavailableReason.other,
        'Unexpected result code 6 for a watch.',
      );
  }
  // A position, or an error that ends the watch.
  final position = decodeNativeResult(
    result,
    ios: ios,
    timeout: Duration.zero,
    invalidAsNone: true,
  );
  return position == null ? null : PositionUpdate(position);
}

/// The error for a position whose values are out of range.
const invalidPosition = UnavailableException(
  UnavailableReason.other,
  'The platform reported a position with invalid values.',
);

/// The position of [v], or null if its values are out of range.
Position? _position(
  List<double> v, {
  required bool ios,
  required String? provider,
}) {
  if (!isValidFix(
    latitude: v[0],
    longitude: v[1],
    accuracy: v[2],
    timestampMillis: v[3],
  )) {
    return null;
  }
  double? opt(int i) => finiteOrNull(v[i]);
  final flags = v[12].isFinite ? v[12].toInt() : 0;
  final hasSource = flags & NativeFlag.sourceInformation != 0;
  return Position(
    latitude: v[0],
    longitude: v[1],
    horizontalAccuracy: v[2],
    timestamp: DateTime.fromMillisecondsSinceEpoch(v[3].round(), isUtc: true),
    ellipsoidalAltitude: opt(4),
    ellipsoidalAltitudeAccuracy: opt(5),
    altitudeMsl: opt(6),
    altitudeMslAccuracy: opt(7),
    speed: opt(8),
    speedAccuracy: opt(9),
    heading: opt(10),
    headingAccuracy: opt(11),
    isMocked: flags & NativeFlag.mocked != 0,
    provider: ios ? null : provider,
    isFromAccessory: ios && hasSource
        ? flags & NativeFlag.accessory != 0
        : null,
    floor: ios ? opt(13)?.toInt() : null,
  );
}
