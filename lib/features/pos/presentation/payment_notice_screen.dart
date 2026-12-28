import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

import '../../../core/providers/backend_providers.dart';
import '../data/pos_payment_alerts.dart';
import '../data/pos_repository.dart';
import '../domain/money_ledger.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// What a payment notification is about, from the id the phone gave it: a reminder (`due_said:<due>:<day>:<left>`),
/// or a history row (its own local id, also as `bill|<id>` / `ask|<id>`).
({String due, String day, String row}) askodoxNoticeOf(String id) {
  final due = RegExp(r'^due_said:(.*):(\d{4}-\d{2}-\d{2}):-?\d+$').firstMatch(id);
  if (due != null) {
    final name = due.group(1)!;
    // A reminder made from a bill SMS is about that bill's row.
    return (due: name, day: due.group(2)!, row: name.startsWith('bill-') ? name.substring(5) : '');
  }
  for (final mark in const ['bill|', 'ask|']) {
    if (id.startsWith(mark)) return (due: '', day: '', row: id.substring(mark.length));
  }
  return (due: '', day: '', row: id);
}

/// Owner 2026-12-16: a tap on a payment notification opens THAT notification -- its words, the message it was read
/// from, and for a bill / reminder "already paid?" yes / no / stop. Nothing leaves the phone.
class AskodoxPaymentNoticeScreen extends ConsumerStatefulWidget {
  const AskodoxPaymentNoticeScreen({super.key, required this.id, this.title = '', this.text = '', this.shop = ''});
  final String id, title, text, shop;

  @override
  ConsumerState<AskodoxPaymentNoticeScreen> createState() => _AskodoxPaymentNoticeScreenState();
}

class _AskodoxPaymentNoticeScreenState extends ConsumerState<AskodoxPaymentNoticeScreen> {
  AskodoxMyPhoneAlerts? _mine;
  AskodoxJson? _row;
  AskodoxDue? _due;
  String _done = '';

