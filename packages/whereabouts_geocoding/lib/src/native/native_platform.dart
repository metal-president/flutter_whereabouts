import 'dart:io' show Platform;

import '../platform.dart';
import 'android_platform.dart';
import 'ios_platform.dart';

/// The platform for iOS and Android; others have no geocoder.
GeocodingPlatform createPlatform() {
  if (Platform.isIOS) return const IosGeocodingPlatform();
  if (Platform.isAndroid) return const AndroidGeocodingPlatform();
  return const UnavailablePlatform();
}
