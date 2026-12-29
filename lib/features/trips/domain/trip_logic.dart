/// Auto delivery & rides (owner 2026-12-01): the pure rules the chat cards follow. The server decides everything;
/// these only read its answer the same way everywhere (tests in test/features/trips/trip_logic_test.dart).
library;

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../../../core/i18n/app_words.dart';

/// The live location is sent every 12 s (the owner's 10-15 s) ONLY while the server says share_location.
const askodoxTripLocationEvery = Duration(seconds: 12);

/// The Home strip asks the server this often when the server does not say (`again_s`: 15 s for who drives or delivers, five
/// minutes for everybody else, 2026-12-28); faster while an offer's 20 s are running.
const askodoxTripPollIdle = Duration(seconds: 15);

Duration askodoxTripAgain(Object? seconds) {
  final s = (seconds as num?)?.toInt() ?? 0;
  return s < 10 || s > 900 ? askodoxTripPollIdle : Duration(seconds: s);
}

/// A trip of mine has just been booked on this phone: the strip on top looks at once.
final askodoxTripBegan = ValueNotifier<int>(0);
const askodoxTripPollLive = Duration(seconds: 4);

/// Fare-card vehicle key -> what the server calls the trip (fare_estimate.VEHICLE_KIND).
const askodoxVehicleKind = {
  'bike': 'ride_bike',
  'auto': 'ride_auto',
  'cab': 'ride_taxi',
  'cab_xl': 'ride_taxi',
  'parcel_bike': 'parcel',
  'goods_3w': 'goods_tempo',
  'tata_ace': 'goods_mini_truck',
};

/// The 5-step bar: finding, coming, arrived, on the way, done (server `step` 0..4).
int askodoxTripStep(Map<String, Object?> card) {
  final v = card['step'];
  final n = v is num ? v.toInt() : int.tryParse('$v') ?? 0;
  return n.clamp(0, 4);
}

/// How often the card asks: a live trip every 4 s, "did you get down?" every 15 s, a ride that waits for its stars once a minute.
Duration askodoxTripPace(Map<String, Object?> card) => askodoxTripEndAsk(card).isNotEmpty
    ? askodoxTripPollIdle
    : card['status'] == 'DELIVERED'
        ? const Duration(minutes: 1)
        : askodoxTripPollLive;

/// The driver ended the ride and nothing shows it was at the drop: 'open' (not answered yet) | 'in' (still in the vehicle) | ''.
String askodoxTripEndAsk(Map<String, Object?> card) =>
    const {'open', 'in'}.contains(card['ended_ask']) ? '${card['ended_ask']}' : '';

/// The phone may stop soon: the percent, or null (enough, on the charger, or the phone did not say).
int? askodoxPhoneRunsOut(Map<Object?, Object?> health) {
  final percent = (health['batteryPercent'] as num?)?.toInt();
  return percent == null || percent < 0 || percent > 15 || health['charging'] == true ? null : percent;
}

/// "Send this ride home?": 'battery' (the phone may stop) | 'night' | '' (nothing to say). The server says whether it may be asked at all.
String askodoxShareOffer(Map<String, Object?> card, int? runsOut) {
  final may = card['share_offer'];
  if (card['sos'] != true || card['sharing'] == true || (may != 'night' && may != 'battery')) return '';
  return runsOut != null ? 'battery' : may == 'night' ? 'night' : '';
}

/// "3 min" for the Home pill ('' while nobody is coming yet).
String askodoxTripPill(Map<String, Object?>? card) {
  if (card == null || card['live'] != true) return '';
  return '${card['pill'] ?? ''}';
}

/// The quote the card pre-selects: the server's default (the lowest) -- the customer may tap another.
Map<String, Object?>? askodoxDefaultQuote(Map<String, Object?> card) {
  final quotes = ((card['dispatch'] as Map?)?['quotes'] as List? ?? const []).whereType<Map>();
  for (final q in quotes) {
    if (q['default'] == true) return Map<String, Object?>.from(q);
  }
  return quotes.isEmpty ? null : Map<String, Object?>.from(quotes.first);
}

/// A partner's own rate must sit between the minimum and the peak (the server refuses anything else).
String? askodoxQuoteProblem(double? amount, Map<String, Object?>? prices, {required bool te}) {
  if (amount == null || amount <= 0) return askodoxWords(te, 'రేటు రాయండి', 'Enter your rate');
  if (prices == null) return null;
  final min = (prices['minimum'] as num?)?.toDouble();
  final max = (prices['max'] as num?)?.toDouble();
  if (min != null && amount < min) return te ? 'కనీసం ₹${min.round()}' : askodoxFill('At least ₹{0}', [min.round()]);
  if (max != null && amount > max) return te ? '₹${max.round()} కంటే ఎక్కువ కాదు' : askodoxFill('Not more than ₹{0}', [max.round()]);
  return null;
}

/// Is this a ride / delivery ask the chat should offer to find a person for ("auto kavali", "parcel pampali")?
/// Price questions already go to the fare card; this catches "I need one now" without a price word.
bool askodoxLooksLikeTripNeed(String text) {
  final t = text.toLowerCase();
  if (t.length > 200) return false;
  final need = RegExp(r'కావాలి|kavali|kaavali|బుక్|book|పంపాలి|pampali|chahiye|चाहिए|need|want|send|పిలువు|ravali')
      .hasMatch(t);
  final what = RegExp(r'\bauto\b|ఆటో|cab|taxi|క్యాబ్|bike taxi|rapido|parcel|పార్సెల్|courier|tata ace|mini truck|'
          r'tempo|టెంపో|goods|గూడ్స్|ride|రైడ్|ऑटो|कैब')
      .hasMatch(t);
  return need && what;
}

/// "Become a driver" asks in the chat -> the join card.
bool askodoxLooksLikeJoinAsk(String text) {
  final t = text.toLowerCase();
  return RegExp(r'(driver|డ్రైవర్|delivery (boy|partner)|డెలివరీ (బాయ్|పార్ట్‌నర్)|partner|పార్ట్‌నర్|rider).{0,30}'
          r'(join|చేరా|చేరతా|avvali|అవ్వాలి|become|register|work|పని)|'
          r'(join|చేరా|become|register).{0,20}(driver|డ్రైవర్|delivery|డెలివరీ|rider)')
      .hasMatch(t);
}

/// The owner says a shop order rule in the chat ("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు", "auto accept off").
bool askodoxLooksLikeOrderRule(String text) {
  final t = text.toLowerCase();
  if (t.length > 300) return false;
  if (RegExp(r'auto\s*accept|ఆటో\s*యాక్సెప్ట్').hasMatch(t)) return true;
  final order = RegExp(r'order|ఆర్డర్|ऑर्डर|delivery|డెలివరీ').hasMatch(t);
  final rule = RegExp(r'తర్వాత|ముందు|after|before|baad|pehle|కనీసం|minimum|km|కి\.?\s*మీ|వద్దు|తీసుకోను|nahi|stop|band')
      .hasMatch(t);
  return order && rule;
}

/// Seconds left on an offer, counted down on the phone from the server's number.
int askodoxSecondsLeft(int fromServer, DateTime receivedAt, DateTime now) {
  final left = fromServer - now.difference(receivedAt).inSeconds;
  return left < 0 ? 0 : left;
}
