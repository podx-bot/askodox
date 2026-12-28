import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-16 ("తప్పు రాస్తే వెంటనే చెప్పాలి, ఇలా కాదు అలా అని, అన్ని పేజీల్లో"): the shape of what is being typed is
/// checked ON THE PHONE while the person types -- nothing typed is ever sent, logged or written into the spoken line.
/// Design: docs/designs/help-modes/design_draft.md.
///
/// Only shapes that are certain: a phone number, a PIN code, a GSTIN, an e-mail. Names, prices and places are never
/// judged. OTP / password / bank / UPI boxes are never read. It only tells; it never blocks Save.
enum AskodoxCheckKind { phone, pincode, gstin, email }

final _aside = RegExp(r'\([^)]*\)|（[^）]*）');

/// A box that takes more than one thing ("Phone, blouse, cake"), only a part of a number ("last 4 digits") or a rate.
final _mixed = RegExp(r'[/,%+]|\bor\b|\blast\b|\brate\b|\bref\b|maker|model|లేదా|చివరి|రేటు|కంపెనీ|మోడల్|\bया\b|आखिरी', caseSensitive: false);
final _phoneWord = RegExp(r'phone|mobile|whatsapp|ఫోన్|మొబైల్|వాట్సాప్|फ़ोन|फोन|मोबाइल|व्हाट्सएप', caseSensitive: false);
final _pinWord = RegExp(r'pin\s?code|postal code|పిన్\s?కోడ్|पिन\s?कोड', caseSensitive: false);
final _gstWord = RegExp(r'\bgstin\b|\bgst (no|number|నంబర్|నెంబర్)|జీఎస్టీ (నంబర్|నెంబర్)', caseSensitive: false);
final _mailWord = RegExp(r'e-?mail|ఈ-?మెయిల్|ఇమెయిల్|ई-?मेल', caseSensitive: false);

/// How long after the last key a wrong value is told.
const askodoxMistakeAfter = Duration(milliseconds: 2500);

/// What this box takes, from its own label and keyboard; null = never checked.
AskodoxCheckKind? askodoxCheckKind(String label, TextInputType keyboard) {
  final text = label.replaceAll(_aside, ' ').trim();
  if (text.isEmpty || _mixed.hasMatch(text)) return null;
  if (_gstWord.hasMatch(text)) return AskodoxCheckKind.gstin;
  if (_pinWord.hasMatch(text)) return AskodoxCheckKind.pincode;
  if (_mailWord.hasMatch(text)) return AskodoxCheckKind.email;
  // "Phone" on a plain text box can be a thing for sale or a phone model: the number keyboard must agree.
  final digits = keyboard.index == TextInputType.phone.index || keyboard.index == TextInputType.number.index;
  if (digits && _phoneWord.hasMatch(text)) return AskodoxCheckKind.phone;
  return null;
}

/// What is wrong, in plain words. [en] is the same sentence for every count, so another language is translated once.
@immutable
class AskodoxBoxMistake {
  const AskodoxBoxMistake({required this.sayEn, required this.sayTe, this.countEn = '', this.countTe = ''});

  /// Spoken (and shown): how it should be.
  final String sayEn;
  final String sayTe;

  /// Shown after it: what was written, as a count only ("You wrote 9, one short").
  final String countEn;
  final String countTe;

  String say(bool te) => te ? sayTe : askodoxInWords(sayEn);
  String count(bool te) => te ? countTe : askodoxInWords(countEn);
  String line(bool te) => [say(te), count(te)].where((s) => s.isNotEmpty).join(' ');
}

const _teNumbers = ['సున్నా', 'ఒకటి', 'రెండు', 'మూడు', 'నాలుగు', 'ఐదు', 'ఆరు', 'ఏడు', 'ఎనిమిది', 'తొమ్మిది'];
const _enNumbers = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine'];

(String, String) _counted(int wrote, int need) {
  final off = (wrote - need).abs();
  final en = off < 10 ? _enNumbers[off] : '$off';
  final te = off < 10 ? _teNumbers[off] : '$off';
  return wrote < need
      ? ('You wrote $wrote, $en short.', 'మీరు $wrote రాశారు, $te తక్కువ.')
      : ('You wrote $wrote, $en too many.', 'మీరు $wrote రాశారు, $te ఎక్కువ.');
}

