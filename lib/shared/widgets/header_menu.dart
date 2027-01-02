import 'dart:async';
import '../../config/theme/askodox_theme_choice.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/update/patch_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/sign_out.dart';
import '../../core/navigation/back_goes_home.dart';
import '../../core/flags/askodox_release_phase.dart';
import '../../core/ui/mode_names.dart';
import '../../core/providers/app_settings_provider.dart';
import '../../core/providers/backend_providers.dart';
import '../../features/business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import '../../features/home/domain/conversation_language.dart';
import '../../features/home/domain/shopping_mode.dart';
import '../../features/money_home/money_home_store.dart';
import '../../features/guide/eye_bar.dart' show askodoxEyeOnProvider;
import '../../features/guide/guide_help.dart' show askodoxGuideHelpProvider;
import '../../features/guide/in_app_guide.dart';
import '../../features/home/application/conversation_archive.dart'
    show AskodoxChatRequest, askodoxChatRequestProvider, askodoxConversationArchiveProvider;
import '../../features/profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import '../../features/profile/presentation/profile_editor.dart' show askodoxOpenProfileEditor;
import '../../features/profile/presentation/profile_screen.dart' show askodoxProfileViewProvider;
import 'chat_pins.dart';
import 'menu_picks.dart';
import 'page_use.dart';
import '../../features/pos/data/pos_repository.dart' show askodoxHubShows, askodoxPosRepositoryProvider, askodoxPosInt, askodoxPosMap;
import '../../features/pos/domain/pos_money.dart' show askodoxPaise;
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/meeting/meeting_logic.dart' show askodoxMeetingAgents, askodoxMeetingNoKey, AskodoxMeetingAgent;
import '../../core/i18n/app_words.dart';
import '../../core/ui/ui_switches.dart' show askodoxEyeShown, askodoxOneSetupOn;
import 'look_marks.dart';
import 'one_menu.dart';

/// Header Menu: ONE list of the places that already exist (no new screens,
/// no duplicate entry points -- each item opens the existing route).
class AskodoxMenuEntry {
  const AskodoxMenuEntry(this.key, this.route, this.icon, this.en, this.te);
  final String key;
  final String route;
  final IconData icon;
  final String en;
  final String te;
}

/// Only the places people open most often; everything else (roles, KYC,
/// plans, Travel Radio, studio, memory, privacy, settings) lives in the
/// Profile grid -- the last entry opens it.
const askodoxHeaderMenuEntries = <AskodoxMenuEntry>[
  AskodoxMenuEntry('business', '/business', Icons.storefront_outlined, 'My Business', 'నా వ్యాపారం'),
  AskodoxMenuEntry('listings', '/listings/mine', Icons.inventory_2_outlined, 'Listings & catalog', 'లిస్టింగ్‌లు & కేటలాగ్'),
  AskodoxMenuEntry('enquiries', '/orders/incoming', Icons.mark_email_unread_outlined, 'Customer enquiries', 'కస్టమర్ ఎంక్వైరీలు'),
  AskodoxMenuEntry('orders', '/orders/mine', Icons.receipt_long_outlined, 'My requests & orders', 'నా రిక్వెస్ట్‌లు & ఆర్డర్లు'),
  AskodoxMenuEntry('saved', '/watchlist', Icons.bookmark_border_rounded, 'Saved & history', 'సేవ్ చేసినవి & చరిత్ర'),
  AskodoxMenuEntry('mobility', '/mobility', Icons.local_shipping_outlined, 'Rides, parcels & delivery', 'రైడ్స్, పార్సెల్స్ & డెలివరీ'),
  AskodoxMenuEntry('more', askodoxProfileDetailsMenuValue, Icons.person_outline_rounded, 'My details (personal & business)',
      'నా వివరాలు (వ్యక్తిగత & బిజినెస్)'),
];

/// Menu value that is not a route: the ONE secure sign-out flow.
const askodoxSignOutMenuValue = '__sign_out__';

/// Menu value that opens the Screen Guide (moved here from its own header
/// icon -- owner, 2026-11-04: a cleaner header).
const askodoxGuideMenuValue = '__screen_guide__';

/// Menu value that opens Settings (location, voice, notifications, memory,
/// privacy, AI Credits). Owner 2026-11-09: settings live in the Menu so the
/// Profile page stays clean.
const askodoxSettingsMenuValue = '__settings__';

/// Owner 2026-11-18: personal + business details open from the Menu (the bottom tab became "Tools").
const askodoxProfileDetailsMenuValue = '__profile_details__';

/// Owner 2026-11-24: Customer care opens the ASKODOX chat (not the website) -- the chat studies the app, the person's
/// own bills / payments / orders and answers; only what it cannot solve becomes a ticket (email + Command Center).
const askodoxCareMenuValue = '__care__';

/// Owner 2026-12-01: "Become a driver / delivery partner — 0% commission" opens the join card in the chat.
const askodoxJoinMenuValue = '__join_partner__';

/// What the join menu row says in the chat (askodoxLooksLikeJoinAsk catches it).
String askodoxJoinOpening(bool te) =>
    askodoxWords(te, 'నేను డ్రైవర్ / డెలివరీ పార్ట్‌నర్‌గా చేరాలి', 'I want to join as a driver / delivery partner');

/// What Customer care says first in the chat.
String askodoxCareOpening(bool te) => askodoxWords(te, 'నేను కస్టమర్ కేర్‌తో మాట్లాడాలి', 'I want to talk to Customer Care');

/// Menu value that starts a clean conversation (the old one stays in History).
const askodoxNewChatMenuValue = '__new_chat__';

/// Menu value that opens the language choice (also on the header chip).
const askodoxLanguageMenuValue = '__language__';

/// The languages of the screens ('auto' = the phone's own). Answers need none: they follow what the person speaks.
const askodoxLanguageChoices = <(String, String)>[
  ('auto', 'Automatic'),
  ('en', 'English'), ('te', 'తెలుగు'), ('hi', 'हिन्दी'),
  ('ta', 'தமிழ்'), ('kn', 'ಕನ್ನಡ'), ('ml', 'മലയാളം'),
  ('mr', 'मराठी'), ('bn', 'বাংলা'), ('gu', 'ગુજરાતી'),
  ('pa', 'ਪੰਜਾਬੀ'), ('or', 'ଓଡ଼ିଆ'), ('ur', 'اردو'), ('as', 'অসমীয়া'),
];

/// The language of buttons and pages. The answers in the chat are never tied to it (owner 2027-01-01).
void askodoxApplyLanguage(WidgetRef ref, String code) {
  if (code == 'auto') {
    ref.read(appSettingsProvider.notifier).useSystemLocale();
  } else {
    ref.read(appSettingsProvider.notifier).setLocale(Locale(code));
  }
  ref.read(askodoxConversationLanguageProvider.notifier).screensChanged();
}

/// The company's own pages (askodox.com), the same in both sides.
const askodoxCompanyLinks = <(String, IconData, String, String, String)>[
  ('contact', Icons.mail_outline_rounded, 'Contact us', 'మాతో మాట్లాడండి', 'https://askodox.com/contact/'),
  ('about', Icons.info_outline_rounded, 'About us', 'మా గురించి', 'https://askodox.com/about/'),
  ('terms', Icons.gavel_rounded, 'Terms & conditions', 'నిబంధనలు', 'https://askodox.com/terms/'),
  ('privacy', Icons.privacy_tip_outlined, 'Privacy', 'ప్రైవసీ', 'https://askodox.com/privacy/'),
];

