/// "Do it with the camera" (owner 2026-12-11): the page's pure rules, kept apart so tests run without a camera.
/// Server: backend/app/services/camera_work.py. Design: docs/designs/camera-work/design_draft.md (section 10).
library;

import '../mentor/mentor_logic.dart';
import '../reel_machine/reel_machine_logic.dart';

typedef CameraJson = Map<String, Object?>;

/// The one yes / no / stop reader for this page: a short word ("అవును", "yes", "ok") or a whole phrase.
String askodoxCameraChoiceOf(String said) {
  final first = askodoxReelChoiceOf(said);
  return first.isNotEmpty ? first : askodoxMentorChoiceOf(said);
}

/// What a card is about, in the person's words.
String askodoxCameraKindTitle(String kind, bool te) => switch (kind) {
      'product' => te ? 'ఐటమ్ ప్యాకెట్' : 'An item / packet',
      'shelf' => te ? 'షెల్ఫ్ / కౌంటర్' : 'A shelf / counter',
      'menu_board' => te ? 'మెనూ / ధరల బోర్డు' : 'A menu / price board',
      'supplier_bill' => te ? 'సప్లయర్ బిల్లు' : 'A supplier\'s bill',
      'sale_slip' => te ? 'మన అమ్మకం బిల్లు' : 'Our own sale bill',
      'issued_bill' => te ? 'కస్టమర్ తెచ్చిన మన బిల్లు (రిటర్న్)' : 'Our bill brought back (return)',
      'video' => te ? 'షాప్ వీడియో' : 'Shop video',
      'ask_whose' => te ? 'ఇది మనం అమ్మిన బిల్లా?' : 'Is this a bill we gave?',
      'no_bill' => te ? 'ఈ నంబర్ బిల్లు మన దగ్గర దొరకలేదు' : 'No bill of ours has this number',
      _ => te ? 'ఇది ఏమిటో స్పష్టంగా కనిపించలేదు' : 'Could not tell what this is',
    };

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
      'card' => te ? 'కార్డు' : 'Card',
      'credit' => te ? 'ఖాతా (బాకీ)' : 'Credit (khata)',
      _ => te ? 'క్యాష్' : 'Cash',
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
CameraJson askodoxCameraReturnBody(CameraJson read, List<CameraReturnLine> lines, {required bool refund,
        String reason = '', String photoSha = '', String photoB64 = ''}) {
  final proposal = read['refund_proposal'] is Map ? Map<String, Object?>.from(read['refund_proposal'] as Map) : <String, Object?>{};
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
CameraJson askodoxCameraReelBody(List<CameraJson> items, {required bool voice, required bool te,
    required bool added}) =>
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
