import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_bills_screens.dart' show askodoxBillModeLabel, askodoxBillSettleWays;
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_purchase_screens.dart' show AskodoxPosPurchaseOrderScreen, askodoxCreatePurchaseOrder;
import '../domain/step_logic.dart';
import 'report_details.dart' show AskodoxReportBars, AskodoxReportDays;
import 'step_kit.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, batch 5): GST summary `/pos/:id/gst`, Purchase orders `/pos/:id/purchase-orders`,
/// Bill history `/biz/:id/money/history` + `/bills/:id`, Sales `/desk/:id/sales`. One number on top, one list in the
/// middle, ONE big button at the bottom; the rest in the header ⋮. Stage 2 of tester advice 25 (2026-12-11) removed the
/// old purchase orders, bill history and sales pages once their missing parts moved in (sales: returns, day by day,
/// latest bills, the note); GST keeps `?full=1` until its group (5a).

/// A bottom sheet of big choices; returns the picked key.
Future<String?> _pick(BuildContext context, String prefix, List<(String, String)> choices) => showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (k, label) in choices)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  key: Key('$prefix-$k'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, k),
                  child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
          ]),
        ),
      ),
    );

// ============================================================================ GST summary
class AskodoxGstStepsScreen extends ConsumerStatefulWidget {
  const AskodoxGstStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxGstStepsScreen> createState() => _GstState();
}

