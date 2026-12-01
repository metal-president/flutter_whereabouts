import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;

import '../platform.dart';
import 'native_geofencing.dart';

/// The entry point of the background isolate that the bridges start for
/// events while the app is not running: it receives the events and calls
/// the stored handler for each.
@pragma('vm:entry-point')
void whereaboutsGeofenceDispatcher() {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final platform = GeofencingRegistry.platform;
  if (platform is NativeGeofencing) platform.runInBackground();
}
