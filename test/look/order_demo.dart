/// Made-up order data for the new look's tests and pictures (docs/designs/new-look, part 3). No real shop or person.
library;

Map<String, Object?>? orderDemoAnswer(String path, {DateTime? now}) {
  final t = now ?? DateTime(2026, 12, 28, 19);
  String at(int minutes) => t.subtract(Duration(minutes: minutes)).toIso8601String();
  if (path.contains('/auto-setup/ready/')) {
    const about = {
      'broiler': 'కూరకి, వేపుడికి వాడే మామూలు కోడి మాంసం.',
      'skinless': 'తోలు తీసిన కోడి మాంసం. నూనె తక్కువ పట్టే కూరలకి.',
      'boneless': 'ఎముకలు లేని ముక్కలు. పిల్లలకి, కబాబ్‌లకి సులువు.',
      'country': 'ఊరి కోడి మాంసం. నెమ్మదిగా ఉడికించి పులుసు చేస్తారు.',
      'liver': 'కోడి లివర్. వేపుడికి వాడతారు.',
      'eggs': 'కూరకి, ఆమ్లెట్‌కి, ఉడకబెట్టి తినడానికి.',
    };
    Map<String, Object?> row(String key, String te, int paise, String unit, List<(String, String)> facts) => {
          'key': key, 'product_id': '', 'name': key, 'name_te': te, 'unit': unit, 'price_paise': paise, 'price_now': 0, 'ask_price': false,
          'about': about[key] ?? '',
          'facts': [for (final f in facts) {'key': f.$1, 'label': {'en': f.$1, 'te': f.$1}, 'value': {'en': f.$2, 'te': f.$2}}],
          'questions': const <Map<String, Object?>>[],
        };
    return {
      'state': 'ready', 'registered': false, 'new': 6, 'fills': 0,
      'items': [
        row('broiler', 'బ్రాయిలర్ చికెన్', 24000, 'kg', [('తోలు', 'తోలుతో'), ('తాజా', 'తాజా')]),
        row('skinless', 'స్కిన్‌లెస్ చికెన్', 27000, 'kg', [('తోలు', 'తోలు లేకుండా'), ('తాజా', 'తాజా')]),
        row('boneless', 'బోన్‌లెస్ చికెన్', 38000, 'kg', [('ఎముక', 'ఎముక లేకుండా')]),
        row('country', 'నాటు కోడి', 60000, 'kg', [('తాజా', 'తాజా')]),
        row('liver', 'చికెన్ లివర్', 16000, 'kg', const []),
        row('eggs', 'గుడ్లు', 700, 'pcs', const []),
      ],
    };
  }
  if (path.endsWith('/order-desk/resolve')) {
    return {
      'open': true,
      'business': {'id': 'S2', 'name': 'శ్రీ లక్ష్మి హోటల్', 'gst': false},
      'modes': const ['dine_in', 'takeaway', 'delivery'],
      'menu': [
        _item('m1', 'Idli', 'ఇడ్లీ', 3000, 'ప్లేట్', 'టిఫిన్', food: 'veg'),
        _item('m2', 'Masala dosa', 'మసాలా దోశ', 6000, 'ఒకటి', 'టిఫిన్', food: 'veg'),
        {
          ..._item('m3', 'Chicken biryani', 'స్పెషల్ హైదరాబాదీ చికెన్ దమ్ బిర్యానీ', 18000, 'ప్లేట్', 'భోజనం',
              food: 'nonveg', rating: {'average': 4.5, 'count': 12}),
          'about': 'బాస్మతి బియ్యం, తాజా చికెన్‌తో రోజూ పొద్దున చేసిన దమ్ బిర్యానీ. రైతా, సాలన్ కూడా ఇస్తాం.',
          'choices': orderDemoChoices,
        },
        _item('m4', 'Curd rice', 'పెరుగన్నం', 5000, 'ప్లేట్', 'భోజనం', food: 'veg', available: false),
        {..._item('m5', 'Cake', 'పుట్టినరోజు కేక్', 0, 'ఒకటి', 'భోజనం'), 'ask_price': true},
      ],
      'last_items': const <Object>[],
      'brings': {
        'delivery': {'minutes': 35, 'how': 'trip', 'te': 'ఈ రోజు 7:35 కి', 'en': 'today by 7:35 pm'},
        'fee_paise': 3000,
      },
      'welcome': {'visits_this_month': 3, 'favourite': 'Idli'},
    };
  }
  if (path.endsWith('/order-desk/mine')) {
    return {
      'orders': [
        {
          'id': 'o7', 'business_id': 'S2', 'business_name': 'శ్రీ లక్ష్మి హోటల్', 'kind': 'delivery', 'stage': 'preparing',
          'stage_text': {'te': 'తయారవుతోంది', 'en': 'Being made'},
        },
        {
          'id': 'o4', 'business_id': 'S3', 'business_name': 'రమణ కిరాణా', 'kind': 'takeaway', 'stage': 'done',
          'stage_text': {'te': 'పూర్తయింది', 'en': 'Done'},
        },
      ],
    };
  }
  if (path.contains('/order-desk/mine/')) {
    if (!RegExp(r'/mine/[^/]+(/pay-choice|/received)?$').hasMatch(path)) return null;
    return {
      'id': 'o7', 'business_id': 'S2', 'business_name': 'శ్రీ లక్ష్మి హోటల్', 'business_phone': '9999999999', 'kind': 'delivery',
      'stage': 'preparing', 'stage_text': {'te': 'తయారవుతోంది', 'en': 'Being made'},
      'flow': const ['placed', 'accepted', 'preparing', 'ready', 'out_for_delivery', 'delivered'],
      'timeline': [
        {'stage': 'placed', 'at': at(14)},
        {'stage': 'accepted', 'at': at(12)},
        {'stage': 'preparing', 'at': at(11)},
      ],
      'promise': {'te': 'రాత్రి 7:20 కి మీ దగ్గర ఉంటుంది', 'en': 'With you by 7:20 pm'},
      'items': [
        {'name': 'చికెన్ బిర్యానీ', 'qty': 2, 'price_paise': 18000, 'note': 'తక్కువ కారం'},
        {'name': 'పెరుగన్నం', 'qty': 1, 'price_paise': 5000, 'status': 'unavailable'},
      ],
      'estimate_paise': 36000, 'can_cancel': true,
    };
  }
  if (path == '/api/me/cart' || path == '/api/me/cart/items') {
    return {
      'total_paise': 38050,
      'shops': [
        {
          'business_id': 'S3', 'name': 'రమణ కిరాణా', 'total_paise': 20050, 'ok': true,
          'promise_text': {'te': 'ఈ రోజు సాయంత్రం 6 లోపు', 'en': 'By 6 this evening'},
          'lines': [
            {'product_id': 'p1', 'name': 'Oil', 'name_te': 'వేరుశనగ నూనె 1 లీటర్', 'qty': 1, 'line_paise': 15000, 'ok': true, 'note': 'కొత్త స్టాక్'},
            {'product_id': 'p2', 'name': 'Sugar', 'name_te': 'చక్కెర', 'qty': 1.5, 'line_paise': 5050, 'ok': true},
          ],
        },
        {
          'business_id': 'S2', 'name': 'శ్రీ లక్ష్మి హోటల్', 'total_paise': 18000, 'ok': true,
          'problems': const [
            {'code': 'closed', 'text': 'ఈ షాప్ ఇప్పుడు తెరిచి లేదు (closed right now).'},
            {'code': 'unavailable', 'product_id': 'm4', 'text': 'Curd rice ఈరోజు అయిపోయింది (finished for today).'},
          ],
          'lines': [
            {'product_id': 'm3', 'name': 'Biryani', 'name_te': 'చికెన్ బిర్యానీ', 'qty': 1, 'line_paise': 18000, 'ok': true},
            {'product_id': 'm4', 'name': 'Curd rice', 'name_te': 'పెరుగన్నం', 'qty': 1, 'ok': false, 'why': 'unavailable'},
            {'product_id': 'm6', 'name': 'Laddu', 'name_te': 'లడ్డు', 'qty': 3, 'ok': false, 'why': 'short', 'only_left': 2, 'left': 2},
          ],
        },
      ],
    };
  }
  return null;
}