class _GstState extends ConsumerState<AskodoxGstStepsScreen> {
  late String _month = _ym(DateTime.now());
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  static String _ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    final y = int.parse(_month.substring(0, 4));
    final m = int.parse(_month.substring(5));
    final last = DateTime(y, m + 1, 0).day;
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).gstReport(widget.businessId, '$_month-01', '$_month-${last.toString().padLeft(2, '0')}');
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn) && _data == null) setState(() => _error = e);
    }
  }

  int _tax(AskodoxJson r) =>
      askodoxPosInt(r['cgst_paise']) + askodoxPosInt(r['sgst_paise']) + askodoxPosInt(r['igst_paise']) + askodoxPosInt(r['cess_paise']);

  /// One row's tax split (CGST / SGST-UTGST / IGST / Cess), as the old GST page showed it under every row.
  Future<void> _split(String label, AskodoxJson r) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Padding(
            key: const Key('askodoxGstStepsSplitSheet'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(label, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 8),
              for (final (k, name) in const [
                ('taxable_paise', 'Taxable'),
                ('cgst_paise', 'CGST'),
                ('sgst_paise', 'SGST / UTGST'),
                ('igst_paise', 'IGST'),
                ('cess_paise', 'Cess'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700))),
                    Text(askodoxStepRupees(askodoxPosInt(r[k])), style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                ),
            ]),
          ),
        ),
      );

  Widget _taxRow(String key, String name, String sub, AskodoxJson r) => AskodoxStepPersonRow(
        key: Key(key),
        name: name,
        sub: sub,
        amount: askodoxStepRupees(_tax(r)),
        amountColor: askodoxStepInk,
        onTap: () => unawaited(_split(name, r)),
      );

  Widget _head(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
      );

  Future<void> _change() async {
    final now = DateTime.now();
    final months = [for (var i = 0; i < 6; i++) _ym(DateTime(now.year, now.month - i))];
    final p = await _pick(context, 'askodoxGstStepsMonth', [for (final m in months) (m, m)]);
    if (p == null || !mounted || p == _month) return;
    setState(() {
      _month = p;
      _data = _error = null;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final r = _data;
    final rows = askodoxPosList(r?['by_rate']);
    final tax = rows.fold<int>(0, (s, x) => s + _tax(x));
    final taxable = rows.fold<int>(0, (s, x) => s + askodoxPosInt(x['taxable_paise']));
    return AskodoxStepScaffold(
      key: const Key('askodoxGstSteps'),
      title: askodoxWords(te, 'GST సారాంశం', 'GST summary'),
      sub: _month,
      more: const [],
      body: _error != null && r == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : r == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(tax), label: askodoxWords(te, 'ఈ నెల GST', 'GST this month'), size: 40),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('${askodoxWords(te, 'పన్ను పడే విలువ', 'Taxable value')} ${askodoxStepRupees(taxable)}',
                          key: const Key('askodoxGstStepsTaxable'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 10),
                    if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఈ నెల బిల్లులు లేవు.', 'No bills this month.'),
                            key: const Key('askodoxGstStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (var i = 0; i < rows.length; i++)
                      _taxRow('askodoxGstStepsRow-$i', '${askodoxRate(askodoxPosInt(rows[i]['rate_bp']))} · ${rows[i]['category']}',
                          '${askodoxWords(te, 'విలువ', 'Taxable')} ${askodoxStepRupees(askodoxPosInt(rows[i]['taxable_paise']))}', rows[i]),
                    // B2B (customers with a GSTIN) vs B2C, then the HSN table -- the parts of the old GST page.
                    if (rows.isNotEmpty) ...[
                      _head(askodoxWords(te, 'B2B / B2C (GSTIN ఉన్నవాళ్ళు / లేనివాళ్ళు)', 'B2B / B2C (with / without a GSTIN)')),
                      for (final (k, name) in const [('b2b', 'B2B'), ('b2c', 'B2C')])
                        _taxRow('askodoxGstStepsKind-$k', name,
                            '${askodoxWords(te, 'విలువ', 'Taxable')} ${askodoxStepRupees(askodoxPosInt(askodoxPosMap(r[k])['taxable_paise']))}',
                            askodoxPosMap(r[k])),
                    ],
                    if (askodoxPosList(r['hsn']).isNotEmpty) ...[
                      _head('HSN / SAC'),
                      for (final (i, h) in askodoxPosList(r['hsn']).indexed)
                        _taxRow('askodoxGstStepsHsn-$i', '${h['hsn_sac']}',
                            '${askodoxQty(askodoxPosInt(h['qty_milli']), '${h['unit']}')} · ${askodoxWords(te, 'విలువ', 'Taxable')} ${askodoxStepRupees(askodoxPosInt(h['taxable_paise']))}',
                            h),
                    ],
                    if (askodoxPosInt(r['cancelled_count']) > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text('${askodoxWords(te, 'రద్దైన బిల్లులు', 'Cancelled bills')}: ${r['cancelled_count']}',
                            key: const Key('askodoxGstStepsCancelled'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    if ('${r['disclaimer'] ?? ''}'.isNotEmpty && '${r['disclaimer']}' != 'null')
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text('${(te ? r['disclaimer_te'] : null) ?? r['disclaimer']}',
                            key: const Key('askodoxGstStepsDisclaimer'), style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxGstStepsChange'),
        label: askodoxWords(te, 'నెల మార్చు', 'Change month'),
        icon: Icons.calendar_month,
        onPressed: _change,
      ),
    );
  }
}

// ============================================================================ purchase orders
class AskodoxPurchaseOrdersStepsScreen extends ConsumerStatefulWidget {
  const AskodoxPurchaseOrdersStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPurchaseOrdersStepsScreen> createState() => _PoState();
}

class _PoState extends ConsumerState<AskodoxPurchaseOrdersStepsScreen> {
  List<AskodoxJson>? _list;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await ref.read(askodoxPosRepositoryProvider).purchaseOrders(widget.businessId);
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _list == null) setState(() => _error = e);
    }
  }

  bool _open(AskodoxJson o) => !const {'received', 'closed', 'cancelled', 'completed'}.contains('${o['status']}');

  String _status(String s, bool te) => switch (s) {
        'draft' => askodoxWords(te, 'డ్రాఫ్ట్', 'Draft'),
        'sent' => askodoxWords(te, 'పంపాం', 'Sent'),
        'partial' => askodoxWords(te, 'కొంత వచ్చింది', 'Part received'),
        'received' => askodoxWords(te, 'వచ్చింది', 'Received'),
        'closed' => askodoxWords(te, 'ముగిసింది', 'Closed'),
        'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
        _ => s,
      };

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    final open = list?.where(_open).length ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxPurchaseOrdersSteps'),
      title: askodoxWords(te, 'కొనుగోలు ఆర్డర్లు', 'Purchase orders'),
      more: const [],
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber('$open', label: askodoxWords(te, 'సరుకు రావాల్సిన ఆర్డర్లు', 'Orders waiting for goods'), size: 44),
                    const SizedBox(height: 10),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఆర్డర్లు లేవు.', 'No orders yet.'), key: const Key('askodoxPurchaseOrdersStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (final o in list)
                      AskodoxStepPersonRow(
                        key: Key('askodoxPurchaseOrdersStepsRow-${o['id']}'),
                        name: '${o['supplier_name']}',
                        sub: '${o['number']}${o['expected_date'] == null ? '' : ' · ${o['expected_date']}'}',
                        amount: _status('${o['status']}', te),
                        amountColor: _open(o) ? askodoxStepWarn : askodoxStepDone,
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => AskodoxPosPurchaseOrderScreen(businessId: widget.businessId, poId: '${o['id']}')));
                          if (mounted) await _load();
                        },
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxPurchaseOrdersStepsNew'),
        label: askodoxWords(te, 'కొత్త ఆర్డర్', 'New order'),
        icon: Icons.add_shopping_cart,
        onPressed: () async {
          if (await askodoxCreatePurchaseOrder(context, ref, widget.businessId) && mounted) await _load();
        },
      ),
    );
  }
}