Color get _buyerColor => AskodoxLook.adapt(const Color(0xFF0F5E63));
Color get _sellerColor => AskodoxLook.adapt(const Color(0xFF2A8450));

/// ☰ (owner 2026-11-22): a box that drops from the TOP, in the side's colour (purple = Buyer, green = Seller).
/// - Buyer: the person's name, phone and address (✏ edits them);
/// - Seller: the shop's name and address (✏ edits the shop), plus "My shops";
/// - then the person's own things (history, language, location, notifications, AI Credits, settings, feedback, idea),
///   the company's pages (customer care, contact, about, terms, privacy) and Sign in / Logout.
/// A white rounded square on the teal header (design canvas: 46 px, radius 14, thin warm line).
class AskodoxHeaderSquareButton extends StatelessWidget {
  const AskodoxHeaderSquareButton({super.key, required this.tooltip, required this.icon, required this.onPressed});
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: AskodoxLook.sheet,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14), side: BorderSide(color: AskodoxLook.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onPressed,
            child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 24, color: AskodoxLook.text)),
          ),
        ),
      );
}

class AskodoxHeaderMenuButton extends ConsumerWidget {
  const AskodoxHeaderMenuButton({super.key, required this.te, this.color});
  final bool te;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = askodoxWords(te, 'మెనూ', 'Menu');
    void open() => unawaited(_open(context, ref));
    return AskodoxLook.fresh
        ? AskodoxMarkButton(
            key: const Key('askodoxHeaderMenu'), mark: AskodoxMark.menu, label: name, onPressed: open, color: color)
        : AskodoxHeaderSquareButton(
            key: const Key('askodoxHeaderMenu'), tooltip: name, icon: Icons.menu_rounded, onPressed: open);
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
          // New look: a drawer from the left, not a box from the top.
          final from = AskodoxLook.fresh ? const Offset(-1, 0) : const Offset(0, -1);
          final route = await showGeneralDialog<String>(
            context: context,
            barrierDismissible: true,
            barrierLabel: askodoxWords(te, 'మెనూ మూసేయండి', 'Close menu'),
            barrierColor: AskodoxLook.fresh ? AskodoxLook.drawerScrim : const Color(0x66000000),
            transitionDuration: const Duration(milliseconds: 220),
            pageBuilder: (dialog, _, __) => AskodoxMenuBox(te: te),
            transitionBuilder: (dialog, animation, _, child) => SlideTransition(
              position: Tween(begin: from, end: Offset.zero)
                  .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
              child: child,
            ),
          );
          if (route == null || !context.mounted) return;
          await askodoxRunMenuChoice(context, ref, route, te: te);
  }
}

/// What a menu choice does (shared by the box and its tests).
Future<void> askodoxRunMenuChoice(BuildContext context, WidgetRef ref, String route, {required bool te}) async {
  if (route == askodoxGuideMenuValue) {
    askodoxShowScreenGuide(context, te: te);
    return;
  }
  if (route == askodoxSignOutMenuValue) {
    if (await askodoxConfirmSignOut(context, te: te) && context.mounted) {
      await askodoxSignOut(ref, restartFrom: context);
    }
    return;
  }
  if (route == askodoxLanguageMenuValue) {
    // Canvas "Help" (owner 2026-11-29): languages as white line rows, then ONE help card ("How to use?" = screen guide,
    // "Tell a problem" = the AI customer care chat).
    final current = ref.read(appSettingsProvider).locale?.languageCode ?? 'auto';
    final code = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: AskodoxLook.bg,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .8),
          child: ListView(
              key: const Key('askodoxMenuLanguageSheet'),
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(askodoxWords(te, 'భాష', 'Language'),
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                const SizedBox(height: 2),
                Text(
                    askodoxWords(te, 'ఇది బటన్లు, పేజీల భాష. చాట్‌లో మీరు ఏ భాషలో అడిగితే ఆ భాషలోనే జవాబు వస్తుంది.',
                        'This is for buttons and pages. In the chat the answer comes in whatever language you ask.'),
                    key: const Key('askodoxMenuLanguageNote'),
                    style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                const SizedBox(height: 10),
                for (final (code, name) in askodoxLanguageChoices)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: AskodoxLook.sheet,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                              color: current == code ? AskodoxLook.accentText : AskodoxLook.line,
                              width: current == code ? 2 : 1.5)),
                      child: ListTile(
                        key: ValueKey('askodoxMenuLanguage-$code'),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        title: Text(code == 'auto' && te ? 'ఆటోమేటిక్' : name,
                            style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                        trailing:
                            current == code ? Icon(Icons.check_rounded, color: AskodoxLook.accentText) : null,
                        onTap: () => Navigator.pop(sheet, code),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                // One setup: help has its own page in Settings, not repeated under the languages.
                if (!askodoxOneSetupOn) Container(
                  key: const Key('askodoxHelpCard'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                      color: AskodoxLook.sheet,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AskodoxLook.line, width: 1.5)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(askodoxWords(te, 'సహాయం', 'Help'),
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('askodoxHelpHowTo'),
                      style: FilledButton.styleFrom(
                          backgroundColor: AskodoxLook.accent,
                          foregroundColor: AskodoxLook.onAccent,
                          minimumSize: const Size.fromHeight(56),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                      onPressed: () => Navigator.pop(sheet, askodoxGuideMenuValue),
                      icon: const Icon(Icons.help_outline_rounded),
                      label: Text(askodoxWords(te, 'ఎలా వాడాలి?', 'How to use?')),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('askodoxHelpProblem'),
                      style: OutlinedButton.styleFrom(
                          foregroundColor: AskodoxLook.text,
                          minimumSize: const Size.fromHeight(56),
                          side: BorderSide(color: AskodoxLook.line, width: 1.5),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                      onPressed: () => Navigator.pop(sheet, askodoxCareMenuValue),
                      icon: const Icon(Icons.support_agent_rounded),
                      label: Text(askodoxWords(te, 'సమస్య చెప్పండి', 'Report a problem')),
                    ),
                  ]),
                ),
              ]),
        ),
      ),
    );
    if (code == null || !context.mounted) return;
    if (code == askodoxGuideMenuValue || code == askodoxCareMenuValue) {
      await askodoxRunMenuChoice(context, ref, code, te: te);
      return;
    }
    askodoxApplyLanguage(ref, code);
    return;
  }
  if (route.startsWith('https://')) {
    // Our own web pages open inside ASKODOX, so Back returns to the page (owner 2026-12-22).
    await launchUrl(Uri.parse(route), mode: LaunchMode.inAppBrowserView);
    return;
  }
  if (route == askodoxProfileDetailsMenuValue) {
    final profile = ref.read(askodoxUserProfileProvider).valueOrNull;
    if (profile == null) {
      context.push('/onboarding?signin=1');
    } else {
      await askodoxOpenProfileEditor(context, ref, profile, telugu: te);
    }
    return;
  }
  if (route == askodoxNewChatMenuValue) {
    askodoxStartNewChat(ref, context);
    return;
  }
  if (route.startsWith(askodoxRestoreChatPrefix)) {
    ref.read(askodoxChatRequestProvider.notifier).state =
        AskodoxChatRequest.restore(route.substring(askodoxRestoreChatPrefix.length));
    context.go('/');
    return;
  }
  if (route == askodoxCareMenuValue) {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(askodoxCareOpening(te));
    AskodoxBackGoesHome.of(GoRouter.of(context)).leavingForChat();
    context.go('/');
    return;
  }
  if (route == askodoxJoinMenuValue) {
    if (askodoxOneSetupOn) {
      // Owner 2026-12-22: the chat only explained how to join; now the form itself opens.
      context.push('/me/join-partner');
      return;
    }
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(askodoxJoinOpening(te));
    context.go('/');
    return;
  }
  if (route == '/' || route == '/money-home' || route == '/mode') {
    context.go(route); // shell tabs: never a page on top
    return;
  }
  if (askodoxOneSetupOn && !askodoxPhase2 && (route == askodoxSettingsMenuValue || route == '/profile')) {
    // One setup: pages ON TOP, so back returns to where the person was.
    context.push(route == '/profile' ? askodoxOneSettingsRoute : '/me/account');
    return;
  }
  if (route == askodoxSettingsMenuValue || route == '/profile') {
    ref.read(askodoxProfileViewProvider.notifier).state = route == askodoxSettingsMenuValue ? 'settings' : 'me';
    context.go('/profile'); // a bottom-bar tab, not a page on top
  } else {
    context.push(route);
  }
}

