import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/widgets/qr_poster.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart';
import '../domain/step_logic.dart';
import '../../../config/theme/askodox_look.dart';
import 'money_faces.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-11-24 (3-step design, batch 8): collect by the shop's OWN UPI `/pos/:id/collect`.
/// 1 how much (+ which of the owner's UPI IDs, an optional note) -> 2 the QR (send the link to a number, copy it;
/// the shop confirms only after the money is seen) -> 3 done. Money is only recorded. The old page is gone
/// (owner 2026-12-11, tester advice 25).
class AskodoxCollectStepsScreen extends ConsumerStatefulWidget {
  const AskodoxCollectStepsScreen({super.key, required this.businessId, this.pollEvery = const Duration(seconds: 4)});
  final String businessId;
  final Duration pollEvery;

  @override
  ConsumerState<AskodoxCollectStepsScreen> createState() => _CollectState();
}

class _CollectState extends ConsumerState<AskodoxCollectStepsScreen> {
  AskodoxJson? _settings;
  List<AskodoxJson> _requests = const [];
  AskodoxJson? _current;
  Object? _error;
  String _typed = '';
  String _note = '';
  bool _busy = false;
  AskodoxWhileInFront? _timer;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.pollEvery != Duration.zero) _timer = AskodoxWhileInFront(widget.pollEvery, _poll, page: this)..start();
  }

  @override
  void dispose() {
    _timer?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await _repo.collectSettings(widget.businessId);
      final r = await _repo.collectRequests(widget.businessId);
      if (mounted) {
        setState(() {
          _settings = s;
          _requests = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _settings == null) setState(() => _error = e);
    }
  }

  Future<void> _poll() async {
    final cur = _current;
    if (_busy || cur == null || cur['status'] != 'pending') return;
    try {
      final r = await _repo.collectRequests(widget.businessId);
      if (!mounted) return;
      setState(() {
        _requests = r;
        _current = r.where((x) => x['id'] == cur['id']).firstOrNull ?? cur;
      });
    } catch (_) {
      // offline: next tick
    }
  }

  Future<void> _show() async {
    final paise = askodoxKeypadPaise(_typed);
    if (paise <= 0) return;
    setState(() => _busy = true);
    try {
      final req = await _repo.createCollectRequest(widget.businessId, paise, _note);
      if (mounted) setState(() => _current = req);
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(String action) async {
    final cur = _current;
    if (cur == null) return;
    final te = _te;
    var checkedBank = false;
    if (action == 'confirm' && cur['status'] != 'matched') {
      // No payment notification matched this amount: a tap alone must never confirm.
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                key: const Key('askodoxCollectStepsCheckBank'),
                title: Text(askodoxWords(te, 'డబ్బు నిజంగా వచ్చిందా?', 'Did the money really arrive?')),
                content: Text(askodoxWords(te, 'ఈ మొత్తానికి ఇంకా పేమెంట్ నోటిఫికేషన్ రాలేదు. మీ UPI / బ్యాంక్ యాప్‌లో ఈ మొత్తం కనిపించాకే "అందింది" నొక్కండి.', 'No payment notification for this amount yet. Mark it received only after you SEE it in your bank / UPI app.')),
                actions: [
                  TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(askodoxWords(te, 'ఇంకా లేదు', 'Not yet'))),
                  FilledButton(
                      key: const Key('askodoxCollectStepsCheckBankYes'),
                      onPressed: () => Navigator.of(c).pop(true),
                      child: Text(askodoxWords(te, 'అవును, చూశాను', 'Yes, I saw it'))),
                ],
              ));
      if (ok != true) return;
      checkedBank = true;
    }
    try {
      final out = await _repo.decideCollectRequest(widget.businessId, '${cur['id']}', action, checkedBank: checkedBank);
      if (!mounted) return;
      setState(() => _current = action == 'cancel' ? null : out);
      if (action == 'cancel') setState(() => _typed = '');
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Send the pay link: to a typed number by WhatsApp or SMS, or (no number) to any WhatsApp chat.
  Future<void> _sendLink() async {
    final cur = _current;
    final url = '${cur?['share_url'] ?? ''}';
    if (cur == null || url.isEmpty) return;
    final te = _te;
    final picked = await showDialog<(String, String)>(context: context, builder: (_) => _LinkSendDialog(te: te));
    if (picked == null || !mounted) return;
    final (channel, digits) = picked;
    final amount = askodoxStepRupees(askodoxPosInt(cur['amount_paise']));
    final text = te ? '$amount కట్టడానికి ఈ లింక్ నొక్కండి: $url' : askodoxFill('Tap to pay {0} by UPI: {1}', [amount, url]);
    final number = digits.isEmpty ? '' : (digits.length == 10 ? '91$digits' : digits);
    final uri = channel == 'sms'
        ? Uri.parse('sms:${number.isEmpty ? '' : '+$number'}?body=${Uri.encodeComponent(text)}')
        : Uri.parse('https://wa.me/$number?text=${Uri.encodeComponent(text)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'యాప్ తెరుచుకోలేదు. లింక్ కాపీ చేశాను.', 'Could not open the app — link copied.'));
    }
  }

  Future<void> _copyLink() async {
    final cur = _current;
    if (cur == null) return;
    final link = '${cur['share_url'] ?? ''}'.isNotEmpty ? '${cur['share_url']}' : '${cur['upi_link'] ?? ''}';
    if (link.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) askodoxPosSnack(context, askodoxWords(_te, 'పేమెంట్ లింక్ కాపీ చేశాను.', 'Payment link copied.'));
  }

  /// The owner picks which of their own UPI IDs this shop collects to (only people who may change it).
  Future<void> _chooseUpi() async {
    final s = _settings;
    if (s == null) return;
    final te = _te;
    final now = '${askodoxPosMap(s['method'])['id'] ?? ''}';
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text(askodoxWords(te, 'డబ్బు ఏ UPI కి రావాలి?', 'Which UPI should the money come to?'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final o in askodoxPosList(s['options']))
            AskodoxStepPersonRow(
              key: Key('askodoxCollectStepsUpi-${o['id']}'),
              name: '${o['upi_id']}',
              sub: '${o['app'] ?? ''}',
              amount: '${o['id']}' == now ? (askodoxWords(te, 'ఇదే', 'In use')) : '',
              amountColor: askodoxStepDone,
              onTap: () => Navigator.pop(ctx, '${o['id']}'),
            ),
          TextButton.icon(
            key: const Key('askodoxCollectStepsUpiAdd'),
            onPressed: () => Navigator.pop(ctx, '_add'),
            icon: const Icon(Icons.add_rounded),
            label: Text(askodoxWords(te, 'కొత్త UPI జోడించు', 'Add another UPI')),
          ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == '_add') {
      await context.push('/me/payment-methods');
      await _load();
      return;
    }
    if (picked == now) return;
    try {
      final out = await _repo.setCollectMethod(widget.businessId, picked);
      if (mounted) setState(() => _settings = out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _editNote() async {
    final note = await showDialog<String>(context: context, builder: (_) => _NoteDialog(te: _te, initial: _note));
    if (note != null && mounted) setState(() => _note = note.trim());
  }

  bool _received(AskodoxJson r) => r['status'] == 'confirmed';

  List<AskodoxStepMore> _more() {
    final te = _te;
    return [
      AskodoxStepMore('askodoxCollectStepsRecent', askodoxWords(te, 'ఇటీవలివి', 'Recent'), Icons.history, _recent),
    ];
  }

  Future<void> _recent() async {
    final te = _te;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          if (_requests.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(askodoxWords(te, 'ఇంకా ఏమీ లేవు', 'Nothing yet'))),
          for (final r in _requests.take(15))
            AskodoxStepPersonRow(
              key: Key('askodoxCollectStepsReq-${r['id']}'),
              name: askodoxStepRupees(askodoxPosInt(r['amount_paise'])),
              sub: '${r['label'] ?? ''}',
              amount: _received(r) ? (askodoxWords(te, 'అందింది', 'Received')) : (r['status'] == 'cancelled' ? (askodoxWords(te, 'రద్దు', 'Cancelled')) : (askodoxWords(te, 'రావాలి', 'Waiting'))),
              amountColor: _received(r) ? askodoxStepDone : askodoxStepMuted,
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _current = r);
              },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'UPI తో కట్టించుకోండి', 'Collect by UPI');
    final s = _settings;
    if (s == null) {
      return AskodoxStepScaffold(
          key: const Key('askodoxCollectSteps'),
          title: title,
          more: _more(),
          body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const AskodoxPageLoading());
    }
    final method = askodoxPosMap(s['method']);
    final cur = _current;
    if (cur != null) {
      final done = _received(cur);
      final matched = cur['status'] == 'matched';
      if (done) {
        return AskodoxStepScaffold(
          key: const Key('askodoxCollectSteps3'),
          title: title,
          step: 3,
          total: 3,
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            if (AskodoxLook.fresh)
              AskodoxStepMoneyFace(
                  amount: askodoxStepRupees(askodoxPosInt(cur['amount_paise'])),
                  word: askodoxWords(te, 'వచ్చింది', 'Received'),
                  sub: ['${cur['label'] ?? ''}', 'UPI'].where((p) => p.trim().isNotEmpty).join(' · '))
            else ...[
              const Center(child: AskodoxStepDoneMark()),
              const SizedBox(height: 26),
              AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(cur['amount_paise'])), label: askodoxWords(te, 'అందింది', 'Received'), size: 44),
            ],
            const SizedBox(height: 8),
            Text(
                cur['confirm_basis'] == 'shop_checked'
                    ? (askodoxWords(te, 'మీరు బ్యాంక్ యాప్‌లో చూసి గుర్తించారు (నోటిఫికేషన్ రాలేదు)', 'You checked your bank app (no notification matched)'))
                    : (askodoxWords(te, 'పేమెంట్ నోటిఫికేషన్ వచ్చింది', 'A payment notification matched')),
                key: const Key('askodoxCollectStepsBasis'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
            if (cur['can_reopen'] == true)
              TextButton.icon(
                  key: const Key('askodoxCollectStepsUndo'),
                  onPressed: () => _decide('reopen'),
                  icon: const Icon(Icons.undo, size: 16),
                  label: Text(askodoxWords(te, 'పొరపాటున నొక్కాను — వెనక్కి', 'Pressed by mistake — undo'))),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCollectStepsAgain'),
            label: askodoxWords(te, 'ఇంకొకటి', 'Collect another'),
            icon: Icons.add_rounded,
            onPressed: () => setState(() {
              _current = null;
              _typed = '';
            }),
          ),
        );
      }
      return AskodoxStepScaffold(
        key: const Key('askodoxCollectSteps2'),
        title: title,
        step: 2,
        total: 3,
        question: AskodoxLook.fresh ? null : askodoxStepRupees(askodoxPosInt(cur['amount_paise'])),
        hint: AskodoxLook.fresh ? null : matched
            ? (askodoxWords(te, 'నోటిఫికేషన్ వచ్చింది — బ్యాంక్ యాప్‌లో చూసి "అందింది" నొక్కండి', 'A notification came — check your bank app, then tap received'))
            : (askodoxWords(te, 'కస్టమర్ ఏ UPI యాప్‌తో అయినా స్కాన్ చేయవచ్చు', 'The customer scans with any UPI app')),
        onBack: () => _decide('cancel'),
        more: [
          if ('${cur['share_url'] ?? ''}'.isNotEmpty)
            AskodoxStepMore('askodoxCollectStepsSend', askodoxWords(te, 'కస్టమర్‌కి లింక్ పంపండి', 'Send link to customer'), Icons.send_to_mobile_outlined, _sendLink),
          if ('${cur['share_url'] ?? cur['upi_link'] ?? ''}'.isNotEmpty)
            AskodoxStepMore('askodoxCollectStepsCopy', askodoxWords(te, 'పేమెంట్ లింక్ కాపీ', 'Copy payment link'), Icons.copy, _copyLink),
          ..._more(),
        ],
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          if (AskodoxLook.fresh)
            AskodoxStepScanFace(
              qrKey: const Key('askodoxCollectStepsQr'),
              data: '${cur['upi_link'] ?? cur['share_url'] ?? ''}',
              who: '${cur['label'] ?? ''}'.isEmpty ? askodoxWords(te, 'ఇవ్వాల్సింది', 'To pay') : '${cur['label']}',
              amount: askodoxStepRupees(askodoxPosInt(cur['amount_paise'])),
              shop: '${cur['payee'] ?? ''}',
              note: matched
                  ? askodoxWords(te, 'నోటిఫికేషన్ వచ్చింది. బ్యాంక్ యాప్‌లో చూసి కింద నొక్కండి.', 'A notification came. Check your bank app, then tap below.')
                  : askodoxWords(te, 'డబ్బు రాగానే నేనే పైకి చెబుతాను', 'I say it aloud the moment the money comes'),
            )
          else if ('${cur['upi_link'] ?? ''}'.isNotEmpty)
            Center(
              child: AskodoxQrPoster(
                qrKey: const Key('askodoxCollectStepsQr'),
                data: '${cur['upi_link']}',
                te: te,
                title: '${cur['payee'] ?? ''}',
                size: 240,
                actions: false,
                fileName: 'askodox-collect-qr',
                footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
                footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
              ),
            ),
          if (!AskodoxLook.fresh && '${cur['label'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${cur['label']}',
                  key: const Key('askodoxCollectStepsLabel'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
            ),
          const SizedBox(height: 10),
          Center(
              child: AskodoxStepPill(matched ? (askodoxWords(te, 'నోటిఫికేషన్ వచ్చింది', 'Notification matched')) : (askodoxWords(te, 'కస్టమర్ కట్టే వరకు వేచి ఉంది…', 'Waiting for the customer…')),
                  kind: matched ? 'good' : 'warn')),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxCollectStepsConfirm'),
          label: askodoxWords(te, 'డబ్బు అందింది ✓', 'Money received ✓'),
          icon: Icons.check_rounded,
          onPressed: () => _decide('confirm'),
        ),
      );
    }
    if (method.isEmpty) {
      return AskodoxStepScaffold(
        key: const Key('askodoxCollectSteps'),
        title: title,
        question: askodoxWords(te, 'UPI ID ఇంకా లేదు', 'No UPI ID yet'),
        hint: askodoxWords(te, 'ఓనర్ తన QR / UPI ID ని "నా పేమెంట్ పద్ధతులు" లో జోడించాలి.', 'The owner adds a QR / UPI ID in "My payment methods".'),
        more: _more(),
        body: const SizedBox.shrink(),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxCollectStepsAdd'),
          label: askodoxWords(te, 'UPI జోడించు', 'Add UPI'),
          icon: Icons.add_rounded,
          onPressed: () async {
            await context.push('/me/payment-methods');
            await _load();
          },
        ),
      );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxCollectSteps'),
      title: title,
      step: 1,
      total: 3,
      question: askodoxWords(te, 'ఎంత కట్టించుకోవాలి?', 'How much to collect?'),
      hint: '${method['upi_id']}',
      more: _more(),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        AskodoxStepAmountPad(value: _typed, onChanged: (v) => setState(() => _typed = v)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          ActionChip(
            key: const Key('askodoxCollectStepsNote'),
            avatar: const Icon(Icons.edit_note, size: 18),
            label: Text(_note.isEmpty ? (askodoxWords(te, 'నోట్ (బిల్లు నంబర్)', 'Note (bill number)')) : _note,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: _editNote,
          ),
          if (s['can_edit'] == true)
            ActionChip(
              key: const Key('askodoxCollectStepsChangeUpi'),
              avatar: const Icon(Icons.swap_horiz, size: 18),
              label: Text(askodoxWords(te, 'UPI మార్చు', 'Change UPI')),
              onPressed: _chooseUpi,
            ),
        ]),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxCollectStepsShow'),
        label: askodoxWords(te, 'QR చూపించు', 'Show QR'),
        icon: Icons.qr_code_2,
        busy: _busy,
        onPressed: _busy || askodoxKeypadPaise(_typed) <= 0 ? null : _show,
      ),
    );
  }
}

