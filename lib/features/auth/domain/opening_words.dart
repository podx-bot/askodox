import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';
import 'opening_words_more.dart';

/// Every line of the opening pages and the sign-in: (English, Telugu). Hindi, Tamil, Kannada, Malayalam and Marathi stand in
/// `opening_words_more.dart`, so the page after the language is in that language at once (owner 2027-01-02); every other
/// language takes the English line put into it once on the server (app_words.dart).
const askodoxOpeningWords = <String, (String, String)>{
  'welcomeLine': ('Buy anything, sell anything', 'ఏదైనా కొనండి, ఏదైనా అమ్మండి'),
  'begin': ('Let us begin', 'మొదలుపెడదాం'),
  'languageTitle': ('Which language do you speak?', 'మీరు ఏ భాష మాట్లాడతారు?'),
  'next': ('Next', 'తర్వాత'),
  'skip': ('Skip', 'దాటవేయి'),
  'hear': ('Hear it again', 'మళ్ళీ వినిపించు'),
  'buyTitle': ('Just ask.\nIt comes home.', 'నోటితో అడగండి.\nఇంటికి వస్తుంది.'),
  'buySub': ('From chicken to sarees, anything at all.', 'చికెన్ నుండి చీర వరకు, ఏదైనా సరే.'),
  'sellTitle': ('Your shop,\nin your phone.', 'మీ షాపు,\nమీ ఫోన్‌లో.'),
  'sellSub': ('ASKODOX takes care of orders, bills and accounts.', 'ఆర్డర్లు, బిల్లులు, లెక్కలు అన్నీ ASKODOX చూసుకుంటుంది.'),
  'joinTitle': ('Bring your shop\nto ASKODOX', 'మీ షాపుని\nASKODOX లో చేర్చండి'),
  'joinSub': ('The whole town can be your customer.', 'ఊరంతా మీ కస్టమర్లే.'),
  'termsTitle': ('Six promises\nbetween us', 'మన మధ్య\nఆరు మాటలు'),
  'termsHint': ('The terms and conditions, in short.', 'నిబంధనలు, షరతులు చిన్నగా.'),
  'termsMore': ('Read to the end to tick.', 'చివరి వరకు చదివితే టిక్ పెట్టొచ్చు.'),
  'termsCheck': ('I have read and I agree', 'చదివాను, అంగీకరిస్తున్నాను'),
  'termsAccept': ('I agree', 'అంగీకరిస్తున్నాను'),
  'termsFull': ('Read the full terms', 'నిబంధనలు పూర్తిగా చదవండి'),
  'terms1': ('This app uses your details only to help you.', 'ఈ యాప్ మీకు సహాయం చేయడానికి మాత్రమే మీ వివరాలు వాడుతుంది.'),
  'terms2': ('Your data is never sold or given to anyone.', 'మీ డేటా ఎవరికీ అమ్మము, ఇవ్వము.'),
  'terms3': (
    'If you ask, all your data is deleted and does not stay in our database.',
    'మీరు కోరితే మీ డేటా మొత్తం తొలగిస్తాం, మా డేటాబేస్‌లో ఉండదు.',
  ),
  'terms4': (
    'ASKODOX never holds your money. Payment goes straight to the other person.',
    'మీ డబ్బు ASKODOX దగ్గర ఉండదు. చెల్లింపు నేరుగా అవతలి వారికే వెళ్తుంది.',
  ),
  'terms5': (
    'You choose what to tell. Anything you do not want to share can be left out.',
    'ఏం చెప్పాలో మీ ఇష్టం. చెప్పడం ఇష్టం లేనిది వదిలేయొచ్చు.',
  ),
  'terms6': ('If these terms change, we tell you before.', 'ఈ నిబంధనలు మారితే మీకు ముందే చెప్తాం.'),
  'numberTitle': ('Your phone number', 'మీ ఫోన్ నంబర్ ఇవ్వండి'),
  'numberInfo': (
    'A 6-digit code comes to it. On most phones it fills in by itself.',
    'ఆరు అంకెల కోడ్ వస్తుంది. చాలా ఫోన్లలో అదే నిండుతుంది.',
  ),
  'countryHint': (
    'India: just the 10 digits. Other countries: start with + and the country code.',
    'భారత్: 10 అంకెలు చాలు. వేరే దేశాలు: +, కంట్రీ కోడ్‌తో మొదలుపెట్టండి.',
  ),
  'mobile': ('Mobile number', 'మొబైల్ నంబర్'),
  'sendOtp': ('Send OTP', 'కోడ్ పంపు'),
  'sending': ('Sending…', 'పంపుతున్నాం…'),
  'codeTitle': ('We sent the code', 'కోడ్ పంపాం'),
  'codeSent': ('Enter the code sent to', 'ఈ నంబర్‌కి వచ్చిన కోడ్ వేయండి:'),
  'otp': ('6-digit code', '6 అంకెల కోడ్'),
  'verifyOtp': ('Verify OTP', 'సరిచూడు'),
  'verifying': ('Verifying…', 'సరిచూస్తున్నాం…'),
  'resend': ('Resend OTP', 'మళ్ళీ పంపు'),
  'resendIn': ('Resend OTP in', 'మళ్ళీ పంపు'),
  'changeNumber': ('Change number', 'నంబర్ మార్చు'),
  'retry': ('Try again', 'మళ్ళీ ప్రయత్నించండి'),
  'name': ('Your name', 'మీ పేరు'),
  'nameTitle': ('Tell me your name', 'మీ పేరు చెప్పండి'),
  'nameTap': ('Tap and say it', 'నొక్కి చెప్పండి'),
  'nameListening': ('Listening. Tap again when you have said it.', 'వింటున్నాను. చెప్పాక మళ్ళీ నొక్కండి.'),
  'nameReading': ('One moment…', 'ఒక్క క్షణం…'),
  'nameHeard': ('I heard', 'నేను విన్నది'),
  'nameHint': ('Or type it here', 'లేదా ఇక్కడ టైప్ చేయండి'),
  'yes': ('Yes', 'అవును'),
  'change': ('Change', 'సరిచెయ్యి'),
  'no': ('No', 'కాదు'),
  'useTitle': ('What will you do\nwith ASKODOX?', 'ASKODOX తో\nఏం చేస్తారు?'),
  'useInfo': ('Pick as many as you like', 'ఎన్నైనా ఎంచుకోండి'),
  'use-buyer': ('I buy', 'కొంటాను'),
  'use-seller': ('I sell', 'అమ్ముతాను'),
  'use-service_provider': ('I do services and repairs', 'సేవలు, రిపేర్లు చేస్తాను'),
  'use-delivery_partner': ('I deliver or drive', 'డెలివరీ, డ్రైవింగ్ చేస్తాను'),
  'use-job_seeker': ('I am looking for work', 'పని వెతుకుతున్నాను'),
  'invalidMobile': ('Enter a valid mobile number with country code.', 'సరైన మొబైల్ నంబర్ టైప్ చేయండి.'),
  'invalidOtp': ('Enter the 6-digit OTP.', '6 అంకెల కోడ్ టైప్ చేయండి.'),
  'wrongOtp': ('Incorrect OTP.', 'కోడ్ తప్పు. SMS చూసి మళ్ళీ వేయండి.'),
  'invalidName': ('Enter your name.', 'మీ పేరు చెప్పండి, లేదా టైప్ చేయండి.'),
  'network': ('No connection. Check the internet and try again.', 'కనెక్షన్ లేదు. ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'),
  'waitResend': (
    'A code was sent a moment ago. Enter it, or wait to request a new one.',
    'కొద్దిసేపటి క్రితం కోడ్ పంపాం. దాన్ని టైప్ చేయండి, లేదా కొత్తది కోసం కొంచెం ఆగండి.',
  ),
  'sentWhatsapp': ('Code sent on WhatsApp.', 'WhatsAppలో కోడ్ పంపాం.'),
  'sentSms': ('Code sent by SMS.', 'SMS ద్వారా పంపాం.'),
  'sentFirebase': ('Code sent by SMS (Google).', 'SMS ద్వారా పంపాం (Google).'),
  'sessionLost': (
    'That code session was lost. Sending you a new code by SMS now.',
    'ఆ కోడ్ ఇక పనిచేయదు. కొత్త కోడ్ ఇప్పుడే SMS లో పంపుతున్నాం.',
  ),
  'newCodeSent': (
    'New code sent. Enter the code from the newest SMS.',
    'కొత్త కోడ్ పంపాం. కొత్తగా వచ్చిన SMS లోని కోడ్ టైప్ చేయండి.',
  ),
  'unexpected': (
    'Something went wrong while sending the code. Try again.',
    'కోడ్ పంపుతున్నప్పుడు సమస్య వచ్చింది. మళ్ళీ ప్రయత్నించండి.',
  ),
};

