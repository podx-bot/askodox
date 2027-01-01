/// ONE name per shop page (owner 2026-11-24: "New bill" and "Counter bill" were two pins above the chat that opened
/// the SAME counter page). Route template (`<id>` = the shop) -> (English, Telugu). Every place that names one of these
/// pages takes the name from here: the Seller Money pages, the shop dashboard tiles, `/my-shop/<tool>` (chat buttons
/// and pins), the pins above the chat (old pins are renamed on load) and the screen guide. The chat's buttons
/// (backend `chat_actions.CATALOG`) are checked against this file by `test_chat_actions.py`.
/// A NEW shop page gets ONE line here; never give a page a second name somewhere else.
library;

const askodoxShopPageNames = <String, (String, String)>{
  '/pos/<id>/sale': ('Counter bill', 'కౌంటర్ బిల్లు'),
  '/pos/<id>/payment-alerts': ('Payment alerts', 'పేమెంట్ అలర్ట్స్'),
  '/pos/<id>/collect': ('Collect by UPI', 'UPI తో కట్టించుకోండి'),
  '/pos/<id>/deliveries': ('Send delivery', 'డెలివరీ పంపు'),
  '/pos/<id>/team': ('Workers & team', 'పని వాళ్ళు & టీమ్'),
  '/desk/<id>': ('Incoming orders', 'వచ్చిన ఆర్డర్లు'),
  '/pos/<id>/tables': ('Tables', 'టేబుల్స్'),
  '/pos/<id>/kitchen': ('Kitchen (KOT)', 'వంటగది KOT'),
  '/pos/<id>/items': ('Stock & barcodes', 'స్టాక్ & బార్‌కోడ్'),
  '/pos/<id>/suppliers': ('Purchases', 'కొనుగోళ్లు'),
  '/pos/<id>/stock-report': ('Expiry & stock value', 'ఎక్స్‌పైరీ & స్టాక్ విలువ'),
  '/pos/<id>/customers': ('Customer list', 'కస్టమర్ల లిస్ట్'),
  '/pos/<id>/dues': ('Baaki reminders', 'బాకీ గుర్తులు'),
  '/pos/<id>/agents': ('My team', 'నా టీమ్'),
  '/pos/<id>/invoices': ('Bills', 'బిల్లులు'),
  '/pos/<id>/day': ('Close the day', 'రోజు ముగింపు'),
  '/pos/<id>/gst': ('GST report', 'GST రిపోర్ట్'),
  '/pos/<id>/staff': ('Staff & roles', 'సిబ్బంది & పాత్రలు'),
  '/biz/<id>/staff/today': ('Today\'s attendance', 'ఈ రోజు హాజరు'),
  '/biz/<id>/staff/salary': ('Salary & advance', 'జీతాలు & అడ్వాన్స్'),
  '/biz/<id>/staff/split': ('Split an order', 'ఆర్డర్ పంచు'),
  '/pos/<id>/printer': ('Printer', 'ప్రింటర్'),
  '/pos/<id>/print': ('Print orders', 'ప్రింట్ ఆర్డర్లు'),
  '/pos/<id>/advance': ('Shop advance', 'షాప్ అడ్వాన్స్'),
  '/pos/<id>/selfshop': ('Self-shopping', 'సెల్ఫ్ షాపింగ్'),
  '/pos/<id>/desk-phone': ('ASKODOX Desk', 'ASKODOX డెస్క్'),
  '/pos/<id>/crm': ('Enquiries', 'ఎంక్వైరీలు'),
  '/biz/<id>/bookings': ('Bookings', 'బుకింగ్స్'),
  '/biz/<id>/jobs': ('Job cards', 'జాబ్ కార్డ్స్'),
  '/biz/<id>/monthly': ('Monthly members', 'నెలవారీ సభ్యులు'),
  '/biz/<id>/members': ('Members & attendance', 'సభ్యులు & హాజరు'),
  '/pos/<id>/yield': ('Yield & rates', 'యీల్డ్ & రేట్లు'),
  '/pos/<id>/returns': ('Returns', 'రిటర్న్స్'),
  '/pos/<id>/bargains': ('Bargain requests', 'బేరాలు'),
  // Owner 2026-12-25: the ONE camera page; the pages under it keep their routes, not a button of their own.
  '/pos/<id>/camera': ('Camera', 'కెమెరా'),
  '/pos/<id>/unload-live': ('Live camera', 'లైవ్ కెమెరా'),
  '/pos/<id>/camera-eyes': ('Camera eyes', 'కెమెరా కళ్ళు'),
  '/pos/<id>/camera-trial': ('Camera trial', 'కెమెరా ట్రయల్'),
  '/pos/<id>/camera-jobs': ('Camera jobs', 'కెమెరా పనులు'),
  '/pos/<id>/camera-work': ('Do it with the camera', 'కెమెరాతో పని'),
  '/pos/<id>/camera-ai': ('Camera AI', 'కెమెరా AI'),
  // Owner 2026-12-18 (step groups): pages that only opened from inside other pages now have a tile of their own.
  '/pos/<id>/prices': ('Change prices at once', 'ధరలు ఒకేసారి మార్చు'),
  '/pos/<id>/ready': ('Fill my shop', 'షాప్ అంతా నింపు'),
  '/pos/<id>/purchase-orders': ('Purchase orders', 'కొనుగోలు ఆర్డర్లు'),
  '/pos/<id>/automations': ('ASKODOX noticed', 'ASKODOX గమనించింది'),
  '/pos/<id>/brief': ('Today in the shop', 'షాప్‌లో ఈ రోజు'),
  '/pos/<id>/today': ('Today board', 'ఈ రోజు బోర్డు'),
  '/pos/<id>/plans': ('Shop plans', 'షాప్ ప్లాన్‌లు'),
  '/biz/<id>/staff': ('Staff & attendance', 'సిబ్బంది & హాజరు'),
};

