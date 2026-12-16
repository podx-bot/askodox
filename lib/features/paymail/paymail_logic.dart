/// ASKODOX payment mail (owner 2026-12-08): pure helpers for screens 5-8 (no Flutter, no network) so they are tested
/// without a phone. The bank list itself comes from the server (`GET /api/me/paymail/banks`); this file only finds
/// the person's OWN banks in their own payment history and holds the words of each screen.
library;

/// One bank the server knows: id, name and the 6-letter codes of its SMS sender ids (AX-HDFCBK-S -> HDFCBK).
class AskodoxPayMailBank {
  const AskodoxPayMailBank(this.id, this.name, this.sms);
  final String id;
  final String name;
  final List<String> sms;

  static AskodoxPayMailBank? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    if (id.isEmpty || raw['kind'] == 'app') return null;
    return AskodoxPayMailBank(id, '${raw['name'] ?? id}', [for (final c in (raw['sms'] as List? ?? const [])) '$c'.toUpperCase()]);
  }
}

/// The 6-letter core of an Indian SMS sender id: "AX-HDFCBK-S" / "VM-HDFCBK" / "JD-ICICIT-T" -> HDFCBK / ICICIT.
String askodoxSmsSenderCore(String sender) {
  final parts = sender.toUpperCase().split(RegExp(r'[^A-Z0-9]+')).where((p) => p.isNotEmpty).toList();
  for (final p in parts) {
    if (p.length == 6 && RegExp(r'^[A-Z]+$').hasMatch(p)) return p;
  }
  return parts.isEmpty ? '' : parts.reduce((a, b) => a.length >= b.length ? a : b);
}

