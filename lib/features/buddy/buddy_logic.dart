/// The talking friend's rules (owner 2026-12-12, docs/designs/askodox-buddy). Pure: no Flutter, no phone.
///
/// Three ORIGINAL animals (never a copy of another app's character) and 'puppy' = Brownie, the owner's real dog (2026-12-17). The server makes the funny voice and the video
/// (backend/app/services/buddy.py); the lines below are the same words the server says (`LINES`), so the bubble shows
/// them even with no net or no voice engine (backend test `test_dart_lines_match_the_server`).
library;

const askodoxBuddyAnimals = <String>['chick', 'calf', 'puppy', 'elephant'];
const askodoxBuddyPoses = <String>['idle', 'talk', 'eat', 'laugh', 'sleepy', 'cheer'];
const askodoxBuddyModes = <String>['fun', 'shop', 'kids'];

/// The picture file served by `/api/app-files/<name>` (backend app_files.BUDDY_FILES).
/// -v2 of the puppy = photos of Brownie himself; -v1 was a drawn puppy (older apps).
String askodoxBuddyPicture(String animal, String pose) => 'buddy-$animal-$pose-${animal == askodoxBrownie ? 'v2' : 'v1'}.webp';

/// Brownie is a real dog: he moves in short video loops (`brownie_face.dart`), the others are pictures.
const askodoxBrownie = 'puppy';

/// What shows while a picture is still coming (or never comes).
const askodoxBuddyEmoji = <String, String>{'chick': '🐥', 'calf': '🐮', 'puppy': '🐶', 'elephant': '🐘'};

/// Default names (same as the server's `NAMES`); the person may rename.
const askodoxBuddyNames = <String, Map<String, String>>{
  'chick': {'te': 'టిట్టు', 'en': 'Tittu', 'hi': 'टिट्टू'},
  'calf': {'te': 'గోలు', 'en': 'Golu', 'hi': 'गोलू'},
  'puppy': {'te': 'బ్రౌనీ', 'en': 'Brownie', 'hi': 'ब्राउनी'},
  'elephant': {'te': 'గజ్జు', 'en': 'Gajju', 'hi': 'गज्जू'},
};

const askodoxBuddyKinds = <String, Map<String, String>>{
  'chick': {'te': 'కోడిపిల్ల', 'en': 'Chick', 'hi': 'चूज़ा'},
  'calf': {'te': 'దూడ', 'en': 'Calf', 'hi': 'बछड़ा'},
  'puppy': {'te': 'బ్రౌనీ', 'en': 'Brownie', 'hi': 'ब्राउनी'},
  'elephant': {'te': 'ఏనుగు పిల్ల', 'en': 'Baby elephant', 'hi': 'हाथी का बच्चा'},
};

class AskodoxBuddyFood {
  const AskodoxBuddyFood(this.emoji, this.te, this.en, this.hi, {this.clip = ''});
  final String emoji, te, en, hi;

  /// Brownie really eats it: the video that plays before the "yum" ('' = the eating picture).
  final String clip;
  String say(String lang) => lang == 'te' ? te : (lang == 'hi' ? hi : en);
}

const askodoxBuddyFoods = <String, List<AskodoxBuddyFood>>{
  'chick': [
    AskodoxBuddyFood('🌾', 'గింజలు', 'Grains', 'दाने'),
    AskodoxBuddyFood('🍉', 'పుచ్చకాయ', 'Watermelon', 'तरबूज़'),
    AskodoxBuddyFood('🌽', 'మొక్కజొన్న', 'Corn', 'मक्का'),
  ],
  'calf': [
    AskodoxBuddyFood('🌿', 'పచ్చగడ్డి', 'Green grass', 'हरी घास'),
    AskodoxBuddyFood('🥛', 'పాలు', 'Milk', 'दूध'),
    AskodoxBuddyFood('🍌', 'అరటిపండు', 'Banana', 'केला'),
  ],
  'puppy': [
    AskodoxBuddyFood('🍪', 'బిస్కెట్', 'Biscuit', 'बिस्कुट', clip: 'biscuit'),
    AskodoxBuddyFood('🥛', 'పాలు', 'Milk', 'दूध', clip: 'milk'),
    AskodoxBuddyFood('🍚', 'అన్నం', 'Rice', 'चावल', clip: 'rice'),
    AskodoxBuddyFood('🍗', 'చికెన్', 'Chicken', 'चिकन', clip: 'chicken'),
  ],
  'elephant': [
    AskodoxBuddyFood('🍌', 'అరటిపండు', 'Banana', 'केला'),
    AskodoxBuddyFood('🎋', 'చెరకు', 'Sugarcane', 'गन्ना'),
    AskodoxBuddyFood('🍉', 'పుచ్చకాయ', 'Watermelon', 'तरबूज़'),
  ],
};

