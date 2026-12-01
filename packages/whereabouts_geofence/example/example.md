# whereabouts_geofence example

```dart
import 'package:flutter/widgets.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

// Runs for every event, also while the app is not running.
@pragma('vm:entry-point')
Future<void> onGeofence(GeofenceEvent event) async {
  print('${event.id}: ${event.transition.name}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Geofencing.setBackgroundHandler(onGeofence);
  // After asking for location at all times:
  await Geofencing.add(
    Geofence.circle(id: 'home', latitude: 35.6812, longitude: 139.7671, radius: 150),
  );
}
```

Failures are `GeofenceException`s. The
[README](https://pub.dev/packages/whereabouts_geofence) covers permissions,
the background handler and platform limits.

The [example app](https://github.com/metal-president/flutter_whereabouts/tree/main/example)
in the repository adds a geofence around your position and lists its
events.