/// The line [key] in [language].
String askodoxOpeningWord(String key, String language) {
  final pair = askodoxOpeningWords[key];
  if (pair == null) return key;
  if (language == 'te') return askodoxTalk(pair.$2);
  if (language == 'en' || language.isEmpty) return askodoxTalk(pair.$1);
  return askodoxOpeningMore[language]?[key] ?? askodoxInWords(pair.$1);
}

/// "Continue in <that language>", said in that language; [own] = the language's name in its own letters.
String askodoxGoOnIn(String language, String own) => switch (language) {
      'te' => 'తెలుగులో మాట్లాడు',
      'hi' => 'हिन्दी में आगे बढ़ें',
      'ta' => 'தமிழில் தொடரவும்',
      'kn' => 'ಕನ್ನಡದಲ್ಲಿ ಮುಂದುವರಿಯಿರಿ',
      'ml' => 'മലയാളത്തിൽ തുടരാം',
      'mr' => 'मराठीत पुढे जा',
      _ => askodoxFill('Continue in {0}', [own]),
    };

/// The name inside what was said ("నా పేరు రవి కుమార్." -> "రవి కుమార్"); '' when nothing is left. Only takes away, never guesses.
String askodoxNameFromSaid(String said) {
  var name = said.replaceAll(RegExp(r'[.,!?।"“”]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final before in const [
    'my name is', 'i am', "i'm", 'this is', //
    'నా పేరు', 'నేను', 'मेरा नाम', 'मैं', 'என் பெயர்', 'என்னுடைய பெயர்', 'ನನ್ನ ಹೆಸರು', 'എന്റെ പേര്', 'माझे नाव', 'माझं नाव',
  ]) {
    if (name.toLowerCase().startsWith('$before ')) {
      name = name.substring(before.length).trim();
      break;
    }
  }
  for (final after in const ['అండి', 'అని', 'है', 'हूँ', 'आहे']) {
    if (name.endsWith(' $after')) name = name.substring(0, name.length - after.length).trim();
  }
  final words = name.split(' ').where((w) => w.isNotEmpty).take(5).join(' ');
  return words.length > 60 ? words.substring(0, 60).trim() : words;
}