/// The menu box itself.
class AskodoxMenuBox extends ConsumerWidget {
  const AskodoxMenuBox({super.key, required this.te, this.onPick});
  final bool te;

  /// Owner 2026-12-04 (tablet / iPad): the SAME menu docked as a side panel that stays open beside the chat. Docked =
  /// a choice calls [onPick] (no dialog to close), no ✕, full height. Null = the dropping dialog on phones.
  final ValueChanged<String>? onPick;
  bool get docked => onPick != null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seller = ref.watch(askodoxSellerModeProvider);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final color = seller ? _sellerColor : _buyerColor;
    void pick(String value) => onPick != null ? onPick!(value) : Navigator.of(context).pop(value);
    if (askodoxOneSetupOn) return AskodoxOneMenu(te: te, pick: pick, docked: docked);

    // Owner 2026-11-30 (chat-first): the menu holds SIX things only -- the person / shop card, pinned (top 3),
    // recent chats, Settings, Help / Support and About ASKODOX. Every other place opens from the chat; the old
    // places stay reachable inside the three groups (same keys, so walkthroughs and pins keep working).
    final places = <(String, IconData, String, String)>[
      ('askodoxMenu-home', Icons.chat_bubble_outline_rounded, askodoxWords(te, 'హోమ్ చాట్', 'Home chat'), '/'),
      ('askodoxMenu-money', Icons.account_balance_wallet_outlined, askodoxWords(te, 'మనీ', 'Money'), '/money-home'),
      ('askodoxMenu-side', seller ? Icons.storefront_outlined : Icons.shopping_bag_outlined,
          askodoxSideLabel(seller: seller, te: te), '/mode'),
      // Phase 2 places, each on its own side.
      for (final e in askodoxHeaderMenuEntries)
        if (e.key != 'saved' && e.key != 'more' && askodoxRouteShownNow(e.route) &&
            (seller ? const {'business', 'listings', 'enquiries'} : const {'orders', 'mobility'}).contains(e.key))
          ('askodoxMenu-${e.key}', e.icon, te ? e.te : askodoxInWords(e.en), e.route),
      // Owner 2026-12-04: a recharge / bill shop's requests -- only for people who run or work in such a shop
      // (tester advice 33, 2026-12-14: everyone else got an empty page).
      if (seller && (ref.watch(askodoxHasRechargeWorkProvider).valueOrNull ?? false))
        ('askodoxMenu-rechargeShop', Icons.phone_android_rounded, askodoxWords(te, 'రీఛార్జ్ రిక్వెస్ట్‌లు', 'Recharge requests'),
            '/services/shop'),
    ];
    final settings = <(String, IconData, String, String)>[
      ('askodoxMenu-settings', Icons.settings_outlined, askodoxWords(te, 'అన్ని సెట్టింగ్స్', 'All settings'), askodoxSettingsMenuValue),
      ('askodoxMenu-language', Icons.language_rounded, askodoxWords(te, 'భాష', 'Language'), askodoxLanguageMenuValue),
      ('askodoxMenu-location', Icons.location_on_outlined, askodoxWords(te, 'లొకేషన్', 'Location'), '/location'),
      ('askodoxMenu-notifications', Icons.notifications_none_rounded, askodoxWords(te, 'నోటిఫికేషన్లు', 'Notifications'),
          '/settings/notifications'),
      ('askodoxMenu-credits', Icons.bolt_rounded, askodoxWords(te, 'AI క్రెడిట్స్', 'AI Credits'), '/me/ai-credits'),
      // Owner 2026-11-26: the phone's own settings that stop payment voice / notifications, checked and fixed here.
      ('askodoxMenu-phone', Icons.health_and_safety_outlined, askodoxWords(te, 'ఫోన్ ఆరోగ్యం', 'Phone health'), '/phone-health'),
      // Owner 2026-12-03: Bluetooth glasses / earbuds play-pause key = the ASKODOX listen button.
      ('askodoxMenu-glasses', Icons.headset_mic_rounded, askodoxWords(te, 'గ్లాసెస్ మోడ్', 'Glasses Mode'), '/glasses'),
    ];
    // Owner 2026-12-04 (☰ redesign, canvas 5bESMSB6GfavZMmBge4vKB): "Send a notification" is business work, so on the
    // personal side it waits under "ఇంకా"; on the business side it is one of the places ASKODOX may put on top.
    final notify = ('askodoxMenu-notify', Icons.campaign_rounded, askodoxWords(te, 'నోటిఫికేషన్ పంపండి', 'Send a notification'),
        seller && ref.read(askodoxMoneyShopProvider) != null
            ? '/notices/new?shop=${ref.read(askodoxMoneyShopProvider)}'
            : '/notices/new');
    final candidates = [...places, if (seller) notify];
    final help = <(String, IconData, String, String)>[
      // Customer care is the big button above (owner 2026-12-04); this group keeps ideas and partners.
      // Owner 2026-11-24: ONE place for ideas, suggestions and feedback.
      ('askodoxMenu-ideas', Icons.lightbulb_outline, askodoxWords(te, 'సలహాలు & సూచనలు', 'Ideas & suggestions'), '/me/ideas'),
      // Owner 2026-12-01: the general join card (never aimed at another app's drivers).
      ('askodoxMenu-joinPartner', Icons.two_wheeler, askodoxWords(te, 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి — 0% కమిషన్', 'Become a driver / delivery partner — 0% commission'),
          askodoxJoinMenuValue),
      if (askodoxGuidesOn)
        ('askodoxMenu-guide', Icons.assistant_navigation, askodoxWords(te, 'స్క్రీన్ గైడ్', 'Screen Guide'), askodoxGuideMenuValue),
    ];
    final about = <(String, IconData, String, String)>[
      for (final (id, icon, en, tel, url) in askodoxCompanyLinks) ('askodoxMenu-$id', icon, te ? tel : askodoxInWords(en), url),
    ];
    final pins = ref.watch(askodoxChatPinsProvider).pins.take(askodoxMenuPinsShown).toList();
    final use = ref.watch(askodoxPageUseProvider);
    final offer = use.suggestion(ref.watch(askodoxChatPinsProvider).pins);
    final hour = DateTime.now().hour;
    void go(String label, String value) {
      if (value.startsWith('/')) {
        ref.read(askodoxPageUseProvider.notifier).used(AskodoxChatPin(id: 'menu:$value', route: value, en: label, te: label));
      }
      pick(value);
    }

    // "What you need now": the person's own pins first, then the places ASKODOX ranks (use + time of day); the rest
    // of this side's places wait under "ఇంకా" so every place is still one tap away.
    final ranked = askodoxRankMenuPlaces(
      [for (final (key, _, label, value) in candidates) AskodoxMenuPlace(key, label, value)],
      uses: use.counts,
      hour: hour,
      seller: seller,
      pinned: {for (final p in pins) p.route},
    );
    final room = askodoxMenuPicksShown - pins.length;
    final topCount = room < 0 ? 0 : (room > ranked.length ? ranked.length : room);
    final topKeys = {for (final p in ranked.take(topCount)) p.key};
    IconData iconOf(String key) => candidates.firstWhere((c) => c.$1 == key).$2;
    final restPlaces = [for (final c in candidates) if (!topKeys.contains(c.$1)) c];
    final quick = <(String, IconData, String, String)>[
      ('askodoxMenu-language', Icons.language_rounded, askodoxWords(te, 'భాష', 'Language'), askodoxLanguageMenuValue),
      ('askodoxMenu-location', Icons.location_on_outlined, askodoxWords(te, 'లొకేషన్', 'Location'), '/location'),
      ('askodoxMenu-notifications', Icons.notifications_none_rounded, askodoxWords(te, 'నోటిఫికేషన్', 'Alerts'), '/settings/notifications'),
      ('askodoxMenu-credits', Icons.bolt_rounded, askodoxWords(te, 'AI క్రెడిట్స్', 'AI Credits'), '/me/ai-credits'),
    ];
    final more = <(String, IconData, String, String)>[
      ...restPlaces,
      if (!seller) notify,
      for (final s in settings)
        if (!quick.any((q) => q.$1 == s.$1)) s,
    ];

    final box = Material(
        key: Key(docked ? 'askodoxMenuDocked' : 'askodoxMenuBox'),
        color: AskodoxLook.sheet,
        elevation: docked ? 0 : 8,
        borderRadius: docked ? null : const BorderRadius.vertical(bottom: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          bottom: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: docked ? double.infinity : MediaQuery.sizeOf(context).height * .86),
            child: Column(mainAxisSize: docked ? MainAxisSize.max : MainAxisSize.min, children: [
              // The side + ✕ stay at the top while the rest scrolls.
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
                child: Row(children: [
                  _SidePill(
                      key: const Key('askodoxMenuSide-buy'),
                      text: askodoxSideLabel(seller: false, te: te),
                      active: !seller,
                      color: _buyerColor,
                      onTap: () => askodoxSetSellerMode(ref, false)),
                  const SizedBox(width: 6),
                  _SidePill(
                      key: const Key('askodoxMenuSide-sell'),
                      text: askodoxSideLabel(seller: true, te: te),
                      active: seller,
                      color: _sellerColor,
                      onTap: () => askodoxSetSellerMode(ref, true)),
                  const Spacer(),
                  if (!docked)
                    IconButton(
                      key: const Key('askodoxMenuClose'),
                      tooltip: askodoxWords(te, 'మూసేయండి', 'Close'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    )
                  else
                    const SizedBox(height: 48),
                ]),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), children: [
              // 1. The person / shop card.
              if (seller) _ShopHeader(te: te, color: color, pick: pick) else _PersonHeader(te: te, color: color, pick: pick),
              const SizedBox(height: 12),
              // Owner 2026-12-16 ("I could not find the help modes anywhere"): right here on both sides, with the one switch.
              _HelpRow(te: te, color: color, pick: pick),
              const SizedBox(height: 12),
              // Owner 2026-12-19: light / dark / same as phone, one tap, right here on both sides.
              AskodoxThemeRow(te: te, color: color),
              const SizedBox(height: 12),
              // 2. What you need now: pins first, then ASKODOX's picks (2 x 2 tiles), no instructions to learn.
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(askodoxWords(te, 'మీకు ఇప్పుడు కావాల్సినవి', 'What you need now'),
                    key: pins.isEmpty ? const Key('askodoxMenuPinsEmpty') : null,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
              ),
              GridView.count(
                key: const Key('askodoxMenuPins'),
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.1,
                children: [
                  for (final p in pins)
                    _pickTile('askodoxMenuPin-${p.id}', Icons.push_pin_rounded, p.label(te), askodoxWords(te, 'మీరు పిన్ చేసింది', 'Your pin'),
                        color, () => go(p.label(te), p.route),
                        onLongPress: () => askodoxOfferChatPin(context, p)),
                  for (final p in ranked.take(topCount))
                    _pickTile(p.key, iconOf(p.key), p.label, askodoxMenuPickWhy(p, uses: use.counts, hour: hour, te: te), color,
                        () => go(p.label, p.value),
                        onLongPress: p.value.startsWith('/')
                            ? () => askodoxOfferChatPin(
                                context, AskodoxChatPin(id: 'menu:${p.value}', route: p.value, en: p.label, te: p.label))
                            : null),
                ],
              ),
              // We ASK before keeping a much-used page at the top; never pin it by ourselves.
              if (offer != null)
                Container(
                  key: const Key('askodoxMenuUseOffer'),
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                  decoration: BoxDecoration(
                      color: AskodoxLook.bg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AskodoxLook.line, width: 1.5)),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                          te
                              ? '"${offer.label(te)}" ఎక్కువ వాడుతున్నారు. పైన పెట్టనా?'
                              : askodoxFill('You use "{0}" a lot. Keep it at the top?', [offer.label(te)]),
                          style: TextStyle(fontSize: 13, color: AskodoxLook.text)),
                    ),
                    TextButton(
                        key: const Key('askodoxMenuUseOfferNo'),
                        onPressed: () => ref.read(askodoxPageUseProvider.notifier).decline(offer.id),
                        child: Text(askodoxWords(te, 'వద్దు', 'No'))),
                    FilledButton(
                        key: const Key('askodoxMenuUseOfferYes'),
                        style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color)),
                        onPressed: () => ref.read(askodoxChatPinsProvider.notifier).pin(offer),
                        child: Text(askodoxWords(te, 'పెట్టు', 'Keep'))),
                  ]),
                ),
              // ASKODOX's one ready suggestion for this side (agents meeting): అవును / సరిచెయ్యి / కాదు.
              _MeetingAsk(te: te, color: color, pick: pick, seller: seller),
              const SizedBox(height: 10),
              // 3. Recent chats: 3 newest (starred first); ▼ opens day sections.
              _HistoryCard(te: te, color: color, pick: pick),
              const SizedBox(height: 10),
              // 4. Language · location · alerts · AI Credits: always in sight, one tap each.
              Row(children: [
                for (var i = 0; i < quick.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: _quickTile(quick[i], color, () => pick(quick[i].$4))),
                ],
              ]),
              const SizedBox(height: 10),
              // 5. Any trouble: straight into the chat (AI-first care).
              Material(
                color: color,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('askodoxMenu-care'),
                  onTap: () => pick(askodoxCareMenuValue),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Row(children: [
                      Icon(Icons.support_agent_rounded, color: AskodoxLook.sheet),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(askodoxWords(te, 'ఏదైనా సమస్యా? చాట్‌లో చెప్పండి', 'Any problem? Tell the chat'),
                              style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w700, fontSize: 15)),
                          Text(askodoxWords(te, 'కస్టమర్ కేర్, ఫిర్యాదులు — అన్నీ ఇక్కడే', 'Customer care and complaints, all here'),
                              style: TextStyle(color: AskodoxLook.sheet, fontSize: 12)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // 6. ఇంకా · సలహాలు · ASKODOX గురించి: closed rows, open in place (Logout lives in ఇంకా).
              _MenuGroup(
                  id: 'settings',
                  icon: Icons.more_horiz_rounded,
                  title: askodoxWords(te, 'ఇంకా', 'More'),
                  subtitle: askodoxWords(te, 'అన్ని సెట్టింగ్స్ · ఫోన్ ఆరోగ్యం · లాగ్ అవుట్', 'All settings · phone health · logout'),
                  color: color,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _grid(more, color, pick),
                    if (signedIn) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        key: const ValueKey('askodoxMenu-signout'),
                        style: OutlinedButton.styleFrom(
                            foregroundColor: AskodoxLook.adapt(const Color(0xFFCF3117)), minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
                        onPressed: () => pick(askodoxSignOutMenuValue),
                        icon: const Icon(Icons.logout_rounded),
                        label: Text(askodoxWords(te, 'లాగ్ అవుట్', 'Logout')),
                      ),
                    ],
                  ])),
              _MenuGroup(
                  id: 'help',
                  icon: Icons.lightbulb_outline,
                  title: askodoxWords(te, 'సలహాలు & పార్ట్‌నర్', 'Ideas & partners'),
                  subtitle: askodoxWords(te, 'మీ ఐడియా · డ్రైవర్ / డెలివరీ పార్ట్‌నర్', 'Your idea · driver / delivery partner'),
                  color: color,
                  child: _grid(help, color, pick)),
              _MenuGroup(
                  id: 'about',
                  icon: Icons.info_outline_rounded,
                  title: askodoxWords(te, 'ASKODOX గురించి', 'About ASKODOX'),
                  // owner 2026-12-10: the patch the phone runs, so he can always check a Shorebird patch came in.
                  subtitle: (askodoxWords(te, 'నిబంధనలు · ప్రైవసీ · మాతో మాట్లాడండి', 'Terms · Privacy · Contact')) +
                      (AskodoxPatchWatcher.instance.runningPatch == null
                          ? ''
                          : (te ? ' · ప్యాచ్ ${AskodoxPatchWatcher.instance.runningPatch}' : askodoxFill(' · patch {0}', [AskodoxPatchWatcher.instance.runningPatch]))),
                  color: AskodoxLook.text,
                  child: _grid(about, AskodoxLook.text, pick)),
              if (!signedIn) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const ValueKey('askodoxMenu-signin'),
                  style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color), minimumSize: const Size.fromHeight(56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => pick('/onboarding?signin=1'),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(askodoxWords(te, 'సైన్ ఇన్', 'Sign in')),
                ),
              ],
                ]),
              ),
            ]),
          ),
        ),
      );
    return docked ? box : Align(alignment: Alignment.topCenter, child: box);
  }

  /// One "what you need now" tile: the place's name, and why ASKODOX put it here.
  Widget _pickTile(String key, IconData icon, String label, String why, Color color, VoidCallback onTap,
          {VoidCallback? onLongPress}) =>
      Material(
        color: AskodoxLook.bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey(key),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AskodoxLook.text)),
                  if (why.isNotEmpty)
                    Text(why,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                ]),
              ),
            ]),
          ),
        ),
      );

  /// One always-visible setting (language / location / alerts / AI Credits).
  Widget _quickTile((String, IconData, String, String) item, Color color, VoidCallback onTap) => Material(
        color: AskodoxLook.bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey(item.$1),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
            child: Column(children: [
              Icon(item.$2, color: color, size: 20),
              const SizedBox(height: 4),
              Text(item.$3,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AskodoxLook.text)),
            ]),
          ),
        ),
      );

  Widget _grid(List<(String, IconData, String, String)> items, Color color, void Function(String) pick) =>
      LayoutBuilder(builder: (context, box) {
        final w = (box.maxWidth - 16) / 3;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (key, icon, label, value) in items)
            SizedBox(
              width: w,
              child: Material(
                color: AskodoxLook.bg,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey(key),
                  onTap: () => pick(value),
                  // Owner 2026-11-19: any menu page can be pinned above the chat (press and hold).
                  // Settings (not a route of its own) pins as the Settings tab of Profile.
                  onLongPress: value.startsWith('/') || value == askodoxSettingsMenuValue
                      ? () => askodoxOfferChatPin(
                          context,
                          AskodoxChatPin(
                              id: 'menu:$value',
                              route: value == askodoxSettingsMenuValue ? '/profile?view=settings' : value,
                              en: label,
                              te: label))
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    child: Column(children: [
                      Icon(icon, color: color, size: 22),
                      const SizedBox(height: 4),
                      Text(label,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AskodoxLook.text)),
                    ]),
                  ),
                ),
              ),
            ),
        ]);
      });
}

