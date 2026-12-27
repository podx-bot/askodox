import 'package:latlong2/latlong.dart';

import '../../../shared/maps/place_row.dart';

/// The server's lat / lng (words or numbers) as a place, or null: a half pin, 0,0 and numbers outside the world are none.
LatLng? askodoxPinOf(Object? lat, Object? lng) {
  final la = double.tryParse('${lat ?? ''}'), ln = double.tryParse('${lng ?? ''}');
  if (la == null || ln == null || !(la.abs() <= 90 && ln.abs() <= 180) || (la == 0 && ln == 0)) return null;
  return LatLng(la, ln);
}

/// The map's words as a shop's address, which every customer reads. Bare numbers, or our own words for a place the map
/// knows no name of, tell a customer nothing: they are no address, the owner writes the street.
String askodoxShopAddress(String label) {
  final words = askodoxWithoutNumbers(label, false).trim();
  for (final te in const [true, false]) {
    final none = askodoxWithoutNumbers('0.000, 0.000', te);
    if (!words.startsWith(none)) continue;
    final rest = words.substring(none.length).replaceFirst(RegExp(r'^[\s,]+'), '');
    return rest.startsWith('near ') ? 'N${rest.substring(1)}' : rest;
  }
  return words;
}
