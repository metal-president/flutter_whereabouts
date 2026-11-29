import 'accuracy.dart';
import 'events.dart';
import 'exceptions.dart';
import 'position.dart';
import 'settings.dart';

/// A running watch of a [WhereaboutsPlatform].
abstract interface class PlatformWatch {
  /// Applies new settings without stopping the watch.
  Future<void> update(WatchSettings settings);

  /// Stops the updates. Called once; no callback may follow.
  Future<void> stop();
}

/// What a platform implements. Internal: apps use `Whereabouts`, tests use
/// `FakeWhereabouts`.
///
/// Rules for implementations:
/// - Every returned future completes. [current] completes within `timeout`
///   (with a position or an error); `Whereabouts` also stops waiting after
///   it.
/// - Errors are [WhereaboutsException]s.
abstract class WhereaboutsPlatform {
  /// Allows subclasses.
  const WhereaboutsPlatform();

  /// Determines a fresh position.
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
  });

  /// The last position the device knows, or null.
  Future<Position?> lastKnown();

  /// Starts updates. [onEvent] receives events until [PlatformWatch.stop];
  /// [onError] reports an error that ends the watch, after which no
  /// callback follows.
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  });

  /// Asks the user to turn location services on.
  Future<bool> requestServiceEnable();
}

/// The platform for platforms without an implementation: every call fails
/// with [UnavailableException].
final class UnavailablePlatform extends WhereaboutsPlatform {
  /// Creates the platform.
  const UnavailablePlatform();

  static const _error = UnavailableException(
    UnavailableReason.unsupportedPlatform,
    'Location is not implemented on this platform.',
  );

  @override
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
  }) => Future.error(_error);

  @override
  Future<Position?> lastKnown() => Future.error(_error);

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) => throw _error;

  @override
  Future<bool> requestServiceEnable() => Future.error(_error);
}

/// Picks the platform implementation.
abstract final class WhereaboutsRegistry {
  static WhereaboutsPlatform? _override;

  /// The installed test platform, else the native one.
  static WhereaboutsPlatform get platform => _override ?? _native;

  // Native implementations are added with the iOS and Android code.
  static const WhereaboutsPlatform _native = UnavailablePlatform();

  /// Sends every call to [platform] until [reset]. For tests; use
  /// `WhereaboutsTesting.install` from `package:whereabouts/testing.dart`.
  static void install(WhereaboutsPlatform platform) => _override = platform;

  /// Goes back to the native implementation.
  static void reset() => _override = null;
}
