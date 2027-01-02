import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_font_loader.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_picker.dart';
import 'package:podx/features/buddy/buddy_corner.dart';
import 'package:podx/features/buddy/buddy_widgets.dart';
import 'package:podx/features/business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/home/presentation/fresh_home.dart';
import 'package:podx/shared/widgets/askodox_brand.dart';
import 'package:podx/shared/widgets/askodox_chat_bar.dart';
import 'package:podx/shared/widgets/header_menu.dart';
import 'package:podx/shared/widgets/one_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The new look (owner 2026-12-27, docs/designs/new-look).
Future<ProviderContainer> _pump(WidgetTester tester, Widget child,
    {double width = 360, double height = 780, double scale = 1, bool seller = false, List<Override> overrides = const []}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  container.read(askodoxSellerModeProvider.notifier).state = seller;
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, page) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: page!),
      home: Scaffold(body: child),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

const _hub = <String, Object?>{
  'role': 'owner',
  'date': '2026-12-27',
  'sales': {'paise': 842000, 'bills': 12},
  'dues': {'paise': 125000, 'people': 1},
  'orders': {'new': 0},
  'menu': {'low_stock': 2},
};

List<Override> _shop({Map<String, Object?> hub = _hub, String role = 'owner', List<String> may = const []}) => [
      askodoxSidePagesProvider.overrideWith((ref) => const AsyncValue.data(AskodoxSidePages([], shop: 'S1'))),
      askodoxBizHubProvider.overrideWith((ref, id) async => (<String, Object?>{'id': 'S1', 'role': role, 'permissions': may}, hub)),
    ];

