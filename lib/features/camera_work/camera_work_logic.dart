/// "Do it with the camera" (owner 2026-12-11): the page's pure rules, kept apart so tests run without a camera.
/// Server: backend/app/services/camera_work.py. Design: docs/designs/camera-work/design_draft.md (section 10).
library;

import '../mentor/mentor_logic.dart';
import '../reel_machine/reel_machine_logic.dart';
import '../../core/i18n/app_words.dart';

typedef CameraJson = Map<String, Object?>;

/// The one yes / no / stop reader for this page: a short word ("అవును", "yes", "ok") or a whole phrase.
String askodoxCameraChoiceOf(String said) {
  final first = askodoxReelChoiceOf(said);
  return first.isNotEmpty ? first : askodoxMentorChoiceOf(said);
}

/// What a card is about, in the person's words.
String askodoxCameraKindTitle(String kind, bool te) => switch (kind) {
      'product' => askodoxWords(te, 'ఐటమ్ ప్యాకెట్', 'An item / packet'),
      'shelf' => askodoxWords(te, 'షెల్ఫ్ / కౌంటర్', 'A shelf / counter'),
      'menu_board' => askodoxWords(te, 'మెనూ / ధరల బోర్డు', 'A menu / price board'),
      'supplier_bill' => askodoxWords(te, 'సప్లయర్ బిల్లు', 'A supplier\'s bill'),
      'sale_slip' => askodoxWords(te, 'మన అమ్మకం బిల్లు', 'Our own sale bill'),
      'issued_bill' => askodoxWords(te, 'కస్టమర్ తెచ్చిన మన బిల్లు (రిటర్న్)', 'Our bill brought back (return)'),
      'video' => askodoxWords(te, 'షాప్ వీడియో', 'Shop video'),
      'ask_whose' => askodoxWords(te, 'ఇది ఏ బిల్లు?', 'Which bill is this?'),
      'no_bill' => askodoxWords(te, 'ఈ నంబర్ బిల్లు మన దగ్గర దొరకలేదు', 'No bill of ours has this number'),
      _ => askodoxWords(te, 'ఇది ఏమిటో స్పష్టంగా కనిపించలేదు', 'Could not tell what this is'),
    };

/// "When in doubt, confirm first" (owner 2026-12-11): the line shown AND spoken before a doubtful card.
String askodoxCameraCheckLine(String kind, String maybe, bool te) {
  final title = askodoxCameraKindTitle(kind, te);
  final other = maybe.isNotEmpty && maybe != kind ? askodoxCameraKindTitle(maybe, te) : '';
  if (te) {
    return 'ఇది $title అనుకుంటున్నాను${other.isEmpty ? '' : ', లేదా $other కావచ్చు'}. $title యేనా? '
        'అవును అంటే ముందుకు వెళ్తాను, సరిచెయ్యి అంటే ఏమిటో అడుగుతాను, కాదు అంటే వదిలేస్తాను. అవును అనే దాకా ఏమీ సేవ్ చేయను.';
  }
  return 'I think this is ${title.toLowerCase()}${other.isEmpty ? '' : ', or maybe ${other.toLowerCase()}'}. Is it? '
      'Yes goes on, change asks what it is, no leaves it. Nothing is saved before yes.';
}

/// The question when the bill's names do not say whose bill it is.
String askodoxCameraWhoseLine(bool te) => askodoxWords(te, 'ఇది ఏ బిల్లు? మనం అమ్మిన బిల్లా, సప్లయర్ బిల్లా, లేదా కస్టమర్ తెచ్చిన రిటర్న్ బిల్లా? చెప్పండి, తర్వాతే సేవ్ చేస్తాను.', 'Which bill is this? A bill we gave, a supplier\'s bill, or our bill brought back for a return? Say it, then I save.');

/// A kind said in words ("సప్లయర్ బిల్లు", "రిటర్న్", "షెల్ఫ్"...), or ''.
String askodoxCameraKindFromWords(String said) {
  final s = said.toLowerCase();
  bool any(List<String> words) => words.any(s.contains);
  if (any(['రిటర్న్', 'return', 'వాపస్', 'వెనక్కి'])) return 'issued_bill';
  if (any(['సప్లయర్', 'supplier', 'కొన్న', 'purchase', 'హోల్‌సేల్', 'wholesale'])) return 'supplier_bill';
  if (any(['అమ్మిన', 'అమ్మకం', 'మన బిల్లు', 'sale', 'sold', 'కస్టమర్ బిల్లు'])) return 'sale_slip';
  if (any(['మెనూ', 'menu', 'రేట్', 'rate board', 'price list', 'ధరల'])) return 'menu_board';
  if (any(['షెల్ఫ్', 'shelf', 'కౌంటర్', 'counter', 'రాక్', 'rack'])) return 'shelf';
  if (any(['ప్యాకెట్', 'packet', 'ఐటమ్', 'item', 'product', 'ప్రోడక్ట్'])) return 'product';
  return '';
}

/// The chips under "ఇది ఏమిటి?" (what the person can say it is), in the order the server gave.
const askodoxCameraChipKinds = ['product', 'shelf', 'menu_board', 'supplier_bill', 'sale_slip', 'issued_bill'];

