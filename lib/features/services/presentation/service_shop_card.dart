import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../config/theme/askodox_look.dart';
import '../domain/service_logic.dart';
import 'proof_picker.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

/// One request on the SHOP's side (owner 2026-12-04, design canvas Q58UULGX8e93ZmtFLE4E5t "Shop"): Accept first
/// (never automatic; the full number only after Accept), copy number / amount, "₹299 మీ UPI కి వచ్చింది", 10-minute
/// timer, open the shop's own recharge app, optional txn id, "రీఛార్జ్ అయింది" / "చేయలేకపోయాను → డబ్బు వెనక్కి పంపాను".
class AskodoxServiceShopCard extends StatefulWidget {
  const AskodoxServiceShopCard({
    super.key,
    required this.request,
    required this.te,
    required this.onAction,
    this.onOpenApp,
    this.pickProof = askodoxPickProof,
  });

  final Map<String, Object?> request;
  final bool te;

  /// accept | money | done | cannot (with {txn_id} / {refunded}).
  final Future<void> Function(String action, Map<String, Object?> data) onAction;

  /// Opens the shop's recharge app (package, else its Play Store page).
  final Future<void> Function(Map<String, Object?> app)? onOpenApp;

  /// The recharge app's success screen as proof (gallery screenshot); tests pass their own.
  final AskodoxProofPicker pickProof;

  @override
  State<AskodoxServiceShopCard> createState() => _ShopCardState();
}

class _ShopCardState extends State<AskodoxServiceShopCard> {
  final _txn = TextEditingController();
  bool _busy = false;

  bool get te => widget.te;
  Map<String, Object?> get r => widget.request;

  @override
  void dispose() {
    _txn.dispose();
    super.dispose();
  }

