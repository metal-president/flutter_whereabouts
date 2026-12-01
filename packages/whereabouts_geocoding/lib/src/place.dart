import 'package:meta/meta.dart';

/// A place found by geocoding: its coordinates and its address.
///
/// Address parts the geocoder did not report are null; which ones it
/// reports depends on the place, the country and the platform. Show
/// [formattedAddress] to users instead of joining the parts yourself.
@immutable
final class Place {
  /// Creates a place.
  ///
  /// Throws a [RangeError] if [latitude] is not in -90..90 or [longitude]
  /// is not in -180..180.
  Place({
    required this.latitude,
    required this.longitude,
    this.formattedAddress,
    this.name,
    this.isoCountryCode,
    this.country,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.locality,
    this.subLocality,
    this.thoroughfare,
    this.subThoroughfare,
    this.postalCode,
  }) {
    if (!(latitude >= -90 && latitude <= 90)) {
      throw RangeError.range(latitude, -90, 90, 'latitude');
    }
    if (!(longitude >= -180 && longitude <= 180)) {
      throw RangeError.range(longitude, -180, 180, 'longitude');
    }
  }

  /// Latitude in degrees (WGS 84), positive north of the equator.
  ///
  /// For a reverse geocoding result this is where the geocoder places the
  /// address, which can differ from the coordinates asked for.
  final double latitude;

  /// Longitude in degrees (WGS 84), positive east of Greenwich.
  final double longitude;

  /// The whole address on one line, formatted for the request's locale.
  ///
  /// iOS 26+: `MKAddressRepresentations.fullAddress(includingRegion:
  /// singleLine:)`. Earlier iOS: the lines of `CNPostalAddressFormatter`.
  /// Android: the lines of `Address.getAddressLine`. Lines are joined with
  /// `, `.
  final String? formattedAddress;

  /// The name of the place, such as a landmark or a business, or the
  /// street address when it has no other name.
  final String? name;

  /// The ISO 3166-1 alpha-2 country code, such as `JP`.
  final String? isoCountryCode;

  /// The country name, in the request's locale.
  final String? country;

  /// The state, prefecture or province.
  final String? administrativeArea;

  /// The county or district within [administrativeArea].
  final String? subAdministrativeArea;

  /// The city or town.
  final String? locality;

  /// The neighborhood or ward within [locality].
  final String? subLocality;

  /// The street.
  final String? thoroughfare;

  /// The building or block number on [thoroughfare].
  final String? subThoroughfare;

  /// The postal code.
  final String? postalCode;

  @override
  bool operator ==(Object other) =>
      other is Place &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.formattedAddress == formattedAddress &&
      other.name == name &&
      other.isoCountryCode == isoCountryCode &&
      other.country == country &&
      other.administrativeArea == administrativeArea &&
      other.subAdministrativeArea == subAdministrativeArea &&
      other.locality == locality &&
      other.subLocality == subLocality &&
      other.thoroughfare == thoroughfare &&
      other.subThoroughfare == subThoroughfare &&
      other.postalCode == postalCode;

  @override
  int get hashCode => Object.hash(
    latitude,
    longitude,
    formattedAddress,
    name,
    isoCountryCode,
    country,
    administrativeArea,
    subAdministrativeArea,
    locality,
    subLocality,
    thoroughfare,
    subThoroughfare,
    postalCode,
  );

  @override
  String toString() =>
      'Place($latitude, $longitude'
      '${formattedAddress == null ? '' : ', $formattedAddress'})';
}
