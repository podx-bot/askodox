/// ONE language for the whole ASKODOX conversation (replies, result
/// headings, card actions, warnings) -- universal for every supported
/// language, never a Telugu-only rule.
///
/// * Preferred Language chosen in Settings -> always that language.
/// * Automatic -> the language the customer is actually using, detected
///   from the script of their messages, and kept (sticky) through results,
///   follow-ups, role changes, navigation and restarts. Short Latin replies
///   ("yes", "show me", "43 inch", brand names) never flip it to English;
///   only a real English sentence or an explicit request does.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/app_settings_provider.dart';
import 'romanized_language_tables.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';

/// Unicode block -> language (the catalog's languages; a shared script maps
/// to its most common language unless the user picks another explicitly).
const _scripts = <(int, int, String)>[
  (0x0C00, 0x0C7F, 'te'),
  (0x0900, 0x097F, 'hi'),
  (0x0980, 0x09FF, 'bn'),
  (0x0A00, 0x0A7F, 'pa'),
  (0x0A80, 0x0AFF, 'gu'),
  (0x0B00, 0x0B7F, 'or'),
  (0x0B80, 0x0BFF, 'ta'),
  (0x0C80, 0x0CFF, 'kn'),
  (0x0D00, 0x0D7F, 'ml'),
  (0x0600, 0x06FF, 'ur'),
  (0xABC0, 0xABFF, 'mni'),
  (0x1C50, 0x1C7F, 'sat'),
];

