import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../pack_check/pack_check.dart' show askodoxPackPhotoPicker;
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// Keep the goods, pay less (owner 2026-12-25; server `fair_deal.py`): the customer says once what happened, the shop's own
/// rule or the shop names an amount, the customer says yes / change / no. Nobody is blamed and ASKODOX holds no money.

String askodoxFairWord(String kind, bool te) => switch (kind) {
      'late' => askodoxWords(te, 'ఆలస్యం', 'It is late'),
      'leaned' => askodoxWords(te, 'వంగింది / చెదిరింది', 'It tilted / moved'),
      'broken' => askodoxWords(te, 'పగిలింది', 'It is broken'),
      'bad' => askodoxWords(te, 'బాగాలేదు', 'It is not good'),
      'missing' => askodoxWords(te, 'ఒకటి రాలేదు', 'Something is missing'),
      'wrong' => askodoxWords(te, 'వేరేది వచ్చింది', 'A different item came'),
      _ => askodoxWords(te, 'వేరే సమస్య', 'Something else'),
    };

String _rupees(int paise) => paise % 100 == 0 ? askodoxPaise(paise).replaceFirst(RegExp(r'\.00$'), '') : askodoxPaise(paise);

int _n(AskodoxJson c, String key) => askodoxPosInt(c[key]);

const _bold = TextStyle(fontSize: 18, fontWeight: FontWeight.w800);

Widget _box({required Key key, required List<Widget> children}) => Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

ButtonStyle get _tall => FilledButton.styleFrom(minimumSize: const Size.fromHeight(52));

/// One rupee amount typed by a person, and the button that sends it.
class _AmountRow extends StatelessWidget {
  const _AmountRow({required this.id, required this.controller, required this.label, required this.onSend, required this.busy});
  final String id;
  final TextEditingController controller;
  final String label;
  final ValueChanged<int> onSend;
  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Expanded(
            child: TextField(
              key: Key('$id-box'),
              controller: controller,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              decoration: InputDecoration(prefixText: '₹ ', labelText: askodoxWords(askodoxPosTe(context), 'రూపాయలు', 'Rupees')),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
              key: Key('$id-send'),
              style: FilledButton.styleFrom(minimumSize: const Size(96, 52)),
              onPressed: busy
                  ? null
                  : () {
                      final rupees = int.tryParse(controller.text.trim()) ?? 0;
                      if (rupees > 0) onSend(rupees * 100);
                    },
              child: Text(label)),
        ]),
      );
}

/// The customer's own order: "something wrong?" and the answer to what the shop offers.
class AskodoxFairCard extends ConsumerStatefulWidget {
  const AskodoxFairCard({super.key, required this.orderId, required this.fair, required this.te, required this.onChanged});
  final String orderId;
  final AskodoxJson fair;
  final bool te;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<AskodoxFairCard> createState() => _FairCardState();
}

