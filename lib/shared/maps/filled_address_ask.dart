import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/i18n/app_words.dart';
import '../../features/growth/data/growth_repository.dart' show AskodoxPlace;
import '../../features/location/presentation/map_pin_picker.dart';
import '../../features/steps/presentation/marketplace_widgets.dart' show askodoxAskYesNoStop;
import 'place_row.dart';

/// The page filled the box with an earlier address ([filled]) and the person marked [at]: may it be another place?
/// Yes when the earlier place had no pin (nobody knows how far the new one is) or the pin moved more than a street.
bool askodoxMaybeOtherPlace({required String filled, required String words, required LatLng? before, required LatLng at}) =>
    filled.isNotEmpty &&
    askodoxWordsKeepPin(filled, words) &&
    (before == null || const Distance().as(LengthUnit.Meter, before, at) > 300);

/// "Is this the address of the place you showed?" -- అవును keeps the words, సరిచెయ్యి shows the place again on the map,
/// కాదు takes the place's own words. null = put away without an answer: words and pin stay as they were, because the
/// old address under the new pin would send somebody to two places.
Future<(String, LatLng)?> askodoxAskFilledAddress(BuildContext context,
    {required String words, required LatLng at, required bool te, required String title}) async {
  var place = AskodoxPlace(latitude: at.latitude, longitude: at.longitude, label: '');
  for (;;) {
    if (!context.mounted) return null;
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxFilledAddress',
        title: askodoxWords(te, 'మ్యాప్‌లో చూపించిన చోటు అడ్రస్ ఇదేనా?', 'Is this the address of the place you showed on the map?'),
        text: words.trim());
    final point = LatLng(place.latitude, place.longitude);
    if (answer == 'yes') return (words, point);
    if (answer == 'no') return (askodoxWithoutNumbers(place.label.isEmpty ? '0.000, 0.000' : place.label, te), point);
    if (answer != 'edit' || !context.mounted) return null;
    place = await AskodoxMapPinPicker.open(context, title: title, center: (place.latitude, place.longitude)) ?? place;
  }
}
