// Owner 2026-12-07 (phone video of the first open: no voice anywhere): "from step 1, from the app's entry, every
// place must speak". Each sign-up step says ONE plain line by itself the first time it shows -- what this step is and
// what to tap. Lines never read what the person typed (number, code, name): they only say what to do.

/// The sign-up step on screen, from the onboarding stages (`pre`: 0 location, 1 language, 2 helper, 3 terms, 4 the
/// sign-in steps; `step`: 0 language again, 1 number, 2 code, 3 name, 4 side).
String askodoxSignupStageOf({required int pre, required int step}) {
  if (pre == 0) return 'location';
  if (pre == 1 || (pre >= 4 && step == 0)) return 'language';
  if (pre == 2) return 'helper';
  if (pre == 3) return 'terms';
  return switch (step) {
    1 => 'number',
    2 => 'code',
    3 => 'name',
    4 => 'side',
    _ => '',
  };
}

/// (English, Telugu) line per step. Other languages get the English line put into them on the server.
const askodoxSignupStepLines = <String, (String, String)>{
  'language': (
    'Welcome to ASKODOX. Pick your language: I will talk to you in it on every page.',
    'ASKODOX కి స్వాగతం. మీ భాష ఎంచుకోండి. ప్రతి పేజీలో నేను ఆ భాషలోనే మీతో మాట్లాడతాను.',
  ),
  'location': (
    'Allow location so I can show shops and help near you, or tap "Later".',
    'మీ దగ్గర షాపులు, సహాయం చూపించడానికి లొకేషన్‌కి అనుమతి ఇవ్వండి. లేదా తర్వాత నొక్కండి.',
  ),
  'helper': (
    'I am ASKODOX. I will be with you on every page. Tap continue.',
    'నేను ASKODOX. ప్రతి పేజీలో మీకు తోడుగా ఉంటాను. కొనసాగించండి నొక్కండి.',
  ),
  'terms': (
    'These are our rules in short. Scroll to the end, tick the box, then tap I accept.',
    'ఇవి మా నియమాలు, చిన్నగా. చివరి వరకు చదివి, టిక్ పెట్టి, అంగీకరిస్తున్నాను నొక్కండి.',
  ),
  'number': (
    'Type your ten-digit mobile number and tap Send OTP.',
    'మీ పది అంకెల మొబైల్ నంబర్ టైప్ చేసి, OTP పంపండి నొక్కండి.',
  ),
  'code': (
    'A six-digit code is coming to your phone. It fills in by itself; if not, type it and tap check.',
    'మీ ఫోన్‌కి ఆరు అంకెల కోడ్ వస్తుంది. అది దానంతట అదే నిండుతుంది. రాకపోతే మీరే టైప్ చేసి, OTP వెరిఫై చేయండి నొక్కండి.',
  ),
  'name': (
    'Type your name and tap continue.',
    'మీ పేరు టైప్ చేసి, కొనసాగించండి నొక్కండి.',
  ),
  'side': (
    'Tick what you will use ASKODOX for: you can pick more than one. Then tap continue.',
    'ASKODOX ని దేనికి వాడతారో టిక్ పెట్టండి. ఎన్నైనా ఎంచుకోవచ్చు. తర్వాత కొనసాగించండి నొక్కండి.',
  ),
};

/// The line for [stage] in [language] when it is written in the app (te / en), else the English line to translate.
({String line, bool needsTranslation}) askodoxSignupLine(String stage, String language) {
  final pair = askodoxSignupStepLines[stage];
  if (pair == null) return (line: '', needsTranslation: false);
  if (language == 'te') return (line: pair.$2, needsTranslation: false);
  return (line: pair.$1, needsTranslation: language != 'en' && language.isNotEmpty);
}
