# whereabouts_geocoding example

```dart
import 'package:flutter/widgets.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

// The address at a coordinate, in Japanese.
final places = await Geocoding.reverse(
  35.6812,
  139.7671,
  locale: const Locale('ja'),
);
print(places.firstOrNull?.formattedAddress);

// The coordinates of an address.
final matches = await Geocoding.forward('1 Infinite Loop, Cupertino');
print(matches.map((p) => '${p.latitude}, ${p.longitude}'));
```

Nothing found is an empty list; failures are `GeocodingException`s. The
[README](https://pub.dev/packages/whereabouts_geocoding) covers errors,
providers for the web and platform limits.

The [example app](https://github.com/metal-president/flutter_whereabouts/tree/main/example)
in the repository looks up addresses with the language of your choice.
