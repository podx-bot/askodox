import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/net/outbound_clicks.dart';
import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_payment_alerts.dart';
import '../domain/service_logic.dart';
import 'proof_picker.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import '../../../core/i18n/how_many.dart';

typedef AskodoxServiceAction = Future<Map<String, Object?>?> Function(String action, Map<String, Object?> data);

/// The person's yes to "check the operator SMS on this phone myself" (asked once, in the card; kept on the phone).
const askodoxServiceSmsOkKey = 'askodox.services.sms_ok.v1';

/// THE recharge / bill card inside the Home chat (owner 2026-12-04, design canvas Q58UULGX8e93ZmtFLE4E5t): number ->
/// operator "సరేనా?" -> 3 plans -> verify -> shop -> pay the SHOP's UPI -> status. Every step is the server's card;
/// this only draws it and sends the person's tap back. No pay button unless every check passed AND the shop accepted.
class AskodoxServiceCard extends StatefulWidget {
  const AskodoxServiceCard(
      {super.key,
      required this.card,
      required this.te,
      required this.onAction,
      this.location,
      this.readOperatorSms,
      this.pickProof = askodoxPickProof});

  final Map<String, Object?> card;
  final bool te;
  final AskodoxServiceAction onAction;

  /// The person's place when known (nearest shop); null = the server picks without distance.
  final ({double lat, double lon})? location;

  /// The operator "recharge successful" SMS kept on this phone (payment alerts); tests pass their own.
  final Future<List<Map<String, Object?>>> Function()? readOperatorSms;

  /// A screenshot for a "not received" dispute only (gallery); tests pass their own.
  final AskodoxProofPicker pickProof;

  @override
  State<AskodoxServiceCard> createState() => _ServiceCardState();
}

class _ServiceCardState extends State<AskodoxServiceCard> {
  late Map<String, Object?> _card = widget.card;
  bool _busy = false;
  String _error = '';
  final _number = TextEditingController();
  final _label = TextEditingController();
  final _amount = TextEditingController();
  bool _save = false;
  AskodoxWhileInFront? _poll;

  bool get te => widget.te;

  /// null = not asked yet, true / false = the person's answer.
  bool? _smsOk;
  bool _currentAsked = false;
  bool _confirmAsked = false;

  @override
  void initState() {
    super.initState();
    _startPoll();
    unawaited(_loadSmsOk());
  }

