import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_commands.dart';
import 'fast_bill_logic.dart';
import '../../core/i18n/app_words.dart';

/// The way the money of a delivery goes, beside the amount.
String askodoxDeliveryMoney(AskodoxJson r, bool te) {
  final there = askodoxPosInt(r['collect_paise']) > 0;
  if (!there) return te ? 'డబ్బు వచ్చింది' : 'paid';
  if (r['state'] != 'done') return askodoxWords(te, 'అక్కడ తీసుకోవాలి', 'collect there');
  return switch ('${r['money_mode']}') {
    'cash' => te ? '${r['rider']} దగ్గర క్యాష్ ఉంది' : askodoxFill('cash with {0}', [r['rider']]),
    'upi' => askodoxWords(te, 'UPI: మీ ఫోన్‌లో చూడండి', 'UPI: check your phone'),
    _ => askodoxWords(te, 'ముందే కట్టారు', 'already paid'),
  };
}

/// What is happening now, in one line.
String askodoxDeliveryLine(AskodoxJson r, bool te) {
  final rider = '${r['rider'] ?? ''}';
  final minutes = askodoxPosInt(r['minutes']);
  final soon = minutes > 0 ? (te ? ' · సుమారు $minutes ని.' : askodoxFill(' · about {0} min', [minutes])) : '';
  switch ('${r['state']}') {
    case 'asking':
      final asked = r['asking'] is List ? (r['asking'] as List).map((a) => '$a').take(3).join(', ') : '';
      return te ? '$askedని అడుగుతున్నాను' : askodoxFill('Asking {0}', [asked]);
    case 'given':
      return te ? '$rider తీసుకెళ్తున్నారు$soon' : askodoxFill('{0} is taking it{1}', [rider, soon]);
    case 'picked':
      return te ? '$rider దారిలో ఉన్నారు$soon' : askodoxFill('{0} is on the way{1}', [rider, soon]);
    case 'done':
      final from = DateTime.tryParse('${r['created_at'] ?? ''}'), to = DateTime.tryParse('${r['done_at'] ?? ''}');
      final took = from == null || to == null ? 0 : (to.difference(from).inSeconds / 60).ceil();
      return te
          ? ['డెలివరీ అయింది', if (rider.isNotEmpty) rider, if (took > 0) (took == 1 ? '1 నిమిషం' : '$took నిమిషాలు')].join(' · ')
          : ['Delivered', if (rider.isNotEmpty) rider, if (took > 0) '$took min'].join(' · ');
    default:
      return askodoxWords(te, 'మీ వాళ్ళు ఎవరూ ఖాళీగా లేరు', 'None of your people is free');
  }
}

/// "given:Raju": a change of it is news.
String askodoxDeliveryMark(AskodoxJson r) =>
    '${r['state']}:${r['state'] == 'asking' ? (r['asking'] is List ? (r['asking'] as List).join(',') : '') : '${r['rider'] ?? ''}'}';

/// What is said aloud when a delivery goes from [was] (a mark; null = it was not there) to [r]; null = nothing.
/// [outside] = the outside app to ask about when nobody is free ('' = no question), [install] = not on the phone yet.
String? askodoxDeliverySaid(String? was, AskodoxJson r, String language, {String outside = '', bool install = false}) {
  final rider = '${r['rider'] ?? ''}'.trim();
  String line(Map<String, String> of) => (of[language] ?? of['en']!).replaceAll('#', rider);
  switch ('${r['state']}') {
    case 'given':
    case 'picked':
      if (rider.isEmpty || was == 'given:$rider' || was == 'picked:$rider') return null;
      return line(_taking);
    case 'done':
      final paise = askodoxPosInt(r['collect_paise']);
      if (paise <= 0 || r['money_mode'] != 'cash' || rider.isEmpty) return line(_done);
      return '${line(_done)}. ${line(_cashWith).replaceAll('@', paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2))}';
    case 'nobody':
      return [line(_nobody), if (outside.isNotEmpty) askodoxOutsideAsk(outside, language, install: install)].join(' ');
  }
  return null;
}

