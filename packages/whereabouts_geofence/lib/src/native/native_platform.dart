import 'dart:io' show Platform;

import '../platform.dart';
import 'android_platform.dart';
import 'ios_platform.dart';

/// The platform for iOS and Android; others have no geofencing.
GeofencingPlatform createPlatform() {
  if (Platform.isIOS) return IosGeofencing();
  if (Platform.isAndroid) return AndroidGeofencing();
  return const UnavailablePlatform();
}
