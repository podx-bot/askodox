import 'package:flutter/material.dart';

import '../../shared/widgets/open_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import 'followups_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Follow-up plans (owner 2026-12-01, design canvas 5E4FtB1dRehbMJ8nAFRGa8): after a sale or a treatment the shop
/// keeps asking. The customer sees ONE today list from every shop; the shop sees who follows and who slipped.
final askodoxMyFollowUpsProvider = FutureProvider.autoDispose.family<AskodoxJson, bool>(
    (ref, te) => ref.watch(askodoxPosRepositoryProvider).myFollowUps(te: te));
final askodoxMyFollowUpProgressProvider =
    FutureProvider.autoDispose<AskodoxJson>((ref) => ref.watch(askodoxPosRepositoryProvider).myFollowUpProgress());
final askodoxFollowUpBoardProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, shop) => ref.watch(askodoxPosRepositoryProvider).followUpBoard(shop));

bool _te(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

String _problem(Object error, bool te) =>
    error is AskodoxPosException ? error.message(te) : (askodoxWords(te, 'ఇంటర్నెట్ చూసి మళ్ళీ నొక్కండి', 'Check the internet and tap again'));

Widget _failed(Object error, bool te, VoidCallback again) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_problem(error, te), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: again, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      ),
    );

Widget _chip(String text, {Color? color}) => _chipIn(text, color ?? AskodoxLook.accentText);

Widget _chipIn(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
    );

Future<String?> _askNumber(BuildContext context, String label, bool te) {
  final box = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(label),
      content: TextField(
          key: const Key('askodoxFollowUpValue'),
          controller: box,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, box.text.trim()), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
      ],
    ),
  );
}

// ------------------------------------------------------------------------------------------------ customer
class AskodoxMyFollowUpsScreen extends ConsumerWidget {
  const AskodoxMyFollowUpsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AskodoxAppBar(
          title: Text(askodoxWords(te, 'నా ఫాలో-అప్', 'My follow-ups')),
          bottom: TabBar(tabs: [Tab(text: askodoxWords(te, 'ఈ రోజు', 'Today')), Tab(text: askodoxWords(te, 'రిజల్ట్', 'Results'))]),
        ),
        body: const SafeArea(child: TabBarView(children: [_TodayTab(), _ProgressTab()])),
      ),
    );
  }
}

