import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../growth/data/growth_repository.dart' show AskodoxLead, growthRepositoryProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/customer_picker.dart' show AskodoxCustomerFinder;
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_crm_screens.dart'
    show
        askodoxCrmAddComplaintDialog,
        askodoxCrmAddLeadDialog,
        askodoxCrmComplaintLabel,
        askodoxCrmLeadFilter,
        askodoxCrmOpenStages,
        askodoxCrmPickWhen,
        askodoxCrmQuoteLabel,
        askodoxCrmSourceLabel,
        askodoxCrmStageLabel,
        askodoxCrmStages,
        askodoxCrmView,
        askodoxCrmWhen;
import '../../pos/presentation/pos_records_screens.dart' show AskodoxCustomerSuggestions;
import '../domain/step_logic.dart';
import 'crm_steps_screens.dart' show askodoxCrmQuoteStatus;
import 'step_kit.dart';
import 'supplier_sheet.dart' show askodoxGstStateChoices;
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, work pages batch 2): Customer list `/pos/:id/customers`, Enquiries
/// `/pos/:id/crm`, Workers & team `/pos/:id/team`. One number on top, one list in the middle, ONE big button at the
/// bottom; their old pages were removed 2026-12-11 (tester advice 25), every part now lives here. Today's post and Add an item were already one subject -> one
/// picture / preview -> one button pages, so they are not rebuilt.

// ============================================================================ customers
class AskodoxCustomersStepsScreen extends ConsumerStatefulWidget {
  const AskodoxCustomersStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCustomersStepsScreen> createState() => _CustomersStepsState();
}

class _CustomersStepsState extends ConsumerState<AskodoxCustomersStepsScreen> {
  int _step = 0; // 0 = the list, 1..3 = a new customer
  late final _finder = AskodoxCustomerFinder(_repo, widget.businessId, () {
    if (mounted) setState(() {});
  });
  Object? _error;
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _busy = false;
  String _made = '';

  /// "Business customer?" on step 2 (old customers page removed 2026-12-11): GSTIN (B2B bills), else the State,
  /// address and a credit limit.
  bool _business = false;
  String _gstin = '';
  String _state = '';
  String _address = '';
  String _limit = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _finder.stop();
    _search.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _finder.load(again: Duration.zero);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted && _finder.all == null) setState(() => _error = e);
    }
  }

  void _start() => setState(() {
        _name.clear();
        _phone.clear();
        _made = '';
        _business = false;
        _gstin = '';
        _state = '';
        _address = '';
        _limit = '';
        _step = 1;
      });

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _repo.addCustomer(widget.businessId, {
        'name': _name.text.trim(),
        'phone': askodoxTenDigits(_phone.text),
        'address': _business ? _address.trim() : '',
        'credit_limit_paise': _business ? (askodoxParsePaise(_limit.trim().isEmpty ? '0' : _limit) ?? 0) : 0,
        if (_business && _gstin.trim().isNotEmpty) 'gstin': _gstin.trim().toUpperCase(),
        if (_business && _gstin.trim().isEmpty && _state.isNotEmpty) 'state_code': _state,
      });
      if (!mounted) return;
      setState(() {
        _made = _name.text.trim();
        _step = 3;
      });
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<AskodoxStepMore> _more() => const [];

  Widget _businessPart(bool te) {
    if (!_business) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('askodoxCustomersStepsBusiness'),
          onPressed: () => setState(() => _business = true),
          child: Text(askodoxWords(te, 'వ్యాపార కస్టమరా? (GSTIN, చిరునామా, బాకీ పరిమితి)', 'Business customer? (GSTIN, address, credit limit)')),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextFormField(
        key: const Key('askodoxCustomersStepsGstin'),
        initialValue: _gstin,
        maxLength: 15,
        textCapitalization: TextCapitalization.characters,
        onChanged: (v) => setState(() => _gstin = v),
        decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: askodoxWords(te, 'GSTIN (B2B బిల్లు — రాష్ట్రం దాని నుండే)', 'GSTIN (B2B bills — the State comes from it)')),
      ),
      if (_gstin.trim().isEmpty) ...[
        Text(askodoxWords(te, 'కస్టమర్ రాష్ట్రం (GSTIN లేకపోతే)', "Customer's State (when no GSTIN)"),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final (code, tel, en) in askodoxGstStateChoices)
            ChoiceChip(
              key: Key('askodoxCustomersStepsState-$code'),
              visualDensity: VisualDensity.compact,
              label: Text(te ? tel : askodoxInWords(en)),
              selected: _state == code,
              onSelected: (on) => setState(() => _state = on ? code : ''),
            ),
        ]),
        const SizedBox(height: 10),
      ],
      TextFormField(
        key: const Key('askodoxCustomersStepsAddress'),
        initialValue: _address,
        maxLength: 240,
        onChanged: (v) => _address = v,
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'చిరునామా', 'Address')),
      ),
      TextFormField(
        key: const Key('askodoxCustomersStepsLimit'),
        initialValue: _limit,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (v) => _limit = v,
        decoration: InputDecoration(
            border: const OutlineInputBorder(), labelText: askodoxWords(te, 'బాకీ పరిమితి ₹ (అవసరమైతే)', 'Credit limit ₹ (if you like)')),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'కస్టమర్ల లిస్ట్', 'Customers');
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxCustomersSteps1'),
          title: title,
          step: 1,
          question: askodoxWords(te, 'కస్టమర్ పేరు?', 'Customer name?'),
          onBack: () => setState(() => _step = 0),
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            TextField(
              key: const Key('askodoxCustomersStepsName'),
              controller: _name,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCustomersStepsNext1'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward_rounded,
            onPressed: _name.text.trim().isEmpty ? null : () => setState(() => _step = 2),
            onSpoken: (w) => setState(() => _name.text = w.trim()),
          ),
        );
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxCustomersSteps2'),
          title: title,
          step: 2,
          question: askodoxWords(te, 'ఫోన్ నంబర్?', 'Phone number?'),
          onBack: () => setState(() => _step = 1),
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            TextField(
              key: const Key('askodoxCustomersStepsPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(hintText: askodoxWords(te, 'కావాలంటే', 'Optional'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            _businessPart(te),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCustomersStepsSave'),
            label: askodoxWords(te, 'సేవ్ చేయి', 'Save'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: _save,
          ),
        );
      case 3:
        return AskodoxStepScaffold(
          key: const Key('askodoxCustomersSteps3'),
          title: title,
          step: 3,
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            const Center(child: AskodoxStepDoneMark()),
            const SizedBox(height: 22),
            AskodoxStepBigNumber(_made, label: askodoxWords(te, 'కస్టమర్ చేరారు', 'Customer added'), size: 32),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCustomersStepsAnother'),
            label: askodoxWords(te, 'ఇంకొకరు', 'Another'),
            icon: Icons.add_rounded,
            onPressed: _start,
          ),
        );
    }
    final all = _finder.all;
    final shown = _finder.shown;
    final owed = all?.fold<int>(0, (s, c) => s + (askodoxPosInt(c['balance_paise']) > 0 ? askodoxPosInt(c['balance_paise']) : 0)) ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxCustomersSteps0'),
      title: title,
      more: _more(),
      body: _error != null && all == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : all == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(owed), label: askodoxWords(te, 'కస్టమర్ల నుంచి రావాల్సింది', 'Customers owe you'), size: 40),
                    const SizedBox(height: 10),
                    AskodoxCustomerSuggestions(businessId: widget.businessId, onSaved: _load),
                    AskodoxStepSearch(
                      fieldKey: const Key('askodoxCustomersStepsSearch'),
                      controller: _search,
                      hint: askodoxWords(te, 'పేరు / ఫోన్ నంబర్', 'Name / phone number'),
                      onChanged: _finder.type,
                    ),
                    const SizedBox(height: 6),
                    if (_finder.looking) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                    if (shown.isEmpty && !_finder.looking)
                      AskodoxStepEmpty(title: askodoxWords(te, 'కస్టమర్లు లేరు', 'No customers'), titleKey: const Key('askodoxCustomersStepsNone'), why: askodoxWords(te, 'బాకీ ఉన్నవాళ్లను, తరచూ వచ్చేవాళ్లను ఇక్కడ చేర్చితే గుర్తు చేయడం సులువు. కింద "కొత్త కస్టమర్" నొక్కండి.', 'Add people who owe you or come often, so reminders are easy. Tap "New customer" below.')),
                    for (final c in shown)
                      AskodoxStepPersonRow(
                        key: Key('askodoxCustomersStepsRow-${c['id']}'),
                        name: '${c['name']}',
                        sub: '${c['gstin'] ?? 'B2C'}',
                        amount: askodoxPosInt(c['balance_paise']) > 0 ? askodoxStepRupees(askodoxPosInt(c['balance_paise'])) : '✓',
                        amountColor: askodoxPosInt(c['balance_paise']) > 0 ? askodoxStepWarn : askodoxStepDone,
                        onTap: () async {
                          await context.push('/pos/${widget.businessId}/customers/${c['id']}');
                          if (mounted) await _load();
                        },
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxCustomersStepsNew'),
        label: askodoxWords(te, 'కొత్త కస్టమర్', 'New customer'),
        icon: Icons.person_add_alt_1_rounded,
        onPressed: _start,
      ),
    );
  }
}

// ============================================================================ enquiries (the whole Business CRM)
/// `/pos/:id/crm` (+ `?tab=`) and `/pos/:id/crm/leads` (+ `?stage=`): the shop's CRM on one 3-step page (tester advice 25,
/// owner 2026-12-11: no old page). Chips on top pick the view: enquiries (filters mine / open / each stage / all, a
/// search), today (follow-ups due with done / skip + the next one, the sales pipeline, requests in ASKODOX), quotations
/// (status after a yes / no / stop), complaints (open / all, a new one without a customer) and reports (owner, manager,
/// accountant). The follow-up push (`?tab=followups`) lands on today's follow-ups. Money is only recorded.
class AskodoxEnquiriesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxEnquiriesStepsScreen({super.key, required this.businessId, this.view = '', this.stage = ''});
  final String businessId;

  /// A link's `?tab=` (see [askodoxCrmView]); empty = the enquiries list.
  final String view;

  /// A link's `?stage=` for the enquiries list (see [askodoxCrmLeadFilter]); empty = all open ones.
  final String stage;

  @override
  ConsumerState<AskodoxEnquiriesStepsScreen> createState() => _EnquiriesStepsState();
}

