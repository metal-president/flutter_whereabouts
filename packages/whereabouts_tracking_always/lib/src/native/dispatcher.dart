import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;

import '../platform.dart';
import 'native_always.dart';

/// The entry point of the background isolate that the bridges start for
/// the events of the tracking after the app has ended: it receives them and
/// calls the stored handler for each.
@pragma('vm:entry-point')
void whereaboutsTrackingAlwaysDispatcher() {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final platform = TrackingAlwaysRegistry.platform;
  if (platform is NativeTrackingAlways) platform.runInBackground();
}
