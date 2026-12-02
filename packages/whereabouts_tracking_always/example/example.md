# whereabouts_tracking_always example

```dart
import 'package:flutter/widgets.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

// Gets every event, also in a background isolate after the app has ended.
@pragma('vm:entry-point')
Future<void> onLocation(LocationEvent event) async {
  if (event case PositionUpdate(:final position)) print(position);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await TrackingAlways.setBackgroundHandler(onLocation);
  runApp(const SizedBox());
}

// Start while the app is in the foreground, after asking for location at
// all times.
void startRecording() {
  TrackingAlways.watch(
    const WatchSettings(distanceFilter: 10),
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(title: 'Recording your route'),
      ),
    ),
  ).events.listen((event) {});
}
```

`TrackingAlways.stop()` ends the tracking, also after the app has ended.
The [README](https://pub.dev/packages/whereabouts_tracking_always) covers
the permissions, the handler and when the tracking goes on.

The [example app](https://github.com/metal-president/flutter_whereabouts/tree/main/example)
in the repository records positions in the background and, with "Go on
after the app ends", after the app has ended.