  Future<void> _act(String action, [Map<String, Object?> data = const {}]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onAction(action, data);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _proof() async {
    final image = await widget.pickProof();
    if (image == null || !mounted) return;
    await _act('proof', {'image': image});
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'కాపీ అయింది', 'Copied'))));
  }

  Future<void> _cannot() async {
    final paid = r['state'] != 'offered' && r['state'] != 'accepted';
    final myTeamJob = r['team'] == true && r['worker'] is Map && (r['worker'] as Map)['me'] == true;
    if (!paid || myTeamJob) {  // staff hand it back: the next person gets it, the money stays with the shop
      await _act('cannot');
      return;
    }
    final sent = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(te ? 'కస్టమర్ పే చేశారు. ${r['amount']} అదే UPI కి వెనక్కి పంపారా?'
            : askodoxFill('The customer paid. Did you send {0} back to the same UPI?', [r['amount']])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(askodoxWords(te, 'ఇంకా లేదు', 'Not yet'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(askodoxWords(te, 'పంపాను', 'Yes, sent back'))),
        ],
      ),
    );
    if (sent == true) await _act('cannot', {'refunded': true});
  }

  @override
  Widget build(BuildContext context) {
    final state = '${r['state']}';
    // not taken yet: an outside shop's 'offered', or our team's request (it may be paid already) nobody accepted
    final offered = state == 'offered' || (r['team'] == true && r['accepted'] != true);
    final number = '${r['number'] ?? ''}';
    final shown = offered ? '${r['number_masked'] ?? number}' : askodoxReadBack(number);
    final plan = r['plan'] is Map ? r['plan'] as Map : null;
    final app = r['recharge_app'] is Map ? Map<String, Object?>.from(r['recharge_app'] as Map) : null;
    final moneySeen = r['money_seen'] == true;
    final left = r['complete_left_s'] as int?;
    final acceptLeft = r['accept_left_s'] as int?;
    Widget row(String k, Widget v) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Text(k, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            const Spacer(),
            v,
          ]),
        );
    final button = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    );
    return Card(
      key: ValueKey('askodoxServiceShopCard-${r['id']}'),
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: offered ? AskodoxLook.accent : AskodoxLook.line, width: offered ? 2 : 1)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'నంబర్', 'Number'), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                Text(shown, key: const Key('askodoxServiceShopNumber'),
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1)),
              ]),
            ),
            if (!offered && number.isNotEmpty)
              OutlinedButton(
                key: const Key('askodoxServiceCopyNumber'),
                onPressed: () => _copy(number),
                child: Text(askodoxWords(te, 'కాపీ', 'Copy')),
              ),
          ]),
          if (r['worker'] is Map && (r['worker'] as Map)['me'] != true)
            Text('${askodoxWords(te, 'పంపింది', 'With')}: ${(r['worker'] as Map)['name']}',
                key: const Key('askodoxServiceShopWorker'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
          if (r['team'] == true && r['worker'] == null && r['accepted'] != true)
            Text(askodoxWords(te, 'స్టాఫ్ ఎవరూ తీసుకోలేదు — మీరే చేయొచ్చు', 'No staff took it -- you can do it'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.warnStrong, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          row(askodoxWords(te, 'ఆపరేటర్', 'Operator'),
              Text('${r['operator_label'] ?? ''}${'${r['circle'] ?? ''}'.isNotEmpty ? ' · ${r['circle']}' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          row(
            askodoxWords(te, 'ప్లాన్ / మొత్తం', 'Plan / amount'),
            Row(children: [
              Text([
                '${r['amount']}',
                if (plan != null && (plan['data_gb_day'] as num? ?? 0) > 0) '${plan['data_gb_day']}GB',
                if (plan != null && (plan['days'] as num? ?? 0) > 0) (te ? askodoxHowMany(plan['days'], 'రోజు', 'రోజులు') : askodoxFill('{0} days', [plan['days']])),
              ].join(' · '), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (!offered)
                IconButton(
                  key: const Key('askodoxServiceCopyAmount'),
                  tooltip: askodoxWords(te, 'కాపీ', 'Copy'),
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () => _copy(((r['amount_paise'] as num? ?? 0) / 100).toStringAsFixed(0)),
                ),
            ]),
          ),
          if (!offered)
            Container(
              key: const Key('askodoxServiceShopMoney'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                  color: moneySeen ? AskodoxLook.tealTint : AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
              child: Text(
                moneySeen
                    ? (te ? '${r['amount']} మీ UPI కి వచ్చింది ✓' : askodoxFill('{0} reached your UPI ✓', [r['amount']]))
                    : state == 'paid'
                        ? (askodoxWords(te, 'కస్టమర్ పంపాను అన్నారు — మీ UPI లో చూడండి', 'The customer says paid -- check your UPI'))
                        : (askodoxWords(te, 'కస్టమర్ ఇంకా పే చేయలేదు', 'Not paid yet')),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          if (offered && acceptLeft != null)
            row(askodoxWords(te, 'ఒప్పుకోవడానికి', 'Accept within'), Text(askodoxServiceClock(acceptLeft),
                style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnStrong))),
          if (!offered && left != null && state != 'disputed')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: row(askodoxWords(te, 'మిగిలిన సమయం', 'Time left'), Text(askodoxServiceClock(left),
                  style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnStrong))),
            ),
          if (state == 'disputed')
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(10)),
              child: Text(askodoxWords(te, '⚠️ రీఛార్జ్ రాలేదు అంటున్నారు. చెక్ చేయండి; చేయలేకపోతే 24 గంటల్లో అదే UPI కి డబ్బు వెనక్కి.', '⚠️ The customer says the recharge did not come. Check it; if you cannot, send the money back to the same UPI within 24 h.'),
                  style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 10),
          if (offered)
            FilledButton(
              key: const Key('askodoxServiceAccept'),
              style: button.copyWith(backgroundColor: WidgetStatePropertyAll(AskodoxLook.accentText)),
              onPressed: _busy ? null : () => _act('accept'),
              child: Text(askodoxWords(te, 'అవును, నేను చేస్తాను', 'Accept -- I will do it'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            )
          else ...[
            if (app != null)
              OutlinedButton(
                key: const Key('askodoxServiceOpenApp'),
                style: button,
                onPressed: widget.onOpenApp == null ? null : () => widget.onOpenApp!(app),
                child: Text(te ? '${app['label']} తెరువు' : askodoxFill('Open {0}', [app['label']])),
              ),
            if (!moneySeen && (state == 'accepted' || state == 'paid'))
              TextButton(
                key: const Key('askodoxServiceMoneyReceived'),
                onPressed: _busy ? null : () => _act('money'),
                child: Text(askodoxWords(te, 'డబ్బు వచ్చింది', 'Money received')),
              ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('askodoxServiceTxn'),
              controller: _txn,
              decoration: InputDecoration(labelText: askodoxWords(te, 'Txn ID (కావాలంటే)', 'Txn ID (optional)')),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('askodoxServiceDone'),
              style: button.copyWith(backgroundColor: WidgetStatePropertyAll(AskodoxLook.accentText)),
              onPressed: _busy || state == 'accepted' ? null : () => _act('done', {'txn_id': _txn.text.trim()}),
              child: Text(askodoxWords(te, 'రీఛార్జ్ అయింది', 'Recharge done'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          ],
          if (const {'paid', 'done', 'disputed'}.contains(state) && askodoxProofCount(r['proofs'], 'shop') < 3)
            TextButton.icon(
              key: const Key('askodoxServiceShopProof'),
              onPressed: _busy ? null : _proof,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(askodoxProofCount(r['proofs'], 'shop') > 0
                  ? (askodoxWords(te, 'ప్రూఫ్ ఫోటో పంపారు ✓ · ఇంకోటి', 'Proof sent ✓ · add another'))
                  : (askodoxWords(te, 'ప్రూఫ్: రీఛార్జ్ అయిన స్క్రీన్‌షాట్', 'Proof: screenshot of the success screen'))),
            ),
          if (askodoxProofCount(r['proofs'], 'user') > 0)
            Text(askodoxWords(te, 'కస్టమర్ స్క్రీన్‌షాట్ పంపారు (స్టాఫ్ చూస్తారు)', 'The customer sent a screenshot (staff will look)'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.warnText)),
          const SizedBox(height: 6),
          OutlinedButton(
            key: const Key('askodoxServiceCannot'),
            style: button,
            onPressed: _busy ? null : _cannot,
            child: Text(
                offered || state == 'accepted'
                    ? (askodoxWords(te, 'చేయలేను', 'Cannot do it'))
                    : (askodoxWords(te, 'చేయలేకపోయాను → డబ్బు వెనక్కి పంపాను', 'Could not do it -> sent the money back')),
                style: TextStyle(color: AskodoxLook.warnStrong)),
          ),
        ]),
      ),
    );
  }
}
