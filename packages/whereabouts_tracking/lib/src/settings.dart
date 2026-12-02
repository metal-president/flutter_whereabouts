import 'package:meta/meta.dart';

import 'exceptions.dart';

/// How a tracking watch keeps running while the app is in the background.
/// The position settings themselves are a `WatchSettings` of
/// `package:whereabouts`.
@immutable
final class TrackingSettings {
  /// Creates settings.
  const TrackingSettings({
    this.android = const AndroidTrackingSettings(),
    this.ios = const IosTrackingSettings(),
  });

  /// Android-only settings.
  final AndroidTrackingSettings android;

  /// iOS-only settings.
  final IosTrackingSettings ios;

  /// Returns a copy with the given fields replaced.
  TrackingSettings copyWith({
    AndroidTrackingSettings? android,
    IosTrackingSettings? ios,
  }) =>
      TrackingSettings(android: android ?? this.android, ios: ios ?? this.ios);

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() => android.validate();

  @override
  bool operator ==(Object other) =>
      other is TrackingSettings && other.android == android && other.ios == ios;

  @override
  int get hashCode => Object.hash(android, ios);

  @override
  String toString() => 'TrackingSettings($android, $ios)';
}

/// Android-only settings of [TrackingSettings].
@immutable
final class AndroidTrackingSettings {
  /// Creates settings.
  const AndroidTrackingSettings({
    this.notification = const ForegroundNotification(),
    this.stopOnTaskRemoved = true,
  });

  /// The notification of the foreground service, shown while the watch
  /// runs. Android requires one.
  final ForegroundNotification notification;

  /// Whether the watch ends when the user removes the app from the recent
  /// apps screen. True by default.
  ///
  /// When false, the watch goes on as long as the Flutter engine that
  /// started it runs. In most apps the engine ends together with the
  /// activity, which ends the watch anyway; only apps that keep their
  /// engine beyond the activity (a cached engine) keep receiving positions.
  /// With `whereabouts_tracking_always`, tracking goes on after the engine
  /// has ended.
  final bool stopOnTaskRemoved;

  /// Returns a copy with the given fields replaced.
  AndroidTrackingSettings copyWith({
    ForegroundNotification? notification,
    bool? stopOnTaskRemoved,
  }) => AndroidTrackingSettings(
    notification: notification ?? this.notification,
    stopOnTaskRemoved: stopOnTaskRemoved ?? this.stopOnTaskRemoved,
  );

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() => notification.validate();

  @override
  bool operator ==(Object other) =>
      other is AndroidTrackingSettings &&
      other.notification == notification &&
      other.stopOnTaskRemoved == stopOnTaskRemoved;

  @override
  int get hashCode => Object.hash(notification, stopOnTaskRemoved);

  @override
  String toString() =>
      'AndroidTrackingSettings($notification, '
      'stopOnTaskRemoved: $stopOnTaskRemoved)';
}

/// The notification of the Android foreground service: a new notification
/// ([ForegroundNotification.new]) or one the app already shows
/// ([ForegroundNotification.existing]).
///
/// The notification is removed when the watch ends, in both cases.
@immutable
sealed class ForegroundNotification {
  /// A notification shown by the package.
  ///
  /// - [channelId]: the notification channel. If the app has not created a
  ///   channel with this id, one is created with [channelName] and low
  ///   importance (no sound). Create the channel yourself for other
  ///   settings.
  /// - [title]: null shows the app's name.
  /// - [text]: the second line; null shows none.
  /// - [icon]: the name of a drawable resource of the app, such as
  ///   `ic_stat_location` for `res/drawable/ic_stat_location.xml`. null uses
  ///   the app's icon, which Android draws as a white square in the status
  ///   bar unless it is a white shape on a transparent background.
  /// - [id]: the notification id, not 0, a 32-bit integer. Use one that no
  ///   other notification of the app uses.
  const factory ForegroundNotification({
    String channelId,
    String channelName,
    String? title,
    String? text,
    String? icon,
    int id,
  }) = NewForegroundNotification;

