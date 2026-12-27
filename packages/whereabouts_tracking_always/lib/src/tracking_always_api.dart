import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/internal.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

import 'end.dart';
import 'handler_feed.dart';
import 'platform.dart';
import 'settings.dart';

/// Position updates that go on in the background and after the app has
/// ended, on iOS and Android. Needs location at all times: "always" on iOS,
/// background location (`ACCESS_BACKGROUND_LOCATION`) on Android 10 and
/// later.
///
/// A watch works like one of `Tracking.watch` while the app runs. Once the
/// app has ended, the tracking goes on and the events go to the handler of
/// [setBackgroundHandler]:
///
/// - **iOS:** when the system ends the app, iOS starts it again in the
///   background once the device has moved (a significant location change,
///   or leaving a region of 150 m around the last position); updates then go
///   on as before.
/// - **Android:** when the system ends the app, it restarts the foreground
///   service; tracking also goes on when the Flutter engine ends (for
///   example after the app is removed from the recent apps screen with
///   `AndroidTrackingSettings.stopOnTaskRemoved` false) and after the device
///   restarts or the app is updated.
///
/// The tracking goes on until [stop], the end of the watch's subscription,
/// or a new watch that takes over.
abstract final class TrackingAlways {
  /// Creates a watch with [settings] (the position settings), [tracking]
  /// (how it runs in the background) and [always] (how the handler gets the
  /// events). Updates start when [TrackingWatch.events] is listened to,
  /// which must happen while the app is in the foreground, and stop when
  /// the subscription is cancelled.
  ///
  /// Without location at all times, the watch ends with a
  /// [TrackingPermissionException] of [TrackingPermission.always]. Without
  /// a handler, it ends with a [TrackingUnavailableException] of
  /// [TrackingUnavailableReason.handlerMissing].
  ///
  /// With [HandlerScope.allEvents], each event also goes to the handler,
  /// which handles them one at a time; the stream does not wait for it.
  ///
  /// Keep one watch for a recording. When several run at once, each stream
  /// gets the events of its own watch, but the handler gets those of one
  /// watch only: see [HandlerScope.allEvents].
  ///
  /// Throws an [ArgumentError] if a setting is out of range.
  static TrackingWatch watch([
    WatchSettings settings = const WatchSettings(),
    TrackingSettings tracking = const TrackingSettings(),
    AlwaysSettings always = const AlwaysSettings(),
  ]) => createTrackingWatch(settings, tracking, AlwaysTrackingPlatform(always));

  /// Sets the function that handles the events of the watches that no app
  /// isolate's watch receives: after the system or the user has ended the
  /// app (on Android also after the Flutter engine has ended), including
  /// those that reach an app isolate opened again while that tracking goes
  /// on. With [HandlerScope.allEvents] (the default), it also handles the
  /// events of the watches themselves while they run (the events also go to
  /// [TrackingWatch.events]): store the positions there, and use the stream
  /// for the screen. Call it when the app starts, before [watch]; null
  /// clears it. Does nothing on platforms without background tracking.
  ///
  /// [handler] must be a top-level or static function marked
  /// `@pragma('vm:entry-point')`: the package may run it in a background
  /// isolate, which it starts for the purpose. Events are handled one at a
  /// time, in order: the next one waits until the handler's future
  /// completes, at most 25 seconds, after which it starts anyway. Up to
  /// 1,000 events wait for a slow handler; beyond that the oldest are
  /// dropped. An event for which the handler fails is handled again only if
  /// it is kept on the device: see [PendingBuffer.storage].
  ///
  /// When an update of the app renames or moves [handler], the background
  /// isolate does not find it any more: the events wait, as chosen in
  /// [AlwaysSettings.pending], until the app calls this again.
  ///
  /// Throws an [ArgumentError] if [handler] is not a top-level or static
  /// function.
  static Future<void> setBackgroundHandler(TrackingHandler? handler) =>
      TrackingAlwaysRegistry.platform.setBackgroundHandler(handler);

  /// Ends every watch of [TrackingAlways] (their streams close without an
  /// error) and the tracking that goes on after the app has ended. An event
  /// for which the handler has failed is not handled again. Can be called
  /// from the handler.
  static Future<void> stop() {
    final platform = TrackingAlwaysRegistry.platform;
    HandlerFeed.of(platform).endAll();
    return platform.stop();
  }

  /// Whether a watch of [TrackingAlways], or tracking after the app has
  /// ended, runs: for example to show that recording goes on after the app
  /// was started again.
  static Future<bool> isRunning() =>
      TrackingAlwaysRegistry.platform.isRunning();

  /// How the tracking of the last watch ended, or null while it runs or when
  /// there was none: for example to tell the user, when the app is opened
  /// again, that recording stopped because the permission was taken away.
  /// Starting a new watch clears it.
  static Future<TrackingEnd?> lastEnd() =>
      TrackingAlwaysRegistry.platform.lastEnd();
}
