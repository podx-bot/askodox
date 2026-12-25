import '../../core/i18n/app_words.dart';
import '../print/askodox_paper.dart';

/// The bill on paper (owner 2026-12-25: "print it, stick it on the packet and send it; on the phone it looks another
/// way"). Two papers from the ONE bill record: the full bill and the packet label. Here is only WHAT stands on them;
/// the paper's size decides how it is laid out (`../print/askodox_paper.dart`).

String _text(Object? value) => '${value ?? ''}'.trim();

List<Map<String, Object?>> _maps(Object? list) =>
    (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

/// "Rs 1,240": the built-in PDF letters have no rupee sign.
String askodoxTalkBillRs(Object? value) {
  final n = value is num ? value.round() : 0;
  var s = '${n.abs()}';
  if (s.length > 3) {
    final tail = s.substring(s.length - 3);
    s = '${s.substring(0, s.length - 3).replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+$)'), (m) => '${m[1]},')},$tail';
  }
  return '${n < 0 ? '- ' : ''}Rs $s';
}

/// Under every estimated time, on the phone and on paper.
String askodoxTalkEstimateLine(bool te) => askodoxWords(te, 'ఇది అంచనా మాత్రమే. ముందు ఉన్నవారిని బట్టి కొంచెం అటూ ఇటూ అవుతుంది.',
    'Only an estimate: it moves a little with those before you.');

typedef _R = AskodoxPaperRow;

Map<String, Object?> _map(Object? value) => value is Map ? value.cast<String, Object?>() : const {};

/// [place] = where it goes now (it may have been changed after the yes).
AskodoxPaperContent askodoxTalkBillPaper(Map<String, Object?> bill, {required bool te, String place = ''}) {
  final buyer = _map(bill['buyer']), turn = _map(bill['turn']);
  final called = _text(bill['person_called']), title = _text(bill['paper_called']);
  num n(String key) => bill[key] is num ? bill[key]! as num : 0;
  List<_R> fact(String name, Object? value) => [if (_text(value).isNotEmpty) _R.fact(name, _text(value))];
  return AskodoxPaperContent([
    _R.text(_text(bill['shop']), size: 17, bold: true),
    if (_text(bill['shop_address']).isNotEmpty) _R.text(_text(bill['shop_address'])),
    const _R.gap(4),
    if (title.isNotEmpty) _R.text(title, size: 13, bold: true),
    _R.text(askodoxWords(te, 'డెమో బిల్లు: నిజమైన ఆర్డర్ కాదు, పన్ను బిల్లు కాదు', 'Demo bill: not a real order, not a tax invoice'), size: 8.5),
    const _R.rule(),
    ...fact(askodoxWords(te, 'బిల్లు నంబర్', 'Bill number'), bill['no']),
    ...fact(askodoxWords(te, 'తేదీ', 'Date'), bill['date']),
    ...fact(called.isNotEmpty ? called : askodoxWords(te, 'కస్టమర్ పేరు', 'Customer'), buyer['name']),
    ...fact(askodoxWords(te, 'ఫోన్', 'Phone'), buyer['phone']),
    if (turn.isNotEmpty) ...[
      ...fact(_text(turn['called']), turn['number']),
      ...fact(askodoxWords(te, 'ముందు ఉన్నవారు', 'Before you'), turn['ahead']),
      ...fact(askodoxWords(te, 'అంచనా విజిటింగ్ టైం', 'Estimated visiting time'), turn['at']),
      _R.text(askodoxTalkEstimateLine(te), size: 8),
    ],
    ...fact(askodoxWords(te, 'అడ్రస్', 'Address'), place),
    for (final d in _maps(bill['details'])) ...fact(_text(d['label']), d['value']),
    ...fact(askodoxWords(te, 'గమనిక', 'Note'), bill['note']),
    const _R.rule(),
    for (final line in _maps(bill['lines'])) ...[
      _R.pair([_text(line['name']), _text(line['option'])].where((t) => t.isNotEmpty).join(', '), askodoxTalkBillRs(line['amount']), bold: true),
      _R.text('${line['qty'] ?? 1} x ${askodoxTalkBillRs(line['price'])}', size: 9),
      const _R.gap(3),
    ],
    const _R.rule(),
    if (n('off') > 0) _R.pair(_text(bill['offer']), askodoxTalkBillRs(-n('off'))),
    if (bill['delivery'] == true)
      _R.pair(askodoxWords(te, 'డెలివరీ', 'Delivery'),
          n('delivery_fee') == 0 ? askodoxWords(te, 'ఉచితం', 'Free') : askodoxTalkBillRs(n('delivery_fee'))),
    _R.pair(askodoxWords(te, 'కట్టాల్సింది', 'To pay'), askodoxTalkBillRs(n('total')), size: 13, bold: true),
    if (n('saved_all') > 0) _R.pair(askodoxWords(te, 'మొత్తం తగ్గింది', 'Saved in all'), askodoxTalkBillRs(n('saved_all'))),
    if (_text(bill['rules']).isNotEmpty) ...[
      const _R.rule(),
      _R.text(askodoxWords(te, 'షాప్ నియమాలు', 'Shop rules'), size: 9, bold: true),
      _R.text(_text(bill['rules']), size: 9),
    ],
  ]);
}