  late final _about = askodoxNoticeOf(widget.id);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var rows = const <AskodoxJson>[];
    AskodoxMyPhoneAlerts? mine;
    try {
      rows = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
    } catch (_) {}
    try {
      mine = await AskodoxMyPhoneAlerts.load();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _mine = mine;
      _row = rows.where((e) => _about.row.isNotEmpty && '${e['local_id']}' == _about.row).firstOrNull;
      _due = mine?.dues.where((d) => d.id == _about.due).firstOrNull;
    });
  }

  Future<void> _answer(String said, void Function(AskodoxMyPhoneAlerts m) edit) async {
    final m = _mine;
    if (m == null) return;
    edit(m);
    setState(() => _done = said);
    await m.save();
    try {
      final session = ref.read(authSessionProvider);
      final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
      await bridge.configurePersonal(m.nativeConfig(
          baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '',
          token: session.user == null ? '' : (session.tokenPlaceholder ?? ''),
          autoDues: await m.autoBillDues(bridge)));
    } catch (_) {} // the answer is kept; the next app start sends it to the reminders
  }

  void _paid() => _answer('paid', (m) {
        final due = _due;
        if (due != null) {
          m.dues = [
            for (final d in m.dues) d.id == due.id ? d.copyWith(paidDates: {...d.paidDates, _about.day}.toList()) : d
          ];
        } else {
          m.dismissed = {...m.dismissed, askodoxBillPaidKey(_row?['amount_paise'], _row?['due_date'])};
        }
      });

  void _notYet() => _answer('not', (m) {
        if (_due == null) m.dismissed = {...m.dismissed, askodoxBillNotKey(_about.row)};
      });

  void _stop() => _answer('stop', (m) {
        final due = _due;
        if (due != null) {
          m.dues = [for (final d in m.dues) if (d.id != due.id) d];
          return;
        }
        final party = '${_row?['party'] ?? ''}'.trim();
        m.dismissed = {
          ...m.dismissed,
          askodoxBillPaidKey(_row?['amount_paise'], _row?['due_date']),
          if (party.isNotEmpty) askodoxBillStopKey(party),
        };
      });

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final row = _row;
    final due = _due;
    final bill = due != null || row?['info'] == 'bill';
    final answer = _done.isNotEmpty
        ? _done
        : due != null && due.paidDates.contains(_about.day)
            ? 'paid'
            : row?['info'] == 'bill'
                ? (askodoxBillAnswer(row!, _mine?.dismissed ?? const {}) ?? '')
                : '';
    final amount = due?.amountPaise ?? row?['amount_paise'];
    final name = due?.name ?? '${row?['party'] ?? ''}';
    final day = _about.day.isNotEmpty ? _about.day : '${row?['due_date'] ?? ''}';
    final message = [
      '${row?['raw_title'] ?? ''}'.trim(),
      '${row?['raw_text'] ?? ''}'.trim(),
    ].where((x) => x.isNotEmpty).join('\n');
    Widget button(String key, String label, VoidCallback onTap, {bool main = false}) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SizedBox(
            height: 56,
            child: main
                ? FilledButton(key: Key(key), onPressed: onTap, child: Text(label))
                : OutlinedButton(key: Key(key), onPressed: onTap, child: Text(label)),
          ),
        );
    return Scaffold(
      key: const Key('askodoxPaymentNotice'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నోటిఫికేషన్', 'Notification'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (amount is num)
          Text(askodoxRupees(amount),
              key: const Key('askodoxPaymentNoticeAmount'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
        if (name.trim().isNotEmpty)
          Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (DateTime.tryParse(day) case final d?)
          Text(
              te
                  ? 'కట్టాల్సిన తేదీ: ${d.day}-${d.month}-${d.year}'
                  : askodoxFill('Pay by: {0}-{1}-{2}', [d.day, d.month, d.year]),
              textAlign: TextAlign.center,
              style: TextStyle(color: AskodoxLook.muted)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.title.isNotEmpty)
                Text(widget.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              if (widget.text.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(widget.text, style: const TextStyle(fontSize: 16)),
              ],
            ]),
          ),
        ),
        // The words came with the page's address, and any app on the phone can hand one over: what this phone has no record of
        // is never shown as money that came (full audit 2026-12-28).
        if (_mine != null && row == null && due == null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
                askodoxWords(te, 'ఇవి నోటిఫికేషన్‌లోని మాటలే. డబ్బు వచ్చిందో లేదో కింద చూడండి.',
                    'These are only the words of a notification. Check below whether the money came.'),
                key: const Key('askodoxPaymentNoticeUnknown'),
                style: TextStyle(color: AskodoxLook.muted)),
          ),
        if (message.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(askodoxWords(te, 'ఈ మెసేజ్ నుంచి చదివాం (ఈ ఫోన్‌లోనే ఉంటుంది)', 'Read from this message (stays on this phone)'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          SelectableText(message, key: const Key('askodoxPaymentNoticeMessage')),
        ],
        const SizedBox(height: 8),
        if (bill && answer.isEmpty) ...[
          Text(askodoxWords(te, 'ఇది కట్టేశారా?', 'Already paid?'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          button('askodoxPaymentNoticeYes', askodoxWords(te, 'అవును, కట్టేశాను', 'Yes, paid'), _paid, main: true),
          button('askodoxPaymentNoticeNo', askodoxWords(te, 'కాదు, ఇంకా కట్టలేదు', 'No, not yet'), _notYet),
          // owner 2026-12-20: no ఆపు -- the third answer is a కాదు that ends the reminders
          button('askodoxPaymentNoticeStop', askodoxWords(te, 'కాదు, ఇక గుర్తు చేయొద్దు', 'No more reminders'), _stop),
        ],
        if (answer.isNotEmpty)
          Text(
              switch (answer) {
                'paid' => askodoxWords(te, '✓ కట్టేశారు. దీనికి ఇక గుర్తు చేయను.', '✓ Paid. No more reminders for this.'),
                'stop' => askodoxWords(te, 'సరే, ఇక గుర్తు చేయను.', 'OK, no more reminders.'),
                _ => askodoxWords(te, 'సరే, కట్టాల్సిన రోజు మళ్ళీ గుర్తు చేస్తాను.', 'OK, I will remind you again on the day.'),
              },
              key: const Key('askodoxPaymentNoticeAnswer'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.good)),
        if (widget.shop.isNotEmpty)
          button('askodoxPaymentNoticeShop', askodoxWords(te, 'షాప్ పేమెంట్లు చూడు', 'See the shop payments'),
              () => context.push('/pos/${Uri.encodeComponent(widget.shop)}/payment-alerts'))
        else if (_about.due.isNotEmpty)
          button('askodoxPaymentNoticeAll', askodoxWords(te, 'రాబోయే చెల్లింపులన్నీ చూడు', 'See everything coming up'),
              () => context.push('/me/dues'))
        else
          button('askodoxPaymentNoticeAll', askodoxWords(te, 'పేమెంట్ హిస్టరీ చూడు', 'See the payment history'),
              () => context.push('/me/payments/phone?open=history')),
      ]),
    );
  }
}
