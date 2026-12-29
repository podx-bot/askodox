import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../shared/widgets/askodox_app_bar.dart';
import '../../../shared/widgets/back_arrow.dart';
import '../../../shared/widgets/big_tile.dart';
import '../../money_home/earn_start.dart' show askodoxPartnerTiles;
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
class AskodoxJoinPartnerScreen extends ConsumerStatefulWidget {
  const AskodoxJoinPartnerScreen({super.key, this.kind = ''});

  /// `?as=delivery | driver | home`: that work's own form. '' = asked first with three pictures (owner 2026-12-29).
  final String kind;

  @override
  ConsumerState<AskodoxJoinPartnerScreen> createState() => _AskodoxJoinPartnerScreenState();
}

class _AskodoxJoinPartnerScreenState extends ConsumerState<AskodoxJoinPartnerScreen> {
  late String _kind = askodoxJoinKinds.containsKey(widget.kind) ? widget.kind : '';
  bool _sentOpen = false;

  @override
  Widget build(BuildContext context) {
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
    final fill = line == null || again;
    // A correction is of the application already sent, so its work is not asked again.
    if (line == null && _kind.isEmpty) {
      return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text(askodoxWords(te, 'ఏ పని చేస్తారు?', 'Which work do you do?'),
            style: TextStyle(fontSize: 24, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        const SizedBox(height: 12),
        AskodoxBigTiles(tiles: askodoxPartnerTiles(te, (k) => setState(() => _kind = k))),
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      if (line != null && fill) _Say(text: line, note: note),
      if (line != null && !fill) ..._stands(te, status, line, mine!),
      if (fill) ...[
        if (!again)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('askodoxJoinOtherWork'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _kind = ''),
              child: Text(askodoxWords(te, 'వేరే పని', 'Another work')),
            ),
          ),
        AskodoxJoinCard(
          key: ValueKey('askodoxJoinForm-$_kind'),
          te: te,
          open: true,
          again: again,
          kind: again ? '' : _kind,
          name: '${mine?['name'] ?? [me?.name, me?.lastName].whereType<String>().join(' ')}'.trim(),
          town: '${mine?['town'] ?? askodoxTownOf(me?.address)}',
          onSent: () => ref.invalidate(askodoxMyPartnerProvider),
        ),
      ],
    ]);
  }

  /// Where the application stands, in three steps (it was two lines on an empty page), and what was sent.
  List<Widget> _stands(bool te, String status, String line, AskodoxJson mine) {
    final active = status == 'ACTIVE', off = status == 'DISABLED';
    final steps = [
      askodoxWords(te, 'దరఖాస్తు అందింది', 'Application received'),
      active ? askodoxWords(te, 'పత్రాలు చూశాం', 'Papers checked') : askodoxWords(te, 'పత్రాలు చూస్తున్నాం', 'Checking your papers'),
      askodoxWords(te, 'పని మొదలు', 'Work starts'),
    ];
    final now = active ? 2 : 1;
    final sent = <String>[
      '${mine['name'] ?? ''}',
      '${mine['town'] ?? ''}',
      [for (final x in [...?(mine['services'] as List?), ...?(mine['trades'] as List?)]) askodoxJoinServiceName('$x', te)].join(', '),
    ].where((x) => x.trim().isNotEmpty);
    return [
      Container(
        height: 150,
        margin: const EdgeInsets.only(bottom: 20),
        decoration: BoxDecoration(color: AskodoxLook.saidTint, borderRadius: BorderRadius.circular(24)),
        child: ExcludeSemantics(child: Icon(Icons.two_wheeler, size: 92, color: AskodoxLook.accentText)),
      ),
      if (!off)
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: i < now ? AskodoxLook.good : (i == now ? AskodoxLook.accent : AskodoxLook.line),
                child: i < now
                    ? Icon(Icons.check_rounded, color: AskodoxLook.inkOn(AskodoxLook.good))
                    : Text('${i + 1}',
                        style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: i == now ? AskodoxLook.onAccent : AskodoxLook.inkOn(AskodoxLook.line))),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(steps[i],
                    style: TextStyle(
                        fontSize: 19,
                        height: 1.4,
                        fontWeight: i == now ? FontWeight.w700 : FontWeight.w600,
                        color: i > now ? AskodoxLook.muted : AskodoxLook.text)),
              ),
            ]),
          ),
      Text(
          active || off
              ? line
              : askodoxWords(te, 'జవాబు ఈ పేజీలోనే కనిపిస్తుంది. మీరు ఇప్పుడు ఏమీ చేయనక్కర్లేదు.',
                  'The answer shows on this page. There is nothing for you to do now.'),
          key: const Key('askodoxJoinStatus'),
          style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.text)),
      const SizedBox(height: 16),
      if (active) ...[
        FilledButton(
          key: const Key('askodoxJoinMyDeliveries'),
          style: FilledButton.styleFrom(
              backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent, minimumSize: const Size.fromHeight(56)),
          onPressed: () => context.push('/me/deliveries'),
          child: Text(askodoxWords(te, 'నా డెలివరీ పని', 'My delivery work')),
        ),
        const SizedBox(height: 12),
      ],
      OutlinedButton(
        key: const Key('askodoxJoinSent'),
        style: OutlinedButton.styleFrom(foregroundColor: AskodoxLook.text, minimumSize: const Size.fromHeight(56)),
        onPressed: () => setState(() => _sentOpen = !_sentOpen),
        child: Text(_sentOpen ? askodoxWords(te, 'మూసేయి', 'Close') : askodoxWords(te, 'నేను పంపినవి చూడు', 'See what I sent')),
      ),
      if (_sentOpen)
        for (final x in sent)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(x, style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.text))),
    ];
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
