import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../shared/widgets/askodox_app_bar.dart';
import '../../../shared/widgets/back_arrow.dart';
import '../../pos/data/pos_repository.dart';
import '../../profile/data/user_profile_repository.dart';
import 'join_card.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// The caller's own application (null = never applied, or it could not be read: the form is shown either way).
final askodoxMyPartnerProvider = FutureProvider.autoDispose<AskodoxJson?>((ref) async {
  if (ref.watch(authSessionProvider).user == null) return null;
  try {
    final mine = (await ref.watch(askodoxPosRepositoryProvider).partnerMine())['partner'];
    return mine is Map ? Map<String, Object?>.from(mine) : null;
  } catch (_) {
    return null;
  }
});

/// `/me/join-partner` (owner phone 2026-12-22: "I tapped delivery, it only told me something and asked how to join; the
/// real thing never came"): the form itself, name and town filled in. Applied already = where the application stands.
class AskodoxJoinPartnerScreen extends ConsumerWidget {
  const AskodoxJoinPartnerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final signedIn = ref.watch(authSessionProvider).user != null;
    final mine = ref.watch(askodoxMyPartnerProvider);
    final profile = ref.watch(askodoxUserProfileProvider);
    return Scaffold(
      key: const Key('askodoxJoinPartnerPage'),
      backgroundColor: AskodoxLook.bgTop,
      appBar: AskodoxAppBar(
          leading: const AskodoxBackArrow(), title: Text(askodoxWords(te, 'డెలివరీ పార్ట్‌నర్', 'Delivery partner'))),
      body: !signedIn
          ? _Say(
              text: askodoxWords(te, 'చేరడానికి ముందు సైన్ ఇన్ చేయండి.', 'Sign in first to join.'),
              button: askodoxWords(te, 'సైన్ ఇన్', 'Sign in'),
              onTap: () => context.push('/onboarding?signin=1'))
          : mine.isLoading || profile.isLoading
              ? const AskodoxPageLoading()
              : _body(te, mine.valueOrNull, profile.valueOrNull),
    );
  }

  Widget _body(bool te, AskodoxJson? mine, AskodoxUserProfile? me) {
    final status = '${mine?['status'] ?? ''}';
    final note = '${mine?['review_note'] ?? ''}'.trim();
    // Staff sent it back (or said no): the form again, with what they wrote.
    final again = status == 'DRAFT' || status == 'REJECTED';
    final line = switch (status) {
      '' => null,
      'ACTIVE' => askodoxWords(te, 'మీరు ASKODOX పార్ట్‌నర్. దగ్గర్లో డెలివరీ / రైడ్ వస్తే ఇక్కడికే నోటిఫికేషన్ వస్తుంది.',
          'You are an ASKODOX partner. A delivery or ride near you comes as a notification.'),
      'DISABLED' => askodoxWords(te, 'మీ పార్ట్‌నర్ ఖాతా ఆఫ్‌లో ఉంది.', 'Your partner account is off.'),
      'DRAFT' || 'REJECTED' => askodoxWords(te, 'దరఖాస్తులో కొంచెం సరిచేయాలి. కింద మార్చి మళ్ళీ పంపండి.',
          'Your application needs a change. Correct it below and send it again.'),
      _ => askodoxWords(te, 'మీ దరఖాస్తు అందింది. ASKODOX సిబ్బంది పత్రాలు చూస్తున్నారు.',
          'Your application is here. ASKODOX staff are checking your papers.'),
    };
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      if (line != null) _Say(text: line, note: note),
      if (line == null || again)
        AskodoxJoinCard(
          te: te,
          open: true,
          again: again,
          name: '${mine?['name'] ?? [me?.name, me?.lastName].whereType<String>().join(' ')}'.trim(),
          town: '${mine?['town'] ?? askodoxTownOf(me?.address)}',
        ),
    ]);
  }
}

/// "12-3, Main road, Vuyyuru, Andhra Pradesh 521165" -> "Vuyyuru": the part before the State; one part = that part.
String askodoxTownOf(String? address) {
  final parts = [for (final p in (address ?? '').split(',')) if (p.trim().isNotEmpty) p.trim()];
  if (parts.isEmpty) return '';
  return parts.length == 1 ? parts.single : parts[parts.length - 2];
}

class _Say extends StatelessWidget {
  const _Say({required this.text, this.note = '', this.button, this.onTap});
  final String text, note;
  final String? button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text,
              key: const Key('askodoxJoinStatus'),
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(note, style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
          ],
          if (button != null) ...[
            const SizedBox(height: 16),
            FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: AskodoxLook.accent,
                    foregroundColor: AskodoxLook.onAccent,
                    minimumSize: const Size(120, 52)),
                onPressed: onTap,
                child: Text(button!)),
          ],
        ]),
      );
}
