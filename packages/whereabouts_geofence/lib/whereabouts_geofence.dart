/// Geofencing for Flutter apps on iOS and Android: events when the device
/// enters or leaves a region, also while the app is not running.
///
/// ```dart
/// import 'package:whereabouts_geofence/whereabouts_geofence.dart';
///
/// @pragma('vm:entry-point')
/// Future<void> onGeofence(GeofenceEvent event) async {
///   print('${event.id}: ${event.transition.name}');
/// }
///
/// Future<void> start() async {
///   await Geofencing.setBackgroundHandler(onGeofence);
///   try {
///     await Geofencing.add(
///       Geofence.circle(id: 'home', latitude: 35.68, longitude: 139.76, radius: 150),
///     );
///   } on GeofenceException catch (e) {
///     print(e);
///   }
/// }
/// ```
library;

export 'src/exceptions.dart';
export 'src/geofence.dart';
export 'src/geofencing_api.dart';
export 'src/platform.dart' show GeofenceHandler;
