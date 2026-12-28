import 'screen_help.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-16 (help modes): ready questions of a page with the answer already on the phone, so a tap answers at
/// once. The words come only from the page's own checked help (`screen_help.dart`): change a page = change its help and
/// its questions together. A page without its own questions still gets two from its help.
class AskodoxPageQuestion {
  const AskodoxPageQuestion(this.askEn, this.askTe, this.leadEn, this.leadTe, [this.stepsEn = const [], this.stepsTe = const []]);

  final String askEn;
  final String askTe;

  /// The answer in one or two lines; the numbered steps follow.
  final String leadEn;
  final String leadTe;
  final List<String> stepsEn;
  final List<String> stepsTe;

  String ask(bool te) => te ? askTe : askodoxInWords(askEn);
  String lead(bool te) => te ? leadTe : askodoxInWords(leadEn);
  List<String> steps(bool te) => te ? stepsTe : askodoxInWords(stepsEn);
}

typedef _Q = AskodoxPageQuestion;

const askodoxPageQuestions = <String, List<AskodoxPageQuestion>>{
  '/me/guide-help': [
    _Q('What is on this page?', 'ఈ పేజీలో ఏముంది?',
        'Ways to learn ASKODOX: a practice bill, the app tour, and the voice on or off.',
        'ASKODOX నేర్చుకోవడానికి: ప్రాక్టీస్ బిల్లు, యాప్ టూర్, వాయిస్ ఆన్ / ఆఫ్.', [
      'Practice: make a pretend bill. Nothing is saved.',
      'App tour: I show the main places one by one.',
      'Voice: off = I write the answer, but do not speak.',
    ], [
      'ప్రాక్టీస్: ఉత్తుత్తి బిల్లు వేసి చూడండి. ఏదీ సేవ్ కాదు.',
      'యాప్ టూర్: ముఖ్యమైన చోట్లు ఒక్కొక్కటి చూపిస్తా.',
      'వాయిస్: ఆఫ్ చేస్తే రాసి చూపిస్తా, మాట్లాడను.',
    ]),
    _Q('How do I ask about any page?', 'ఏ పేజీ గురించైనా ఎలా అడగాలి?',
        'On that page, type or say it on the bottom bar. The answer comes right there.',
        'ఆ పేజీలో కింద బార్‌లో రాయండి లేదా చెప్పండి. జవాబు అక్కడే వస్తుంది.'),
  ],
  '/me/business/:id/bill': [
    _Q('How do I make a bill?', 'బిల్లు ఎలా చేయాలి?', 'Hold the mic and say it: "two tea, cash". Or tap the items, then Cash.',
        'మైక్ పట్టుకుని "రెండు టీ, క్యాష్" అనండి. లేదా ఐటమ్స్ నొక్కి క్యాష్ నొక్కండి.', [
      'Tap the item, then how many on the number pad.',
      'Then tap Cash, UPI or Due.',
      'Done. A mistake? Change or Cancel within 5 seconds.',
    ], [
      'ఐటమ్ నొక్కి, కింద నంబర్లలో ఎన్నో నొక్కండి.',
      'తర్వాత క్యాష్, UPI లేదా బాకీ నొక్కండి.',
      'అయింది. తప్పుంటే 5 సెకన్లలో మార్చు లేదా రద్దు నొక్కండి.',
    ]),
    _Q('How do I type a weight?', 'బరువు ఎలా రాయాలి?', 'Tap the item, then the numbers: 250 = 250 g, 1.5 = one and a half kilos.',
        'ఐటమ్ నొక్కి, కింద నంబర్లు నొక్కండి: 250 = 250 గ్రాములు, 1.5 = కిలోన్నర.'),
    _Q('They will pay later. What do I do?', 'తర్వాత కడతామన్నారు. ఏం చేయాలి?', 'Tap Due and give their name and the pay date.',
        'బాకీ నొక్కి, వాళ్ల పేరు, కట్టే రోజు ఇవ్వండి.'),
    _Q('The bill is wrong. Can I change it?', 'బిల్లు తప్పు పడింది. మార్చొచ్చా?',
        'Yes, on the same day. Tap "Change": a new bill is made and the old one is cancelled.',
        'అదే రోజు అయితే మార్చొచ్చు. "బిల్లు మార్చు" నొక్కండి: కొత్త బిల్లు వస్తుంది, పాతది రద్దవుతుంది.'),
  ],
  '/pos/:id/sale': [
    _Q('How do I make a bill here?', 'ఇక్కడ బిల్లు ఎలా చేయాలి?', 'Tap the items, then tap Cash. That is all.',
        'ఐటమ్స్ నొక్కి, "క్యాష్" నొక్కండి. అంతే.', [
      'Tap an item once for one, twice for two.',
      'Or tap a number on the pad, then the item.',
      'Tap Cash, UPI or Due.',
    ], [
      'ఐటమ్ ఒకసారి నొక్కితే ఒకటి, రెండుసార్లు నొక్కితే రెండు.',
      'లేదా కింద నంబర్ నొక్కి, తర్వాత ఐటమ్ నొక్కండి.',
      'క్యాష్, UPI లేదా బాకీ నొక్కండి.',
    ]),
    _Q('How do I send a delivery?', 'డెలివరీ ఎలా పంపాలి?', 'Tap the items, tap Delivery, then how it is paid.',
        'ఐటమ్స్ నొక్కి, "డెలివరీ" నొక్కి, డబ్బు ఎలాగో నొక్కండి.', [
      'Tap Cash, UPI or Collect there: the order goes. No phone number is needed.',
      'Say the place on the mic if you like, before or after.',
      'The card shows who is taking it and when it is delivered.',
    ], [
      'క్యాష్, UPI లేదా "అక్కడ తీసుకోవాలి" నొక్కండి: ఆర్డర్ వెళ్తుంది. ఫోన్ నంబర్ అవసరం లేదు.',
      'కావాలంటే ముందు గానీ తర్వాత గానీ చోటు మైక్‌లో చెప్పండి.',
      'ఎవరు తీసుకెళ్తున్నారో, ఎప్పుడు అయిందో కార్డ్‌లో కనబడుతుంది.',
    ]),
  ],
  '/biz/:id/money/dues': [
    _Q('How do I write money they paid?', 'ఇచ్చిన డబ్బు ఎలా రాయాలి?', 'Tap the person who paid, then type how much.',
        'డబ్బు ఇచ్చిన వాళ్ల పేరు నొక్కి, ఎంత ఇచ్చారో రాస్తే చాలు.', [
      'Tap who paid. You can say or type the name.',
      'Type how much ("all" is ready) and tap cash or online.',
      'Done: the oldest bills are paid first. Send the receipt on WhatsApp.',
    ], [
      'ఎవరు కట్టారో నొక్కండి. పేరు చెప్పొచ్చు, టైప్ చేయొచ్చు.',
      'ఎంత ఇచ్చారో రాయండి ("మొత్తం" ముందే ఉంటుంది), క్యాష్ లేదా ఆన్‌లైన్ నొక్కండి.',
      'అయింది: పాత బిల్లులకు ముందు జమ అవుతుంది. రసీదు WhatsApp కి పంపండి.',
    ]),
    _Q('How do I remind people?', 'బాకీ ఎలా గుర్తు చేయాలి?', 'The reminder button is at the bottom of this page.',
        'గుర్తులు పంపే బటన్ ఈ పేజీ కింద ఉంది.'),
    _Q('They paid only one bill', 'ఒక బిల్లు మాత్రమే కట్టారు', 'After tapping the person, press "Bill by bill".',
        'వాళ్ల పేరు నొక్కాక "బిల్లు వారీగా" నొక్కండి.', [
      'Pick the bill.',
      'Pick how the money came.',
      'Say yes.',
    ], [
      'బిల్లు ఎంచుకోండి.',
      'డబ్బు ఎలా వచ్చిందో ఎంచుకోండి.',
      '"అవును" నొక్కండి.',
    ]),
  ],
  '/pos/:id/dues': [
    _Q('How do I send a reminder?', 'బాకీ గుర్తు చేసే మెసేజ్ ఎలా పంపాలి?',
        'Tap "Remind next": WhatsApp opens with the message and the pay link ready.',
        '"తర్వాతి వారికి గుర్తు చేయి" నొక్కండి: మెసేజ్, పే లింక్‌తో WhatsApp తెరుచుకుంటుంది.'),
    _Q('They asked for more days', 'ఇంకొన్ని రోజులు కావాలన్నారు', 'Tap their name and set a new pay date.',
        'వాళ్ల పేరు నొక్కి కొత్త తేదీ పెట్టండి.'),
  ],
  '/desk/:id/menu': [
    _Q('How do I add items?', 'ఐటమ్స్ ఎలా చేర్చాలి?', 'Tap the big button, then say or type the name with its price.',
        'పెద్ద బటన్ నొక్కి, పేరు రేటుతో చెప్పండి లేదా రాయండి.', [
      'For example: Idli 30.',
      'Or take a photo of the menu or the shelf.',
      'Check the list, then tap Save. Nothing is saved before that.',
    ], [
      'ఉదాహరణ: ఇడ్లీ 30.',
      'లేదా మెనూ, షెల్ఫ్ ఫోటో తీయండి.',
      'లిస్ట్ చూసి Save నొక్కండి. అప్పటివరకు ఏదీ సేవ్ కాదు.',
    ]),
    _Q('How do I change a price?', 'రేటు ఎలా మార్చాలి?', 'Tap the item, then change its name or price.',
        'ఐటమ్ నొక్కి, పేరు / రేటు మార్చు ఎంచుకోండి.'),
    _Q('An item is finished for today', 'ఈ రోజు ఒక ఐటమ్ అయిపోయింది', 'Tap the item and choose finished for today. It comes back tomorrow.',
        'ఐటమ్ నొక్కి "ఈ రోజు అయిపోయింది" ఎంచుకోండి. రేపు మళ్ళీ వస్తుంది.'),
  ],
  '/desk/:id': [
    _Q('What do I do with a new order?', 'కొత్త ఆర్డర్ వస్తే ఏం చేయాలి?', 'Tap how many minutes it takes. That accepts it.',
        'ఎన్ని నిమిషాలు పడుతుందో నొక్కండి. ఒప్పుకున్నట్టే.', [
      'One button on the same row is the next step: Ready, Given, Delivered. The customer is told.',
      'Tapping "Given" with cash also makes the bill. To reject, tap the order itself.',
    ], [
      'అదే వరుసలో ఒక్క బటన్ తర్వాతి పని: రెడీ, ఇచ్చాను, డెలివరీ అయింది. కస్టమర్‌కి తెలుస్తుంది.',
      'ఇచ్చాను · క్యాష్ నొక్కితే బిల్లు కూడా అవుతుంది. వద్దు అనడానికి ఆర్డర్ మీద నొక్కండి.',
    ]),
    _Q('Some items are not available', 'కొన్ని ఐటమ్స్ లేవు', 'Tap "Some are not there" on the order. They are removed and the customer is told.',
        'ఆర్డర్‌లో "కొన్ని లేవు" నొక్కండి. వాటిని తీసేసి కస్టమర్‌కి చెప్తాం.'),
  ],
  '/pos/:id/day': [
    _Q('How do I close the day?', 'రోజు ఎలా ముగించాలి?', 'Check the online money, then type the cash in the drawer.',
        'ఆన్‌లైన్ డబ్బు సరిచూసి, డ్రాయర్‌లో ఉన్న క్యాష్ రాయండి.', [
      'Compare today\'s online money with your bank app.',
      'Type the cash in the drawer. The difference shows at once.',
      "Close the day, and send today's sales on WhatsApp.",
    ], [
      'ఈ రోజు ఆన్‌లైన్ డబ్బు బ్యాంక్ యాప్‌తో పోల్చండి.',
      'డ్రాయర్‌లో క్యాష్ రాయండి. తేడా వెంటనే కనిపిస్తుంది.',
      'ముగించి, ఈ రోజు అమ్మకం WhatsApp కి పంపండి.',
    ]),
    _Q('Can I change it after closing?', 'ముగించాక మార్చొచ్చా?', 'No, closing is final. It asks you once before closing.',
        'మార్చలేం. అందుకే ముగించే ముందు ఒకసారి అడుగుతుంది.'),
  ],
  '/biz/:id/staff/today': [
    _Q('How do I mark someone?', 'ఒకరి హాజరు ఎలా వేయాలి?', 'Tap the person, then one big button.', 'వాళ్ల పేరు నొక్కి, ఒక పెద్ద బటన్ నొక్కండి.', [
      'Present, Absent, Overtime or Leave.',
    ], [
      'వచ్చారు, రాలేదు, ఎక్కువ గంటలు, లేదా సెలవు.',
    ]),
    _Q('How do I mark myself?', 'నా హాజరు ఎలా వేయాలి?', 'Tap the big button at the bottom.', 'కింద ఉన్న పెద్ద బటన్ నొక్కండి.'),
  ],
  '/pos/:id/customers': [
    _Q('How do I add a customer?', 'కస్టమర్‌ని ఎలా చేర్చాలి?', 'Tap the big button, then give the name and phone.',
        'పెద్ద బటన్ నొక్కి, పేరు, ఫోన్ ఇవ్వండి.'),
    _Q('How do I see what one customer owes?', 'ఒక కస్టమర్ ఎంత ఇవ్వాలో ఎలా చూడాలి?', 'Tap the customer: their bills and payments open.',
        'కస్టమర్ పేరు నొక్కండి: బిల్లులు, చెల్లింపులు తెరుచుకుంటాయి.'),
  ],
  '/pos/:id/link': [
    _Q('What is my shop link for?', 'షాప్ లింక్ దేనికి?',
        'A free page for your shop. Customers order from it without the app, and the order comes to your Live orders.',
        'మీ షాప్‌కి ఉచిత పేజీ. యాప్ లేని కస్టమర్ కూడా ఆర్డర్ చేస్తారు, ఆర్డర్ మీ Live orders లోకి వస్తుంది.'),
    _Q('Where does the money go?', 'డబ్బు ఎక్కడికి వస్తుంది?', 'To your own UPI. ASKODOX does not hold it.',
        'మీ సొంత UPI కే వస్తుంది. ASKODOX దగ్గర ఉండదు.'),
  ],
  '/me/payments': [
    _Q('Is this my bank balance?', 'ఇది నా బ్యాంక్ బ్యాలెన్సా?',
        'No. These totals come from your phone\'s notifications. Check big amounts in your bank app.',
        'కాదు. ఈ లెక్క ఫోన్ నోటిఫికేషన్ల నుంచి వస్తుంది. పెద్ద మొత్తాలు బ్యాంక్ యాప్‌లో చూసుకోండి.'),
    _Q('How do I show my QR?', 'నా QR ఎలా చూపించాలి?', 'Tap "Show my QR".', '"నా QR చూపించు" నొక్కండి.'),
  ],
};

