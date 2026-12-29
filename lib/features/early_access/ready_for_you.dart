import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/flags/early_access.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart' show askodoxEarlyAccessOn;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../../core/i18n/app_words.dart';

/// READY FOR YOU (owner 2026-12-09, design docs/designs/interview-unlocks/): after the interview, the pages that fit
/// what this person said are open for them (already filled by the interview's yes). This card above the chat shows
/// them ONE at a time: అవును = open it now, సరిచెయ్యి = this one back to 🚧 and the next one shows (they can open it
/// again from the 🚧 page), కాదు = hide the card for today (owner 2026-12-20: no ఆపు). Nothing is sent to anyone and
/// nothing costs money.

/// The person's opened pages from `GET /api/me/early-access` (rows: id, page, route, name, why, how, state).
final ValueNotifier<List<Map<String, Object?>>> askodoxEarlyAccessPages = ValueNotifier(const []);

/// కాదు = no card until tomorrow (India day kept as yyyy-mm-dd), account-scoped key.
const askodoxReadyCardStopKey = 'askodox.earlyaccess.card.stop.v1';

String _today() {
  final d = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Reads the person's opened pages and keeps the router's list in step. Signed out = nothing changes.
Future<void> askodoxRefreshEarlyAccessPages(ApiClient api) async {
  if (!askodoxEarlyAccessOn || (api is SignedApiClient && !api.signedIn)) return;
  try {
    final r = await api.get<Map<String, Object?>>('/api/me/early-access').timeout(const Duration(seconds: 10));
    if (r is! ApiSuccess<Map<String, Object?>>) return;
    final rows = [
      for (final p in (r.data['pages'] as List?) ?? const [])
        if (p is Map) p.map((k, v) => MapEntry('$k', v)),
    ];
    await askodoxSetEarlyAccessUnlocked(rows);
    askodoxEarlyAccessPages.value = rows;
  } catch (_) {}
}

/// The person's yes / no for one page; the router follows at once.
Future<void> askodoxAnswerEarlyAccessPage(ApiClient api, Object? id, String answer) async {
  final rows = [
    for (final p in askodoxEarlyAccessPages.value) '${p['id']}' == '$id' ? {...p, 'state': answer} : p,
  ];
  askodoxEarlyAccessPages.value = rows;
  await askodoxSetEarlyAccessUnlocked(rows);
  try {
    await api.post<Map<String, Object?>>('/api/me/early-access/$id', body: {'answer': answer});
  } catch (_) {}
}

/// The row for [route] (by page template), or null.
Map<String, Object?>? askodoxEarlyAccessRowFor(String route) {
  final page = askodoxPageTemplate(route);
  for (final p in askodoxEarlyAccessPages.value) {
    if ('${p['page']}' == page) return p;
  }
  return null;
}

/// The interview's "open / show" buttons: a page the person opens themselves counts as their yes.
Future<void> askodoxEarlyAccessOpened(ApiClient api, String route) async {
  final row = askodoxEarlyAccessRowFor(route);
  if (row != null && '${row['state']}' == 'new') await askodoxAnswerEarlyAccessPage(api, row['id'], 'yes');
}

/// The next page waiting for the person's answer, or null.
Map<String, Object?>? askodoxNextReadyPage(List<Map<String, Object?>> rows) {
  for (final p in rows) {
    if ('${p['state']}' == 'new' && '${p['route'] ?? ''}'.startsWith('/')) return p;
  }
  return null;
}

class AskodoxReadyForYouCard extends ConsumerStatefulWidget {
  const AskodoxReadyForYouCard({super.key});

  @override
  ConsumerState<AskodoxReadyForYouCard> createState() => _AskodoxReadyForYouCardState();
}

class _AskodoxReadyForYouCardState extends ConsumerState<AskodoxReadyForYouCard> {
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readStop());
  }

  Future<void> _readStop() async {
    try {
      final day = (await SharedPreferences.getInstance()).getString(askodoxReadyCardStopKey);
      if (mounted && day == _today()) setState(() => _stopped = true);
    } catch (_) {}
  }

  Future<void> _stop() async {
    askodoxHushGuide();
    setState(() => _stopped = true);
    try {
      await (await SharedPreferences.getInstance()).setString(askodoxReadyCardStopKey, _today());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!askodoxEarlyAccessOn || _stopped) return const SizedBox.shrink();
    return ValueListenableBuilder<List<Map<String, Object?>>>(
      valueListenable: askodoxEarlyAccessPages,
      builder: (context, rows, _) {
        final page = askodoxNextReadyPage(rows);
        if (page == null) return const SizedBox.shrink();
        final te = Localizations.localeOf(context).languageCode == 'te';
        final waiting = rows.where((p) => '${p['state']}' == 'new').length;
        final api = ref.read(askodoxSignedApiProvider);
        final name = '${page['name'] ?? ''}';
        final why = '${page['why'] ?? ''}';
        final how = '${page['how'] ?? ''}';
        final free = askodoxWords(te, 'ఉచితం · మీ అనుమతి లేకుండా ఎవరికీ ఏదీ పంపదు', 'Free · nothing is sent without your yes');
        return Container(
          key: const Key('askodoxReadyForYou'),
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
                child: Text(
                    te ? 'మీకోసం రెడీ చేశాం ($waiting)' : askodoxFill('Made ready for you ({0})', [waiting]),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              IconButton(
                key: const Key('askodoxReadyForYouHear'),
                tooltip: askodoxWords(te, 'వినండి', 'Listen'),
                icon: const Icon(Icons.volume_up_rounded),
                onPressed: () => unawaited(ref
                    .read(askodoxGuideSpeakerProvider)('$name. $why. $how. $free', te ? 'te' : 'en')
                    .catchError((_) {})),
              ),
            ]),
            Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            if (why.isNotEmpty) Text(why, style: TextStyle(color: AskodoxLook.muted)),
            const SizedBox(height: 2),
            Text(free, style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(
                key: const Key('askodoxReadyForYouYes'),
                onPressed: () {
                  unawaited(askodoxAnswerEarlyAccessPage(api, page['id'], 'yes'));
                  context.push('${page['route']}');
                },
                child: Text(askodoxWords(te, 'చూపించు', 'Show me')),
              ),
              // Another one (registry key 'askodoxReadyForYouLater'): this page back to 🚧, the next one shows.
              OutlinedButton(
                key: const Key('askodoxReadyForYouLater'),
                onPressed: () => unawaited(askodoxAnswerEarlyAccessPage(api, page['id'], 'no')),
                child: Text(waiting > 1 ? askodoxWords(te, 'ఇంకోటి', 'Another one') : askodoxWords(te, 'ఇది వద్దు', 'Not this')),
              ),
              // Later (registry key 'askodoxReadyForYouStop'): no card until tomorrow, nothing lost.
              TextButton(
                key: const Key('askodoxReadyForYouStop'),
                onPressed: _stop,
                child: Text(askodoxWords(te, 'తర్వాత', 'Later')),
              ),
            ]),
          ]),
        );
      },
    );
  }
}
