import 'package:meta/meta.dart';

/// Which events go to the handler of `TrackingAlways.setBackgroundHandler`,
/// in [AlwaysSettings.handlerScope].
enum HandlerScope {
  /// Every event, while the app runs (the stream gets them too) and after it
  /// has ended. Store the positions in the handler only, and use the stream
  /// for the screen. The default, as in whereabouts_geofence.
  ///
  /// When several watches with this scope run at once, the handler gets the
  /// events of one of them, and each position once: of the one that started
  /// last, from its first new position on, and while it is paused or has lost
  /// the signal and after it has ended of the one that started before it.
  /// When that changes, positions determined before the last one that the
  /// handler got are left out, and those that the system still holds back
  /// for a watch (`AndroidWatchSettings.maxUpdateDelay`) do not reach the
  /// handler. Give such watches the same settings: what the others get
  /// reaches only their streams.
  ///
  /// This holds within one Flutter engine: watches in several engines each
  /// send their events to the handler of their own engine.
  allEvents,

  /// Only the events that no app isolate's watch receives: once the isolate
  /// that runs the watch has gone (the app has ended, or on Android its
  /// Flutter engine), including those that reach an app isolate opened again
  /// while that tracking goes on. While the watch runs, its events go to the
  /// stream only, so the app stores them itself for as long as its isolate
  /// runs (also in the background, or with an engine that outlives the
  /// screen).
  afterAppEnded,
}

/// Where the positions that come after the app has ended wait until the
/// handler has handled them, in [AlwaysSettings.pending].
enum PendingBuffer {
  /// In memory only: nothing is written to the device. Positions not yet
  /// handled are lost if the system ends the app again, and those for which
  /// the handler fails (it throws, or runs for more than 25 seconds) are not
  /// handled again. The default.
  memory,

  /// Also on the device, until handled, so that they reach the handler after
  /// the system has ended the app again. The file is excluded from backups:
  /// on iOS in `Library/Application Support/whereabouts_tracking_always/`,
  /// readable after the first unlock; on Android in the app's no-backup
  /// files. `TrackingAlways.stop` removes it.
  ///
  /// The handler gets a position for which it fails again, 1 second later
  /// and once more 5 seconds after that. After three failures, counted also
  /// across starts of the app, the position is dropped: while the handler
  /// goes on failing, the positions are lost one by one. The ones behind it
  /// wait, also those of a watch that runs in the app, which are not kept on
  /// the device: they are lost if the app ends meanwhile.
  ///
  /// The handler can get a position more than once: when the app ends before
  /// it is done, or when it needs more than 25 seconds, also if it succeeds
  /// in the end. Store a position only if none with its `timestamp` is stored
  /// yet.
  storage,
}

/// How a watch of `TrackingAlways` hands its events to the handler. How it
/// runs in the background is a `TrackingSettings` of whereabouts_tracking,
/// the position settings a `WatchSettings` of `package:whereabouts`.
@immutable
final class AlwaysSettings {
  /// Creates settings.
  const AlwaysSettings({
    this.handlerScope = HandlerScope.allEvents,
    this.pending = PendingBuffer.memory,
  });

  /// Which events go to the handler: all of them (the default), or only
  /// those after the app has ended.
  final HandlerScope handlerScope;

  /// Where the positions that come after the app has ended wait for the
  /// handler: in memory (the default), or also on the device. At most 1,000
  /// wait; beyond that the oldest are dropped.
  final PendingBuffer pending;

  /// Returns a copy with the given fields replaced.
  AlwaysSettings copyWith({
    HandlerScope? handlerScope,
    PendingBuffer? pending,
  }) => AlwaysSettings(
    handlerScope: handlerScope ?? this.handlerScope,
    pending: pending ?? this.pending,
  );

  @override
  bool operator ==(Object other) =>
      other is AlwaysSettings &&
      other.handlerScope == handlerScope &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(handlerScope, pending);

  @override
  String toString() =>
      'AlwaysSettings(handlerScope: ${handlerScope.name}, '
      'pending: ${pending.name})';
}