/// The server's fixed lines, word for word (backend/app/services/buddy.py LINES).
const askodoxBuddyLines = <String, Map<String, String>>{
  'hello': {
    'te': 'హాయ్! నాతో మాట్లాడు. పాట పాడమను, పాడి వినిపిస్తాను!',
    'en': 'Hi! Talk to me. Ask me for a song, and I will sing it!',
    'hi': 'हाय! मुझसे बात करो। गाना माँगो, मैं गाकर सुनाऊँगी!',
  },
  'yum': {'te': 'ఆహా, చాలా రుచిగా ఉంది!', 'en': 'Yum, that was tasty!', 'hi': 'वाह, बहुत स्वादिष्ट था!'},
  'full': {
    'te': 'కడుపు నిండిపోయింది! కాసేపు ఆగి తింటాను.',
    'en': 'My tummy is full! I will eat a little later.',
    'hi': 'पेट भर गया! थोड़ी देर बाद खाऊँगा।',
  },
  'giggle1': {'te': 'హీ హీ! గిలిగింతగా ఉంది!', 'en': 'Hee hee! That tickles!', 'hi': 'ही ही! गुदगुदी हो रही है!'},
  'giggle2': {'te': 'హహహ! అయ్యో, ఆగు ఆగు!', 'en': 'Ha ha ha! Oh, wait wait!', 'hi': 'हा हा हा! अरे, रुको रुको!'},
  'giggle3': {
    'te': 'హహహహ! నవ్వి నవ్వి కడుపు నొప్పి వచ్చింది!',
    'en': 'Ha ha ha ha! I laughed so much my tummy hurts!',
    'hi': 'हा हा हा हा! हँस हँस के पेट दुख गया!',
  },
  'enough': {
    'te': 'చాలు చాలు! కొంచెం ఊపిరి తీసుకోనివ్వు.',
    'en': 'Enough, enough! Let me catch my breath.',
    'hi': 'बस बस! थोड़ा साँस लेने दो।',
  },
  'pat': {
    'te': 'హాయిగా ఉంది! ఇంకా కొంచెం నిమురు.',
    'en': 'That feels so nice! A little more, please.',
    'hi': 'बहुत अच्छा लग रहा है! थोड़ा और सहलाओ।',
  },
  'morning': {
    'te': 'శుభోదయం! ఈ రోజు నాకు ఏమైనా తినిపిస్తావా?',
    'en': 'Good morning! Will you give me something to eat today?',
    'hi': 'सुप्रभात! आज मुझे कुछ खिलाओगे?',
  },
  'tired': {
    'te': 'ఈ రోజు చాలా మాట్లాడాను, గొంతు అలసిపోయింది! బిస్కెట్ పెట్టు, తల నిమురు. రేపు మళ్ళీ పాడతాను.',
    'en': 'I talked so much today, my throat is tired! Feed me, stroke me. I will sing again tomorrow.',
    'hi': 'आज मैंने बहुत बातें कीं, गला थक गया! बिस्कुट खिलाओ, सिर सहलाओ। कल फिर गाऊँगी।',
  },
  'rest': {
    'te': 'చాలా సేపు ఆడాం! ఇప్పుడు కళ్ళకు కాస్త విశ్రాంతి ఇద్దాం.',
    'en': 'We played a long time! Let us rest our eyes for a while.',
    'hi': 'बहुत देर खेल लिया! अब आँखों को थोड़ा आराम देते हैं।',
  },
  'bye': {'te': 'మళ్ళీ రా! బై బై!', 'en': 'Come back soon! Bye bye!', 'hi': 'फिर आना! बाय बाय!'},
};

/// te / hi / en; every other language hears and reads English (said honestly in the design).
String askodoxBuddyLang(String code) => code == 'te' || code == 'hi' ? code : 'en';

String askodoxBuddyLine(String line, String lang) =>
    askodoxBuddyLines[line]?[askodoxBuddyLang(lang)] ?? askodoxBuddyLines[line]?['en'] ?? '';

String askodoxBuddyDefaultName(String animal, String lang) =>
    askodoxBuddyNames[animal]?[askodoxBuddyLang(lang)] ?? askodoxBuddyNames['chick']![askodoxBuddyLang(lang)]!;

