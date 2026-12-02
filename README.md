# whereabouts monorepo

Location for Flutter apps on iOS, Android and the web, built on FFI and JNI.

| Package | Description | Platforms |
| --- | --- | --- |
| [`whereabouts`](packages/whereabouts) | Current position, position updates and distance calculations. | iOS, Android, web |
| [`whereabouts_geocoding`](packages/whereabouts_geocoding) | Forward and reverse geocoding, with a replaceable provider. | iOS, Android, web (with a provider) |
| [`whereabouts_geofence`](packages/whereabouts_geofence) | Geofencing, with events while the app is not running. | iOS, Android |
| [`whereabouts_tracking`](packages/whereabouts_tracking) | Position updates that go on while the app is in the background, with "while using the app" permission. | iOS, Android |
| [`whereabouts_tracking_always`](packages/whereabouts_tracking_always) | Tracking that goes on after the app has ended, with "always" permission. | iOS, Android |

This repository is a [Dart pub workspace](https://dart.dev/tools/pub/workspaces).

```bash
fvm flutter pub get
```

See [docs/development.md](docs/development.md) for development and
[docs/releasing.md](docs/releasing.md) for releases.

Licensed under the MIT License.