/// `/my-shop/<tool>` (chat + pins, "the person's own shop") -> the shop page it opens.
const askodoxShopToolPages = <String, String>{
  'sale': '/pos/<id>/sale',
  'payment-alerts': '/pos/<id>/payment-alerts',
  'collect': '/pos/<id>/collect',
  'orders': '/desk/<id>',
  'send': '/pos/<id>/deliveries',
  'tables': '/pos/<id>/tables',
  'kitchen': '/pos/<id>/kitchen',
  'items': '/pos/<id>/items',
  'prices': '/pos/<id>/prices',
  'ready': '/pos/<id>/ready',
  'stock-in': '/pos/<id>/items',
  'suppliers': '/pos/<id>/suppliers',
  'expiry': '/pos/<id>/stock-report',
  'customers': '/pos/<id>/customers',
  'dues': '/pos/<id>/dues',
  'agents': '/pos/<id>/agents',
  'bills': '/pos/<id>/invoices',
  'day': '/pos/<id>/day',
  'today': '/pos/<id>/today',
  'gst': '/pos/<id>/gst',
  'staff': '/pos/<id>/staff',
  'attendance': '/biz/<id>/staff/today',
  'salary': '/biz/<id>/staff/salary',
  'split': '/biz/<id>/staff/split',
  'printer': '/pos/<id>/printer',
  'print': '/pos/<id>/print',
  'advance': '/pos/<id>/advance',
  'selfshop': '/pos/<id>/selfshop',
  'deskphone': '/pos/<id>/desk-phone',
  'returns': '/pos/<id>/returns',
  'bargains': '/pos/<id>/bargains',
  'camera': '/pos/<id>/camera',
  'live-camera': '/pos/<id>/unload-live',
  'camera-eyes': '/pos/<id>/camera',
  'camera-trial': '/pos/<id>/camera',
  'camera-jobs': '/pos/<id>/camera-jobs',
  'camera-work': '/pos/<id>/camera-work',
  'camera-ai': '/pos/<id>/camera-ai',
  'jobs': '/biz/<id>/jobs',
  'bookings': '/biz/<id>/bookings',
  'monthly': '/biz/<id>/monthly',
};

final _templates = [
  for (final t in askodoxShopPageNames.keys)
    (t, RegExp('^${t.split('<id>').map(RegExp.escape).join('([^/]+)')}\$')),
];

/// Which shop page a route opens, and for which shop: `/pos/A/sale` -> (page `/pos/<id>/sale`, shop `A`);
/// `/my-shop/sale` -> (page `/pos/<id>/sale`, shop `*` = the person's own shop); anything else -> (its path, shop "").
({String page, String shop}) askodoxShopPagePlace(String route) {
  final path = route.split('?').first;
  final mine = RegExp(r'^/my-shop/([^/]+)$').firstMatch(path);
  if (mine != null) {
    final page = askodoxShopToolPages[mine[1]];
    if (page != null) return (page: page, shop: '*');
  }
  for (final (template, re) in _templates) {
    final m = re.firstMatch(path);
    if (m != null) return (page: template, shop: m[1]!);
  }
  return (page: path, shop: '');
}

/// The one (English, Telugu) name of the shop page [route] opens; null when it is not a shop page.
(String, String)? askodoxShopPageName(String route) => askodoxShopPageNames[askodoxShopPagePlace(route).page];

/// Two routes open the same page: same shop page of the same shop ("/my-shop/sale" = any of the person's shops), or the
/// very same route for any other page.
bool askodoxSamePage(String a, String b) {
  final x = askodoxShopPagePlace(a), y = askodoxShopPagePlace(b);
  if (x.shop.isEmpty || y.shop.isEmpty) return a == b;
  return x.page == y.page && (x.shop == y.shop || x.shop == '*' || y.shop == '*');
}