/// The language a message is written in by script, or null for
/// Latin/digits-only text (English OR transliterated Indian languages).
String? askodoxScriptLanguage(String text) {
  final counts = <String, int>{};
  for (final rune in text.runes) {
    for (final (from, to, code) in _scripts) {
      if (rune >= from && rune <= to) {
        counts[code] = (counts[code] ?? 0) + 1;
        break;
      }
    }
  }
  if (counts.isEmpty) return null;
  return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

String? askodoxExplicitLanguageSwitch(String message) {
  final lower = message.toLowerCase();
  if (RegExp(r'\b(?:automatic|auto mode|back to automatic|default language)\b', caseSensitive: false).hasMatch(lower)) {
    return 'auto';
  }
  if (RegExp(r'\b(?:tenglish|ten-?glish|telugu[ -]?english)\b', caseSensitive: false).hasMatch(lower)) {
    return 'te';
  }
  for (final entry in _explicitSwitch.entries) {
    if (entry.key.hasMatch(message)) return entry.value;
  }
  return null;
}

final _explicitSwitch = <RegExp, String>{
  RegExp(r'\b(in|reply in|speak in|talk in|switch to)\s+english\b|\benglish\s*(lo|me|mein)\b', caseSensitive: false): 'en',
  RegExp(r'\b(in|reply in|speak in|switch to)\s+telugu\b|\btelugu\s*lo\b|తెలుగులో', caseSensitive: false): 'te',
  RegExp(r'\b(in|reply in|speak in|switch to)\s+hindi\b|\bhindi\s*(me|mein)\b|हिंदी में', caseSensitive: false): 'hi',
  RegExp(r'\b(in|reply in|speak in|switch to)\s+tamil\b|தமிழில்', caseSensitive: false): 'ta',
  RegExp(r'\b(in|reply in|speak in|switch to)\s+kannada\b|ಕನ್ನಡದಲ್ಲಿ', caseSensitive: false): 'kn',
  RegExp(r'\b(in|reply in|speak in|switch to)\s+odia\b|ଓଡ଼ିଆରେ', caseSensitive: false): 'or',
};

/// Indian languages typed in English letters ("naku TV kavali", "mujhe AC chahiye", "e sms akadi unchi vachidhi").
/// The SAME table and scoring as the backend (`romanized_language.py`): a table word = 2 points, a typical ending
/// on a 4+ letter non-English word = 1 point; 3+ points (one word alone is not enough) and more than any other wins; a real English
/// sentence with one Indian-looking word stays English. Universal, never a per-language special case.
Map<String, int> askodoxRomanizedScores(String message) {
  final words = RegExp(r'[a-z]+').allMatches(message.toLowerCase()).map((m) => m.group(0)!).toList();
  final out = <String, int>{};
  for (final entry in askodoxRomanizedWords.entries) {
    final endings = askodoxRomanizedEndings[entry.key] ?? const <String>[];
    var total = 0;
    for (final word in words) {
      if (entry.value.contains(word)) {
        total += 2;
      } else if (word.length >= 4 && !askodoxRomanizedEnglish.contains(word) && endings.any(word.endsWith)) {
        total += 1;
      }
    }
    if (total > 0) out[entry.key] = total;
  }
  return out;
}

String? askodoxRomanizedLanguage(String message) {
  final found = askodoxRomanizedScores(message);
  if (found.isEmpty) return null;
  // Same order as the backend's table when points are equal.
  final ranked = found.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final best = ranked.first;
  if (best.value < 3 || (ranked.length > 1 && ranked[1].value == best.value)) return null;
  final english = RegExp(r'[a-z]+')
      .allMatches(message.toLowerCase())
      .where((m) => askodoxRomanizedEnglish.contains(m.group(0)))
      .length;
  if (english >= 4 && english * 2 > best.value * 3) return null;
  return best.key;
}

/// Native script first, then romanized; null when the message gives no language signal.
String? askodoxDetectLanguage(String message) => askodoxScriptLanguage(message) ?? askodoxRomanizedLanguage(message);

/// The conversation language after [message], given the [current] one.
String askodoxNextConversationLanguage({required String current, required String message}) {
  final explicit = askodoxExplicitLanguageSwitch(message);
  if (explicit != null && explicit != 'auto') return explicit;
  final script = askodoxScriptLanguage(message);
  if (script != null) return script;
  final romanized = askodoxRomanizedLanguage(message);
  if (romanized != null) return romanized;
  return _isEnglishSentence(message) ? 'en' : current;
}

/// Latin-only: a short answer, number, brand or command says nothing about the language;
/// a real English sentence (5+ words) means the customer writes English.
bool _isEnglishSentence(String message) =>
    message.trim().split(RegExp(r'\s+')).where((w) => RegExp(r'[A-Za-z]{2,}').hasMatch(w)).length >= 5;

/// The language a message shows by itself (script, romanized, a real English sentence); null for "yes", "500", a brand.
String? askodoxShownLanguage(String message) =>
    askodoxScriptLanguage(message) ?? askodoxRomanizedLanguage(message) ?? (_isEnglishSentence(message) ? 'en' : null);

/// The ONE language of an answer and everything drawn with it (card headings, buttons, notes): the language of the
/// question it answers, so an earlier answer never changes when the person writes in another language later.
/// [asked] = the person's messages up to that answer, oldest first. A chosen language ([locked]) always wins.
String askodoxAnswerLanguage(Iterable<String> asked, {required String current, bool locked = false}) {
  if (locked) return current;
  for (final message in asked.toList().reversed) {
    final shown = askodoxShownLanguage(message);
    if (shown != null) return shown;
  }
  return current;
}

final askodoxLanguageLockProvider = StateProvider<String?>((ref) => null);

/// The language the customer has actually written / spoken in this session
/// (script, romanized or a real English sentence). Null until one is seen.
final askodoxObservedLanguageProvider = StateProvider<String?>((ref) => null);

class AskodoxConversationLanguage extends StateNotifier<String> {
  AskodoxConversationLanguage(this._ref) : super('en') {
    _restore();
  }

  final Ref _ref;
  static const _key = 'askodox.conversation.language.v1';
  static const _keyLock = 'askodox.conversation.language.lock.v1';

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      final lock = prefs.getString(_keyLock);
      if (!mounted) return;
      if (saved != null && saved.isNotEmpty) state = saved;
      if (lock != null && lock.isNotEmpty) {
        _ref.read(askodoxLanguageLockProvider.notifier).state = lock;
        if (state != lock) state = lock;
      }
    } catch (_) {}
  }

  /// Observe the customer's message. Explicit language requests create a
  /// persistent lock; Automatic releases it. Incidental STT text can never
  /// override a lock.
  Future<void> observe(String message) async {
    final prefs = await SharedPreferences.getInstance();
    final explicit = askodoxExplicitLanguageSwitch(message);
    if (explicit == 'auto') {
      _ref.read(askodoxLanguageLockProvider.notifier).state = null;
      await prefs.remove(_keyLock);
      return;
    }
    if (explicit != null) {
      _ref.read(askodoxLanguageLockProvider.notifier).state = explicit;
      if (state != explicit) state = explicit;
      await prefs.setString(_keyLock, explicit);
      await prefs.setString(_key, explicit);
      return;
    }

    final lock = _ref.read(askodoxLanguageLockProvider);
    if (lock != null && lock.isNotEmpty) {
      if (state != lock) state = lock;
      return;
    }

    final next = askodoxNextConversationLanguage(current: state, message: message);
    // A message that shows its own language (not "yes", a number or a brand)
    // decides the reply language over a UI preference (APK 1316: Telugu
    // speech got English replies because the app UI was set to English).
    // An English sentence counts even when the stored language is already 'en' (its default): phone test 2026-12-15,
    // a Telugu app + an English question gave an English reply inside Telugu headings and buttons.
    final shown = askodoxShownLanguage(message);
    if (shown != null) _ref.read(askodoxObservedLanguageProvider.notifier).state = shown;
    if (next == state) return;
    state = next;
    await prefs.setString(_key, next);
  }

  /// An explicit choice outside the chat (the header language menu): the
  /// same persistent lock as "reply in Telugu", so the header, the replies
  /// and voice all follow ONE language. [code] 'auto' releases the lock.
  Future<void> lockTo(String code) async {
    if (code == 'auto') {
      _ref.read(askodoxLanguageLockProvider.notifier).state = null;
    } else {
      _ref.read(askodoxLanguageLockProvider.notifier).state = code;
      if (state != code) state = code;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (code == 'auto') {
        await prefs.remove(_keyLock);
      } else {
        await prefs.setString(_keyLock, code);
        await prefs.setString(_key, code);
      }
    } catch (_) {}
  }
}