class _EnquiriesStepsState extends ConsumerState<AskodoxEnquiriesStepsScreen> {
  late String _view = askodoxCrmView(widget.view);
  late String _filter = askodoxCrmLeadFilter(widget.stage);
  bool _mine = false;
  String _q = '';
  final _search = TextEditingController();
  List<AskodoxJson>? _leads;
  AskodoxJson? _pipe;
  List<AskodoxJson>? _due;
  List<AskodoxLead> _requests = const [];
  List<AskodoxJson>? _quotes;
  bool _allComplaints = false;
  List<AskodoxJson>? _complaints;
  late String _from = '${askodoxPosToday().substring(0, 8)}01';
  late String _to = askodoxPosToday();
  AskodoxJson? _report;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _id => widget.businessId;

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

  bool get _loaded => switch (_view) {
        'today' => _due != null,
        'quotations' => _quotes != null,
        'complaints' => _complaints != null,
        'reports' => _report != null,
        _ => _leads != null,
      };

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    bool now() => mounted && _latest.isNow(turn);
    try {
      switch (_view) {
        case 'today':
          final pipe = await _repo.crmPipeline(_id);
          final due = await _repo.crmFollowups(_id);
          // Customers' requests to this seller inside ASKODOX (their contact stays masked until accepted there).
          var requests = const <AskodoxLead>[];
          try {
            requests = await ref.read(growthRepositoryProvider).leads();
          } catch (_) {}
          if (now()) {
            setState(() {
              _pipe = pipe;
              _due = due;
              _requests = requests;
            });
          }
        case 'quotations':
          final q = await _repo.crmQuotations(_id);
          if (now()) setState(() => _quotes = q);
        case 'complaints':
          final c = await _repo.crmComplaints(_id, status: _allComplaints ? '' : 'active');
          if (now()) setState(() => _complaints = c);
        case 'reports':
          final r = await _repo.crmReport(_id, _from, _to);
          if (now()) setState(() => _report = r);
        default:
          final l = await _repo.crmLeads(_id, stage: _filter == 'all' ? '' : _filter, mine: _mine);
          if (now()) setState(() => _leads = l);
      }
      if (now()) setState(() => _error = null);
    } catch (e) {
      if (now()) setState(() => _error = e);
    }
  }

  void _go(String view, {String? filter}) {
    setState(() {
      _view = view;
      if (filter != null) {
        _filter = filter;
        _leads = null;
      }
      _error = null;
    });
    unawaited(_load());
  }

  Future<void> _openLead(Object? id) async {
    await context.push('/pos/$_id/crm/lead/$id');
    if (mounted) await _load();
  }

  Future<void> _add() async {
    final id = await askodoxCrmAddLeadDialog(context, ref, _id);
    if (id == null || !mounted) return;
    await _openLead(id);
  }

  Future<void> _addComplaint() async {
    // A complaint needs no saved customer: the box asks the name + phone.
    final id = await askodoxCrmAddComplaintDialog(context, ref, _id);
    if (id == null || !mounted) return;
    await context.push('/pos/$_id/crm/complaint/$id');
    if (mounted) await _load();
  }

  Future<void> _newQuote() async {
    await context.push('/pos/$_id/sale');
    if (mounted) await _load();
  }

  Future<void> _range() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(now.year - 1),
        lastDate: now,
        initialDateRange: DateTimeRange(start: DateTime.parse(_from), end: DateTime.parse(_to)));
    if (picked == null || !mounted) return;
    setState(() {
      _from = askodoxPosToday(picked.start);
      _to = askodoxPosToday(picked.end);
      _report = null;
      _error = null;
    });
    await _load();
  }

  /// A follow-up that is due: what happened, the next one, then done / skip (or open its enquiry).
  Future<void> _followup(AskodoxJson f) async {
    final te = _te;
    var outcome = '';
    String? next;
    final late = f['overdue'] == true;
    final who = '${f['lead_name'] ?? f['customer_name'] ?? f['complaint_subject'] ?? ''}';
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${f['note']}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              Text(
                  [
                    askodoxCrmWhen(f['due_at']),
                    if (who.isNotEmpty) who,
                    if (late) te ? 'ఆలస్యం' : 'late',
                  ].join(' · '),
                  style: TextStyle(fontSize: 14, color: late ? askodoxStepBad : askodoxStepMuted)),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('askodoxCrmFollowupOutcome'),
                initialValue: '',
                maxLength: 240,
                onChanged: (v) => outcome = v,
                decoration: InputDecoration(
                    labelText: askodoxWords(te, 'ఏమైంది (నోట్)', 'What happened (note)'), border: const OutlineInputBorder()),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxCrmNextFollowup'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () async {
                  final when = await askodoxCrmPickWhen(sheet);
                  if (when != null) setInner(() => next = when);
                },
                icon: const Icon(Icons.event_repeat),
                label: Text(next == null ? (askodoxWords(te, 'మళ్ళీ ఫాలో-అప్ పెట్టండి', 'Set the next follow-up')) : askodoxCrmWhen(next)),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const Key('askodoxCrmFollowupDone'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(sheet, 'done'),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(askodoxWords(te, 'అయింది ✓', 'Done ✓'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('askodoxCrmFollowupSkip'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => Navigator.pop(sheet, 'skipped'),
                    icon: const Icon(Icons.skip_next_outlined),
                    label: Text(askodoxWords(te, 'వదిలేయి', 'Skip')),
                  ),
                ),
                if (f['lead_id'] != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('askodoxCrmFollowupLead'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () => Navigator.pop(sheet, 'lead'),
                      child: Text(askodoxWords(te, 'ఎంక్వైరీ తెరువు', 'Open the enquiry')),
                    ),
                  ),
                ],
              ]),
            ]),
          ),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 'lead') return _openLead(f['lead_id']);
    try {
      await _repo.crmCloseFollowup(_id, '${f['id']}', {
        'status': pick,
        'outcome': outcome.trim(),
        if (next != null) 'next_at': next,
      });
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'అయింది ✓', 'Done ✓'));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// A customer's request to this shop inside ASKODOX -> one enquiry here (source ASKODOX), then open it.
  Future<void> _saveRequest(AskodoxLead r) async {
    final te = _te;
    try {
      final saved = await _repo.crmAddLead(_id, {
        'kind': 'enquiry',
        'source': 'askodox',
        'source_ref': r.requestId,
        'name': 'ASKODOX customer',
        'need': r.message,
      });
      if (mounted) await _openLead(saved['id']);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _quote(AskodoxJson q) async {
    final changed = await askodoxCrmQuoteStatus(context, ref, _id, q, openLead: () => unawaited(_openLead(q['lead_id'])));
    if (changed && mounted) {
      askodoxPosSnack(context, askodoxWords(_te, 'అయింది ✓', 'Done ✓'));
      await _load();
    }
  }

  Widget _head(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
      );

  Widget _none(String key, String text) =>
      Padding(padding: const EdgeInsets.all(20), child: Text(text, key: Key(key), textAlign: TextAlign.center));

  Widget _views(bool te, bool reports) {
    Widget chip(String v, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            key: Key('askodoxCrmTab-$v'),
            label: Text(label),
            selected: _view == v,
            onSelected: (_) => _go(v),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(children: [
        chip('leads', askodoxWords(te, 'ఎంక్వైరీలు', 'Enquiries')),
        chip('today', askodoxWords(te, 'ఈరోజు', 'Today')),
        chip('quotations', askodoxWords(te, 'కొటేషన్లు', 'Quotations')),
        chip('complaints', askodoxWords(te, 'ఫిర్యాదులు', 'Complaints')),
        if (reports) chip('reports', askodoxWords(te, 'రిపోర్ట్స్', 'Reports')),
      ]),
    );
  }

  // ---- enquiries: mine / open / each stage / all, and a search over name, phone and need.
  List<Widget> _leadsView(bool te) {
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final l in _leads ?? const <AskodoxJson>[])
        if ((_filter == 'all' ||
                (_filter == 'open' ? askodoxCrmOpenStages.contains('${l['stage']}') : '${l['stage']}' == _filter)) &&
            (q.isEmpty || '${l['name']} ${l['phone'] ?? ''} ${l['need'] ?? ''}'.toLowerCase().contains(q)))
          l,
    ];
    final label = switch (_filter) {
      'open' => askodoxWords(te, 'తెరిచి ఉన్న ఎంక్వైరీలు', 'Open enquiries'),
      'all' => askodoxWords(te, 'అన్ని ఎంక్వైరీలు', 'All enquiries'),
      _ => askodoxCrmStageLabel(_filter, te),
    };
    return [
      AskodoxStepBigNumber('${shown.length}', label: label, size: 44),
      const SizedBox(height: 10),
      AskodoxStepSearch(
          fieldKey: const Key('askodoxCrmLeadSearch'),
          controller: _search,
          hint: askodoxWords(te, 'పేరు, ఫోన్, అవసరం వెతకండి', 'Search name, phone, need'),
          onChanged: (v) => setState(() => _q = v)),
      const SizedBox(height: 6),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          FilterChip(
              key: const Key('askodoxCrmMine'),
              label: Text(askodoxWords(te, 'నావి', 'Mine')),
              selected: _mine,
              onSelected: (v) {
                setState(() {
                  _mine = v;
                  _leads = null;
                  _error = null;
                });
                unawaited(_load());
              }),
          const SizedBox(width: 6),
          for (final f in ['open', ...askodoxCrmStages, 'all'])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: Key('askodoxCrmLeadsFilter-$f'),
                label: Text(f == 'open' ? (askodoxWords(te, 'ఓపెన్ అన్నీ', 'All open')) : f == 'all' ? (askodoxWords(te, 'అన్నీ', 'Everything')) : askodoxCrmStageLabel(f, te)),
                selected: _filter == f,
                onSelected: (_) => _go('leads', filter: f),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      if (shown.isEmpty)
        _none('askodoxEnquiriesStepsNone', askodoxWords(te, 'ఎంక్వైరీలు లేవు. కింద "కొత్త ఎంక్వైరీ" నొక్కండి.', 'No enquiries. Tap "New enquiry" below.')),
      for (final l in shown)
        AskodoxStepPersonRow(
          key: Key('askodoxEnquiriesStepsRow-${l['id']}'),
          name: '${l['name']}',
          sub: [
            askodoxCrmStageLabel('${l['stage']}', te),
            if ('${l['need'] ?? ''}'.isNotEmpty) '${l['need']}',
            if (askodoxPosMap(l['next_followup']).isNotEmpty)
              '${askodoxPosMap(l['next_followup'])['overdue'] == true ? (askodoxWords(te, 'ఆలస్యం ఫాలో-అప్', 'Late follow-up')) : (askodoxWords(te, 'ఫాలో-అప్', 'Follow-up'))} '
                  '${askodoxCrmWhen(askodoxPosMap(l['next_followup'])['due_at'])}',
          ].join(' · '),
          amount: askodoxPosInt(l['value_paise']) > 0 ? askodoxPaise(askodoxPosInt(l['value_paise'])) : '',
          amountColor: askodoxPosMap(l['next_followup'])['overdue'] == true ? askodoxStepBad : askodoxStepInk,
          onTap: () => _openLead(l['id']),
        ),
    ];
  }

  // ---- today: follow-ups due (the push lands here), the pipeline, requests in ASKODOX.
  List<Widget> _todayView(bool te) {
    final pipe = _pipe ?? const <String, Object?>{};
    final due = _due ?? const <AskodoxJson>[];
    return [
      AskodoxStepBigNumber('${due.length}', label: askodoxWords(te, 'ఈరోజు ఫాలో-అప్‌లు (ఆలస్యం + ఈరోజు)', 'Follow-ups due (late + today)'), size: 44),
      const SizedBox(height: 10),
      AskodoxStepBlocks([
        (askodoxWords(te, 'ఓపెన్ విలువ', 'Value of open enquiries'), askodoxPaise(askodoxPosInt(pipe['open_value_paise'])), askodoxStepGreen),
        (askodoxWords(te, 'ఆలస్యం', 'Late'), '${pipe['followups_overdue'] ?? 0}', askodoxStepBad),
        (askodoxWords(te, 'కొత్త ఎంక్వైరీలు', 'New enquiries'), '${pipe['new_enquiries'] ?? 0}', askodoxStepInfo),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
            te ? 'ఓపెన్ ఫిర్యాదులు ${pipe['complaints_active'] ?? 0}' : askodoxFill('Open complaints {0}', [pipe['complaints_active'] ?? 0]),
            key: const Key('askodoxCrmTodayComplaints'),
            textAlign: TextAlign.center,
            style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      ),
      _head(askodoxWords(te, 'ఫాలో-అప్‌లు', 'Follow-ups')),
      if (due.isEmpty) _none('askodoxCrmFollowupsNone', askodoxWords(te, 'ఈరోజు ఫాలో-అప్ ఏమీ లేదు.', 'No follow-up due today.')),
      for (final f in due)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmFollowup-${f['id']}'),
          name: '${f['note']}',
          sub: '${askodoxCrmWhen(f['due_at'])} · ${f['lead_name'] ?? f['customer_name'] ?? f['complaint_subject'] ?? ''}',
          amount: f['overdue'] == true ? (askodoxWords(te, 'ఆలస్యం', 'Late')) : (askodoxWords(te, 'ఈరోజు', 'Today')),
          amountColor: f['overdue'] == true ? askodoxStepBad : askodoxStepWarn,
          action: Icon(f['overdue'] == true ? Icons.alarm : Icons.event_note,
              color: f['overdue'] == true ? askodoxStepBad : askodoxStepWarn, size: 20),
          onTap: () => _followup(f),
        ),
      _head(askodoxWords(te, 'సేల్స్ పైప్‌లైన్ (నొక్కితే ఆ ఎంక్వైరీలు)', 'Sales pipeline (tap to see them)')),
      for (final s in askodoxPosList(pipe['stages']))
        AskodoxStepPersonRow(
          key: Key('askodoxCrmStage-${s['stage']}'),
          name: askodoxCrmStageLabel('${s['stage']}', te),
          sub: te ? '${s['count'] ?? 0} ఎంక్వైరీలు' : askodoxFill('{0} enquiries', [s['count'] ?? 0]),
          amount: askodoxPaise(askodoxPosInt(s['value_paise'])),
          amountColor: askodoxStepInk,
          onTap: () => _go('leads', filter: '${s['stage']}'),
        ),
      if (_requests.isNotEmpty) ...[
        _head(askodoxWords(te, 'ASKODOX లో మీకు వచ్చిన రిక్వెస్ట్‌లు', 'Requests to you in ASKODOX')),
        for (final r in _requests.take(10))
          AskodoxStepPersonRow(
            key: Key('askodoxCrmRequest-${r.requestId}'),
            name: r.message,
            sub: askodoxWords(te, 'నొక్కితే ఎంక్వైరీగా సేవ్', 'Tap to save it as an enquiry'),
            amount: '',
            action: Icon(Icons.mark_email_unread_outlined, color: askodoxStepInfo),
            onTap: () => _saveRequest(r),
          ),
      ],
    ];
  }

  // ---- quotations: made on the bill screen; tap one to set its status after a yes / no / stop.
  List<Widget> _quotesView(bool te) {
    final quotes = _quotes ?? const <AskodoxJson>[];
    final open = quotes.where((q) => const ['draft', 'sent'].contains('${q['status'] ?? 'draft'}'));
    final openValue = open.fold<int>(0, (sum, q) => sum + askodoxPosInt(q['estimate_paise']));
    return [
      AskodoxStepBigNumber('${open.length}', label: askodoxWords(te, 'జవాబు రావాల్సిన కొటేషన్లు', 'Quotations waiting for an answer'), size: 44),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('${askodoxWords(te, 'వాటి విలువ', 'Worth')} ${askodoxPaise(openValue)} · ${te ? 'మొత్తం' : askodoxWordsFor('all')} ${quotes.length}',
            textAlign: TextAlign.center, style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 10),
      if (quotes.isEmpty)
        _none('askodoxCrmQuotesNone',
            askodoxWords(te, 'ఇంకా కొటేషన్లు లేవు. బిల్లు స్క్రీన్‌లో ఐటమ్స్ వేసి "కొటేషన్" నొక్కండి.', 'No quotations yet. Add items on the bill screen, then "Quotation".')),
      for (final q in quotes)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmQuote-${q['draft_id']}'),
          name: '${q['title'] ?? (askodoxWords(te, 'కొటేషన్', 'Quotation'))}',
          sub: [
            askodoxCrmQuoteLabel('${q['status'] ?? 'draft'}', te),
            if (q['lead_name'] != null) '${q['lead_name']}',
            askodoxCrmWhen(q['made_at']),
          ].join(' · '),
          amount: askodoxPaise(askodoxPosInt(q['estimate_paise'])),
          amountColor: '${q['status']}' == 'accepted' ? askodoxStepGreen : askodoxStepInk,
          onTap: () => _quote(q),
        ),
    ];
  }

  // ---- complaints: open ones (or all); a new one needs no saved customer.
  List<Widget> _complaintsView(bool te) {
    final items = _complaints ?? const <AskodoxJson>[];
    return [
      AskodoxStepBigNumber('${items.length}', label: _allComplaints ? (askodoxWords(te, 'అన్ని ఫిర్యాదులు', 'All complaints')) : (askodoxWords(te, 'ఓపెన్ ఫిర్యాదులు', 'Open complaints')), size: 44),
      const SizedBox(height: 10),
      AskodoxStepToggle(
        options: [('active', askodoxWords(te, 'ఓపెన్ ఉన్నవి', 'Still open')), ('all', askodoxWords(te, 'అన్నీ', 'All'))],
        value: _allComplaints ? 'all' : 'active',
        onChanged: (v) {
          setState(() {
            _allComplaints = v == 'all';
            _complaints = null;
            _error = null;
          });
          unawaited(_load());
        },
      ),
      const SizedBox(height: 10),
      if (items.isEmpty) _none('askodoxCrmComplaintsNone', askodoxWords(te, 'ఫిర్యాదులు ఏమీ లేవు.', 'No complaints.')),
      for (final c in items)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmComplaint-${c['id']}'),
          name: '${c['subject']}',
          sub: '${c['name']} · ${askodoxCrmComplaintLabel('${c['status']}', te)}',
          amount: switch ('${c['priority']}') {
            'urgent' => askodoxWords(te, 'వెంటనే', 'Urgent'),
            'high' => askodoxWords(te, 'ఎక్కువ', 'High'),
            _ => '',
          },
          amountColor: askodoxStepBad,
          onTap: () async {
            await context.push('/pos/$_id/crm/complaint/${c['id']}');
            if (mounted) await _load();
          },
        ),
    ];
  }

  // ---- reports: leads, wins, follow-ups and complaints for the chosen days (owner, manager, accountant).
  List<Widget> _reportsView(bool te) {
    final r = _report ?? const <String, Object?>{};
    final fu = askodoxPosMap(r['followups']);
    final comp = askodoxPosMap(r['complaints']);
    String dash(Object? v, [String tail = '']) => v == null ? '—' : '$v$tail';
    return [
      Text('$_from → $_to',
          key: const Key('askodoxCrmReportDates'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: askodoxStepInk)),
      const SizedBox(height: 10),
      AskodoxStepBlocks([
        (te ? 'Leads' : 'Leads', '${r['leads'] ?? 0}', askodoxStepInfo),
        (te ? 'Won' : 'Won', '${r['won'] ?? 0}', askodoxStepGreen),
        (askodoxWords(te, 'మారినవి', 'Conversion'), dash(r['conversion_pct'], '%'), askodoxStepInk),
      ]),
      const SizedBox(height: 8),
      AskodoxStepBlocks([
        (askodoxWords(te, 'అయిన ఫాలో-అప్‌లు', 'Follow-ups done'), '${fu['done'] ?? 0}', askodoxStepGreen),
        (askodoxWords(te, 'ఆలస్యం', 'Late'), '${fu['overdue'] ?? 0}', askodoxStepBad),
        (askodoxWords(te, 'Win కి రోజులు', 'Days to win'), dash(r['avg_days_to_win']), askodoxStepInk),
      ]),
      const SizedBox(height: 8),
      AskodoxStepBlocks([
        (askodoxWords(te, 'ఫిర్యాదులు (తీరినవి)', 'Complaints solved'), '${comp['solved'] ?? 0}/${comp['raised'] ?? 0}', askodoxStepWarn),
        (askodoxWords(te, 'తీర్చడానికి గంటలు', 'Hours to solve'), dash(comp['avg_hours_to_solve']), askodoxStepInk),
      ]),
      _head(askodoxWords(te, 'ఎక్కడ నుంచి వచ్చారు', 'By source')),
      for (final s in askodoxPosList(r['by_source']))
        AskodoxStepPersonRow(
          name: askodoxCrmSourceLabel('${s['source']}', te),
          sub: '${s['leads']} leads · won ${s['won'] ?? 0}',
          amount: s['win_rate_pct'] == null ? '' : '${s['win_rate_pct']}%',
          amountColor: askodoxStepGreen,
          onTap: () {},
        ),
      if (askodoxPosList(r['lost_reasons']).isNotEmpty) ...[
        _head(askodoxWords(te, 'ఎందుకు పోయాయి', 'Why leads were lost')),
        for (final l in askodoxPosList(r['lost_reasons']))
          AskodoxStepPersonRow(name: '${l['reason']}', sub: '', amount: '${l['count']}', amountColor: askodoxStepBad, onTap: () {}),
      ],
      _head(askodoxWords(te, 'ఎక్కువ కొన్న కస్టమర్లు', 'Top customers')),
      for (final c in askodoxPosList(r['top_customers']))
        AskodoxStepPersonRow(
          key: Key('askodoxCrmReportTop-${c['customer_id']}'),
          name: '${c['name'] ?? ''}',
          sub: te ? 'బిల్లులు ${c['bills']}' : askodoxFill('{0} bills', [c['bills']]),
          amount: askodoxPaise(askodoxPosInt(c['billed_paise'])),
          amountColor: askodoxStepGreen,
          onTap: () => context.push('/pos/$_id/crm/customer/${c['customer_id']}'),
        ),
      _head(askodoxWords(te, 'బాకీ ఉన్నవాళ్ళు', 'Dues')),
      for (final c in askodoxPosList(r['dues']))
        AskodoxStepPersonRow(
          name: '${c['name']}',
          sub: '',
          amount: askodoxPaise(askodoxPosInt(c['due_paise'])),
          onTap: () => context.push('/pos/$_id/crm/customer/${c['customer_id']}'),
        ),
      if ('${r['basis'] ?? ''}'.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('${r['basis']}', style: TextStyle(fontSize: 12, color: askodoxStepMuted))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final business = ref.watch(askodoxPosBusinessProvider(_id)).valueOrNull;
    final reports = business != null && askodoxPosCan(business, 'reports');
    final noReports = _view == 'reports' && business != null && !reports;
    final Widget list;
    if (noReports) {
      list = _none('askodoxCrmReportsLocked',
          askodoxWords(te, 'రిపోర్ట్స్ ఓనర్ / మేనేజర్ / అకౌంటెంట్‌కి మాత్రమే.', 'Reports are for the owner, manager or accountant.'));
    } else if (_error != null && !_loaded) {
      list = AskodoxPosError(error: _error!, onRetry: _load);
    } else if (!_loaded) {
      list = const AskodoxPageLoading();
    } else {
      list = RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: switch (_view) {
          'today' => _todayView(te),
          'quotations' => _quotesView(te),
          'complaints' => _complaintsView(te),
          'reports' => _reportsView(te),
          _ => _leadsView(te),
        }),
      );
    }
    final bottom = switch (_view) {
      'quotations' => AskodoxStepBottom(
          buttonKey: const Key('askodoxCrmNewQuote'),
          label: askodoxWords(te, 'కొత్త కొటేషన్ (బిల్లు స్క్రీన్)', 'New quotation (bill screen)'),
          icon: Icons.request_quote_outlined,
          onPressed: () => unawaited(_newQuote())),
      'complaints' => AskodoxStepBottom(
          buttonKey: const Key('askodoxCrmAddComplaint'),
          label: askodoxWords(te, 'కొత్త ఫిర్యాదు', 'New complaint'),
          icon: Icons.report_problem_outlined,
          onPressed: () => unawaited(_addComplaint())),
      'reports' => noReports
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxCrmReportRange'),
              label: askodoxWords(te, 'రోజులు మార్చు', 'Change the days'),
              icon: Icons.date_range,
              onPressed: () => unawaited(_range())),
      _ => AskodoxStepBottom(
          buttonKey: const Key('askodoxEnquiriesStepsNew'),
          label: askodoxWords(te, 'కొత్త ఎంక్వైరీ', 'New enquiry'),
          icon: Icons.add_rounded,
          onPressed: () => unawaited(_add())),
    };
    return AskodoxStepScaffold(
      key: const Key('askodoxEnquiriesSteps'),
      title: askodoxWords(te, 'ఎంక్వైరీలు', 'Enquiries'),
      sub: askodoxWords(te, 'బిజినెస్ CRM', 'Business CRM'),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _views(te, reports),
        Expanded(child: list),
      ]),
      bottom: bottom,
    );
  }
}