class _TodayTab extends ConsumerWidget {
  const _TodayTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxMyFollowUpsProvider(te));
    void reload() => ref.invalidate(askodoxMyFollowUpsProvider(te));
    final repo = ref.read(askodoxPosRepositoryProvider);
    return state.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _failed(e, te, reload),
      data: (data) {
        final items = askodoxPosList(data['items']);
        final upcoming = askodoxPosList(data['upcoming']);
        final reasons = askodoxPosList(data['reasons']);
        final total = askodoxFuInt(data['total']);
        final done = askodoxFuInt(data['done']);
        if (items.isEmpty && upcoming.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                  askodoxWords(te, 'ఇప్పుడు ఏ ఫాలో-అప్ ప్లాన్ లేదు. షాప్ / డాక్టర్ ప్లాన్ పెడితే ఇక్కడ కనిపిస్తుంది.', 'No follow-up plan yet. When a shop or doctor sets one, it shows here.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AskodoxLook.muted)),
            ),
          );
        }

        Future<void> check(AskodoxJson item, String stateName, {String reason = '', String value = ''}) async {
          try {
            final answer = await repo.myFollowUpCheck('${item['plan_id']}', '${item['step_id']}',
                {'state': stateName, 'slot': '${item['slot'] ?? ''}', 'reason': reason, 'value': value});
            final help = '${answer[te ? 'help_te' : 'help_en'] ?? ''}';
            if (context.mounted) _say(context, help.isNotEmpty ? help : (askodoxWords(te, 'సేవ్ అయింది ✓', 'Saved ✓')));
          } catch (e) {
            if (context.mounted) _say(context, _problem(e, te));
          }
          reload();
        }

        Future<void> cant(AskodoxJson item) async {
          final picked = await showModalBottomSheet<String>(
            context: context,
            builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(askodoxWords(te, 'పర్లేదు. ఎందుకు కుదరలేదు?', 'That is fine. Why not today?'),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
                for (final r in reasons)
                  ListTile(
                    key: Key('askodoxFollowUpReason-${r['key']}'),
                    title: Text('${r['label']}'),
                    onTap: () => Navigator.pop(c, '${r['key']}'),
                  ),
              ]),
            ),
          );
          if (picked != null) await check(item, 'skipped', reason: picked);
        }

        final plans = <String, AskodoxJson>{};
        for (final i in [...items, ...upcoming]) {
          plans.putIfAbsent('${i['plan_id']}', () => i);
        }
        return RefreshIndicator(
          onRefresh: () async => reload(),
          child: ListView(key: const Key('askodoxFollowUpsToday'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(te ? '$done / $total అయ్యాయి' : askodoxFill('{0} / {1} done', [done, total]),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                        value: total == 0 ? 0 : done / total,
                        minHeight: 10,
                        color: AskodoxLook.accentText,
                        backgroundColor: AskodoxLook.line),
                  ),
                ]),
              ),
            ),
            for (final item in items) _itemCard(context, item, te, check, cant),
            if (upcoming.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 6),
                child: Text(askodoxWords(te, 'త్వరలో', 'Coming up'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              for (final u in upcoming)
                Card(
                  child: ListTile(
                    title: Text('${u['task']}'),
                    subtitle: Text(u['due_date'] != null
                        ? '${u['shop']} · ${u['due_date']}'
                        : '${u['shop']} · ${askodoxWords(te, 'km రీడింగ్ పంపండి', 'send the km reading')}'),
                    trailing: u['due_date'] == null
                        ? TextButton(
                            onPressed: () async {
                              final value = await _askNumber(context, askodoxWords(te, 'km మీటర్', 'km meter'), te);
                              if (value != null && value.isNotEmpty) await check(u, 'done', value: value);
                            },
                            child: const Text('km'))
                        : null,
                  ),
                ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 6),
              child: Text(askodoxWords(te, 'రిమైండర్లు', 'Reminders'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final p in plans.values) _ReminderRow(plan: p, onChanged: reload),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                  askodoxWords(te, 'ఎప్పుడు, ఎన్ని సార్లు గుర్తు చేయాలో మీరే ఎంచుకోండి. "ఇక గుర్తు చేయొద్దు" అంటే ఇక రిమైండర్లు రావు.', 'You choose how often you are reminded. "Off" stops it at once.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ),
          ]),
        );
      },
    );
  }

  Widget _itemCard(BuildContext context, AskodoxJson item, bool te,
      Future<void> Function(AskodoxJson, String, {String reason, String value}) check, Future<void> Function(AskodoxJson) cant) {
    final open = item['state'] == 'open';
    final proof = '${item['proof']}';
    final slot = '${item['slot'] ?? ''}';
    return Card(
      key: Key('askodoxFollowUpItem-${item['step_id']}-$slot'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: _chip('${item['shop']}')),
            const Spacer(),
            if (slot.isNotEmpty) Text(slot, style: TextStyle(color: AskodoxLook.muted)),
          ]),
          const SizedBox(height: 6),
          Text('${item['task']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          if (item['source'] == 'doctor')
            Text(askodoxWords(te, 'డాక్టర్ రాసినట్టే', 'As the doctor wrote'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
          const SizedBox(height: 8),
          if (open)
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: Key('askodoxFollowUpDone-${item['step_id']}-$slot'),
                  onPressed: () async {
                    if (proof == 'value' || proof == 'km') {
                      final label = '${item['task']} ${item['value_label'] ?? ''}'.trim();
                      final value = await _askNumber(context, label, te);
                      if (value != null && value.isNotEmpty) await check(item, 'done', value: value);
                    } else {
                      await check(item, 'done');
                    }
                  },
                  child: Text(proof == 'value' || proof == 'km' ? (askodoxWords(te, 'నంబర్ చెప్పండి', 'Enter number')) : (askodoxWords(te, 'చేశా', 'Done'))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxFollowUpCant'),
                  onPressed: () => cant(item),
                  child: Text(askodoxWords(te, 'చేయలేను', "Can't")),
                ),
              ),
            ])
          else
            Text(
                item['state'] == 'done'
                    ? '✓ ${askodoxWords(te, 'అయింది', 'Done')}${'${item['value'] ?? ''}'.isEmpty ? '' : ' · ${item['value']}'}'
                    : (askodoxWords(te, 'ఈ రోజు కుదరలేదు', 'Not today')),
                style: TextStyle(
                    color: item['state'] == 'done' ? AskodoxLook.good : AskodoxLook.muted, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

class _ReminderRow extends ConsumerWidget {
  const _ReminderRow({required this.plan, required this.onChanged});
  final AskodoxJson plan;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    Future<void> set(AskodoxJson body) async {
      try {
        await ref.read(askodoxPosRepositoryProvider).myFollowUpSettings('${plan['plan_id']}', body);
        if (context.mounted) _say(context, askodoxWords(te, 'మార్చాం ✓', 'Changed ✓'));
      } catch (e) {
        if (context.mounted) _say(context, _problem(e, te));
      }
      onChanged();
    }

    return Card(
      child: ListTile(
        title: Text('${plan['title']}'),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${plan['shop']}'),
          // Owner 2026-12-18: the reminder choices were inside a menu -- now in view. (owner 2026-12-20: no ఆపు:
          // reminders off = 'ఇక గుర్తు చేయొద్దు', the plan for good = 'పూర్తిగా ముగించు', a pause = 'కొన్నాళ్లు విరామం')
          AskodoxOpenActions(key: Key('askodoxFollowUpRemind-${plan['plan_id']}'), padding: const EdgeInsets.only(top: 6), [
            AskodoxOpenAction(askodoxWords(te, 'సాధారణం', 'Normal'), () => set({'remind': 'normal'})),
            AskodoxOpenAction(askodoxWords(te, 'తక్కువ', 'Less'), () => set({'remind': 'less'})),
            AskodoxOpenAction(askodoxWords(te, 'ఇక గుర్తు చేయొద్దు', 'Reminders off'), () => set({'remind': 'off'})),
            AskodoxOpenAction(askodoxWords(te, 'ఈ ప్లాన్ పూర్తిగా ముగించు', 'End this plan'), () async {
              if (await askodoxAskYes(context, askodoxWords(te, 'ఈ ప్లాన్ పూర్తిగా ముగించాలా?', 'End this plan for good?'), te: te)) await set({'stop': true});
            }, danger: true),
          ]),
        ]),
      ),
    );
  }
}