/// Buyer side: the person's own details (✏ = the profile editor; signed out = Sign in).
class _PersonHeader extends ConsumerWidget {
  const _PersonHeader({required this.te, required this.color, required this.pick});
  final bool te;
  final Color color;
  final void Function(String) pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(askodoxUserProfileProvider).valueOrNull;
    final user = ref.watch(authSessionProvider).user;
    final name = [profile?.name, profile?.lastName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' ');
    final shownName = name.isNotEmpty ? name : (user?.displayName ?? (askodoxWords(te, 'అతిథి', 'Guest')));
    final phone = (profile?.mobile ?? '').trim();
    final address = (profile?.address ?? '').trim();
    return _HeaderCard(
      key: const ValueKey('askodoxMenu-more'),
      color: color,
      icon: Icons.person_rounded,
      title: shownName,
      lines: [
        if (phone.isNotEmpty) phone,
        if (address.isNotEmpty) address,
        if (user == null) askodoxWords(te, 'సైన్ ఇన్ చేస్తే మీ వివరాలు ఇక్కడ', 'Sign in to see your details here'),
      ],
      onTap: () => pick(user == null ? '/onboarding?signin=1' : askodoxProfileDetailsMenuValue),
      editLabel: askodoxWords(te, 'మార్చు', 'Edit'),
    );
  }
}

