import '../../config/theme/askodox_look.dart';
import '../../core/ui/askodox_breakpoints.dart';
import '../../core/ui/mode_names.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/flags/askodox_release_phase.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/home/application/conversation_archive.dart';
import '../../features/home/presentation/question_mic.dart';
import '../../features/location/application/location_controller.dart';
import '../../features/notifications/application/askodox_notifications.dart';
import '../../features/pos/presentation/payment_alert_banner.dart';
import '../../services/in_app_messaging.dart';
import '../../services/push_registration.dart';
import 'askodox_hub_icons.dart';
import 'header_menu.dart';
import '../../features/staff/askodox_staff_access.dart';
import '../../config/theme/app_theme.dart';
import 'askodox_inner_theme.dart';
import '../../features/companion/companion_floating.dart';
import '../../features/companion/companion_hub.dart';
import '../../features/home/domain/shopping_mode.dart';
import '../../features/work_mode/data/work_mode_store.dart';
import '../../features/work_mode/domain/live_work_status.dart';
import '../../features/work_mode/domain/work_mode_plan.dart';
import '../../features/glasses/glasses_mode.dart';
import '../../features/phone_os/phone_os.dart';

const _navInk = Color(0xFF2B1A0B);
const _navAccent = Color(0xFF0F5E63);
// Buy / sell switch (owner 2026-11-21): purple = Buyer side, green = Seller side.
const _buyerColor = Color(0xFF0F5E63);
const _sellerColor = Color(0xFF2A8450);

/// The customer shell. Every bottom item has ONE distinct purpose:
/// Home (ask ASKODOX) · Explore (past conversations and saved options) ·
/// centre "Ask" (one tap = speak; attachments are on the chat's "+") · Orders (what happened to my requests) ·
/// Profile (me, roles, settings). The header bell opens Orders too.
/// Chat-first (owner 2026-11-29): no bottom bar. Home is the chat; everything else opens from the menu or from the chat.
const bool askodoxChatFirstShell = true;

