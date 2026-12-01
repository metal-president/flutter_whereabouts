import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// Web registration required by Flutter. The web has no geocoder of its own
/// and needs no setup; apps set `Geocoding.provider`.
class WhereaboutsGeocodingWebPlugin {
  /// Called by the generated plugin registrant.
  static void registerWith(Registrar registrar) {}
}
