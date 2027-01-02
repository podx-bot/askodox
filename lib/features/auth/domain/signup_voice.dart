import 'opening_words_more.dart';

// Owner 2026-12-07 (phone video of the first open: no voice anywhere): "from step 1, from the app's entry, every
// place must speak". Each page says ONE plain line by itself the first time it shows -- what this is and what to tap.
// Lines never read what the person typed (number, code, name): they only say what to do.

/// The page on screen, from the onboarding stages (`pre`: 0 the first page, 1 language, 2 the picture pages with `page`
/// 0..2, 3 terms, 4 the sign-in steps; `step`: 0 language again, 1 number, 2 code, 3 name, 4 what for).
String askodoxSignupStageOf({required int pre, required int step, int page = 0}) {
  if (pre == 0) return 'welcome';
  if (pre == 1 || (pre >= 4 && step == 0)) return 'language';
  if (pre == 2) return 'look$page';
  if (pre == 3) return 'terms';
  return switch (step) {
    1 => 'number',
    2 => 'code',
    3 => 'name',
    4 => 'side',
    _ => '',
  };
}

/// (English, Telugu) line per page. Other languages get the English line put into them on the server.
const askodoxSignupStepLines = <String, (String, String)>{
  'welcome': (
    'Welcome to ASKODOX. Buy anything, sell anything. Tap the gold button.',
    'ASKODOX కి స్వాగతం. ఏదైనా కొనండి, ఏదైనా అమ్మండి. బంగారు రంగు బటన్ నొక్కండి.',
  ),
  'language': (
    'Which language do you speak? Tap it. From now on I will talk to you in it.',
    'మీరు ఏ భాష మాట్లాడతారు? దాన్ని నొక్కండి. ఇక మీతో ఆ భాషలోనే మాట్లాడతాను.',
  ),
  'look0': (
    'Say what you need, from chicken to a saree. I will find it and show you.',
    'చికెన్ నుండి చీర వరకు, ఏం కావాలో నోటితో అడగండి. నేను వెతికి చూపిస్తాను.',
  ),
  'look1': (
    'Do you have a shop? ASKODOX takes care of the orders, the bills and the accounts.',
    'మీకు షాపు ఉందా? ఆర్డర్లు, బిల్లులు, లెక్కలు అన్నీ ASKODOX చూసుకుంటుంది.',
  ),
  'look2': (
    'Bring your shop to ASKODOX. The whole town can be your customer.',
    'మీ షాపుని ASKODOX లో చేర్చండి. ఊరంతా మీ కస్టమర్లు కావచ్చు.',
  ),
  'terms': (
    'These are our terms, in six lines. Shall I read them? Tap the speaker. Then go to the end, tick, and tap I agree.',
    'ఇవి మా నిబంధనలు, ఆరు మాటల్లో. నేను చదివి వినిపించాలంటే పైన స్పీకర్ నొక్కండి. చివరి వరకు చూసి, టిక్ పెట్టి, అంగీకరిస్తున్నాను నొక్కండి.',
  ),
  'number': (
    'Type your ten-digit mobile number and tap the gold button. We show your number to nobody without your yes.',
    'మీ పది అంకెల ఫోన్ నంబర్ వేసి, కోడ్ పంపు నొక్కండి. మీరు సరే అనకుండా మీ నంబర్ ఎవరికీ చూపించం.',
  ),
  'code': (
    'A six-digit code is coming by SMS. Type it here. On some phones it goes on by itself.',
    'SMS లో ఆరు అంకెల కోడ్ వస్తుంది. దాన్ని ఇక్కడ వేయండి. కొన్ని ఫోన్లలో వేయకుండానే ముందుకు వెళ్తుంది.',
  ),
  'name': (
    'Tap the gold mic and say your name. Or type it in the box.',
    'బంగారు రంగు మైక్ నొక్కి, మీ పేరు చెప్పండి. లేదా కింద టైప్ చేయండి.',
  ),
  'side': (
    'What will you do with ASKODOX? Pick as many as you like, then tap the gold button.',
    'ASKODOX తో ఏం చేస్తారు? ఎన్నైనా ఎంచుకోండి. ఎంచుకున్నాక, కింద బంగారు రంగు బటన్ నొక్కండి.',
  ),
};

/// The line for [stage] in [language] when it is written in the app (seven languages), else the English line to translate.
({String line, bool needsTranslation}) askodoxSignupLine(String stage, String language) {
  final pair = askodoxSignupStepLines[stage];
  if (pair == null) return (line: '', needsTranslation: false);
  if (language == 'te') return (line: pair.$2, needsTranslation: false);
  final own = askodoxOpeningSaid[language]?[stage];
  if (own != null) return (line: own, needsTranslation: false);
  return (line: pair.$1, needsTranslation: language != 'en' && language.isNotEmpty);
}