// ============================================================================ bill history
/// Bill history (`/biz/:id/money/history` and `/bills/:id`, stage 2 of tester advice 25: the old history pages are
/// gone). Top = the total of what is shown + the totals by way of paying; step 1 chips all / cash / online / baaki /
/// cancelled ("baaki" asks the server for every unpaid bill, any date); a row opens the one-bill page, which does
/// Paid, send / remind, print and return.
class AskodoxBillHistoryStepsScreen extends ConsumerStatefulWidget {
  const AskodoxBillHistoryStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBillHistoryStepsScreen> createState() => _BillHistoryState();
}

class _BillHistoryState extends ConsumerState<AskodoxBillHistoryStepsScreen> {
  String _range = 'today';
  String _kind = 'all';
  String _q = '';
  AskodoxJson? _data;
  Object? _error;
  Timer? _debounce;
  final _search = TextEditingController();

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  (String, String) _dates() {
    final now = DateTime.now();
    String d(DateTime x) => '${x.year}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
    return switch (_range) {
      'today' => (d(now), d(now)),
      'yesterday' => (d(now.subtract(const Duration(days: 1))), d(now.subtract(const Duration(days: 1)))),
      'week' => (d(now.subtract(const Duration(days: 6))), d(now)),
      _ => (d(DateTime(now.year, now.month)), d(now)),
    };
  }

  final _latest = AskodoxLatest();
  String _shownFor = ''; // the words the bills on the screen were asked with

  /// One answer holds 300 bills at most. The sum over them was shown as if it were the whole month (audit 2026-12-28): now the
  /// page says "the last 300" and a tap adds the ones before, bills and sums alike.
  int _pages = 1;
  bool _asking = false;