// ============================================================================ workers & team
/// Workers under an authority (owner plan 2026-11-24 steps 3-6, docs/WORKFORCE_PLAN.md). Tester advice 25 (owner
/// 2026-12-11): the old page is gone, all of it lives here. Chips on top: the team / the customers' orders. A person's
/// row = their sheet (call, the ticks you checked, documents by THEIR one-time code (view only, 10 minutes), monthly
/// posting, remove = yes / no / stop). An order's row = its sheet (give it to a team member; write what you paid them =
/// yes / no / stop). Find workers: 1 who -> 2 ask them (yes / no / stop) -> 3 asked. ⋮ Registration (owner): 1 GST /
/// Udyam + address -> 2 money for the orders you give -> 3 your prices (customers see them: yes / no / stop). The same
/// checks as the server: members = people, sell = orders, owner = registration. A worker's phone only after they join.
class AskodoxTeamStepsScreen extends ConsumerStatefulWidget {
  const AskodoxTeamStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxTeamStepsScreen> createState() => _TeamStepsState();
}

String _teamWorks(Object? types, bool te) => askodoxPosList(types)
    .map((t) => te && '${t['te'] ?? ''}'.isNotEmpty ? '${t['te']}' : '${t['en'] ?? ''}')
    .where((n) => n.isNotEmpty)
    .join(', ');

