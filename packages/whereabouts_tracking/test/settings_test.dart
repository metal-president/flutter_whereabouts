import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

void main() {
  test('copyWith', () {
    const settings = TrackingSettings();
    const ios = IosTrackingSettings(showsIndicator: false);
    expect(settings.copyWith(ios: ios).ios, ios);
    expect(settings.copyWith(ios: ios).android, settings.android);
    expect(settings.copyWith(ios: ios), isNot(settings));
    final android = settings.android.copyWith(stopOnTaskRemoved: false);
    expect(android.stopOnTaskRemoved, isFalse);
    expect(android.notification, settings.android.notification);
  });

  test('defaults', () {
    const settings = TrackingSettings();
    expect(settings.android.stopOnTaskRemoved, isTrue);
    expect(settings.ios.showsIndicator, isTrue);
    final notification =
        settings.android.notification as NewForegroundNotification;
    expect(notification.channelId, NewForegroundNotification.defaultChannelId);
    expect(notification.channelName, 'Location');
    expect(notification.id, NewForegroundNotification.defaultId);
    expect(notification.title, isNull);
    expect(notification.text, isNull);
    expect(notification.icon, isNull);
  });

  test('equality', () {
    expect(
      const ForegroundNotification(title: 'a', text: 'b', icon: 'c', id: 3),
      const ForegroundNotification(title: 'a', text: 'b', icon: 'c', id: 3),
    );
    expect(
      const ForegroundNotification(title: 'a'),
      isNot(const ForegroundNotification(title: 'b')),
    );
    expect(
      const ForegroundNotification.existing(4),
      const ForegroundNotification.existing(4),
    );
    expect(
      const ForegroundNotification.existing(4),
      isNot(const ForegroundNotification(id: 4)),
    );
    expect(
      const TrackingSettings(
        android: AndroidTrackingSettings(stopOnTaskRemoved: false),
      ),
      isNot(const TrackingSettings()),
    );
    expect(
      const TrackingSettings(ios: IosTrackingSettings(showsIndicator: false))
          .hashCode,
      const TrackingSettings(ios: IosTrackingSettings(showsIndicator: false))
          .hashCode,
    );
  });

  test('validation', () {
    void invalid(ForegroundNotification n) => expect(
      () =>
          TrackingSettings(android: AndroidTrackingSettings(notification: n))
              .validate(),
      throwsArgumentError,
    );
    invalid(const ForegroundNotification(id: 0));
    invalid(const ForegroundNotification(channelId: ''));
    invalid(const ForegroundNotification(channelName: ''));
    invalid(const ForegroundNotification(icon: ''));
    invalid(const ForegroundNotification.existing(0));
    invalid(const ForegroundNotification(id: 0x80000000));
    invalid(const ForegroundNotification.existing(-0x80000001));
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(id: 0x7fffffff),
      ),
    ).validate();
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification.existing(-5),
      ),
    ).validate();
  });

  test('toString', () {
    expect(
      const TrackingSettings().toString(),
      allOf(
        contains('stopOnTaskRemoved: true'),
        contains('ForegroundNotification('),
      ),
    );
    expect(
      const TrackingUnavailableException(
        TrackingUnavailableReason.notInForeground,
        'm',
      ).toString(),
      'TrackingUnavailableException(notInForeground): m',
    );
    expect(
      const TrackingPermissionException(
        TrackingPermission.always,
        'm',
      ).toString(),
      'TrackingPermissionException(always): m',
    );
    expect(
      TrackingTimeoutException(const Duration(seconds: 10)).toString(),
      contains('10000 ms'),
    );
    expect(
      const TrackingFailedException('m').toString(),
      'TrackingFailedException: m',
    );
  });
}
