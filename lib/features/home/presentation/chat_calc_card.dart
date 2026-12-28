import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../domain/make_intent.dart';
import '../../pos/data/pos_repository.dart'
    show AskodoxJson, AskodoxPosException, askodoxPosInt, askodoxPosList, askodoxPosRepositoryProvider;
import '../../../core/i18n/app_words.dart';

/// True when the words may be a spoken sum or bill ("310, 410, 513 ఎంత?", "రాము కి: చికెన్ 2 కేజీ ..."), or the
/// one number that answers the open "rate ఎంత?" question. Only a pre-check: the server (`/api/pos/calc-bill`) decides
/// and answers "no card" for ordinary talk.
bool askodoxLooksLikeCalc(String text, {bool pending = false}) {
  final t = text.trim();
  if (t.isEmpty || t.length > 600) return false;
  // "పోస్టర్ / ఫోటో / design / price list తయారు చేయి" (owner 2026-12-03): never a bill -- the assistant answers.
  if (askodoxWantsCreation(t)) return false;
  // "10,000" / "1,50,000" = ONE number.
  final numbers = RegExp(r'\d+(?:,\d{2,3})*').allMatches(t).length;
  if (pending && numbers >= 1) return true;
  // The answer to "బిల్లు save చేయనా?": yes / no words go back to the waiting bill.
  if (pending && askodoxCalcYesNo.hasMatch(t)) return true;
  if (RegExp(r'బిల్లులు|\bbills\b|హిస్టరీ|history', caseSensitive: false).hasMatch(t) && numbers == 0) return true;
  // Standard measures (owner 2026-11-30): "బిర్యానీ 3 ప్లేట్లకి కొలతలు" / "recipe for 10 plates: ...".
  if (numbers >= 1 && RegExp(r'రెసిపీ|recipe|\bsop\b|కొలతలు|కొలత|measures?', caseSensitive: false).hasMatch(t)) return true;
  return numbers >= 2;
}

/// The chat's last words end in a question (an example may follow it): what is said next answers that.
bool askodoxAsksBack(String reply) {
  final t = reply.trimRight();
  return t.substring(t.length > 160 ? t.length - 160 : 0).contains(RegExp(r'[?？]'));
}

/// Short yes / no answers to "save చేయనా?" (same words as `_YES` / `_NO` in `chat_calc.py`).
final RegExp askodoxCalcYesNo = RegExp(
  r'^\s*(అవును|అవ్ను|సరే|ఓకే|ok|okay|yes|ya|yeah|haan|ha|हाँ|हां|ठीक|save|సేవ్|సేవ్\s*చేయి|సేవ్\s*చెయ్యి|'
  r'save\s*(it|chey|cheyi|karo)?|చేయి|చెయ్యి|కరో|कर\s*दो|done|వద్దు|కాదు|no|nope|cancel|నో|వద్దులే|नहीं|नही|mat|vaddu|'
  r'వొద్దు|తప్పు|wrong)\s*[.!]*\s*$',
  caseSensitive: false,
);

String _rupees(int paise) {
  final r = paise / 100;
  final whole = r == r.truncateToDouble();
  return '₹${whole ? r.toInt() : r.toStringAsFixed(2)}';
}

/// The bill made from spoken numbers (owner 2026-11-30): already saved in the person's name, so the card only asks
/// the next step -- WhatsApp or the QR. History cards list the saved bills when asked.
class AskodoxCalcBillCard extends StatefulWidget {
  const AskodoxCalcBillCard({super.key, required this.card, required this.te});

  /// Backend `/api/pos/calc-bill` card: {kind: calc_bill, id, customer, lines[{name, qty, unit, amount_paise}],
  /// total_paise, share_text, pay[{upi_link}]} or {kind: calc_history, bills[], total_paise}.
  final AskodoxJson card;
  final bool te;

  @override
  State<AskodoxCalcBillCard> createState() => _AskodoxCalcBillCardState();
}

class _AskodoxCalcBillCardState extends State<AskodoxCalcBillCard> {
  bool _qr = false;

  /// After Save, the server's saved card (with the pay link) replaces the shown one.
  AskodoxJson? _savedCard;
  bool _saving = false;
  bool _dropped = false;
  String _saveNote = '';

  AskodoxJson get _c => _savedCard ?? widget.card;

  /// Owner 2026-12-03: a bill is saved ONLY after the person's yes. Older servers send no `saved` = already saved.
  bool get _saved => _c['saved'] != false;

