/// QR print (owner 2026-12-13, design docs/designs/qr-print section 15): the app's pure rules. The money is NEVER
/// worked out here: every total comes from the server's quote (the real bill engine), the paise from its pay request.
library;

import '../../core/i18n/app_words.dart';

const askodoxQrPrefix = 'ASKODOX-ORDER:';

/// The shop of a scanned / typed order code (`ASKODOX-ORDER:biz_x[:tbl_y]`), '' when it is not one.
String askodoxPrintShopOfCode(String code) {
  var text = code.trim();
  if (text.toUpperCase().startsWith(askodoxQrPrefix)) text = text.substring(askodoxQrPrefix.length);
  final first = text.split(':').firstWhere((p) => p.isNotEmpty, orElse: () => '');
  return RegExp(r'^biz_[A-Za-z0-9]{6,40}$').hasMatch(first) ? first : '';
}

/// `askodox.com/s/<slug>/print` (an app link) -> the in-app print page; null for any other path.
String? askodoxPrintLinkRoute(String path) {
  final m = RegExp(r'^/s/([A-Za-z0-9_-]{1,60})/print/?$').firstMatch(path);
  return m == null ? null : '/order-desk/print?slug=${m[1]}';
}

/// One uploaded file as the server's `url` says it (`.../print/files/<token>?pages=N&kind=K`).
class AskodoxPrintUpload {
  const AskodoxPrintUpload({required this.token, required this.pages, required this.kind});
  final String token;
  final int pages;

  /// pdf | image | other ("other" = office files: the customer says the page count, paid at the counter).
  final String kind;

  static AskodoxPrintUpload? fromUrl(Uri url) {
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    final token = segments.last;
    if (!token.startsWith('pf_')) return null;
    return AskodoxPrintUpload(
      token: token,
      pages: int.tryParse(url.queryParameters['pages'] ?? '') ?? 0,
      kind: url.queryParameters['kind'] ?? 'pdf',
    );
  }
}

/// How one file is to be printed (per FILE: the first file's choice fills the next ones).
class AskodoxPrintChoice {
  AskodoxPrintChoice({
    required this.token,
    required this.name,
    required this.kind,
    required this.pages,
    this.colour = 'bw',
    this.sides = 1,
    this.size = 'A4',
    this.copies = 1,
    this.range = '',
    this.toldPages = 0,
  });

  final String token;
  final String name;
  final String kind;
  final int pages;
  String colour;
  int sides;
  String size;
  int copies;
  String range;

  /// "other" files: the page count the customer told.
  int toldPages;

  bool get other => kind == 'other';

  /// The server's `FileOptionsIn`.
  Map<String, Object?> toJson() => {
        'token': token,
        'copies': copies,
        'colour': colour,
        'sides': sides,
        'size': size,
        if (!other && range.trim().isNotEmpty) 'range': range.trim(),
        if (other && toldPages > 0) 'pages': toldPages,
      };
}

/// The rates of the shop: which choices exist (chips show only those).
class AskodoxPrintRates {
  const AskodoxPrintRates(this.rows);
  final List<Map<String, Object?>> rows;

  bool has(String colour, int sides, String size) =>
      rows.any((r) => r['colour'] == colour && '${r['sides']}' == '$sides' && r['size'] == size);
  Set<String> get colours => {for (final r in rows) '${r['colour']}'};
  Set<int> get sides => {for (final r in rows) int.tryParse('${r['sides']}') ?? 1};
  List<String> get sizes => [
        for (final s in const ['A4', 'A3', 'Legal', '4x6', '5x7'])
          if (rows.any((r) => r['size'] == s)) s,
      ];
}

/// The first file's choice for a new file: same colour / sides / size when the shop has that rate.
void askodoxPrintFollowFirst(AskodoxPrintChoice first, AskodoxPrintChoice next, AskodoxPrintRates rates) {
  if (rates.has(first.colour, first.sides, first.size)) {
    next
      ..colour = first.colour
      ..sides = first.sides
      ..size = first.size;
  }
}

/// The block the quote and the send carry (`PrintIn`).
Map<String, Object?> askodoxPrintBlock(String draft, List<AskodoxPrintChoice> files, {bool? here, int? seenTotal}) => {
      'draft': draft,
      'files': [for (final f in files) f.toJson()],
      if (here != null) 'here': here,
      if (here != null) 'pay': here ? 'counter' : 'first',
      if (seenTotal != null) 'seen_total': seenTotal,
    };

/// "12 B&W A4" -- the short line of one file on the shop's card.
String askodoxPrintFileLine(Map<String, Object?> f, bool te) {
  final colour = f['colour'] == 'colour' ? (askodoxWords(te, 'కలర్', 'Colour')) : 'B&W';
  final sides = '${f['sides']}' == '2' ? (askodoxWords(te, ' · రెండు వైపులా', ' · both sides')) : '';
  final range = '${f['range'] ?? 'all'}';
  final pages = '${f['pages'] ?? 0}';
  final copies = int.tryParse('${f['copies'] ?? 1}') ?? 1;
  final rangeText = range == 'all' || range.isEmpty ? (te ? '$pages పేజీలు' : askodoxFill('{0} pages', [pages])) : (te ? 'పేజీలు $range' : askodoxFill('pages {0}', [range]));
  return '$rangeText · $colour ${f['size'] ?? 'A4'}$sides${copies > 1 ? ' · ×$copies' : ''}';
}

/// The money line of a print order for the shop (never claims money the shop has not confirmed).
String askodoxPrintMoneyLine(Map<String, Object?> p, bool te) {
  if (p['billed'] == true) return askodoxWords(te, 'డబ్బు అందింది ✓ (బిల్ అయింది)', 'Money in ✓ (billed)');
  if (p['paid_notice'] == true) {
    return askodoxWords(te, 'UPI వచ్చినట్టు ఉంది · ఖాతాలో చూసి "డబ్బు వచ్చింది" నొక్కండి', 'A UPI payment seems to match · check, then tap "Money in"');
  }
  if (p['customer_said_paid'] == true) {
    return askodoxWords(te, 'కస్టమర్ "కట్టాను" అన్నారు · ఖాతాలో చూడండి', 'The customer says paid · check your account');
  }
  if (p['pay_mode'] == 'counter') return askodoxWords(te, 'కౌంటర్‌లో కడతారు', 'Pays at the counter');
  return askodoxWords(te, 'డబ్బు ఇంకా రాలేదు', 'Money not in yet');
}
