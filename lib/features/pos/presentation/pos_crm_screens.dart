import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Business CRM helpers on the ONE POS core (backend `pos_crm.py`): stage / source / status words, the date picker
/// and the add-lead / add-complaint dialogs. The pages are the 3-step ones (`AskodoxEnquiriesStepsScreen`,
/// `AskodoxCrmLeadStepsScreen`, `AskodoxCrmComplaintStepsScreen`, `AskodoxCrmCustomerStepsScreen`); the old tabbed CRM
/// page is gone (tester advice 25, owner 2026-12-11). Customers / staff / bills are the shop's POS records.

const askodoxCrmStages = ['new', 'contacted', 'quoted', 'negotiation', 'won', 'lost'];
const askodoxCrmOpenStages = ['new', 'contacted', 'quoted', 'negotiation'];
const askodoxCrmSources = ['walk_in', 'phone_call', 'whatsapp', 'askodox', 'referral', 'online', 'other'];

const askodoxCrmQuoteStatuses = ['sent', 'accepted', 'rejected', 'expired'];

/// The CRM page view a link asks for (`/pos/:id/crm?tab=`). The follow-up push sends `followups`; the old tabs were
/// today / leads / quotations / complaints / reports. Anything else = the enquiries list.
String askodoxCrmView(String tab) => switch (tab.trim().toLowerCase()) {
      'today' || 'followups' || 'follow-ups' || 'followup' => 'today',
      'quotations' || 'quotation' || 'quotes' => 'quotations',
      'complaints' || 'complaint' => 'complaints',
      'reports' || 'report' => 'reports',
      _ => 'leads',
    };

/// The leads filter a link asks for (`/pos/:id/crm/leads?stage=`): a stage, `open` (default) or `all`.
String askodoxCrmLeadFilter(String stage) {
  final s = stage.trim().toLowerCase();
  return s == 'all' || askodoxCrmStages.contains(s) ? s : 'open';
}

/// Only the owner or a manager may open a won / lost lead again (the server says the same).
bool askodoxCrmCanReopen(AskodoxJson business) => const ['owner', 'manager'].contains('${business['my_role'] ?? ''}');

/// The stages a lead may move to from [from] (the server's own moves, `pos_crm._NEXT`): any open stage forward or back
/// (a quoted lead does not go back to "new"), won, lost; a won / lost lead only back to an open stage, and only for
/// the owner or a manager.
List<String> askodoxCrmStageMoves(String from, {required bool canReopen}) {
  if (from == 'won' || from == 'lost') return canReopen ? askodoxCrmOpenStages : const [];
  final back = from == 'quoted' || from == 'negotiation' ? const ['new'] : const <String>[];
  return [for (final s in askodoxCrmStages) if (s != from && !back.contains(s)) s];
}

String askodoxCrmStageLabel(String stage, bool te) => switch (stage) {
      'new' => askodoxWords(te, 'కొత్తది', 'New'),
      'contacted' => askodoxWords(te, 'మాట్లాడాం', 'Contacted'),
      'quoted' => askodoxWords(te, 'Quotation ఇచ్చాం', 'Quoted'),
      'negotiation' => askodoxWords(te, 'బేరం జరుగుతోంది', 'Negotiation'),
      'won' => askodoxWords(te, 'Won (ఫైనల్)', 'Won'),
      'lost' => askodoxWords(te, 'Lost (పోయింది)', 'Lost'),
      _ => stage,
    };

String askodoxCrmSourceLabel(String source, bool te) => switch (source) {
      'walk_in' => askodoxWords(te, 'షాప్‌కి వచ్చారు', 'Walk-in'),
      'phone_call' => te ? 'Phone call' : 'Phone call',
      'whatsapp' => 'WhatsApp',
      'askodox' => te ? 'ASKODOX app' : 'ASKODOX app',
      'referral' => askodoxWords(te, 'ఎవరో చెప్పారు', 'Referral'),
      'online' => 'Online',
      _ => askodoxWords(te, 'ఇతర', 'Other'),
    };

String askodoxCrmQuoteLabel(String status, bool te) => switch (status) {
      'sent' => askodoxWords(te, 'పంపాం', 'Sent'),
      'accepted' => askodoxWords(te, 'ఒప్పుకున్నారు', 'Accepted'),
      'rejected' => askodoxWords(te, 'వద్దన్నారు', 'Rejected'),
      'expired' => askodoxWords(te, 'గడువు అయిపోయింది', 'Expired'),
      'billed' => askodoxWords(te, 'Bill అయింది', 'Billed'),
      _ => te ? 'Draft' : 'Draft',
    };

String askodoxCrmComplaintLabel(String status, bool te) => switch (status) {
      'in_progress' => askodoxWords(te, 'పని జరుగుతోంది', 'In progress'),
      'resolved' => askodoxWords(te, 'పరిష్కారం అయింది', 'Resolved'),
      'closed' => askodoxWords(te, 'Close చేశాం', 'Closed'),
      _ => te ? 'Open' : 'Open',
    };

/// `2026-10-28T10:00+05:30` -> `2026-10-28 10:00`.
String askodoxCrmWhen(Object? iso) {
  final text = '${iso ?? ''}';
  if (text.length < 10) return text;
  return text.length >= 16 ? text.substring(0, 16).replaceFirst('T', ' ') : text.substring(0, 10);
}

/// Asks for a date + time; returns `YYYY-MM-DDTHH:MM` (shop time) or null.
Future<String?> askodoxCrmPickWhen(BuildContext context) async {
  final now = DateTime.now();
  final date = await showDatePicker(
      context: context, firstDate: now.subtract(const Duration(days: 1)), lastDate: now.add(const Duration(days: 366)),
      initialDate: now.add(const Duration(days: 1)));
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 10, minute: 0));
  if (time == null) return null;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)}T${two(time.hour)}:${two(time.minute)}';
}