/// Seller side: the shop in view (✏ = its details) + "My shops".
class _ShopHeader extends ConsumerWidget {
  const _ShopHeader({required this.te, required this.color, required this.pick});
  final bool te;
  final Color color;
  final void Function(String) pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(askodoxMyShopsProvider).valueOrNull ?? const [];
    final shop = askodoxPickShop(shops, ref.watch(askodoxMoneyShopProvider));
    final id = shop == null ? null : '${shop['id']}';
    final business = id == null ? null : ref.watch(askodoxBizHubProvider(id)).valueOrNull?.$1;
    final address = '${business?['address'] ?? ''}'.trim();
    final owner = shop != null && '${shop['role']}' == 'owner';
    // Today's three numbers on the card itself (owner 2026-12-04), from the same hub the shop page reads.
    final hub = id == null ? null : ref.watch(askodoxBizHubProvider(id)).valueOrNull?.$2;
    Widget figure(String label, String value, {Color? tint}) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: tint ?? AskodoxLook.text)),
            ]),
          ),
        );
    return Column(children: [
      _HeaderCard(
        key: const ValueKey('askodoxMenu-shop'),
        color: color,
        icon: Icons.storefront_rounded,
        title: shop == null ? (askodoxWords(te, 'ఇంకా షాప్ లేదు', 'No shop yet')) : '${shop['name'] ?? ''}',
        lines: [
          if (address.isNotEmpty) address,
          if (shop != null && !owner) askodoxWords(te, 'మీరు ఇక్కడ సిబ్బంది', 'You are staff here'),
          if (shop == null) askodoxWords(te, 'మనీలో షాప్ మొదలుపెట్టండి', 'Start your shop in Money'),
        ],
        onTap: () => pick(shop == null ? '/money-home' : (owner ? '/me/business/$id/profile' : '/money-home')),
        editLabel: shop == null ? (askodoxWords(te, 'మొదలు', 'Start')) : (owner ? (askodoxWords(te, 'మార్చు', 'Edit')) : (askodoxWords(te, 'తెరువు', 'Open'))),
      ),
      if (hub != null) ...[
        const SizedBox(height: 8),
        Row(key: const Key('askodoxMenuShopToday'), children: [
          if (askodoxHubShows(hub, 'sales')) ...[
            figure(askodoxWords(te, 'ఈ రోజు అమ్మకం', "Today's sales"), askodoxPaise(askodoxPosInt(askodoxPosMap(hub['sales'])['paise']))),
            const SizedBox(width: 6),
          ],
          if (askodoxHubShows(hub, 'dues')) ...[
            figure(askodoxWords(te, 'బాకీ', 'Dues'), askodoxPaise(askodoxPosInt(askodoxPosMap(hub['dues'])['paise'])),
                tint: AskodoxLook.warnStrong),
            const SizedBox(width: 6),
          ],
          figure(askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders'), '${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}'),
        ]),
      ],
      const SizedBox(height: 4),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('askodoxMenu-mybusiness'),
          onPressed: () => pick('/me/business'),
          icon: Icon(Icons.store_mall_directory_outlined, color: color),
          label: Text(askodoxWords(te, 'నా షాప్‌లు / కొత్త షాప్', 'My shops / add a shop'), style: TextStyle(color: color)),
        ),
      ),
    ]);
  }
}