  /// A notification that the app already shows, posted without a tag
  /// (`NotificationManager.notify(id, notification)`) with the id [id]. It
  /// becomes the notification of the foreground service, so the app can
  /// keep updating it with the same id.
  ///
  /// If no such notification is shown when the watch starts, the watch ends
  /// with a [TrackingUnavailableException] of
  /// [TrackingUnavailableReason.notificationNotFound].
  const factory ForegroundNotification.existing(int id) =
      ExistingForegroundNotification;

  const ForegroundNotification._(this.id);

  /// The notification id.
  final int id;

  /// Throws an [ArgumentError] if a value is out of range.
  void validate() {
    if (id == 0) throw ArgumentError.value(id, 'id', 'must not be 0');
    // An Android notification id is a 32-bit int.
    if (id < -0x80000000 || id > 0x7fffffff) {
      throw ArgumentError.value(id, 'id', 'must fit in 32 bits');
    }
  }
}

/// A notification shown by the package; see [ForegroundNotification.new].
final class NewForegroundNotification extends ForegroundNotification {
  /// Creates the notification.
  const NewForegroundNotification({
    this.channelId = defaultChannelId,
    this.channelName = defaultChannelName,
    this.title,
    this.text,
    this.icon,
    int id = defaultId,
  }) : super._(id);

  /// The default [channelId].
  static const defaultChannelId = 'whereabouts_tracking';

  /// The default [channelName].
  static const defaultChannelName = 'Location';

  /// The default notification id.
  static const defaultId = 0x77686562;

  /// The notification channel.
  final String channelId;

  /// The name of the channel, if the package creates it.
  final String channelName;

  /// The title; null shows the app's name.
  final String? title;

  /// The second line, or null.
  final String? text;

  /// The name of a drawable resource of the app, or null for the app's icon.
  final String? icon;

  @override
  void validate() {
    super.validate();
    if (channelId.isEmpty) {
      throw ArgumentError.value(channelId, 'channelId', 'must not be empty');
    }
    if (channelName.isEmpty) {
      throw ArgumentError.value(
        channelName,
        'channelName',
        'must not be empty',
      );
    }
    final icon = this.icon;
    if (icon != null && icon.isEmpty) {
      throw ArgumentError.value(icon, 'icon', 'must not be empty');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is NewForegroundNotification &&
      other.channelId == channelId &&
      other.channelName == channelName &&
      other.title == title &&
      other.text == text &&
      other.icon == icon &&
      other.id == id;

  @override
  int get hashCode =>
      Object.hash(channelId, channelName, title, text, icon, id);

  @override
  String toString() =>
      'ForegroundNotification(channelId: $channelId, '
      'channelName: $channelName, title: $title, text: $text, '
      'icon: $icon, id: $id)';
}

/// A notification the app already shows; see
/// [ForegroundNotification.existing].
final class ExistingForegroundNotification extends ForegroundNotification {
  /// Creates the reference.
  const ExistingForegroundNotification(super.id) : super._();

  @override
  bool operator ==(Object other) =>
      other is ExistingForegroundNotification && other.id == id;

  @override
  int get hashCode => Object.hash(ExistingForegroundNotification, id);

  @override
  String toString() => 'ForegroundNotification.existing($id)';
}

/// iOS-only settings of [TrackingSettings].
@immutable
final class IosTrackingSettings {
  /// Creates settings.
  const IosTrackingSettings({this.showsIndicator = true});

  /// Whether iOS shows the location indicator (a blue pill or Dynamic
  /// Island symbol) while the app uses location in the background
  /// (`showsBackgroundLocationIndicator`).
  ///
  /// With "while using the app" permission iOS shows it whatever this says;
  /// the setting matters only with "always" permission.
  final bool showsIndicator;

  @override
  bool operator ==(Object other) =>
      other is IosTrackingSettings && other.showsIndicator == showsIndicator;

  @override
  int get hashCode => showsIndicator.hashCode;

  @override
  String toString() =>
      'IosTrackingSettings(showsIndicator: '
      '$showsIndicator)';
}
