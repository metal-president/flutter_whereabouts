## 0.1.0

- First release: `Geocoding.reverse` and `Geocoding.forward` with a
  per-request locale, `maxResults` and a timeout. iOS uses MapKit on iOS
  26+ and Core Location before; Android uses the platform `Geocoder`.
- Typed errors (`GeocodingException`) that tell a missing geocoder, a
  network failure, a rate limit and a timeout apart; nothing found is an
  empty list.
- `Geocoding.provider` replaces the platform's geocoder with the app's own,
  on any platform; the web needs one.
- `package:whereabouts_geocoding/testing.dart` with `FakeGeocoding` for app
  tests.