/// The help modes in the menu: the switch turns all help on / off at once, the rest of the row opens each mode + the tour.
class _HelpRow extends ConsumerWidget {
  const _HelpRow({required this.te, required this.color, required this.pick});
  final bool te;
  final Color color;
  final void Function(String) pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(askodoxEyeOnProvider);
    return Material(
      color: AskodoxLook.sheet,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('askodoxMenu-helpModes'),
        onTap: () => pick('/me/guide-help'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Row(children: [
            Icon(askodoxEyeShown ? Icons.visibility_outlined : Icons.support_agent_rounded, color: color, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxEyeShown ? askodoxWords(te, 'సహాయ మోడ్స్', 'Help modes') : askodoxWords(te, 'నేర్చుకోండి', 'Learn ASKODOX'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                Text(
                    !askodoxEyeShown
                        ? askodoxWords(te, 'ప్రాక్టీస్, యాప్ టూర్, వాయిస్', 'Practice, app tour, voice')
                        : on
                        ? (askodoxWords(te, 'ఆన్ · మోడ్స్, టూర్ కోసం నొక్కండి', 'On · tap for the modes and the tour'))
                        : (askodoxWords(te, 'ఆఫ్ · మోడ్స్, టూర్ కోసం నొక్కండి', 'Off · tap for the modes and the tour')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
              ]),
            ),
            if (askodoxEyeShown)
            Switch(
              key: const ValueKey('askodoxMenuHelpSwitch'),
              value: on,
              onChanged: (v) async {
                if (!v) askodoxHushGuide();
                await ref.read(askodoxEyeOnProvider.notifier).set(v);
                await ref.read(askodoxGuideHelpProvider.notifier).answered();
              },
            ),
          ]),
        ),
      ),
    );
  }
}

/// Light / dark / same as phone (owner 2026-12-19). One tap changes the whole app at once and is kept on the phone.
/// Also on the Profile page.
class AskodoxThemeRow extends StatelessWidget {
  const AskodoxThemeRow({super.key, required this.te, required this.color});
  final bool te;
  final Color color;

  /// The new look (docs/designs/new-look part 2): the choice is a small picture of the page, not a word on a chip.
  Widget _pictures(AskodoxThemeChoice now) => Padding(
        key: const ValueKey('askodoxMenu-theme'),
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.brightness_6_rounded, color: color, size: 26),
            const SizedBox(width: 16),
            Text(askodoxWords(te, 'థీమ్', 'Theme'), style: TextStyle(fontSize: 17.5, color: AskodoxLook.text)),
          ]),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, c) in AskodoxThemeChoice.values.indexed) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  selected: c == now,
                  child: InkWell(
                    key: ValueKey('askodoxMenuTheme-${c.name}'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => unawaited(askodoxSetThemeChoice(c)),
                    child: Column(children: [
                      Container(
                        height: 78,
                        padding: EdgeInsets.all(c == now ? 0 : 1.5),
                        clipBehavior: Clip.antiAlias,
                        foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                                color: c == now ? AskodoxLook.accent : AskodoxLook.line, width: c == now ? 3 : 1.5)),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16)),
                        child: _ThemePicture(choice: c),
                      ),
                      const SizedBox(height: 6),
                      Text(askodoxThemeChoiceName(c, te: te),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: c == now ? FontWeight.w700 : FontWeight.w400,
                              color: c == now ? AskodoxLook.text : AskodoxLook.muted)),
                    ]),
                  ),
                ),
              ),
            ],
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AskodoxThemeChoice>(
        valueListenable: askodoxThemeChoice,
        builder: (context, now, _) => AskodoxLook.fresh ? _pictures(now) : Material(
          key: const ValueKey('askodoxMenu-theme'),
          color: AskodoxLook.sheet,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.brightness_6_rounded, color: color, size: 24),
                const SizedBox(width: 12),
                Text(askodoxWords(te, 'థీమ్', 'Theme'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
              ]),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in AskodoxThemeChoice.values)
                  ChoiceChip(
                    key: ValueKey('askodoxMenuTheme-${c.name}'),
                    selected: c == now,
                    showCheckmark: false,
                    avatar: Icon(
                        switch (c) {
                          AskodoxThemeChoice.light => Icons.light_mode_outlined,
                          AskodoxThemeChoice.dark => Icons.nightlight_round,
                          AskodoxThemeChoice.phone => Icons.smartphone_rounded,
                        },
                        size: 18,
                        color: c == now ? AskodoxLook.onAccent : AskodoxLook.accentText),
                    label: Text(askodoxThemeChoiceName(c, te: te)),
                    labelStyle: TextStyle(
                        fontWeight: FontWeight.w800, color: c == now ? AskodoxLook.onAccent : AskodoxLook.accentText),
                    selectedColor: AskodoxLook.accent,
                    backgroundColor: AskodoxLook.bg,
                    onSelected: (_) => unawaited(askodoxSetThemeChoice(c)),
                  ),
              ]),
            ]),
          ),
        ),
      );
}

/// One small phone page: a line or two and the counter. [right] = the other half (same as the phone).
class _ThemePicture extends StatelessWidget {
  const _ThemePicture({required this.choice});
  final AskodoxThemeChoice choice;

