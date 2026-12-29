import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_advance_screens.dart' show AskodoxPosCustomerAdvanceCard;
import '../../pos/presentation/pos_common.dart';
import '../domain/step_logic.dart';
import 'step_kit.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-11-24 (3-step design, batch 6): Customer account `/pos/:id/customers/:cid` and Supplier account
/// `/pos/:id/suppliers/:sid`. The account on one screen (balance on top, the month's lines, ONE big button); the
/// money job is 3 steps: how much -> how paid (+ a reference) -> done. The month starts with the opening line; the
/// supplier account lists the supplier's purchase bills, the customer account shares the month's statement (the old
/// pages were removed 2026-12-11, tester advice 25).
/// Money is only recorded (ASKODOX never holds it).

const _device = MethodChannel('com.askodox.app/device');

class AskodoxCustomerAccountStepsScreen extends StatelessWidget {
  const AskodoxCustomerAccountStepsScreen({super.key, required this.businessId, required this.customerId});
  final String businessId;
  final String customerId;

  @override
  Widget build(BuildContext context) => _AccountSteps(businessId: businessId, otherId: customerId, supplier: false);
}

class AskodoxSupplierAccountStepsScreen extends StatelessWidget {
  const AskodoxSupplierAccountStepsScreen({super.key, required this.businessId, required this.supplierId});
  final String businessId;
  final String supplierId;

  @override
  Widget build(BuildContext context) => _AccountSteps(businessId: businessId, otherId: supplierId, supplier: true);
}

class _AccountSteps extends ConsumerStatefulWidget {
  const _AccountSteps({required this.businessId, required this.otherId, required this.supplier});
  final String businessId;
  final String otherId;
  final bool supplier;

  @override
  ConsumerState<_AccountSteps> createState() => _AccountState();
}

