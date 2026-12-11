import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../growth/data/growth_repository.dart' show AskodoxLead, growthRepositoryProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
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

/// Owner 2026-11-24 (3-step design, work pages batch 2): Customer list `/pos/:id/customers`, Enquiries
/// `/pos/:id/crm`, Workers & team `/pos/:id/team`. One number on top, one list in the middle, ONE big button at the
/// bottom; the old pages stay at `?full=1` (header ⋮). Today's post and Add an item were already one subject -> one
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
  List<AskodoxJson>? _list;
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
    _search.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await _repo.customers(widget.businessId);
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
          child: Text(te ? 'వ్యాపార కస్టమరా? (GSTIN, చిరునామా, బాకీ పరిమితి)' : 'Business customer? (GSTIN, address, credit limit)'),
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
            labelText: te ? 'GSTIN (B2B బిల్లు — రాష్ట్రం దాని నుండే)' : 'GSTIN (B2B bills — the State comes from it)'),
      ),
      if (_gstin.trim().isEmpty) ...[
        Text(te ? 'కస్టమర్ రాష్ట్రం (GSTIN లేకపోతే)' : "Customer's State (when no GSTIN)",
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final (code, tel, en) in askodoxGstStateChoices)
            ChoiceChip(
              key: Key('askodoxCustomersStepsState-$code'),
              visualDensity: VisualDensity.compact,
              label: Text(te ? tel : en),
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
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: te ? 'చిరునామా' : 'Address'),
      ),
      TextFormField(
        key: const Key('askodoxCustomersStepsLimit'),
        initialValue: _limit,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (v) => _limit = v,
        decoration: InputDecoration(
            border: const OutlineInputBorder(), labelText: te ? 'బాకీ పరిమితి ₹ (అవసరమైతే)' : 'Credit limit ₹ (if you like)'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = te ? 'కస్టమర్ల లిస్ట్' : 'Customers';
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxCustomersSteps1'),
          title: title,
          step: 1,
          question: te ? 'కస్టమర్ పేరు?' : 'Customer name?',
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
            label: te ? 'తర్వాత' : 'Next',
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
          question: te ? 'ఫోన్ నంబర్?' : 'Phone number?',
          onBack: () => setState(() => _step = 1),
          more: _more(),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            TextField(
              key: const Key('askodoxCustomersStepsPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(hintText: te ? 'ఐచ్ఛికం' : 'Optional', border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            _businessPart(te),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCustomersStepsSave'),
            label: te ? 'సేవ్ చేయి' : 'Save',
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
            AskodoxStepBigNumber(_made, label: te ? 'కస్టమర్ చేరారు' : 'Customer added', size: 32),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxCustomersStepsAnother'),
            label: te ? 'ఇంకొకరు' : 'Another',
            icon: Icons.add_rounded,
            onPressed: _start,
          ),
        );
    }
    final all = _list;
    final q = _search.text.trim().toLowerCase();
    final shown = all == null ? const <AskodoxJson>[] : [for (final c in all) if (q.isEmpty || '${c['name']}'.toLowerCase().contains(q)) c];
    final owed = all?.fold<int>(0, (s, c) => s + (askodoxPosInt(c['balance_paise']) > 0 ? askodoxPosInt(c['balance_paise']) : 0)) ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxCustomersSteps0'),
      title: title,
      more: _more(),
      body: _error != null && all == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : all == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(owed), label: te ? 'కస్టమర్ల నుంచి రావాల్సింది' : 'Customers owe you', size: 40),
                    const SizedBox(height: 10),
                    AskodoxCustomerSuggestions(businessId: widget.businessId, onSaved: _load),
                    AskodoxStepSearch(
                      fieldKey: const Key('askodoxCustomersStepsSearch'),
                      controller: _search,
                      hint: te ? 'పేరు వెతకండి' : 'Search a name',
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 6),
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(te ? 'కస్టమర్లు లేరు. కింద "కొత్త కస్టమర్" నొక్కండి.' : 'No customers. Tap "New customer" below.',
                            key: const Key('askodoxCustomersStepsNone'), textAlign: TextAlign.center),
                      ),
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
        label: te ? 'కొత్త కస్టమర్' : 'New customer',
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

  Future<void> _load() async {
    final view = _view;
    try {
      switch (view) {
        case 'today':
          final pipe = await _repo.crmPipeline(_id);
          final due = await _repo.crmFollowups(_id);
          // Customers' requests to this seller inside ASKODOX (their contact stays masked until accepted there).
          var requests = const <AskodoxLead>[];
          try {
            requests = await ref.read(growthRepositoryProvider).leads();
          } catch (_) {}
          if (mounted) {
            setState(() {
              _pipe = pipe;
              _due = due;
              _requests = requests;
            });
          }
        case 'quotations':
          final q = await _repo.crmQuotations(_id);
          if (mounted) setState(() => _quotes = q);
        case 'complaints':
          final c = await _repo.crmComplaints(_id, status: _allComplaints ? '' : 'active');
          if (mounted) setState(() => _complaints = c);
        case 'reports':
          final r = await _repo.crmReport(_id, _from, _to);
          if (mounted) setState(() => _report = r);
        default:
          final l = await _repo.crmLeads(_id, stage: _filter == 'all' ? '' : _filter, mine: _mine);
          if (mounted) setState(() => _leads = l);
      }
      if (mounted && view == _view) setState(() => _error = null);
    } catch (e) {
      if (mounted && view == _view) setState(() => _error = e);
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
              Text('${f['note']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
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
                    labelText: te ? 'ఏమైంది (నోట్)' : 'What happened (note)', border: const OutlineInputBorder()),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxCrmNextFollowup'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () async {
                  final when = await askodoxCrmPickWhen(sheet);
                  if (when != null) setInner(() => next = when);
                },
                icon: const Icon(Icons.event_repeat),
                label: Text(next == null ? (te ? 'మళ్ళీ ఫాలో-అప్ పెట్టండి' : 'Set the next follow-up') : askodoxCrmWhen(next)),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const Key('askodoxCrmFollowupDone'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(sheet, 'done'),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(te ? 'అయింది ✓' : 'Done ✓', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('askodoxCrmFollowupSkip'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => Navigator.pop(sheet, 'skipped'),
                    icon: const Icon(Icons.skip_next_outlined),
                    label: Text(te ? 'వదిలేయి' : 'Skip'),
                  ),
                ),
                if (f['lead_id'] != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('askodoxCrmFollowupLead'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () => Navigator.pop(sheet, 'lead'),
                      child: Text(te ? 'ఎంక్వైరీ తెరువు' : 'Open the enquiry'),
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
      if (mounted) askodoxPosSnack(context, te ? 'అయింది ✓' : 'Done ✓');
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
      askodoxPosSnack(context, _te ? 'అయింది ✓' : 'Done ✓');
      await _load();
    }
  }

  Widget _head(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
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
        chip('leads', te ? 'ఎంక్వైరీలు' : 'Enquiries'),
        chip('today', te ? 'ఈరోజు' : 'Today'),
        chip('quotations', te ? 'కొటేషన్లు' : 'Quotations'),
        chip('complaints', te ? 'ఫిర్యాదులు' : 'Complaints'),
        if (reports) chip('reports', te ? 'రిపోర్ట్స్' : 'Reports'),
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
      'open' => te ? 'తెరిచి ఉన్న ఎంక్వైరీలు' : 'Open enquiries',
      'all' => te ? 'అన్ని ఎంక్వైరీలు' : 'All enquiries',
      _ => askodoxCrmStageLabel(_filter, te),
    };
    return [
      AskodoxStepBigNumber('${shown.length}', label: label, size: 44),
      const SizedBox(height: 10),
      AskodoxStepSearch(
          fieldKey: const Key('askodoxCrmLeadSearch'),
          controller: _search,
          hint: te ? 'పేరు, ఫోన్, అవసరం వెతకండి' : 'Search name, phone, need',
          onChanged: (v) => setState(() => _q = v)),
      const SizedBox(height: 6),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          FilterChip(
              key: const Key('askodoxCrmMine'),
              label: Text(te ? 'నావి' : 'Mine'),
              selected: _mine,
              onSelected: (v) {
                setState(() => _mine = v);
                unawaited(_load());
              }),
          const SizedBox(width: 6),
          for (final f in ['open', ...askodoxCrmStages, 'all'])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: Key('askodoxCrmLeadsFilter-$f'),
                label: Text(f == 'open' ? (te ? 'ఓపెన్ అన్నీ' : 'All open') : f == 'all' ? (te ? 'అన్నీ' : 'Everything') : askodoxCrmStageLabel(f, te)),
                selected: _filter == f,
                onSelected: (_) => _go('leads', filter: f),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      if (shown.isEmpty)
        _none('askodoxEnquiriesStepsNone', te ? 'ఎంక్వైరీలు లేవు. కింద "కొత్త ఎంక్వైరీ" నొక్కండి.' : 'No enquiries. Tap "New enquiry" below.'),
      for (final l in shown)
        AskodoxStepPersonRow(
          key: Key('askodoxEnquiriesStepsRow-${l['id']}'),
          name: '${l['name']}',
          sub: [
            askodoxCrmStageLabel('${l['stage']}', te),
            if ('${l['need'] ?? ''}'.isNotEmpty) '${l['need']}',
            if (askodoxPosMap(l['next_followup']).isNotEmpty)
              '${askodoxPosMap(l['next_followup'])['overdue'] == true ? (te ? 'ఆలస్యం ఫాలో-అప్' : 'Late follow-up') : (te ? 'ఫాలో-అప్' : 'Follow-up')} '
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
      AskodoxStepBigNumber('${due.length}', label: te ? 'ఈరోజు ఫాలో-అప్‌లు (ఆలస్యం + ఈరోజు)' : 'Follow-ups due (late + today)', size: 44),
      const SizedBox(height: 10),
      AskodoxStepBlocks([
        (te ? 'ఓపెన్ విలువ' : 'Open value', askodoxPaise(askodoxPosInt(pipe['open_value_paise'])), askodoxStepGreen),
        (te ? 'ఆలస్యం' : 'Late', '${pipe['followups_overdue'] ?? 0}', askodoxStepBad),
        (te ? 'కొత్త ఎంక్వైరీలు' : 'New enquiries', '${pipe['new_enquiries'] ?? 0}', askodoxStepInfo),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
            te ? 'ఓపెన్ ఫిర్యాదులు ${pipe['complaints_active'] ?? 0}' : 'Open complaints ${pipe['complaints_active'] ?? 0}',
            key: const Key('askodoxCrmTodayComplaints'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      ),
      _head(te ? 'ఫాలో-అప్‌లు' : 'Follow-ups'),
      if (due.isEmpty) _none('askodoxCrmFollowupsNone', te ? 'ఈరోజు ఫాలో-అప్ ఏమీ లేదు.' : 'No follow-up due today.'),
      for (final f in due)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmFollowup-${f['id']}'),
          name: '${f['note']}',
          sub: '${askodoxCrmWhen(f['due_at'])} · ${f['lead_name'] ?? f['customer_name'] ?? f['complaint_subject'] ?? ''}',
          amount: f['overdue'] == true ? (te ? 'ఆలస్యం' : 'Late') : (te ? 'ఈరోజు' : 'Today'),
          amountColor: f['overdue'] == true ? askodoxStepBad : askodoxStepWarn,
          action: Icon(f['overdue'] == true ? Icons.alarm : Icons.event_note,
              color: f['overdue'] == true ? askodoxStepBad : askodoxStepWarn, size: 20),
          onTap: () => _followup(f),
        ),
      _head(te ? 'సేల్స్ పైప్‌లైన్ (నొక్కితే ఆ ఎంక్వైరీలు)' : 'Sales pipeline (tap to see them)'),
      for (final s in askodoxPosList(pipe['stages']))
        AskodoxStepPersonRow(
          key: Key('askodoxCrmStage-${s['stage']}'),
          name: askodoxCrmStageLabel('${s['stage']}', te),
          sub: te ? '${s['count'] ?? 0} ఎంక్వైరీలు' : '${s['count'] ?? 0} enquiries',
          amount: askodoxPaise(askodoxPosInt(s['value_paise'])),
          amountColor: askodoxStepInk,
          onTap: () => _go('leads', filter: '${s['stage']}'),
        ),
      if (_requests.isNotEmpty) ...[
        _head(te ? 'ASKODOX లో మీకు వచ్చిన requests' : 'Requests to you in ASKODOX'),
        for (final r in _requests.take(10))
          AskodoxStepPersonRow(
            key: Key('askodoxCrmRequest-${r.requestId}'),
            name: r.message,
            sub: te ? 'నొక్కితే ఎంక్వైరీగా సేవ్' : 'Tap to save it as an enquiry',
            amount: '',
            action: const Icon(Icons.mark_email_unread_outlined, color: askodoxStepInfo),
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
      AskodoxStepBigNumber('${open.length}', label: te ? 'జవాబు రావాల్సిన కొటేషన్లు' : 'Quotations waiting for an answer', size: 44),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('${te ? 'వాటి విలువ' : 'Worth'} ${askodoxPaise(openValue)} · ${te ? 'మొత్తం' : 'all'} ${quotes.length}',
            textAlign: TextAlign.center, style: const TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 10),
      if (quotes.isEmpty)
        _none('askodoxCrmQuotesNone',
            te ? 'ఇంకా కొటేషన్లు లేవు. బిల్లు స్క్రీన్‌లో ఐటమ్స్ వేసి "Quotation" నొక్కండి.' : 'No quotations yet. Add items on the bill screen, then "Quotation".'),
      for (final q in quotes)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmQuote-${q['draft_id']}'),
          name: '${q['title'] ?? (te ? 'కొటేషన్' : 'Quotation')}',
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
      AskodoxStepBigNumber('${items.length}', label: _allComplaints ? (te ? 'అన్ని ఫిర్యాదులు' : 'All complaints') : (te ? 'ఓపెన్ ఫిర్యాదులు' : 'Open complaints'), size: 44),
      const SizedBox(height: 10),
      AskodoxStepToggle(
        options: [('active', te ? 'ఓపెన్ ఉన్నవి' : 'Open'), ('all', te ? 'అన్నీ' : 'All')],
        value: _allComplaints ? 'all' : 'active',
        onChanged: (v) {
          setState(() {
            _allComplaints = v == 'all';
            _complaints = null;
          });
          unawaited(_load());
        },
      ),
      const SizedBox(height: 10),
      if (items.isEmpty) _none('askodoxCrmComplaintsNone', te ? 'ఫిర్యాదులు ఏమీ లేవు.' : 'No complaints.'),
      for (final c in items)
        AskodoxStepPersonRow(
          key: Key('askodoxCrmComplaint-${c['id']}'),
          name: '${c['subject']}',
          sub: '${c['name']} · ${askodoxCrmComplaintLabel('${c['status']}', te)}',
          amount: switch ('${c['priority']}') {
            'urgent' => te ? 'వెంటనే' : 'Urgent',
            'high' => te ? 'ఎక్కువ' : 'High',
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
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: askodoxStepInk)),
      const SizedBox(height: 10),
      AskodoxStepBlocks([
        (te ? 'Leads' : 'Leads', '${r['leads'] ?? 0}', askodoxStepInfo),
        (te ? 'Won' : 'Won', '${r['won'] ?? 0}', askodoxStepGreen),
        (te ? 'మారినవి' : 'Conversion', dash(r['conversion_pct'], '%'), askodoxStepInk),
      ]),
      const SizedBox(height: 8),
      AskodoxStepBlocks([
        (te ? 'అయిన ఫాలో-అప్‌లు' : 'Follow-ups done', '${fu['done'] ?? 0}', askodoxStepGreen),
        (te ? 'ఆలస్యం' : 'Late', '${fu['overdue'] ?? 0}', askodoxStepBad),
        (te ? 'Win కి రోజులు' : 'Days to win', dash(r['avg_days_to_win']), askodoxStepInk),
      ]),
      const SizedBox(height: 8),
      AskodoxStepBlocks([
        (te ? 'ఫిర్యాదులు (తీరినవి)' : 'Complaints solved', '${comp['solved'] ?? 0}/${comp['raised'] ?? 0}', askodoxStepWarn),
        (te ? 'తీర్చడానికి గంటలు' : 'Hours to solve', dash(comp['avg_hours_to_solve']), askodoxStepInk),
      ]),
      _head(te ? 'ఎక్కడ నుంచి వచ్చారు' : 'By source'),
      for (final s in askodoxPosList(r['by_source']))
        AskodoxStepPersonRow(
          name: askodoxCrmSourceLabel('${s['source']}', te),
          sub: '${s['leads']} leads · won ${s['won'] ?? 0}',
          amount: s['win_rate_pct'] == null ? '' : '${s['win_rate_pct']}%',
          amountColor: askodoxStepGreen,
          onTap: () {},
        ),
      if (askodoxPosList(r['lost_reasons']).isNotEmpty) ...[
        _head(te ? 'ఎందుకు పోయాయి' : 'Why leads were lost'),
        for (final l in askodoxPosList(r['lost_reasons']))
          AskodoxStepPersonRow(name: '${l['reason']}', sub: '', amount: '${l['count']}', amountColor: askodoxStepBad, onTap: () {}),
      ],
      _head(te ? 'ఎక్కువ కొన్న కస్టమర్లు' : 'Top customers'),
      for (final c in askodoxPosList(r['top_customers']))
        AskodoxStepPersonRow(
          key: Key('askodoxCrmReportTop-${c['customer_id']}'),
          name: '${c['name'] ?? ''}',
          sub: te ? 'బిల్లులు ${c['bills']}' : '${c['bills']} bills',
          amount: askodoxPaise(askodoxPosInt(c['billed_paise'])),
          amountColor: askodoxStepGreen,
          onTap: () => context.push('/pos/$_id/crm/customer/${c['customer_id']}'),
        ),
      _head(te ? 'బాకీ ఉన్నవాళ్ళు' : 'Dues'),
      for (final c in askodoxPosList(r['dues']))
        AskodoxStepPersonRow(
          name: '${c['name']}',
          sub: '',
          amount: askodoxPaise(askodoxPosInt(c['due_paise'])),
          onTap: () => context.push('/pos/$_id/crm/customer/${c['customer_id']}'),
        ),
      if ('${r['basis'] ?? ''}'.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('${r['basis']}', style: const TextStyle(fontSize: 12, color: askodoxStepMuted))),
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
          te ? 'రిపోర్ట్స్ ఓనర్ / మేనేజర్ / అకౌంటెంట్ కి మాత్రమే.' : 'Reports are for the owner, manager or accountant.');
    } else if (_error != null && !_loaded) {
      list = AskodoxPosError(error: _error!, onRetry: _load);
    } else if (!_loaded) {
      list = const Center(child: CircularProgressIndicator());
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
          label: te ? 'కొత్త కొటేషన్ (బిల్లు స్క్రీన్)' : 'New quotation (bill screen)',
          icon: Icons.request_quote_outlined,
          onPressed: () => unawaited(_newQuote())),
      'complaints' => AskodoxStepBottom(
          buttonKey: const Key('askodoxCrmAddComplaint'),
          label: te ? 'కొత్త ఫిర్యాదు' : 'New complaint',
          icon: Icons.report_problem_outlined,
          onPressed: () => unawaited(_addComplaint())),
      'reports' => noReports
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxCrmReportRange'),
              label: te ? 'రోజులు మార్చు' : 'Change the days',
              icon: Icons.date_range,
              onPressed: () => unawaited(_range())),
      _ => AskodoxStepBottom(
          buttonKey: const Key('askodoxEnquiriesStepsNew'),
          label: te ? 'కొత్త ఎంక్వైరీ' : 'New enquiry',
          icon: Icons.add_rounded,
          onPressed: () => unawaited(_add())),
    };
    return AskodoxStepScaffold(
      key: const Key('askodoxEnquiriesSteps'),
      title: te ? 'ఎంక్వైరీలు' : 'Enquiries',
      sub: te ? 'బిజినెస్ CRM' : 'Business CRM',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _views(te, reports),
        Expanded(child: list),
      ]),
      bottom: bottom,
    );
  }
}

