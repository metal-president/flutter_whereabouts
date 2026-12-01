/// Forward and reverse geocoding for Flutter apps on iOS and Android, with a
/// replaceable provider for the web.
///
/// ```dart
/// import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';
///
/// try {
///   final places = await Geocoding.reverse(35.6812, 139.7671);
///   print(places.firstOrNull?.formattedAddress);
/// } on GeocodingException catch (e) {
///   print(e);
/// }
/// ```
library;

export 'src/exceptions.dart';
export 'src/geocoding_api.dart';
export 'src/place.dart';
export 'src/provider.dart';