  Future<void> _confirm(bool save) async {
    final te = widget.te;
    setState(() => _saving = true);
    try {
      final out = await ProviderScope.containerOf(context, listen: false)
          .read(askodoxPosRepositoryProvider)
          .calcBillConfirm('${widget.card['id']}', save: save, te: te);
      if (!mounted) return;
      final card = out['card'];
      setState(() {
        _saving = false;
        if (save && card is Map) {
          _savedCard = Map<String, Object?>.from(card);
          _saveNote = '${out['reply'] ?? ''}';
        } else {
          _dropped = true;
          _saveNote = '${out['reply'] ?? (askodoxWords(te, 'సేవ్ చేయలేదు.', 'Not saved.'))}';
        }
      });
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveNote = e.kind == 'conflict'
            ? (askodoxWords(te, 'ఈ బిల్లు సమయం అయిపోయింది — మళ్ళీ చెప్పండి.', 'This bill expired — please say it again.'))
            : e.message(te);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveNote = askodoxWords(te, 'ఇప్పుడు save కాలేదు, మళ్ళీ నొక్కండి.', 'Could not save now, tap again.');
      });
    }
  }

  String? get _upi {
    for (final p in askodoxPosList(_c['pay'])) {
      final link = '${p['upi_link'] ?? ''}';
      if (link.startsWith('upi://')) return link;
    }
    return null;
  }

  bool _linking = false;
  String _linked = '';

  /// The saved measures become the recipe of the same-named item in the person's shops (pos_recipes.py).
  Future<void> _linkRecipe(bool te) async {
    setState(() => _linking = true);
    String text;
    try {
      final out = await ProviderScope.containerOf(context, listen: false)
          .read(askodoxPosRepositoryProvider)
          .recipeFromChat('${_c['name']}');
      final shops = askodoxPosList(out['shops']);
      final done = shops.where((s) => s['saved'] == true).toList();
      final missing = {for (final s in shops) ...askodoxPosList(s['unmatched']).map((e) => '$e')}
        ..addAll(askodoxPosList(out['shops']).map((s) => '${s['missing_dish'] ?? ''}').where((e) => e.isNotEmpty));
      if (shops.isEmpty) {
        text = askodoxWords(te, 'మీకు ఇంకా షాప్ లేదు.', 'You have no shop yet.');
      } else if (done.isEmpty) {
        text = te
            ? 'మీ షాప్ ఐటమ్స్‌లో ఈ పేర్లు దొరకలేదు: ${missing.join(', ')}. ఆ పేర్లతో ఐటమ్స్ కలిపి మళ్ళీ నొక్కండి.'
            : askodoxFill('These names are not items in your shop: {0}. Add them and tap again.', [missing.join(', ')]);
      } else {
        text = te
            ? '✓ ${done.map((s) => s['shop']).join(', ')} లో కలిపాను: ఇక ప్రతి బిల్‌కి స్టాక్ తగ్గుతుంది.'
                '${missing.isEmpty ? '' : ' కలపనివి: ${missing.join(', ')}'}'
            : askodoxFill('✓ Linked in {0}: every bill now takes the stock out.{1}', [done.map((s) => s['shop']).join(', '), missing.isEmpty ? '' : askodoxFill(' Not linked: {0}', [missing.join(', ')])]);
      }
    } on AskodoxPosException catch (e) {
      text = e.message(te);
    } catch (_) {
      text = askodoxWords(te, 'ఇప్పుడు కలపలేకపోయాను, మళ్ళీ ప్రయత్నించండి.', 'Could not link now, please try again.');
    }
    if (mounted) {
      setState(() {
        _linking = false;
        _linked = text;
      });
    }
  }

  Future<void> _whatsApp() async {
    final text = '${_c['share_text'] ?? ''}';
    await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), mode: LaunchMode.externalApplication);
  }

  Widget _box(List<Widget> children) => Container(
        key: ValueKey('askodoxCalcCard-${_c['kind']}'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _row(String left, String right, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
              child: Text(left,
                  style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: AskodoxLook.text))),
          Text(right,
              style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: AskodoxLook.text)),
        ]),
      );

  String _qty(AskodoxJson line) {
    final qty = line['qty'];
    final unit = '${line['unit'] ?? ''}';
    if (qty == null || (qty is num && qty == 1 && unit.isEmpty)) return '';
    final q = qty is num && qty == qty.truncate() ? '${qty.toInt()}' : '$qty';
    return ' $q${unit.isEmpty ? '' : ' $unit'}';
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    if ('${_c['kind']}' == 'sop') {
      // The person's own standard measures, scaled to what they asked (or just saved).
      final lines = askodoxPosList(_c['lines']);
      final steps = '${_c['steps'] ?? ''}';
      String qty(Object? q) {
        final n = q is num ? q : num.tryParse('$q') ?? 0;
        return n == n.truncate() ? '${n.toInt()}' : n.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
      }
      return _box([
        Text('${_c['name']} · ${qty(_c['batch'])} ${_c['batch_unit'] ?? ''} · v${_c['version'] ?? 1}',
            key: const Key('askodoxSopTitle'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
        const SizedBox(height: 6),
        for (final l in lines) _row('${l['name']}', '${qty(l['qty'])} ${l['unit'] ?? ''}'.trim()),
        if (steps.isNotEmpty) ...[
          Divider(color: AskodoxLook.line),
          Text(steps, style: TextStyle(fontSize: 13.5, height: 1.5, color: AskodoxLook.muted)),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('askodoxSopToStock'),
          onPressed: _linking ? null : () => _linkRecipe(te),
          icon: const Icon(Icons.inventory_2_outlined),
          label: Text(askodoxWords(te, 'బిల్ వేసినప్పుడు స్టాక్ తగ్గేలా కలుపు', 'Take stock out with every bill')),
        ),
        if (_linked.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_linked, key: const Key('askodoxSopLinked'), style: const TextStyle(fontSize: 12.5)),
          ),
      ]);
    }
    if ('${_c['kind']}' == 'calc_history') {
      final bills = askodoxPosList(_c['bills']);
      return _box([
        for (final b in bills)
          _row('${b['at']}${'${b['customer']}'.isEmpty ? '' : ' · ${b['customer']}'}', _rupees(askodoxPosInt(b['total_paise']))),
        if (bills.isNotEmpty) Divider(color: AskodoxLook.line),
        _row(askodoxWords(te, 'మొత్తం', 'Total'), _rupees(askodoxPosInt(_c['total_paise'])), bold: true),
      ]);
    }
    final lines = askodoxPosList(_c['lines']);
    final upi = _upi;
    return _box([
      if ('${_c['customer'] ?? ''}'.isNotEmpty)
        Text('${_c['customer']}',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
      for (final l in lines) _row('${l['name']}${_qty(l)}', _rupees(askodoxPosInt(l['amount_paise']))),
      Divider(color: AskodoxLook.line),
      _row(askodoxWords(te, 'మొత్తం', 'Total'), _rupees(askodoxPosInt(_c['total_paise'])), bold: true),
      const SizedBox(height: 10),
      if (_saveNote.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_saveNote, key: const Key('askodoxCalcSaveNote'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
        ),
      if (!_saved && !_dropped)
        Row(children: [
          Expanded(
            child: FilledButton(
              key: const Key('askodoxCalcSave'),
              style: FilledButton.styleFrom(
                  backgroundColor: AskodoxLook.accent,
                  foregroundColor: AskodoxLook.onAccent,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: _saving ? null : () => _confirm(true),
              child: Text(askodoxWords(te, 'సేవ్ చేయి', 'Save bill'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              key: const Key('askodoxCalcDontSave'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  side: BorderSide(color: AskodoxLook.line, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: _saving ? null : () => _confirm(false),
              child: Text(askodoxWords(te, 'వద్దు', "Don't save"), style: TextStyle(color: AskodoxLook.text)),
            ),
          ),
        ]),
      if (_saved)
      Row(children: [
        Expanded(
          child: FilledButton(
            key: const Key('askodoxCalcWhatsApp'),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent,
                foregroundColor: AskodoxLook.onAccent,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: _whatsApp,
            child: const Text('WhatsApp', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxCalcQr'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                side: BorderSide(color: AskodoxLook.line, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: () => setState(() => _qr = !_qr),
            child: Text(askodoxWords(te, 'QR చూపించు', 'Show QR'), style: TextStyle(color: AskodoxLook.text)),
          ),
        ),
      ]),
      if (_saved && _qr)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: upi == null
              ? TextButton(
                  key: const Key('askodoxCalcAddUpi'),
                  onPressed: () => context.push('/me/payment-methods'),
                  child: Text(askodoxWords(te, 'మీ UPI ఇంకా పెట్టలేదు, ఇప్పుడు పెట్టండి', 'Add your UPI first')),
                )
              : Center(
                  child: Container(
                    key: const Key('askodoxCalcQrCode'),
                    padding: const EdgeInsets.all(10),
                    color: AskodoxLook.paperWhite,
                    child: QrImageView(data: upi, size: 200, backgroundColor: AskodoxLook.paperWhite),
                  ),
                ),
        ),
    ]);
  }
}
