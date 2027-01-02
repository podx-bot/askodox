import '../../core/ui/ui_switches.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/navigation/link_door.dart';
import '../../core/startup/after_start.dart';
import '../../core/flags/early_access.dart';
import '../../core/net/while_in_front.dart';
import '../../config/theme/askodox_new_look.dart';
import 'look_marks.dart';
import '../../features/flow_asks/flow_ask_card.dart';
import '../../features/early_access/ready_for_you.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/ui/askodox_breakpoints.dart';
import '../../core/ui/mode_names.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../core/flags/askodox_release_phase.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/home/application/conversation_archive.dart';
import '../../features/home/presentation/question_mic.dart';
import '../../features/location/application/location_controller.dart';
import '../../features/notifications/application/askodox_notifications.dart';
import '../../features/pos/data/pos_repository.dart' show askodoxPosRepositoryProvider;
import '../../features/pos/presentation/payment_alert_banner.dart';
import '../../features/unpaid/unpaid_card.dart';
import '../../services/in_app_messaging.dart';
import '../../services/push_registration.dart';
import 'askodox_hub_icons.dart';
import 'header_menu.dart';
import 'header_side.dart';
import '../../features/staff/askodox_staff_access.dart';
import '../../config/theme/app_theme.dart';
import 'askodox_inner_theme.dart';
import '../../features/companion/companion_floating.dart';
import '../../features/buddy/buddy_corner.dart';
import '../../features/buddy/buddy_store.dart' show askodoxBuddyProvider;
import '../../features/companion/companion_hub.dart';
import '../../features/home/domain/shopping_mode.dart';
import '../../features/glasses/glasses_mode.dart';
import 'askodox_brand.dart';
import 'askodox_logo.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

Color get _navInk => AskodoxLook.adapt(const Color(0xFF2B1A0B));
Color get _navAccent => AskodoxLook.adapt(const Color(0xFF0F5E63));
// Buy / sell switch (owner 2026-11-21): purple = Buyer side, green = Seller side.
Color get _buyerColor => AskodoxLook.adapt(const Color(0xFF0F5E63));
Color get _sellerColor => AskodoxLook.adapt(const Color(0xFF2A8450));

/// The customer shell. Every bottom item has ONE distinct purpose:
/// Home (ask ASKODOX) · Explore (past conversations and saved options) ·
/// centre "Ask" (one tap = speak; attachments are on the chat's "+") · Orders (what happened to my requests) ·
/// Profile (me, roles, settings). The header bell opens Orders too.
/// Chat-first (owner 2026-11-29): no bottom bar. Home is the chat; everything else opens from the menu or from the chat.
const bool askodoxChatFirstShell = true;


/// The least space between the ASKODOX name and whatever sits after it in the header (owner 2026-12-19).
const double askodoxHeaderBrandGap = 16;