class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.shell, super.key});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  Timer? _updatesTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onForeground());
    // While the app is open, new request updates arrive as silent
    // notifications (no push service yet: see CLAUDE.md known issues).
    _updatesTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(_checkUpdates());
      unawaited(_readSteps());
    });
    unawaited(_restoreMode());
  }

  /// The side (Buyer / Seller) the person used last time, kept on the phone.
  Future<void> _restoreMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted && (prefs.getBool(askodoxSellerModePrefsKey) ?? false)) {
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

  bool _readingSteps = false;

  /// Live Work dot: while the app is open, the phone's step counter is read once a minute -- only for a person
  /// who already plays (a job chosen and an earlier reading, so the step permission was given before). A failed
  /// reading turns the dot red and stops the reading until the game itself is opened.
  Future<void> _readSteps() async {
    if (_readingSteps || !mounted) return;
    final work = ref.read(askodoxWorkControllerProvider);
    if (work.job == null || work.lastCounter == null || ref.read(askodoxLiveWorkAttentionProvider)) {
      if (mounted) setState(() {});
      return;
    }
    _readingSteps = true;
    try {
      final reading = await ref.read(askodoxStepSourceProvider).counter();
      if (mounted) await ref.read(askodoxWorkControllerProvider.notifier).applyCounter(reading);
    } catch (_) {
      if (mounted) ref.read(askodoxLiveWorkAttentionProvider.notifier).state = true;
    } finally {
      _readingSteps = false;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pushRoutes?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _updatesTimer?.cancel();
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
    }
  }

  Future<void> _onForeground() async {
    // A tapped notification opens the screen it is about.
    final route = await ref.read(askodoxDeviceNotificationsProvider).consumeLaunchRoute();
    if (mounted && route != null && route.startsWith('/')) {
      route == '/' ? context.go('/') : context.push(route);
    }
    await _handleSharedText();
    await _checkUpdates();
    await _syncPush();
    await _readSteps();
  }

  StreamSubscription<String>? _pushRoutes;

  /// FCM: register this phone's token (idempotent) and open the screen a
  /// tapped notification is about. Without Firebase values in the build this
  /// is a no-op and the app keeps its local notifications.
  Future<void> _syncPush() async {
    try {
      final push = ref.read(askodoxPushRegistrationProvider);
      _pushRoutes ??= push.openedRoutes.listen((route) {
        if (mounted) route == '/' ? context.go('/') : context.push(route);
      });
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
    if (link != null && await ref.read(askodoxIsStaffProvider.future).catchError((_) => false)) {
      if (mounted && await openStaffWorkspace(context, ref, sharedUrl: link)) return;
    }
    if (!mounted) return;
    widget.shell.goBranch(0, initialLocation: true);
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(text);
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
      const VerticalDivider(width: 1, thickness: 1, color: AskodoxLook.line),
      // Phone-made pages stay readable on a 13" screen: the app column is at most 960 wide, centred.
      Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 960), child: app))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    // Glasses Mode: a press brings the Home chat to the front (the chat itself starts listening).
    ref.listen<int>(askodoxGlassesProvider.select((s) => s.presses), (previous, next) {
      if (previous != null && next > previous) context.go('/');
    });
    // Phone-as-OS (owner 2026-12-08): the phone's assistant gesture opens the chat listening; the home key (only when
    // the person turned the ASKODOX home screen on) opens that home screen.
    ref.listen<int>(askodoxPhoneOsProvider.select((s) => s.launches), (previous, next) {
      if (previous == null || next <= previous) return;
      if (ref.read(askodoxPhoneOsProvider).lastLaunch == 'home') {
        context.go('/launcher');
        return;
      }
      // The ASKODOX bubble (owner 2026-12-08): tap -> the write page, already listening.
      if (ref.read(askodoxPhoneOsProvider).lastLaunch == 'write') {
        context.go('/write-for-app');
        return;
      }
      context.go('/');
      ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.voice();
    });
    final lang = Localizations.localeOf(context).languageCode;
    final isTe = lang == 'te';
    final seller = ref.watch(askodoxSellerModeProvider);
    final work = ref.watch(askodoxWorkControllerProvider);
    final clock = ref.watch(askodoxWorkClockProvider)();
    final liveWork = askodoxLiveWorkStatus(
        lastCountedAt: (work.walkTimes[askodoxWorkDayKey(clock)] ?? const <int>[]).lastOrNull,
        now: clock.millisecondsSinceEpoch ~/ 1000,
        needsAttention: ref.watch(askodoxLiveWorkAttentionProvider));
    // A companion action from outside Main Chat continues the SAME chat.
    void companionAction(AskodoxHubAction action) {
      shell.goBranch(0, initialLocation: true);
      ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(action);
    }

    // Owner 2026-12-04 (tablets / iPads): with room for three parts the menu stays open as a side panel beside the
    // chat (the same menu, docked), so the header's ☰ is not needed there.
    final big = askodoxScreenSizeFor(MediaQuery.sizeOf(context).width) == AskodoxScreenSize.largeTablet;
    // Header + bottom bar keep the original light look; inner pages get the redesign theme.
    return Theme(data: AppTheme.light, child: Scaffold(
      backgroundColor: const Color(0xFFFFF6E8),
      // CHAT-FIRST HEADER (owner 2026-11-29, design canvas option C "Home chat"): a teal bar with ONLY the menu, the name and
      // a new chat. Location, language, notifications, Live Work, Money and the buy / sell side live in the menu (header_menu.dart).
      appBar: AppBar(
        backgroundColor: AskodoxLook.accentText,
        foregroundColor: AskodoxLook.sheet,
        elevation: 0,
        automaticallyImplyLeading: false,
        centerTitle: true,
        toolbarHeight: 74,
        titleSpacing: 14,
        title: Row(children: [
          if (big) const SizedBox(width: 48) else AskodoxHeaderMenuButton(te: isTe),
          Expanded(
            child: Center(
              child: FittedBox(
                key: const Key('askodoxHeaderWordmark'),
                fit: BoxFit.scaleDown,
                child: const Text('ASKODOX',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(color: AskodoxLook.sheet, fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
              ),
            ),
          ),
          // Talk / Radio / the game come back beside the name only in a Phase 2 build.
          if (askodoxPhase2)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: FittedBox(
                key: Key('askodoxHeaderHub'),
                fit: BoxFit.scaleDown,
                child: AskodoxHubIcons(color: AskodoxLook.sheet),
              ),
            ),
          AskodoxHeaderSquareButton(
            key: const Key('askodoxHeaderNewChat'),
            tooltip: isTe ? 'కొత్త చాట్' : 'New chat',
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
                      ? (isTe ? 'నా షాప్ డబ్బు, బిల్లులు, బాకీల గురించి సహాయం చేయండి' : 'Help me with my shop money, bills and dues')
                      : (isTe ? 'నా డబ్బు, పేమెంట్ల గురించి సహాయం చేయండి' : 'Help me with my money and payments'),
                  2 => isTe ? 'నా సేవ్ చేసిన ఎంపికలు, చరిత్ర గురించి సహాయం చేయండి' : 'Help me with my saved options and history',
                  3 => isTe ? 'నా ఆర్డర్లు, అప్‌డేట్‌ల గురించి చెప్పండి' : 'Tell me about my orders and updates',
                  4 => isTe ? 'నా ప్రొఫైల్, సెట్టింగ్‌ల గురించి సహాయం చేయండి' : 'Help me with my profile and settings',
                  _ => isTe ? 'ఈ స్క్రీన్ గురించి సహాయం చేయండి' : 'Help me with this screen',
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
        liveWork: liveWork,
        onHome: () => shell.goBranch(0, initialLocation: true),
        // Owner 2026-11-23 (design "Money · కొను · అమ్ము"): tap కొను = Buyer side + its page, tap అమ్ము = Seller side +
        // the shop's page; Money keeps only money. Purple = Buyer, green = Seller; the last side is remembered.
        onBuy: () => _openSide(false),
        onSell: () => _openSide(true),
        // Live Work (where ASKODOX Club used to be): opens the walking game; its dot shows whether work is running.
        onLiveWork: () {
          // Opening the game runs its own permission flow, so the red dot clears here.
          ref.read(askodoxLiveWorkAttentionProvider.notifier).state = false;
          context.push('/work');
        },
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
    required this.liveWork,
    required this.onHome,
    required this.onBuy,
    required this.onSell,
    required this.onLiveWork,
    required this.onMoney,
    required this.onCompanion,
    required this.onUpdates,
  });
  final int currentBranch;
  final bool isTe, seller;
  final AskodoxLiveWorkStatus liveWork;
  final VoidCallback onHome, onBuy, onSell, onLiveWork, onMoney, onCompanion, onUpdates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(askodoxCompanionLiveProvider);
    return SafeArea(top: false, child: Container(
      height: 76,
      // Owner 2026-11-23: the switch touched the screen edge and "అమ్ము" was cut on curved / rounded screens -- the
      // bar keeps clear of both edges.
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: Color(0xFFEBD9BF)))),
      child: Row(children: [
        _item('askodoxNavHome', currentBranch == 0, Icons.home_outlined, Icons.home_rounded, isTe ? 'హోమ్' : 'Home', onHome),
        _liveWorkItem(),
        // The ONE "Ask" button: one tap = speak to ASKODOX (tap again to stop
        // and send). Owner, 2026-11-04: the word "Ask" instead of a mic / a
        // ring of actions.
        Expanded(child: Semantics(
          button: true,
          label: live.listening ? (isTe ? 'ఆపి పంపండి' : 'Stop and send') : (isTe ? 'అడగండి' : 'Ask'),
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
                  color: live.listening ? const Color(0xFFCF1D17) : (seller ? _sellerColor : _buyerColor),
                  border: Border.all(color: AskodoxLook.sheet, width: 3),
                  boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12)],
                ),
                child: live.listening
                    ? const Icon(Icons.stop_rounded, color: AskodoxLook.sheet, size: 30)
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(isTe ? 'అడగండి' : 'Ask',
                              style: const TextStyle(color: AskodoxLook.sheet, fontSize: 17, fontWeight: FontWeight.w900)),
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
              Icons.account_balance_wallet_rounded, isTe ? 'మనీ' : 'Money', onMoney),
        // Phase 1 (owner 2026-11-09): ASKODOX neither sells nor buys, so no "Orders" tab; request
        // updates stay one tap away on the header bell.
        if (askodoxPhase2)
          _item('askodoxNavUpdates', currentBranch == 3, Icons.receipt_long_outlined, Icons.receipt_long_rounded, isTe ? 'ఆర్డర్లు' : 'Orders', onUpdates),
        // Owner 2026-11-21: the buy / sell switch sits where Tools was (Tools and settings open from the ☰ menu).
        _modeSwitch(),
      ]),
    ));
  }

  /// Live Work: the walking game. Dot = green + blinking while steps are counted, grey while the phone is still,
  /// red "!" when the person has to do something.
  Widget _liveWorkItem() {
    final label = switch (liveWork) {
      AskodoxLiveWorkStatus.live => isTe ? 'లైవ్ వర్క్, పని నడుస్తోంది' : 'Live Work, running',
      AskodoxLiveWorkStatus.idle => isTe ? 'లైవ్ వర్క్, పని ఆగింది' : 'Live Work, paused',
      AskodoxLiveWorkStatus.attention => isTe ? 'లైవ్ వర్క్, మీరు చూడాలి' : 'Live Work, needs you',
    };
    return Expanded(
        child: Semantics(
      button: true,
      label: label,
      child: InkWell(
        key: const Key('askodoxNavLiveWork'),
        onTap: onLiveWork,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(
            width: 34,
            height: 26,
            child: Stack(clipBehavior: Clip.none, children: [
              const Align(alignment: Alignment.bottomCenter, child: Icon(Icons.directions_walk_rounded, color: _navInk, size: 24)),
              Positioned(top: -2, right: -2, child: _LiveWorkDot(status: liveWork)),
            ]),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(isTe ? 'లైవ్ వర్క్' : 'Live Work',
                maxLines: 1, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _navInk)),
          ),
        ]),
      ),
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
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: active ? AskodoxLook.sheet : _navInk)),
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
                style: TextStyle(fontSize: 11, fontWeight: onPage ? FontWeight.w900 : FontWeight.w800, color: color)),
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
          Text(label, style: TextStyle(fontSize: 11, fontWeight: selected ? FontWeight.w800 : FontWeight.w700, color: selected ? _navAccent : _navInk)),
        ]),
      ));
}