final askodoxConversationLanguageProvider =
    StateNotifierProvider<AskodoxConversationLanguage, String>((ref) => AskodoxConversationLanguage(ref));

/// One source of truth for reply language: an explicit lock (header choice,
/// "reply in Telugu") wins, then the language the customer actually uses in
/// this session, then the Settings UI locale, then the sticky conversation
/// language.
final askodoxReplyLanguageProvider = Provider<String>((ref) {
  final lock = ref.watch(askodoxLanguageLockProvider);
  if (lock != null && lock.isNotEmpty) return lock;
  final observed = ref.watch(askodoxObservedLanguageProvider);
  if (observed != null && observed.isNotEmpty) return observed;
  final preferred = ref.watch(appSettingsProvider).locale?.languageCode;
  if (preferred != null && preferred.isNotEmpty) return preferred;
  return ref.watch(askodoxConversationLanguageProvider);
});

/// Dynamic chat labels in every language the app ships translations for
/// (en, te, hi, or -- the same set as the app's l10n). Every other language
/// gets the English label put into its own words (app_words.dart).
String askodoxChatLabel(String key, String lang, {int count = 0}) {
  final own = _labels[lang]?[key];
  final value = own != null ? askodoxTalk(own) : askodoxLabelIn(lang, _labels['en']![key] ?? key);
  return value.replaceAll('{n}', '$count');
}