class _FairCardState extends ConsumerState<AskodoxFairCard> {
  final _amount = TextEditingController();
  final _lines = <int>{};
  bool _open = false, _busy = false, _edit = false;
  String _kind = '', _photo = '';

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _do(Future<Object?> Function() call) async {
    setState(() => _busy = true);
    try {
      await call();
      _edit = false;
      _open = false;
      _kind = _photo = '';
      _lines.clear();
      _amount.clear();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    try {
      await widget.onChanged();
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _take() async {
    try {
      final got = await askodoxPackPhotoPicker();
      if (mounted && got != null && got.isNotEmpty) setState(() => _photo = got);
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'కెమెరా తెరుచుకోలేదు. ఫోటో లేకుండా కూడా పంపవచ్చు.', 'The camera did not open. You can send it without a photo.'));
    }
  }

  void _send() => _do(() => _repo.fairReport(widget.orderId, _kind, lines: _lines.toList()..sort(), photos: [if (_photo.isNotEmpty) _photo]));

  void _answer(AskodoxJson c, String answer, {int amount = 0}) =>
      _do(() => _repo.fairAnswer(widget.orderId, '${c['id']}', answer, seen: _n(c, 'offer_paise'), amount: amount));

  void _got(AskodoxJson c, String answer, {int amount = 0}) =>
      _do(() => _repo.fairGot(widget.orderId, '${c['id']}', answer, seen: _n(c, 'paid_paise'), amount: amount));

  Widget _case(AskodoxJson c) {
    final te = widget.te;
    final id = '${c['id']}';
    final offer = _n(c, 'offer_paise'), back = _n(c, 'back_paise'), paid = _n(c, 'paid_paise');
    final status = '${c['status'] ?? ''}';
    if (status == 'cancelled') return const SizedBox.shrink();
    return _box(key: Key('askodoxFairCase-$id'), children: [
      Text(askodoxFairWord('${c['kind']}', te), style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      ...switch (status) {
        'offered' => [
            Text(te ? '${_rupees(offer)} తగ్గిస్తాం. సరుకు మీ దగ్గరే ఉంటుంది. సరేనా?' : askodoxFill('{0} less, and you keep the goods. Is that ok?', [_rupees(offer)]), style: _bold),
            const SizedBox(height: 10),
            AskodoxYesNoStop(
                keyPrefix: 'askodoxFair',
                busy: _busy,
                editing: _edit,
                onYes: () => _answer(c, 'yes'),
                onEdit: () => setState(() => _edit = !_edit),
                onNo: () => _answer(c, 'no')),
            if (_edit)
              c['can_change'] == true
                  ? _AmountRow(
                      id: 'askodoxFairAsk',
                      controller: _amount,
                      label: askodoxWords(te, 'అడుగు', 'Ask'),
                      busy: _busy,
                      onSend: (v) => _answer(c, 'change', amount: v))
                  : Text(askodoxWords(te, 'వేరే మొత్తం ఒకసారి అడిగారు. ఇది షాప్ చివరి మాట.', "You already asked for another amount once. This is the shop's final amount.")),
            const SizedBox(height: 6),
            Text(askodoxWords(te, 'కాదు అంటే సరుకు తిరిగి ఇస్తారని షాప్‌కి చెబుతాం.', 'No = we tell the shop that you are giving the goods back.'),
                style: TextStyle(color: AskodoxLook.muted)),
          ],
        'asked' => [
            Text(askodoxWords(te, 'షాప్‌కి చెప్పాం. జవాబు ఇక్కడే వస్తుంది.', 'The shop was told. The answer comes here.'), style: _bold),
          ],
        'agreed' when back > 0 => [
            Text(te ? 'షాప్ మీకు ${_rupees(back)} ఇవ్వాలి. షాప్‌కి తెలుసు.' : askodoxFill('The shop owes you {0}. The shop knows.', [_rupees(back)]), style: _bold),
          ],
        'paid' => [
            Text(te ? '${_rupees(paid)} ఇచ్చామని షాప్ చెప్పింది. మీకు వచ్చాయా?' : askodoxFill('The shop says it gave {0}. Did it come?', [_rupees(paid)]), style: _bold),
            const SizedBox(height: 10),
            AskodoxYesNoStop(
                keyPrefix: 'askodoxFairGot',
                yesLabel: askodoxWords(te, 'వచ్చాయి', 'Yes, came'),
                editLabel: askodoxWords(te, 'వేరే మొత్తం వచ్చింది', 'Another amount came'),
                noLabel: askodoxWords(te, 'రాలేదు', 'Did not come'),
                busy: _busy,
                editing: _edit,
                onYes: () => _got(c, 'yes'),
                onEdit: () => setState(() => _edit = !_edit),
                onNo: () => _got(c, 'no')),
            if (_edit)
              _AmountRow(
                  id: 'askodoxFairCame',
                  controller: _amount,
                  label: askodoxWords(te, 'ఇంతే వచ్చింది', 'This much'),
                  busy: _busy,
                  onSend: (v) => _got(c, 'change', amount: v)),
          ],
        'take_back' => [
            Text(askodoxWords(te, 'షాప్ సరుకు తిరిగి తీసుకుంటుంది. రిటర్న్ ఇంకా రాయకపోతే ఈ పేజీలో పెట్టండి.', 'The shop takes it back. If the return is not written yet, send it on this page.'), style: _bold),
          ],
        'declined' => [
            Text('${askodoxWords(te, 'షాప్ కాదంది', 'The shop said no')}: ${c['reason'] ?? ''}', style: _bold),
          ],
        _ => [
            Text(te ? '${_rupees(offer)} తగ్గించారు ✓' : askodoxFill('{0} less ✓', [_rupees(offer)]), style: _bold.copyWith(color: AskodoxLook.good)),
          ],
      },
      if (c['helpline'] == true)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(askodoxWords(te, 'కొనేవాళ్ళ కోసం ప్రభుత్వ హెల్ప్‌లైన్: 1915', 'National Consumer Helpline: 1915'), key: Key('askodoxFairHelpline-$id')),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final kinds = [for (final k in (widget.fair['kinds'] as List? ?? const [])) '$k'];
    final lines = askodoxPosList(widget.fair['lines']);
    Widget chip(Key key, String words, bool on, VoidCallback tap) => ChoiceChip(
        key: key,
        showCheckmark: false,
        selected: on,
        selectedColor: AskodoxLook.accent,
        labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on ? AskodoxLook.onAccent : AskodoxLook.text),
        label: Text(words),
        onSelected: _busy ? null : (_) => tap());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in askodoxPosList(widget.fair['cases'])) _case(c),
      if (kinds.isNotEmpty && !_open)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              key: const Key('askodoxFairOpen'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _open = true),
              child: Text(askodoxWords(te, 'ఏదైనా సమస్యా?', 'Something wrong?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
        ),
      if (kinds.isNotEmpty && _open)
        _box(key: const Key('askodoxFairReport'), children: [
          Text(askodoxWords(te, 'ఏమైంది?', 'What happened?'), style: _bold),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in kinds) chip(Key('askodoxFairKind-$k'), askodoxFairWord(k, te), _kind == k, () => setState(() => _kind = k)),
          ]),
          if (_kind.isNotEmpty && _kind != 'late') ...[
            if (lines.length > 1) ...[
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'ఏ వస్తువు?', 'Which item?'), style: _bold),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final l in lines)
                  chip(Key('askodoxFairLine-${l['line_no']}'), '${l['name']}', _lines.contains(_n(l, 'line_no')),
                      () => setState(() => _lines.contains(_n(l, 'line_no')) ? _lines.remove(_n(l, 'line_no')) : _lines.add(_n(l, 'line_no')))),
              ]),
            ],
            const SizedBox(height: 12),
            if (_photo.isNotEmpty)
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(base64Decode(_photo), key: const Key('askodoxFairPhotoShown'), height: 150, fit: BoxFit.cover)),
            OutlinedButton(
                key: const Key('askodoxFairPhoto'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: _busy ? null : _take,
                child: Text(_photo.isEmpty ? askodoxWords(te, '📷 ఇప్పుడే ఫోటో తీయండి', '📷 Take a photo now') : askodoxWords(te, '📷 మళ్ళీ తీయండి', '📷 Take it again'))),
            Text(askodoxWords(te, 'ఫోటో ఉంటే జవాబు త్వరగా వస్తుంది.', 'With a photo the answer comes sooner.'), style: TextStyle(color: AskodoxLook.muted)),
          ],
          const SizedBox(height: 12),
          FilledButton(
              key: const Key('askodoxFairSend'),
              style: _tall,
              onPressed: _busy || _kind.isEmpty ? null : _send,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(askodoxWords(te, 'షాప్‌కి చెప్పు', 'Tell the shop'))),
        ]),
    ]);
  }
}

