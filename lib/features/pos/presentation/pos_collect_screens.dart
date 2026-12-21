import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/media_picker.dart';
import '../data/pos_hardware.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Reads the text inside a QR from a photo (camera or gallery). Injectable for tests.
abstract interface class AskodoxQrReader {
  /// The QR text; null when cancelled. Throws [AskodoxScanException] when no QR was found.
  Future<String?> read(String source);
}

class PhotoQrReader implements AskodoxQrReader {
  const PhotoQrReader(this._picker);
  final AskodoxMediaPicker _picker;

  @override
  Future<String?> read(String source) async {
    final picked = await _picker.pick(source);
    final photo = picked.where((p) => p.isImage).firstOrNull;
    if (photo == null) return null;
    final image = await askodoxDecodeForScan(photo.bytes, maxSide: 2000);
    final code = await compute(askodoxDecodeQrPixels, image);
    if (code == null) throw const AskodoxScanException('not_found');
    return code;
  }
}

final askodoxQrReaderProvider = Provider<AskodoxQrReader>((ref) => PhotoQrReader(ref.watch(askodoxMediaPickerProvider)));

/// Said BEFORE anyone relies on a payment: what each way of being paid can and cannot confirm.
class AskodoxPaymentOptionsNotice extends StatelessWidget {
  const AskodoxPaymentOptionsNotice({super.key, this.forBuyer = false});

  /// true = the payer's view (online order), false = the receiver's view (seller / shop / provider).
  final bool forBuyer;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final rows = forBuyer
        ? <(IconData, String, String)>[
            (Icons.qr_code_2, 'Direct UPI / bank: you pay the seller or provider directly. ASKODOX does not hold, refund or guarantee this money — pay only after you trust the deal, and keep the UTR.',
                'నేరుగా UPI / బ్యాంక్: మీరు విక్రేత / సర్వీస్ ప్రొవైడర్‌కి నేరుగా కడతారు. ఈ డబ్బుని ASKODOX పట్టుకోదు, తిరిగి ఇవ్వదు, హామీ ఇవ్వదు — నమ్మకం ఉన్నప్పుడే కట్టండి, UTR దాచుకోండి.'),
            (Icons.shield_outlined, 'Extra safety (coming): pay through a licensed third-party escrow partner — the money is released to the seller only on the terms you both accept (e.g. after delivery). Not available yet.',
                'అదనపు భద్రత (త్వరలో): లైసెన్స్ ఉన్న third-party escrow ద్వారా కట్టవచ్చు — మీరు ఇద్దరూ ఒప్పుకున్న షరతుల ప్రకారమే (ఉదా. డెలివరీ తర్వాత) డబ్బు విక్రేతకు విడుదల అవుతుంది. ఇంకా అందుబాటులో లేదు.'),
          ]
        : <(IconData, String, String)>[
            (Icons.notifications_none, 'Your own QR (PhonePe, Google Pay, Paytm, any bank): ASKODOX can only read the payment NOTIFICATION on your phone and say "received". Check your bank app before handing over goods.',
                'మీ సొంత QR (PhonePe, Google Pay, Paytm, ఏ బ్యాంక్ అయినా): మీ ఫోన్‌లో వచ్చే పేమెంట్ నోటిఫికేషన్‌ని మాత్రమే ASKODOX చదివి "అందింది" అని చెబుతుంది. సరుకు ఇచ్చే ముందు బ్యాంక్ యాప్‌లో చూసుకోండి.'),
            (Icons.verified_outlined, 'ASKODOX payment profile (optional): payments to its QR are reported by Razorpay before phones say "you received ₹…". Money still goes straight to your account.',
                'ASKODOX పేమెంట్ ప్రొఫైల్ (కావాలంటే): దాని QR కి వచ్చే పేమెంట్‌ని Razorpay "అందింది" అని చెప్పాకే ఫోన్ "మీకు ₹… అందాయి" అని చెబుతుంది. డబ్బు నేరుగా మీ ఖాతాకే.'),
            (Icons.shield_outlined, 'Escrow (coming, optional): for online deals where the buyer wants extra safety — a licensed third-party partner holds the money and releases it to you on the agreed terms. ASKODOX never holds it.',
                'Escrow (త్వరలో, కావాలంటేనే): online డీల్స్‌లో కొనేవారికి అదనపు భద్రత కావాలంటే — లైసెన్స్ ఉన్న third-party భాగస్వామి డబ్బు పట్టుకుని, ఒప్పుకున్న షరతుల ప్రకారం మీకు విడుదల చేస్తుంది. ASKODOX ఎప్పుడూ పట్టుకోదు.'),
          ];
    final title = Text(askodoxWords(te, 'ముందుగా తెలుసుకోండి', 'Know this first'), style: const TextStyle(fontWeight: FontWeight.w800));
    final lines = [
      for (final (icon, en, tel) in rows)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: const Color(0xFFC54F16)),
            const SizedBox(width: 8),
            Expanded(child: Text(te ? tel : en, style: const TextStyle(fontSize: 12))),
          ]),
        ),
    ];
    // The payer reads all of it before paying. The receiver always sees the first (safety) line;
    // the optional ways stay folded under "More" so the page stays neat.
    return Material(
      key: Key(forBuyer ? 'askodoxPayOptionsNoticeBuyer' : 'askodoxPayOptionsNotice'),
      color: const Color(0xFFF5F0DD),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(forBuyer ? 10 : 16)),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        if (forBuyer) ...lines,
        if (!forBuyer) ...[
          lines.first,
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('askodoxPayOptionsNoticeMore'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(askodoxWords(te, 'మరిన్ని', 'More'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              children: lines.skip(1).toList(),
            ),
          ),
        ],
      ]),
      ),
    );
  }
}