/// The questions of a page: its own, then the general ones from its help (never empty for a page that has help).
List<AskodoxPageQuestion> askodoxQuestionsFor(String pattern) {
  final own = askodoxPageQuestions[pattern] ?? const <AskodoxPageQuestion>[];
  final help = askodoxEyeHelpFor(pattern);
  // "Being built" / sign-in / team pages say for themselves what they are: no general question there.
  final forwards = pattern.startsWith('/my-shop/') || pattern.startsWith('/catalog-');
  if (help == null || help.stepsEn.isEmpty || (askodoxScreenHelpIsExempt(pattern) && !forwards)) return own;
  return [
    ...own,
    AskodoxPageQuestion(
      'What is this page for?',
      'ఈ పేజీ దేనికి?',
      'This is ${help.titleEn}. ${help.stepsEn.first}',
      'ఇది ${help.titleTe}. ${help.stepsTe.first}',
    ),
    if (own.isEmpty && help.stepsEn.length > 1)
      AskodoxPageQuestion('What can I do here?', 'ఇక్కడ ఏం చేయొచ్చు?', 'You can do these here.', 'ఇక్కడ ఇవి చేయొచ్చు.',
          help.stepsEn, help.stepsTe),
  ];
}

/// "అర్థం కాలేదు" (owner 2026-12-28): what the page is for, then everything one can do on it, one short step each. Null = a page
/// with no help of its own.
AskodoxPageQuestion? askodoxExplainPage(String pattern) {
  final help = askodoxEyeHelpFor(pattern);
  if (help == null || help.stepsEn.isEmpty) return null;
  return AskodoxPageQuestion('I did not understand this page', 'ఈ పేజీ అర్థం కాలేదు', 'This is ${help.titleEn}. You can do these here.',
      'ఇది ${help.titleTe}. ఇక్కడ ఇవి చేయొచ్చు.', help.stepsEn, help.stepsTe);
}