class _ProgressTab extends ConsumerWidget {
  const _ProgressTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxMyFollowUpProgressProvider);
    return state.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _failed(e, te, () => ref.invalidate(askodoxMyFollowUpProgressProvider)),
      data: (data) {
        final plans = askodoxPosList(data['plans']);
        if (plans.isEmpty) {
          return Center(child: Text(askodoxWords(te, 'రోజూ అప్‌డేట్ చేస్తేనే రిజల్ట్ కనిపిస్తుంది', 'Update daily to see results')));
        }
        return ListView(key: const Key('askodoxFollowUpsProgress'), padding: const EdgeInsets.all(16), children: [
          for (final p in plans)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${p['title']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                    Text(askodoxFuFollowedText(p['followed_pct'], te),
                        style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
                  ]),
                  Text('${p['shop']}', style: TextStyle(color: AskodoxLook.muted, fontSize: 12.5)),
                  for (final s in askodoxPosList(p['series'])) ...[
                    const SizedBox(height: 10),
                    Text('${s['task']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      for (final w in askodoxPosList(s['weeks'])) _chip(te ? 'వారం ${w['week']}: ${w['avg']}' : askodoxFill('Week {0}: {1}', [w['week'], w['avg']])),
                    ]),
                  ],
                  if ('${p['reward'] ?? ''}'.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _chip('🎁 ${p['reward']}', color: AskodoxLook.good),
                  ],
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

// ------------------------------------------------------------------------------------------------ shop
class AskodoxFollowUpBoardScreen extends ConsumerWidget {
  const AskodoxFollowUpBoardScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxFollowUpBoardProvider(businessId));
    void reload() => ref.invalidate(askodoxFollowUpBoardProvider(businessId));
    final repo = ref.read(askodoxPosRepositoryProvider);

    Future<void> remind(List<String> ids) async {
      try {
        final r = await repo.followUpRemind(businessId, ids);
        if (context.mounted) _say(context, te ? '${r['sent']} మందికి గుర్తు చేశాం' : askodoxFill('Reminded {0}', [r['sent']]));
      } catch (e) {
        if (context.mounted) _say(context, _problem(e, te));
      }
    }

    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఫాలో-అప్ బోర్డ్', 'Follow-up board'))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('askodoxFollowUpNew'),
        backgroundColor: AskodoxLook.accent,
        foregroundColor: AskodoxLook.onAccent,
        onPressed: () async {
          final made = await showModalBottomSheet<bool>(
              context: context,
              isScrollControlled: true,
              builder: (_) => _NewPlanSheet(businessId: businessId));
          if (made == true) reload();
        },
        icon: const Icon(Icons.add),
        label: Text(askodoxWords(te, 'కొత్త ప్లాన్', 'New plan')),
      ),
      body: SafeArea(
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => _failed(e, te, reload),
          data: (data) {
            final counts = askodoxPosMap(data['counts']);
            final plans = askodoxPosList(data['plans']);
            final reasons = askodoxPosList(data['reasons']);
            final slipping = [
              for (final p in plans)
                if (p['band'] == 'slipping' || p['band'] == 'dropped') '${p['id']}'
            ];
            Widget count(String band, Color color) => Expanded(
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                      child: Column(children: [
                        Text('${askodoxFuInt(counts[band])}',
                            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color)),
                        Text(askodoxFuBandLabel(band, te),
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
                      ]),
                    ),
                  ),
                );
            return ListView(key: const Key('askodoxFollowUpBoard'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
              Row(children: [
                count('on_track', AskodoxLook.good),
                const SizedBox(width: 6),
                count('slipping', AskodoxLook.accentText),
                const SizedBox(width: 6),
                count('dropped', Theme.of(context).colorScheme.error),
                const SizedBox(width: 6),
                count('visit_due', AskodoxLook.text),
              ]),
              if (reasons.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    Text(askodoxWords(te, 'ఎందుకు చేయట్లేదు:', 'Why not:'), style: TextStyle(color: AskodoxLook.muted)),
                    for (final r in reasons) _chip('${r['label']} · ${r['count']}', color: AskodoxLook.accentText),
                  ]),
                ),
              if (slipping.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FilledButton.icon(
                    key: const Key('askodoxFollowUpRemindAll'),
                    onPressed: () => remind(slipping),
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: Text(te ? 'జారిపోతున్న ${slipping.length} మందికీ గుర్తు చేయి' : askodoxFill('Remind all {0} people slipping away', [slipping.length])),
                  ),
                ),
              const SizedBox(height: 8),
              if (plans.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      askodoxWords(te, 'అమ్మిన తర్వాత / ట్రీట్‌మెంట్ తర్వాత కూడా కస్టమర్‌తో కనెక్ట్‌గా ఉండండి. "కొత్త ప్లాన్" నొక్కండి.', 'Stay with the customer after the sale or treatment. Tap "New plan".'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AskodoxLook.muted)),
                ),
              for (final p in plans)
                Card(
                  child: ListTile(
                    key: Key('askodoxFollowUpPlan-${p['id']}'),
                    title: Text('${p['name']} · ${p['title']}'),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text([
                        askodoxFuBandLabel('${p['band']}', te),
                        askodoxFuFollowedText(p['followed_pct'], te),
                        if ('${p['last_reason'] ?? ''}'.isNotEmpty) '"${p['last_reason']}"',
                      ].join(' · ')),
                      // Owner 2026-12-18: these were inside a menu -- now in view, one tap each.
                      AskodoxOpenActions(key: Key('askodoxFollowUpActs-${p['id']}'), padding: const EdgeInsets.only(top: 6), [
                        for (final (v, label) in [
                          ('remind', askodoxWords(te, 'గుర్తు చేయి', 'Remind')),
                          ('whatsapp', askodoxWords(te, 'WhatsApp డ్రాఫ్ట్', 'WhatsApp draft')),
                          (
                            p['status'] == 'paused' ? 'active' : 'paused',
                            p['status'] == 'paused' ? (askodoxWords(te, 'మళ్ళీ మొదలు', 'Resume')) : (askodoxWords(te, 'కొన్నాళ్లు విరామం', 'Pause'))
                          ),
                          ('done', askodoxWords(te, 'పూర్తయింది', 'Finished')),
                        ])
                          AskodoxOpenAction(label, () async {
                            final id = '${p['id']}';
                            if (v == 'remind') return remind([id]);
                            if (v == 'whatsapp') {
                              try {
                                final draft = await repo.followUpWhatsApp(businessId, id);
                                final link = Uri.tryParse('${draft['url'] ?? ''}');
                                if (link != null) await launchUrl(link, mode: LaunchMode.externalApplication);
                              } catch (e) {
                                if (context.mounted) _say(context, _problem(e, te));
                              }
                              return;
                            }
                            try {
                              await repo.followUpStatus(businessId, id, v);
                            } catch (e) {
                              if (context.mounted) _say(context, _problem(e, te));
                            }
                            reload();
                          }, key: Key('askodoxFollowUpAct-${p['id']}-$v')),
                      ]),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

class _NewPlanSheet extends ConsumerStatefulWidget {
  const _NewPlanSheet({required this.businessId});
  final String businessId;

  @override
  ConsumerState<_NewPlanSheet> createState() => _NewPlanSheetState();
}

class _NewPlanSheetState extends ConsumerState<_NewPlanSheet> {
  List<AskodoxJson>? _templates;
  AskodoxJson? _picked;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _reward = TextEditingController();
  final List<TextEditingController> _tasks = [];
  final Map<int, String> _due = {};
  bool _busy = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      try {
        final te = mounted && _te(context);
        final data = await ref.read(askodoxPosRepositoryProvider).followUpTemplates(widget.businessId, te: te);
        if (mounted) setState(() => _templates = askodoxPosList(data['templates']));
      } catch (e) {
        if (mounted) setState(() => _error = _problem(e, _te(context)));
      }
    });
  }

  void _pick(AskodoxJson t) {
    setState(() {
      _picked = t;
      _tasks
        ..clear()
        ..addAll([for (final s in askodoxPosList(t['steps'])) TextEditingController(text: '${s['task']}')]);
      _due.clear();
    });
  }

  Future<void> _save() async {
    final te = _te(context);
    final t = _picked;
    if (t == null) return;
    if (_tasks.any((c) => askodoxFuNeedsFill(c.text))) {
      setState(() => _error = askodoxWords(te, '[ ] ఉన్న చోట నింపండి (డాక్టర్ / లేబుల్ రాసినట్టే)', 'Fill the [ ] parts as the doctor / label says'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await ref.read(askodoxPosRepositoryProvider).followUpCreate(
          widget.businessId,
          askodoxFuPlanBody(
              name: _name.text,
              phone: _phone.text,
              template: t,
              tasks: [for (final c in _tasks) c.text],
              dueDates: _due,
              reward: _reward.text));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = _problem(e, te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    final templates = _templates;
    final picked = _picked;
    final steps = picked == null ? const <AskodoxJson>[] : askodoxPosList(picked['steps']);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.85,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text(picked == null ? (askodoxWords(te, 'ఏ ప్లాన్?', 'Which plan?')) : '${picked['title']}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            if (templates == null && _error.isEmpty) const Center(child: CircularProgressIndicator()),
            if (picked == null && templates != null)
              for (final t in templates)
                Card(
                  child: ListTile(
                    key: Key('askodoxFollowUpTemplate-${t['key']}'),
                    title: Text('${t['title']}'),
                    subtitle: Text([for (final s in askodoxPosList(t['steps'])) '${s['task']}'].join(' · '),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: t['fits'] == true ? _chip(askodoxWords(te, 'మీకు సరిపోతుంది', 'Fits you'), color: AskodoxLook.good) : null,
                    onTap: () => _pick(t),
                  ),
                ),
            if (picked != null) ...[
              TextField(
                  key: const Key('askodoxFollowUpName'),
                  controller: _name,
                  decoration: InputDecoration(labelText: askodoxWords(te, 'కస్టమర్ పేరు', 'Customer name'))),
              TextField(
                  key: const Key('askodoxFollowUpPhone'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ (10 అంకెలు)', 'Phone (10 digits)'))),
              const SizedBox(height: 12),
              for (var i = 0; i < steps.length && i < _tasks.length; i++) ...[
                TextField(
                  key: Key('askodoxFollowUpTask-$i'),
                  controller: _tasks[i],
                  decoration: InputDecoration(
                    labelText: '${askodoxWords(te, 'స్టెప్', 'Step')} ${i + 1}'
                        '${'${steps[i]['times'] ?? ''}'.isEmpty ? '' : ' · ${steps[i]['times']}'}',
                    helperText: askodoxFuNeedsFill(_tasks[i].text) ? (askodoxWords(te, '[ ] నింపండి', 'Fill the [ ]')) : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (steps[i]['every'] == 'once')
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.event),
                      label: Text(_due[i] ?? (askodoxWords(te, 'తేదీ ఎంచుకోండి', 'Pick the date'))),
                      onPressed: () async {
                        final now = DateTime.now();
                        final day = await showDatePicker(
                            context: context, firstDate: now, lastDate: now.add(const Duration(days: 730)), initialDate: now);
                        if (day != null) {
                          setState(() => _due[i] =
                              '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}');
                        }
                      },
                    ),
                  ),
              ],
              TextField(
                  controller: _reward,
                  decoration: InputDecoration(
                      labelText: askodoxWords(te, 'బహుమతి (కావాలంటే) — ఉదా: 90% ఫాలో అయితే తగ్గింపు', 'Reward (optional)'))),
              const SizedBox(height: 16),
              SizedBox(
                height: 56,
                child: FilledButton(
                  key: const Key('askodoxFollowUpSave'),
                  onPressed: _busy ? null : _save,
                  child: Text(askodoxWords(te, 'కస్టమర్‌కి పంపు', 'Send to the customer')),
                ),
              ),
            ],
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
        ),
      ),
    );
  }
}
