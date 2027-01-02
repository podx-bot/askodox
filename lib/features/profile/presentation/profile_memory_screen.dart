import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/open_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/providers/backend_providers.dart';
import '../../home/data/home_for_you.dart';
import '../data/profile_memory_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/talk_lines.dart';

/// Profile -> "What ASKODOX remembers": the needs / offers kept from the
/// person's conversations, by role, plus what they told about themselves
/// ("About you", owner 2026-12-01). Always used like History: they can
/// correct, close, delete one or all. Private unless they publish with consent.
class ProfileMemoryScreen extends ConsumerWidget {
  const ProfileMemoryScreen({super.key});

  static String roleLabel(String role, bool te) => switch (role) {
        'buyer' => askodoxWords(te, 'బయ్యర్', 'Buyer'),
        'seller' => askodoxWords(te, 'సెల్లర్', 'Seller'),
        'service_provider' => askodoxWords(te, 'సేవ అందించేవారు', 'Service provider'),
        'service_taker' => askodoxWords(te, 'సేవ / ఉద్యోగం కోరేవారు', 'Looking for a service or job'),
        _ => role,
      };

  static String statusLabel(String status, bool te) => switch (status) {
        'active' => askodoxWords(te, 'యాక్టివ్', 'Active'),
        'updated' => askodoxWords(te, 'మారింది', 'Updated'),
        'completed' => askodoxWords(te, 'పూర్తయింది', 'Completed'),
        'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
        'expired' => askodoxWords(te, 'గడువు ముగిసింది', 'Expired'),
        _ => status,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String t(String en, String tel) => te ? tel : askodoxInWords(en);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final memory = ref.watch(profileMemoryProvider);
    final repo = ref.read(profileMemoryRepositoryProvider);
    Future<void> act(Future<bool> Function() call) async {
      final home = ref.read(askodoxHomeForYouProvider.notifier); // before the wait: the page may be gone
      final ok = await call();
      unawaited(home.forgotten()); // the first page's lines were made from it
      ref.invalidate(profileMemoryProvider);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t('Could not save. Try again.', askodoxTalk('సేవ్ కాలేదు. మళ్లీ ప్రయత్నించండి.')))));
      }
    }

    return Scaffold(
      appBar: AskodoxAppBar(title: Text(t('What ASKODOX remembers', 'ASKODOX గుర్తుంచుకున్నవి'))),
      body: !signedIn
          ? Center(child: Text(t('Sign in to see your memory.', 'సైన్ ఇన్ చేయండి.')))
          : memory.when(
              loading: () => const AskodoxPageLoading(),
              error: (_, __) => Center(
                child: TextButton(
                  key: const Key('askodoxMemoryRetry'),
                  onPressed: () => ref.invalidate(profileMemoryProvider),
                  child: Text(t('Could not load. Retry', askodoxTalk('లోడ్ కాలేదు. మళ్లీ'))),
                ),
              ),
              data: (data) {
                final items = data?.items ?? const <AskodoxMemoryItem>[];
                final facts = data?.facts ?? const <AskodoxMemoryFact>[];
                final byRole = <String, List<AskodoxMemoryItem>>{};
                for (final item in items) {
                  byRole.putIfAbsent(item.role, () => []).add(item);
                }
                return ListView(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    // Owner 2026-12-01: memory is always used, like History -- no on / off switch and no consent
                    // card. Someone who switched it off earlier still sees it is off and can turn it back on.
                    if (data != null && !data.enabled)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: FilledButton.icon(
                          key: const Key('askodoxMemoryEnabled'),
                          icon: const Icon(Icons.history_rounded),
                          label: Text(t('Memory is off. Turn it on', 'మెమరీ ఆఫ్‌లో ఉంది. ఆన్ చేయండి')),
                          onPressed: () => act(() => repo.setEnabled(true)),
                        ),
                      ),
                    // Canvas "Saved" (owner 2026-11-29): one plain line on who sees it and how to forget.
                    Container(
                      key: const Key('askodoxMemoryOnlyYou'),
                      margin: const EdgeInsets.only(top: 4, bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                          color: AskodoxLook.sheet,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AskodoxLook.line, width: 1.5)),
                      child: Row(children: [
                        Icon(Icons.lock_outline_rounded, color: AskodoxLook.accentText),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(t(
                                'For answers that fit you, ASKODOX keeps what you told it in chat. It updates when you '
                                    'say something new. Delete any one you do not want. Only you see these; never OTPs, '
                                    'passwords or card numbers.',
                                'మీకు తగ్గ సమాధానాల కోసం మీరు చాట్‌లో చెప్పిన వివరాలు ASKODOX గుర్తుపెట్టుకుంటుంది. కొత్తగా '
                                    'చెప్పినప్పుడు అప్‌డేట్ అవుతాయి. వద్దనుకున్నది తీసేయొచ్చు. ఇవి మీకు మాత్రమే; OTP, '
                                    'పాస్‌వర్డ్, కార్డ్ నంబర్లు ఎప్పుడూ ఉంచం.'))),
                      ]),
                    ),
                    if (facts.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 4),
                        child: Text(t('About you', 'మీ గురించి'),
                            key: const Key('askodoxMemoryAboutYou'),
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
                      ),
                      for (final fact in facts)
                        Card(
                          key: ValueKey('askodoxMemoryFact-${fact.id}'),
                          child: ListTile(
                            title: Text.rich(TextSpan(children: [
                              TextSpan(text: '${fact.label}: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                              TextSpan(text: fact.value),
                            ])),
                            trailing: IconButton(
                              key: ValueKey('askodoxMemoryFactDelete-${fact.id}'),
                              tooltip: t('Delete', 'తీసేయండి'),
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () => act(() => repo.deleteFact(fact.id)),
                            ),
                          ),
                        ),
                    ],
                    if (items.isEmpty && facts.isEmpty)
                      Padding(
                        key: const Key('askodoxMemoryEmpty'),
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(t('Nothing remembered yet.', 'ఇంకా ఏదీ గుర్తుంచుకోలేదు.')),
                      ),
                    for (final entry in byRole.entries) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 4),
                        child: Text(roleLabel(entry.key, te),
                            key: ValueKey('askodoxMemoryRole-${entry.key}'),
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
                      ),
                      for (final item in entry.value)
                        Card(
                          key: ValueKey('askodoxMemoryItem-${item.id}'),
                          child: ListTile(
                            title: Text(item.subject),
                            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text([
                                statusLabel(item.status, te),
                                if (item.category.isNotEmpty) item.category,
                                for (final e in item.details.entries.take(4)) '${e.key}: ${e.value}',
                              ].join(' · ')),
                              // Owner 2026-12-18: the actions were inside a menu -- now in view, one tap each.
                              AskodoxOpenActions(key: ValueKey('askodoxMemoryMenu-${item.id}'), padding: const EdgeInsets.only(top: 6), [
                                AskodoxOpenAction(t('Correct', 'సరిచేయి'), () async {
                                  final text = await _ask(context, t('Correct it', 'సరిచేయండి'), item.subject);
                                  if (text != null && text.trim().isNotEmpty) {
                                    await act(() => repo.correct(item.id, {'subject': text.trim()}));
                                  }
                                }, key: ValueKey('askodoxMemoryEdit-${item.id}')),
                                AskodoxOpenAction(t('Mark completed', 'పూర్తయింది'),
                                    () => act(() => repo.correct(item.id, {'status': 'completed'})),
                                    key: ValueKey('askodoxMemoryDone-${item.id}')),
                                AskodoxOpenAction(t('Cancel', 'రద్దు'), () => act(() => repo.correct(item.id, {'status': 'cancelled'}))),
                                if (item.status != 'active')
                                  AskodoxOpenAction(t('Make active again', 'మళ్లీ యాక్టివ్'),
                                      () => act(() => repo.correct(item.id, {'status': 'active'}))),
                                AskodoxOpenAction(t('Delete', 'తొలగించు'), () async {
                                  if (await askodoxAskYes(context, t('Delete this?', 'ఇది తొలగించాలా?'), te: te)) {
                                    await act(() => repo.delete(item.id));
                                  }
                                }, key: ValueKey('askodoxMemoryDelete-${item.id}'), danger: true),
                              ]),
                            ]),
                          ),
                        ),
                    ],
                    if (items.isNotEmpty || facts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: OutlinedButton.icon(
                          key: const Key('askodoxMemoryDeleteAll'),
                          icon: const Icon(Icons.delete_sweep_outlined),
                          label: Text(t('Delete everything remembered', 'గుర్తుంచుకున్నవన్నీ తొలగించు')),
                          onPressed: () async {
                            final sure = await showDialog<bool>(
                              context: context,
                              builder: (dialog) => AlertDialog(
                                content: Text(t('Delete everything ASKODOX remembers? This cannot be undone.',
                                    'అన్నీ తొలగించాలా? ఇది తిరిగి రాదు.')),
                                actions: [
                                  TextButton(
                                      onPressed: () => Navigator.pop(dialog, false), child: Text(t('Keep', 'ఉంచు'))),
                                  TextButton(
                                      key: const Key('askodoxMemoryDeleteAllConfirm'),
                                      onPressed: () => Navigator.pop(dialog, true),
                                      child: Text(t('Delete', 'తొలగించు'))),
                                ],
                              ),
                            );
                            if (sure == true) await act(repo.deleteAll);
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }

  static Future<String?> _ask(BuildContext context, String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: TextField(key: const Key('askodoxMemoryEditField'), controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          TextButton(
              key: const Key('askodoxMemoryEditSave'),
              onPressed: () => Navigator.pop(dialog, controller.text),
              child: const Text('Save')),
        ],
      ),
    );
  }
}