/// Add a lead / enquiry; returns the new lead id.
Future<String?> askodoxCrmAddLeadDialog(BuildContext context, WidgetRef ref, String businessId,
    {String? customerId, String customerName = ''}) async {
  final te = askodoxPosTe(context);
  final name = TextEditingController(text: customerName);
  final phone = TextEditingController();
  final need = TextEditingController();
  final value = TextEditingController();
  var kind = 'lead';
  var source = 'walk_in';
  String? followup;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(askodoxWords(te, 'కొత్త Lead / Enquiry', 'New lead / enquiry')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, children: [
              for (final k in const ['lead', 'enquiry'])
                ChoiceChip(
                  key: ValueKey('askodoxCrmKind-$k'),
                  label: Text(k == 'lead' ? (askodoxWords(te, 'Lead (అమ్మే అవకాశం)', 'Lead (sale chance)')) : (askodoxWords(te, 'Enquiry (ప్రశ్న)', 'Enquiry (question)'))),
                  selected: kind == k,
                  onSelected: (_) => setLocal(() => kind = k),
                ),
            ]),
            const SizedBox(height: 8),
            if (customerId == null) ...[
              AskodoxPosField(controller: name, label: askodoxWords(te, 'పేరు', 'Name'), maxLength: 80),
              AskodoxPosField(controller: phone, number: true, decimal: false, label: askodoxWords(te, 'ఫోన్', 'Phone'), maxLength: 15),
            ],
            AskodoxPosField(
                controller: need,
                label: askodoxWords(te, 'ఏం కావాలి', 'What they need'),
                maxLength: 500,
                exampleEn: '6-seater dining table, teak',
                exampleTe: '6 మంది dining table, teak'),
            AskodoxPosField(controller: value, number: true, label: askodoxWords(te, 'అంచనా విలువ ₹', 'Estimated value ₹')),
            Text(askodoxWords(te, 'ఎక్కడ నుండి వచ్చారు', 'Where they came from'), style: Theme.of(ctx).textTheme.labelMedium),
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final s in askodoxCrmSources)
                ChoiceChip(
                  label: Text(askodoxCrmSourceLabel(s, te)),
                  selected: source == s,
                  onSelected: (_) => setLocal(() => source = s),
                ),
            ]),
            TextButton.icon(
              key: const Key('askodoxCrmLeadFollowup'),
              onPressed: () async {
                final when = await askodoxCrmPickWhen(ctx);
                if (when != null) setLocal(() => followup = when);
              },
              icon: const Icon(Icons.alarm_add),
              label: Text(followup == null ? (askodoxWords(te, 'Follow-up reminder పెట్టండి', 'Set a follow-up reminder')) : askodoxCrmWhen(followup)),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxCrmSaveLead'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(askodoxWords(te, 'Save చేయండి', 'Save'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return null;
  try {
    final saved = await ref.read(askodoxPosRepositoryProvider).crmAddLead(businessId, {
      'kind': kind,
      'source': source,
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'need': need.text.trim(),
      'value_paise': askodoxParsePaise(value.text.trim()) ?? 0,
      if (customerId != null) 'customer_id': customerId,
      if (followup != null) 'followup_at': followup,
      if (followup != null) 'followup_note': need.text.trim().isEmpty ? 'Follow-up' : need.text.trim(),
    });
    return '${saved['id']}';
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return null;
  }
}

/// Add a complaint; returns its id.
Future<String?> askodoxCrmAddComplaintDialog(BuildContext context, WidgetRef ref, String businessId,
    {String? customerId, String customerName = ''}) async {
  final te = askodoxPosTe(context);
  final name = TextEditingController(text: customerName);
  final phone = TextEditingController();
  final subject = TextEditingController();
  final detail = TextEditingController();
  var priority = 'normal';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(askodoxWords(te, 'కొత్త Complaint', 'New complaint')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (customerId == null) ...[
              AskodoxPosField(controller: name, label: askodoxWords(te, 'Customer పేరు', 'Customer name'), maxLength: 80),
              AskodoxPosField(controller: phone, number: true, decimal: false, label: askodoxWords(te, 'ఫోన్', 'Phone'), maxLength: 15),
            ],
            AskodoxPosField(
                controller: subject,
                label: askodoxWords(te, 'సమస్య (ఒక line)', 'Problem (one line)'),
                maxLength: 120,
                exampleEn: 'Table leg loose',
                exampleTe: 'Table కాలు వదులుగా ఉంది'),
            AskodoxPosField(controller: detail, label: askodoxWords(te, 'వివరాలు', 'Details'), maxLength: 1000),
            Wrap(spacing: 6, children: [
              for (final p in const ['low', 'normal', 'high', 'urgent'])
                ChoiceChip(
                  label: Text(switch (p) {
                    'low' => askodoxWords(te, 'తక్కువ', 'Low'),
                    'high' => askodoxWords(te, 'ఎక్కువ', 'High'),
                    'urgent' => askodoxWords(te, 'వెంటనే', 'Urgent'),
                    _ => askodoxWords(te, 'మామూలు', 'Normal'),
                  }),
                  selected: priority == p,
                  onSelected: (_) => setLocal(() => priority = p),
                ),
            ]),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxCrmSaveComplaint'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(askodoxWords(te, 'Save చేయండి', 'Save'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return null;
  try {
    final saved = await ref.read(askodoxPosRepositoryProvider).crmAddComplaint(businessId, {
      'subject': subject.text.trim(),
      'detail': detail.text.trim(),
      'priority': priority,
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      if (customerId != null) 'customer_id': customerId,
    });
    return '${saved['id']}';
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return null;
  }
}