/// The Telugu or the English half of a server line written "తెలుగు · English".
String _teamHalf(Object? line, bool te) {
  final text = '${line ?? ''}';
  final cut = text.indexOf(' · ');
  if (cut < 0) return text;
  return te ? text.substring(0, cut) : text.substring(cut + 3);
}

String _teamDocName(String kind, bool te) => switch (kind) {
      'licence' => askodoxWords(te, 'డ్రైవింగ్ లైసెన్స్', 'Driving licence'),
      'rc' => askodoxWords(te, 'వాహనం RC', 'Vehicle RC'),
      'police_verification' => askodoxWords(te, 'పోలీస్ వెరిఫికేషన్', 'Police verification'),
      'passbook' => askodoxWords(te, 'బ్యాంక్ పాస్‌బుక్', 'Bank passbook'),
      'nursing_certificate' => askodoxWords(te, 'నర్సింగ్ సర్టిఫికేట్', 'Nursing certificate'),
      'aadhaar' => askodoxWords(te, 'ఆధార్ (మాస్క్)', 'Aadhaar (masked)'),
      _ => kind,
    };

String _teamOrderStatus(String status, bool te) => switch (status) {
      'open' => askodoxWords(te, 'ఎవరికీ ఇవ్వలేదు', 'Nobody has it yet'),
      'taken' => askodoxWords(te, 'పని వాళ్ళు తీసుకున్నారు', 'A worker took it'),
      'assigned' => askodoxWords(te, 'మీరు ఇచ్చారు', 'Given by you'),
      'done' => askodoxWords(te, 'అయింది', 'Done'),
      'cancelled' => askodoxWords(te, 'రద్దు అయింది', 'Cancelled'),
      _ => status,
    };

String _teamMoneyName(String money, bool te) => switch (money) {
      'upi' => askodoxWords(te, 'నా UPI', 'My UPI'),
      'both' => askodoxWords(te, 'రెండూ', 'Both'),
      _ => askodoxWords(te, 'క్యాష్', 'Cash'),
    };

class _TeamStepsState extends ConsumerState<AskodoxTeamStepsScreen> {
  AskodoxJson? _data;
  Object? _error;
  List<AskodoxJson> _orders = const [];
  List<AskodoxJson> _postings = const [];

  /// The chips on top: 'team' or 'orders'.
  String _tab = 'team';

  /// '' = the team page; 'find' = find workers (1 who -> 2 ask them -> 3 asked); 'reg' = registration (owner:
  /// 1 GST / Udyam -> 2 money for the orders you give -> 3 your prices).
  String _flow = '';
  int _step = 1;
  List<AskodoxJson>? _cards;
  Object? _cardsError;
  AskodoxJson? _card;
  bool _busy = false;
  final _cardSearch = TextEditingController();
  final _asks = TextEditingController();
  final _gst = TextEditingController();
  final _udyam = TextEditingController();
  final _address = TextEditingController();
  bool _agency = false;
  String _money = 'cash';
  final Map<String, TextEditingController> _prices = {};

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _id => widget.businessId;

  AskodoxJson? get _business => ref.read(askodoxPosBusinessProvider(_id)).valueOrNull;

  /// The server's own checks, so nobody meets a button that is refused: members = people (find, ask, ticks,
  /// documents, postings, remove), sell = orders (give, write what you paid), owner = the registration.
  bool _can(String permission) {
    final b = _business;
    return b != null && askodoxPosCan(b, permission);
  }

