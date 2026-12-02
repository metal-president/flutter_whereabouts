import 'dart:io' show Platform;

import '../platform.dart';
import 'android_platform.dart';
import 'ios_platform.dart';

/// The platform for iOS and Android; others have no background tracking.
TrackingPlatform createPlatform() {
  if (Platform.isIOS) return const IosTrackingPlatform();
  if (Platform.isAndroid) return const AndroidTrackingPlatform();
  return const UnavailablePlatform();
}