int _int(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;
int? _intOrNull(Object? v) => v is num ? v.round() : null;

/// One sale-slip line the person can still change before "అవును".
class CameraSaleLine {
  CameraSaleLine(CameraJson m)
      : name = '${m['name'] ?? ''}',
        productId = m['product_id'] == null ? null : '${m['product_id']}',
        productName = '${m['product_name'] ?? ''}',
        sure = m['sure'] == true,
        unit = '${m['unit'] ?? 'pcs'}',
        qtyMilli = _intOrNull(m['qty_milli']),
        pricePaise = _intOrNull(m['unit_price_paise']),
        rateBp = _intOrNull(m['rate_bp']),
        askRate = m['ask_rate'] == true,
        blocked = '${m['blocked'] ?? ''}';

  final String name;
  String? productId;
  final String productName;
  bool sure;
  final String unit;
  int? qtyMilli;
  int? pricePaise;
  int? rateBp;
  bool askRate;
  final String blocked;
  bool keep = true;

  bool get isNew => productId == null;

  /// What still needs the person before a yes (empty = ready).
  List<String> get missing => [
        if (keep && (qtyMilli == null || qtyMilli! <= 0)) 'qty',
        if (keep && pricePaise == null) 'price',
        if (keep && !isNew && !sure) 'match',
        if (keep && isNew && askRate) 'rate',
        if (keep && blocked.isNotEmpty) blocked,
      ];

  int get amountPaise => ((qtyMilli ?? 0) * (pricePaise ?? 0) / 1000).round();

  CameraJson toJson() => {
        'name': name,
        if (productId != null) 'product_id': productId,
        'qty_milli': qtyMilli ?? 0,
        'unit_price_paise': pricePaise ?? 0,
        'unit': unit,
        'rate_bp': rateBp ?? 0,
      };
}

/// The payment the card proposes, and what "కాదు" moves to (design 10: cash -> UPI -> ఖాతా).
const askodoxCameraPayOrder = ['cash', 'upi', 'credit'];

String askodoxCameraNextPay(String now) {
  final at = askodoxCameraPayOrder.indexOf(now);
  return askodoxCameraPayOrder[(at + 1) % askodoxCameraPayOrder.length];
}

String askodoxCameraPayWord(String pay, bool te) => switch (pay) {
      'upi' => 'UPI',
      'card' => askodoxWords(te, 'కార్డు', 'Card'),
      'credit' => askodoxWords(te, 'ఖాతా (బాకీ)', 'Credit (khata)'),
      _ => askodoxWords(te, 'క్యాష్', 'Cash'),
    };

/// The save body for a confirmed sale slip.
CameraJson askodoxCameraSaleBody(CameraJson read, List<CameraSaleLine> lines, String pay,
        {String? customerId, String photoSha = '', String photoB64 = ''}) =>
    {
      'card_nonce': '${read['card_nonce'] ?? ''}',
      'lines': [for (final l in lines.where((l) => l.keep)) l.toJson()],
      'pay': pay,
      if (customerId != null) 'customer_id': customerId,
      if (_int(read['part_paid_paise']) > 0) 'part_paid_paise': _int(read['part_paid_paise']),
      'bill_no': '${read['bill_no'] ?? ''}',
      'bill_date': '${read['bill_date'] ?? ''}',
      'photo_sha256': photoSha,
      if (photoB64.isNotEmpty) 'photo': photoB64,
    };

/// One return line: how much came back (starts at all that is left when the photo pointed at it, else 0).
class CameraReturnLine {
  CameraReturnLine(CameraJson m)
      : lineNo = _int(m['line_no']),
        name = '${m['name'] ?? ''}',
        unit = '${m['unit'] ?? 'pcs'}',
        leftMilli = _int(m['left_milli']),
        qtyMilli = _int(m['left_milli']),
        restock = m['restock'] != false;

  final int lineNo;
  final String name;
  final String unit;
  final int leftMilli;
  int qtyMilli;
  bool restock;
}

/// The save body for a confirmed return. A walk-in bill is always refunded; a customer who owes gets it off the dues.
CameraJson askodoxCameraReturnBody(CameraJson read, List<CameraReturnLine> lines,
    {required bool refund, String reason = '', String photoSha = '', String photoB64 = ''}) {
  final proposal =
      read['refund_proposal'] is Map ? Map<String, Object?>.from(read['refund_proposal'] as Map) : <String, Object?>{};
  return {
    'card_nonce': '${read['card_nonce'] ?? ''}',
    'invoice_id': '${read['invoice_id'] ?? ''}',
    'lines': [
      for (final l in lines.where((l) => l.qtyMilli > 0))
        {'line_no': l.lineNo, 'qty_milli': l.qtyMilli.clamp(0, l.leftMilli), 'restock': l.restock},
    ],
    'reason': reason.isNotEmpty ? reason : '${read['reason_proposal'] ?? 'not_wanted'}',
    'refund_how': refund || read['walk_in'] == true ? 'refund' : 'dues',
    'refund_method': '${proposal['method'] ?? 'cash'}',
    'photo_sha256': photoSha,
    if (photoB64.isNotEmpty) 'photo': photoB64,
  };
}

/// The video card's three answers (design 10: ask "with voice, or just the video?").
enum CameraReelChoice { voice, plain, none }

/// Items read from a shop video -> the reel request (draft clip tokens before the items are added; names after).
CameraJson askodoxCameraReelBody(List<CameraJson> items,
        {required bool voice, required bool te, required bool added}) =>
    {
      'items': [
        for (final m in items.where((m) => '${m['clip'] ?? ''}'.isNotEmpty).take(12))
          {
            'name': '${m['name'] ?? ''}',
            'price_paise': _int(m['price_paise']),
            if (!added) 'clip': '${m['clip']}',
          },
      ],
      'voice': voice,
      'lang': te ? 'te' : 'en',
      'by_name': added,
    };
