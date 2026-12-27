import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui/ui_switches.dart' show askodoxEyeShown;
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
import '../location/application/location_controller.dart';
import '../money_home/money_home_pages.dart';
import '../money_home/payment_voice_sheet.dart' show askodoxOpenPaymentVoice;
import '../money_home/shop_place_card.dart' show AskodoxShopPlaceFoundCard, askodoxShopPlaceFoundProvider;
import '../profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;

/// One line of Settings: picture, name, what it is set to now, arrow. The same line on every settings page.
class AskodoxSetupRow extends StatelessWidget {
  const AskodoxSetupRow(this.id, this.icon, this.text, this.onTap, {super.key, this.now = '', this.line, this.tint});

  final String id;
  final IconData icon;
  final String text;
  final VoidCallback onTap;

  /// What it is set to now ("తెలుగు", "Vuyyuru"), at the right.
  final String now;
  final String? line;
  final Color? tint;

  @override
  Widget build(BuildContext context) => InkWell(
        key: ValueKey('askodoxSetup-$id'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Row(children: [
            Icon(icon, size: 25, color: tint ?? AskodoxLook.accentText),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(text, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: tint ?? AskodoxLook.text)),
                if (line != null) Text(line!, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
              ]),
            ),
            if (now.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(now,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
              ),
            if (tint == null) Icon(Icons.chevron_right_rounded, color: AskodoxLook.muted),
          ]),
        ),
      );
}

/// The page around the lines: title, back arrow, the list.
class AskodoxSetupPage extends StatelessWidget {
  const AskodoxSetupPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AskodoxLook.bgTop,
        appBar: AskodoxAppBar(leading: const AskodoxBackArrow(), title: Text(title)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: children),
          ),
        ),
      );
}

/// SETTINGS of the ONE SETUP (owner 2026-12-22, docs/designs/one-setup/ + docs/designs/simple-settings/): what a person
/// sets once and leaves, ONE line per thing and no thing twice. Work (driver, bills ...) is never listed here: it lives
/// under the agent button in the chat box. A new setting goes INSIDE one of these lines, not as a new line.
class AskodoxOneSettingsScreen extends ConsumerWidget {
  const AskodoxOneSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = Localizations.localeOf(context).languageCode;
    final te = code == 'te';
    final seller = ref.watch(askodoxSellerModeProvider);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final profile = ref.watch(askodoxUserProfileProvider).valueOrNull;
    final name = [profile?.name, profile?.lastName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
    final side = ref.watch(askodoxSidePagesProvider).valueOrNull;
    final ids = {for (final p in side?.pages ?? const <AskodoxLaunchPage>[]) p.id};
    final place = ref.watch(locationControllerProvider);
    final language = [for (final (c, n) in askodoxLanguageChoices) if (c == code) n].firstOrNull ?? '';
    void go(String value) => unawaited(askodoxRunMenuChoice(context, ref, value, te: te));

    return AskodoxSetupPage(
      key: const Key('askodoxOneSettings'),
      title: askodoxWords(te, 'సెట్టింగ్స్', 'Settings'),
      children: [
        AskodoxSetupRow('me', Icons.person_outline_rounded, name.isEmpty ? askodoxWords(te, 'నా వివరాలు', 'My details') : name,
            () => go(signedIn ? askodoxProfileDetailsMenuValue : '/onboarding?signin=1'),
            line: signedIn
                ? (name.isEmpty ? null : askodoxWords(te, 'నా వివరాలు మార్చు', 'Change my details'))
                : askodoxWords(te, 'సైన్ ఇన్ చేయండి', 'Sign in')),
        if (askodoxPhase2)
          AskodoxSetupRow('more', Icons.badge_outlined,
              askodoxWords(te, 'నా పాత్రలు, వీడియోలు, లిస్టింగ్‌లు', 'My roles, videos, listings'), () => go('/profile')),
        Divider(color: AskodoxLook.line, height: 13),
        if (seller && askodoxSellerSetupIds.any((id) => id != 's.voice' && ids.contains(id)))
          AskodoxSetupRow('shop', Icons.storefront_outlined, askodoxWords(te, 'నా షాప్ సెటప్', 'My shop setup'),
              () => go('/me/setup/shop'),
              // Found by the phone, not answered yet: its card stands on that page.
              line: ref.watch(askodoxShopPlaceFoundProvider(side?.shop ?? '')).valueOrNull == null
                  ? null
                  : askodoxWords(te, 'షాప్ చోటు గుర్తించాను, చూసి చెప్పండి', 'I found your shop\'s place: look and tell me')),
        if (!seller || ids.contains('s.voice'))
          AskodoxSetupRow('voice', Icons.volume_up_rounded, askodoxWords(te, 'పేమెంట్ వాయిస్', 'Payment voice'),
              () => seller
                  ? unawaited(askodoxOpenPaymentVoice(context, businessId: side?.shop))
                  : go('/me/payments/phone')),
        AskodoxSetupRow('notifications', Icons.notifications_none_rounded,
            askodoxWords(te, 'నోటిఫికేషన్లు', 'Notifications'), () => go('/settings/notifications')),
        AskodoxSetupRow('language', Icons.language_rounded, askodoxWords(te, 'భాష', 'Language'),
            () => go(askodoxLanguageMenuValue), now: language),
        AskodoxSetupRow('location', Icons.location_on_outlined, askodoxWords(te, 'లొకేషన్', 'Location'),
            () => go('/location'), now: (place.displayLocation ?? '').split(',').first),
        const SizedBox(height: 4),
        AskodoxThemeRow(te: te, color: AskodoxLook.accentText),
        const SizedBox(height: 4),
        AskodoxSetupRow('credits', Icons.bolt_rounded, askodoxWords(te, 'AI క్రెడిట్స్', 'AI Credits'),
            () => go('/me/ai-credits')),
        Divider(color: AskodoxLook.line, height: 13),
        AskodoxSetupRow('help', Icons.support_agent_rounded, askodoxWords(te, 'సహాయం', 'Help'), () => go('/me/setup/help')),
        AskodoxSetupRow('account', Icons.privacy_tip_outlined, askodoxWords(te, 'ఖాతా & ప్రైవసీ', 'Account & privacy'),
            () => go(askodoxSettingsMenuValue)),
        if (signedIn)
          AskodoxSetupRow('signout', Icons.logout_rounded, askodoxWords(te, 'లాగ్ అవుట్', 'Logout'),
              () => go(askodoxSignOutMenuValue), tint: AskodoxLook.bad),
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
      ],
    );
  }
}

