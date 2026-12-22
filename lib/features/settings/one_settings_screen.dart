import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/diagnostics/test_mode.dart';
import '../../core/flags/askodox_release_phase.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/update/patch_status.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/back_arrow.dart';
import '../../shared/widgets/header_menu.dart';
import '../agents/agent_pages.dart';
import '../agents/agent_picker.dart';
import '../home/domain/shopping_mode.dart';
import '../money_home/money_home_pages.dart';
import '../profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;

/// SETTINGS of the ONE SETUP (owner 2026-12-22, docs/designs/one-setup/): what a person sets once and leaves. Rows only
/// lead to the pages that exist; daily work is never listed here (it lives under the agent button in the chat box).
class AskodoxOneSettingsScreen extends ConsumerWidget {
  const AskodoxOneSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final seller = ref.watch(askodoxSellerModeProvider);
    final color = askodoxSideColor(seller);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final profile = ref.watch(askodoxUserProfileProvider).valueOrNull;
    final name = [profile?.name, profile?.lastName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
    final side = ref.watch(askodoxSidePagesProvider).valueOrNull;
    final have = {for (final p in side?.pages ?? const <AskodoxLaunchPage>[]) p.id: p};
    void go(String value) => unawaited(askodoxRunMenuChoice(context, ref, value, te: te));

    Widget row(String key, IconData icon, String text, VoidCallback onTap, {Color? tint, String? line}) => InkWell(
          key: ValueKey('askodoxSetup-$key'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(children: [
              Icon(icon, size: 24, color: tint ?? color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: tint ?? AskodoxLook.text)),
                  if (line != null) Text(line, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                ]),
              ),
              if (tint == null) Icon(Icons.chevron_right_rounded, color: AskodoxLook.muted),
            ]),
          ),
        );
    Widget page(String id, {String? name}) => row(id, have[id]!.icon, name ?? askodoxWords(te, have[id]!.te, have[id]!.en),
        () => askodoxOpenAgentPage(context, have[id]!, side?.shop));
    Widget group(String title, List<Widget> rows) => rows.isEmpty
        ? const SizedBox.shrink()
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 4),
              child: Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
            ),
            ...rows,
            Divider(color: AskodoxLook.line, height: 13),
          ]);

    final voiceIds = seller ? const ['s.voice'] : const ['b.voice', 'b.apps', 'b.language'];
    return Scaffold(
      key: const Key('askodoxOneSettings'),
      backgroundColor: AskodoxLook.bgTop,
      appBar: AskodoxAppBar(leading: const AskodoxBackArrow(), title: Text(askodoxWords(te, 'సెట్టింగ్స్', 'Settings'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
            row('me', Icons.person_outline_rounded, name.isEmpty ? askodoxWords(te, 'నా వివరాలు', 'My details') : name,
                () => go(signedIn ? askodoxProfileDetailsMenuValue : '/onboarding?signin=1'),
                line: signedIn
                    ? (name.isEmpty ? null : askodoxWords(te, 'నా వివరాలు మార్చు', 'Change my details'))
                    : askodoxWords(te, 'సైన్ ఇన్ చేయండి', 'Sign in')),
            // Owner 2026-12-22: this page repeated the shop's own pages; it opens only when it holds more (phase 2).
            if (askodoxPhase2) row('more', Icons.badge_outlined, askodoxWords(te, 'నా పాత్రలు, వీడియోలు, లిస్టింగ్‌లు', 'My roles, videos, listings'),
                () => go('/profile')),
            if (seller)
              group(askodoxWords(te, 'నా షాప్', 'My shop'), [
                for (final id in askodoxSellerSetupIds)
                  if (have[id] != null && !voiceIds.contains(id)) page(id),
              ]),
            group(askodoxWords(te, 'సౌండ్ & నోటిఫికేషన్లు', 'Sound & notifications'), [
              for (final id in voiceIds)
                if (have[id] != null)
                  page(id, name: id == 'b.language' ? askodoxWords(te, 'పేమెంట్ వాయిస్ భాష', 'Payment voice language') : null),
              row('notifications', Icons.notifications_none_rounded, askodoxWords(te, 'నోటిఫికేషన్లు', 'Notifications'),
                  () => go('/settings/notifications')),
              row('phone', Icons.health_and_safety_outlined, askodoxWords(te, 'ఫోన్ ఆరోగ్యం', 'Phone health'),
                  () => go('/phone-health')),
              row('glasses', Icons.headset_mic_rounded, askodoxWords(te, 'గ్లాసెస్ మోడ్', 'Glasses Mode'), () => go('/glasses')),
            ]),
            group(askodoxWords(te, 'యాప్', 'App'), [
              row('language', Icons.language_rounded, askodoxWords(te, 'భాష', 'Language'), () => go(askodoxLanguageMenuValue)),
              row('location', Icons.location_on_outlined, askodoxWords(te, 'లొకేషన్', 'Location'), () => go('/location')),
              row('help', Icons.visibility_outlined, askodoxWords(te, 'సహాయ మోడ్స్', 'Help modes'), () => go('/me/guide-help')),
              const SizedBox(height: 6),
              AskodoxThemeRow(te: te, color: color),
              const SizedBox(height: 6),
            ]),
            group(askodoxWords(te, 'ఇంకా', 'More'), [
              row('care', Icons.support_agent_rounded, askodoxWords(te, 'సమస్య చెప్పండి', 'Tell a problem'),
                  () => go(askodoxCareMenuValue)),
              row('credits', Icons.bolt_rounded, askodoxWords(te, 'AI క్రెడిట్స్', 'AI Credits'), () => go('/me/ai-credits')),
              row('account', Icons.privacy_tip_outlined,
                  askodoxWords(te, 'ఖాతా, ప్రైవసీ & మెమరీ', 'Account, privacy & memory'), () => go(askodoxSettingsMenuValue)),
              row('ideas', Icons.lightbulb_outline, askodoxWords(te, 'సలహాలు & సూచనలు', 'Ideas & suggestions'),
                  () => go('/me/ideas')),
              row('partner', Icons.two_wheeler,
                  askodoxWords(te, 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి', 'Become a driver / delivery partner'),
                  () => go(askodoxJoinMenuValue)),
            ]),
            group(askodoxWords(te, 'ASKODOX గురించి', 'About ASKODOX'), [
              for (final (id, icon, en, tel, url) in askodoxCompanyLinks) row(id, icon, askodoxWords(te, tel, en), () => go(url)),
            ]),
            if (AskodoxPatchWatcher.instance.runningPatch != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                // Staff / testers only: a tap opens the test tools (nobody else sees or needs them).
                child: GestureDetector(
                  key: const Key('askodoxSetupPatch'),
                  behavior: HitTestBehavior.opaque,
                  onTap: ref.watch(askodoxTestModeProvider).allowed ? () => context.push('/test-guide') : null,
                  child: Text('${askodoxWords(te, 'ప్యాచ్', 'Patch')} ${AskodoxPatchWatcher.instance.runningPatch}',
                      style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                ),
              ),
            if (signedIn)
              row('signout', Icons.logout_rounded, askodoxWords(te, 'లాగ్ అవుట్', 'Logout'), () => go(askodoxSignOutMenuValue),
                  tint: AskodoxLook.bad),
          ]),
        ),
      ),
    );
  }
}
