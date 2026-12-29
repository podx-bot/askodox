import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../business/presentation/biz_money.dart' show AskodoxCashEntrySheet, askodoxCashCategory;
import '../../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_dues_screen.dart' show askodoxDueDateChoices, askodoxIsoDay;
import '../../pos/presentation/pos_purchase_screens.dart' show askodoxSerialLookup;
import '../domain/step_logic.dart';
import 'report_details.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../pos/data/seen_before.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, glance pages batch 4): Baaki reminders `/pos/:id/dues`, Bills `/pos/:id/invoices`,
/// Expiry & stock value `/pos/:id/stock-report`, Cashbook `/biz/:id/money/cashbook`, Reports `/biz/:id/reports`.
/// One number on top, one list in the middle, ONE big button at the bottom; the rest in the header ⋮. Their old pages
/// were removed 2026-12-11 (tester advice 25); the full report lives in `report_details.dart`.

Future<void> _sheet(BuildContext context, List<Widget> children) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      ),
    );

// ============================================================================ baaki reminders
class AskodoxDuesRemindersStepsScreen extends ConsumerStatefulWidget {
  const AskodoxDuesRemindersStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDuesRemindersStepsScreen> createState() => _DuesRemindersState();
}

class _DuesRemindersState extends ConsumerState<AskodoxDuesRemindersStepsScreen> {
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final d = await _repo.dueReminders(widget.businessId);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _whatsApp(AskodoxJson r) async {
    final te = _te;
    final uri = Uri.parse('https://wa.me/${r['whatsapp_to'] ?? ''}?text=${Uri.encodeComponent('${r['text'] ?? ''}')}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!mounted) return;
    if (!ok) {
      askodoxPosSnack(context, askodoxWords(te, 'WhatsApp తెరవలేకపోయాను.', 'Could not open WhatsApp.'));
      return;
    }
    try {
      await _repo.markDueReminded(widget.businessId, '${r['invoice_id']}');
    } catch (_) {}
    await _load();
  }

  Future<void> _askodoxCall(AskodoxJson r) async {
    final te = _te;
    try {
      await _repo.callDueCustomer(widget.businessId, '${r['invoice_id']}');
      if (mounted) {
        askodoxPosSnack(context, askodoxWords(te, 'కస్టమర్ ఫోన్‌లో ASKODOX కాల్ రింగ్ అవుతోంది. బాకీ గుర్తు ASKODOX Answer చెప్తుంది.', "An ASKODOX call is ringing on the customer's phone. ASKODOX Answer will say the reminder."));
      }
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Owner 2026-11-25: the shop owner's own switch -- reminders for people who are not on ASKODOX go by themselves.
  Future<void> _setAuto(bool on) async {
    final te = _te;
    try {
      await _repo.setDueAuto(widget.businessId, on);
      if (!mounted) return;
      askodoxPosSnack(
          context,
          on
              ? (askodoxWords(te, 'ఆన్: ఇక గుర్తులు WhatsApp లో వాటంతట అవే వెళ్తాయి (రోజుకి ఒకసారి).', 'On: reminders now go on WhatsApp by themselves (once a day).'))
              : (askodoxWords(te, 'ఆఫ్: ఒక్కొక్కరికి మీరే నొక్కి పంపాలి.', 'Off: you send each one with a tap.')));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _setDate(AskodoxJson r, DateTime date) async {
    try {
      await _repo.setDueDate(widget.businessId, '${r['invoice_id']}', askodoxIsoDay(date));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  String _when(AskodoxJson r) {
    final te = _te;
    final left = askodoxPosInt(r['days_left']);
    if (left < 0) return te ? '${askodoxHowMany(-left, 'రోజు', 'రోజులు')} దాటింది' : askodoxFill('{0} days late', [-left]);
    if (left == 0) return te ? 'ఈరోజే' : 'today';
    if (left == 1) return te ? 'రేపు' : 'tomorrow';
    return te ? '$left రోజుల్లో' : askodoxFill('in {0} days', [left]);
  }

  bool _canSend(AskodoxJson r) => r['state'] == 'remind' && r['sent_today'] != true && '${r['whatsapp_to'] ?? ''}'.isNotEmpty;

  Future<void> _open(AskodoxJson r) async {
    final te = _te;
    await _sheet(context, [
      Text('${'${r['customer'] ?? ''}'.isEmpty ? (askodoxWords(te, 'కస్టమర్', 'Customer')) : r['customer']} · ${askodoxStepRupees(askodoxPosInt(r['due_paise']))}',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
      Text('${r['number']} · ${askodoxWords(te, 'కట్టాల్సిన తేదీ', 'Pay by')} ${r['pay_date']} (${_when(r)})',
          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      if (_canSend(r))
        Builder(
          builder: (ctx) => FilledButton.icon(
            key: Key('askodoxDuesStepsWhatsApp-${r['invoice_id']}'),
            style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(_whatsApp(r));
            },
            icon: const Icon(Icons.chat),
            label: const Text('WhatsApp', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
      // Owner 2026-12-02: a customer on ASKODOX gets the reminder as a free ASKODOX call.
      if (r['on_askodox'] == true) ...[
        const SizedBox(height: 8),
        Builder(
          builder: (ctx) => OutlinedButton.icon(
            key: Key('askodoxDuesStepsCall-${r['invoice_id']}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(_askodoxCall(r));
            },
            icon: const Icon(Icons.call_rounded),
            label: Text(askodoxWords(te, 'ASKODOX కాల్‌తో గుర్తు చేయి', 'Remind with an ASKODOX call')),
          ),
        ),
      ],
      if (r['state'] == 'remind' && '${r['whatsapp_to'] ?? ''}'.isEmpty)
        Text(askodoxWords(te, 'ఫోన్ నంబర్ లేదు — కస్టమర్ వివరాల్లో నంబర్ చేర్చండి.', 'No phone number — add it to the customer.')),
      const SizedBox(height: 10),
      Text(askodoxWords(te, 'కొత్త తేదీ:', 'New date:'), style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Builder(
        builder: (ctx) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in askodoxDueDateChoices(DateTime.now()))
            OutlinedButton(
              key: Key('askodoxDuesStepsDate-${r['invoice_id']}-${c.$1}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(100, 48)),
              onPressed: () {
                Navigator.pop(ctx);
                unawaited(_setDate(r, c.$3));
              },
              child: Text(te ? c.$2 : askodoxInWords(c.$1)),
            ),
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    final items = askodoxPosList(data?['items']);
    final order = {'remind': 0, 'overdue': 1, 'later': 2};
    final sorted = [...items]..sort((a, b) => (order['${a['state']}'] ?? 3).compareTo(order['${b['state']}'] ?? 3));
    final total = items.fold<int>(0, (s, r) => s + askodoxPosInt(r['due_paise']));
    final next = sorted.where(_canSend).firstOrNull;
    final auto = askodoxPosMap(data?['auto']);
    return AskodoxStepScaffold(
      key: const Key('askodoxDuesRemindersSteps'),
      title: askodoxWords(te, 'బాకీ గుర్తులు', 'Baaki reminders'),
      more: [
        if (auto['available'] == true && auto['owner'] == true)
          AskodoxStepMore(
              'askodoxDuesStepsAuto',
              auto['on'] == true
                  ? (askodoxWords(te, 'ఆటోమేటిక్ WhatsApp ఆఫ్ చేయి', 'Turn automatic WhatsApp off'))
                  : (askodoxPosInt(auto['price_paise']) > 0
                      ? (te
                          ? 'ఆటోమేటిక్ WhatsApp ఆన్ చేయి · ఒక్కో మెసేజ్ ${askodoxPosInt(auto['price_paise'])} పైసలు'
                          : askodoxFill('Turn automatic WhatsApp on · {0} paise a message', [askodoxPosInt(auto['price_paise'])]))
                      : (askodoxWords(te, 'ఆటోమేటిక్ WhatsApp ఆన్ చేయి', 'Turn automatic WhatsApp on'))),
              Icons.auto_mode_rounded,
              () => _setAuto(auto['on'] != true)),
      ],
      body: _error != null && data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : data == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(total), label: askodoxWords(te, 'రావాల్సిన బాకీ', 'Baaki to collect'), size: 40),
                    const SizedBox(height: 10),
                    if (auto['on'] == true && auto['available'] == true)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: AskodoxStepPill(
                            askodoxWords(te, 'ఆటోమేటిక్ WhatsApp ఆన్ · రోజుకి ఒకసారి వాటంతట అవే వెళ్తాయి', 'Automatic WhatsApp on · sent by itself once a day'),
                            key: const Key('askodoxDuesStepsAutoOn')),
                      ),
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'బాకీ బిల్లులు లేవు 🎉', 'No unpaid bills 🎉'),
                            key: const Key('askodoxDuesStepsNone'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                      ),
                    for (final r in sorted)
                      AskodoxStepPersonRow(
                        key: Key('askodoxDuesStepsRow-${r['invoice_id']}'),
                        name: '${'${r['customer'] ?? ''}'.isEmpty ? (askodoxWords(te, 'కస్టమర్', 'Customer')) : r['customer']}',
                        sub: r['sent_auto'] == true
                            ? (te ? '✓ WhatsApp దానంతట అదే వెళ్ళింది · ${_when(r)}' : askodoxFill('✓ WhatsApp sent by itself · {0}', [_when(r)]))
                            : r['sent_today'] == true
                                ? (te ? '✓ పంపాం · ${_when(r)}' : askodoxFill('✓ Sent · {0}', [_when(r)]))
                                : _when(r),
                        amount: askodoxStepRupees(askodoxPosInt(r['due_paise'])),
                        amountColor: r['state'] == 'overdue' ? askodoxStepBad : askodoxStepWarn,
                        onTap: () => _open(r),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDuesStepsNext'),
        label: next != null ? (askodoxWords(te, 'తర్వాతి వారికి గుర్తు చేయి', 'Remind next')) : (askodoxWords(te, 'అందరికీ పంపాం ✓', 'All reminded ✓')),
        icon: Icons.chat,
        onPressed: next == null ? null : () => _whatsApp(next),
      ),
    );
  }
}

// ============================================================================ bills
class AskodoxInvoicesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxInvoicesStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxInvoicesStepsScreen> createState() => _InvoicesState();
}

class _InvoicesState extends ConsumerState<AskodoxInvoicesStepsScreen> {
  List<AskodoxJson>? _list;
  Object? _error;
  final _search = TextEditingController();
  String _q = '';

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      await askodoxSeenBefore<AskodoxJson>(repo, widget.businessId, 'billPage', () => repo.invoicePage(widget.businessId),
          empty: _list == null, show: (page, {required old}) {
        if (!mounted) return;
        final l = askodoxPosList(page['invoices']);
        setState(() {
          _list = l;
          _old = old;
          _more = !old && (page['more'] == true || (page['more'] == null && l.length >= _page));
          _count = askodoxPosInt(page['count']);
          _error = null;
        });
      });
    } catch (e) {
      if (mounted && _list == null) setState(() => _error = e);
    }
  }

  /// The newest 200 come first (that was all there was, and nothing said so, audit 2026-12-28); a tap brings the ones before.
  static const _page = 200;
  bool _more = false;
  int _count = 0; // all the bills there are, 0 = an older server does not say
  bool _old = false;
  bool _asking = false;

  Future<void> _older() async {
    final have = _list ?? const <AskodoxJson>[];
    if (have.isEmpty || _asking) return;
    setState(() => _asking = true);
    // From the last bill on the page on: a day of 1,000 bills and more ended here without a word (audit 2026-12-28). An older server
    // does not know `before`: the oldest day is asked again from its first bill, the ones of it that are here already come along.
    final day = '${have.last['local_date']}';
    final most = (_page + have.where((i) => '${i['local_date']}' == day).length).clamp(_page, 1000);
    try {
      final page = await ref.read(askodoxPosRepositoryProvider).invoicePage(widget.businessId, dateTo: day, limit: most, before: '${have.last['id']}');
      if (!mounted) return;
      final got = askodoxPosList(page['invoices']);
      final ids = {for (final i in have) i['id']};
      final older = [for (final i in got) if (!ids.contains(i['id'])) i];
      setState(() {
        _list = [...have, ...older];
        _more = page['before'] == null ? older.isNotEmpty && got.length >= most : page['more'] == true;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    final live = [for (final i in list ?? <AskodoxJson>[]) if (i['status'] != 'cancelled') i];
    final total = live.fold<int>(0, (s, i) => s + askodoxPosInt(i['grand_total_paise']));
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final i in list ?? <AskodoxJson>[])
        if (q.isEmpty || '${i['number']} ${i['customer_name']}'.toLowerCase().contains(q)) i
    ];
    return AskodoxStepScaffold(
      key: const Key('askodoxInvoicesSteps'),
      title: askodoxWords(te, 'బిల్లులు', 'Bills'),
      more: const [],
      body: AskodoxSeenBefore(old: _old, child: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(total),
                        label: _more
                            ? _count > live.length
                                ? (te ? 'మొత్తం $_count బిల్లుల్లో చివరి ${live.length}' : askodoxFill('The last {0} of {1} bills', [live.length, _count]))
                                : (te ? 'చివరి ${live.length} బిల్లులు' : askodoxFill('The last {0} bills', [live.length]))
                            : (te ? askodoxHowMany(live.length, 'బిల్లు', 'బిల్లులు') : askodoxFill('{0} bills', [live.length])),
                        size: 40),
                    const SizedBox(height: 10),
                    AskodoxStepSearch(
                      controller: _search,
                      hint: askodoxWords(te, 'బిల్లు నంబర్ / పేరు', 'Bill number / name'),
                      fieldKey: const Key('askodoxInvoicesStepsSearch'),
                      onChanged: (v) => setState(() => _q = v),
                    ),
                    if (shown.isEmpty)
                      AskodoxStepEmpty(
                          titleKey: const Key('askodoxInvoicesStepsNone'),
                          title: list.isEmpty ? askodoxWords(te, 'బిల్లులు ఇంకా లేవు', 'No bills yet') : askodoxWords(te, 'ఆ మాటతో బిల్లు దొరకలేదు', 'No bill has that word'),
                          why: list.isEmpty
                              ? askodoxWords(te, 'కింద "కొత్త బిల్లు" నొక్కి మొదటి బిల్లు వేయండి. వేసిన బిల్లులు అన్నీ ఇక్కడ ఉంటాయి.', 'Tap "New bill" below for your first bill. Every bill stays here.')
                              : _more
                                  ? askodoxWords(te, 'పైన చూపిన బిల్లుల్లో లేదు. కింద "ఇంకా పాత బిల్లులు" నొక్కండి.', 'Not among the bills shown. Tap "Older bills" below.')
                                  : askodoxWords(te, 'బిల్లు నంబర్ లేదా పేరుతో వెతకండి.', 'Try the bill number or the name.')),
                    for (final i in shown)
                      AskodoxStepPersonRow(
                        key: Key('askodoxInvoicesStepsRow-${i['id']}'),
                        name: '${'${i['customer_name'] ?? ''}'.isEmpty ? (askodoxWords(te, 'కస్టమర్', 'Walk-in')) : i['customer_name']}',
                        sub: '${i['number']} · ${i['local_date']}${i['status'] == 'cancelled' ? (askodoxWords(te, ' · రద్దు', ' · cancelled')) : ''}',
                        amount: askodoxStepRupees(askodoxPosInt(i['grand_total_paise'])),
                        amountColor: i['status'] == 'cancelled' ? askodoxStepMuted : askodoxStepInk,
                        onTap: () => context.push('/pos/${widget.businessId}/invoice/${i['id']}'),
                      ),
                    if (_more)
                      AskodoxStepOlder(
                          key: const Key('askodoxInvoicesStepsOlder'),
                          label: askodoxWords(te, 'ఇంకా పాత బిల్లులు', 'Older bills'),
                          busy: _asking,
                          onTap: _older),
                  ]),
                )),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxInvoicesStepsNew'),
        label: askodoxWords(te, 'కొత్త బిల్లు', 'New bill'),
        icon: Icons.receipt_long,
        onPressed: () async {
          await context.push('/my-shop/sale');
          if (mounted) await _load();
        },
      ),
    );
  }
}

// ============================================================================ expiry & stock value
class AskodoxStockStepsScreen extends ConsumerStatefulWidget {
  const AskodoxStockStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxStockStepsScreen> createState() => _StockState();
}

class _StockState extends ConsumerState<AskodoxStockStepsScreen> {
  AskodoxJson? _expiry;
  AskodoxJson? _value;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final e = await repo.expiryReport(widget.businessId, days: 60);
      AskodoxJson? v;
      try {
        v = await repo.valuation(widget.businessId);
      } on AskodoxPosException {
        v = null; // the role may not see reports
      }
      if (mounted) {
        setState(() {
          _expiry = e;
          _value = v;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _expiry == null) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final expiry = _expiry;
    final items = askodoxPosList(expiry?['items']);
    final value = _value;
    final expired = items.where((i) => i['expired'] == true).length;
    return AskodoxStepScaffold(
      key: const Key('askodoxStockSteps'),
      title: askodoxWords(te, 'ఎక్స్‌పైరీ & స్టాక్', 'Expiry & stock'),
      body: _error != null && expiry == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : expiry == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (value != null)
                      AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(value['total_value_paise'])),
                          label: askodoxWords(te, 'స్టాక్ విలువ', 'Stock value'), size: 40)
                    else
                      AskodoxStepBigNumber('${items.length}', label: askodoxWords(te, '60 రోజుల్లో ఎక్స్‌పైర్', 'Expiring within 60 days'), size: 40),
                    if (value != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                            [
                              askodoxWords(te, 'బిల్లుల్లో రాసిన కొన్న ధర సగటు (GST లేకుండా)', 'Average recorded purchase cost, before GST'),
                              if (askodoxPosInt(value['items_without_cost']) > 0)
                                te
                                    ? '${value['items_without_cost']} సరుకులకు కొన్న ధర తెలియదు — విలువలో లేవు'
                                    : askodoxFill('{0} items have no recorded cost — not in the value', [value['items_without_cost']]),
                            ].join(' · '),
                            key: const Key('askodoxStockStepsMethod'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                      ),
                    if (value != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                            te
                                ? '60 రోజుల్లో ఎక్స్‌పైర్: ${items.length}${expired > 0 ? ' · అయిపోయినవి: $expired' : ''}'
                                : askodoxFill('Expiring within 60 days: {0}{1}', [items.length, expired > 0 ? askodoxFill(' · expired: {0}', [expired]) : '']),
                            key: const Key('askodoxStockStepsCount'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: expired > 0 ? askodoxStepBad : askodoxStepMuted, fontWeight: FontWeight.w700)),
                      ),
                    const SizedBox(height: 10),
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఎక్స్‌పైర్ అయ్యేవి ఏమీ లేవు ✓', 'Nothing is about to expire ✓'),
                            key: const Key('askodoxStockStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (final i in items)
                      AskodoxStepPersonRow(
                        key: Key('askodoxStockStepsRow-${i['batch_no']}'),
                        name: '${i['name']}',
                        sub: [
                          '${i['expiry_date']}',
                          if ('${i['batch_no'] ?? ''}'.isNotEmpty) '${te ? 'బ్యాచ్' : askodoxWordsFor('batch')} ${i['batch_no']}',
                          if (i['expired'] == true) askodoxWords(te, 'అమ్మకానికి రాదు', 'cannot be sold'),
                        ].join(' · '),
                        amount: askodoxQty(askodoxPosInt(i['qty_milli']), '${i['unit']}'),
                        amountColor: i['expired'] == true ? askodoxStepBad : askodoxStepWarn,
                        action: i['expired'] == true ? Icon(Icons.dangerous_outlined, color: askodoxStepBad, size: 20) : null,
                        onTap: () {},
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxStockStepsSerial'),
        label: askodoxWords(te, 'సీరియల్ / IMEI వెతుకు', 'Find serial / IMEI'),
        icon: Icons.manage_search,
        onPressed: () => askodoxSerialLookup(context, ref, widget.businessId),
      ),
    );
  }
}

// ============================================================================ cashbook
class AskodoxCashbookStepsScreen extends ConsumerStatefulWidget {
  const AskodoxCashbookStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCashbookStepsScreen> createState() => _CashbookState();
}

class _CashbookState extends ConsumerState<AskodoxCashbookStepsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  String get _ym => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).cashbook(widget.businessId, month: _ym);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn) && _data == null) setState(() => _error = e);
    }
  }

  void _shift(int by) {
    setState(() {
      _month = DateTime(_month.year, _month.month + by);
      _data = _error = null;
    });
    unawaited(_load());
  }

  Future<void> _add(String kind) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AskodoxCashEntrySheet(businessId: widget.businessId, kind: kind),
    );
    if (saved == true) await _load();
  }

  Future<void> _pickKind() async {
    final te = _te;
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FilledButton(
              key: const Key('askodoxCashbookStepsIn'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(58)),
              onPressed: () => Navigator.pop(ctx, 'income'),
              child: Text(askodoxWords(te, '+ ఆదాయం', '+ Money in'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('askodoxCashbookStepsOut'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepBad, foregroundColor: AskodoxLook.inkOn(askodoxStepBad), minimumSize: const Size.fromHeight(58)),
              onPressed: () => Navigator.pop(ctx, 'expense'),
              child: Text(askodoxWords(te, '− ఖర్చు', '− Money out'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    );
    if (kind != null && mounted) await _add(kind);
  }

  Future<void> _remove(AskodoxJson e) async {
    final te = _te;
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      await repo.cashbookRemove(widget.businessId, '${e['id']}');
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(askodoxWords(te, 'తీసేశాం', 'Removed')),
        action: SnackBarAction(
          label: askodoxWords(te, 'వెనక్కి', 'Undo'),
          onPressed: () async {
            await repo.cashbookRemove(widget.businessId, '${e['id']}', undo: true);
            await _load();
          },
        ),
      ));
    } on AskodoxPosException catch (err) {
      if (mounted) askodoxPosSnack(context, err.message(te));
    }
  }

  Future<void> _open(AskodoxJson e) async {
    final te = _te;
    final income = e['kind'] == 'income';
    await _sheet(context, [
      Text('${income ? '+' : '−'}${askodoxStepRupees(askodoxPosInt(e['amount_paise']))}',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: income ? askodoxStepDone : askodoxStepBad)),
      Text('${'${e['note'] ?? ''}'.isNotEmpty ? '${e['note']} · ' : ''}${askodoxCashCategory('${e['category']}', te)} · ${e['local_date']}',
          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      if (e['auto'] == true)
        Text(askodoxWords(te, 'ఇది బిల్లుల నుంచి ఆటోగా వచ్చింది.', 'This comes from your bills automatically.'))
      else
        Builder(
          builder: (ctx) => OutlinedButton.icon(
            key: Key('askodoxCashbookStepsRemove-${e['id']}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(_remove(e));
            },
            icon: const Icon(Icons.delete_outline),
            label: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    final entries = askodoxPosList(d?['entries']);
    const monthsTe = ['జనవరి', 'ఫిబ్రవరి', 'మార్చి', 'ఏప్రిల్', 'మే', 'జూన్', 'జూలై', 'ఆగస్టు', 'సెప్టెంబర్', 'అక్టోబర్', 'నవంబర్', 'డిసెంబర్'];
    const monthsEn = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final monthName = '${(te ? monthsTe : askodoxInWords(monthsEn))[_month.month - 1]} ${_month.year}';
    return AskodoxStepScaffold(
      key: const Key('askodoxCashbookSteps'),
      title: askodoxWords(te, 'క్యాష్‌బుక్', 'Cashbook'),
      sub: monthName,
      more: [
        AskodoxStepMore('askodoxCashbookStepsPrev', askodoxWords(te, 'ముందు నెల', 'Previous month'), Icons.chevron_left, () => _shift(-1)),
        AskodoxStepMore('askodoxCashbookStepsNext', askodoxWords(te, 'తర్వాత నెల', 'Next month'), Icons.chevron_right, () => _shift(1)),
      ],
      body: _error != null && d == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : d == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(d['balance_paise'])),
                        label: askodoxWords(te, 'ఈ నెల మిగిలింది', 'Left this month'), size: 40),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          '${askodoxWords(te, 'ఆదాయం', 'Income')} ${askodoxStepRupees(askodoxPosInt(d['income_paise']))} · ${askodoxWords(te, 'ఖర్చు', 'Spent')} ${askodoxStepRupees(askodoxPosInt(d['expense_paise']))}',
                          key: const Key('askodoxCashbookStepsSplit'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 10),
                    if (entries.isEmpty)
                      AskodoxStepEmpty(title: askodoxWords(te, 'ఈ నెల ఇంకా ఏమీ లేదు', 'Nothing this month yet'), titleKey: const Key('askodoxCashbookStepsNone'), why: askodoxWords(te, 'బిల్లులు, ఖర్చులు ఇక్కడ వాటంతట అవే పడతాయి. బయటి ఖర్చు ఉంటే కింద "ఎంట్రీ రాయి" నొక్కండి.', 'Bills and costs land here by themselves. For an outside cost tap "Write an entry" below.')),
                    for (final e in entries)
                      AskodoxStepPersonRow(
                        key: Key('askodoxCashbookStepsRow-${e['id']}'),
                        name: e['auto'] == true
                            ? (askodoxWords(te, 'బిల్లుల అమ్మకం', 'Bill sales'))
                            : ('${e['note'] ?? ''}'.isNotEmpty ? '${e['note']}' : askodoxCashCategory('${e['category']}', te)),
                        sub: '${e['local_date']} · ${askodoxCashCategory('${e['category']}', te)}',
                        amount: '${e['kind'] == 'income' ? '+' : '−'}${askodoxStepRupees(askodoxPosInt(e['amount_paise']))}',
                        amountColor: e['kind'] == 'income' ? askodoxStepDone : askodoxStepBad,
                        onTap: () => _open(e),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxCashbookStepsAdd'),
        label: askodoxWords(te, 'ఎంట్రీ రాయి', 'Write an entry'),
        icon: Icons.edit_note,
        onPressed: _pickKind,
      ),
    );
  }
}

// ============================================================================ reports
class AskodoxReportsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxReportsStepsScreen({super.key, required this.businessId, this.date = ''});
  final String businessId;

  /// `/biz/:id/reports/day?date=YYYY-MM-DD`: that one day (a night report or a day close opens it).
  final String date;

  @override
  ConsumerState<AskodoxReportsStepsScreen> createState() => _ReportsState();
}

class _ReportsState extends ConsumerState<AskodoxReportsStepsScreen> {
  String _period = 'today'; // today / yesterday / 7 / 30 / day (one given date)
  AskodoxJson? _data;
  bool _old = false;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  bool get _range => _period == '7' || _period == '30';

  @override
  void initState() {
    super.initState();
    if (widget.date.isNotEmpty) _period = 'day';
    unawaited(_load());
  }

  String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    final turn = _latest.next();
    try {
      final day = _period == 'day'
          ? widget.date
          : _ymd(_period == 'yesterday' ? DateTime.now().subtract(const Duration(days: 1)) : DateTime.now());
      final days = _range ? int.parse(_period) : 0;
      await askodoxSeenBefore<AskodoxJson>(repo, widget.businessId, 'report ${days > 0 ? '$days days' : day}',
          () => days > 0 ? repo.reportRange(widget.businessId, days: days) : repo.reportDay(widget.businessId, date: day),
          empty: _data == null, show: (d, {required old}) {
        if (!mounted || !_latest.isNow(turn)) return;
        setState(() {
          _data = d;
          _old = old;
          _error = null;
        });
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn) && _data == null) setState(() => _error = e);
    }
  }

  String _label(String p, bool te) => switch (p) {
        'day' => widget.date,
        'yesterday' => askodoxWords(te, 'నిన్న', 'Yesterday'),
        '7' => askodoxWords(te, '7 రోజులు', '7 days'),
        '30' => askodoxWords(te, '30 రోజులు', '30 days'),
        _ => askodoxWords(te, 'ఈ రోజు', 'Today'),
      };

  Future<void> _choose() async {
    final te = _te;
    final p = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final k in const ['today', 'yesterday', '7', '30'])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  key: Key('askodoxReportsStepsPeriod-$k'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, k),
                  child: Text(_label(k, te), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
          ]),
        ),
      ),
    );
    if (p == null || !mounted || p == _period) return;
    setState(() {
      _period = p;
      _data = _error = null;
    });
    unawaited(_load());
  }

  Future<void> _listen(AskodoxJson r) async {
    final te = _te;
    final text = '${te ? r['say_te'] : askodoxInWords(r['say_en'])}';
    if (text.isEmpty || text == 'null') return;
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, te ? 'te' : 'en');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final r = _data;
    final sales = askodoxPosMap(r?['sales']);
    final total = _range ? askodoxPosInt(r?['total_paise']) : askodoxPosInt(sales['paise']);
    final bills = _range ? askodoxPosInt(r?['bills']) : askodoxPosInt(sales['bills']);
    final problems = _range ? <AskodoxJson>[] : askodoxPosList(r?['problems']);
    final tops = _range ? askodoxPosList(r?['items_top']) : <AskodoxJson>[];
    return AskodoxStepScaffold(
      key: const Key('askodoxReportsSteps'),
      title: askodoxWords(te, 'రిపోర్ట్స్', 'Reports'),
      sub: _label(_period, te),
      more: [
        if (r != null && !_range)
          AskodoxStepMore('askodoxReportsStepsListen', askodoxWords(te, 'వినండి', 'Listen'), Icons.volume_up_rounded, () => unawaited(_listen(r))),
        AskodoxStepMore('askodoxReportsStepsNight', askodoxWords(te, 'రాత్రి రిపోర్ట్', 'Night report'), Icons.nightlight_round,
            () => context.push('/biz/${widget.businessId}/reports/settings')),
      ],
      body: AskodoxSeenBefore(old: _old, child: _error != null && r == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : r == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(total),
                        label: te ? 'అమ్మకం · ${askodoxHowMany(bills, 'బిల్లు', 'బిల్లులు')}' : askodoxFill('Sales · {0} bills', [bills]), size: 40),
                    const SizedBox(height: 10),
                    if (_range) AskodoxReportRangeLine(r: r, te: te) else AskodoxReportFace(r: r, te: te, onListen: () => unawaited(_listen(r))),
                    const SizedBox(height: 10),
                    if (!_range && problems.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'సమస్యలు లేవు ✓', 'No problems ✓'),
                            key: const Key('askodoxReportsStepsNone'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                      ),
                    for (final p in problems) AskodoxReportProblem(businessId: widget.businessId, p: p, te: te),
                    if (_range && tops.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఈ కాలంలో అమ్మకాలు లేవు.', 'No sales in this period.'),
                            key: const Key('askodoxReportsStepsNoTop'), textAlign: TextAlign.center),
                      ),
                    for (final it in tops)
                      AskodoxStepPersonRow(
                        key: Key('askodoxReportsStepsTop-${it['name']}'),
                        name: '${it['name']}',
                        sub: askodoxWords(te, 'ఎక్కువ అమ్మినవి', 'Top seller'),
                        amount: askodoxStepRupees(askodoxPosInt(it['paise'])),
                        amountColor: askodoxStepDone,
                        onTap: () {},
                      ),
                    AskodoxReportParts(parts: _range ? askodoxReportRangeParts(r, te) : askodoxReportDayParts(r, te), te: te),
                  ]),
                )),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxReportsStepsChange'),
        label: askodoxWords(te, 'రోజు మార్చు', 'Change day'),
        icon: Icons.calendar_today,
        onPressed: _choose,
      ),
    );
  }
}
