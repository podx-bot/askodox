/// Words that ask to MAKE something to look at (owner 2026-12-03, phone test 21:57): a poster / photo / design /
/// price list ask is NEVER a quick bill and NEVER a shop menu card. Twin of `backend/app/services/make_intent.py`;
/// both run `test/fixtures/make_intent_cases.json` -- change the two together.
library;

final RegExp _visualWords = RegExp(
  r'పోస్టర్|పోస్టరు|ఫోటో|ఫొటో|ఫ్లయర్|బ్యానర్|డిజైన్|లోగో|బొమ్మ|చిత్రం|ఇమేజ్|పిక్చర్|యాడ్|ప్రకటన|వాట్సాప్\s*స్టేటస్|స్టేటస్\s*పెట్ట|స్టిక్కర్|వీడియో|రీల్|'
  r'బోర్డు|బోర్డ్|మెనూ\s*కార్డ్|మెనూ\s*కార్డు|విజిటింగ్\s*కార్డ్|ఆహ్వాన|ఇన్విటేషన్|టెంప్లేట్|ధరల\s*పట్టిక|ధరల\s*లిస్ట్|రేట్\s*లిస్ట్|రేటు\s*లిస్ట్|రేట్ల\s*లిస్ట్|'
  r'\bposter|\bphoto|\bpic\b|\bpics\b|\bflyer|\bbanner|\bdesign|\blogo\b|\bimage|\bpicture|\bad\b|\badvert|'
  r'\bwhats\s*app\s*status|\bwa\s*status|\bsticker|\bvideo|\breel|\bmenu\s*card|\bvisiting\s*card|\binvitation|\binvite\b|'
  r'\btemplate|\bthumbnail|\bbrochure|\bpamphlet|\bprice\s*list|\brate\s*list|\brate\s*card|\bprice\s*board|'
  r'\bpostar|\bdizain|\bfoto\b|'
  r'पोस्टर|फोटो|फ़ोटो|डिज़ाइन|डिजाइन|बैनर|लोगो|तस्वीर|चित्र|इमेज|वीडियो|रील|विज्ञापन|मेनू\s*कार्ड|रेट\s*लिस्ट|भाव\s*सूची',
  caseSensitive: false,
);

final RegExp _makeWords = RegExp(
  r'తయారు|తయార్|చేసి\s*ఇవ్వు|చేసివ్వు|గీయి|గీసి|డిజైన్\s*చేయి|'
  r'\bmake\b|\bcreate\b|\bdraw\b|\bgenerate\b|\bdesign\b|\btayaru\b|\btayar\b|\bbanao\b|\bbana\s*do\b|'
  r'बनाओ|बना\s*दो|बनाइए|बनाना|तैयार|डिज़ाइन\s*करो',
  caseSensitive: false,
);

final RegExp _billWords = RegExp(
  r'\bbill\b|\binvoice\b|\breceipt\b|బిల్లు|బిల్|రసీదు|बिल|रसीद|\bhisab\b|हिसाब|లెక్క|\blekka\b|'
  r'మొత్తం|టోటల్|\btotal\b|\bsum\b|ఎంత|\bentha\b|\benta\b|कितना|कुल',
  caseSensitive: false,
);

/// The words name something to LOOK at (poster, photo, design, price list ...): no shop menu card, no quick bill.
bool askodoxAsksVisual(String text) => _visualWords.hasMatch(text);

/// A visual word, or a making verb (తయారు చేయి / make / बनाओ) without a bill / sum word: the quick bill steps aside
/// ("బిల్లు తయారు చేయి: చికెన్ 2 kg 440" is still a bill).
bool askodoxWantsCreation(String text) {
  if (text.trim().isEmpty) return false;
  if (askodoxAsksVisual(text)) return true;
  return _makeWords.hasMatch(text) && !_billWords.hasMatch(text);
}
