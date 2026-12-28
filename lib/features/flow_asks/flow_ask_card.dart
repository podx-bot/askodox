import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxHushGuide;
import '../../core/i18n/app_words.dart';

/// MANAGER AGENT ASK (owner 2026-12-22, design docs/designs/agents-chat-first/ section 12): the first unfinished
/// setup step of a new shop, asked by the server's flow watch after the person had a day to do it alone. One card
/// above the chat: అవును = open the step, సరిచెయ్యి = open it to change, కాదు = never asked about this setup again.

/// Open asks from `GET /api/me/flow-asks` (rows: flow, subject, step, key, route, group, text).
final ValueNotifier<List<Map<String, Object?>>> askodoxFlowAsks = ValueNotifier(const []);

/// A new shop's setup, every step with done / not done (first 14 days; rows: flow, subject, steps[{step, done, route,
/// name}]). Design rule 2026-12-22: a first-time user sees a welcome + checklist, never an empty page.
final ValueNotifier<List<Map<String, Object?>>> askodoxFlowChecklist = ValueNotifier(const []);

/// కాదు on the checklist = hidden until tomorrow (India day), nothing lost.
String _hiddenDay = '';

String _today() {
  final d = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${d.year}-${d.month}-${d.day}';
}

Future<void> askodoxRefreshFlowAsks(ApiClient api, {String lang = 'te'}) async {
  if (api is SignedApiClient && !api.signedIn) return;
  try {
    final r = await api.get<Map<String, Object?>>('/api/me/flow-asks?lang=$lang').timeout(const Duration(seconds: 10));
    if (r is! ApiSuccess<Map<String, Object?>>) return;
    askodoxFlowAsks.value = [
      for (final a in (r.data['asks'] as List?) ?? const [])
        if (a is Map) a.map((k, v) => MapEntry('$k', v)),
    ];
    askodoxFlowChecklist.value = [
      for (final a in (r.data['checklist'] as List?) ?? const [])
        if (a is Map) a.map((k, v) => MapEntry('$k', v)),
    ];
  } catch (_) {}
}

/// Sends the answer and takes the card away at once (the server keeps the counters).
Future<void> askodoxAnswerFlowAsk(ApiClient api, Map<String, Object?> ask, String answer) async {
  askodoxFlowAsks.value = [
    for (final a in askodoxFlowAsks.value)
      if (!(a['flow'] == ask['flow'] && a['subject'] == ask['subject'])) a,
  ];
  try {
    final subject = Uri.encodeQueryComponent('${ask['subject'] ?? ''}');
    await api.post<Map<String, Object?>>('/api/me/flow-asks/${ask['flow']}/${ask['step']}?subject=$subject',
        body: {'answer': answer});
  } catch (_) {}
}

class AskodoxFlowAskCard extends ConsumerWidget {
  const AskodoxFlowAskCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<List<Map<String, Object?>>>(
      valueListenable: askodoxFlowAsks,
      builder: (context, asks, _) {
        if (asks.isEmpty) return const SizedBox.shrink();
        final ask = asks.first;
        final te = Localizations.localeOf(context).languageCode == 'te';
        final api = ref.read(askodoxSignedApiProvider);
        final route = '${ask['route'] ?? '/'}';
        void go(String answer) {
          askodoxHushGuide();
          unawaited(askodoxAnswerFlowAsk(api, ask, answer));
          if (answer != 'no' && route.startsWith('/') && route != '/') context.push(route);
        }

        return Container(
          key: const Key('askodoxFlowAsk'),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
              color: AskodoxLook.cardA,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AskodoxLook.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Icon(Icons.auto_awesome_rounded, size: 18, color: AskodoxLook.accentInk),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(askodoxWords(te, 'మీ షాప్ సెటప్', 'Your shop setup'),
                      style: const TextStyle(fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 4),
            Text('${ask['text'] ?? ''}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(
                key: const Key('askodoxFlowAskYes'),
                onPressed: () => go('yes'),
                child: Text(askodoxWords(te, 'అవును', 'Yes')),
              ),
              OutlinedButton(
                key: const Key('askodoxFlowAskEdit'),
                onPressed: () => go('edit'),
                child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')),
              ),
              TextButton(
                key: const Key('askodoxFlowAskNo'),
                onPressed: () => go('no'),
                child: Text(askodoxWords(te, 'కాదు', 'No')),
              ),
            ]),
          ]),
        );
      },
    );
  }
}

/// The setup checklist card (shown when no ask is waiting): steps with ✓, a progress line, ONE gold button for the next
/// step, కాదు = hide for today.
class AskodoxFlowChecklistCard extends ConsumerStatefulWidget {
  const AskodoxFlowChecklistCard({super.key});

  @override
  ConsumerState<AskodoxFlowChecklistCard> createState() => _AskodoxFlowChecklistCardState();
}

class _AskodoxFlowChecklistCardState extends ConsumerState<AskodoxFlowChecklistCard> {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Map<String, Object?>>>(
      valueListenable: askodoxFlowChecklist,
      builder: (context, lists, _) {
        if (lists.isEmpty || _hiddenDay == _today() || askodoxFlowAsks.value.isNotEmpty) return const SizedBox.shrink();
        final steps = [
          for (final s in (lists.first['steps'] as List?) ?? const [])
            if (s is Map) s.map((k, v) => MapEntry('$k', v)),
        ];
        final next = steps.where((s) => s['done'] != true).toList();
        if (steps.isEmpty || next.isEmpty) return const SizedBox.shrink();
        final te = Localizations.localeOf(context).languageCode == 'te';
        final done = steps.length - next.length;
        return Container(
          key: const Key('askodoxFlowChecklist'),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
              color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(te ? 'మీ షాప్ సెటప్: $done / ${steps.length}' : askodoxFill('Your shop setup: {0} / {1}', [done, steps.length]),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Icon(s['done'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                      size: 20, color: s['done'] == true ? AskodoxLook.good : AskodoxLook.muted),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text('${s['name'] ?? ''}',
                          style: TextStyle(
                              fontSize: 15,
                              color: s['done'] == true ? AskodoxLook.muted : AskodoxLook.text,
                              fontWeight: s['done'] == true ? FontWeight.w500 : FontWeight.w700))),
                ]),
              ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                  value: done / steps.length, minHeight: 6, color: AskodoxLook.good, backgroundColor: AskodoxLook.line),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxFlowChecklistNext'),
                  onPressed: () async {
                    final route = '${next.first['route'] ?? '/'}';
                    if (!route.startsWith('/') || route == '/') return;
                    final api = ref.read(askodoxSignedApiProvider);
                    await context.push(route);
                    await askodoxRefreshFlowAsks(api); // back from the step: its ✓ shows at once
                  },
                  child: Text(te ? 'తర్వాత: ${next.first['name']}' : askodoxFill('Next: {0}', [next.first['name']]),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              TextButton(
                key: const Key('askodoxFlowChecklistHide'),
                onPressed: () => setState(() => _hiddenDay = _today()),
                child: Text(askodoxWords(te, 'కాదు', 'No')),
              ),
            ]),
          ]),
        );
      },
    );
  }
}