const _labels = <String, Map<String, String>>{
  'en': {
    'video_study_ask': 'Ask ASKODOX about this video',
    'found': 'Found {n} options',
    'found_pick': 'Found {n} options — pick one to continue',
    'no_local': 'No local match yet',
    'online': 'Online options',
    'refer': 'Know someone? Refer',
    'join': 'Seller or provider? Join ASKODOX',
    'send_request': 'Send request',
    'details': 'Details',
    'chat': 'Chat',
    'view': 'View',
    'open': 'Open',
    'compare': 'Compare',
    'directions': 'Directions',
    'save': 'Save',
    'saved': 'Saved',
    'share': 'Share',
    'try_on': 'Try it',
    'copied': 'Copied -- paste it anywhere to share.',
    'local_vs_online': 'Nearby vs online',
    'nearby_from': 'Nearby price from',
    'online_from': 'Online price from',
    'no_price': 'price on request',
    'price_unverified': 'Price not verified',
    'partner': 'Partner stores',
    'attach_analyzing': 'Reading your attachment…',
    'attach_photo': 'Reading your photo…',
    'attach_video': 'Watching your video…',
    'attach_file': 'Reading your file…',
    'status_understand': 'Understanding…',
    'status_web': 'Checking the internet…',
    'status_think': 'Thinking it through…',
    'status_draw': 'Drawing the pictures…',
    'status_make_file': 'Making your file…',
    'status_skill': 'Making your skill…',
    'status_idea': 'Checking the business idea…',
    'status_video': 'Preparing your video…',
    'status_search': 'Searching for {s}…',
    'status_search_any': 'Searching…',
    'status_many': 'Searching {n} needs…',
    'status_picture': 'Making the picture…',
    'status_video_read': 'Looking in the video…',
    'status_sending': 'Sending…',
    'status_slow': 'still working',
    'attach_failed': 'The attachment could not be checked. It is still here -- try again.',
    'attach_partial': 'Some attachments could not be checked -- they are still here. The others were sent.',
    'attach_unsupported': 'ASKODOX cannot read this file type yet. Send a photo, short video, PDF, Word, Excel, CSV or text file.',
    'attach_too_large': 'This file is too large. Please send a smaller one.',
    'attach_unavailable': 'This type cannot be checked right now; nothing was checked.',
    'attach_permission': 'Allow camera / photos access for ASKODOX in phone settings, then try again.',
    'attach_open_failed': 'The file could not be opened. Please try again.',
    'attach_limit': 'You can attach up to 4 files at a time.',
    'attach_not_understood': 'ASKODOX could not read anything useful from this file. Try a clearer photo -- for a scanned page, send a photo of it.',
    'attach_video_too_large': 'This video is too long to read here. Please send a shorter clip (under 30 seconds).',
    'retry': 'Retry',
    'cancel': 'Cancel',
    'offers': '{n} offer(s)',
    'up_to': 'up to',
    'terms': 'Terms',
    'get_coupon': 'Get coupon',
    'your_code': 'Your code',
    'min_purchase': 'Min purchase',
    'pay_with': 'Pay with',
    'expires': 'Valid till',
    'verified': 'Verified',
    'instant_discount': 'instant discount',
    'discount': 'off',
    'coupon': 'coupon',
    'cashback': 'cashback',
    'credit': 'ASKODOX credit',
    'gift': 'free',
    'reward': 'reward',
    'benefit': 'benefit',
    'sign_in_to_claim': 'Sign in to get this coupon.',
    'already_claimed': 'You already have this benefit.',
    'offer_unavailable': 'This offer is not available now.',
    'offers_note': 'Offers apply only if the conditions are met. Check the terms before paying.',
    'scratch_title': 'You unlocked a reward',
    'scratch_hint': 'Scratch or tap to reveal',
    'scratch_done': 'Added to your rewards',
  },
  'te': {
    'video_study_ask': 'ఈ వీడియో గురించి ASKODOXని అడగండి',
    'found': '{n} ఎంపికలు దొరికాయి',
    'found_pick': '{n} ఎంపికలు దొరికాయి — ఒకటి ఎంచుకోండి',
    'no_local': 'ఇంకా స్థానిక ఫలితం లేదు',
    'online': 'ఆన్‌లైన్ ఎంపికలు',
    'refer': 'ఎవరైనా తెలుసా? సూచించండి',
    'join': 'మీరు సెల్లర్/ప్రొవైడరా? ASKODOXలో చేరండి',
    'send_request': 'రిక్వెస్ట్ పంపండి',
    'details': 'వివరాలు',
    'chat': 'చాట్',
    'view': 'చూడండి',
    'open': 'తెరవండి',
    'compare': 'పోల్చండి',
    'directions': 'దారి చూపించు',
    'save': 'సేవ్',
    'saved': 'సేవ్ అయింది',
    'share': 'షేర్',
    'try_on': 'ట్రై చేసి చూడు',
    'copied': 'కాపీ అయింది -- ఎక్కడైనా పేస్ట్ చేసి షేర్ చేయండి.',
    'local_vs_online': 'దగ్గరలో vs ఆన్‌లైన్',
    'nearby_from': 'దగ్గరలో',
    'online_from': 'ఆన్‌లైన్',
    'no_price': 'ధర అడగాలి',
    'price_unverified': 'ధర సరిచూడలేదు',
    'partner': 'భాగస్వామి స్టోర్లు',
    'attach_analyzing': 'మీ అటాచ్‌మెంట్ చదువుతున్నా…',
    'attach_photo': 'మీ ఫోటో చదువుతున్నా…',
    'attach_video': 'మీ వీడియో చూస్తున్నా…',
    'attach_file': 'మీ ఫైల్ చదువుతున్నా…',
    'status_understand': 'అర్థం చేసుకుంటున్నాను…',
    'status_web': 'ఇంటర్నెట్‌లో చూస్తున్నా…',
    'status_think': 'ఆలోచిస్తున్నా…',
    'status_draw': 'బొమ్మలు గీస్తున్నా…',
    'status_make_file': 'మీ ఫైల్ తయారు చేస్తున్నా…',
    'status_skill': 'మీ కోసం ఆటో పని సిద్ధం చేస్తున్నా…',
    'status_idea': 'బిజినెస్ ఆలోచన చూస్తున్నా…',
    'status_video': 'మీ వీడియో సిద్ధం చేస్తున్నా…',
    'status_search': "'{s}' కోసం వెతుకుతున్నా…",
    'status_search_any': 'వెతుకుతున్నా…',
    'status_many': '{n} అవసరాలు వెతుకుతున్నా…',
    'status_picture': 'బొమ్మ తయారు చేస్తున్నా…',
    'status_video_read': 'వీడియోలో చూస్తున్నా…',
    'status_sending': 'పంపుతున్నా…',
    'status_slow': 'ఇంకా పని జరుగుతోంది',
    'attach_failed': 'అటాచ్‌మెంట్‌ను విశ్లేషించలేకపోయాం. అది అలాగే ఉంది -- మళ్లీ ప్రయత్నించండి.',
    'attach_unsupported': 'ఈ ఫైల్ రకాన్ని ASKODOX ఇంకా చదవలేదు. ఫోటో, చిన్న వీడియో, PDF, Word, Excel, CSV లేదా టెక్స్ట్ పంపండి.',
    'attach_too_large': 'ఈ ఫైల్ చాలా పెద్దది. చిన్నది పంపండి.',
    'attach_unavailable': 'ఈ రకం విశ్లేషణ ప్రస్తుతం అందుబాటులో లేదు; ఏదీ విశ్లేషించలేదు.',
    'attach_permission': 'ఫోన్ సెట్టింగ్స్‌లో ASKODOXకి కెమెరా / ఫోటోల అనుమతి ఇవ్వండి, తర్వాత మళ్లీ ప్రయత్నించండి.',
    'attach_open_failed': 'ఫైల్ తెరవలేకపోయాం. మళ్లీ ప్రయత్నించండి.',
    'attach_limit': 'ఒకేసారి 4 ఫైల్స్ వరకు జత చేయవచ్చు.',
    'attach_not_understood': 'ఈ ఫైల్ నుండి ఉపయోగపడే సమాచారం చదవలేకపోయాం. స్పష్టమైన ఫోటో పంపండి -- స్కాన్ చేసిన పేజీ అయితే దాని ఫోటో పంపండి.',
    'attach_video_too_large': 'ఈ వీడియో చాలా పొడవుగా ఉంది. 30 సెకన్ల లోపు చిన్న క్లిప్ పంపండి.',
    'retry': 'మళ్లీ',
    'cancel': 'రద్దు',
    'offers': '{n} ఆఫర్(లు)',
    'up_to': 'గరిష్టం',
    'terms': 'నిబంధనలు',
    'get_coupon': 'కూపన్ పొందండి',
    'your_code': 'మీ కోడ్',
    'min_purchase': 'కనీస కొనుగోలు',
    'pay_with': 'చెల్లింపు',
    'expires': 'గడువు',
    'verified': 'సరిచూశాం',
    'instant_discount': 'తక్షణ తగ్గింపు',
    'discount': 'తగ్గింపు',
    'coupon': 'కూపన్',
    'cashback': 'క్యాష్‌బ్యాక్',
    'credit': 'ASKODOX క్రెడిట్',
    'gift': 'ఉచితం',
    'reward': 'రివార్డ్',
    'benefit': 'ప్రయోజనం',
    'sign_in_to_claim': 'ఈ కూపన్ కోసం సైన్ ఇన్ చేయండి.',
    'already_claimed': 'ఈ ప్రయోజనం ఇప్పటికే మీకు ఉంది.',
    'offer_unavailable': 'ఈ ఆఫర్ ఇప్పుడు లేదు.',
    'offers_note': 'నిబంధనలు సరిపోతేనే ఆఫర్లు వస్తాయి. కట్టే ముందు నిబంధనలు చూడండి.',
    'scratch_title': 'మీకు ఒక రివార్డ్ వచ్చింది',
    'scratch_hint': 'స్క్రాచ్ చేయండి లేదా తాకండి',
    'scratch_done': 'మీ రివార్డ్స్‌లో చేరింది',
  },
  'hi': {
    'video_study_ask': 'इस वीडियो के बारे में ASKODOX से पूछें',
    'found': 'कुल {n} विकल्प',
    'found_pick': 'कुल {n} विकल्प — एक चुनें',
    'no_local': 'अभी पास में कुछ नहीं मिला',
    'online': 'ऑनलाइन विकल्प',
    'refer': 'किसी को जानते हैं? रेफ़र करें',
    'join': 'सामान बेचते हैं या सर्विस देते हैं? ASKODOX से जुड़ें',
    'send_request': 'रिक्वेस्ट भेजें',
    'details': 'जानकारी',
    'chat': 'चैट',
    'view': 'देखें',
    'open': 'खोलें',
    'compare': 'तुलना करें',
    'directions': 'रास्ता',
    'save': 'सेव',
    'saved': 'सेव हुआ',
    'share': 'शेयर',
    'try_on': 'पहनकर देखें',
    'copied': 'कॉपी हो गया -- कहीं भी पेस्ट करके शेयर करें।',
    'local_vs_online': 'पास में या ऑनलाइन',
    'nearby_from': 'पास में',
    'online_from': 'ऑनलाइन',
    'no_price': 'दाम पूछें',
    'price_unverified': 'कीमत जाँची नहीं गई',
    'partner': 'पार्टनर स्टोर',
    'attach_analyzing': 'आपका अटैचमेंट पढ़ रहे हैं…',
    'attach_photo': 'आपकी फ़ोटो पढ़ी जा रही है…',
    'attach_video': 'आपका वीडियो देखा जा रहा है…',
    'attach_file': 'आपकी फ़ाइल पढ़ी जा रही है…',
    'status_understand': 'समझा जा रहा है…',
    'status_web': 'इंटरनेट पर देखा जा रहा है…',
    'status_think': 'जवाब सोचा जा रहा है…',
    'status_draw': 'तस्वीरें बनाई जा रही हैं…',
    'status_make_file': 'आपकी फ़ाइल बनाई जा रही है…',
    'status_skill': 'आपके लिए skill बनाई जा रही है…',
    'status_idea': 'बिज़नेस आइडिया जाँचा जा रहा है…',
    'status_video': 'आपका वीडियो तैयार किया जा रहा है…',
    'status_search': "'{s}' ढूँढा जा रहा है…",
    'status_search_any': 'ढूँढा जा रहा है…',
    'status_many': '{n} चीज़ें ढूँढी जा रही हैं…',
    'status_picture': 'तस्वीर बनाई जा रही है…',
    'status_video_read': 'वीडियो में देखा जा रहा है…',
    'status_sending': 'भेजा जा रहा है…',
    'status_slow': 'अभी काम चल रहा है',
    'attach_failed': 'अटैचमेंट पढ़ा नहीं जा सका। वह अभी भी यहीं है -- फिर कोशिश करें।',
    'attach_unsupported': 'ASKODOX इस तरह की फ़ाइल अभी नहीं पढ़ सकता। फ़ोटो, छोटा वीडियो, PDF, Word, Excel, CSV या टेक्स्ट भेजें।',
    'attach_too_large': 'यह फ़ाइल बहुत बड़ी है। छोटी फ़ाइल भेजें।',
    'attach_unavailable': 'इस तरह की फ़ाइल अभी नहीं पढ़ी जा सकती; कुछ भी पढ़ा नहीं गया।',
    'attach_permission': 'फ़ोन की सेटिंग में ASKODOX को कैमरा / फ़ोटो की अनुमति दें, फिर कोशिश करें।',
    'attach_open_failed': 'फ़ाइल नहीं खुल सकी। फिर कोशिश करें।',
    'attach_limit': 'एक बार में 4 तक फ़ाइलें जोड़ सकते हैं।',
    'attach_not_understood': 'इस फ़ाइल से काम की जानकारी नहीं पढ़ी जा सकी। साफ़ फ़ोटो भेजें -- स्कैन किया हुआ पेज हो तो उसकी फ़ोटो भेजें।',
    'attach_video_too_large': 'यह वीडियो यहाँ पढ़ने के लिए बहुत लंबा है। 30 सेकंड से छोटी क्लिप भेजें।',
    'retry': 'फिर से',
    'cancel': 'रद्द करें',
    'offers': '{n} ऑफ़र',
    'up_to': 'ज़्यादा से ज़्यादा',
    'terms': 'शर्तें',
    'get_coupon': 'कूपन लें',
    'your_code': 'आपका कोड',
    'min_purchase': 'कम से कम खरीद',
    'pay_with': 'पेमेंट',
    'expires': 'आख़िरी तारीख',
    'verified': 'जाँचा हुआ',
    'instant_discount': 'तुरंत छूट',
    'discount': 'छूट',
    'coupon': 'कूपन',
    'cashback': 'कैशबैक',
    'credit': 'ASKODOX क्रेडिट',
    'gift': 'मुफ़्त',
    'reward': 'इनाम',
    'benefit': 'फ़ायदा',
    'sign_in_to_claim': 'यह कूपन पाने के लिए साइन इन करें।',
    'already_claimed': 'यह फ़ायदा आपके पास पहले से है।',
    'offer_unavailable': 'यह ऑफ़र अभी उपलब्ध नहीं है।',
    'offers_note': 'ऑफ़र सिर्फ़ शर्तें पूरी होने पर मिलते हैं। पेमेंट से पहले शर्तें देखें।',
    'scratch_title': 'आपको एक इनाम मिला',
    'scratch_hint': 'स्क्रैच करें या टैप करें',
    'scratch_done': 'आपके इनामों में जुड़ गया',
  },
  'or': {
    'video_study_ask': 'ଏହି ଭିଡିଓ ବିଷୟରେ ASKODOXକୁ ପଚାରନ୍ତୁ',
    'found': '{n}ଟି ବିକଳ୍ପ ମିଳିଲା',
    'found_pick': '{n}ଟି ବିକଳ୍ପ ମିଳିଲା — ଗୋଟିଏ ବାଛନ୍ତୁ',
    'no_local': 'ଏପର୍ଯ୍ୟନ୍ତ ସ୍ଥାନୀୟ ବିକଳ୍ପ ନାହିଁ',
    'online': 'ଅନଲାଇନ୍ ବିକଳ୍ପ',
    'refer': 'କାହାକୁ ଜାଣନ୍ତି? ରେଫର୍ କରନ୍ତୁ',
    'join': 'ବିକ୍ରେତା/ସେବା ପ୍ରଦାନକାରୀ? ASKODOXରେ ଯୋଗ ଦିଅନ୍ତୁ',
    'send_request': 'ଅନୁରୋଧ ପଠାନ୍ତୁ',
    'details': 'ବିବରଣୀ',
    'chat': 'ଚାଟ୍',
    'view': 'ଦେଖନ୍ତୁ',
    'open': 'ଖୋଲନ୍ତୁ',
    'compare': 'ତୁଳନା କରନ୍ତୁ',
    'directions': 'ରାସ୍ତା',
    'save': 'ସେଭ',
    'saved': 'ସେଭ ହେଲା',
    'share': 'ସେୟାର',
    'try_on': 'ପିନ୍ଧି ଦେଖନ୍ତୁ',
    'copied': 'କପି ହେଲା -- ଯେକୌଣସି ସ୍ଥାନରେ ପେଷ୍ଟ କରି ସେୟାର କରନ୍ତୁ।',
    'local_vs_online': 'ପାଖରେ ବନାମ ଅନଲାଇନ',
    'nearby_from': 'ପାଖରେ',
    'online_from': 'ଅନଲାଇନ',
    'no_price': 'ଦାମ ପଚାରନ୍ତୁ',
    'price_unverified': 'ମୂଲ୍ୟ ଯାଞ୍ଚ ହୋଇନାହିଁ',
    'partner': 'ସହଯୋଗୀ ଷ୍ଟୋର୍',
    'attach_analyzing': 'ଆପଣଙ୍କ ଆଟାଚମେଣ୍ଟ ପଢୁଛୁ…',
    'attach_failed': 'ଆଟାଚମେଣ୍ଟ ବିଶ୍ଳେଷଣ ହୋଇପାରିଲା ନାହିଁ। ଏହା ଏଠାରେ ଅଛି -- ପୁଣି ଚେଷ୍ଟା କରନ୍ତୁ।',
    'attach_unsupported': 'ASKODOX ଏହି ଫାଇଲ ପ୍ରକାର ଏବେ ପଢିପାରେ ନାହିଁ। ଫଟୋ, ଛୋଟ ଭିଡିଓ, PDF, Word, Excel, CSV କିମ୍ବା ଟେକ୍ସଟ ପଠାନ୍ତୁ।',
    'attach_too_large': 'ଏହି ଫାଇଲ ବହୁତ ବଡ। ଛୋଟ ଫାଇଲ ପଠାନ୍ତୁ।',
    'attach_unavailable': 'ଏହି ପ୍ରକାରର ବିଶ୍ଳେଷଣ ଏବେ ଉପଲବ୍ଧ ନାହିଁ; କିଛି ବିଶ୍ଳେଷଣ ହୋଇନାହିଁ।',
    'attach_permission': 'ଫୋନ ସେଟିଂସରେ ASKODOX କୁ କ୍ୟାମେରା / ଫଟୋ ଅନୁମତି ଦିଅନ୍ତୁ, ତାପରେ ପୁଣି ଚେଷ୍ଟା କରନ୍ତୁ।',
    'attach_open_failed': 'ଫାଇଲ ଖୋଲିପାରିଲା ନାହିଁ। ପୁଣି ଚେଷ୍ଟା କରନ୍ତୁ।',
    'attach_limit': 'ଥରକେ 4ଟି ଫାଇଲ ପର୍ଯ୍ୟନ୍ତ ଯୋଡିପାରିବେ।',
    'attach_not_understood': 'ଏହି ଫାଇଲରୁ କାମର ତଥ୍ୟ ପଢିହେଲା ନାହିଁ। ସ୍ପଷ୍ଟ ଫଟୋ କିମ୍ବା ଅନ୍ୟ ଫାଇଲ ପଠାନ୍ତୁ।',
    'attach_video_too_large': 'ଏହି ଭିଡିଓ ବହୁତ ଲମ୍ବା। 30 ସେକେଣ୍ଡରୁ କମ ଛୋଟ କ୍ଲିପ ପଠାନ୍ତୁ।',
    'retry': 'ପୁଣି',
    'cancel': 'ବାତିଲ',
    'offers': '{n}ଟି ଅଫର୍',
    'up_to': 'ସର୍ବାଧିକ',
    'terms': 'ସର୍ତ୍ତାବଳୀ',
    'get_coupon': 'କୁପନ୍ ନିଅନ୍ତୁ',
    'your_code': 'ଆପଣଙ୍କ କୋଡ୍',
    'min_purchase': 'ସର୍ବନିମ୍ନ କ୍ରୟ',
    'pay_with': 'ଦେୟ',
    'expires': 'ବୈଧ ପର୍ଯ୍ୟନ୍ତ',
    'verified': 'ଯାଞ୍ଚିତ',
    'instant_discount': 'ତୁରନ୍ତ ରିହାତି',
    'discount': 'ରିହାତି',
    'coupon': 'କୁପନ୍',
    'cashback': 'କ୍ୟାସବ୍ୟାକ୍',
    'credit': 'ASKODOX କ୍ରେଡିଟ୍',
    'gift': 'ମାଗଣା',
    'reward': 'ପୁରସ୍କାର',
    'benefit': 'ଲାଭ',
    'sign_in_to_claim': 'ଏହି କୁପନ୍ ପାଇଁ ସାଇନ୍ ଇନ୍ କରନ୍ତୁ।',
    'already_claimed': 'ଏହି ଲାଭ ଆପଣଙ୍କ ପାଖରେ ଅଛି।',
    'offer_unavailable': 'ଏହି ଅଫର୍ ଏବେ ଉପଲବ୍ଧ ନାହିଁ।',
    'offers_note': 'ସର୍ତ୍ତ ପୂରଣ ହେଲେ ହିଁ ଅଫର୍ ଲାଗୁ ହୁଏ। ଦେୟ ପୂର୍ବରୁ ସର୍ତ୍ତାବଳୀ ଦେଖନ୍ତୁ।',
    'scratch_title': 'ଆପଣ ଏକ ପୁରସ୍କାର ପାଇଲେ',
    'scratch_hint': 'ସ୍କ୍ରାଚ୍ କରନ୍ତୁ କିମ୍ବା ଛୁଅନ୍ତୁ',
    'scratch_done': 'ଆପଣଙ୍କ ପୁରସ୍କାରରେ ଯୋଡାଗଲା',
  },
};