/// The shop's side, on top of its orders: nothing unless a customer waits for an answer (or for money).
class AskodoxShopFairStrip extends ConsumerStatefulWidget {
  const AskodoxShopFairStrip({super.key, required this.businessId, required this.te, this.tick = 0});
  final String businessId;
  final bool te;

  /// Any change of it = read again (the orders page was read again).
  final int tick;

  @override
  ConsumerState<AskodoxShopFairStrip> createState() => _ShopFairStripState();
}

class _ShopFairStripState extends ConsumerState<AskodoxShopFairStrip> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  final _photos = <String, String>{};
  List<AskodoxJson> _cases = const [];
  String _edit = '', _no = '';
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AskodoxShopFairStrip old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick && !_busy) _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _show(await _repo.shopFair(widget.businessId));
    } catch (_) {} // no permission, no net, an older server: the orders page works as before
  }

  void _show(AskodoxJson out) {
    if (!mounted) return;
    setState(() => _cases = askodoxPosList(out['cases']));
    for (final c in _cases) {
      for (final p in (c['photos'] as List? ?? const [])) {
        if (_photos.containsKey('$p')) continue;
        _photos['$p'] = '';
        _repo.shopFairPhoto(widget.businessId, '${c['id']}', '$p').then((img) {
          if (mounted) setState(() => _photos['$p'] = '${img['image_base64'] ?? ''}');
        }, onError: (Object _) {
          _photos.remove('$p');
        });
      }
    }
  }

  Future<void> _do(Future<AskodoxJson> Function() call) async {
    setState(() => _busy = true);
    try {
      final out = await call();
      _edit = _no = '';
      _amount.clear();
      _reason.clear();
      _show(out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
      await _load();
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _case(AskodoxJson c) {
    final te = widget.te;
    final id = '${c['id']}';
    final shown = _n(c, 'suggest_paise'), back = _n(c, 'back_paise'), claim = _n(c, 'claim_paise');
    final wantBack = c['want_back'] == true;
    final seen = te ? '${c['seen_te'] ?? ''}' : '${c['seen_en'] ?? ''}';
    final head = [
      Text('${askodoxFairWord('${c['kind']}', te)} · ${c['bill']}', style: _bold),
      if ('${c['customer'] ?? ''}'.isNotEmpty) Text('${c['customer']}', style: TextStyle(color: AskodoxLook.muted)),
      Text([for (final i in (c['items'] as List? ?? const [])) '$i'].join(', '), maxLines: 2, overflow: TextOverflow.ellipsis),
      if ('${c['note'] ?? ''}'.isNotEmpty) Text('"${c['note']}"'),
      const SizedBox(height: 8),
    ];
    if (c['status'] == 'agreed') {
      return _box(key: Key('askodoxShopFair-$id'), children: [
        ...head,
        Text(te ? 'కస్టమర్‌కి ${_rupees(back)} ఇవ్వాలి. ఎలా ఇచ్చారు?' : askodoxFill('{0} to give the customer. How did you give it?', [_rupees(back)]), style: _bold),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: FilledButton(
                  key: Key('askodoxShopFairUpi-$id'),
                  style: _tall,
                  onPressed: _busy ? null : () => _do(() => _repo.shopFairPaid(widget.businessId, id, 'upi', back)),
                  child: Text(askodoxWords(te, 'యూపీఐ ఇచ్చాను', 'Gave by UPI')))),
          const SizedBox(width: 8),
          Expanded(
              child: FilledButton(
                  key: Key('askodoxShopFairCash-$id'),
                  style: _tall,
                  onPressed: _busy ? null : () => _do(() => _repo.shopFairPaid(widget.businessId, id, 'cash', back)),
                  child: Text(askodoxWords(te, 'క్యాష్ ఇచ్చాను', 'Gave cash')))),
        ]),
      ]);
    }
    void decide(String answer, {int amount = 0, String reason = ''}) =>
        _do(() => _repo.shopFairDecide(widget.businessId, id, answer, seen: shown, amount: amount, reason: reason));
    return _box(key: Key('askodoxShopFair-$id'), children: [
      ...head,
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final p in (c['photos'] as List? ?? const []))
          if ((_photos['$p'] ?? '').isNotEmpty)
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(base64Decode(_photos['$p']!), width: 120, height: 120, fit: BoxFit.cover)),
      ]),
      if (seen.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(seen)),
      const SizedBox(height: 6),
      Text(
          wantBack
              ? askodoxWords(te, 'సరుకు తిరిగి ఇస్తామంటున్నారు. తీసుకుంటారా?', 'They want to give it back. Will you take it?')
              : claim > 0
                  ? (te ? 'కస్టమర్ ${_rupees(claim)} తగ్గించమంటున్నారు. సరేనా?' : askodoxFill('The customer asks for {0} less. Is that ok?', [_rupees(claim)]))
                  : shown > 0
                      ? (te ? '${_rupees(shown)} తగ్గిద్దామా?' : askodoxFill('Take {0} off?', [_rupees(shown)]))
                      : askodoxWords(te, 'ఎంత తగ్గిద్దాం?', 'How much less?'),
          style: _bold),
      const SizedBox(height: 10),
      AskodoxYesNoStop(
          keyPrefix: 'askodoxShopFair-$id-',
          // An amount is there to approve or change; "will you take it back?" and "how much?" have their own answers.
          yesLabel: wantBack
              ? askodoxWords(te, 'తీసుకుంటా', 'I will take it')
              : shown > 0
                  ? null
                  : askodoxWords(te, 'మొత్తం రాస్తా', 'Write the amount'),
          editLabel: wantBack ? askodoxWords(te, 'బదులు డబ్బు తగ్గిస్తా', 'Reduce money instead') : null,
          noLabel: wantBack
              ? askodoxWords(te, 'తీసుకోను', 'No')
              : shown > 0
                  ? null
                  : askodoxWords(te, 'తగ్గించను', 'No'),
          noEdit: !wantBack && shown <= 0,
          busy: _busy,
          editing: _edit == id,
          onYes: shown > 0 || wantBack ? () => decide('yes') : () => setState(() => _edit = id),
          onEdit: () => setState(() {
                _edit = _edit == id ? '' : id;
                _no = '';
              }),
          onNo: () => setState(() {
                _no = _no == id ? '' : id;
                _edit = '';
              })),
      if (_edit == id)
        _AmountRow(
            id: 'askodoxShopFairAmount', controller: _amount, label: askodoxWords(te, 'ఇంత', 'This much'), busy: _busy, onSend: (v) => decide('change', amount: v)),
      if (_no == id) ...[
        const SizedBox(height: 10),
        Text(
            askodoxWords(te, 'పాడైన, తప్పు, ఆలస్యమైన సరుకుకి డబ్బు తిరిగి ఇవ్వనని చెప్పడానికి చట్టం సాధారణంగా ఒప్పుకోదు. కారణం రాయండి.',
                'The law usually does not let a shop refuse to give the money back for bad, wrong or late goods. Write your reason.'),
            style: TextStyle(color: AskodoxLook.warnText)),
        TextField(key: const Key('askodoxShopFairReason'), controller: _reason, maxLength: 160, decoration: InputDecoration(labelText: askodoxWords(te, 'కారణం', 'Reason'))),
        OutlinedButton(
            key: const Key('askodoxShopFairNoSend'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : () => decide('no', reason: _reason.text.trim()),
            child: Text(askodoxWords(te, 'కాదని చెప్పు', 'Say no'))),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) =>
      _cases.isEmpty ? const SizedBox.shrink() : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in _cases) _case(c)]);
}