const _taking = {
  'en': '# is taking the delivery',
  'te': '# తీసుకెళ్తున్నారు',
  'hi': '# डिलीवरी ले जा रहे हैं',
  'ta': '# டெலிவரிக்கு எடுத்துச் செல்கிறார்',
  'kn': '# ಡೆಲಿವರಿ ತೆಗೆದುಕೊಂಡು ಹೋಗುತ್ತಿದ್ದಾರೆ',
  'ml': '# ഡെലിവറിക്ക് പോകുന്നു',
  'mr': '# डिलिव्हरी घेऊन जात आहेत',
  'bn': '# ডেলিভারি নিয়ে যাচ্ছেন',
  'gu': '# ડિલિવરી લઈ જઈ રહ્યા છે',
  'pa': '# ਡਿਲੀਵਰੀ ਲੈ ਕੇ ਜਾ ਰਹੇ ਹਨ',
  'or': '# ଡେଲିଭରି ନେଇ ଯାଉଛନ୍ତି',
  'ur': '# ڈیلیوری لے جا رہے ہیں',
};

const _done = {
  'en': 'Delivered',
  'te': 'డెలివరీ అయింది',
  'hi': 'डिलीवरी हो गई',
  'ta': 'டெலிவரி ஆகிவிட்டது',
  'kn': 'ಡೆಲಿವರಿ ಆಯಿತು',
  'ml': 'ഡെലിവറി കഴിഞ്ഞു',
  'mr': 'डिलिव्हरी झाली',
  'bn': 'ডেলিভারি হয়ে গেছে',
  'gu': 'ડિલિવરી થઈ ગઈ',
  'pa': 'ਡਿਲੀਵਰੀ ਹੋ ਗਈ',
  'or': 'ଡେଲିଭରି ହୋଇଗଲା',
  'ur': 'ڈیلیوری ہو گئی',
};

const _cashWith = {
  'en': '# took @ rupees cash',
  'te': '# @ రూపాయలు క్యాష్ తీసుకున్నారు',
  'hi': '# ने @ रुपये कैश लिए',
  'ta': '# @ ரூபாய் ரொக்கமாக வாங்கினார்',
  'kn': '# @ ರೂಪಾಯಿ ನಗದು ತೆಗೆದುಕೊಂಡರು',
  'ml': '# @ രൂപ ക്യാഷ് വാങ്ങി',
  'mr': '# यांनी @ रुपये रोख घेतले',
  'bn': '# @ টাকা নগদ নিয়েছেন',
  'gu': '# એ @ રૂપિયા રોકડા લીધા',
  'pa': '# ਨੇ @ ਰੁਪਏ ਨਕਦ ਲਏ',
  'or': '# @ ଟଙ୍କା ନଗଦ ନେଲେ',
  'ur': '# نے @ روپے نقد لیے',
};

const _nobody = {
  'en': 'None of your people is free.',
  'te': 'మీ వాళ్ళు ఎవరూ ఖాళీగా లేరు.',
  'hi': 'आपके लोगों में से कोई खाली नहीं है।',
  'ta': 'உங்கள் ஆட்கள் யாரும் இப்போது ஃப்ரீயாக இல்லை.',
  'kn': 'ಈಗ ನಿಮ್ಮವರು ಯಾರೂ ಫ್ರೀ ಇಲ್ಲ.',
  'ml': 'നിങ്ങളുടെ ഡെലിവറിക്കാർ ആരും ഇപ്പോൾ ഒഴിവില്ല.',
  'mr': 'तुमच्याकडे आत्ता कोणीही मोकळे नाही.',
  'bn': 'আপনার কেউ খালি নেই।',
  'gu': 'તમારું કોઈ ખાલી નથી.',
  'pa': 'ਤੁਹਾਡਾ ਕੋਈ ਵੀ ਖਾਲੀ ਨਹੀਂ ਹੈ।',
  'or': 'ଆପଣଙ୍କ କେହି ଖାଲି ନାହାନ୍ତି।',
  'ur': 'آپ کا کوئی بھی خالی نہیں۔',
};