class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.shell, super.key});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  /// New request updates as silent notifications. Push brings them within seconds; this look is for a phone that gets no
  /// push (no Google services, notifications refused): when the app comes to the front, then every 5 minutes while it is
  /// open. It used to be 4 questions a minute from every phone, also behind other apps (audit 2026-12-28).
  late final _updates = AskodoxWhileInFront(const Duration(minutes: 5), _checkUpdates);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onForeground(first: true));
    _updates.start();
    unawaited(_restoreMode());
  }

  /// Where the app opens: as it was left, or where this person's life is (askodoxOpeningSide).
  Future<void> _restoreMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getBool(askodoxSellerModePrefsKey) ?? false;
      final left = prefs.getInt(askodoxLeftAtPrefsKey);
      final opens = askodoxOpeningSide(
          last: last,
          ownShop: prefs.getBool(askodoxOwnShopPrefsKey),
          leftAt: left == null ? null : DateTime.fromMillisecondsSinceEpoch(left),
          now: DateTime.now());
      if (mounted && !AskodoxLinkDoor.cameAsCustomer && opens) {
        ref.read(askodoxSellerModeProvider.notifier).state = true;
      }
    } catch (_) {
      // No stored side: the app stays on the Buyer side.
    }
  }

  /// Owner 2026-11-23: tapping a side opens that side's own page (and switches to it when it was the other side).
  Future<void> _openSide(bool seller) async {
    if (ref.read(askodoxSellerModeProvider) != seller) await askodoxSetSellerMode(ref, seller);
    if (!mounted) return;
    widget.shell.goBranch(2, initialLocation: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updates.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final location = ref.read(locationControllerProvider.notifier);
    if (state == AppLifecycleState.resumed) {
      _onForeground();
      // The floating bubble service may only be (re)started while ASKODOX
      // is on screen -- e.g. right after the overlay permission was granted.
      unawaited(ref.read(askodoxBubbleProvider.notifier).sync());
      // Back in the app: re-read where the phone is now (no prompt) and keep
      // following it -- unless the user picked a place by hand.
      unawaited(location.onResume());
    } else if (state == AppLifecycleState.paused) {
      // No location use in the background.
      unawaited(location.stopFollowing());
      unawaited(askodoxLeftNow(DateTime.now()));
    }
  }

  /// ASKODOX comes to the front. At an ordinary start the session is not back yet here (the saved person is, their token
  /// is not): everything that needs it is asked by the token listener in [build] the moment it is.
  Future<void> _onForeground({bool first = false}) async {
    // Beside each other: push used to wait until four slow answers were there.
    unawaited(_who());
    unawaited(_syncPush());
    if (first) unawaited(_checkUpdates()); // later [_updates] looks by itself when the app comes back
    await _handleSharedText();
  }

  /// The session is there (start, sign-in), was renewed, or is gone.
  void _sessionChanged(String? before, String? now) {
    unawaited(_who());
    if ((now ?? '').isEmpty) return;
    if ((before ?? '').isEmpty) unawaited(_checkUpdates());
    // A new push object is made for every token; the old one no longer listens.
    unawaited(_syncPush());
  }

  /// The last good answer of [_who]: whose token, and when.
  String? _whoFor;
  DateTime _whoAt = DateTime(2000);

  /// WHO AM I, asked once (GET /api/me/tester) for everything that hangs on it: the staff doors and the new look; then what
  /// waits for this person above the chat (manager questions, a new shop's checklist, goods given without money).
  /// Never behind the early-access switch: with that off (2026-12-22) none of it was ever asked.
  Future<void> _who() async {
    final api = ref.read(askodoxSignedApiProvider);
    if (!api.signedIn) {
      // Nobody, or not yet: nothing of the last person stays on the screen.
      askodoxFlowAsks.value = const [];
      askodoxFlowChecklist.value = const [];
      AskodoxUnpaid.instance.forget();
      return;
    }
    final lang = Localizations.localeOf(context).languageCode;
    unawaited(AskodoxUnpaid.instance.refresh(ref.read(askodoxPosRepositoryProvider)));
    unawaited(askodoxRefreshFlowAsks(api, lang: lang));
    unawaited(askodoxRefreshEarlyAccessPages(api));
    if (_whoFor == api.token && DateTime.now().difference(_whoAt) < const Duration(minutes: 10)) return;
    try {
      final r = await api.get<Map<String, Object?>>('/api/me/tester');
      if (r is! ApiSuccess<Map<String, Object?>>) return; // no answer: what the phone kept stays
      _whoFor = api.token;
      _whoAt = DateTime.now();
      askodoxPlansShown = r.data['plans_shown'] == true;
      if (r.data['staff'] is bool) await askodoxSetEarlyAccessFull(r.data['staff'] == true);
      if (askodoxNewLookAsked && r.data['new_look'] is bool) await askodoxSetNewLookMay(r.data['new_look'] == true);
    } catch (_) {}
  }

  /// FCM: register this phone's token (idempotent). A tapped notification is opened by AskodoxNotificationOpener.
  /// Without Firebase values in the build this
  /// is a no-op and the app keeps its local notifications.
  Future<void> _syncPush() async {
    try {
      final push = ref.read(askodoxPushRegistrationProvider);
      await push.sync();
    } catch (_) {
      // Push is best effort; the app never depends on it.
    }
    try {
      // In-app offer messages: only with the person's opt-in, at most daily.
      await ref.read(askodoxInAppMessagingProvider).onAppOpen();
    } catch (_) {}
  }

  /// "Share -> ASKODOX" from another app: staff add the link in the Staff
  /// Workspace; everyone else asks ASKODOX about it in Main Chat.
  Future<void> _handleSharedText() async {
    final text = await askodoxTakeSharedText();
    if (text == null || !mounted) return;
    final link = askodoxSharedLink(text);
    if (link != null) AskodoxAfterStart.now(); // the staff mark is needed at once
    if (link != null && await ref.read(askodoxIsStaffProvider.future).catchError((_) => false)) {
      if (mounted && await openStaffWorkspace(context, ref, sharedUrl: link)) return;
    }
    if (!mounted) return;
    widget.shell.goBranch(0, initialLocation: true);
    // Into the box, not sent: the words are another app's, the person sends them (or changes them first).
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.edit(text);
  }

  Future<void> _checkUpdates() async {
    try {
      await ref.read(askodoxUpdateNotifierProvider).check();
    } catch (_) {
      // Updates are best effort; the app never depends on them.
    }
  }

  /// Big tablet / iPad: the docked menu on the left, the app on the right. Phones and small tablets: the app alone.
  Widget _withSidePanel(bool big, bool te, Widget app) {
    if (!big) return app;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        // The menu is drawn for a phone's width (its chips sit in one row), so the panel is a phone wide.
        width: 384,
        child: AskodoxMenuBox(te: te, onPick: (value) => unawaited(askodoxRunMenuChoice(context, ref, value, te: te))),
      ),
      VerticalDivider(width: 1, thickness: 1, color: AskodoxLook.line),
      // Phone-made pages stay readable on a 13" screen: the app column is at most 960 wide, centred.
      Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 960), child: app))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    // The TOKEN, not the person: at an ordinary start the saved person is there from the first frame, their session comes
    // later (audit 2026-12-28).
    ref.listen<String?>(askodoxSignedApiProvider.select((a) => a.token), _sessionChanged);
    // Glasses Mode: a press brings the Home chat to the front (the chat itself starts listening).
    ref.listen<int>(askodoxGlassesProvider.select((s) => s.presses), (previous, next) {
      if (previous != null && next > previous) context.go('/');
    });
    final lang = Localizations.localeOf(context).languageCode;
    final isTe = lang == 'te';
    final seller = ref.watch(askodoxSellerModeProvider);
    // In a business of theirs the whole bar says so, not only the name (owner 2027-01-02, docs/designs/one-name-on-top/).
    final inShop = AskodoxLook.fresh && seller;
    final barInk = inShop ? AskodoxLook.dockInk : null;
    // A companion action from outside Main Chat continues the SAME chat.
    void companionAction(AskodoxHubAction action) {
      shell.goBranch(0, initialLocation: true);
      ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(action);
    }

    // Owner 2026-12-04 (tablets / iPads): with room for three parts the menu stays open as a side panel beside the
    // chat (the same menu, docked), so the header's ☰ is not needed there.
    final big = askodoxScreenSizeFor(MediaQuery.sizeOf(context).width) == AskodoxScreenSize.largeTablet;
    final buddyCorner = shell.currentIndex == 0 && askodoxBuddyCornerShown(ref.watch(askodoxBuddyProvider));
    // Header + bottom bar keep the original light look; inner pages get the redesign theme.
    return Theme(data: AppTheme.light, child: Scaffold(
      backgroundColor: AskodoxLook.bg,
      // CHAT-FIRST HEADER (owner 2026-11-29, design canvas option C "Home chat"): a teal bar with ONLY the menu, the name and
      // a new chat. Location, language, notifications, Money and the buy / sell side live in the menu (header_menu.dart).
      appBar: AskodoxAppBar(
        // The wordmark below IS the logo here: no second logo tile in front of the ☰ (owner phone 2026-12-09).
        brandTile: false,
        backgroundColor: inShop ? AskodoxLook.dock : AskodoxLook.fresh ? AskodoxLook.bg : AskodoxLook.headerBar,
        foregroundColor: barInk ?? (AskodoxLook.fresh ? AskodoxLook.text : AskodoxLook.headerInk),
        systemOverlayStyle: inShop ? SystemUiOverlayStyle.light : null, // the phone's own clock and net on teal
        elevation: 0,
        automaticallyImplyLeading: false,
        centerTitle: true,
        toolbarHeight: AskodoxLook.fresh ? 64 : 74,
        titleSpacing: AskodoxLook.fresh ? 8 : 14,
        title: Row(children: [
          if (big) const SizedBox(width: 48) else AskodoxHeaderMenuButton(te: isTe, color: barInk),
          // Owner 2026-12-19 (phone screenshot): the name sat in the middle, right against the friend's round photo,
          // so the photo read as part of the logo. The name now starts next to the ☰ and a clear gap
          // ([askodoxHeaderBrandGap]) always stays before the photo / + on every width (FittedBox shrinks the name).
          SizedBox(width: AskodoxLook.fresh ? 4 : 12),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              // A long business name takes its room: then the logo stands alone, never as letters nobody can read.
              child: LayoutBuilder(
                builder: (context, room) => FittedBox(
                  key: const Key('askodoxHeaderWordmark'),
                  fit: BoxFit.scaleDown,
                  child: AskodoxLook.fresh && room.maxWidth < 110
                      ? const AskodoxLogo(size: 34)
                      : AskodoxBrand(size: AskodoxLook.fresh ? 32 : 30, onDark: inShop || !AskodoxLook.fresh),
                ),
              ),
            ),
          ),
          const SizedBox(key: Key('askodoxHeaderBrandGap'), width: askodoxHeaderBrandGap),
          // Talk / Radio / the game come back beside the name only in a Phase 2 build.
          if (askodoxPhase2)
            Padding(
              padding: EdgeInsets.only(right: 6),
              child: FittedBox(
                key: Key('askodoxHeaderHub'),
                fit: BoxFit.scaleDown,
                child: AskodoxHubIcons(color: AskodoxLook.headerInk),
              ),
            ),
          // Owner 2026-12-12: the talking friend's small face, on the chat tab only.
          // New look: no face in the header and none on Home (owner 2026-12-28); the friend's page is /me/buddy.
          if (buddyCorner && !AskodoxLook.fresh)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: AskodoxBuddyCorner(lang: Localizations.localeOf(context).languageCode),
            ),
          // Whose work the talk is on now (owner 2026-12-30): it follows the words, so it is always in sight; a tap changes it.
          if (AskodoxLook.fresh && shell.currentIndex == 0)
            AskodoxHeaderSide(te: isTe),
          if (AskodoxLook.fresh)
            AskodoxMarkButton(
              key: const Key('askodoxHeaderNewChat'),
              mark: AskodoxMark.newChat,
              color: barInk,
              label: askodoxWords(isTe, 'కొత్త చాట్', 'New chat'),
              onPressed: () => askodoxStartNewChat(ref, context),
            )
          else AskodoxHeaderSquareButton(
            key: const Key('askodoxHeaderNewChat'),
            tooltip: askodoxWords(isTe, 'కొత్త చాట్', 'New chat'),
            icon: Icons.add_rounded,
            onPressed: () => askodoxStartNewChat(ref, context),
          ),
        ]),
      ),
      body: _withSidePanel(big, isTe, Stack(children: [
        // The customer shell is a light design (white header, light
        // background). The app runs ThemeMode.dark for other routes, whose
        // white text was invisible here (Orders looked blank -- APK 1274):
        // every tab inside the shell uses the light theme it is drawn on.
        Positioned.fill(
          child: Column(children: [
            // Says by itself when this phone would stay silent for a payment (owner 2026-11-16); Home only.
            if (shell.currentIndex == 0) const AskodoxPaymentAlertBanner(),
            Expanded(
              child: Theme(
                // Profile (branch 4) is an inner page in the redesign; Home and the rest stay as they are.
                data: shell.currentIndex == 4 ? askodoxInnerTheme(AppTheme.light) : AppTheme.light,
                // Material re-applies the light text style (the inherited one is
                // the dark theme's white).
                child: Material(type: MaterialType.transparency, child: shell),
              ),
            ),
          ]),
        ),
        // Optional floating companion on the other ASKODOX screens (Main
        // Chat already shows it): the same assistant, same conversation.
        if (shell.currentIndex != 0)
          Positioned.fill(
            child: AskodoxInAppFloatingCompanion(
              lang: lang,
              onAction: companionAction,
              bottomInset: 8,
              // "Ask about this": the screen the user is on becomes the question.
              onAskAboutThis: () {
                final prompt = switch (shell.currentIndex) {
                  1 => seller
                      ? (askodoxWords(isTe, 'నా షాప్ డబ్బు, బిల్లులు, బాకీల గురించి సహాయం చేయండి', 'Help me with my shop money, bills and dues'))
                      : (askodoxWords(isTe, 'నా డబ్బు, పేమెంట్ల గురించి సహాయం చేయండి', 'Help me with my money and payments')),
                  2 => askodoxWords(isTe, 'నా సేవ్ చేసిన ఎంపికలు, చరిత్ర గురించి సహాయం చేయండి', 'Help me with my saved options and history'),
                  3 => askodoxWords(isTe, 'నా ఆర్డర్లు, అప్‌డేట్‌ల గురించి చెప్పండి', 'Tell me about my orders and updates'),
                  4 => askodoxWords(isTe, 'నా ప్రొఫైల్, సెట్టింగ్‌ల గురించి సహాయం చేయండి', 'Help me with my profile and settings'),
                  _ => askodoxWords(isTe, 'ఈ స్క్రీన్ గురించి సహాయం చేయండి', 'Help me with this screen'),
                };
                shell.goBranch(0, initialLocation: true);
                ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(prompt);
              },
            ),
          ),
      ])),
      bottomNavigationBar: askodoxChatFirstShell ? null : _PrimaryBottomBar(
        currentBranch: shell.currentIndex,
        isTe: isTe,
        seller: seller,
        onHome: () => shell.goBranch(0, initialLocation: true),
        // Owner 2026-11-23 (design "Money · కొను · అమ్ము"): tap కొను = Buyer side + its page, tap అమ్ము = Seller side +
        // the shop's page; Money keeps only money. Purple = Buyer, green = Seller; the last side is remembered.
        onBuy: () => _openSide(false),
        onSell: () => _openSide(true),
        // Owner 2026-11-22: "Money" on both sides (Shop's place too): Buyer = the person's own money, Seller = the
        // shop's money. One tab; the side decides what it shows.
        onMoney: () => shell.goBranch(1, initialLocation: true),
        onCompanion: () {
          // "Ask" = ONE tap starts listening (a second tap stops and sends).
          // No ring of buttons in between: attachments live on the chat's "+",
          // typing is the message box (owner, 2026-11-04).
          // A screen with its own question mic (video Q&A): record into
          // it -- never close the page the user is asking about.
          if (!ref.read(askodoxCompanionLiveProvider).listening &&
              shell.currentIndex == 0 && ref.read(askodoxDetailPagesOpenProvider) > 0 &&
              ref.read(askodoxQuestionMicTargetsProvider) > 0) {
            ref.read(askodoxQuestionMicTriggerProvider.notifier).state++;
            return;
          }
          companionAction(AskodoxHubAction.voice);
        },
        onUpdates: () => shell.goBranch(3, initialLocation: true),
      ),
    ));
  }
}

