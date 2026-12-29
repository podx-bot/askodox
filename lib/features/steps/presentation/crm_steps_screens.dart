import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_crm_screens.dart'
    show
        askodoxCrmCanReopen,
        askodoxCrmOpenStages,
        askodoxCrmPickWhen,
        askodoxCrmQuoteLabel,
        askodoxCrmQuoteStatuses,
        askodoxCrmSourceLabel,
        askodoxCrmStageLabel,
        askodoxCrmStageMoves,
        askodoxCrmWhen;
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// A yes / no / stop (or a pick) on a sheet: (value, label, key, main button).
Future<String?> _crmAsk(BuildContext context, String title, String line, List<(String, String, String, bool)> buttons,
        {String stopKey = ''}) =>
    showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            if (line.isNotEmpty) Text(line, style: TextStyle(fontSize: 15, color: askodoxStepMuted)),
            const SizedBox(height: 12),
            for (final (value, label, key, main) in buttons) ...[
              // అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు): the కాదు button ('no') also carries [stopKey], the
              // old ...Stop key, whose job (change nothing) it does now.
              if (value == 'no' && stopKey.isNotEmpty)
                KeyedSubtree(
                  key: Key(stopKey),
                  child: OutlinedButton(
                      key: Key(key),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                )
              else
              main
                  ? FilledButton(
                      key: Key(key),
                      style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))
                  : OutlinedButton(
                      key: Key(key),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );

/// A quotation's status (sent / accepted / rejected / expired), set after a yes / change / no. [openLead] adds "Open
/// the enquiry" when the quotation belongs to one. True when the status changed.
Future<bool> askodoxCrmQuoteStatus(BuildContext context, WidgetRef ref, String businessId, AskodoxJson quote,
    {VoidCallback? openLead}) async {
  final te = askodoxPosTe(context);
  final title = '${quote['title'] ?? quote['draft_id']}';
  final now = '${quote['status'] ?? 'draft'}';
  final amount = askodoxPaise(askodoxPosInt(quote['estimate_paise']));
  while (true) {
    if (!context.mounted) return false;
    final pick = await _crmAsk(context, title, '${askodoxCrmQuoteLabel(now, te)} · $amount', [
      for (final s in askodoxCrmQuoteStatuses)
        if (s != now) (s, askodoxCrmQuoteLabel(s, te), 'askodoxCrmQuoteStatus-$s', false),
      if (openLead != null && '${quote['lead_id'] ?? ''}'.isNotEmpty)
        ('lead', askodoxWords(te, 'ఎంక్వైరీ తెరువు', 'Open the enquiry'), 'askodoxCrmQuoteLead', false),
    ]);
    if (pick == null || !context.mounted) return false;
    if (pick == 'lead') {
      openLead?.call();
      return false;
    }
    final said = await _crmAsk(
        context,
        te ? '"$title" ను ${askodoxCrmQuoteLabel(pick, te)} అని పెట్టాలా?' : askodoxFill('Mark "{0}" as {1}?', [title, askodoxCrmQuoteLabel(pick, te)]),
        askodoxWords(te, 'ఇది ఎంక్వైరీ హిస్టరీలో కనిపిస్తుంది.', 'This shows in the enquiry\'s history.'),
        [
          ('yes', askodoxWords(te, 'అవును, పెట్టు', 'Yes, mark it'), 'askodoxCrmQuoteYes', true),
          ('edit', askodoxWords(te, 'సరిచెయ్యి, వేరేది', 'Change, another one'), 'askodoxCrmQuoteEdit', false),
          ('no', askodoxWords(te, 'కాదు, ఏమీ మార్చకు', 'No, change nothing'), 'askodoxCrmQuoteNo', false),
        ],
        stopKey: 'askodoxCrmQuoteStop');
    if (!context.mounted) return false;
    if (said == 'edit') continue;
    if (said != 'yes') return false;
    try {
      await ref.read(askodoxPosRepositoryProvider).crmSetQuote(businessId, '${quote['draft_id']}', {'status': pick});
      return true;
    } on AskodoxPosException catch (e) {
      if (context.mounted) askodoxPosSnack(context, e.message(te));
      return false;
    }
  }
}

/// Owner 2026-11-24 (3-step design, batch 10): one enquiry / lead `/pos/:id/crm/lead/:lid`. Top = what it is worth, middle =
/// what happened (follow-ups, quotations, then the timeline), bottom = ONE big button (move to the next stage). The stage
/// pill sets ANY stage (back as well; won / lost open again only for the owner or a manager, after a yes / change / no;
/// lost needs a reason). Notes, follow-up, quotation, assign, lost and customer are in the header menu. The old lead
/// page is gone (tester advice 25, owner 2026-12-11). Money is only recorded.
class AskodoxCrmLeadStepsScreen extends ConsumerStatefulWidget {
  const AskodoxCrmLeadStepsScreen({super.key, required this.businessId, required this.leadId});
  final String businessId;
  final String leadId;

  @override
  ConsumerState<AskodoxCrmLeadStepsScreen> createState() => _LeadState();
}

class _LeadState extends ConsumerState<AskodoxCrmLeadStepsScreen> {
  AskodoxJson? _lead;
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
      final l = await _repo.crmLead(widget.businessId, widget.leadId);
      if (mounted) {
        setState(() {
          _lead = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _lead == null) setState(() => _error = e);
    }
  }

  Future<void> _patch(AskodoxJson body) async {
    try {
      await _repo.crmUpdateLead(widget.businessId, widget.leadId, body);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Future<String?> _ask(String title, String label) async {
    final te = _te;
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
            key: const Key('askodoxCrmStepsAsk'),
            controller: text,
            autofocus: true,
            maxLength: 240,
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxCrmStepsAskYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    return ok == true ? text.text.trim() : null;
  }

  Future<String?> _pickInvoice(AskodoxJson lead) async {
    final te = _te;
    final customerId = '${lead['customer_id'] ?? ''}';
    if (customerId.isEmpty) return '';
    List<AskodoxJson> bills;
    try {
      final history = await _repo.crmCustomerHistory(widget.businessId, customerId);
      bills = [for (final b in askodoxPosList(history['invoices'])) if (b['doc_kind'] == 'invoice' && b['status'] == 'issued') b];
    } on AskodoxPosException {
      return '';
    }
    if (bills.isEmpty || !mounted) return '';
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(title: Text(askodoxWords(te, 'ఏ బిల్లుతో ఫైనల్ అయింది?', 'Which bill closed it?'), style: const TextStyle(fontWeight: FontWeight.w800))),
          ListTile(key: const Key('askodoxCrmStepsNoBill'), title: Text(askodoxWords(te, 'బిల్లు లేకుండా', 'Without a bill')), onTap: () => Navigator.pop(ctx, '')),
          for (final b in bills.take(15))
            ListTile(
              title: Text('${b['number']} · ${askodoxPaise(askodoxPosInt(b['total_paise']))}'),
              subtitle: Text('${b['local_date']}'),
              onTap: () => Navigator.pop(ctx, '${b['id']}'),
            ),
        ]),
      ),
    );
  }

  Future<void> _stage(AskodoxJson lead, String stage) async {
    final te = _te;
    final body = <String, Object?>{'stage': stage, 'version': lead['version']};
    if (stage == 'lost') {
      final reason = await _ask(askodoxWords(te, 'ఎందుకు పోయింది?', 'Why was it lost?'), askodoxWords(te, 'కారణం', 'Reason'));
      if (reason == null || reason.isEmpty) return;
      body['lost_reason'] = reason;
    }
    if (stage == 'won' && mounted) {
      final invoice = await _pickInvoice(lead);
      if (invoice == null) return;
      if (invoice.isNotEmpty) body['won_invoice_id'] = invoice;
    }
    await _patch(body);
  }

  /// The stage pill: move to ANY allowed stage (back too). A won / lost lead opens again only for the owner or a
  /// manager, after a yes / no / stop.
  Future<void> _changeStage(AskodoxJson lead) async {
    final te = _te;
    final stage = '${lead['stage']}';
    final closed = stage == 'won' || stage == 'lost';
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull ?? const <String, Object?>{};
    final moves = askodoxCrmStageMoves(stage, canReopen: askodoxCrmCanReopen(business));
    final pick = await _crmAsk(
      context,
      askodoxWords(te, 'ఏ స్టేజ్‌కి మార్చాలి?', 'Move to which stage?'),
      moves.isEmpty
          ? (askodoxWords(te, 'మూసిన ఎంక్వైరీని ఓనర్ లేదా మేనేజర్ మాత్రమే మళ్ళీ తెరవగలరు.', 'Only the owner or a manager can open a closed enquiry again.'))
          : '${askodoxWords(te, 'ఇప్పుడు', 'Now')}: ${askodoxCrmStageLabel(stage, te)}',
      [for (final s in moves) (s, askodoxCrmStageLabel(s, te), 'askodoxCrmSetStage-$s', false)],
    );
    if (pick == null || !mounted) return;
    if (closed) {
      final said = await _crmAsk(
          context,
          askodoxWords(te, 'ఈ ఎంక్వైరీని మళ్ళీ తెరవాలా?', 'Open this enquiry again?'),
          '${askodoxCrmStageLabel(stage, te)} → ${askodoxCrmStageLabel(pick, te)}',
          [
            ('yes', askodoxWords(te, 'అవును, తెరువు', 'Yes, open it'), 'askodoxCrmReopenYes', true),
            ('edit', askodoxWords(te, 'సరిచెయ్యి, వేరే స్టేజ్', 'Change, another stage'), 'askodoxCrmReopenEdit', false),
            ('no', askodoxWords(te, 'కాదు, ఇలాగే ఉంచు', 'No, keep it closed'), 'askodoxCrmReopenNo', false),
          ],
          stopKey: 'askodoxCrmReopenStop');
      if (!mounted) return;
      if (said == 'edit') return _changeStage(lead);
      if (said != 'yes') return;
    }
    await _stage(lead, pick);
  }

  Future<void> _quote(AskodoxJson q) async {
    final changed = await askodoxCrmQuoteStatus(context, ref, widget.businessId, q);
    if (changed && mounted) await _load();
  }

  Future<void> _note(String kind) async {
    final te = _te;
    final text = await _ask(kind == 'call' ? (askodoxWords(te, 'కాల్‌లో ఏం మాట్లాడారు?', 'What was said on the call?')) : (askodoxWords(te, 'నోట్ రాయండి', 'Write a note')), askodoxWords(te, 'నోట్', 'Note'));
    if (text == null || text.isEmpty || !mounted) return;
    try {
      await _repo.crmActivity(widget.businessId, {'lead_id': widget.leadId, 'kind': kind, 'text': text});
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _followup() async {
    final te = _te;
    final when = await askodoxCrmPickWhen(context);
    if (when == null || !mounted) return;
    final note = await _ask(askodoxWords(te, 'ఫాలో-అప్‌లో ఏం చేయాలి?', 'What to do on the follow-up?'), askodoxWords(te, 'నోట్', 'Note'));
    if (note == null || note.isEmpty || !mounted) return;
    try {
      await _repo.crmAddFollowup(widget.businessId, {'lead_id': widget.leadId, 'due_at': when, 'note': note});
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _toCustomer() async {
    final te = _te;
    try {
      await _repo.crmLeadToCustomer(widget.businessId, widget.leadId, {});
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'కస్టమర్ల లిస్ట్‌లో సేవ్ అయింది.', 'Saved to your customers.'));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _assign() async {
    final te = _te;
    List<AskodoxJson> staff;
    try {
      staff = await _repo.crmStaff(widget.businessId);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (!mounted) return;
    final who = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final s in staff)
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(s['me'] == true ? (askodoxWords(te, 'నేను', 'Me')) : '…${s['last4']}'),
              subtitle: Text('${s['role']}'),
              onTap: () => Navigator.pop(ctx, '${s['ref']}'),
            ),
        ]),
      ),
    );
    if (who != null) await _patch({'assigned_to': who});
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final lead = _lead;
    // Keeps the shop's role loaded: a closed lead opens again only for the owner or a manager.
    ref.watch(askodoxPosBusinessProvider(widget.businessId));
    if (lead == null) {
      return AskodoxStepScaffold(
          key: const Key('askodoxCrmLeadSteps'),
          title: askodoxWords(te, 'ఎంక్వైరీ', 'Enquiry'),
          body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const AskodoxPageLoading());
    }
    final stage = '${lead['stage']}';
    final closed = stage == 'won' || stage == 'lost';
    final customerId = '${lead['customer_id'] ?? ''}';
    final assigned = askodoxPosMap(lead['assigned_to']);
    final idx = askodoxCrmOpenStages.indexOf(stage);
    final next = closed ? null : (idx < 0 || idx >= askodoxCrmOpenStages.length - 1 ? 'won' : askodoxCrmOpenStages[idx + 1]);
    final sub = [
      askodoxCrmSourceLabel('${lead['source']}', te),
      if ('${lead['phone'] ?? ''}'.isNotEmpty) '${lead['phone']}',
      if (assigned.isNotEmpty) '${askodoxWords(te, 'బాధ్యత', 'In charge')}: ${assigned['me'] == true ? (te ? 'నేను' : 'me') : '…${assigned['last4']}'}',
    ].join(' · ');
    final followups = askodoxPosList(lead['followups']);
    final timeline = askodoxPosList(lead['timeline']);
    final quotes = askodoxPosList(lead['quotations']);
    return AskodoxStepScaffold(
      key: const Key('askodoxCrmLeadSteps'),
      title: '${lead['name']}',
      sub: sub,
      more: [
        if (!closed) AskodoxStepMore('askodoxCrmStepsLost', askodoxWords(te, 'పోయింది (Lost)', 'Lost'), Icons.cancel_outlined, () => _stage(lead, 'lost')),
        AskodoxStepMore('askodoxCrmStepsCall', askodoxWords(te, 'కాల్ నోట్', 'Call note'), Icons.call_outlined, () => _note('call')),
        AskodoxStepMore('askodoxCrmStepsNote', askodoxWords(te, 'నోట్', 'Note'), Icons.edit_note, () => _note('note')),
        AskodoxStepMore('askodoxCrmStepsFollowup', askodoxWords(te, 'ఫాలో-అప్', 'Follow-up'), Icons.alarm_add, _followup),
        AskodoxStepMore('askodoxCrmStepsQuote', askodoxWords(te, 'కొటేషన్ తయారు చేయండి', 'Make quotation'), Icons.request_quote_outlined,
            () => context.push('/pos/${widget.businessId}/sale?lead=${widget.leadId}${customerId.isEmpty ? '' : '&customer=$customerId'}')),
        AskodoxStepMore('askodoxCrmStepsAssign', askodoxWords(te, 'ఎవరికి ఇవ్వాలి', 'Assign'), Icons.assignment_ind_outlined, _assign),
        if (customerId.isEmpty)
          AskodoxStepMore('askodoxCrmStepsToCustomer', askodoxWords(te, 'కస్టమర్‌గా సేవ్', 'Save as customer'), Icons.person_add_alt, _toCustomer)
        else
          AskodoxStepMore('askodoxCrmStepsHistory', askodoxWords(te, 'కస్టమర్ హిస్టరీ', 'Customer history'), Icons.history,
              () => context.push('/pos/${widget.businessId}/crm/customer/$customerId')),
        AskodoxStepMore('askodoxCrmStepsStage', askodoxWords(te, 'స్టేజ్ మార్చు', 'Change stage'), Icons.trending_up, () => _changeStage(lead)),
      ],
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepBigNumber(askodoxPaise(askodoxPosInt(lead['value_paise'])), label: askodoxWords(te, 'అంచనా విలువ', 'Estimated value'), size: 40),
          const SizedBox(height: 6),
          // Tap the stage to move it anywhere (back too); a closed one opens again for the owner / a manager.
          Center(
            child: InkWell(
              key: const Key('askodoxCrmStepsStagePill'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _changeStage(lead),
              child: AskodoxStepPill('${askodoxWords(te, 'స్టేజ్', 'Stage')}: ${askodoxCrmStageLabel(stage, te)} ▾', kind: stage == 'lost' ? 'warn' : 'good'),
            ),
          ),
          if ('${lead['need'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text('${lead['need']}', textAlign: TextAlign.center)),
          if (stage == 'lost') Padding(padding: const EdgeInsets.only(top: 6), child: Text('${askodoxWords(te, 'కారణం', 'Reason')}: ${lead['lost_reason']}', textAlign: TextAlign.center)),
          const SizedBox(height: 12),
          for (final f in followups)
            AskodoxStepPersonRow(
              key: Key('askodoxCrmStepsFollowup-${f['id']}'),
              name: '${f['note']}',
              sub: askodoxCrmWhen(f['due_at']),
              amount: f['status'] == 'open' ? (askodoxWords(te, 'ఫాలో-అప్', 'Follow-up')) : '✓',
              amountColor: f['status'] == 'open' ? askodoxStepWarn : askodoxStepDone,
              onTap: () {},
            ),
          // Its quotations (made on the bill screen): tap one to set sent / accepted / rejected / expired.
          for (final q in quotes)
            AskodoxStepPersonRow(
              key: Key('askodoxCrmStepsQuoteRow-${q['draft_id']}'),
              name: '${q['title'] ?? (askodoxWords(te, 'కొటేషన్', 'Quotation'))}',
              sub: '${askodoxWords(te, 'కొటేషన్', 'Quotation')} · ${askodoxCrmQuoteLabel('${q['status'] ?? 'draft'}', te)}',
              amount: askodoxPaise(askodoxPosInt(q['estimate_paise'])),
              amountColor: askodoxStepInfo,
              onTap: () => _quote(q),
            ),
          for (final t in timeline)
            AskodoxStepPersonRow(name: '${t['text']}', sub: askodoxCrmWhen(t['at']), amount: '${t['kind']}', amountColor: askodoxStepMuted, onTap: () {}),
        ]),
      ),
      bottom: next == null
          ? AskodoxStepBottom(
              buttonKey: const Key('askodoxCrmStepsNoteBtn'),
              label: askodoxWords(te, 'నోట్ రాయి', 'Write a note'),
              icon: Icons.edit_note,
              onPressed: () => _note('note'))
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxCrmStepsNext'),
              label: next == 'won' ? (askodoxWords(te, 'దొరికింది (Won) ✓', 'Won ✓')) : '${askodoxWords(te, 'తర్వాత', 'Next')}: ${askodoxCrmStageLabel(next, te)}',
              icon: Icons.arrow_forward_rounded,
              onPressed: () => _stage(lead, next)),
    );
  }
}