/// The shop's side: one new order, one being made, one on the way.
List<Map<String, Object?>> orderDemoShop() => [
      {
        'id': 'n1', 'business_id': 'S1', 'kind': 'takeaway', 'stage': 'placed', 'customer_name': 'లక్ష్మి', 'estimate_paise': 42000,
        'items': [
          {'product_id': 'a', 'name': 'చికెన్ కిలో', 'qty': 1},
          {'product_id': 'b', 'name': 'మటన్ అర కిలో', 'qty': 1, 'note': 'చిన్న ముక్కలు'},
        ],
      },
      {
        'id': 'n2', 'business_id': 'S1', 'kind': 'delivery', 'stage': 'accepted', 'customer_name': 'కృష్ణ', 'estimate_paise': 60000,
        'items': [
          {'product_id': 'a', 'name': 'చికెన్ కిలో', 'qty': 2},
        ],
      },
      {
        'id': 'n3', 'business_id': 'S1', 'kind': 'takeaway', 'stage': 'ready', 'customer_name': 'సుబ్బారావు', 'estimate_paise': 24050,
        'items': [
          for (final n in ['చికెన్ కిలో', 'గుడ్లు డజను', 'లివర్', 'మసాలా', 'కొత్తిమీర']) {'product_id': n, 'name': n, 'qty': 1},
        ],
      },
    ];

Map<String, Object?> _item(String id, String name, String te, int paise, String unit, String group,
        {String food = '', bool available = true, Map<String, Object?>? rating}) =>
    {
      'id': id, 'name': name, 'name_te': te, 'price_paise': paise, 'unit': unit, 'available': available, 'menu_group': group,
      if (food.isNotEmpty) 'food_type': food,
      if (rating != null) 'rating': rating,
    };


/// What a biryani asks its buyer, as `item_page.py` gives it.
const orderDemoChoices = <Map<String, Object?>>[
  {
    'id': 'size', 'name': 'Which size?', 'name_te': 'ఏ సైజు?', 'name_hi': 'कौन सा साइज़?', 'many': false,
    'options': [
      {'id': 'single', 'name': 'Single', 'name_te': 'సింగిల్', 'name_hi': 'सिंगल', 'add_paise': 0},
      {'id': 'full', 'name': 'Full', 'name_te': 'ఫుల్', 'name_hi': 'फुल', 'add_paise': 12000},
      {'id': 'family', 'name': 'Family pack', 'name_te': 'ఫ్యామిలీ ప్యాక్', 'name_hi': 'फैमिली पैक', 'add_paise': 40000},
    ],
  },
  {
    'id': 'extra', 'name': 'Extras', 'name_te': 'ఎక్స్‌ట్రా కావాలా?', 'name_hi': 'एक्स्ट्रा', 'many': true,
    'options': [
      {'id': 'egg', 'name': 'Egg', 'name_te': 'గుడ్డు', 'name_hi': 'अंडा', 'add_paise': 1500},
      {'id': 'raita', 'name': 'Raita', 'name_te': 'పెరుగు చట్నీ', 'name_hi': 'रायता', 'add_paise': 0},
    ],
  },
];