class _AccountState extends ConsumerState<_AccountSteps> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  AskodoxJson? _data;
  Object? _error;
  int _step = 0; // 0 = the account, 1 = how much, 2 = how paid, 3 = done
  String _typed = '';
  String _method = 'cash';
  String _reference = '';
  List<AskodoxJson>? _bills; // the supplier's purchase bills (supplier account only)
  bool _busy = false;

  /// One payment is written once, also when the answer was lost and he taps again; another amount is another payment.
  final _once = AskodoxSaveOnce();

  bool get _te => askodoxPosTe(context);
  String get _ym => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  int get _closing => askodoxPosInt(_data?['closing_paise']);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final d = widget.supplier
          ? await _repo.supplierStatement(widget.businessId, widget.otherId, _ym)
          : await _repo.statement(widget.businessId, widget.otherId, _ym);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _error = null;
      });
      if (widget.supplier) {
        final bills = await _repo.purchases(widget.businessId, supplierId: widget.otherId);
        if (mounted) setState(() => _bills = bills);
      }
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

  String get _name => '${askodoxPosMap(_data?[widget.supplier ? 'supplier' : 'customer'])['name'] ?? ''}';

  Future<void> _save() async {
    final te = _te;
    final paise = askodoxKeypadPaise(_typed);
    if (paise <= 0) return;
    setState(() => _busy = true);
    try {
      final said = {'method': _method, 'amount_paise': paise, 'reference': _reference.trim()};
      await _once.save(said, (id) {
        final body = {...said, 'client_txn_id': id};
        return widget.supplier
            ? _repo.paySupplier(widget.businessId, widget.otherId, body)
            : _repo.collect(widget.businessId, widget.otherId, body);
      });
      await _load();
      if (mounted) setState(() => _step = 3);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    final id = widget.businessId;
    return [
      AskodoxStepMore('askodoxAccountStepsPrev', askodoxWords(te, 'ముందు నెల', 'Previous month'), Icons.chevron_left, () => _shift(-1)),
      AskodoxStepMore('askodoxAccountStepsNext', askodoxWords(te, 'తర్వాత నెల', 'Next month'), Icons.chevron_right, () => _shift(1)),
      if (!widget.supplier)
        AskodoxStepMore('askodoxAccountStepsCrm', askodoxWords(te, 'కస్టమర్ చరిత్ర (CRM)', 'Customer history (CRM)'), Icons.history,
            () => context.push('/pos/$id/crm/customer/${widget.otherId}')),
      if (!widget.supplier && _data != null)
        AskodoxStepMore('askodoxAccountStepsShare', askodoxWords(te, 'స్టేట్‌మెంట్ షేర్ చేయి', 'Share the statement'), Icons.share_outlined,
            () => unawaited(_share(_data!))),
    ];
  }

  /// The month's statement as text into the phone's share sheet (WhatsApp ...), as the old account page did.
  Future<void> _share(AskodoxJson st) async {
    final lines = <String>[
      '${askodoxPosMap(st['customer'])['name']} — ${st['month'] ?? _ym}',
      'Opening: ${askodoxStepRupees(askodoxPosInt(st['opening_paise']))}',
      for (final e in askodoxPosList(st['entries']))
        '${e['local_date']} ${e['kind'] ?? ''} ${e['note'] ?? ''}  '
            '${askodoxPosInt(e['debit_paise']) > 0 ? '+${askodoxStepRupees(askodoxPosInt(e['debit_paise']))}' : '-${askodoxStepRupees(askodoxPosInt(e['credit_paise']))}'}'
            '  = ${askodoxStepRupees(askodoxPosInt(e['balance_paise']))}',
      'Closing balance: ${askodoxStepRupees(askodoxPosInt(st['closing_paise']))}',
    ];
    try {
      await _device.invokeMethod<bool>('shareText', <String, Object?>{'text': lines.join('\n'), 'title': 'Statement'});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final sup = widget.supplier;
    final title = sup ? (askodoxWords(te, 'సప్లయర్ ఖాతా', 'Supplier account')) : (askodoxWords(te, 'కస్టమర్ ఖాతా', 'Customer account'));
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxAccountSteps1'),
          title: title,
          sub: _name,
          step: 1,
          question: sup ? (askodoxWords(te, 'ఎంత చెల్లించారు?', 'How much did you pay?')) : (askodoxWords(te, 'ఎంత వచ్చింది?', 'How much came?')),
          onBack: () => setState(() => _step = 0),
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            AskodoxStepAmountPad(
              value: _typed,
              quick: _closing > 0 ? [(askodoxWords(te, 'మొత్తం', 'All'), '${_closing ~/ 100}')] : const [],
              onChanged: (v) => setState(() => _typed = v),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxAccountStepsToMethod'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward_rounded,
            onPressed: askodoxKeypadPaise(_typed) > 0 ? () => setState(() => _step = 2) : null,
          ),
        );
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxAccountSteps2'),
          title: title,
          sub: _name,
          step: 2,
          question: askodoxWords(te, 'ఎలా?', 'How was it paid?'),
          onBack: () => setState(() => _step = 1),
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            AskodoxStepBigNumber(askodoxStepRupees(askodoxKeypadPaise(_typed)), size: 40),
            const SizedBox(height: 12),
            for (final (k, en, tel, icon) in const [
              ('cash', 'Cash', 'క్యాష్', Icons.payments_outlined),
              ('upi', 'UPI / online', 'UPI / ఆన్‌లైన్', Icons.phone_android),
              ('bank_transfer', 'Bank transfer', 'బ్యాంక్', Icons.account_balance_outlined),
              ('cheque', 'Cheque', 'చెక్', Icons.receipt_long_outlined),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AskodoxStepChoice(
                  key: Key('askodoxAccountStepsMethod-$k'),
                  icon: icon,
                  color: askodoxStepGreen,
                  title: te ? tel : askodoxInWords(en),
                  sub: '',
                  selected: _method == k,
                  onTap: () => setState(() => _method = k),
                ),
              ),
            // UPI ref / cheque no. -- the old account page's "Reference" box.
            TextFormField(
              key: const Key('askodoxAccountStepsReference'),
              initialValue: _reference,
              maxLength: 60,
              onChanged: (v) => _reference = v,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: askodoxWords(te, 'రిఫరెన్స్ (UPI నం. / చెక్ నం., అవసరమైతే)', 'Reference (UPI ref / cheque no., if any)')),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxAccountStepsSave'),
            label: askodoxWords(te, 'సేవ్ ✓', 'Save ✓'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: _busy ? null : _save,
          ),
        );
      case 3:
        return AskodoxStepScaffold(
          key: const Key('askodoxAccountSteps3'),
          title: title,
          sub: _name,
          step: 3,
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            const Center(child: AskodoxStepDoneMark()),
            const SizedBox(height: 26),
            AskodoxStepBigNumber(
                sup
                    ? (te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} చెల్లించాం' : askodoxFill('{0} paid', [askodoxStepRupees(askodoxKeypadPaise(_typed))]))
                    : (te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} వచ్చింది' : askodoxFill('{0} received', [askodoxStepRupees(askodoxKeypadPaise(_typed))])),
                label: _name,
                size: 32),
            const SizedBox(height: 10),
            Center(
              child: AskodoxStepPill(
                  _closing > 0
                      ? (te ? 'ఇంకా బాకీ ${askodoxStepRupees(_closing)}' : askodoxFill('Still due {0}', [askodoxStepRupees(_closing)]))
                      : (askodoxWords(te, 'బాకీ లేదు ✓', 'Nothing due ✓')),
                  kind: _closing > 0 ? 'warn' : 'good'),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxAccountStepsBack'),
            label: askodoxWords(te, 'ఖాతాకి', 'Back to account'),
            icon: Icons.arrow_back_rounded,
            onPressed: () => setState(() {
              _step = 0;
              _typed = '';
              _reference = '';
            }),
          ),
        );
      default:
        final d = _data;
        final entries = askodoxPosList(d?['entries']);
        return AskodoxStepScaffold(
          key: Key(sup ? 'askodoxSupplierAccountSteps' : 'askodoxCustomerAccountSteps'),
          title: title,
          sub: _name.isEmpty ? _ym : '$_name · $_ym',
          more: _more(),
          body: _error != null && d == null
              ? AskodoxPosError(error: _error!, onRetry: _load)
              : d == null
                  ? const AskodoxPageLoading()
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                        AskodoxStepBigNumber(askodoxStepRupees(_closing),
                            label: sup ? (askodoxWords(te, 'ఇవ్వాల్సింది', 'You owe')) : (askodoxWords(te, 'రావాల్సిన బాకీ', 'Baaki to collect')), size: 40),
                        const SizedBox(height: 10),
                        if (!sup) AskodoxPosCustomerAdvanceCard(businessId: widget.businessId, customerId: widget.otherId),
                        if (d.containsKey('opening_paise'))
                          AskodoxStepPersonRow(
                            key: const Key('askodoxAccountStepsOpening'),
                            name: askodoxWords(te, 'నెల మొదట్లో బాకీ', 'Opening (start of the month)'),
                            sub: _ym,
                            amount: askodoxStepRupees(askodoxPosInt(d['opening_paise'])),
                            amountColor: askodoxStepInk,
                            onTap: () {},
                          ),
                        if (entries.isEmpty)
                          AskodoxStepEmpty(
                            titleKey: const Key('askodoxAccountStepsNone'),
                            icon: Icons.receipt_long_rounded,
                            title: askodoxWords(te, 'ఈ నెల ఎంట్రీలు లేవు.', 'No entries this month.'),
                            why: sup
                                ? askodoxWords(te, 'ఈ నెల వీరి దగ్గర కొన్నవి, కట్టిన డబ్బు ఇక్కడ వస్తాయి. పాతవి కావాలంటే వేరే నెల చూడండి.', 'What you buy from them and pay them this month comes here. For older ones look at another month.')
                                : askodoxWords(te, 'ఈ నెల వీరి బిల్లులు, ఇచ్చిన డబ్బు ఇక్కడ వస్తాయి. పాతవి కావాలంటే వేరే నెల చూడండి.', 'Their bills and payments of this month come here. For older ones look at another month.'),
                          ),
                        for (var i = 0; i < entries.length; i++) _row(entries[i], i, te),
                        if (sup && (_bills ?? const []).isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(askodoxWords(te, 'కొనుగోలు బిల్లులు', 'Purchase bills'),
                              key: const Key('askodoxPosSupplierStatement'),
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                          const SizedBox(height: 6),
                          for (final b in _bills!)
                            AskodoxStepPersonRow(
                              key: Key('askodoxSupplierBill-${b['id']}'),
                              name: '${b['supplier_bill_no'] ?? ''}',
                              sub: '${b['bill_date'] ?? ''}${b['status'] == 'cancelled' ? (askodoxWords(te, ' · రద్దు', ' · cancelled')) : ''}',
                              amount: askodoxStepRupees(askodoxPosInt(b['total_paise'])),
                              amountColor: b['status'] == 'cancelled' ? askodoxStepMuted : askodoxStepInk,
                              onTap: () {},
                            ),
                        ],
                      ]),
                    ),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxAccountStepsPay'),
            label: sup ? (askodoxWords(te, 'చెల్లించాం', 'Paid')) : (askodoxWords(te, 'డబ్బు వచ్చింది', 'Money received')),
            icon: Icons.currency_rupee,
            onPressed: d == null ? null : () => setState(() => _step = 1),
          ),
        );
    }
  }

  Widget _row(AskodoxJson e, int i, bool te) {
    final up = widget.supplier ? askodoxPosInt(e['owed_paise']) != 0 : askodoxPosInt(e['debit_paise']) > 0;
    final amount = widget.supplier
        ? (up ? askodoxPosInt(e['owed_paise']) : askodoxPosInt(e['paid_paise']))
        : (up ? askodoxPosInt(e['debit_paise']) : askodoxPosInt(e['credit_paise']));
    final note = '${e['note'] ?? ''}'.isEmpty || '${e['note']}' == 'null' ? '${e['kind'] ?? ''}' : '${e['note']}';
    return AskodoxStepPersonRow(
      key: Key('askodoxAccountStepsRow-$i'),
      name: note,
      sub: '${e['local_date']}',
      amount: '${up ? '+' : '−'}${askodoxStepRupees(amount)}',
      amountColor: up ? askodoxStepWarn : askodoxStepDone,
      onTap: () {},
    );
  }
}