  bool get _owner => '${_business?['my_role'] ?? ''}' == 'owner';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in [_cardSearch, _asks, _gst, _udyam, _address, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.workforce(_id);
      var orders = const <AskodoxJson>[];
      var postings = const <AskodoxJson>[];
      if (d['can_browse'] == true) {
        try {
          orders = askodoxPosList((await _repo.workforceOrders(_id))['orders']);
        } catch (_) {
          orders = _orders;
        }
      }
      if (askodoxPosList(d['team']).any((w) => w['status'] == 'joined')) {
        try {
          postings = askodoxPosList((await _repo.workforcePostings(_id))['postings']);
        } catch (_) {
          postings = _postings;
        }
      }
      if (mounted) {
        setState(() {
          _data = d;
          _orders = orders;
          _postings = postings;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _loadCards() async {
    setState(() {
      _cards = null;
      _cardsError = null;
    });
    try {
      final cards = askodoxPosList((await _repo.workerCards(_id))['cards']);
      if (mounted) setState(() => _cards = cards);
    } catch (e) {
      if (mounted) setState(() => _cardsError = e);
    }
  }

  void _fail(AskodoxPosException e) {
    if (mounted) askodoxPosSnack(context, e.message(_te));
  }

  /// One అవును / సరిచెయ్యి / కాదు question on a sheet (owner rule; owner 2026-12-20: no ఆపు); [edit] null = yes / no
  /// only. Returns 'yes' | 'edit' | 'no', null when it was closed. Keys ...Yes / ...Edit / ...No; with three answers the
  /// కాదు button also keeps the old ...Stop key (its job: nothing changes).
  Future<String?> _askYesNoStop({
    required String keyPrefix,
    required String title,
    required String body,
    required String yes,
    required String no,
    String? edit,
  }) =>
      showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                const SizedBox(height: 8),
                Text(body,
                    key: Key('${keyPrefix}What'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
                const SizedBox(height: 14),
                SizedBox(
                  height: 54,
                  child: FilledButton(
                    key: Key('${keyPrefix}Yes'),
                    style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                    onPressed: () => Navigator.of(sheet).pop('yes'),
                    child: Text(yes, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  if (edit != null) ...[
                    Expanded(
                      child: OutlinedButton(
                          key: Key('${keyPrefix}Edit'), onPressed: () => Navigator.of(sheet).pop('edit'), child: Text(edit)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: edit == null
                        ? OutlinedButton(
                            key: Key('${keyPrefix}No'), onPressed: () => Navigator.of(sheet).pop('no'), child: Text(no))
                        : KeyedSubtree(
                            key: Key('${keyPrefix}Stop'),
                            child: OutlinedButton(
                                key: Key('${keyPrefix}No'), onPressed: () => Navigator.of(sheet).pop('no'), child: Text(no)),
                          ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      );

  // ------------------------------------------------------------------ a person of the team

  Future<void> _tapWorker(AskodoxJson w) async {
    final te = _te;
    final user = '${w['user']}';
    final name = '${w['name'] ?? ''}';
    final phone = '${w['phone'] ?? ''}';
    final joined = w['status'] == 'joined';
    final people = _can('members');
    final works = _teamWorks(w['work_types'], te);
    final ticks = <String, bool>{for (final e in askodoxPosMap(w['checks']).entries) e.key: e.value == true};
    final suggested = askodoxPosList(w['suggested_checks']);
    final posts = [for (final p in _postings) if ('${p['worker']}' == user) p];
    const big = Size(140, 54);
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                Text(
                    [
                      if (works.isNotEmpty) works,
                      (te ? askodoxHowMany(w['jobs'] ?? 0, 'పని', 'పనులు') : askodoxFill('{0} jobs', [w['jobs'] ?? 0])),
                      if (w['rating'] != null) '${w['rating']} ⭐',
                    ].join(' · '),
                    style: TextStyle(color: askodoxStepMuted)),
                const SizedBox(height: 8),
                AskodoxStepPill(
                    joined
                        ? (askodoxWords(te, 'మీ టీమ్‌లో చేరారు', 'Joined your team'))
                        : (askodoxWords(te, 'అడిగాం — ఒప్పుకుంటేనే చేరతారు', 'Asked — they join only if they accept')),
                    kind: joined ? 'good' : 'warn'),
                if ('${w['asks'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('${askodoxWords(te, 'మీరు అడిగింది', 'You asked')}: ${w['asks']}',
                        style: TextStyle(color: askodoxStepMuted)),
                  ),
                const SizedBox(height: 14),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  if (phone.isNotEmpty)
                    FilledButton.icon(
                      key: Key('askodoxTeamStepsCall-$user'),
                      style: FilledButton.styleFrom(minimumSize: big),
                      icon: const Icon(Icons.call_rounded),
                      label: Text(askodoxWords(te, 'కాల్', 'Call')),
                      onPressed: () => Navigator.pop(ctx, 'call'),
                    ),
                  if (joined && people)
                    OutlinedButton.icon(
                      key: Key('askodoxTeamDocs-$user'),
                      style: OutlinedButton.styleFrom(minimumSize: big),
                      icon: const Icon(Icons.lock_open_rounded),
                      label: Text(askodoxWords(te, 'పత్రాలు (వాళ్ళ కోడ్)', 'Documents (their code)')),
                      onPressed: () => Navigator.pop(ctx, 'docs'),
                    ),
                  if (joined && people)
                    OutlinedButton.icon(
                      key: Key('askodoxTeamPost-$user'),
                      style: OutlinedButton.styleFrom(minimumSize: big),
                      icon: const Icon(Icons.place_rounded),
                      label: Text(askodoxWords(te, 'నెలవారీ పోస్టింగ్', 'Monthly duty posting')),
                      onPressed: () => Navigator.pop(ctx, 'post'),
                    ),
                ]),
                if (posts.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(askodoxWords(te, 'ఈ నెల పోస్టింగ్', 'Posted this month'),
                      style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInk)),
                  for (final p in posts)
                    Text(
                      '${p['site']} · ${p['shift'] == 'night' ? (te ? 'రాత్రి' : 'night') : (te ? 'పగలు' : 'day')} · '
                      '${askodoxWords(te, 'వచ్చిన రోజులు', 'days present')} ${askodoxPosList(p['days_present']).length}',
                      key: Key('askodoxTeamPosting-${p['id']}'),
                    ),
                ],
                if (people && suggested.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(askodoxWords(te, 'మీరు చూసినవి టిక్ పెట్టండి', 'Tick what you have checked'),
                      style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInk)),
                  for (final c in suggested)
                    CheckboxListTile(
                      key: Key('askodoxTeamCheck-$user-${c['key']}'),
                      contentPadding: EdgeInsets.zero,
                      value: ticks['${c['key']}'] == true,
                      title: Text(te ? '${c['te']}' : '${c['en']}'),
                      onChanged: (v) {
                        setSheet(() => ticks['${c['key']}'] = v == true);
                        unawaited(_saveTicks(user, Map.of(ticks)));
                      },
                    ),
                ],
                if (people) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    key: Key('askodoxTeamRemove-$user'),
                    style: TextButton.styleFrom(foregroundColor: askodoxStepBad),
                    onPressed: () => Navigator.pop(ctx, 'remove'),
                    child: Text(joined
                        ? (askodoxWords(te, 'టీమ్ నుంచి తీసేయి', 'Remove from the team'))
                        : (askodoxWords(te, 'అడగడం వెనక్కి తీసుకో', 'Take back the request'))),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'call':
        unawaited(launchUrl(Uri(scheme: 'tel', path: phone), mode: LaunchMode.externalApplication));
      case 'docs':
        await _openDocs(user, name);
      case 'post':
        await _post(user, name);
      case 'remove':
        await _remove(w);
    }
  }

  Future<void> _saveTicks(String worker, Map<String, bool> ticks) async {
    try {
      await _repo.setWorkerChecks(_id, worker, ticks);
    } on AskodoxPosException catch (e) {
      _fail(e);
    }
    await _load();
  }

  /// Remove a team member (or take back an ask): అవును / సరిచెయ్యి (back to their sheet) / కాదు (nothing changes).
  Future<void> _remove(AskodoxJson w) async {
    final te = _te;
    final name = '${w['name'] ?? ''}';
    final joined = w['status'] == 'joined';
    final answer = await _askYesNoStop(
      keyPrefix: 'askodoxTeamRemove',
      title: joined
          ? (te ? '$nameని టీమ్ నుంచి తీసేయాలా?' : askodoxFill('Remove {0} from your team?', [name]))
          : (te ? '$nameని అడగడం వెనక్కి తీసుకోవాలా?' : askodoxFill('Take back the request to {0}?', [name])),
      body: askodoxWords(te, 'మీ పనులు, ఆర్డర్లు ఇక వాళ్ళకి రావు. పాత లెక్కలు మీ దగ్గరే ఉంటాయి.', 'Your work and orders stop going to them. Old records stay with you.'),
      yes: joined ? (askodoxWords(te, 'అవును, తీసేయి', 'Yes, remove')) : (askodoxWords(te, 'అవును, వెనక్కి తీసుకో', 'Yes, take it back')),
      edit: askodoxWords(te, 'సరిచెయ్యి, వెనక్కి', 'Change, go back'),
      no: askodoxWords(te, 'కాదు', 'No'),
    );
    if (!mounted) return;
    if (answer == 'edit') return _tapWorker(w);
    if (answer != 'yes') return;
    try {
      await _repo.removeWorker(_id, '${w['user']}');
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'తీసేశాం ✓', 'Removed ✓'));
    } on AskodoxPosException catch (e) {
      _fail(e);
    }
    await _load();
  }

  /// The worker's documents: only with THEIR one-time 6-digit code, view only (no save / share), 10 minutes.
  Future<void> _openDocs(String worker, String name) async {
    final te = _te;
    var code = '';
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(te ? '$name చెప్పే 6 అంకెల కోడ్' : askodoxFill("{0}'s 6-digit code", [name]),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 4),
              Text(
                  askodoxWords(te, 'వాళ్ళ ASKODOX "నా పని" పేజీలో కోడ్ వస్తుంది. ఒక్కసారే పనిచేస్తుంది; 10 నిమిషాలు చూడటానికి మాత్రమే — సేవ్ / షేర్ లేదు.', 'They get it on their ASKODOX "My work" page. It works once; you can only look, for 10 minutes — no save, no share.'),
                  style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('askodoxTeamDocsCode'),
                initialValue: '',
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 4),
                decoration: const InputDecoration(border: OutlineInputBorder()),
                onChanged: (v) => code = v,
              ),
              SizedBox(
                height: 54,
                child: FilledButton(
                  key: const Key('askodoxTeamDocsView'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: () => Navigator.of(sheet).pop(true),
                  child: Text(askodoxWords(te, 'చూడు', 'View'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (go != true || code.trim().isEmpty || !mounted) return;
    try {
      final opened = await _repo.openWorkerDocs(_id, worker, code.trim());
      final pages = <(String, Widget)>[];
      for (final d in askodoxPosList(opened['docs'])) {
        final img = await _repo.workerDoc(_id, worker, '${d['id']}');
        pages.add((_teamDocName('${d['kind']}', te), Image.memory(base64Decode('${img['image_base64'] ?? ''}'))));
      }
      if (!mounted) return;
      // View only: shown here, no save / share button; the code works once and the view ends in 10 minutes.
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AskodoxStepScaffold(
          key: const Key('askodoxTeamDocsPage'),
          title: askodoxWords(te, 'చూడటానికి మాత్రమే', 'View only'),
          sub: name,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            if (pages.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(te ? '$name ఇంకా పత్రాలు పెట్టలేదు.' : askodoxFill('{0} has not added documents yet.', [name]),
                    textAlign: TextAlign.center),
              ),
            for (final (title, picture) in pages) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(title, style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepInk)),
              ),
              picture,
            ],
          ]),
        ),
      ));
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      askodoxPosSnack(
          context,
          e.code == 'code'
              ? (te ? 'కోడ్ తప్పు లేదా పాతది. $nameని కొత్త కోడ్ అడగండి.' : askodoxFill('Wrong or old code. Ask {0} for a new one.', [name]))
              : e.message(te));
    } on FormatException {
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'పత్రం తెరవలేకపోయాం.', 'Could not open the document.'));
    }
  }

  /// A monthly posting to a site: the worker marks attendance there with a live face check; you see the days here.
  Future<void> _post(String worker, String name) async {
    final te = _te;
    var site = '';
    var shift = 'day';
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(te ? '$name నెలవారీ పోస్టింగ్' : askodoxFill('Monthly duty posting for {0}', [name]),
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                const SizedBox(height: 4),
                Text(
                    askodoxWords(te, 'ఈ నెల ఈ సైట్‌లో పని. వాళ్ళు అక్కడ ముఖం చూపించి హాజరు వేస్తారు; ఆ రోజులు మీకు ఇక్కడ కనిపిస్తాయి.', 'Work at this site this month. They mark attendance there with a live face check; you see the days here.'),
                    style: TextStyle(color: askodoxStepMuted)),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('askodoxTeamPostSite'),
                  initialValue: '',
                  maxLength: 80,
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(), labelText: askodoxWords(te, 'సైట్ / కంపెనీ', 'Site / company')),
                  onChanged: (v) => setSheet(() => site = v),
                ),
                AskodoxStepToggle(
                  options: [('day', askodoxWords(te, 'పగలు', 'Daytime')), ('night', askodoxWords(te, 'రాత్రి', 'Night'))],
                  value: shift,
                  onChanged: (v) => setSheet(() => shift = v),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 54,
                  child: FilledButton(
                    key: const Key('askodoxTeamPostSave'),
                    style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                    onPressed: site.trim().isEmpty ? null : () => Navigator.of(sheet).pop(true),
                    child: Text(askodoxWords(te, 'ఈ నెల పెట్టు', 'Post for this month'),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    if (go != true || site.trim().isEmpty || !mounted) return;
    try {
      await _repo.addPosting(_id, {'worker': worker, 'site': site.trim(), 'shift': shift});
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'పోస్టింగ్ పెట్టాం ✓', 'Posted ✓'));
    } on AskodoxPosException catch (e) {
      _fail(e);
    }
    await _load();
  }

  // ------------------------------------------------------------------ a customer's order

  Future<void> _tapOrder(AskodoxJson o) async {
    final te = _te;
    final status = '${o['status']}';
    final sell = _can('sell');
    final team = [for (final w in askodoxPosList(_data?['team'])) if (w['status'] == 'joined') w];
    final share = askodoxPosInt(o['share_paise']);
    final price = askodoxPosInt(o['price_paise']);
    final worker = '${o['worker_name'] ?? ''}';
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${o['label'] ?? ''} ${(te ? o['work_te'] : askodoxInWords(o['work_en'])) ?? ''}'.trim(),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              Text(
                  [
                    for (final k in const ['place', 'at_text', 'details'])
                      if ('${o[k] ?? ''}'.trim().isNotEmpty) '${o[k]}'.trim(),
                    if (price > 0) askodoxStepRupees(price),
                  ].join(' · '),
                  style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 8),
              AskodoxStepPill('${_teamOrderStatus(status, te)}${worker.isNotEmpty ? ' · $worker' : ''}',
                  kind: switch (status) { 'open' => 'warn', 'done' => 'good', _ => 'info' }),
              if (o['taken_by'] == 'worker')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(askodoxWords(te, 'పని వాళ్ళే ఒప్పుకున్నారు. డబ్బు క్యాష్, వాళ్ళ దగ్గరే.', 'The worker accepted it directly — the money is in cash, with the worker.')),
                )
              else if (o['taken_by'] == 'authority' && '${o['money_mode'] ?? ''}'.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${askodoxWords(te, 'డబ్బు', 'Money')}: ${_teamMoneyName('${o['money_mode']}', te)}'),
                ),
              for (final c in askodoxPosList(o['complaints']))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      '⚠ ${c['text']}${'${c['reply'] ?? ''}'.isNotEmpty ? '\n${askodoxWords(te, 'మీ జవాబు', 'Your reply')}: ${c['reply']}' : ''}',
                      style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w700)),
                ),
              if (status == 'open' && sell) ...[
                const SizedBox(height: 14),
                Text(askodoxWords(te, 'ఎవరికి ఇవ్వాలి?', 'Give it to'),
                    style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInk)),
                const SizedBox(height: 6),
                if (team.isEmpty)
                  Text(askodoxWords(te, 'మీ టీమ్‌లో ఇంకా ఎవరూ చేరలేదు.', 'Nobody has joined your team yet.'),
                      key: const Key('askodoxTeamStepsAssignNobody')),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final w in team)
                    OutlinedButton.icon(
                      key: Key('askodoxTeamStepsAssign-${w['user']}'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(120, 52)),
                      icon: const Icon(Icons.person_add_alt_1_rounded),
                      label: Text('${w['name']}'),
                      onPressed: () => Navigator.pop(ctx, 'assign:${w['user']}'),
                    ),
                ]),
              ],
              if (status == 'done' && share == 0 && sell) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 54,
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('askodoxTeamStepsShare'),
                    style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                    icon: const Icon(Icons.currency_rupee_rounded),
                    label: Text(askodoxWords(te, 'వాళ్ళకి ఇచ్చింది రాయి', 'Write what you paid them')),
                    onPressed: () => Navigator.pop(ctx, 'share'),
                  ),
                ),
              ],
              if (share > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(te
                      ? '${askodoxStepRupees(share)} ఇచ్చారు — ${o['share_ack'] == true ? 'వాళ్ళు అందిందని చెప్పారు ✓' : 'వాళ్ళు ఇంకా చెప్పలేదు'}'
                      : askodoxFill('You gave {0} — {1}', [askodoxStepRupees(share), o['share_ack'] == true ? askodoxWordsFor('they said received ✓') : askodoxWordsFor('not confirmed yet')])),
                ),
            ]),
          ),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 'share') return _share(o);
    if (pick.startsWith('assign:')) return _assign('${o['id']}', pick.substring(7));
  }

  /// Give an open order to a team member. Work inside a home without police verification ticked asks once (yes / no).
  Future<void> _assign(String orderId, String worker) async {
    final te = _te;
    final given = askodoxWords(te, 'ఇచ్చాం ✓ — వాళ్ళకి మెసేజ్ వెళ్ళింది', 'Given ✓ — they got a message');
    try {
      await _repo.assignWorkOrder(_id, orderId, worker);
      if (mounted) askodoxPosSnack(context, given);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.code != 'home_entry') {
        _fail(e);
      } else {
        final go = await _askYesNoStop(
          keyPrefix: 'askodoxTeamStepsHome',
          title: askodoxWords(te, 'ఇంటి లోపల పని', 'Work inside a home'),
          body: askodoxWords(te, 'ఈ పని ఇంటి లోపల. ఈ వ్యక్తికి పోలీస్ వెరిఫికేషన్ టిక్ లేదు. అయినా పంపాలా?', 'This work is inside a home and police verification is not ticked for this person. Send anyway?'),
          yes: askodoxWords(te, 'అవును, పంపు', 'Yes, send'),
          no: askodoxWords(te, 'వద్దు', 'No'),
        );
        if (go == 'yes' && mounted) {
          try {
            await _repo.assignWorkOrder(_id, orderId, worker, money: 'confirm_home');
            if (mounted) askodoxPosSnack(context, given);
          } on AskodoxPosException catch (e) {
            _fail(e);
          }
        }
      }
    }
    await _load();
  }

  /// "#32: I gave Lakshmi ₹X" -- a record only (no money moves through ASKODOX); the worker is asked "received?".
  Future<void> _share(AskodoxJson o) async {
    final te = _te;
    final name = '${o['worker_name'] ?? ''}';
    var paise = 0;
    while (true) {
      if (!mounted) return;
      final got = await askodoxAskAmount(context,
          title: te ? '$nameకి ఎంత ఇచ్చారు? (రికార్డ్ మాత్రమే)' : askodoxFill('How much did you give {0}? (record only)', [name]),
          initialPaise: paise);
      if (got == null || got <= 0 || !mounted) return;
      paise = got;
      final answer = await _askYesNoStop(
        keyPrefix: 'askodoxTeamStepsShare',
        title: askodoxWords(te, 'ఇది రాయాలా?', 'Write this down?'),
        body: te
            ? '${o['label']}: $nameకి ${askodoxStepRupees(paise)} ఇచ్చారు.\nఇది రికార్డ్ మాత్రమే — ASKODOX ద్వారా డబ్బు వెళ్ళదు. "అందిందా?" అని వాళ్ళని అడుగుతాం.'
            : askodoxFill('{0}: you gave {1} {2}.\nA record only — no money moves through ASKODOX. We ask them "received?".', [o['label'], name, askodoxStepRupees(paise)]),
        yes: askodoxWords(te, 'అవును, రాయి', 'Yes, write it'),
        edit: askodoxWords(te, 'సరిచెయ్యి, మొత్తం మార్చు', 'Change the amount'),
        no: askodoxWords(te, 'కాదు', 'No'),
      );
      if (answer == 'edit') continue;
      if (answer != 'yes' || !mounted) return;
      try {
        await _repo.recordWorkShare(_id, '${o['id']}', paise);
        if (mounted) askodoxPosSnack(context, askodoxWords(te, 'రాశాం ✓', 'Written ✓'));
      } on AskodoxPosException catch (e) {
        _fail(e);
      }
      await _load();
      return;
    }
  }

  // ------------------------------------------------------------------ find workers: 1 who -> 2 ask -> 3 asked

  void _startFind() {
    setState(() {
      _flow = 'find';
      _step = 1;
      _card = null;
      _cardSearch.clear();
    });
    if (_data?['can_browse'] == true) unawaited(_loadCards());
  }

  Future<void> _invite() async {
    final c = _card;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _repo.inviteWorker(_id, '${c['user']}', _asks.text.trim());
      if (!mounted) return;
      setState(() {
        _step = 3;
        _cards = [for (final x in _cards ?? const <AskodoxJson>[]) if (x['user'] != c['user']) x];
      });
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _cardLine(AskodoxJson c, bool te) => [
        _teamWorks(c['work_types'], te),
        '${c['town'] ?? ''}',
        if (c['km_away'] != null) '${c['km_away']} km',
        (te ? askodoxHowMany(c['jobs'] ?? 0, 'పని', 'పనులు') : askodoxFill('{0} jobs', [c['jobs'] ?? 0])),
      ].where((x) => x.isNotEmpty).join(' · ');

  String _cardName(AskodoxJson c, bool te) =>
      '${c['name'] ?? ''}${c['badge'] == true ? (askodoxWords(te, ' · స్వతంత్రుడు', ' · Independent')) : ''}';

  Widget _find(String title) {
    final te = _te;
    final data = _data ?? const <String, Object?>{};
    final card = _card;
    if (_step == 2 && card != null) {
      return AskodoxStepScaffold(
        key: const Key('askodoxTeamStepsFind2'),
        title: title,
        step: 2,
        question: te ? '${card['name']}ని మీ టీమ్‌లోకి అడగాలా?' : askodoxFill('Ask {0} to join your team?', [card['name']]),
        hint: askodoxWords(te, 'వాళ్ళు ఒప్పుకుంటేనే చేరతారు. చేరాకే వాళ్ళ ఫోన్ నంబర్ మీకు కనిపిస్తుంది.', 'They join only if they say yes. Their phone number shows only after they join.'),
        onBack: () => setState(() => _step = 1),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          AskodoxStepPersonRow(
            name: _cardName(card, te),
            sub: _cardLine(card, te),
            amount: card['rating'] != null ? '${card['rating']}⭐' : '',
            amountColor: askodoxStepInk,
            onTap: () {},
          ),
          if ('${data['adding_note'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_teamHalf(data['adding_note'], te),
                  key: const Key('askodoxTeamStepsAddingNote'), style: TextStyle(fontSize: 12.5, color: askodoxStepWarn)),
            ),
          TextField(
            key: const Key('askodoxTeamStepsAsks'),
            controller: _asks,
            maxLength: 300,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: askodoxWords(te, 'వాళ్ళని ఏం అడుగుతున్నారు? (కావాలంటే)', 'What do you ask of them? (optional)'),
              hintText: askodoxWords(te, 'ఉదా: రాత్రి షిఫ్ట్, సొంత బైక్', 'e.g. night shift, own bike'),
            ),
          ),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('askodoxTeamStepsInviteEdit'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: () => setState(() => _step = 1),
                child: Text(askodoxWords(te, 'సరిచెయ్యి, వేరేవాళ్ళు', 'Change, someone else')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: KeyedSubtree(
                key: const Key('askodoxTeamStepsInviteStop'),
                child: OutlinedButton(
                  key: const Key('askodoxTeamStepsInviteNo'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () => setState(() => _flow = ''),
                  child: Text(askodoxWords(te, 'కాదు', 'No')),
                ),
              ),
            ),
          ]),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: Key('askodoxWorkerInvite-${card['user']}'),
          label: askodoxWords(te, 'అవును, అడుగు', 'Yes, ask them'),
          icon: Icons.person_add_alt_1_rounded,
          busy: _busy,
          onPressed: _invite,
        ),
      );
    }
    if (_step == 3 && card != null) {
      return AskodoxStepScaffold(
        key: const Key('askodoxTeamStepsFind3'),
        title: title,
        step: 3,
        onBack: () => setState(() => _flow = ''),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 22),
          AskodoxStepBigNumber('${card['name']}', label: askodoxWords(te, 'చేరమని అడిగాం', 'Asked to join'), size: 32),
          const SizedBox(height: 10),
          Text(
              askodoxWords(te, 'ఒప్పుకుంటే మీకు మెసేజ్ వస్తుంది; అప్పుడు మీ టీమ్‌లో కనిపిస్తారు.', 'You get a message when they accept; then they show in your team.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: askodoxStepMuted)),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxTeamStepsFindAnother'),
          label: askodoxWords(te, 'ఇంకొకరిని అడుగు', 'Ask another'),
          icon: Icons.add_rounded,
          onPressed: () => setState(() {
            _step = 1;
            _card = null;
          }),
        ),
      );
    }
    final canBrowse = data['can_browse'] == true;
    final cards = _cards;
    final q = _cardSearch.text.trim().toLowerCase();
    final shown = [
      for (final c in cards ?? const <AskodoxJson>[])
        if (q.isEmpty ||
            '${c['name']} ${_teamWorks(c['work_types'], true)} ${_teamWorks(c['work_types'], false)} ${c['town'] ?? ''}'
                .toLowerCase()
                .contains(q))
          c,
    ];
    final Widget body;
    if (!canBrowse) {
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        Text(
            askodoxWords(te, 'GST లేదా Udyam నంబర్ ఉన్న బిజినెస్‌లే కొత్త పని వాళ్ళను చూడగలవు. మీ సిబ్బందిని స్టాఫ్ పేజీలో ఫోన్ నంబర్‌తో చేర్చుకోవచ్చు.', 'Only businesses with a GST or Udyam number can find new workers. Add your own staff by phone on the Staff page.'),
            key: const Key('askodoxTeamStepsGate'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
        const SizedBox(height: 10),
        Text('${data['udyam_help'] ?? ''}', style: TextStyle(color: askodoxStepGreen)),
        const SizedBox(height: 16),
        if (_owner) ...[
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              key: const Key('askodoxTeamStepsGateRegister'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
              icon: const Icon(Icons.badge_rounded),
              label: Text(askodoxWords(te, 'GST / Udyam నంబర్ పెట్టు', 'Add the GST / Udyam number')),
              onPressed: _startReg,
            ),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          height: 54,
          child: OutlinedButton(
            key: const Key('askodoxTeamStepsGateStaff'),
            onPressed: () => context.push('/pos/$_id/staff'),
            child: Text(askodoxWords(te, 'స్టాఫ్ పేజీ', 'Staff page')),
          ),
        ),
      ]);
    } else if (cards == null) {
      body = _cardsError != null
          ? AskodoxPosError(error: _cardsError!, onRetry: _loadCards)
          : const AskodoxPageLoading();
    } else {
      body = RefreshIndicator(
        onRefresh: _loadCards,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          if (cards.length > 4) ...[
            AskodoxStepSearch(
              fieldKey: const Key('askodoxTeamStepsFindSearch'),
              controller: _cardSearch,
              hint: askodoxWords(te, 'పేరు / పని / ఊరు', 'Name / work / town'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
          ],
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(askodoxWords(te, 'మీ ఏరియాలో ఇంకా కార్డులు లేవు', 'No cards in your area yet'),
                  key: const Key('askodoxTeamStepsFindNone'), textAlign: TextAlign.center),
            ),
          for (final c in shown)
            AskodoxStepPersonRow(
              key: Key('askodoxWorkerCard-${c['user']}'),
              name: _cardName(c, te),
              sub: _cardLine(c, te),
              amount: c['rating'] != null ? '${c['rating']}⭐' : '',
              amountColor: askodoxStepInk,
              onTap: () => setState(() {
                _card = c;
                _asks.clear();
                _step = 2;
              }),
            ),
        ]),
      );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxTeamStepsFind1'),
      title: title,
      step: 1,
      question: askodoxWords(te, 'ఎవరిని చేర్చుకోవాలి?', 'Who do you want in your team?'),
      hint: canBrowse
          ? (askodoxWords(te, 'మీ ఏరియాలో, మీ పనికి సరిపోయే వాళ్ళు. ఫోన్ నంబర్ చేరాకే.', 'People in your area for your kind of work. Phone numbers only after they join.'))
          : null,
      onBack: () => setState(() => _flow = ''),
      body: body,
    );
  }

  // ------------------------------------------------------------------ registration (owner): 1 number -> 2 money -> 3 prices

  void _startReg() {
    final data = _data;
    if (data == null) return;
    final a = askodoxPosMap(data['authority']);
    _gst.text = '${a['gstin'] ?? ''}';
    _udyam.text = '${a['udyam'] ?? ''}';
    _address.text = '${a['address'] ?? ''}';
    for (final t in askodoxPosList(data['work_types'])) {
      _prices.putIfAbsent('${t['key']}', TextEditingController.new).text =
          t['price_paise'] == null ? '' : '${askodoxPosInt(t['price_paise']) ~/ 100}';
    }
    final money = '${a['assigned_money'] ?? ''}';
    setState(() {
      _agency = a['agency'] == 1 || a['agency'] == true;
      _money = const ['cash', 'upi', 'both'].contains(money) ? money : 'cash';
      _flow = 'reg';
      _step = 1;
    });
  }

  String _regProblem(AskodoxPosException e, bool te) => switch (e.code) {
        'gstin' => askodoxWords(te, 'GST నంబర్ తప్పుగా ఉంది. 15 అక్షరాలు / అంకెలు చూడండి.', 'The GST number looks wrong. Check the 15 letters / digits.'),
        'udyam' => askodoxWords(te, 'Udyam నంబర్ తప్పుగా ఉంది (UDYAM-AP-00-0000000).', 'The Udyam number looks wrong (UDYAM-AP-00-0000000).'),
        'address' => askodoxWords(te, 'సర్టిఫికేట్‌లోని అడ్రస్ రాయండి.', 'Write the address on the certificate.'),
        _ => e.message(te),
      };

  Future<void> _saveReg() async {
    if (_busy) return;
    final te = _te;
    final types = askodoxPosList(_data?['work_types']);
    final prices = <String, int>{
      for (final e in _prices.entries)
        if (int.tryParse(e.value.text.trim()) != null) e.key: int.parse(e.value.text.trim()) * 100,
    };
    final gst = _gst.text.trim().toUpperCase();
    final udyam = _udyam.text.trim().toUpperCase();
    final address = _address.text.trim();
    final lines = [
      if (gst.isNotEmpty)
        'GST: $gst'
      else if (udyam.isNotEmpty)
        'Udyam: $udyam'
      else
        (askodoxWords(te, 'GST / Udyam లేదు (చిన్న షాప్)', 'No GST / Udyam (small shop)')),
      if (address.isNotEmpty) '${askodoxWords(te, 'అడ్రస్', 'Address')}: $address',
      '${askodoxWords(te, 'మీరు ఇచ్చే ఆర్డర్ల డబ్బు', 'Money for the orders you give')}: ${_teamMoneyName(_money, te)}',
      if (_agency) askodoxWords(te, 'మ్యాన్‌పవర్ / HR: అవును', 'Manpower / HR: yes'),
      for (final t in types)
        if (prices.containsKey('${t['key']}'))
          '${_teamWorks([t], te)}: ${askodoxStepRupees(prices['${t['key']}']!)}',
    ];
    final answer = await _askYesNoStop(
      keyPrefix: 'askodoxAuthoritySave',
      title: askodoxWords(te, 'ఇలా సేవ్ చేయాలా?', 'Save this?'),
      body: '${lines.join('\n')}\n\n${askodoxWords(te, 'కస్టమర్లు ఈ ధరలు చూస్తారు.', 'Customers see these prices.')}',
      yes: askodoxWords(te, 'అవును, సేవ్', 'Yes, save'),
      edit: askodoxWords(te, 'సరిచెయ్యి, ఇంకా మారుస్తా', 'Change, keep changing'),
      no: askodoxWords(te, 'కాదు, పాతదే ఉంచు', 'No, keep the old one'),
    );
    if (!mounted) return;
    if (answer == 'no') {
      setState(() => _flow = '');
      return;
    }
    if (answer != 'yes') return;
    setState(() => _busy = true);
    try {
      await _repo.setWorkforce(_id, {
        'gstin': gst,
        'udyam': udyam,
        'address': address,
        'agency': _agency,
        'assigned_money': _money,
        'prices': prices,
      });
      await _load();
      if (!mounted) return;
      setState(() => _flow = '');
      askodoxPosSnack(context, askodoxWords(te, 'సేవ్ అయింది ✓', 'Saved ✓'));
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      askodoxPosSnack(context, _regProblem(e, te));
      if (const ['gstin', 'udyam', 'address'].contains(e.code)) setState(() => _step = 1);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _reg(String title) {
    final te = _te;
    final data = _data ?? const <String, Object?>{};
    InputDecoration look(String label, {String? helper}) =>
        InputDecoration(labelText: label, helperText: helper, border: const OutlineInputBorder());
    switch (_step) {
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxTeamStepsReg2'),
          title: title,
          step: 2,
          question: askodoxWords(te, 'మీరు ఇచ్చే ఆర్డర్ల డబ్బు ఎలా?', 'How is money handled for the orders YOU give?'),
          hint: askodoxWords(te, 'పని వాళ్ళే ఒప్పుకున్న ఆర్డర్ = ఎప్పుడూ క్యాష్, వాళ్ళ దగ్గర.', 'An order the worker takes on their own = always cash, and it stays with them.'),
          onBack: () => setState(() => _step = 1),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            for (final (money, icon, colour, sub) in [
              ('cash', Icons.payments_rounded, askodoxStepGreen, askodoxWords(te, 'కస్టమర్ పని వాళ్ళకి క్యాష్ ఇస్తారు', 'The customer pays the worker in cash')),
              ('upi', Icons.qr_code_2_rounded, askodoxStepInfo, askodoxWords(te, 'కస్టమర్ మీ UPI కి కడతారు', 'The customer pays your UPI')),
              ('both', Icons.handshake_rounded, askodoxStepWarn, askodoxWords(te, 'క్యాష్ లేదా మీ UPI', 'Cash or your UPI')),
            ]) ...[
              AskodoxStepChoice(
                key: Key('askodoxAuthorityMoney-$money'),
                icon: icon,
                color: colour,
                title: _teamMoneyName(money, te),
                sub: sub,
                selected: _money == money,
                onTap: () => setState(() => _money = money),
              ),
              const SizedBox(height: 10),
            ],
            CheckboxListTile(
              key: const Key('askodoxAuthorityAgency'),
              contentPadding: EdgeInsets.zero,
              value: _agency,
              onChanged: (v) => setState(() => _agency = v == true),
              title: Text(askodoxWords(te, 'మ్యాన్‌పవర్ / HR (అన్ని రకాల పనులు)', 'Manpower / HR (every kind of work)')),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxTeamStepsRegNext2'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward_rounded,
            onPressed: () => setState(() => _step = 3),
          ),
        );
      case 3:
        final types = askodoxPosList(data['work_types']);
        final a = askodoxPosMap(data['authority']);
        final savedAgency = a['agency'] == 1 || a['agency'] == true;
        return AskodoxStepScaffold(
          key: const Key('askodoxTeamStepsReg3'),
          title: title,
          step: 3,
          question: askodoxWords(te, 'మీ ధరలు (కస్టమర్‌కి కనిపిస్తాయి)', 'Your prices (customers see them)'),
          onBack: () => setState(() => _step = 2),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            if (types.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(askodoxWords(te, 'ఈ బిజినెస్‌కి ఇంకా పని రకాలు లేవు. మ్యాన్‌పవర్ / HR టిక్ పెట్టి సేవ్ చేసి మళ్ళీ రండి.', 'No kinds of work for this business yet. Tick Manpower / HR, save and come back.')),
              ),
            if (_agency != savedAgency)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                    askodoxWords(te, 'సేవ్ చేశాక మిగతా పని రకాల ధరలు ఇక్కడ పెట్టవచ్చు.', 'After saving, the prices of the other kinds of work can be set here.'),
                    style: TextStyle(color: askodoxStepMuted)),
              ),
            for (final t in types)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  key: Key('askodoxAuthorityPrice-${t['key']}'),
                  controller: _prices.putIfAbsent('${t['key']}', TextEditingController.new),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      labelText: _teamWorks([t], te), prefixText: '₹ ', border: const OutlineInputBorder()),
                ),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxAuthoritySave'),
            label: askodoxWords(te, 'సేవ్', 'Save'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: _saveReg,
          ),
        );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxTeamStepsReg1'),
      title: title,
      step: 1,
      question: askodoxWords(te, 'మీ GST లేదా Udyam నంబర్?', 'Your GST or Udyam number?'),
      hint: askodoxWords(te, 'ఏదో ఒకటి ఉంటేనే కొత్త పని వాళ్ళు కనిపిస్తారు. Udyam ఉచితం.', 'With one of them you can find new workers. Udyam is free.'),
      onBack: () => setState(() => _flow = ''),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        TextField(
          key: const Key('askodoxAuthorityGst'),
          controller: _gst,
          maxLength: 15,
          textCapitalization: TextCapitalization.characters,
          decoration: look(askodoxWords(te, 'GST నంబర్', 'GST number')),
        ),
        TextField(
          key: const Key('askodoxAuthorityUdyam'),
          controller: _udyam,
          maxLength: 25,
          textCapitalization: TextCapitalization.characters,
          decoration: look(askodoxWords(te, 'లేదా Udyam నంబర్', 'or Udyam number')),
        ),
        TextField(
          key: const Key('askodoxAuthorityAddress'),
          controller: _address,
          maxLength: 200,
          decoration: look(askodoxWords(te, 'సర్టిఫికేట్‌లోని అడ్రస్', 'Address on the certificate'),
              helper: askodoxWords(te, 'కస్టమర్ వచ్చి అడగగలిగే చోటు', 'Where a customer can come and ask')),
        ),
        const SizedBox(height: 6),
        Text('${data['udyam_help'] ?? ''}', style: TextStyle(color: askodoxStepGreen)),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxTeamStepsRegNext1'),
        label: askodoxWords(te, 'తర్వాత', 'Next'),
        icon: Icons.arrow_forward_rounded,
        onPressed: () {
          final hasNumber = _gst.text.trim().isNotEmpty || _udyam.text.trim().isNotEmpty;
          if (hasNumber && _address.text.trim().isEmpty) {
            askodoxPosSnack(context, askodoxWords(te, 'సర్టిఫికేట్‌లోని అడ్రస్ కూడా రాయండి.', 'Write the address on the certificate too.'));
            return;
          }
          setState(() => _step = 2);
        },
      ),
    );
  }

  // ------------------------------------------------------------------ the page

  List<Widget> _teamRows(bool te, List<AskodoxJson> team) => [
        AskodoxStepBigNumber('${team.length}', label: askodoxWords(te, 'మీ టీమ్‌లో', 'In your team'), size: 44),
        const SizedBox(height: 10),
        if (team.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(askodoxWords(te, 'ఇంకా ఎవరూ లేరు. కింద "కొత్తవాళ్ళని వెతుకు" నొక్కండి.', 'Nobody yet. Tap "Find workers" below.'),
                key: const Key('askodoxTeamStepsNone'), textAlign: TextAlign.center),
          ),
        for (final w in team)
          AskodoxStepPersonRow(
            key: Key('askodoxTeamStepsRow-${w['user']}'),
            name: '${w['name']}',
            sub: [
              w['status'] == 'joined' ? (askodoxWords(te, 'చేరారు', 'Joined')) : (askodoxWords(te, 'అడిగాం', 'Invited')),
              if (_teamWorks(w['work_types'], te).isNotEmpty) _teamWorks(w['work_types'], te),
              if (w['rating'] != null) '${w['rating']} ⭐',
            ].join(' · '),
            amount: '${w['jobs'] ?? 0}',
            amountColor: askodoxStepInk,
            onTap: () => unawaited(_tapWorker(w)),
          ),
      ];

  List<Widget> _orderRows(bool te, int waiting) => [
        AskodoxStepBigNumber('$waiting', label: askodoxWords(te, 'ఎవరికీ ఇవ్వని ఆర్డర్లు', 'Orders not given to anyone yet'), size: 44),
        const SizedBox(height: 10),
        if (_orders.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(askodoxWords(te, 'ఇంకా ఆర్డర్లు లేవు', 'No orders yet'),
                key: const Key('askodoxTeamStepsNoOrders'), textAlign: TextAlign.center),
          ),
        for (final o in _orders)
          AskodoxStepPersonRow(
            key: Key('askodoxAuthorityOrder-${o['id']}'),
            name: '${o['label'] ?? ''} ${(te ? o['work_te'] : askodoxInWords(o['work_en'])) ?? ''}'.trim(),
            sub: [
              if ('${o['place'] ?? ''}'.isNotEmpty) '${o['place']}',
              _teamOrderStatus('${o['status']}', te),
              if ('${o['worker_name'] ?? ''}'.isNotEmpty) '${o['worker_name']}',
              if (o['taken_by'] == 'worker') askodoxWords(te, 'క్యాష్ వాళ్ళ దగ్గర', 'cash with them'),
              for (final c in askodoxPosList(o['complaints'])) '⚠ ${c['text']}',
            ].join(' · '),
            amount: askodoxPosInt(o['price_paise']) > 0 ? askodoxStepRupees(askodoxPosInt(o['price_paise'])) : '',
            amountColor: o['status'] == 'open' ? askodoxStepWarn : askodoxStepInk,
            onTap: () => unawaited(_tapOrder(o)),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    ref.watch(askodoxPosBusinessProvider(_id)); // the role's permissions: the page redraws when they arrive
    final te = _te;
    final title = askodoxWords(te, 'పని వాళ్ళు & టీమ్', 'Workers & team');
    final data = _data;
    if (data != null && _flow == 'find') return _find(title);
    if (data != null && _flow == 'reg') return _reg(title);
    final team = askodoxPosList(data?['team']);
    final waiting = _orders.where((o) => o['status'] == 'open').length;
    final complaint = _orders.any((o) => askodoxPosList(o['complaints']).any((c) => c['status'] != 'closed'));
    final showOrders = data?['can_browse'] == true || _orders.isNotEmpty;
    final tab = showOrders ? _tab : 'team';
    return AskodoxStepScaffold(
      key: const Key('askodoxTeamSteps'),
      title: title,
      more: [
        if (_owner && data != null)
          AskodoxStepMore('askodoxTeamStepsRegistration', askodoxWords(te, 'రిజిస్ట్రేషన్ & మీ ధరలు (GST / Udyam)', 'Registration & your prices (GST / Udyam)'),
              Icons.badge_rounded, _startReg),
      ],
      body: _error != null && data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : data == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (showOrders) ...[
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        ChoiceChip(
                          key: const Key('askodoxTeamStepsTabTeam'),
                          selected: tab == 'team',
                          label: Text('${askodoxWords(te, 'టీమ్', 'Team')} (${team.length})'),
                          onSelected: (_) => setState(() => _tab = 'team'),
                        ),
                        ChoiceChip(
                          key: const Key('askodoxTeamStepsTabOrders'),
                          selected: tab == 'orders',
                          label: Text('${askodoxWords(te, 'ఆర్డర్లు', 'Orders')} ($waiting)${complaint ? ' ⚠' : ''}'),
                          onSelected: (_) => setState(() => _tab = 'orders'),
                        ),
                      ]),
                      const SizedBox(height: 8),
                    ],
                    if (tab == 'orders') ..._orderRows(te, waiting) else ..._teamRows(te, team),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxTeamStepsFind'),
        label: askodoxWords(te, 'కొత్తవాళ్ళని వెతుకు', 'Find workers'),
        icon: Icons.person_search_rounded,
        onPressed: data == null ? null : _startFind,
      ),
    );
  }
}