AskodoxFreshHome _home({List<String>? said, List<String>? edited, String lang = 'te'}) => AskodoxFreshHome(
      lang: lang,
      clock: () => DateTime.utc(2026, 12, 27, 17), // evening here, still the 27th in India
      onSay: (w) => said?.add(w),
      onEdit: (w) => edited?.add(w),
      asks: (offered) => offered ? const SizedBox.shrink() : const Text('chips'),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
    askodoxOneSetupOn = true;
  });
  tearDown(() {
    askodoxResetNewLook();
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
    askodoxOneSetupOn = false;
  });

  group('who sees it', () {
    test('off until the server says yes; kept for the next start; his own choice wins; sign-out turns it off', () async {
      AskodoxLook.setFresh(false);
      await askodoxLoadNewLook();
      expect(AskodoxLook.fresh, isFalse);
      await askodoxSetNewLookMay(true);
      expect(AskodoxLook.fresh, isTrue);
      await askodoxChooseNewLook(false);
      expect(AskodoxLook.fresh, isFalse);
      await askodoxSetNewLookMay(true); // the next answer of the server does not undo his choice
      expect(AskodoxLook.fresh, isFalse);
      await askodoxChooseNewLook(true);
      AskodoxLook.setFresh(false);
      await askodoxLoadNewLook(); // the next start, before any answer
      expect(AskodoxLook.fresh, isTrue);
      askodoxResetNewLook();
      expect(AskodoxLook.fresh, isFalse);
      expect(askodoxAccountScopedKeys, containsAll([askodoxNewLookMayKey, askodoxNewLookOldKey, askodoxNewLookAsksKey]));
    });

    test('its letters come by the font loader, never asked for in tests', () async {
      expect(AskodoxLook.letters, 'AnekTelugu');
      expect(await AskodoxFontLoader.instance.ensure('AnekTelugu'), isFalse);
      AskodoxLook.setFresh(false);
      expect(AskodoxLook.letters, AskodoxLook.font);
    });
  });

  testWidgets('the logo is drawn, not a picture file', (tester) async {
    await _pump(tester, const Center(child: AskodoxBrand(size: 32)));
    expect(find.byKey(const Key('askodoxLogo')), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tagline stands centred under a big enough name, only in the new look', (tester) async {
    await _pump(tester, const Column(children: [AskodoxBrand(size: 32), AskodoxBrand(size: 16, suffix: 'DESK'), AskodoxBrand(size: 22)]));
    expect(find.text(AskodoxBrand.tagline), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Under the middle of the name.
    final name = tester.getRect(find.byKey(const Key('askodoxBrandWord')).first);
    final line = tester.getRect(find.byKey(const Key('askodoxBrandTagline')));
    expect(line.center.dx, closeTo(name.center.dx, 0.6));
    expect(line.width, lessThanOrEqualTo(name.width));
    AskodoxLook.setFresh(false);
    await _pump(tester, const Column(children: [AskodoxBrand(size: 33)]));
    expect(find.text(AskodoxBrand.tagline), findsNothing);
  });

  group('Home', () {
    test('a wish for the time of day and the first name', () {
      DateTime at(int h) => DateTime(2026, 12, 27, h);
      expect(askodoxDayGreeting(at(7), 'te', 'రవి కుమార్'), 'శుభోదయం, రవి');
      expect(askodoxDayGreeting(at(13), 'te'), 'శుభ మధ్యాహ్నం');
      expect(askodoxDayGreeting(at(18), 'te', 'రవి'), 'శుభ సాయంత్రం, రవి');
      expect(askodoxDayGreeting(at(23), 'te', 'రవి'), 'నమస్తే, రవి');
      expect(askodoxDayGreeting(at(2), 'en', ' '), 'Hello');
    });

    test('yesterday: more is said, less is only the fact, unknown is not said', () {
      expect(
          askodoxYesterdayPaise({
            'today': '2026-12-27',
            'days': [
              {'date': '2026-12-26', 'paise': 778000},
              {'date': '2026-12-27', 'paise': 842000},
            ],
          }),
          778000);
      expect(askodoxYesterdayPaise({'today': '2026-12-01', 'days': const []}), isNull);
      expect(askodoxYesterdayPaise(null), isNull);
      expect(askodoxYesterdayLine(842000, 778000, 'te')!.$1, 'నిన్నటి కంటే ₹640 ఎక్కువ');
      expect(askodoxYesterdayLine(100000, 778000, 'te')!.$1, 'నిన్న మొత్తం ₹7,780');
      expect(askodoxYesterdayLine(100000, 0, 'te'), isNull);
    });

    test('offers: what waits first; reminders only for people who see the money', () {
      expect([for (final o in askodoxHomeOffers(_hub, 'S1', 'te', money: true)) o.id], ['dues', 'stock']);
      expect([
        for (final o in askodoxHomeOffers({..._hub, 'orders': {'new': 3}}, 'S1', 'te', money: false)) o.id
      ], ['orders', 'stock']);
      expect(askodoxHomeOffers(const {}, 'S1', 'te', money: true), isEmpty);
      for (final lang in ['te', 'hi', 'en']) {
        for (final o in askodoxHomeOffers({..._hub, 'orders': {'new': 1}}, 'S1', lang, money: true)) {
          expect(o.words.contains('ఆపు'), isFalse);
          expect(o.say, isNotEmpty);
        }
      }
    });

    testWidgets("today's sales big, one offer; no shows the next, then the chips", (tester) async {
      final said = <String>[], edited = <String>[];
      await _pump(tester, ListView(children: [_home(said: said, edited: edited)]), seller: true, overrides: _shop());
      await tester.pump();
      expect(find.text('₹8,420'), findsOneWidget);
      expect(find.text('శుభ సాయంత్రం'), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxHomeOffer-dues')), findsOneWidget);
      expect(find.text('chips'), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxHomeOfferEdit')));
      expect(edited, ['బాకీ గుర్తులు పంపు']);
      await tester.tap(find.byKey(const Key('askodoxHomeOfferNo')));
      await tester.pump();
      expect(find.byKey(const ValueKey('askodoxHomeOffer-stock')), findsOneWidget);
      expect(find.byKey(const Key('askodoxHomeOfferEdit')), findsNothing, reason: 'only shown, nothing to change');
      expect(find.text('చూపించు'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxHomeOfferYes')));
      expect(said, ['స్టాక్ తక్కువ ఉన్నవి ఏవి?']);
      await tester.tap(find.byKey(const Key('askodoxHomeOfferNo')));
      await tester.pump();
      expect(find.text('chips'), findsOneWidget);
    });

    testWidgets("the friend's photo is not on Home, picked or not; the greeting comes first (owner 2026-12-28)", (tester) async {
      for (final picked in [true, false]) {
        SharedPreferences.setMockInitialValues({if (picked) 'askodox.buddy.v1': jsonEncode({'animal': 'puppy'})});
        await _pump(tester, ListView(children: [_home()]), seller: true, overrides: _shop());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump();
        expect(find.byType(AskodoxBuddyCorner), findsNothing);
        expect(find.byType(AskodoxBuddyFace), findsNothing);
        final home = tester.getTopLeft(find.byKey(const Key('askodoxFreshHome')));
        // the greeting stands on the picture of its side, and that is the first thing (owner 2027-01-02)
        expect(tester.getTopLeft(find.byKey(const Key('askodoxHomeBand'))), home);
        expect(find.descendant(of: find.byKey(const Key('askodoxHomeBand')), matching: find.byKey(const Key('askodoxHomeGreeting'))), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('numbers that did not come are not drawn (never a false ₹0)', (tester) async {
      await _pump(tester, ListView(children: [_home()]), seller: true, overrides: _shop(hub: const {'role': 'owner', 'date': '2026-12-27'}));
      await tester.pump();
      expect(find.byKey(const Key('askodoxHomeToday')), findsNothing);
      expect(find.text('chips'), findsOneWidget);
    });

    testWidgets('staff without the owner\'s tick see no money', (tester) async {
      await _pump(tester, ListView(children: [_home()]), seller: true, overrides: _shop(role: 'waiter', may: ['view']));
      await tester.pump();
      expect(find.byKey(const Key('askodoxHomeToday')), findsNothing);
      expect(find.byKey(const ValueKey('askodoxHomeOffer-dues')), findsNothing);
      expect(find.byKey(const ValueKey('askodoxHomeOffer-stock')), findsOneWidget);
    });

    testWidgets('an answer kept from yesterday is never shown as today', (tester) async {
      await _pump(tester, ListView(children: [_home()]), seller: true, overrides: _shop(hub: {..._hub, 'date': '2026-12-26'}));
      await tester.pump();
      expect(find.byKey(const Key('askodoxHomeToday')), findsNothing);
      expect(find.text('chips'), findsOneWidget);
    });

    testWidgets('fits a small phone with big letters and a very big number', (tester) async {
      await _pump(tester, ListView(padding: const EdgeInsets.all(18), children: [_home()]),
          width: 320, height: 560, scale: 1.3, seller: true, overrides: _shop(hub: {
        ..._hub,
        'sales': {'paise': 123456789012},
      }));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('askodoxHomeBand')), findsNothing, reason: 'no room for a picture there');
      expect(find.byKey(const Key('askodoxHomeGreeting')), findsOneWidget);
    });
  });

  group('menu drawer', () {
    testWidgets('five chats, then the history page; settings at the bottom', (tester) async {
      final picked = <String>[];
      final box = await _pump(tester, AskodoxOneMenu(te: false, pick: picked.add, docked: false));
      final archive = box.read(askodoxConversationArchiveProvider.notifier);
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => archive.save(AskodoxConversationSnapshot(
            id: 'c$i',
            title: 'chat number $i',
            updatedAt: DateTime(2026, 12, 1, 10, i),
            status: AskodoxConversationStatus.active,
            data: const {})));
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const Key('askodoxMenuBox'))), Offset.zero);
      expect(tester.getSize(find.byKey(const Key('askodoxMenuBox'))).height, 780);
      expect(find.byKey(const ValueKey('askodoxMenuRecent-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxMenuRecent-5')), findsNothing);
      expect(find.byKey(const Key('askodoxMenuFindChat')), findsNothing);
      expect(find.byKey(const ValueKey('askodoxMenu-settings')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('askodoxMenuAllChats')));
      await tester.tap(find.byKey(const Key('askodoxMenuAllChats')));
      expect(picked, [askodoxHistoryRoute]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens from the two-line button and closes on ✕', (tester) async {
      await _pump(tester, const Align(alignment: Alignment.topLeft, child: AskodoxHeaderMenuButton(te: true)),
          width: 320, height: 600, scale: 1.3);
      await tester.tap(find.byKey(const Key('askodoxHeaderMenu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxMenuBox')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('askodoxMenuClose')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxMenuBox')), findsNothing);
    });
  });

  testWidgets('the counter: teal, one big gold talk button, fits 320 with big letters', (tester) async {
    final words = TextEditingController();
    addTearDown(words.dispose);
    await _pump(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: AskodoxChatBar(
              controller: words, te: true, onSend: () {}, onPlus: () {}, onMic: () {}, onTalk: () {},
              agent: const AskodoxAgentPill(te: true)),
        ),
        width: 320,
        scale: 1.3);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const Key('askodoxComposerTalk'))).width, greaterThanOrEqualTo(60));
    final bar = tester.widget<Container>(find.byKey(const Key('askodoxComposerBar')));
    expect((bar.decoration! as BoxDecoration).color, AskodoxLook.dock);
  });

  test('letters can be read on the counter and in his own bubble, light and dark', () {
    for (final dark in [false, true]) {
      AskodoxLook.setDark(dark);
      expect(AskodoxLook.contrast(AskodoxLook.dockInk, AskodoxLook.dock), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.dockSoft, AskodoxLook.dock), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.dockInk, AskodoxLook.dockRaised), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.text, AskodoxLook.saidTint), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.muted, AskodoxLook.bg), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.good, AskodoxLook.bg), greaterThan(4.5));
    }
  });
}