  Widget _half(bool dark) => ColoredBox(
        color: dark ? AskodoxLook.previewDark : AskodoxLook.previewLight,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final gap in const [26.0, 14.0])
            Padding(
              padding: EdgeInsets.fromLTRB(9, 9, gap, 0),
              child: SizedBox(
                  height: 5,
                  child: ColoredBox(color: dark ? AskodoxLook.previewDarkLine : AskodoxLook.previewLightLine)),
            ),
          const Spacer(),
          const SizedBox(
            height: 16,
            child: ColoredBox(
              color: AskodoxLook.previewCounter,
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: SizedBox.square(
                      dimension: 9,
                      child: DecoratedBox(decoration: BoxDecoration(color: AskodoxLook.logoArrow, shape: BoxShape.circle))),
                ),
              ),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: switch (choice) {
          AskodoxThemeChoice.light => _half(false),
          AskodoxThemeChoice.dark => _half(true),
          AskodoxThemeChoice.phone => Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _half(false)),
              Expanded(child: _half(true)),
            ]),
        },
      );
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    super.key,
    required this.color,
    required this.icon,
    required this.title,
    required this.lines,
    required this.onTap,
    required this.editLabel,
  });
  final Color color;
  final IconData icon;
  final String title;
  final List<String> lines;
  final VoidCallback onTap;
  final String editLabel;

  @override
  Widget build(BuildContext context) => Material(
        color: AskodoxLook.bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              CircleAvatar(radius: 24, backgroundColor: color, child: Icon(icon, color: AskodoxLook.sheet)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AskodoxLook.text)),
                  for (final l in lines)
                    Text(l,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF4F3D2B)))),
                ]),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(12)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.edit_rounded, size: 14, color: color),
                  const SizedBox(width: 4),
                  Text(editLabel, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Header Screen Guide: step-by-step walkthroughs inside ASKODOX first
/// (highlights the real controls, pauses on private screens), plus the
/// existing consented cross-app guide.
class AskodoxHeaderGuideButton extends StatelessWidget {
  const AskodoxHeaderGuideButton({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('askodoxHeaderScreenGuide'),
        tooltip: askodoxWords(te, 'స్క్రీన్ గైడ్', 'Screen Guide'),
        icon: Icon(Icons.assistant_navigation, color: AskodoxLook.text),
        onPressed: () => askodoxShowScreenGuide(context, te: te),
      );
}

/// The Screen Guide sheet: walkthroughs inside ASKODOX + the consented
/// cross-app guide. Opened from the header Menu.
void askodoxShowScreenGuide(BuildContext context, {required bool te}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .8),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(askodoxWords(te, 'స్క్రీన్ గైడ్ -- ఏం చేయాలో చూపిస్తాను', 'Screen Guide -- I will show you where to tap'),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                  askodoxWords(te, 'పోస్ట్ చేసే, తీసేసే, డబ్బు కట్టే, లేదా రహస్య వివరాలు పంపే ముందు మిమ్మల్ని అడుగుతాను. OTP / కార్డ్ / ఆధార్ / PAN స్క్రీన్లలో గైడ్ ఆగుతుంది.', 'I ask before publishing, deleting, paying or sending sensitive details. The guide pauses on OTP, card, Aadhaar and PAN screens.'),
                  style: TextStyle(color: AskodoxLook.adapt(const Color(0xFF54402D)), fontSize: 12.5)),
            ),
            AskodoxGuideList(te: te, onStarted: () => Navigator.of(sheet).pop()),
          ]),
        ),
      ),
    ),
  );
}

/// Starts a clean conversation in Main Chat right away (no app restart).
void askodoxStartNewChat(WidgetRef ref, BuildContext context) {
  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.newConversation();
  context.go('/');
}

/// One half of the buy / sell switch in the menu: the side in use is filled in its colour.
class _SidePill extends StatelessWidget {
  const _SidePill({super.key, required this.text, required this.active, required this.color, required this.onTap});
  final String text;
  final bool active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: active,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 64),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
                color: active ? color : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: active ? color : AskodoxLook.line)),
            child: Text(text,
                style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 13, color: active ? AskodoxLook.sheet : AskodoxLook.text)),
          ),
        ),
      );
}

/// How many pins the menu shows (owner 2026-11-28: top 3, inside the menu only).
const askodoxMenuPinsShown = 3;

/// Menu value that reopens one recent conversation in the Home chat.
const askodoxRestoreChatPrefix = '__chat__:';

class _MenuCard extends StatelessWidget {
  const _MenuCard({super.key, required this.title, required this.color, required this.child});
  final String title;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 8),
          child,
        ]),
      );
}

/// One of the three closed rows (Settings / Help / About): a tap opens its places in place.
class _MenuGroup extends StatefulWidget {
  const _MenuGroup(
      {required this.id, required this.icon, required this.title, required this.subtitle, required this.color, required this.child});
  final String id;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Widget child;

  @override
  State<_MenuGroup> createState() => _MenuGroupState();
}

class _MenuGroupState extends State<_MenuGroup> {
  static const _groupKeys = {
    'settings': ValueKey('askodoxMenuGroup-settings'),
    'help': ValueKey('askodoxMenuGroup-help'),
    'about': ValueKey('askodoxMenuGroup-about'),
  };
  bool _open = false;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          decoration: BoxDecoration(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AskodoxLook.line, width: 1.5)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              key: _groupKeys[widget.id] ?? ValueKey('askodoxMenuGroup-${widget.id}'),
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    Icon(widget.icon, color: widget.color, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(widget.title,
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                        Text(widget.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                      ]),
                    ),
                    Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: widget.color),
                  ]),
                ),
              ),
            ),
            if (_open) Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 12), child: widget.child),
          ]),
        ),
      );
}

/// History in the ☰ menu (owner 2026-12-01): the newest chats with ⭐ ones on top; ▼ opens day sections in one row
/// (today / yesterday / day before / earlier / starred) so the person picks the day they want.
class _HistoryCard extends ConsumerStatefulWidget {
  const _HistoryCard({required this.te, required this.color, required this.pick});
  final bool te;
  final Color color;
  final void Function(String) pick;