  Future<AskodoxJson> _before(AskodoxJson d, {required String from, required String to, required bool due, required String q}) async {
    final bills = askodoxPosList(d['bills']);
    final o = await ref.read(askodoxPosRepositoryProvider)
        .olderBills(widget.businessId, skip: bills.length, before: bills.isEmpty ? '' : '${bills.last['id']}', from: from, to: to, due: due, q: q, sums: true);
    if (o['before'] == null && o['skipped'] == null) return {...d, 'more': false}; // an older server gave the first ones again
    final ids = {for (final b in bills) b['id']};
    final (sums, more) = (askodoxPosMap(d['totals']), askodoxPosMap(o['totals']));
    return {
      if (d['sums'] != null) 'sums': d['sums'],
      ...o,
      'bills': [...bills, for (final b in askodoxPosList(o['bills'])) if (!ids.contains(b['id'])) b],
      'totals': {for (final k in {...sums.keys, ...more.keys}) k: askodoxPosInt(sums[k]) + askodoxPosInt(more[k])},
    };
  }

  Future<void> _older() async {
    if (_asking) return;
    setState(() => _asking = true);
    await _load(pages: _pages + 1, all: false);
    if (mounted) setState(() => _asking = false);
  }

  /// [pages] of 300 bills; [all] false = only the last one is new, the ones on the screen stay.
  Future<void> _load({int pages = 1, bool all = true}) async {
    final turn = _latest.next();
    final q = _q;
    final due = _kind == 'due';
    final (from, to) = due ? ('', '') : _dates();
    try {
      var d = all || _data == null
          ? await ref.read(askodoxPosRepositoryProvider).billHistory(widget.businessId, from: from, to: to, due: due, q: q, sums: true)
          : _data!;
      for (var page = all ? 1 : pages - 1; page < pages && d['more'] == true && _latest.isNow(turn); page++) {
        d = await _before(d, from: from, to: to, due: due, q: q);
      }
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _pages = pages;
        _shownFor = q;
        _error = null;
      });
    } catch (e) {
      if (!mounted || !_latest.isNow(turn)) return;
      // Bills found for other words never stand under these.
      if (_data == null || _shownFor != q) {
        setState(() {
          _data = null;
          _error = e;
        });
      } else if (!all) {
        askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
      }
    }
  }

  String _label(String k, bool te) => switch (k) {
        'yesterday' => askodoxWords(te, 'నిన్న', 'Yesterday'),
        'week' => askodoxWords(te, '7 రోజులు', '7 days'),
        'month' => askodoxWords(te, 'ఈ నెల', 'This month'),
        _ => askodoxWords(te, 'ఈ రోజు', 'Today'),
      };

  String _kindLabel(String k, bool te) => switch (k) {
        'cash' => askodoxWords(te, 'క్యాష్', 'Cash'),
        'online' => askodoxWords(te, 'ఆన్‌లైన్', 'Online'),
        'due' => askodoxWords(te, 'బాకీ', 'Baaki'),
        'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
        _ => askodoxWords(te, 'అన్నీ', 'All'),
      };

  Future<void> _change() async {
    final te = _te;
    final p = await _pick(context, 'askodoxBillHistoryStepsRange', [for (final k in const ['today', 'yesterday', 'week', 'month']) (k, _label(k, te))]);
    if (p == null || !mounted || p == _range) return;
    setState(() {
      _range = p;
      if (_kind == 'due') _kind = 'all';
      _data = _error = null;
    });
    unawaited(_load());
  }

  void _pickKind(String k) {
    if (k == _kind) return;
    final reload = k == 'due' || _kind == 'due';
    setState(() {
      _kind = k;
      if (reload) _data = _error = null;
    });
    if (reload) unawaited(_load());
  }

  bool _shows(AskodoxJson b) {
    final modes = (b['modes'] as List? ?? const []).map((m) => '$m').toList();
    return switch (_kind) {
      'cash' => b['status'] != 'cancelled' && modes.contains('cash'),
      'online' => b['status'] != 'cancelled' && modes.any((m) => m != 'cash'),
      'due' => askodoxPosInt(b['due_paise']) > 0,
      'cancelled' => b['status'] == 'cancelled',
      _ => true,
    };
  }

  String _clock(Object? iso) {
    final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (t == null) return '';
    return ' ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  String _sub(AskodoxJson b, bool te) {
    final issued = b['status'] != 'cancelled';
    return [
      '${b['number']} · ${b['local_date']}${_clock(b['issued_at'])}',
      if (!issued) te ? 'రద్దు' : 'cancelled',
      if (issued && askodoxPosInt(b['due_paise']) > 0) '${te ? 'బాకీ' : askodoxWordsFor('due')} ${askodoxStepRupees(askodoxPosInt(b['due_paise']))}',
      if (issued && b['customer_says_paid'] == true && askodoxPosInt(b['due_paise']) > 0) askodoxWords(te, 'కట్టాను అన్నారు', 'customer says paid'),
      if (issued && askodoxPosInt(b['returned_paise']) > 0)
        askodoxWords(te, 'వెనక్కి వచ్చింది ${askodoxStepRupees(askodoxPosInt(b['returned_paise']))}', 'returned ${askodoxStepRupees(askodoxPosInt(b['returned_paise']))}'),
      if (issued && b['printed'] == false) askodoxWords(te, '🖨 ప్రింట్ కాలేదు', '🖨 not printed'),
      if (b['seen'] == true) te ? 'చూశారు' : 'seen',
    ].join(' · ');
  }

  /// One line of totals by way of paying (only the ways used) + baaki; the server adds them up for the days shown.
  Widget _totals(AskodoxJson totals, bool te) {
    final parts = [
      for (final m in askodoxBillSettleWays)
        if (askodoxPosInt(totals[m]) > 0) '${te ? askodoxBillModeLabel(m).$2 : askodoxWordsFor(askodoxBillModeLabel(m).$1)} ${askodoxStepRupees(askodoxPosInt(totals[m]))}',
      if (askodoxPosInt(totals['due']) > 0) '${askodoxWords(te, 'బాకీ', 'Baaki')} ${askodoxStepRupees(askodoxPosInt(totals['due']))}',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(parts.join(' · '),
          key: const Key('askodoxBillHistoryStepsTotals'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
    );
  }

  Future<void> _open(AskodoxJson b) async {
    await context.push('/pos/${widget.businessId}/invoice/${b['id']}');
    if (mounted) unawaited(_load(pages: _pages));
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    final more = d?['more'] == true;
    final bills = askodoxPosList(d?['bills']).where(_shows).toList();
    // The sums of all the bills that fit come from the server; without them (an older server, a word looked for in all the years)
    // the ones on the page are added up and the page says "the last 300".
    final sums = askodoxPosMap(d?['sums']);
    final whole = askodoxPosMap(askodoxPosMap(sums['kinds'])[_kind]);
    final count = whole.isEmpty ? bills.length : askodoxPosInt(whole['count']);
    final last = more && whole.isEmpty;
    final total = whole.isNotEmpty ? askodoxPosInt(whole['total_paise']) : switch (_kind) {
      'due' => bills.fold<int>(0, (s, b) => s + askodoxPosInt(b['due_paise'])),
      'cancelled' => bills.fold<int>(0, (s, b) => s + askodoxPosInt(b['total_paise'])),
      _ => bills.where((b) => b['status'] != 'cancelled').fold<int>(0, (s, b) => s + askodoxPosInt(b['total_paise'])),
    };
    return AskodoxStepScaffold(
      key: const Key('askodoxBillHistorySteps'),
      title: askodoxWords(te, 'బిల్లుల చరిత్ర', 'Bill history'),
      sub: _kind == 'due' ? (askodoxWords(te, 'బాకీ బిల్లులు, అన్ని రోజులు', 'Baaki bills, all days')) : _label(_range, te),
      body: _error != null && d == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
              AskodoxStepBigNumber(d == null ? '…' : askodoxStepRupees(total),
                  label: _kind == 'due'
                      ? (te
                          ? '${last ? 'చివరి ' : ''}$count బిల్లుల బాకీ'
                          : last
                              ? askodoxFill('due on the last {0} bills', [count])
                              : askodoxFill('due on {0} bills', [count]))
                      : (te
                          ? '${last ? 'చివరి ' : ''}${askodoxHowMany(count, 'బిల్లు', 'బిల్లులు')}'
                          : last
                              ? askodoxFill('the last {0} bills', [count])
                              : askodoxFill('{0} bills', [count])),
                  color: _kind == 'due' && total > 0 ? askodoxStepWarn : askodoxStepInk,
                  size: 40),
              if (d != null && _kind != 'due') _totals(askodoxPosMap(sums['totals'] ?? d['totals']), te),
              const SizedBox(height: 10),
              Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
                for (final k in const ['all', 'cash', 'online', 'due', 'cancelled'])
                  ChoiceChip(
                    key: Key('askodoxBillHistoryStepsKind-$k'),
                    label: Text(_kindLabel(k, te)),
                    selected: _kind == k,
                    onSelected: (_) => _pickKind(k),
                  ),
              ]),
              const SizedBox(height: 8),
              AskodoxStepSearch(
                controller: _search,
                hint: askodoxWords(te, 'బిల్ నంబర్ / పేరు / ఫోన్ నంబర్', 'Bill number / name / phone number'),
                fieldKey: const Key('askodoxBillHistoryStepsSearch'),
                onChanged: (v) {
                  _q = v.trim();
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 400), _load);
                },
              ),
              if (d == null) const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading()),
              if (d != null && bills.isEmpty)
                AskodoxStepEmpty(
                  titleKey: const Key('askodoxBillHistoryStepsNone'),
                  icon: Icons.receipt_long_rounded,
                  title: askodoxWords(te, 'బిల్లులు లేవు.', 'No bills.'),
                  why: more
                      ? askodoxWords(te, 'పైన చూపిన బిల్లుల్లో లేదు. కింద "ఇంకా పాత బిల్లులు" నొక్కండి.', 'Not among the bills shown. Tap "Older bills" below.')
                      : _q.isNotEmpty
                      ? askodoxWords(te, 'ఈ మాటతో బిల్లు దొరకలేదు. పేరు, ఫోన్ నంబర్ లేదా బిల్ నంబర్‌తో వెతకండి.', 'Nothing fits these words. Try the name, the phone number or the bill number.')
                      : _kind == 'due'
                          ? askodoxWords(te, 'ఎవరూ బాకీ లేరు. బాకీ పెట్టిన బిల్లులు ఇక్కడ కనపడతాయి.', 'Nobody owes you. Bills left as due show here.')
                          : _kind != 'all'
                              ? askodoxWords(te, 'ఈ రకం బిల్లులు ఈ రోజుల్లో లేవు. పైన "అన్నీ" నొక్కండి.', 'None of this kind in these days. Tap "All" above.')
                              : askodoxWords(te, 'ఈ రోజుల్లో బిల్లు వేయలేదు. వేరే రోజులు చూడండి.', 'No bill was made in these days. Look at other days.'),
                ),
              for (final b in bills)
                AskodoxStepPersonRow(
                  key: Key('askodoxBillHistoryStepsRow-${b['id']}'),
                  name: '${'${b['customer_name'] ?? ''}'.isEmpty ? (askodoxWords(te, 'కస్టమర్', 'Walk-in')) : b['customer_name']}',
                  sub: _sub(b, te),
                  amount: askodoxStepRupees(askodoxPosInt(b['total_paise'])),
                  amountColor: b['status'] == 'cancelled' ? askodoxStepMuted : (askodoxPosInt(b['due_paise']) > 0 ? askodoxStepWarn : askodoxStepInk),
                  onTap: () => _open(b),
                ),
              if (more)
                AskodoxStepOlder(
                    key: const Key('askodoxBillHistoryStepsOlder'),
                    label: askodoxWords(te, 'ఇంకా పాత బిల్లులు', 'Older bills'),
                    busy: _asking,
                    onTap: _older),
            ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxBillHistoryStepsChange'),
        label: askodoxWords(te, 'రోజు మార్చు', 'Change day'),
        icon: Icons.calendar_today,
        onPressed: _change,
      ),
    );
  }
}