const _openApp = {
  'en': 'Shall I open #?',
  'te': '# తెరవనా?',
  'hi': '# खोलूँ?',
  'ta': '# திறக்கட்டுமா?',
  'kn': '# ತೆರೆಯಲೇ?',
  'ml': '# തുറക്കട്ടെ?',
  'mr': '# उघडू का?',
  'bn': '# খুলব?',
  'gu': '# ખોલું?',
  'pa': '# ਖੋਲ੍ਹਾਂ?',
  'or': '# ଖୋଲିବି କି?',
  'ur': '# کھولوں؟',
};

const _installApp = {
  'en': 'Shall I install #?',
  'te': '# ఇన్‌స్టాల్ చేయనా?',
  'hi': '# इंस्टॉल करूँ?',
  'ta': '# இன்ஸ்டால் செய்யட்டுமா?',
  'kn': '# ಇನ್‌ಸ್ಟಾಲ್ ಮಾಡಲೇ?',
  'ml': '# ഇൻസ്റ്റാൾ ചെയ്യട്ടെ?',
  'mr': '# इन्स्टॉल करू का?',
  'bn': '# ইনস্টল করব?',
  'gu': '# ઇન્સ્ટોલ કરું?',
  'pa': '# ਇੰਸਟਾਲ ਕਰਾਂ?',
  'or': '# ଇନଷ୍ଟଲ କରିବି କି?',
  'ur': '# انسٹال کروں؟',
};

const _bookedIn = {
  'en': 'Is it booked in #?',
  'te': '# లో బుక్ అయిందా?',
  'hi': '# में बुक हो गया?',
  'ta': '#-இல் புக் ஆகிவிட்டதா?',
  'kn': '# ನಲ್ಲಿ ಬುಕ್ ಆಯಿತೇ?',
  'ml': '# വഴി ബുക്ക് ആയോ?',
  'mr': '# वर बुक झाले का?',
  'bn': '# এ বুক হয়েছে?',
  'gu': '# માં બુક થયું?',
  'pa': '# ਵਿੱਚ ਬੁੱਕ ਹੋ ਗਿਆ?',
  'or': '# ରେ ବୁକ୍ ହେଲା କି?',
  'ur': '# میں بک ہو گیا؟',
};

/// "Shall I open Rapido?" ([install]: it is not on the phone).
String askodoxOutsideAsk(String app, String language, {bool install = false}) {
  final lines = install ? _installApp : _openApp;
  return (lines[language] ?? lines['en']!).replaceAll('#', app);
}

/// Back from the outside app: "Is it booked in Rapido?"
String askodoxOutsideBooked(String app, String language) => (_bookedIn[language] ?? _bookedIn['en']!).replaceAll('#', app);

/// "2 tea bus stand cash" / "bus stand 2 tea": the bill part and the place, when one end of the sentence is a clear bill
/// and the other end holds no item. Null = not sure, a person looks.
({AskodoxHeardBill bill, String place})? askodoxSplitBillPlace(String said, List<AskodoxPosItemRef> items) {
  final whole = askodoxHearBill(said, items);
  if (whole.clear) return (bill: whole, place: '');
  final words = whole.order.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length < 2 || words.length > 24) return null;
  ({AskodoxHeardBill bill, String place})? part(List<String> bill, List<String> place) {
    final b = askodoxHearBill(bill.join(' '), items);
    if (!b.clear || askodoxHearBill(place.join(' '), items).clear) return null;
    return (bill: AskodoxHeardBill(lines: b.lines, pay: whole.pay, order: b.order), place: place.join(' '));
  }

  for (var i = words.length - 1; i > 0; i--) {
    final got = part(words.sublist(0, i), words.sublist(i));
    if (got != null) return got;
  }
  for (var i = 1; i < words.length; i++) {
    final got = part(words.sublist(i), words.sublist(0, i));
    if (got != null) return got;
  }
  return null;
}
