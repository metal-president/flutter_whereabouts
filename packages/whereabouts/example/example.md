# whereabouts example

```dart
import 'package:whereabouts/whereabouts.dart';

// The current position, within 15 seconds by default.
final position = await Whereabouts.current();
print('${position.latitude}, ${position.longitude}');

// Position updates, until the subscription is cancelled.
final subscription = Whereabouts.watch(
  const WatchSettings(distanceFilter: 10),
).events.listen((event) {
  if (event is PositionUpdate) print(event.position);
});
```

Ask for the location permission before calling: without it, calls throw
`PermissionMissingException`. The [README](https://pub.dev/packages/whereabouts)
covers the setup, errors and platform limits.

The [example app](https://github.com/metal-president/flutter_whereabouts/tree/main/example)
in the repository shows the current position, the last known position and
position updates with their settings.
