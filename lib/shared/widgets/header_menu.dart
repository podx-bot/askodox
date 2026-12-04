import '../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/sign_out.dart';
import '../../core/flags/askodox_release_phase.dart';
import '../../core/ui/mode_names.dart';
import '../../core/providers/app_settings_provider.dart';
import '../../core/providers/backend_providers.dart';
import '../../features/business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import '../../features/home/domain/conversation_language.dart';
import '../../features/home/domain/shopping_mode.dart';
import '../../features/money_home/money_home_store.dart';
import '../../features/guide/in_app_guide.dart';
import '../../features/home/application/conversation_archive.dart'
    show AskodoxChatRequest, askodoxChatRequestProvider, askodoxConversationArchiveProvider;
import '../../features/profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import '../../features/profile/presentation/profile_editor.dart' show askodoxOpenProfileEditor;
import '../../features/profile/presentation/profile_screen.dart' show askodoxProfileViewProvider;
import 'chat_pins.dart';
import 'page_use.dart';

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
  AskodoxMenuEntry('orders', '/orders/mine', Icons.receipt_long_outlined, 'My requests & orders', 'నా అభ్యర్థనలు & ఆర్డర్లు'),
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
    te ? 'నేను డ్రైవర్ / డెలివరీ పార్ట్‌నర్‌గా చేరాలి' : 'I want to join as a driver / delivery partner';

/// What Customer care says first in the chat.
String askodoxCareOpening(bool te) => te ? 'నేను కస్టమర్ కేర్‌తో మాట్లాడాలి' : 'I want to talk to Customer Care';

/// Menu value that starts a clean conversation (the old one stays in History).
const askodoxNewChatMenuValue = '__new_chat__';

/// Menu value that opens the language choice (also on the header chip).
const askodoxLanguageMenuValue = '__language__';

/// Every reply language the header chip offers ('auto' = follow the conversation).
const askodoxLanguageChoices = <(String, String)>[
  ('auto', 'Automatic'),
  ('en', 'English'), ('te', 'తెలుగు'), ('hi', 'हिन्दी'),
  ('ta', 'தமிழ்'), ('kn', 'ಕನ್ನಡ'), ('ml', 'മലയാളം'),
  ('mr', 'मराठी'), ('bn', 'বাংলা'), ('gu', 'ગુજરાતી'),
  ('pa', 'ਪੰਜਾਬੀ'), ('or', 'ଓଡ଼ିଆ'), ('ur', 'اردو'), ('as', 'অসমীয়া'),
];

/// "Automatic" releases the explicit lock (conversation detection drives replies); a concrete choice locks the screens
/// and the conversation to the same language.
void askodoxApplyLanguage(WidgetRef ref, String code) {
  if (code == 'auto') {
    ref.read(appSettingsProvider.notifier).useSystemLocale();
  } else {
    ref.read(appSettingsProvider.notifier).setLocale(Locale(code));
  }
  ref.read(askodoxConversationLanguageProvider.notifier).lockTo(code);
}

/// The company's own pages (askodox.com), the same in both sides.
const askodoxCompanyLinks = <(String, IconData, String, String, String)>[
  ('contact', Icons.mail_outline_rounded, 'Contact us', 'మమ్మల్ని సంప్రదించండి', 'https://askodox.com/contact/'),
  ('about', Icons.info_outline_rounded, 'About us', 'మా గురించి', 'https://askodox.com/about/'),
  ('terms', Icons.gavel_rounded, 'Terms & conditions', 'నిబంధనలు', 'https://askodox.com/terms/'),
  ('privacy', Icons.privacy_tip_outlined, 'Privacy', 'ప్రైవసీ', 'https://askodox.com/privacy/'),
];

const _buyerColor = Color(0xFF0F5E63);
const _sellerColor = Color(0xFF2A8450);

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
              borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AskodoxLook.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onPressed,
            child: SizedBox(width: 46, height: 46, child: Icon(icon, size: 24, color: AskodoxLook.text)),
          ),
        ),
      );
}