  Future<void> _loadSmsOk() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted || !p.containsKey(askodoxServiceSmsOkKey)) return;
      setState(() => _smsOk = p.getBool(askodoxServiceSmsOkKey));
      unawaited(_useSms());
    } catch (_) {}
  }

  Future<void> _setSmsOk(bool ok) async {
    setState(() => _smsOk = ok);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(askodoxServiceSmsOkKey, ok);
    } catch (_) {}
    if (ok) await _useSms();
  }

  Future<List<Map<String, Object?>>> _readSms() =>
      (widget.readOperatorSms ?? () => AskodoxPaymentAlertsBridge().operatorSms())();

  /// With the person's yes, on their OWN line only: the newest operator SMS tells the plan they have now (plan step),
  /// and an SMS of this operator + amount after the shop accepted confirms the recharge came (status).
  Future<void> _useSms() async {
    if (_smsOk != true || _card['own_line'] != true) return;
    final step = '${_card['step']}';
    final state = '${_card['state']}';
    if ((step == 'plan' || step == 'verify') && !_currentAsked && '${_card['current_from'] ?? ''}' != 'operator_sms') {
      _currentAsked = true;
      final now = askodoxCurrentPlanSms('${_card['operator']}', await _readSms());
      if (now != null) {
        await _do('card', {'current_paise': now['amount_paise'], 'current_till': '${now['valid_till'] ?? ''}',
          'sms_consent': true}, quiet: true);
      }
    }
    if ((state == 'paid' || state == 'done') && !_confirmAsked && _card['user_confirmed'] != true) {
      if (askodoxRechargeSmsFor(_card, await _readSms()) != null) {
        _confirmAsked = true;
        await _do('got_it', const {'sms': true, 'sms_consent': true}, quiet: true);
      }
    }
  }

  Widget _smsAsk() => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              askodoxWords(te, 'మీ ఫోన్‌లోని ఆపరేటర్ SMS చూసి ప్రస్తుత ప్లాన్, రీఛార్జ్ వచ్చిందో నేనే చెక్ చేయనా? (SMS ఫోన్‌లోనే ఉంటుంది)', 'Shall I check the operator SMS on this phone for your plan and the recharge? (the SMS stays on the phone)'),
              style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
          Wrap(children: [
            _chip('askodoxServiceSmsYes', askodoxWords(te, 'సరే', 'Yes'), () => unawaited(_setSmsOk(true))),
            _chip('askodoxServiceSmsNo', askodoxWords(te, 'వద్దు', 'No'), () => unawaited(_setSmsOk(false))),
          ]),
        ]),
      );

  bool get _askSms =>
      _smsOk == null &&
      _card['own_line'] == true &&
      const {'plan', 'verify', 'status'}.contains('${_card['step']}') &&
      const {'created', 'paid', 'done'}.contains('${_card['state']}');

  @override
  void didUpdateWidget(covariant AskodoxServiceCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.card, widget.card)) _card = widget.card;
  }

  @override
  void dispose() {
    _poll?.stop();
    _number.dispose();
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _startPoll() {
    _poll?.stop();
    // While a shop is working on it, the card follows by itself (no pull to refresh needed).
    if (const {'offered', 'accepted', 'paid', 'disputed'}.contains(_card['state'])) {
      _poll = AskodoxWhileInFront(const Duration(seconds: 8), () => _do('card', const {}, quiet: true), page: this)..start();
    }
  }

  Future<void> _do(String action, Map<String, Object?> data, {bool quiet = false}) async {
    if (_busy && !quiet) return;
    if (!quiet) setState(() => _busy = true);
    try {
      final out = await widget.onAction(action, data);
      final card = out?['card'];
      if (!mounted) return;
      setState(() {
        if (card is Map) _card = Map<String, Object?>.from(card);
        _error = '';
      });
      _startPoll();
      if (action != 'got_it') unawaited(_useSms());
    } catch (error) {
      if (mounted && !quiet) setState(() => _error = askodoxWords(te, 'కుదరలేదు, మళ్లీ ప్రయత్నించండి', 'Could not do that, try again'));
    } finally {
      if (mounted && !quiet) setState(() => _busy = false);
    }
  }

  Widget _title() {
    final number = '${_card['read_back'] ?? ''}'.isNotEmpty ? '${_card['read_back']}' : '${_card['number'] ?? ''}';
    final op = '${_card['operator_label'] ?? ''}';
    return Row(children: [
      Expanded(
        child: Text(
          [
            '${_card['service_label'] ?? ''}',
            if (number.isNotEmpty) number,
            if (op.isNotEmpty) op,
            if ((_card['amount_paise'] as num? ?? 0) > 0) '${_card['amount']}',
          ].join(' · '),
          style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.text),
        ),
      ),
      if ('${_card['label'] ?? ''}'.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
          child: Text('${_card['label']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ),
    ]);
  }

  Widget _chip(String key, String label, VoidCallback onTap, {bool strong = false}) => Padding(
        padding: const EdgeInsets.only(right: 6, bottom: 6),
        child: ActionChip(
          key: ValueKey(key),
          label: Text(label, style: TextStyle(fontWeight: strong ? FontWeight.w800 : FontWeight.w600)),
          backgroundColor: strong ? AskodoxLook.accent : null,
          onPressed: _busy ? null : onTap,
        ),
      );

  Widget _bigButton(String key, String label, VoidCallback? onTap, {bool teal = false}) => SizedBox(
        height: 50,
        child: FilledButton(
          key: ValueKey(key),
          style: FilledButton.styleFrom(
            backgroundColor: teal ? AskodoxLook.accentText : AskodoxLook.accent,
            foregroundColor: teal ? AskodoxLook.sheet : AskodoxLook.onAccent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _busy ? null : onTap,
          child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
      );

  List<Widget> _numberStep() {
    final saved = (_card['saved'] as List? ?? const []).whereType<Map>().toList();
    final own = '${_card['own_number'] ?? ''}';
    return [
      Wrap(children: [
        if (own.isNotEmpty) _chip('askodoxServiceOwn', te ? 'నా నంబర్ ($own)' : askodoxFill('My number ({0})', [own]), () => _do('number', {'own': true})),
        for (final s in saved)
          _chip('askodoxServiceSaved-${s['id']}', '${s['label']} · ${s['number_masked']}',
              () => _do('number', {'saved_id': '${s['id']}'})),
      ]),
      TextField(
        key: const Key('askodoxServiceNumber'),
        controller: _number,
        keyboardType: TextInputType.phone,
        decoration: InputDecoration(labelText: '${_card['field_label'] ?? (askodoxWords(te, 'నంబర్', 'Number'))}'),
      ),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _label,
            decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు (ఉదా: అమ్మ)', 'Name (e.g. Amma)')),
          ),
        ),
        Checkbox(value: _save, onChanged: (v) => setState(() => _save = v ?? false)),
        Text(askodoxWords(te, 'సేవ్', 'Save')),
      ]),
      const SizedBox(height: 6),
      _bigButton('askodoxServiceNumberGo', askodoxWords(te, 'సరే', 'OK'),
          () => _do('number', {'number': _number.text, 'label': _label.text.trim(), 'save': _save})),
    ];
  }

  List<Widget> _operatorStep({required bool confirm}) {
    final ops = (_card['operators'] as List? ?? const []).whereType<Map>().toList();
    final current = '${_card['operator'] ?? ''}';
    final circle = '${_card['circle'] ?? ''}';
    return [
      if (confirm) Text('${_card['ask'] ?? ''}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      if (confirm && '${_card['guess_note'] ?? ''}'.isNotEmpty)
        Text('${_card['guess_note']}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      Wrap(children: [
        if (confirm && current.isNotEmpty)
          _chip('askodoxServiceConfirmYes', askodoxWords(te, 'సరే', 'Yes'), () => _do('operator', {'operator': current, 'circle': circle}),
              strong: true),
        for (final o in ops)
          if (o['key'] != current || !confirm)
            _chip('askodoxServiceOperator-${o['key']}', '${o['label']}',
                () => _do('operator', {'operator': '${o['key']}', 'circle': circle})),
      ]),
    ];
  }

  List<Widget> _planStep() {
    final plans = (_card['plans'] as List? ?? const []).whereType<Map>().toList();
    return [
      if ('${_card['current_line'] ?? ''}'.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('${_card['current_line']}',
              key: const Key('askodoxServiceCurrentLine'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      if ('${_card['note'] ?? ''}'.isNotEmpty)
        Text('${_card['note']}', style: TextStyle(fontSize: 12.5, color: AskodoxLook.warnText)),
      for (final p in plans)
        Card(
          key: ValueKey('askodoxServicePlan-${p['id']}'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text('₹${(p['price_paise'] as num) ~/ 100} · ${te ? askodoxHowMany(p['days'], 'రోజు', 'రోజులు') : askodoxFill('{0} days', [p['days']])}'
                '${(p['data_gb_day'] as num? ?? 0) > 0 ? ' · ${p['data_gb_day']}GB/${te ? 'రోజు' : askodoxWordsFor('day')}' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${p['reason'] ?? ''}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _busy ? null : () => _do('plan', {'plan_id': '${p['id']}'}),
          ),
        ),
      if (plans.isEmpty) ..._amountStep(),
    ];
  }

  List<Widget> _amountStep() => [
        TextField(
          key: const Key('askodoxServiceAmount'),
          controller: _amount,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: askodoxWords(te, 'మొత్తం ₹', 'Amount ₹')),
        ),
        const SizedBox(height: 6),
        _bigButton('askodoxServiceAmountGo', askodoxWords(te, 'సరే', 'OK'), () {
          final rupees = int.tryParse(_amount.text.replaceAll(RegExp(r'\D'), '')) ?? 0;
          unawaited(_do('amount', {'amount_paise': rupees * 100}));
        }),
      ];

  List<Widget> _verify() {
    final verify = _card['verify'];
    final checks = verify is Map ? (verify['checks'] as List? ?? const []).whereType<Map>().toList() : <Map>[];
    final ok = askodoxServiceChecksPass(_card) && _card['can_send'] == true;
    return [
      Text(askodoxWords(te, 'పే చేసే ముందు చెక్ చేశాం', 'Checked before you pay'),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
      const SizedBox(height: 6),
      for (final c in checks)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Icon(c['ok'] == true ? Icons.check_circle : Icons.error,
                size: 20, color: c['ok'] == true ? AskodoxLook.accentText : AskodoxLook.warnStrong),
            const SizedBox(width: 8),
            Expanded(child: Text('${c['say']}', style: const TextStyle(fontSize: 14))),
          ]),
        ),
      const SizedBox(height: 6),
      if (ok)
        _bigButton('askodoxServiceSend', askodoxWords(te, 'దగ్గర్లో షాప్‌కి పంపు', 'Send to a nearby shop'), () {
          final loc = widget.location;
          unawaited(_do('send', {if (loc != null) 'lat': loc.lat, if (loc != null) 'lon': loc.lon}));
        })
      else
        Container(
          key: const Key('askodoxServiceVerifyFailed'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(10)),
          child: Text(askodoxWords(te, 'ఒక వివరం సరిపోలేదు, పే బటన్ ఉండదు. పైన చెప్పింది సరిచేయండి.', 'A check failed -- so there is no pay button. Fix what is marked above.'),
              style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
        ),
      if (_card['plans'] is List && (_card['plans'] as List).length > 1)
        Wrap(children: [
          for (final p in (_card['plans'] as List).whereType<Map>())
            if ((_card['plan'] is! Map) || (_card['plan'] as Map)['id'] != p['id'])
              _chip('askodoxServiceOtherPlan-${p['id']}', '₹${(p['price_paise'] as num) ~/ 100}',
                  () => _do('plan', {'plan_id': '${p['id']}'})),
        ]),
    ];
  }

  Future<void> _pay() async {
    final pay = _card['pay'];
    if (pay is! Map) return;
    final ok = await launchUrl(Uri.parse('${pay['upi']}'), mode: LaunchMode.externalApplication);
    if (!mounted) return;
    if (!ok) {
      setState(() => _error = askodoxWords(te, 'UPI యాప్ తెరుచుకోలేదు', 'No UPI app opened'));
      return;
    }
    // Back from the UPI app: one tap says it was sent (the shop still checks its own UPI).
    final sent = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(te ? '${_card['amount']} పంపారా?' : askodoxFill('Did you send {0}?', [_card['amount']])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(askodoxWords(te, 'లేదు', 'No'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(askodoxWords(te, 'పంపాను', 'Yes, sent'))),
        ],
      ),
    );
    if (sent == true) await _do('paid', const {});
  }

  List<Widget> _status() {
    final state = '${_card['state']}';
    final shop = _card['shop'] is Map ? _card['shop'] as Map : const {};
    final noShop = _card['no_shop'] is Map ? _card['no_shop'] as Map : null;
    Widget step(bool done, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Icon(done ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 20, color: done ? AskodoxLook.accentText : AskodoxLook.line),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(fontWeight: done ? FontWeight.w700 : FontWeight.w500))),
          ]),
        );
    final reached = {
      'offered': 1, 'accepted': 2, 'paid': 3, 'done': 4, 'disputed': 4, 'refunded': 4,
    }[state] ?? 0;
    return [
      if (shop.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Expanded(child: Text('${askodoxWords(te, 'రీఛార్జ్ చేసేది', 'Done by')}: ${shop['name']}',
                style: const TextStyle(fontWeight: FontWeight.w700))),
            Text('${shop['completed']} ✓', key: const Key('askodoxServiceShopDone')),
          ]),
        ),
      const SizedBox(height: 8),
      if (noShop != null) ...[
        Text('${noShop['say']}', style: const TextStyle(fontSize: 14)),
        if ('${noShop['link'] ?? ''}'.isNotEmpty)
          TextButton.icon(
            key: const Key('askodoxServiceOfficial'),
            onPressed: () => askodoxOpenOutside(context, Uri.parse('${noShop['link']}'), source: AskodoxOutSource.service),
            icon: const Icon(Icons.open_in_new),
            label: Text('${noShop['link_label']}'),
          ),
      ] else ...[
        step(reached >= 1, askodoxWords(te, 'షాప్‌కి పంపాం', 'Sent to the shop')),
        if (_card['team'] != true) step(reached >= 2, askodoxWords(te, 'షాప్ ఒప్పుకుంది', 'Shop accepted')),
        step(reached >= 3, _card['money_seen'] == true
            ? (te ? 'షాప్‌కి ${_card['amount']} చేరింది' : askodoxFill('{0} reached the shop', [_card['amount']]))
            : (askodoxWords(te, 'మీరు పే చేశారు', 'You paid'))),
        step(state == 'done', askodoxWords(te, 'షాప్ రీఛార్జ్ చేసింది', 'Shop did the recharge')),
      ],
      if (askodoxServiceCanPay(_card)) ...[
        const SizedBox(height: 6),
        _bigButton('askodoxServicePay', te ? 'షాప్ UPI కి ${_card['amount']} పే చేయండి' : askodoxFill('Pay {0} to the shop UPI', [_card['amount']]),
            () => unawaited(_pay())),
        const SizedBox(height: 4),
        Text('${(_card['pay'] as Map)['line']}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
      ],
      if (state == 'done') ...[
        Wrap(children: [
          _chip('askodoxServiceGotIt', askodoxWords(te, 'రీఛార్జ్ వచ్చింది ✓', 'Recharge received ✓'), () => _do('got_it', const {})),
          _chip('askodoxServiceRemind', askodoxWords(te, 'గడువు ముందు గుర్తు చేయి', 'Remind me before expiry'),
              () => _do('reminder', {'on': true})),
        ]),
      ],
      if (state == 'paid' || state == 'done')
        TextButton(
          key: const Key('askodoxServiceNotReceived'),
          onPressed: _busy ? null : () => _do('not_received', const {}),
          child: Text(askodoxWords(te, 'రీఛార్జ్ రాలేదా? ఇక్కడ చెప్పండి', 'Recharge not received? Tell us'),
              style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w700)),
        ),
      if (state == 'disputed')
        Text(askodoxWords(te, 'షాప్‌కి గట్టిగా చెప్పాం. 24 గంటల్లో అదే UPI కి డబ్బు వెనక్కి రావాలి.', 'The shop is alerted: the money must come back to the same UPI within 24 hours.'),
            style: TextStyle(color: AskodoxLook.warnText)),
      if (state == 'disputed' && askodoxProofCount(_card['proofs'], 'user') < 3)
        TextButton.icon(
          key: const Key('askodoxServiceUserProof'),
          onPressed: _busy
              ? null
              : () async {
                  final image = await widget.pickProof();
                  if (image != null && mounted) await _do('proof', {'image': image});
                },
          icon: const Icon(Icons.image_outlined),
          label: Text(askodoxProofCount(_card['proofs'], 'user') > 0
              ? (askodoxWords(te, 'స్క్రీన్‌షాట్ పంపారు ✓ · ఇంకోటి', 'Screenshot sent ✓ · add another'))
              : (askodoxWords(te, 'స్క్రీన్‌షాట్ ఉంటే పంపండి (కావాలంటే)', 'Have a screenshot? Send it (optional)'))),
        ),
      if (const {'offered', 'accepted'}.contains(state))
        TextButton(onPressed: _busy ? null : () => _do('cancel', const {}), child: Text(askodoxWords(te, 'క్యాన్సిల్', 'Cancel'))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final step = '${_card['step'] ?? ''}';
    final body = switch (step) {
      'number' => _numberStep(),
      'confirm' => _operatorStep(confirm: true),
      'operator' => _operatorStep(confirm: false),
      'plan' => _planStep(),
      'amount' => _amountStep(),
      'verify' => _verify(),
      _ => _status(),
    };
    return Card(
      key: const Key('askodoxServiceCard'),
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: step == 'verify' ? AskodoxLook.accentText : AskodoxLook.line, width: step == 'verify' ? 2 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title(),
          const SizedBox(height: 10),
          ...body,
          if (_askSms) _smsAsk(),
          if (_card['sms_confirmed'] == true)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(askodoxWords(te, 'ఆపరేటర్ SMS వచ్చింది — పూర్తయింది ✓', 'Operator SMS came -- done ✓'),
                  key: const Key('askodoxServiceSmsConfirmed'),
                  style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
            ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error, style: TextStyle(color: AskodoxLook.warnStrong)),
            ),
        ]),
      ),
    );
  }
}