/// The Live Work dot. Green blinks slowly (once every 2 s); grey and red stay still, and red carries a "!" so the
/// states differ by more than colour.
class _LiveWorkDot extends StatefulWidget {
  const _LiveWorkDot({required this.status});
  final AskodoxLiveWorkStatus status;

  @override
  State<_LiveWorkDot> createState() => _LiveWorkDotState();
}

class _LiveWorkDotState extends State<_LiveWorkDot> with SingleTickerProviderStateMixin {
  // Tests settle frames; a forever animation would never settle there.
  static final bool _animate = kIsWeb || !Platform.environment.containsKey('FLUTTER_TEST');
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(seconds: 1));

  void _sync() {
    if (_animate && widget.status == AskodoxLiveWorkStatus.live) {
      if (!_blink.isAnimating) _blink.repeat(reverse: true);
    } else {
      _blink.stop();
      _blink.value = 0;
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _LiveWorkDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _sync();
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    if (status == AskodoxLiveWorkStatus.attention) {
      return Container(
        key: const Key('askodoxNavLiveWorkDot-attention'),
        width: 14,
        height: 14,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: Color(0xFFCF2F17), shape: BoxShape.circle),
        child: const Text('!', style: TextStyle(color: AskodoxLook.sheet, fontSize: 10, height: 1, fontWeight: FontWeight.w900)),
      );
    }
    final live = status == AskodoxLiveWorkStatus.live;
    final dot = Container(
      key: Key(live ? 'askodoxNavLiveWorkDot-live' : 'askodoxNavLiveWorkDot-idle'),
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: live ? const Color(0xFF2B8244) : const Color(0xFF775B40), shape: BoxShape.circle),
    );
    if (!live) return dot;
    return FadeTransition(opacity: Tween<double>(begin: 1, end: 0.25).animate(_blink), child: dot);
  }
}