  @override
  ConsumerState<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends ConsumerState<_HistoryCard> {
  bool _open = false;
  String _day = '0';

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final stars = ref.watch(askodoxChatStarsProvider);
    final all = [
      for (final c in ref.watch(askodoxConversationArchiveProvider))
        if (c.title.trim().isNotEmpty) c
    ]..sort((a, b) {
        final s = (stars.contains(b.id) ? 1 : 0) - (stars.contains(a.id) ? 1 : 0);
        return s != 0 ? s : b.updatedAt.compareTo(a.updatedAt);
      });
    final now = DateTime.now();
    final shown = !_open
        ? all.take(3).toList()
        : [
            for (final c in all)
              if (_day == 'star' ? stars.contains(c.id) : '${askodoxHistoryDay(c.updatedAt, now)}' == _day) c
          ];
    final days = [
      ('0', askodoxWords(te, 'ఈ రోజు', 'Today')),
      ('1', askodoxWords(te, 'నిన్న', 'Yesterday')),
      ('2', askodoxWords(te, 'మొన్న', 'Day before')),
      ('3', askodoxWords(te, 'ఇంకా ముందు', 'Earlier')),
      ('star', askodoxWords(te, '⭐ నచ్చినవి', '⭐ Starred')),
    ];
    return _MenuCard(
      key: const Key('askodoxMenuRecent'),
      title: askodoxWords(te, 'ఇటీవలి చాట్లు', 'Recent chats'),
      color: widget.color,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // One row of small actions: new chat, then "all" (owner 2026-12-10: the closed list is only the 3 newest
        // chats as thin lines; days, stars and saved items live behind "అన్నీ").
        Row(children: [
          TextButton.icon(
            key: const ValueKey('askodoxMenu-newchat'),
            onPressed: () => widget.pick(askodoxNewChatMenuValue),
            icon: Icon(Icons.add_comment_outlined, color: widget.color, size: 18),
            label: Text(askodoxWords(te, 'కొత్త', 'New'), style: TextStyle(color: widget.color)),
          ),
          const Spacer(),
          TextButton.icon(
            key: const Key('askodoxMenuHistoryOpen'),
            onPressed: () => setState(() => _open = !_open),
            // The calendar (all chats by day) keeps the icon the release already carries: a patch cannot change fonts.
            icon: Icon(_open ? Icons.expand_less_rounded : Icons.calendar_month_outlined, color: widget.color, size: 18),
            label: Text(_open ? (askodoxWords(te, 'తక్కువ', 'Less')) : (askodoxWords(te, 'అన్నీ', 'All')),
                style: TextStyle(color: widget.color, fontWeight: FontWeight.w700)),
          ),
        ]),
        if (_open)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  key: const ValueKey('askodoxMenu-saved'),
                  label: Text(askodoxWords(te, 'దాచినవి ›', 'Saved ›'), style: const TextStyle(fontSize: 12)),
                  onPressed: () => widget.pick('/watchlist'),
                ),
              ),
              for (final (id, label) in days)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('askodoxMenuHistoryDay-$id'),
                    label: Text(label, style: const TextStyle(fontSize: 12)),
                    selected: _day == id,
                    onSelected: (_) => setState(() => _day = id),
                  ),
                ),
            ]),
          ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(askodoxWords(te, 'ఇంకా చాట్స్ లేవు.', 'No chats yet.'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
          ),
        for (var i = 0; i < shown.length; i++)
          Row(children: [
            Expanded(
              child: InkWell(
                key: ValueKey('askodoxMenuRecent-$i'),
                onTap: () => widget.pick('$askodoxRestoreChatPrefix${shown[i].id}'),
                child: Padding(
                  // Closed list = thin one-line rows (still a 36 px touch height); the full list keeps room for stars.
                  padding: EdgeInsets.symmetric(vertical: _open ? 10 : 8),
                  child: Row(children: [
                    if (!_open && stars.contains(shown[i].id))
                      Padding(
                        padding: EdgeInsets.only(right: 4),
                        child: Icon(Icons.star_rounded, size: 14, color: AskodoxLook.accentText),
                      ),
                    Expanded(
                      child: Text(shown[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: _open ? 14 : 13.5, color: AskodoxLook.text)),
                    ),
                  ]),
                ),
              ),
            ),
            if (_open)
              IconButton(
                key: ValueKey('askodoxMenuStar-$i'),
                tooltip: askodoxWords(te, 'నచ్చినది', 'Star'),
                onPressed: () => ref.read(askodoxChatStarsProvider.notifier).toggle(shown[i].id),
                icon: Icon(stars.contains(shown[i].id) ? Icons.star_rounded : Icons.star_border_rounded,
                    color: AskodoxLook.accentText),
              ),
          ]),
      ]),
    );
  }
}

/// ASKODOX's one ready suggestion for this side (owner 2026-12-04: every feature ends in అవును / సరిచెయ్యి / కాదు;
/// owner 2026-12-20: no ఆపు). It is the first agents-meeting ask (`/api/me/meeting` or the shop's meeting); అవును
/// opens its page, సరిచెయ్యి hides that one ask for today and shows the next one, కాదు hides every ask for today
/// (same "no" list as the meeting page). Nothing is done without the yes.
class _MeetingAsk extends ConsumerStatefulWidget {
  const _MeetingAsk({required this.te, required this.color, required this.pick, required this.seller});
  final bool te;
  final Color color;
  final void Function(String) pick;
  final bool seller;

  @override
  ConsumerState<_MeetingAsk> createState() => _MeetingAskState();
}

class _MeetingAskState extends ConsumerState<_MeetingAsk> {
  String? _loadedFor;
  List<AskodoxMeetingAgent> _asks = const [];
  Set<String> _no = const {};

  String? _shopId() {
    if (!widget.seller) return null;
    final shops = ref.read(askodoxMyShopsProvider).valueOrNull ?? const [];
    final shop = askodoxPickShop(shops, ref.read(askodoxMoneyShopProvider));
    return shop == null ? null : '${shop['id']}';
  }

  String _scope(String? shop) => shop == null ? 'me' : 'shop-$shop';

  Future<void> _load(String? shop) async {
    final scope = _scope(shop);
    try {
      final prefs = await SharedPreferences.getInstance();
      final no = (prefs.getStringList(askodoxMeetingNoKey(scope, DateTime.now())) ?? const []).toSet();
      final repo = ref.read(askodoxPosRepositoryProvider);
      final data = shop == null ? await repo.myMeeting() : await repo.shopMeeting(shop);
      if (!mounted || _loadedFor != scope) return;
      setState(() {
        _no = no;
        _asks = [for (final a in askodoxMeetingAgents(data, te: widget.te, said: no)) if (a.asks) a];
      });
    } catch (_) {
      // No suggestion is fine: the menu never waits for one.
    }
  }

  Future<void> _sayNo(Iterable<String> ids) async {
    final shop = _shopId();
    final next = {..._no, ...ids};
    setState(() {
      _no = next;
      _asks = [for (final a in _asks) if (!next.contains(a.id)) a];
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(askodoxMeetingNoKey(_scope(shop), DateTime.now()), next.toList());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(authSessionProvider).user == null) return const SizedBox.shrink();
    ref.watch(askodoxMoneyShopProvider);
    final shop = _shopId();
    final scope = _scope(shop);
    if (_loadedFor != scope) {
      _loadedFor = scope;
      _asks = const [];
      Future.microtask(() => _load(shop));
    }
    if (_asks.isEmpty) return const SizedBox.shrink();
    final a = _asks.first;
    final te = widget.te;
    // Two side by side in a narrow drawer: a little room at the sides, or the words break into three lines.
    const tight = EdgeInsets.symmetric(horizontal: 8, vertical: 4);
    Widget button(String key, String label, VoidCallback onTap, {bool main = false}) => SizedBox(
          width: double.infinity,
          child: main
              ? FilledButton(
                  key: ValueKey(key),
                  style: FilledButton.styleFrom(
                      backgroundColor: widget.color, foregroundColor: AskodoxLook.inkOn(widget.color),
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: onTap,
                  child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)))
              : OutlinedButton(
                  key: ValueKey(key),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AskodoxLook.text,
                      minimumSize: const Size.fromHeight(48),
                      padding: tight,
                      side: BorderSide(color: AskodoxLook.line, width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: onTap,
                  child: Text(label, textAlign: TextAlign.center)),
        );
    return Container(
      key: const Key('askodoxMenuMeetingAsk'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: widget.color.withValues(alpha: .45), width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(te ? 'ASKODOX సిద్ధం చేసింది · ${a.name}' : askodoxFill('ASKODOX has this ready · {0}', [a.name]),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: widget.color)),
        const SizedBox(height: 4),
        Text(a.ask, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AskodoxLook.text)),
        const SizedBox(height: 10),
        button('askodoxMenuMeetingYes', askodoxWords(te, 'అవును', 'Yes'), () => widget.pick(a.yesRoute), main: true),
        const SizedBox(height: 8),
        Row(children: [
          // Another one (registry key 'askodoxMenuMeetingNo'): this ask goes, the next one shows. With one ask it is "not today".
          if (_asks.length > 1) ...[
            Expanded(child: button('askodoxMenuMeetingNo', askodoxWords(te, 'వేరేది చూపు', 'Another one'), () => _sayNo([a.id]))),
            const SizedBox(width: 8),
          ],
          // Not today (registry key 'askodoxMenuMeetingStop'): no asks today, nothing lost.
          Expanded(
              child: button('askodoxMenuMeetingStop', askodoxWords(te, 'ఈ రోజు వద్దు', 'Not today'),
                  () => _sayNo([for (final x in _asks) x.id]))),
        ]),
      ]),
    );
  }
}