/// Is [value] wrong for this kind of box? null = right, empty, or not for us to judge.
AskodoxBoxMistake? askodoxBoxMistake(AskodoxCheckKind kind, String value) {
  final v = value.trim();
  if (v.isEmpty) return null;
  switch (kind) {
    case AskodoxCheckKind.phone:
      final plain = v.replaceAll(RegExp(r'[\s\-().]'), '');
      if (plain.startsWith('+') && !plain.startsWith('+91')) return null; // another country's number
      if (!RegExp(r'^\+?\d+$').hasMatch(plain)) return null; // a name typed where a number or a name is fine
      var d = plain.replaceAll('+', '');
      if (RegExp(r'^1[89]00|^1860').hasMatch(d) && d.length >= 10) return null; // toll-free
      if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
      if (d.length == 11 && d.startsWith('0')) d = d.substring(1); // 0 + number, or a landline with its STD code
      if (d.length == 10) return null;
      final (en, te) = _counted(d.length, 10);
      return AskodoxBoxMistake(
          sayEn: 'A phone number needs 10 digits.', sayTe: 'ఫోన్ నంబర్‌కి 10 అంకెలు కావాలి.', countEn: en, countTe: te);
    case AskodoxCheckKind.pincode:
      final d = v.replaceAll(RegExp(r'\s'), '');
      if (RegExp(r'^[1-9]\d{5}$').hasMatch(d)) return null;
      final (en, te) = RegExp(r'^\d+$').hasMatch(d) && d.length != 6 ? _counted(d.length, 6) : ('', '');
      return AskodoxBoxMistake(
          sayEn: 'A PIN code needs 6 digits.', sayTe: 'పిన్ కోడ్‌కి 6 అంకెలు కావాలి.', countEn: en, countTe: te);
    case AskodoxCheckKind.gstin:
      final g = v.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();
      if (RegExp(r'^\d{2}[A-Z]{5}\d{4}[A-Z][0-9A-Z]{3}$').hasMatch(g)) return null;
      if (g.length != 15) {
        final (en, te) = _counted(g.length, 15);
        return AskodoxBoxMistake(
            sayEn: 'A GSTIN needs 15 letters and digits.',
            sayTe: 'GSTIN కి 15 అక్షరాలు, అంకెలు కావాలి.',
            countEn: en,
            countTe: te);
      }
      return const AskodoxBoxMistake(
          sayEn: 'This GSTIN is not in the right order. Copy it from the GST certificate.',
          sayTe: 'ఈ GSTIN వరుస సరిగ్గా లేదు. GST సర్టిఫికెట్‌లో ఉన్నట్టే రాయండి.');
    case AskodoxCheckKind.email:
      if (RegExp(r'^[^@\s]+@[^@\s.]+(\.[^@\s.]+)+$').hasMatch(v)) return null;
      return const AskodoxBoxMistake(
          sayEn: 'An e-mail address looks like name@gmail.com.', sayTe: 'ఈమెయిల్ ఇలా ఉండాలి: name@gmail.com.');
  }
}

/// A 48 px icon button for a layer that has no Overlay above it (a tooltip would fail there); named for screen readers.
Widget askodoxLayerIcon(String key, IconData icon, String label, VoidCallback onTap, {Color? color}) =>
    Semantics(
      button: true,
      label: label,
      child: InkWell(
        key: Key(key),
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 48, height: 48, child: Icon(icon, color: color ?? AskodoxLook.accentText)),
      ),
    );

/// The red ring on the box and the "ఇలా కాదు" card beside it. The card sits ABOVE the box when there is room, so it never
/// hides the box or the Save button under it; touches elsewhere reach the page.
class AskodoxMistakeLayer extends StatefulWidget {
  const AskodoxMistakeLayer({
    super.key,
    required this.element,
    required this.text,
    required this.te,
    required this.onFix,
    required this.onMute,
    required this.onClose,
  });

  /// The whole box on the page (it may go away at any moment).
  final Element element;
  final String text;
  final bool te;
  final VoidCallback onFix;
  final VoidCallback onMute;
  final VoidCallback onClose;

  @override
  State<AskodoxMistakeLayer> createState() => _AskodoxMistakeLayerState();
}

class _AskodoxMistakeLayerState extends State<AskodoxMistakeLayer> with SingleTickerProviderStateMixin {
  // The ring follows the box while the page scrolls or the keyboard moves it.
  late final AnimationController _tick =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  Rect? _rect(BuildContext context) {
    if (!widget.element.mounted) return null;
    final box = widget.element.renderObject;
    final me = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || me is! RenderBox || !me.attached || !me.hasSize) return null;
    return me.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  }

  Widget _card() {
    final te = widget.te;
    return Material(
      key: const Key('askodoxMistake'),
      color: AskodoxLook.sheet,
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.camRec, width: 2)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.warning_amber_rounded, size: 20, color: AskodoxLook.camRec),
            const SizedBox(width: 6),
            Expanded(
              child: Text(askodoxWords(te, 'ఇలా కాదు', 'Not like this'),
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AskodoxLook.camRec)),
            ),
            // No IconButton here: its tooltip needs an Overlay, and this layer sits above the app's own.
            askodoxLayerIcon('askodoxMistakeClose', Icons.close_rounded, askodoxWords(te, 'మూసేయి', 'Close'), widget.onClose,
                color: AskodoxLook.muted),
          ]),
          Text(widget.text,
              key: const Key('askodoxMistakeText'),
              style: TextStyle(fontSize: 15.5, height: 1.35, color: AskodoxLook.text)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            FilledButton(
              key: const Key('askodoxMistakeFix'),
              onPressed: widget.onFix,
              child: Text(askodoxWords(te, 'సరిచేస్తా', 'I will fix it')),
            ),
            TextButton(
              key: const Key('askodoxMistakeMute'),
              onPressed: widget.onMute,
              child: Text(askodoxWords(te, 'ఈ బాక్స్‌లో చెప్పకు', 'Do not tell me on this box')),
            ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, size) => AnimatedBuilder(
          animation: _tick,
          child: _card(),
          builder: (context, card) {
            final rect = _rect(context);
            final safeTop = MediaQuery.paddingOf(context).top + 4;
            final above = rect == null || rect.top - safeTop > 170;
            return Stack(children: [
              if (rect != null)
                Positioned.fromRect(
                  rect: rect.inflate(5),
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AskodoxLook.camRec.withValues(alpha: 0.6 + 0.4 * _tick.value), width: 3),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 12,
                right: 12,
                top: rect == null ? safeTop : (above ? null : rect.bottom + 12),
                bottom: rect != null && above ? size.maxHeight - rect.top + 12 : null,
                child: card!,
              ),
            ]);
          },
        ),
      );
}