class AskodoxHeaderMenuButton extends ConsumerWidget {
  const AskodoxHeaderMenuButton({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AskodoxHeaderSquareButton(
        key: const Key('askodoxHeaderMenu'),
        tooltip: te ? 'మెనూ' : 'Menu',
        icon: Icons.menu_rounded,
        onPressed: () async {
          final route = await showGeneralDialog<String>(
            context: context,
            barrierDismissible: true,
            barrierLabel: te ? 'మెనూ మూసేయండి' : 'Close menu',
            barrierColor: const Color(0x66000000),
            transitionDuration: const Duration(milliseconds: 220),
            pageBuilder: (dialog, _, __) => AskodoxMenuBox(te: te),
            transitionBuilder: (dialog, animation, _, child) => SlideTransition(
              position: Tween(begin: const Offset(0, -1), end: Offset.zero)
                  .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
              child: child,
            ),
          );
          if (route == null || !context.mounted) return;
          await askodoxRunMenuChoice(context, ref, route, te: te);
        },
      );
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
    final current = ref.read(askodoxReplyLanguageProvider);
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
                Text(te ? 'భాష' : 'Language',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                const SizedBox(height: 2),
                Text(te ? 'స్క్రీన్లు, జవాబులు, వాయిస్ అన్నీ ఈ భాషలోనే.' : 'Screens, answers and the voice follow this language.',
                    key: const Key('askodoxMenuLanguageNote'),
                    style: const TextStyle(fontSize: 13, color: AskodoxLook.muted)),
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
                            style: const TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                        trailing:
                            current == code ? const Icon(Icons.check_rounded, color: AskodoxLook.accentText) : null,
                        onTap: () => Navigator.pop(sheet, code),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  key: const Key('askodoxHelpCard'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                      color: AskodoxLook.sheet,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AskodoxLook.line, width: 1.5)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(te ? 'సహాయం' : 'Help',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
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
                      label: Text(te ? 'ఎలా వాడాలి?' : 'How to use?'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('askodoxHelpProblem'),
                      style: OutlinedButton.styleFrom(
                          foregroundColor: AskodoxLook.text,
                          minimumSize: const Size.fromHeight(56),
                          side: const BorderSide(color: AskodoxLook.line, width: 1.5),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                      onPressed: () => Navigator.pop(sheet, askodoxCareMenuValue),
                      icon: const Icon(Icons.support_agent_rounded),
                      label: Text(te ? 'సమస్య చెప్పండి' : 'Tell a problem'),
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
    await launchUrl(Uri.parse(route), mode: LaunchMode.externalApplication);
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
    context.go('/');
    return;
  }
  if (route == askodoxJoinMenuValue) {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(askodoxJoinOpening(te));
    context.go('/');
    return;
  }
  if (route == '/' || route == '/money-home' || route == '/mode') {
    context.go(route); // shell tabs: never a page on top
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

    // Owner 2026-11-30 (chat-first): the menu holds SIX things only -- the person / shop card, pinned (top 3),
    // recent chats, Settings, Help / Support and About ASKODOX. Every other place opens from the chat; the old
    // places stay reachable inside the three groups (same keys, so walkthroughs and pins keep working).
    final places = <(String, IconData, String, String)>[
      ('askodoxMenu-home', Icons.chat_bubble_outline_rounded, te ? 'హోమ్ చాట్' : 'Home chat', '/'),
      ('askodoxMenu-livework', Icons.directions_walk_rounded, te ? 'లైవ్ వర్క్' : 'Live Work', '/work'),
      ('askodoxMenu-money', Icons.account_balance_wallet_outlined, te ? 'మనీ' : 'Money', '/money-home'),
      ('askodoxMenu-side', seller ? Icons.storefront_outlined : Icons.shopping_bag_outlined,
          askodoxSideLabel(seller: seller, te: te), '/mode'),
      // Phase 2 places, each on its own side.
      for (final e in askodoxHeaderMenuEntries)
        if (e.key != 'saved' && e.key != 'more' && askodoxRouteShownNow(e.route) &&
            (seller ? const {'business', 'listings', 'enquiries'} : const {'orders', 'mobility'}).contains(e.key))
          ('askodoxMenu-${e.key}', e.icon, te ? e.te : e.en, e.route),
      // Owner 2026-12-04: a recharge / bill shop's requests (the page itself says when the person has no such shop).
      if (seller)
        ('askodoxMenu-rechargeShop', Icons.phone_android_rounded, te ? 'రీఛార్జ్ రిక్వెస్ట్‌లు' : 'Recharge requests',
            '/services/shop'),
    ];
    final settings = <(String, IconData, String, String)>[
      ('askodoxMenu-settings', Icons.settings_outlined, te ? 'అన్ని సెట్టింగ్స్' : 'All settings', askodoxSettingsMenuValue),
      ('askodoxMenu-language', Icons.language_rounded, te ? 'భాష' : 'Language', askodoxLanguageMenuValue),
      ('askodoxMenu-location', Icons.location_on_outlined, te ? 'లొకేషన్' : 'Location', '/location'),
      ('askodoxMenu-notifications', Icons.notifications_none_rounded, te ? 'నోటిఫికేషన్లు' : 'Notifications',
          '/settings/notifications'),
      ('askodoxMenu-credits', Icons.bolt_rounded, te ? 'AI క్రెడిట్స్' : 'AI Credits', '/me/ai-credits'),
      // Owner 2026-12-02: the call mode (me / ASKODOX Answer) lives here, never on the chat mic.
      ('askodoxMenu-calls', Icons.call_rounded, te ? 'కాల్స్ & ASKODOX Answer' : 'Calls & ASKODOX Answer', '/calls'),
      // Owner 2026-11-26: the phone's own settings that stop payment voice / notifications, checked and fixed here.
      ('askodoxMenu-phone', Icons.health_and_safety_outlined, te ? 'ఫోన్ ఆరోగ్యం' : 'Phone health', '/phone-health'),
      // Owner 2026-12-03: Bluetooth glasses / earbuds play-pause key = the ASKODOX listen button.
      ('askodoxMenu-glasses', Icons.headset_mic_rounded, te ? 'గ్లాసెస్ మోడ్' : 'Glasses Mode', '/glasses'),
    ];
    // Owner 2026-12-01: the five places are small chips in ONE row (where the pinned box was), each on its own side.
    final chips = <(String, IconData, String, String)>[
      ('askodoxMenu-notify', Icons.campaign_rounded, te ? 'నోటిఫికేషన్ పంపండి' : 'Send a notification',
          seller && ref.read(askodoxMoneyShopProvider) != null
              ? '/notices/new?shop=${ref.read(askodoxMoneyShopProvider)}'
              : '/notices/new'),
      ...places,
    ];
    final help = <(String, IconData, String, String)>[
      ('askodoxMenu-care', Icons.support_agent_rounded, te ? 'కస్టమర్ కేర్' : 'Customer care', askodoxCareMenuValue),
      // Owner 2026-11-24: ONE place for ideas, suggestions and feedback.
      ('askodoxMenu-ideas', Icons.lightbulb_outline, te ? 'సలహాలు & సూచనలు' : 'Ideas & suggestions', '/me/ideas'),
      // Owner 2026-12-01: the general join card (never aimed at another app's drivers).
      ('askodoxMenu-joinPartner', Icons.two_wheeler, te ? 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి — 0% కమిషన్' : 'Become a driver / delivery partner — 0% commission',
          askodoxJoinMenuValue),
      if (askodoxGuidesOn)
        ('askodoxMenu-guide', Icons.assistant_navigation, te ? 'స్క్రీన్ గైడ్' : 'Screen Guide', askodoxGuideMenuValue),
    ];
    final about = <(String, IconData, String, String)>[
      for (final (id, icon, en, tel, url) in askodoxCompanyLinks) ('askodoxMenu-$id', icon, te ? tel : en, url),
    ];
    final pins = ref.watch(askodoxChatPinsProvider).pins.take(askodoxMenuPinsShown).toList();
    final offer = ref.watch(askodoxPageUseProvider).suggestion(ref.watch(askodoxChatPinsProvider).pins);
    void go(String label, String value) {
      if (value.startsWith('/')) {
        ref.read(askodoxPageUseProvider.notifier).used(AskodoxChatPin(id: 'menu:$value', route: value, en: label, te: label));
      }
      pick(value);
    }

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
                      tooltip: te ? 'మూసేయండి' : 'Close',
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
              // 2. Small chips in one row: the person's own pins first, then the places of this side. Nothing is pinned
              // for them (owner 2026-12-01); press and hold any page to pin it here.
              SingleChildScrollView(
                key: const Key('askodoxMenuPins'),
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final p in pins)
                    _chip('askodoxMenuPin-${p.id}', Icons.push_pin_rounded, p.label(te), color,
                        () => go(p.label(te), p.route),
                        onLongPress: () => askodoxOfferChatPin(context, p)),
                  for (final (key, icon, label, value) in chips)
                    _chip(key, icon, label, color, () => go(label, value),
                        onLongPress: value.startsWith('/')
                            ? () => askodoxOfferChatPin(
                                context, AskodoxChatPin(id: 'menu:$value', route: value, en: label, te: label))
                            : null),
                ]),
              ),
              if (pins.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                      te ? 'ఏ పేజీనైనా నొక్కి పట్టుకుంటే ఇక్కడ పిన్ అవుతుంది.' : 'Press and hold any page to pin it here.',
                      key: const Key('askodoxMenuPinsEmpty'),
                      style: const TextStyle(fontSize: 12, color: AskodoxLook.muted)),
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
                              : 'You use "${offer.label(te)}" a lot. Keep it at the top?',
                          style: const TextStyle(fontSize: 13, color: AskodoxLook.text)),
                    ),
                    TextButton(
                        key: const Key('askodoxMenuUseOfferNo'),
                        onPressed: () => ref.read(askodoxPageUseProvider.notifier).decline(offer.id),
                        child: Text(te ? 'వద్దు' : 'No')),
                    FilledButton(
                        key: const Key('askodoxMenuUseOfferYes'),
                        style: FilledButton.styleFrom(backgroundColor: color),
                        onPressed: () => ref.read(askodoxChatPinsProvider.notifier).pin(offer),
                        child: Text(te ? 'పెట్టు' : 'Keep')),
                  ]),
                ),
              const SizedBox(height: 10),
              // 3. History: newest first, starred on top; ▼ opens day sections (today / yesterday / ...).
              _HistoryCard(te: te, color: color, pick: pick, grid: (items) => _grid(items, color, pick)),
              const SizedBox(height: 10),
              // 4-6. Settings · Help / Support · About ASKODOX: one row each, opening in place.
              _MenuGroup(
                  id: 'settings',
                  icon: Icons.settings_outlined,
                  title: 'Settings',
                  subtitle: te ? 'భాష · location · sound · AI Credits · పేజీలు' : 'Language · location · sound · AI Credits · pages',
                  color: color,
                  child: _grid(settings, color, pick)),
              _MenuGroup(
                  id: 'help',
                  icon: Icons.help_outline_rounded,
                  title: 'Help / Support',
                  subtitle: te ? 'కస్టమర్ కేర్ · సలహాలు' : 'Customer care · ideas',
                  color: color,
                  child: _grid(help, color, pick)),
              _MenuGroup(
                  id: 'about',
                  icon: Icons.info_outline_rounded,
                  title: 'About ASKODOX',
                  subtitle: 'Terms · Privacy · Contact',
                  color: AskodoxLook.text,
                  child: _grid(about, AskodoxLook.text, pick)),
              const SizedBox(height: 12),
              if (signedIn)
                OutlinedButton.icon(
                  key: const ValueKey('askodoxMenu-signout'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFCF3117), minimumSize: const Size.fromHeight(56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), side: const BorderSide(color: AskodoxLook.line, width: 1.5)),
                  onPressed: () => pick(askodoxSignOutMenuValue),
                  icon: const Icon(Icons.logout_rounded),
                  label: Text(te ? 'లాగ్ అవుట్' : 'Logout'),
                )
              else
                FilledButton.icon(
                  key: const ValueKey('askodoxMenu-signin'),
                  style: FilledButton.styleFrom(backgroundColor: color, minimumSize: const Size.fromHeight(56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  onPressed: () => pick('/onboarding?signin=1'),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(te ? 'సైన్ ఇన్' : 'Sign in'),
                ),
                ]),
              ),
            ]),
          ),
        ),
      );
    return docked ? box : Align(alignment: Alignment.topCenter, child: box);
  }

  Widget _chip(String key, IconData icon, String label, Color color, VoidCallback onTap, {VoidCallback? onLongPress}) =>
      Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Material(
          color: AskodoxLook.bg,
          shape: const StadiumBorder(side: BorderSide(color: AskodoxLook.line, width: 1.5)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(key),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, color: color, size: 16),
                const SizedBox(width: 4),
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AskodoxLook.text)),
              ]),
            ),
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
                    borderRadius: BorderRadius.circular(16), side: const BorderSide(color: AskodoxLook.line, width: 1.5)),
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
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AskodoxLook.text)),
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
    final shownName = name.isNotEmpty ? name : (user?.displayName ?? (te ? 'అతిథి' : 'Guest'));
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
        if (user == null) te ? 'సైన్ ఇన్ చేస్తే మీ వివరాలు ఇక్కడ' : 'Sign in to see your details here',
      ],
      onTap: () => pick(user == null ? '/onboarding?signin=1' : askodoxProfileDetailsMenuValue),
      editLabel: te ? 'మార్చు' : 'Edit',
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
    return Column(children: [
      _HeaderCard(
        key: const ValueKey('askodoxMenu-shop'),
        color: color,
        icon: Icons.storefront_rounded,
        title: shop == null ? (te ? 'ఇంకా షాప్ లేదు' : 'No shop yet') : '${shop['name'] ?? ''}',
        lines: [
          if (address.isNotEmpty) address,
          if (shop != null && !owner) te ? 'మీరు ఇక్కడ సిబ్బంది' : 'You are staff here',
          if (shop == null) te ? 'Money లో షాప్ మొదలుపెట్టండి' : 'Start your shop in Money',
        ],
        onTap: () => pick(shop == null ? '/money-home' : (owner ? '/me/business/$id/profile' : '/money-home')),
        editLabel: shop == null ? (te ? 'మొదలు' : 'Start') : (owner ? (te ? 'మార్చు' : 'Edit') : (te ? 'తెరువు' : 'Open')),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('askodoxMenu-mybusiness'),
          onPressed: () => pick('/me/business'),
          icon: Icon(Icons.store_mall_directory_outlined, color: color),
          label: Text(te ? 'నా షాప్‌లు / కొత్త షాప్' : 'My shops / add a shop', style: TextStyle(color: color)),
        ),
      ),
    ]);
  }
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
            borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AskodoxLook.line, width: 1.5)),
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
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AskodoxLook.text)),
                  for (final l in lines)
                    Text(l,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF4F3D2B))),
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
        tooltip: te ? 'స్క్రీన్ గైడ్' : 'Screen Guide',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.assistant_navigation, color: AskodoxLook.text),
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
              child: Text(te ? 'స్క్రీన్ గైడ్ -- ఏం చేయాలో చూపిస్తాను' : 'Screen Guide -- I will show you where to tap',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                  te
                      ? 'ప్రచురించడం, తొలగించడం, చెల్లించడం లేదా సున్నితమైన వివరాలు పంపే ముందు మీ నిర్ధారణ అడుగుతాను. OTP / కార్డ్ / ఆధార్ / PAN స్క్రీన్లలో గైడ్ ఆగుతుంది.'
                      : 'I ask before publishing, deleting, paying or sending sensitive details. The guide pauses on OTP, card, Aadhaar and PAN screens.',
                  style: const TextStyle(color: Color(0xFF54402D), fontSize: 12.5)),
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
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                        Text(widget.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AskodoxLook.muted)),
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
  const _HistoryCard({required this.te, required this.color, required this.pick, required this.grid});
  final bool te;
  final Color color;
  final void Function(String) pick;
  final Widget Function(List<(String, IconData, String, String)>) grid;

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
      ('0', te ? 'ఈ రోజు' : 'Today'),
      ('1', te ? 'నిన్న' : 'Yesterday'),
      ('2', te ? 'మొన్న' : 'Day before'),
      ('3', te ? 'ఇంకా ముందు' : 'Earlier'),
      ('star', te ? '⭐ నచ్చినవి' : '⭐ Starred'),
    ];
    return _MenuCard(
      key: const Key('askodoxMenuRecent'),
      title: te ? 'హిస్టరీ' : 'History',
      color: widget.color,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const Key('askodoxMenuHistoryOpen'),
            onPressed: () => setState(() => _open = !_open),
            icon: Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: widget.color),
            label: Text(_open ? (te ? 'మూసేయి' : 'Close') : (te ? 'రోజుల వారీగా' : 'By day'),
                style: TextStyle(color: widget.color)),
          ),
        ),
        if (_open)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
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
            child: Text(te ? 'ఈ రోజుల్లో చాట్స్ లేవు.' : 'No chats here.',
                style: const TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
          ),
        for (var i = 0; i < shown.length; i++)
          Row(children: [
            Expanded(
              child: InkWell(
                key: ValueKey('askodoxMenuRecent-$i'),
                onTap: () => widget.pick('$askodoxRestoreChatPrefix${shown[i].id}'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(shown[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, color: AskodoxLook.text)),
                ),
              ),
            ),
            IconButton(
              key: ValueKey('askodoxMenuStar-$i'),
              tooltip: te ? 'నచ్చినది' : 'Star',
              visualDensity: VisualDensity.compact,
              onPressed: () => ref.read(askodoxChatStarsProvider.notifier).toggle(shown[i].id),
              icon: Icon(stars.contains(shown[i].id) ? Icons.star_rounded : Icons.star_border_rounded,
                  color: AskodoxLook.accentText),
            ),
          ]),
        const SizedBox(height: 4),
        widget.grid([
          ('askodoxMenu-newchat', Icons.add_comment_outlined, te ? 'కొత్త చాట్' : 'New chat', askodoxNewChatMenuValue),
          ('askodoxMenu-saved', Icons.history_rounded, te ? 'అన్నీ చూడండి' : 'See all', '/watchlist'),
        ]),
      ]),
    );
  }
}