/// The person's banks, found by the phone itself from its OWN payment rows (owner screen 6: "మీ banks ని నేనే
/// గుర్తించాను"): the bank SMS sender id of each row, then the app / bank name words. Most-used first.
List<String> askodoxBanksFromHistory(List<Map<String, Object?>> rows, List<AskodoxPayMailBank> banks) {
  final counts = <String, int>{};
  for (final r in rows) {
    final hits = <String>{};
    final from = askodoxSmsSenderCore('${r['bank_sms_from'] ?? ''}');
    final words = ('${r['source_label'] ?? ''} ${r['also_from'] ?? ''} ${r['raw_title'] ?? ''}').toLowerCase();
    for (final b in banks) {
      if (from.isNotEmpty && b.sms.contains(from)) hits.add(b.id);
      final short = b.name.toLowerCase().replaceAll(' bank', '').trim();
      if (short.length >= 3 && RegExp('(^|[^a-z])${RegExp.escape(short)}([^a-z]|\$)').hasMatch(words)) hits.add(b.id);
    }
    for (final id in hits) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  final out = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return out;
}

/// Common banks shown first when the phone has no history yet (a new person picks theirs with one tap).
const askodoxPayMailCommonBanks = ['sbi', 'hdfc', 'icici', 'axis', 'kotak', 'bob', 'canara', 'union', 'pnb', 'indian'];

/// Gmail's forwarding page (the web settings; the Gmail phone app has no forwarding setting).
const askodoxGmailForwardingUrl = 'https://mail.google.com/mail/u/0/#settings/fwdandpop';
const askodoxGmailFiltersUrl = 'https://mail.google.com/mail/u/0/#settings/filters';

/// Words for one screen line in the person's language: Telugu default, English, Hindi; other languages = English
/// (the eye bar turns English into the screen language on the server).
String askodoxPayMailWord(String key, String lang) {
  final row = _words[key];
  if (row == null) return key;
  return row[lang] ?? row['en'] ?? key;
}

/// Screen 7's four steps (the Gmail web settings, one at a time).
List<String> askodoxPayMailSteps(String lang) => [for (var i = 1; i <= 4; i++) askodoxPayMailWord('step$i', lang)];

/// What the forwarding state from the server means for screen 7's step 3.
String askodoxForwardingLine(String state, String lang) => switch (state) {
      'confirmed' => askodoxPayMailWord('fwdConfirmed', lang),
      'asked' => askodoxPayMailWord('fwdAsked', lang),
      'code_waiting' => askodoxPayMailWord('fwdCode', lang),
      _ => askodoxPayMailWord('fwdNone', lang),
    };

/// "₹2,500" in Indian grouping.
String askodoxPayMailRupees(Object? paise) {
  final p = paise is num ? paise.round() : int.tryParse('$paise') ?? 0;
  var r = (p ~/ 100).toString();
  if (r.length > 3) {
    final last3 = r.substring(r.length - 3);
    var rest = r.substring(0, r.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    r = '${groups.join(',')},$last3';
  }
  return '₹$r';
}

const Map<String, Map<String, String>> _words = {
  'title': {'te': 'మీ ASKODOX payment mail', 'en': 'Your ASKODOX payment mail', 'hi': 'आपका ASKODOX payment mail'},
  'why': {
    'te': 'కొన్నిసార్లు notification, SMS రెండూ రావు. అప్పుడు bank mail ఒక్కటే ఆధారం. అందుకే మీ కోసం ఒక ASKODOX mail address తయారు చేశాను.',
    'en': 'Sometimes neither the notification nor the SMS comes. Then the bank\'s mail is the only proof. So ASKODOX made a mail address for you.',
    'hi': 'कभी notification और SMS दोनों नहीं आते। तब bank का mail ही सबूत है। इसलिए ASKODOX ने आपके लिए एक mail address बनाया।',
  },
  'addressLabel': {'te': 'మీ payment mail address', 'en': 'Your payment mail address', 'hi': 'आपका payment mail address'},
  'addressNote': {
    'te': 'మీ phone number కాదు — random పేరు. Spam రాదు, మీ number బయటపడదు.',
    'en': 'Not your phone number: a random name. No spam, your number stays private.',
    'hi': 'आपका phone number नहीं: एक random नाम। Spam नहीं, आपका number छिपा रहता है।',
  },
  'point1': {
    'te': 'Phone ఆఫ్ లో ఉన్నా, net లేకపోయినా — mail ASKODOX server లో భద్రంగా వస్తుంది',
    'en': 'Even with the phone off or no net, the mail waits safely at ASKODOX',
    'hi': 'Phone बंद हो या net न हो, mail ASKODOX पर सुरक्षित रहता है',
  },
  'point2': {
    'te': 'ఒకే payment SMS / notification / mail ఏది వచ్చినా voice ఒక్కసారే',
    'en': 'One payment is said once, whichever of SMS / notification / mail comes',
    'hi': 'एक payment एक ही बार बोला जाता है, SMS / notification / mail कोई भी आए',
  },
  'point3': {
    'te': 'Payment వివరాలు తీసుకున్న వెంటనే mail తొలగిస్తాం — మీ bank mails ఎవరూ చదవరు. Bank సంతకం లేని mail డబ్బుగా లెక్కించం.',
    'en': 'The mail is deleted as soon as the payment is read; nobody reads your bank mail. A mail without the bank\'s signature is never counted.',
    'hi': 'Payment पढ़ते ही mail हटा देते हैं; आपका bank mail कोई नहीं पढ़ता। Bank के signature के बिना mail गिना नहीं जाता।',
  },
  'askSetup': {
    'te': 'మీ bank mails ఈ address కి వచ్చేలా సెట్ చేయాలా?',
    'en': 'Set up your bank mails to come to this address?',
    'hi': 'क्या आपके bank mails इस address पर आएँ?',
  },
  'yes': {'te': 'అవును', 'en': 'Yes', 'hi': 'हाँ'},
  'no': {'te': 'కాదు', 'en': 'No', 'hi': 'नहीं'},
  'stop': {'te': 'ఆపు', 'en': 'Stop', 'hi': 'रोको'},
  'copy': {'te': 'Copy', 'en': 'Copy', 'hi': 'Copy'},
  'copied': {'te': 'Copy అయింది', 'en': 'Copied', 'hi': 'Copy हो गया'},
  'changeBanks': {'te': 'బ్యాంకులు మార్చు', 'en': 'Change banks', 'hi': 'Bank बदलें'},
  'banksAuto': {
    'te': 'మీ ఫోన్ పేమెంట్ల నుండి ఈ బ్యాంకులు గుర్తించాను, వీటి mails మాత్రమే ASKODOX కి వస్తాయి:',
    'en': 'From your phone payments ASKODOX found these banks; only their mails come to ASKODOX:',
    'hi': 'आपके phone payments से ASKODOX ने ये bank पहचाने; सिर्फ इनके mail ASKODOX को आएंगे:'
  },
  'banksTitle': {'te': 'మీ banks ని నేనే గుర్తించాను', 'en': 'ASKODOX found your banks', 'hi': 'ASKODOX ने आपके bank पहचाने'},
  'banksNote': {
    'te': 'మీ phone కి వచ్చిన payment messages నుంచి ఈ banks కనిపించాయి. వేరే bank ఉంటే నొక్కండి, చేర్చుతాను.',
    'en': 'These banks came from your phone\'s payment messages. Tap another bank to add it.',
    'hi': 'ये bank आपके phone के payment messages से मिले। दूसरा bank हो तो उसे दबाएँ।',
  },
  'banksNone': {
    'te': 'ఇంకా payment messages లేవు. మీ bank ని నొక్కండి.',
    'en': 'No payment messages yet. Tap your bank.',
    'hi': 'अभी कोई payment message नहीं। अपना bank दबाएँ।',
  },
  'otherBank': {'te': '+ వేరే bank', 'en': '+ Other bank', 'hi': '+ दूसरा bank'},
  'wayTitle': {'te': 'Bank mails ఇలా ASKODOX కి వస్తాయి', 'en': 'How bank mails reach ASKODOX', 'hi': 'Bank mails ASKODOX तक ऐसे आएँगे'},
  'wayGmail': {'te': 'Gmail నుంచి forward', 'en': 'Forward from Gmail', 'hi': 'Gmail से forward'},
  'wayNote': {
    'te': 'Bank లో ఏమీ మార్చక్కర్లేదు. Bank mails మీ Gmail కి ఎప్పటిలాగే వస్తాయి, ఒక copy ASKODOX కి కూడా వస్తుంది. సుమారు 2 నిమిషాలు · ASKODOX ప్రతి step చూపిస్తుంది.',
    'en': 'Nothing changes at the bank. Bank mails still reach your Gmail; a copy comes to ASKODOX too. About 2 minutes; ASKODOX shows every step.',
    'hi': 'Bank में कुछ नहीं बदलना। Bank mails पहले की तरह Gmail में आएँगे, एक copy ASKODOX को भी। लगभग 2 मिनट; ASKODOX हर step दिखाएगा।',
  },
  'otherMail': {
    'te': 'Outlook / Yahoo / Rediff వాడితే: ఆ mail settings లో "Rules / Forwarding" లో ఇదే address ఇవ్వండి, bank senders కి మాత్రమే.',
    'en': 'Outlook / Yahoo / Rediff: in that mail\'s settings use "Rules / Forwarding" with this address, for bank senders only.',
    'hi': 'Outlook / Yahoo / Rediff: उस mail की settings में "Rules / Forwarding" में यही address दें, सिर्फ bank senders के लिए।',
  },
  'askForward': {'te': 'Gmail forward సెట్ చేద్దామా?', 'en': 'Set up the Gmail forward?', 'hi': 'Gmail forward set करें?'},
  'guideTitle': {'te': 'Gmail forward — ASKODOX చూపిస్తుంది', 'en': 'Gmail forward: ASKODOX shows you', 'hi': 'Gmail forward: ASKODOX दिखाएगा'},
  'step1': {
    'te': 'Browser లో Gmail settings తెరిచాను (phone లో అయితే browser ⋮ → "Desktop site" టిక్ చేయండి). పైన "Forwarding and POP/IMAP" ట్యాబ్ లో ఉంటారు. "Forward a copy of incoming mail" ని ఎంచుకోకండి — అది అన్ని mails పంపుతుంది; "Disable" లోనే ఉంచండి.',
    'en': 'Gmail settings are open in the browser (on a phone: browser ⋮ -> tick "Desktop site"), on the "Forwarding and POP/IMAP" tab. Do NOT pick "Forward a copy of incoming mail" (that sends every mail); leave it on "Disable".',
    'hi': 'Browser में Gmail settings खुली हैं (phone पर: browser ⋮ -> "Desktop site" चुनें), "Forwarding and POP/IMAP" tab पर। "Forward a copy of incoming mail" मत चुनें (वह सारे mail भेजता है); "Disable" पर ही रखें।',
  },
  'step2': {
    'te': 'ఇక్కడ నొక్కండి: "Add a forwarding address". Address నేను copy చేశాను — అక్కడ long-press చేసి Paste చేయండి, Next → Proceed → OK.',
    'en': 'Tap here: "Add a forwarding address". ASKODOX copied the address: long-press, Paste, then Next -> Proceed -> OK.',
    'hi': 'यहाँ दबाएँ: "Add a forwarding address"। Address copy हो चुका है: long-press करके Paste, फिर Next -> Proceed -> OK।',
  },
  'step3': {
    'te': 'Verification — Google ASKODOX కి code పంపుతుంది. మీరు "అవును" అంటే ASKODOX తానే confirm చేస్తుంది.',
    'en': 'Verification: Google sends ASKODOX a code. When you say "Yes", ASKODOX confirms it itself.',
    'hi': 'Verification: Google ASKODOX को code भेजता है। आप "हाँ" कहें तो ASKODOX खुद confirm करेगा।',
  },
  'step4': {
    'te': 'Bank mails మాత్రమే forward: "Filters" ట్యాబ్ లో "Create a new filter" → From box లో నేను copy చేసిన మాటలు Paste → "Create filter" → "Forward it to" లో మీ ASKODOX address ఎంచుకోండి → Create filter.',
    'en': 'Only bank mails: "Filters" tab -> "Create a new filter" -> paste the words ASKODOX copied into From -> "Create filter" -> tick "Forward it to" your ASKODOX address -> Create filter.',
    'hi': 'सिर्फ bank mails: "Filters" tab -> "Create a new filter" -> From में copy किए शब्द Paste -> "Create filter" -> "Forward it to" में ASKODOX address -> Create filter।',
  },
  'onlyBanks': {
    'te': 'మీ personal mails ASKODOX కి రావు — మీ banks నుంచి వచ్చే mails మాత్రమే.',
    'en': 'Your personal mails never come to ASKODOX: only your banks\' mails.',
    'hi': 'आपके personal mails ASKODOX को नहीं आते: सिर्फ आपके bank के mails।',
  },
  'openGmail': {'te': 'Gmail settings తెరువు', 'en': 'Open Gmail settings', 'hi': 'Gmail settings खोलें'},
  'openFilters': {'te': 'Filters తెరువు', 'en': 'Open Filters', 'hi': 'Filters खोलें'},
  'copyAddress': {'te': 'Address copy చేయి', 'en': 'Copy the address', 'hi': 'Address copy करें'},
  'copyFilter': {'te': 'Filter మాటలు copy చేయి', 'en': 'Copy the filter words', 'hi': 'Filter शब्द copy करें'},
  'next': {'te': 'తర్వాత step', 'en': 'Next step', 'hi': 'अगला step'},
  'hear': {'te': 'వినండి', 'en': 'Listen', 'hi': 'सुनें'},
  'fwdNone': {
    'te': 'Google code కోసం వేచి ఉన్నాను… (step 2 పూర్తి చేశాక కొన్ని క్షణాల్లో వస్తుంది)',
    'en': 'Waiting for Google\'s code... (it comes seconds after step 2)',
    'hi': 'Google के code का इंतज़ार... (step 2 के बाद कुछ सेकंड में आता है)',
  },
  'fwdAsked': {
    'te': 'ఈ Gmail నుంచి bank mails ASKODOX కి రావాలా?',
    'en': 'Should bank mails come to ASKODOX from this Gmail?',
    'hi': 'क्या इस Gmail से bank mails ASKODOX को आएँ?',
  },
  'fwdConfirmed': {
    'te': 'Gmail forward confirm అయింది ✓ ఇప్పుడు filter (step 4) మాత్రమే.',
    'en': 'Gmail forward confirmed ✓ Only the filter (step 4) is left.',
    'hi': 'Gmail forward confirm हो गया ✓ अब सिर्फ filter (step 4)।',
  },
  'fwdCode': {
    'te': 'ASKODOX నొక్కినా Google ఒప్పుకోలేదు. ఈ code ని Gmail forwarding లో "Verify" box లో పెట్టి Verify నొక్కండి:',
    'en': 'Google did not take ASKODOX\'s confirm. Put this code in Gmail forwarding\'s "Verify" box and tap Verify:',
    'hi': 'Google ने ASKODOX का confirm नहीं माना। यह code Gmail forwarding के "Verify" box में डालकर Verify दबाएँ:',
  },
  'codeDone': {'te': 'Verify చేశాను', 'en': 'I verified it', 'hi': 'Verify कर दिया'},
  'done': {
    'te': 'అయిపోయింది ✓ ఇక నుంచి bank mail కూడా ASKODOX కి వస్తుంది. ఒకే payment ఒక్కసారే చెబుతుంది.',
    'en': 'Done ✓ From now on the bank\'s mail reaches ASKODOX too. One payment is said once.',
    'hi': 'हो गया ✓ अब bank का mail भी ASKODOX को आएगा। एक payment एक ही बार बोला जाएगा।',
  },
  'historyTitle': {'te': 'ASKODOX కి వచ్చిన bank mails', 'en': 'Bank mails that reached ASKODOX', 'hi': 'ASKODOX को आए bank mails'},
  'mailOk': {
    'te': 'నిజమైన bank mail — bank సంతకం సరిపోయింది. Payment confirm అయింది. ముందే voice చెప్పి ఉంటే మళ్లీ చెప్పను.',
    'en': 'A real bank mail: the bank\'s signature matched. Payment confirmed. If its voice was already said, it is not said again.',
    'hi': 'असली bank mail: bank का signature मिला। Payment confirm। आवाज़ पहले बोली गई हो तो दोबारा नहीं।',
  },
  'fakeTitle': {'te': 'ఈ mail నకిలీగా ఉంది', 'en': 'This mail looks fake', 'hi': 'यह mail नकली लगता है'},
  'fakeWhy': {
    'te': 'Bank నుంచి కాదు — bank సంతకం లేదు. అందుకే డబ్బుగా లెక్కించలేదు, voice కూడా చెప్పలేదు. ఎవరైనా "పొరపాటున ఎక్కువ పంపాను, తిరిగి ఇవ్వండి" అంటే — ముందు మీ bank app లో balance చూడండి.',
    'en': 'Not from the bank: no bank signature. So it was not counted and not said. If someone says "I sent too much by mistake, send it back", first check the balance in your bank app.',
    'hi': 'Bank से नहीं: bank का signature नहीं। इसलिए गिना नहीं, बोला भी नहीं। कोई कहे "गलती से ज़्यादा भेजा, लौटा दो" तो पहले bank app में balance देखें।',
  },
  'askBlock': {
    'te': 'ఈ నకిలీ mail పంపిన address ని block చేయాలా?',
    'en': 'Block the address that sent this fake mail?',
    'hi': 'यह नकली mail भेजने वाला address block करें?',
  },
  'blocked': {'te': 'Block చేశాను', 'en': 'Blocked', 'hi': 'Block कर दिया'},
  'uncheckedTitle': {'te': 'Bank సంతకం చూడలేకపోయాను', 'en': 'Could not check the bank\'s signature', 'hi': 'Bank का signature जाँच नहीं पाए'},
  'uncheckedWhy': {
    'te': 'ఈ mail డబ్బుగా లెక్కించలేదు. నిజమో కాదో మీ bank app లో చూడండి.',
    'en': 'This mail was not counted as money. Check it in your bank app.',
    'hi': 'यह mail पैसे में नहीं गिना। अपने bank app में जाँचें।',
  },
  'stopTitle': {
    'te': 'ASKODOX payment mail ఆపేశాను. Gmail లో filter, forwarding address కూడా తీసేయండి (Settings → Filters / Forwarding → delete).',
    'en': 'ASKODOX payment mail is stopped. Also remove the filter and the forwarding address in Gmail (Settings -> Filters / Forwarding -> delete).',
    'hi': 'ASKODOX payment mail रोक दिया। Gmail में filter और forwarding address भी हटाएँ (Settings -> Filters / Forwarding -> delete)।',
  },
  'newAddress': {'te': 'కొత్త address', 'en': 'New address', 'hi': 'नया address'},
  'signIn': {'te': 'ముందు sign in చేయండి.', 'en': 'Sign in first.', 'hi': 'पहले sign in करें।'},
  'loadFail': {'te': 'ఇప్పుడు తెరవలేకపోయాను. మళ్ళీ ప్రయత్నించండి.', 'en': 'Could not open now. Try again.', 'hi': 'अभी नहीं खुला। फिर कोशिश करें।'},
  'card': {
    'te': 'చాలా banks చిన్న payments కి SMS పంపవు, mail మాత్రం ప్రతి payment కి వస్తుంది. Bank mail నేరుగా ASKODOX కి వచ్చేలా సెట్ చేద్దాం — ఒకే payment ఒక్కసారే చెబుతుంది.',
    'en': 'Many banks send no SMS for small payments, but a mail for every one. Let bank mail come straight to ASKODOX; one payment is still said once.',
    'hi': 'कई bank छोटे payments पर SMS नहीं भेजते, पर हर payment पर mail आता है। Bank mail सीधे ASKODOX को आए; एक payment एक ही बार बोला जाएगा।',
  },
  'cardButton': {'te': 'ASKODOX payment mail', 'en': 'ASKODOX payment mail', 'hi': 'ASKODOX payment mail'},
  // Owner 2026-12-08 ("users won't do this much process, they will be afraid"): the first way is ONE yes -- read the
  // bank mail's notification on this phone; the forwarding address is an optional backup for when the phone is off.
  'cardSimple': {
    'te': 'చాలా banks చిన్న payments కి SMS పంపవు, mail మాత్రం ప్రతి payment కి వస్తుంది. ఫోన్‌కి వచ్చే Gmail notification నుంచే ASKODOX చదువుతుంది — ఏ setup లేదు.',
    'en': 'Many banks send no SMS for small payments, but a mail for every one. ASKODOX reads the Gmail notification on this phone -- no setup.',
    'hi': 'कई bank छोटे payments पर SMS नहीं भेजते, पर हर payment पर mail आता है। ASKODOX इस phone पर आए Gmail notification से ही पढ़ता है -- कोई setup नहीं।',
  },
  'readMailAsk': {'te': '{app} notification కూడా వినాలా? అవును', 'en': 'Also listen to {app} notifications? Yes', 'hi': '{app} notification भी सुनें? हाँ'},
  'readMailOn': {'te': '✓ {app} లో వచ్చే bank mails వింటోంది', 'en': '✓ Listening to bank mails in {app}', 'hi': '✓ {app} के bank mails सुन रहा है'},
  'cardForward': {
    'te': 'ఫోన్ ఆఫ్‌లో ఉన్నా mail లెక్కలోకి రావాలంటే (కావాలంటే)',
    'en': 'Want mail counted even when the phone is off? (optional)',
    'hi': 'phone बंद हो तब भी mail गिना जाए? (वैकल्पिक)',
  },
  'makeAddress': {'te': 'Address తయారు చేయి', 'en': 'Make my address', 'hi': 'Address बनाएँ'},
};
