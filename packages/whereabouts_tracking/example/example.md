# whereabouts_tracking example

```dart
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking/whereabouts_tracking.dart';

// Start while the app is in the foreground, after asking for location.
void startRecording() {
  final watch = Tracking.watch(
    const WatchSettings(distanceFilter: 10),
    const TrackingSettings(
      android: AndroidTrackingSettings(
        notification: ForegroundNotification(title: 'Recording your route'),
      ),
    ),
  );
  watch.events.listen((event) {
    if (event case PositionUpdate(:final position)) print(position);
  });
}
```

Cancelling the subscription stops the updates, the Android foreground
service and its notification. The
[README](https://pub.dev/packages/whereabouts_tracking) covers the iOS
background mode, the Android notification and platform limits.

The [example app](https://github.com/metal-president/flutter_whereabouts/tree/main/example)
in the repository records positions in the background and shows them.
