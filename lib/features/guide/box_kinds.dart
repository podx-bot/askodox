import 'package:flutter/services.dart';
import '../../core/i18n/app_words.dart';

/// What a page box asks for (owner 2026-12-08: "a place box must offer the map, not 'write Gandhinagar'").
///
/// ONE rule for every page and inner page: the eye looks at the box's label words (te / hi / en, the same lists as
/// the server's `form_fill.topic_of`) and its keyboard, and offers the right way to fill it. A box whose label holds no
/// kind word stays [text] (the plain hint + choices).
enum AskodoxBoxKind { place, time, phone, money, count, search, text }

final _search = RegExp(r'search|find|వెతుక|వెదుక|వెతక|వెదక|खोज|ढूंढ|ढूँढ', caseSensitive: false);
final _phone = RegExp(r'phone|mobile|ఫోన్|మొబైల్|నంబర్|నెంబర్|फ़ोन|फोन|मोबाइल|नंबर', caseSensitive: false);
final _place = RegExp(
    r'address|location|place|where|area|town|city|village|pickup|drop|అడ్రస్|చిరునామా|ఎక్కడ|చోటు|ప్రాంతం|ఊరు|'
    r'గ్రామం|పట్టణం|లొకేషన్|पता|कहाँ|कहां|जगह|स्थान|शहर|गांव|गाँव',
    caseSensitive: false);
final _time = RegExp(
    r'\bwhen\b|date|time|day|slot|ఎప్పుడు|తేదీ|సమయం|టైమ్|రోజు|వేళ|कब|तारीख|तिथि|समय|दिन', caseSensitive: false);
final _money = RegExp(r'price|rate|amount|cost|fee|budget|rs\b|₹|ధర|రేటు|మొత్తం|ఫీజు|డబ్బు|बजट|कीमत|दाम|रकम|राशि',
    caseSensitive: false);
final _count = RegExp(r'\bqty\b|quantity|how many|count|ఎన్ని|సంఖ్య|పరిమాణం|कितने|मात्रा|संख्या', caseSensitive: false);

AskodoxBoxKind askodoxBoxKind(String label, TextInputType keyboard) {
  final text = label.toLowerCase();
  if (_search.hasMatch(text)) return AskodoxBoxKind.search;
  if (keyboard.index == TextInputType.phone.index || _phone.hasMatch(text)) return AskodoxBoxKind.phone;
  if (keyboard.index == TextInputType.streetAddress.index || _place.hasMatch(text)) return AskodoxBoxKind.place;
  if (keyboard.index == TextInputType.datetime.index || _time.hasMatch(text)) return AskodoxBoxKind.time;
  if (_money.hasMatch(text)) return AskodoxBoxKind.money;
  if (_count.hasMatch(text)) return AskodoxBoxKind.count;
  return AskodoxBoxKind.text;
}

/// Plain time words for a "when" box, nearest first, in the screen language. A slot already past today is left out.
/// Each carries the REAL day in words ("రేపు 9 డిసెంబర్, ఉదయం 9:00") so a saved box is still right tomorrow (Goldfish
/// review 2026-12-08). Words, never a date format the page did not ask for.
List<String> askodoxTimeChoices(DateTime now, bool te) {
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  String at(String word, DateTime day, int hour) =>
      '$word ${askodoxTimeWords(DateTime(day.year, day.month, day.day, hour), te)}';
  return [
    '${askodoxWords(te, 'ఇప్పుడే', 'Right now')} (${askodoxTimeWords(now, te)})',
    if (now.hour < 17) at(askodoxWords(te, 'ఈ రోజు', 'Today'), today, 18),
    at(askodoxWords(te, 'రేపు', 'Tomorrow'), tomorrow, 9),
    at(askodoxWords(te, 'రేపు', 'Tomorrow'), tomorrow, 18),
  ];
}

/// One chosen day + time written as words ("12 డిసెంబర్, ఉదయం 10:30" / "12 Dec, 10:30 AM").
String askodoxTimeWords(DateTime at, bool te) {
  const teMonths = ['జనవరి', 'ఫిబ్రవరి', 'మార్చి', 'ఏప్రిల్', 'మే', 'జూన్', 'జూలై', 'ఆగస్టు', 'సెప్టెంబర్', 'అక్టోబర్', 'నవంబర్', 'డిసెంబర్'];
  const enMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h12 = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final mm = at.minute.toString().padLeft(2, '0');
  if (te) {
    final part = at.hour < 12 ? 'ఉదయం' : (at.hour < 16 ? 'మధ్యాహ్నం' : (at.hour < 19 ? 'సాయంత్రం' : 'రాత్రి'));
    return '${at.day} ${teMonths[at.month - 1]}, $part $h12:$mm';
  }
  return '${at.day} ${enMonths[at.month - 1]}, $h12:$mm ${at.hour < 12 ? 'AM' : 'PM'}';
}
