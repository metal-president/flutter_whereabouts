import 'accuracy.dart';
import 'events.dart';
import 'exceptions.dart';
import 'position.dart';
import 'platform_stub.dart'
    if (dart.library.js_interop) 'web/web_platform.dart'
    if (dart.library.ffi) 'native/native_platform.dart';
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

  /// Whether [current] bounds `timeout` itself, so `Whereabouts.current`
  /// adds no timer of its own. The web does: the browser's timeout starts
  /// only once the user has answered the permission prompt, and the user has
  /// a limited time to answer it.
  bool get handlesTimeout => false;

  /// The current time, by which `WatchSettings.filter` measures the age of
  /// positions and when to send its `SignalLost`: wall-clock time, so that
  /// the time the device sleeps counts too.
  DateTime now() => DateTime.now();

  /// The longest time between two positions that `WatchSettings.filter`
  /// drops in a row, for its lost signal: a longer time without positions
  /// starts a new row. By default, as Android sends positions: 30 seconds or
  /// 3 intervals, whichever is longer, plus `maxUpdateDelay` for batches.
  Duration filterRowGap(WatchSettings settings) {
    const least = Duration(seconds: 30);
    final intervals = settings.interval * 3;
    return (intervals > least ? intervals : least) +
        settings.android.maxUpdateDelay;
  }

  /// Determines a fresh position. A platform that can may return a cached
  /// one no older than [maxAge]. [promptTimeout] is how long the user has to
  /// answer a permission prompt that the platform shows for the request
  /// (the web); platforms that show none ignore it.
  Future<Position> current({
    required Accuracy accuracy,
    required Duration timeout,
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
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
    Duration? maxAge,
    Duration promptTimeout = const Duration(seconds: 60),
  }) => Future.error(_error);

  @override
  Future<Position?> lastKnown() => Future.error(_error);

  @override
  PlatformWatch watch(
    WatchSettings settings, {
    required void Function(LocationEvent event) onEvent,
    required void Function(WhereaboutsException error) onError,
  }) => throw _error;
}

/// Picks the platform implementation.
abstract final class WhereaboutsRegistry {
  static WhereaboutsPlatform? _override;

  /// The installed test platform, else the native one.
  static WhereaboutsPlatform get platform => _override ?? _native;

  static final WhereaboutsPlatform _native = createPlatform();

  /// Sends every call to [platform] until [reset]. For tests; use
  /// `WhereaboutsTesting.install` from `package:whereabouts/testing.dart`.
  static void install(WhereaboutsPlatform platform) => _override = platform;

  /// Goes back to the native implementation.
  static void reset() => _override = null;
}
