import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../page_feedback/page_feedback.dart';

/// NEW LOOK, part 4 (approved picture 7 "డబ్బు"): the two faces of money, drawn only while [AskodoxLook.fresh] is on.
/// 1. [AskodoxStepScanFace] = "scan and pay": a teal card, whose bill, the amount, the QR on a white paper.
/// 2. [AskodoxStepMoneyFace] = the money is in / the bill is made: one gold card with the amount and one word.
class AskodoxStepScanFace extends StatelessWidget {
  const AskodoxStepScanFace({super.key, required this.data, required this.who, required this.amount, this.qrKey, this.shop = '', this.note = ''});

  /// The UPI link inside the QR.
  final String data;

  /// "రవి ఇవ్వాల్సింది": the line over the amount.
  final String who;
  final String amount;
  final Key? qrKey;
  final String shop;

  /// The line under the paper.
  final String note;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return LayoutBuilder(builder: (context, box) {
      final qr = (box.maxWidth - 96).clamp(150.0, 260.0);
      return Container(
        key: const Key('askodoxStepScanFace'),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        decoration: BoxDecoration(color: AskodoxLook.dock, borderRadius: BorderRadius.circular(28)),
        child: Column(children: [
          if (who.isNotEmpty)
            Text(who, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.sheet70)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(amount,
                style: const TextStyle(
                    fontSize: 44, height: 1.25, fontWeight: FontWeight.w700, color: AskodoxLook.mockPage, fontFeatures: AskodoxLook.figures)),
          ),
          const SizedBox(height: 12),
          ClipPath(
            clipper: const _TornEdge(),
            child: Container(
              // A QR is read on white, in the dark look too.
              color: AskodoxLook.mockPage,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                QrImageView(
                    key: qrKey, data: data, size: qr, padding: EdgeInsets.zero, backgroundColor: AskodoxLook.mockPage, errorCorrectionLevel: QrErrorCorrectLevel.M),
                const SizedBox(height: 10),
                SizedBox(
                  width: qr,
                  child: Text(askodoxWords(te, 'ఏ UPI యాప్‌తో అయినా స్కాన్ చేయండి', 'Scan with any UPI app'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.mockInk)),
                ),
                if (shop.isNotEmpty)
                  SizedBox(
                    width: qr,
                    child: Text(shop,
                        textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, height: 1.35, color: AskodoxLook.mockSub)),
                  ),
              ]),
            ),
          ),
          if (note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(note, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.sheet70)),
            ),
        ]),
      );
    });
  }
}

/// The paper's lower edge: small teeth, like a bill torn off the roll.
class _TornEdge extends CustomClipper<Path> {
  const _TornEdge();

  @override
  Path getClip(Size size) {
    const tooth = 8.0;
    final n = (size.width / (tooth * 2)).round().clamp(1, 200);
    final w = size.width / n;
    final path = Path()
      ..moveTo(0, 16)
      ..quadraticBezierTo(0, 0, 16, 0)
      ..lineTo(size.width - 16, 0)
      ..quadraticBezierTo(size.width, 0, size.width, 16)
      ..lineTo(size.width, size.height);
    for (var i = n; i > 0; i--) {
      path
        ..lineTo((i - .5) * w, size.height - tooth)
        ..lineTo((i - 1) * w, size.height);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_TornEdge old) => false;
}

/// One gold card: the amount, one word ("వచ్చింది"), one line (from whom, how). Showing it tells the page-feedback card
/// that the job is done, as the big ✓ of the older pages does.
class AskodoxStepMoneyFace extends StatefulWidget {
  const AskodoxStepMoneyFace({super.key, required this.amount, required this.word, this.sub = ''});
  final String amount;
  final String word;
  final String sub;

  @override
  State<AskodoxStepMoneyFace> createState() => _AskodoxStepMoneyFaceState();
}

class _AskodoxStepMoneyFaceState extends State<AskodoxStepMoneyFace> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AskodoxPageFeedback.instance.jobDone();
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        child: Container(
          key: const Key('askodoxStepDone'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
          decoration: BoxDecoration(color: AskodoxLook.accent, borderRadius: BorderRadius.circular(28)),
          child: Column(children: [
            Icon(Icons.check_circle_rounded, size: 44, color: AskodoxLook.onAccent),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(widget.amount,
                  key: const Key('askodoxStepBigNumber'),
                  style: TextStyle(
                      fontSize: 48, height: 1.2, fontWeight: FontWeight.w700, color: AskodoxLook.onAccent, fontFeatures: AskodoxLook.figures)),
            ),
            Text(widget.word,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.onAccent)),
            if (widget.sub.isNotEmpty)
              Text(widget.sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.onAccent)),
          ]),
        ),
      );
}