/// Said once by the owner: how much is taken off by itself. Without it every case waits for the owner.
class AskodoxFairRuleCard extends ConsumerStatefulWidget {
  const AskodoxFairRuleCard({super.key, required this.businessId, required this.te});
  final String businessId;
  final bool te;

  @override
  ConsumerState<AskodoxFairRuleCard> createState() => _FairRuleCardState();
}

class _FairRuleCardState extends ConsumerState<AskodoxFairRuleCard> {
  AskodoxJson? _rule;
  bool _saved = false, _busy = false, _edit = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.shopFair(widget.businessId);
      if (!mounted || out['is_owner'] != true) return;
      setState(() {
        _saved = out['rule'] is Map;
        _rule = {...askodoxPosMap(out['rule'] ?? out['start'])};
      });
    } catch (_) {}
  }

  Future<void> _save({bool off = false}) async {
    setState(() => _busy = true);
    try {
      final r = _rule!;
      final out = await _repo.shopFairRule(widget.businessId, off ? {...r, 'max_paise': 0} : r);
      if (!mounted) return;
      setState(() {
        _saved = true;
        _edit = false;
        _rule = {...askodoxPosMap(out['rule'])};
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _row(String key, String words) {
    final r = _rule!;
    final money = key == 'max_paise';
    final step = money ? 5000 : 5, top = money ? 1000000 : 100;
    final value = _n(r, key);
    Widget tap(String id, String sign, int by) => OutlinedButton(
        key: Key('askodoxFairRule-$key-$id'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
        onPressed: _busy ? null : () => setState(() => r[key] = (value + by).clamp(0, top)),
        child: Text(sign, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(words, style: const TextStyle(fontSize: 16))),
        if (_edit) tap('less', '−', -step),
        SizedBox(
            width: 72,
            child: Text(money ? _rupees(value) : '$value%', key: Key('askodoxFairRule-$key'), textAlign: TextAlign.center, style: _bold)),
        if (_edit) tap('more', '+', step),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final r = _rule;
    if (r == null) return const SizedBox.shrink();
    final off = _saved && _n(r, 'max_paise') == 0;
    return _box(key: const Key('askodoxFairRuleCard'), children: [
      Text(askodoxWords(te, 'సరుకు ఉంచుకుంటే ఎంత తగ్గించాలి?', 'How much less, when they keep the goods?'), style: _bold),
      const SizedBox(height: 4),
      Text(
          off
              ? askodoxWords(te, 'ఇప్పుడు ఏదీ దానంతట అదే తగ్గదు. ప్రతిసారీ మిమ్మల్ని అడుగుతాం.', 'No money is taken off by itself now. You are asked every time.')
              : _saved
                  ? askodoxWords(te, 'ఫోటోలో సమస్య కనిపిస్తే ఇంత దానంతట అదే తగ్గుతుంది.', 'This much is taken off by itself when the photo shows the trouble.')
                  : askodoxWords(te, 'అవును అంటే ఇకపై మిమ్మల్ని ప్రతిసారీ అడగం. ఇవి మొదటి అంకెలు మాత్రమే.', 'Yes = you are not asked every time. These are only starting figures.'),
          style: TextStyle(color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      _row('late_pct', askodoxWords(te, 'ఆలస్యం', 'Late')),
      _row('small_pct', askodoxWords(te, 'వంగింది / చెదిరింది', 'Tilted / moved')),
      _row('big_pct', askodoxWords(te, 'పగిలింది, బాగాలేదు, తప్పు', 'Broken, not good, wrong')),
      _row('max_paise', askodoxWords(te, 'ఒక ఆర్డర్‌కి ఇంత వరకే', 'At most for one order')),
      const SizedBox(height: 8),
      AskodoxYesNoStop(
          keyPrefix: 'askodoxFairRule', busy: _busy, editing: _edit, onYes: _save, onEdit: () => setState(() => _edit = !_edit), onNo: () => _save(off: true)),
    ]);
  }
}

/// The delivery person at the door: the customer does not want to take it -> the customer and the shop are asked at once.
class AskodoxRiderRefused extends ConsumerStatefulWidget {
  const AskodoxRiderRefused({super.key, required this.jobId, required this.te});
  final String jobId;
  final bool te;

  @override
  ConsumerState<AskodoxRiderRefused> createState() => _RiderRefusedState();
}

class _RiderRefusedState extends ConsumerState<AskodoxRiderRefused> {
  bool _busy = false, _done = false;

  Future<void> _tell() async {
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).riderRefused(widget.jobId);
      if (mounted) setState(() => _done = true);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => _done
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
              askodoxWords(widget.te, 'కస్టమర్‌కి, షాప్‌కి చెప్పాం. కొంచెం ఆగి ఈ ఆర్డర్‌ని మళ్ళీ తెరవండి; తగ్గిన డబ్బు కనిపిస్తుంది.',
                  'The customer and the shop were told. Wait a little and open this order again; a lower amount shows there.'),
              key: const Key('askodoxRiderRefusedTold'),
              style: const TextStyle(fontWeight: FontWeight.w700)))
      : TextButton(
          key: const Key('askodoxRiderRefused'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _busy ? null : _tell,
          child: Text(askodoxWords(widget.te, 'కస్టమర్ తీసుకోనంటున్నారు', 'The customer does not want to take it')));
}
