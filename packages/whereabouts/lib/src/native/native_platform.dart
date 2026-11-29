import 'dart:io' show Platform;

import '../platform.dart';
import 'android_platform.dart';
import 'ios_platform.dart';

/// The platform for iOS and Android; others have none.
WhereaboutsPlatform createPlatform() {
  if (Platform.isIOS) return const IosWhereaboutsPlatform();
  if (Platform.isAndroid) return const AndroidWhereaboutsPlatform();
  return const UnavailablePlatform();
}