class _PrimaryBottomBar extends ConsumerWidget {
  const _PrimaryBottomBar({
    required this.currentBranch,
    required this.isTe,
    required this.seller,
    required this.onHome,
    required this.onBuy,
    required this.onSell,
    required this.onMoney,
    required this.onCompanion,
    required this.onUpdates,
  });
  final int currentBranch;
  final bool isTe, seller;
  final VoidCallback onHome, onBuy, onSell, onMoney, onCompanion, onUpdates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(askodoxCompanionLiveProvider);
    return SafeArea(top: false, child: Container(
      height: 76,
      // Owner 2026-11-23: the switch touched the screen edge and "అమ్ము" was cut on curved / rounded screens -- the
      // bar keeps clear of both edges.
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.adapt(const Color(0xFFEBD9BF))))),
      child: Row(children: [
        _item('askodoxNavHome', currentBranch == 0, Icons.home_outlined, Icons.home_rounded, askodoxWords(isTe, 'హోమ్', 'Home'), onHome),
        // The ONE "Ask" button: one tap = speak to ASKODOX (tap again to stop
        // and send). Owner, 2026-11-04: the word "Ask" instead of a mic / a
        // ring of actions.
        Expanded(child: Semantics(
          button: true,
          label: live.listening ? (askodoxWords(isTe, 'ముగించి పంపండి', 'Stop and send')) : (askodoxWords(isTe, 'అడగండి', 'Ask')),
          child: GestureDetector(
            key: const Key('askodoxNavSpeak'),
            onTap: onCompanion,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                key: const Key('askodoxNavAsk'),
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: live.listening ? AskodoxLook.adapt(const Color(0xFFCF1D17)) : (seller ? _sellerColor : _buyerColor),
                  border: Border.all(color: AskodoxLook.sheet, width: 3),
                  boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12)],
                ),
                child: live.listening
                    ? Icon(Icons.stop_rounded, color: AskodoxLook.sheet, size: 30)
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(askodoxWords(isTe, 'అడగండి', 'Ask'),
                              style: TextStyle(color: AskodoxLook.sheet, fontSize: 17, fontWeight: FontWeight.w900)),
                        ),
                      ),
              ),
            ]),
          ),
        )),
        // Owner 2026-11-22: "Money" beside Ask on BOTH sides (it used to say "Shop" on the Seller side). The keys
        // stay per side: askodoxNavPayments = own money (Buyer), askodoxNavShop = the shop's money (Seller).
        if (!askodoxPhase2)
          _item(seller ? 'askodoxNavShop' : 'askodoxNavPayments', currentBranch == 1, Icons.account_balance_wallet_outlined,
              Icons.account_balance_wallet_rounded, askodoxWords(isTe, 'మనీ', 'Money'), onMoney),
        // Phase 1 (owner 2026-11-09): ASKODOX neither sells nor buys, so no "Orders" tab; request
        // updates stay one tap away on the header bell.
        if (askodoxPhase2)
          _item('askodoxNavUpdates', currentBranch == 3, Icons.receipt_long_outlined, Icons.receipt_long_rounded, askodoxWords(isTe, 'ఆర్డర్లు', 'Orders'), onUpdates),
        // Owner 2026-11-21: the buy / sell switch sits where Tools was (Tools and settings open from the ☰ menu).
        _modeSwitch(),
      ]),
    ));
  }

  /// The buy / sell switch: one pill with both words, the side in use filled in its colour. Owner 2026-11-23: each
  /// word is its own button -- కొను opens the Buyer page, అమ్ము the shop's page (switching side when needed).
  Widget _modeSwitch() {
    final color = seller ? _sellerColor : _buyerColor;
    final onPage = currentBranch == 2;
    Widget side(String key, String text, bool active, VoidCallback onTap) => Expanded(
          child: Semantics(
            button: true,
            selected: active,
            child: InkWell(
              key: Key(key),
              borderRadius: BorderRadius.circular(13),
              onTap: onTap,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(color: active ? color : Colors.transparent, borderRadius: BorderRadius.circular(13)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(text,
                        maxLines: 1,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: active ? AskodoxLook.sheet : _navInk)),
                  ),
                ),
              ),
            ),
          ),
        );
    return Expanded(
        child: Semantics(
      label: askodoxSwitchSemantics(seller: seller, te: isTe),
      child: Container(
        key: const Key('askodoxNavHistory'),
        child: Stack(children: [
          if (onPage)
            Positioned(
              top: 0,
              left: 14,
              right: 14,
              child: Container(height: 3, decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(bottom: Radius.circular(3)))),
            ),
          Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 6, 0),
              child: Container(
                height: 28,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  side('askodoxNavBuy', askodoxSideLabel(seller: false, te: isTe), !seller, onBuy),
                  side('askodoxNavSell', askodoxSideLabel(seller: true, te: isTe), seller, onSell),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            Text(askodoxSideStateName(seller: seller, te: isTe),
                key: const Key('askodoxNavShoppingState'),
                maxLines: 1,
                style: TextStyle(fontSize: 12, fontWeight: onPage ? FontWeight.w900 : FontWeight.w800, color: color)),
          ]),
        ]),
      ),
    ));
  }

  Widget _item(String key, bool selected, IconData icon, IconData selectedIcon, String label, VoidCallback onTap) =>
      Expanded(child: InkWell(
        key: Key(key),
        onTap: onTap,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(selected ? selectedIcon : icon, color: selected ? _navAccent : _navInk, size: 24),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w800 : FontWeight.w700, color: selected ? _navAccent : _navInk)),
        ]),
      ));
}