/// The paper stuck on the packet: big enough to read from a hand's distance. FROM / TO / RETURN stand in English too,
/// because a parcel passes through hands that may not read the shop's language.
AskodoxPaperContent askodoxTalkLabelPaper(Map<String, Object?> bill, {required bool te, String place = ''}) {
  final buyer = _map(bill['buyer']);
  final pin = RegExp(r'(?<!\d)[1-9]\d{5}(?!\d)').allMatches(place).lastOrNull?.group(0) ?? '';
  final shop = _text(bill['shop']), from = _text(bill['shop_address']), no = _text(bill['no']);
  // How many, never what: medicines and private things are nobody's business on the way. The bill goes inside.
  final count = _maps(bill['lines']).fold<int>(0, (sum, l) => sum + (l['qty'] is num ? (l['qty']! as num).round() : 1));
  String both(String telugu, String english) => te ? '$english / $telugu' : english;
  return AskodoxPaperContent([
    _R.box([
      _R.text(both('ఎవరికి', 'TO'), size: 9),
      _R.text(_text(buyer['name']), size: 17, bold: true),
      _R.text(place, size: 13),
      if (pin.isNotEmpty) _R.text('PIN $pin', size: 20, bold: true),
      if (_text(buyer['phone']).isNotEmpty) _R.text('Phone ${buyer['phone']}', size: 14, bold: true),
    ], bold: true),
    const _R.gap(),
    _R.box([
      _R.text(both('ఎవరి నుంచి', 'FROM'), size: 9),
      _R.text(shop, size: 12, bold: true),
      if (from.isNotEmpty) _R.text(from),
    ]),
    const _R.gap(),
    _R.box([
      _R.text(both('చేరకపోతే, తిరిగి పంపాలంటే', 'RETURN TO'), size: 9),
      _R.text([shop, from].where((t) => t.isNotEmpty).join(', ')),
      if (_text(bill['rules']).isNotEmpty) _R.text(_text(bill['rules']), size: 8),
    ]),
    const _R.gap(),
    _R.text('${askodoxWords(te, 'వస్తువులు (వివరాలు లోపలి బిల్లులో)', 'Items (details on the bill inside)')}: $count', size: 9.5),
    if (_text(bill['date']).isNotEmpty) _R.text(_text(bill['date']), size: 9),
    if (no.isNotEmpty) _R.barcode(no),
    _R.text(askodoxWords(te, 'డెమో: నిజమైన పార్సిల్ కాదు', 'DEMO: not a real parcel'), size: 9, bold: true),
  ], base: 263, single: true);
}