/// A number (optional) + WhatsApp or SMS. Owns its box, so closing never touches a disposed controller.
class _LinkSendDialog extends StatefulWidget {
  const _LinkSendDialog({required this.te});
  final bool te;

  @override
  State<_LinkSendDialog> createState() => _LinkSendDialogState();
}

class _LinkSendDialogState extends State<_LinkSendDialog> {
  final _phone = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  void _go(String channel) {
    final digits = _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isNotEmpty && digits.length < 10) {
      setState(() => _error = widget.te ? '10 అంకెల నంబర్ టైప్ చేయండి' : 'Type a 10-digit number');
      return;
    }
    Navigator.of(context).pop((channel, digits));
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return AlertDialog(
      key: const Key('askodoxCollectStepsSendSheet'),
      title: Text(askodoxWords(te, 'కస్టమర్‌కి పేమెంట్ లింక్', 'Payment link to the customer')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          key: const Key('askodoxCollectStepsSendPhone'),
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(
              labelText: askodoxWords(te, 'కస్టమర్ మొబైల్ నంబర్ (వద్దంటే ఖాళీ)', 'Customer mobile number (or leave empty)'),
              errorText: _error,
              border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        Text(
            askodoxWords(te, 'కస్టమర్ లింక్ నొక్కితే వాళ్ళ UPI యాప్ ఈ మొత్తంతో తెరుచుకుంటుంది. డబ్బు నేరుగా మీ UPI కి వస్తుంది.', 'When the customer taps the link, their UPI app opens with this amount. Money comes straight to your UPI.'),
            style: const TextStyle(fontSize: 12.5)),
      ]),
      actions: [
        TextButton(key: const Key('askodoxCollectStepsSendSms'), onPressed: () => _go('sms'), child: const Text('SMS')),
        FilledButton(key: const Key('askodoxCollectStepsSendWa'), onPressed: () => _go('wa'), child: const Text('WhatsApp')),
      ],
    );
  }
}

/// The note on the QR request (e.g. the bill number), up to 60 letters.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.te, required this.initial});
  final bool te;
  final String initial;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _box = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return AlertDialog(
      title: Text(askodoxWords(te, 'నోట్', 'Note')),
      content: TextField(
        key: const Key('askodoxCollectStepsNoteBox'),
        controller: _box,
        autofocus: true,
        maxLength: 60,
        decoration: InputDecoration(
            hintText: askodoxWords(te, 'ఉదా. బిల్లు 112', 'e.g. Bill 112'), border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(''), child: Text(askodoxWords(te, 'తీసేయి', 'Clear'))),
        FilledButton(
            key: const Key('askodoxCollectStepsNoteSave'),
            onPressed: () => Navigator.of(context).pop(_box.text),
            child: Text(askodoxWords(te, 'సరే', 'OK'))),
      ],
    );
  }
}