// --- belly -----------------------------------------------------------------------------------------------------

const askodoxBuddyBellyStart = 60;
const askodoxBuddyBellyFloor = 20;
const askodoxBuddyBellyPerFood = 25;

/// The belly now: down 4 an hour from the last time it was set, never below 20 (it never "starves", never nags).
int askodoxBuddyBellyNow(int belly, DateTime? setAt, DateTime now) {
  if (setAt == null) return belly.clamp(0, 100);
  final hours = now.difference(setAt).inMinutes ~/ 60;
  if (hours <= 0) return belly.clamp(0, 100);
  if (belly <= askodoxBuddyBellyFloor) return belly.clamp(0, 100);
  final down = belly - hours * 4;
  return (down < askodoxBuddyBellyFloor ? askodoxBuddyBellyFloor : down).clamp(0, 100);
}

class AskodoxBuddyFeed {
  const AskodoxBuddyFeed(this.belly, this.full, this.ate);
  final int belly;
  final bool full; // stays full until the belly goes under 80
  final bool ate;
}

/// One food: +25 up to 100. At 100 it is full and says so; it eats again only after the belly is under 80.
AskodoxBuddyFeed askodoxBuddyFeed(int belly, bool full) {
  final stillFull = full && belly >= 80;
  if (stillFull || belly >= 100) return AskodoxBuddyFeed(belly, true, false);
  final next = (belly + askodoxBuddyBellyPerFood).clamp(0, 100);
  return AskodoxBuddyFeed(next, next >= 100, true);
}

// --- tickle ----------------------------------------------------------------------------------------------------

/// Taps close together (2 s) laugh more each time; the 6th asks for a rest (5 s, taps ignored).
class AskodoxBuddyTickle {
  DateTime? _last;
  DateTime? _restUntil;
  int _streak = 0;

  /// The line to say for this tap, or null when it is resting.
  String? tap(DateTime now) {
    if (_restUntil != null && now.isBefore(_restUntil!)) return null;
    if (_last == null || now.difference(_last!) > const Duration(seconds: 2)) _streak = 0;
    _last = now;
    _streak += 1;
    if (_streak >= 6) {
      _streak = 0;
      _restUntil = now.add(const Duration(seconds: 5));
      return 'enough';
    }
    return _streak <= 2 ? 'giggle1' : (_streak <= 4 ? 'giggle2' : 'giggle3');
  }
}

// --- the mouth -------------------------------------------------------------------------------------------------

/// The level (0..1) at a playback position, from the server's levels every [stepMs].
double askodoxBuddyLevelAt(List<double> levels, int positionMs, {int stepMs = 60}) {
  if (levels.isEmpty || positionMs < 0) return 0;
  final index = positionMs ~/ stepMs;
  return index < levels.length ? levels[index] : 0;
}

/// How tall the picture stands while talking (a gentle squash and stretch; the poses are not frame-aligned, so the
/// mouth is shown by the talk pose + this bounce, never by swapping pictures every 60 ms).
double askodoxBuddyStretch(double level) => 1.0 + 0.06 * level.clamp(0, 1) - 0.02;

/// Her lips rest only when the voice has really stopped: the small gaps between words never freeze her.
const askodoxBrownieLipsRest = Duration(milliseconds: 300);

/// Under this her voice is silent.
const askodoxBrownieVoiceFloor = 0.06;

/// Acts that go on as long as the sound does (their video repeats).
const askodoxBrownieGoesOn = {'sing', 'speech', 'dance'};

/// "I make the music, you dance": the sound the mic hears, as dancing or standing still. Knocks and claps have gaps, so she
/// goes on for 700 ms after each; 12 s of quiet (or a minute in all) ends it. Nothing is kept or sent.
class AskodoxBrownieMusic {
  AskodoxBrownieMusic({this.quiet = 1200});

  /// Mic amplitude (0..32767) under which it is only the room.
  final int quiet;
  Duration? _heard;

  /// true = dance, false = stand still, null = over.
  bool? hear(int amplitude, Duration at) {
    if (amplitude >= quiet) _heard = at;
    if (at >= const Duration(seconds: 60) || at - (_heard ?? Duration.zero) >= const Duration(seconds: 12)) return null;
    return _heard != null && at - _heard! <= const Duration(milliseconds: 700);
  }
}

// --- the friend's name -----------------------------------------------------------------------------------------