// ============================================================================ sales (front desk)
class AskodoxSalesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxSalesStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxSalesStepsScreen> createState() => _SalesState();
}

class _SalesState extends ConsumerState<AskodoxSalesStepsScreen> {
  String _period = 'day';
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).shopSales(widget.businessId, period: _period);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn) && _data == null) setState(() => _error = e);
    }
  }

  String _label(String k, bool te) => switch (k) {
        'week' => askodoxWords(te, 'ఈ వారం', 'This week'),
        'month' => askodoxWords(te, 'ఈ నెల', 'This month'),
        _ => askodoxWords(te, 'ఈరోజు', 'Today'),
      };

  String _method(String m, bool te) => switch (m) {
        'cash' => askodoxWords(te, 'క్యాష్', 'Cash'),
        'upi' => 'UPI',
        'card' => askodoxWords(te, 'కార్డ్', 'Card'),
        'bank_transfer' => askodoxWords(te, 'బ్యాంక్', 'Bank'),
        'advance' => askodoxWords(te, 'అడ్వాన్స్', 'Advance'),
        _ => m,
      };

  Future<void> _change() async {
    final te = _te;
    final p = await _pick(context, 'askodoxSalesStepsPeriod', [for (final k in const ['day', 'week', 'month']) (k, _label(k, te))]);
    if (p == null || !mounted || p == _period) return;
    setState(() {
      _period = p;
      _data = _error = null;
    });
    unawaited(_load());
  }

  /// A latest bill: tap opens the bill itself (print / share / paid / return are there).
  Widget _billRow(AskodoxJson b, bool te) {
    final due = askodoxPosInt(b['balance_paise']);
    return AskodoxStepPersonRow(
      key: ValueKey('askodoxSalesStepsBill-${b['id']}'),
      name: '${b['number']}',
      sub: [
        if ('${b['customer'] ?? ''}'.isNotEmpty) '${b['customer']}',
        if (due > 0) '${askodoxWords(te, 'బాకీ', 'Due')} ${askodoxStepRupees(due)}',
      ].join(' · '),
      amount: askodoxStepRupees(askodoxPosInt(b['total_paise'])),
      amountColor: due > 0 ? askodoxStepBad : askodoxStepInk,
      onTap: () => context.push('/pos/${widget.businessId}/invoice/${b['id']}'),
    );
  }

  void _showBills(List<AskodoxJson> recent) {
    final te = _te;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            key: const Key('askodoxSalesStepsBillsSheet'),
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [for (final b in recent) _billRow(b, te)],
          ),
        ),
      ),
    );
  }

  void _showDays(List<AskodoxJson> days) {
    final te = _te;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            key: const Key('askodoxSalesStepsDaysSheet'),
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(askodoxWords(te, 'రోజు వారీ అమ్మకం', 'Sales day by day'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              AskodoxReportBars(rows: [
                for (final x in days)
                  (
                    '${x['date']}'.length > 5 ? '${x['date']}'.substring(5) : '${x['date']}',
                    askodoxPosInt(x['sales_paise']) < 0 ? 0 : askodoxPosInt(x['sales_paise']),
                    askodoxStepDone,
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    final pays = askodoxPosList(d?['payments']);
    final tops = askodoxPosList(d?['top_items']);
    final days = askodoxPosList(d?['days']);
    final recent = askodoxPosList(d?['recent']);
    return AskodoxStepScaffold(
      key: const Key('askodoxSalesSteps'),
      title: askodoxWords(te, 'అమ్మకాలు', 'Sales'),
      sub: _label(_period, te),
      more: const [],
      body: _error != null && d == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : d == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(d['net_paise'])), label: askodoxWords(te, 'అమ్మకం', 'Sales'), size: 40),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('${te ? askodoxHowMany(d['bills'], 'బిల్లు', 'బిల్లులు') : askodoxFill('{0} bills', [d['bills']])} · ${askodoxWords(te, 'బాకీ', 'Baaki')} ${askodoxStepRupees(askodoxPosInt(d['dues_paise']))}',
                          key: const Key('askodoxSalesStepsSplit'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
                    ),
                    if (askodoxPosInt(d['returns_paise']) > 0 || askodoxPosInt(d['cancelled']) > 0)
                      Text(
                        [
                          if (askodoxPosInt(d['returns_paise']) > 0)
                            '${askodoxWords(te, 'రిటర్న్', 'Returns')} ${askodoxStepRupees(askodoxPosInt(d['returns_paise']))}',
                          if (askodoxPosInt(d['cancelled']) > 0) '${askodoxWords(te, 'రద్దు', 'Cancelled')} ${d['cancelled']}',
                        ].join(' · '),
                        key: const Key('askodoxSalesStepsReturns'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w700),
                      ),
                    if ('${d['period'] ?? _period}' != 'day' && days.length > 1) ...[
                      const SizedBox(height: 10),
                      AskodoxReportDays(series: [
                        for (final x in days) {'date': x['date'], 'paise': askodoxPosInt(x['sales_paise']) < 0 ? 0 : askodoxPosInt(x['sales_paise'])}
                      ]),
                      AskodoxStepPersonRow(
                        key: const Key('askodoxSalesStepsDays'),
                        name: askodoxWords(te, 'రోజు వారీ', 'Day by day'),
                        sub: te ? askodoxHowMany(days.length, 'రోజు', 'రోజులు') : askodoxFill('{0} days', [days.length]),
                        amount: '',
                        onTap: () => _showDays(days),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (pays.isEmpty && tops.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా అమ్మకాలు లేవు.', 'No sales yet.'), key: const Key('askodoxSalesStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (final p in pays)
                      AskodoxStepPersonRow(
                        key: Key('askodoxSalesStepsPay-${p['method']}'),
                        name: _method('${p['method']}', te),
                        sub: askodoxWords(te, 'ఎలా చెల్లించారు', 'How it was paid'),
                        amount: askodoxStepRupees(askodoxPosInt(p['amount_paise'])),
                        amountColor: askodoxStepInk,
                        onTap: () {},
                      ),
                    for (final i in tops)
                      AskodoxStepPersonRow(
                        key: Key('askodoxSalesStepsTop-${i['name']}'),
                        name: '${i['name']}',
                        sub: askodoxWords(te, 'ఎక్కువ అమ్మినవి', 'Best seller'),
                        amount: askodoxStepRupees(askodoxPosInt(i['total_paise'])),
                        amountColor: askodoxStepDone,
                        onTap: () {},
                      ),
                    if (recent.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(askodoxWords(te, 'ఇటీవలి బిల్లులు', 'Latest bills'), style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
                      for (final b in recent.take(5)) _billRow(b, te),
                      if (recent.length > 5)
                        AskodoxStepPersonRow(
                          key: const Key('askodoxSalesStepsAllBills'),
                          name: te ? 'అన్ని బిల్లులు (${recent.length})' : askodoxFill('All bills ({0})', [recent.length]),
                          sub: '',
                          amount: '',
                          onTap: () => _showBills(recent),
                        ),
                    ],
                    if ('${d['note'] ?? ''}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                            te ? 'మీ బిల్లుల నుంచి మాత్రమే. UPI / కార్డ్ మొత్తాలు క్యాషియర్ నమోదు చేసినవి.' : '${d['note']}',
                            key: const Key('askodoxSalesStepsNote'),
                            style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxSalesStepsChange'),
        label: askodoxWords(te, 'కాలం మార్చు', 'Change period'),
        icon: Icons.calendar_today,
        onPressed: _change,
      ),
    );
  }
}
