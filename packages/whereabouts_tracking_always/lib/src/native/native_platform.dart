import 'dart:io' show Platform;

import '../platform.dart';
import 'android_platform.dart';
import 'ios_platform.dart';

/// The platform for iOS and Android; others have no background location.
TrackingAlwaysPlatform createPlatform() {
  if (Platform.isIOS) return IosTrackingAlwaysPlatform();
  if (Platform.isAndroid) return AndroidTrackingAlwaysPlatform();
  return const UnavailablePlatform();
}