final _digits = RegExp(r'[0-9०-९౦-౯]');
final _link = RegExp(r'(https?://|www\.|\.com|\.in\b|@)', caseSensitive: false);

/// A name the person typed: no digits or links, at most 16 letters (counted as the person sees them). Empty = keep
/// the default name.
String askodoxBuddyCleanName(String typed) {
  var text = typed.replaceAll(_digits, '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
  if (_link.hasMatch(text)) return '';
  final letters = _graphemes(text);
  if (letters.length > 16) text = letters.take(16).join().trim();
  return text;
}

/// Letters as the eye sees them: a base letter with its vowel signs / virama / joiner marks stays one letter.
List<String> _graphemes(String text) {
  final out = <String>[];
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    final mark = (rune >= 0x0900 && rune <= 0x0903) || (rune >= 0x093A && rune <= 0x094F) ||
        (rune >= 0x0951 && rune <= 0x0957) || (rune >= 0x0962 && rune <= 0x0963) ||
        (rune >= 0x0C00 && rune <= 0x0C04) || (rune >= 0x0C3C && rune <= 0x0C56) ||
        (rune >= 0x0C62 && rune <= 0x0C63) || rune == 0x200C || rune == 0x200D;
    final afterVirama = out.isNotEmpty && (out.last.endsWith('्') || out.last.endsWith('్'));
    if (out.isNotEmpty && (mark || afterVirama)) {
      out[out.length - 1] = out.last + ch;
    } else {
      out.add(ch);
    }
  }
  return out;
}

// --- money came in ---------------------------------------------------------------------------------------------

class AskodoxBuddyCheer {
  const AskodoxBuddyCheer(this.amountPaise, this.atMs);
  final int amountPaise;
  final int atMs;
}

/// The newest money that really CAME IN on this phone in the last 5 minutes and is newer than [lastCheeredMs]. Never a
/// doubt, a notice, a test, a summary line or money moved to a shop. The friend only smiles: the payment voice already
/// spoke (one payment = one voice).
AskodoxBuddyCheer? askodoxBuddyCheerFrom(List<Map<String, Object?>> events, int lastCheeredMs, int nowMs) {
  AskodoxBuddyCheer? best;
  for (final event in events) {
    if (event['direction'] != 'in') continue;
    final amount = (event['amount_paise'] as num?)?.toInt() ?? 0;
    final at = (event['at_ms'] as num?)?.toInt() ?? 0;
    if (amount <= 0 || at <= lastCheeredMs || nowMs - at > 5 * 60 * 1000 || at > nowMs + 60000) continue;
    if (event['excluded'] == true || event['test'] == true || event['from_summary'] == true) continue;
    if (event['moved_to_shop'] == true || event['kind'] == 'info') continue;
    final doubt = event['doubt'];
    if (doubt != null && doubt != false && doubt != '') continue;
    if (best == null || at > best.atMs) best = AskodoxBuddyCheer(amount, at);
  }
  return best;
}

/// The newest "came in" time in the list (the first look only records it, so old money never cheers).
int askodoxBuddyNewestIn(List<Map<String, Object?>> events) {
  var newest = 0;
  for (final event in events) {
    final at = (event['at_ms'] as num?)?.toInt() ?? 0;
    if (event['direction'] == 'in' && at > newest) newest = at;
  }
  return newest;
}

/// "₹1,25,000" (Indian grouping, rupees only).
String askodoxBuddyRupees(int paise) {
  final rupees = (paise / 100).round().toString();
  if (rupees.length <= 3) return '₹$rupees';
  final last3 = rupees.substring(rupees.length - 3);
  var rest = rupees.substring(0, rupees.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${parts.join(',')},$last3';
}

String askodoxBuddyCheerWords(int paise, String lang) {
  final amount = askodoxBuddyRupees(paise);
  switch (askodoxBuddyLang(lang)) {
    case 'te':
      return '$amount వచ్చాయి!';
    case 'hi':
      return '$amount आए!';
    default:
      return '$amount came in!';
  }
}

// --- morning hello ---------------------------------------------------------------------------------------------

String askodoxBuddyDay(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

/// Once a day, from 5 am, only after the person picked a friend and never after they said stop.
bool askodoxBuddyHelloDue(DateTime now, {required bool picked, required bool off, required String lastDay}) =>
    picked && !off && now.hour >= 5 && lastDay != askodoxBuddyDay(now);

/// Kids mode: after 20 minutes of play the friend suggests a rest (once per visit).
const askodoxBuddyKidsRest = Duration(minutes: 20);