// ============================================================================ workers & team
class AskodoxTeamStepsScreen extends ConsumerStatefulWidget {
  const AskodoxTeamStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxTeamStepsScreen> createState() => _TeamStepsState();
}

class _TeamStepsState extends ConsumerState<AskodoxTeamStepsScreen> {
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
      final d = await _repo.workforce(widget.businessId);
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

  void _full() => context.push('/pos/${widget.businessId}/team?full=1');

  Future<void> _tapWorker(AskodoxJson w) async {
    final te = _te;
    final phone = '${w['phone'] ?? ''}';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${w['name']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text('${w['jobs'] ?? 0} ${te ? 'పనులు' : 'jobs'}${w['rating'] != null ? ' · ${w['rating']} ⭐' : ''}'),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (phone.isNotEmpty)
                FilledButton.icon(
                  key: Key('askodoxTeamStepsCall-${w['user']}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(140, 54)),
                  icon: const Icon(Icons.call_rounded),
                  label: Text(te ? 'కాల్' : 'Call'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(launchUrl(Uri(scheme: 'tel', path: phone), mode: LaunchMode.externalApplication));
                  },
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(140, 54)),
                onPressed: () {
                  Navigator.pop(ctx);
                  _full();
                },
                child: Text(te ? 'పత్రాలు, పోస్టింగ్, తీసేయి' : 'Documents, posting, remove'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    final team = askodoxPosList(data?['team']);
    return AskodoxStepScaffold(
      key: const Key('askodoxTeamSteps'),
      title: te ? 'పని వాళ్ళు & టీమ్' : 'Workers & team',
      more: [
        AskodoxStepMore('askodoxTeamStepsFull', te ? 'పాత పేజీ (రిజిస్ట్రేషన్, ఆర్డర్లు)' : 'Old page (registration, orders)', Icons.menu_book_rounded, _full),
      ],
      body: _error != null && data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber('${team.length}', label: te ? 'మీ టీమ్‌లో' : 'In your team', size: 44),
                    const SizedBox(height: 10),
                    if (team.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(te ? 'ఇంకా ఎవరూ లేరు. కింద "కొత్తవాళ్ళని వెతుకు" నొక్కండి.' : 'Nobody yet. Tap "Find workers" below.',
                            key: const Key('askodoxTeamStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (final w in team)
                      AskodoxStepPersonRow(
                        key: Key('askodoxTeamStepsRow-${w['user']}'),
                        name: '${w['name']}',
                        sub: w['status'] == 'joined' ? (te ? 'చేరారు' : 'Joined') : (te ? 'అడిగాం' : 'Invited'),
                        amount: '${w['jobs'] ?? 0}',
                        amountColor: askodoxStepInk,
                        onTap: () => unawaited(_tapWorker(w)),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxTeamStepsFind'),
        label: te ? 'కొత్తవాళ్ళని వెతుకు' : 'Find workers',
        icon: Icons.person_search_rounded,
        onPressed: _full,
      ),
    );
  }
}