/// `/me/setup/help`: everything for someone who is stuck, in one place.
class AskodoxSetupHelpScreen extends ConsumerWidget {
  const AskodoxSetupHelpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    void go(String value) => unawaited(askodoxRunMenuChoice(context, ref, value, te: te));
    return AskodoxSetupPage(
      key: const Key('askodoxSetupHelp'),
      title: askodoxWords(te, 'సహాయం', 'Help'),
      children: [
        AskodoxSetupRow('care', Icons.support_agent_rounded, askodoxWords(te, 'సమస్య చెప్పండి', 'Tell a problem'),
            () => go(askodoxCareMenuValue), line: askodoxWords(te, 'చాట్‌లో వెంటనే జవాబు', 'Answered at once in the chat')),
        AskodoxSetupRow('phone', Icons.health_and_safety_outlined, askodoxWords(te, 'ఫోన్ ఆరోగ్యం', 'Phone health'),
            () => go('/phone-health'), line: askodoxWords(te, 'సౌండ్, నోటిఫికేషన్ రాకపోతే', 'When a sound or notification does not come')),
        AskodoxSetupRow('modes', askodoxEyeShown ? Icons.visibility_outlined : Icons.support_agent_rounded,
            askodoxWords(te, 'నేర్చుకోండి', 'Learn ASKODOX'), () => go('/me/guide-help'),
            line: askodoxWords(te, 'ప్రాక్టీస్, యాప్ టూర్, వాయిస్', 'Practice, app tour, voice')),
        AskodoxSetupRow('ideas', Icons.lightbulb_outline, askodoxWords(te, 'సలహాలు & సూచనలు', 'Ideas & suggestions'),
            () => go('/me/ideas')),
        AskodoxSetupRow('glasses', Icons.headset_mic_rounded, askodoxWords(te, 'గ్లాసెస్ మోడ్', 'Glasses Mode'), () => go('/glasses'),
            line: askodoxWords(te, 'Bluetooth బటన్‌తో మాట్లాడటం', 'Talking with a Bluetooth button')),
        for (final (id, icon, en, tel, url) in askodoxCompanyLinks)
          if (id == 'contact') AskodoxSetupRow(id, icon, askodoxWords(te, tel, en), () => go(url)),
      ],
    );
  }
}

/// `/me/setup/shop`: the shop's own set-once pages (only those this person has).
class AskodoxSetupShopScreen extends ConsumerWidget {
  const AskodoxSetupShopScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final side = ref.watch(askodoxSidePagesProvider).valueOrNull;
    final have = {for (final p in side?.pages ?? const <AskodoxLaunchPage>[]) p.id: p};
    return AskodoxSetupPage(
      key: const Key('askodoxSetupShop'),
      title: askodoxWords(te, 'నా షాప్ సెటప్', 'My shop setup'),
      children: [
        AskodoxShopPlaceFoundCard(shopId: side?.shop ?? '', margin: const EdgeInsets.only(bottom: 12)),
        for (final id in askodoxSellerSetupIds)
          if (id != 's.voice' && have[id] != null)
            AskodoxSetupRow(id, have[id]!.icon, askodoxWords(te, have[id]!.te, have[id]!.en),
                () => askodoxOpenAgentPage(context, have[id]!, side?.shop)),
      ],
    );
  }
}
