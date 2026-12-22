import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_pages.dart';
import 'package:podx/features/agents/agent_picker.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/settings/one_settings_screen.dart';
import 'package:podx/shared/widgets/askodox_chat_bar.dart';
import 'package:podx/shared/widgets/header_menu.dart';
import 'package:podx/shared/widgets/one_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _pump(WidgetTester tester, Widget child, {bool seller = false, double width = 360, double scale = 1}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(askodoxSellerModeProvider.notifier).state = seller;
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      builder: (context, page) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: page!),
      home: Scaffold(body: child),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    askodoxOneSetupOn = true;
  });
  tearDown(() => askodoxOneSetupOn = false);

  testWidgets('the menu: side, old chats, settings -- and no feature page', (tester) async {
    final picked = <String>[];
    final box = await _pump(tester, SizedBox(width: 340, child: AskodoxMenuBox(te: false, onPick: picked.add)));
    expect(find.byType(AskodoxOneMenu), findsOneWidget);
    expect(find.byKey(const Key('askodoxMenuDocked')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMenuFindChat')), findsOneWidget);
    for (final gone in ['askodoxMenu-money', 'askodoxMenu-side', 'askodoxMenu-home', 'askodoxMenu-notify']) {
      expect(find.byKey(ValueKey(gone)), findsNothing, reason: gone);
    }
    // The other side = other work: the chat box's button goes back to Auto.
    box.read(askodoxAgentProvider.notifier).state = 'money';
    await tester.tap(find.byKey(const Key('askodoxMenuSide-sell')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxSellerModeProvider), isTrue);
    expect(box.read(askodoxAgentProvider), askodoxAutoAgent);
    await tester.tap(find.byKey(const ValueKey('askodoxMenu-settings')));
    expect(picked, [askodoxOneSettingsRoute]);
  });

  testWidgets('the chat box button: a chosen agent shows its pages in the list when a chat is open', (tester) async {
    final box = await _pump(tester, const Center(child: AskodoxAgentPill(te: false)));
    expect(find.text('Auto'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxAgent-shop')), findsNothing, reason: 'Me has no Shop');
    await tester.tap(find.byKey(const ValueKey('askodoxAgent-money')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxAgentProvider), 'money');
    expect(find.byKey(const ValueKey('askodoxAgentPage-b.bills')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAgentsBack')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxAgent-money')), findsOneWidget);
  });

  testWidgets('empty Home: the list closes and the pages stand on Home itself', (tester) async {
    await _pump(
        tester,
        ListView(children: const [
          AskodoxAgentHome(te: false, auto: Text('you can ask')),
          Center(child: AskodoxAgentPill(te: false, chatOpen: false)),
        ]));
    expect(find.text('you can ask'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxAgent-people')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAgentsSheet')), findsNothing);
    expect(find.text('you can ask'), findsNothing);
    expect(find.byKey(const ValueKey('askodoxAgentPage-b.hire')), findsOneWidget);
  });

  testWidgets('business side without sign-in: asks to sign in, never an empty list', (tester) async {
    await _pump(tester, const AskodoxAgentPanel(te: false, agent: 'shop'), seller: true);
    expect(find.byKey(const Key('askodoxAgentSignIn')), findsOneWidget);
  });

  testWidgets('the chat box fits a small phone with big letters', (tester) async {
    final words = TextEditingController();
    addTearDown(words.dispose);
    final box = await _pump(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: AskodoxChatBar(
          controller: words,
          te: true,
          onSend: () {},
          onPlus: () {},
          onEye: (_) {},
          onMic: () {},
          onTalk: () {},
          agent: const AskodoxAgentPill(te: true),
        ),
      ),
      width: 320,
      scale: 1.3,
    );
    box.read(askodoxAgentProvider.notifier).state = 'marketing';
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('askodoxComposerTalk')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('askodoxComposerField'))).width, greaterThan(250),
        reason: 'the words get the whole line');
  });

  testWidgets('settings: set-once things only', (tester) async {
    await _pump(tester, const AskodoxOneSettingsScreen());
    expect(find.byKey(const Key('askodoxOneSettings')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxSetup-b.voice')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxSetup-b.bills')), findsNothing, reason: 'daily work is not a setting');
  });

  testWidgets('an old address opens Home with that work, every time', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = GoRouter(initialLocation: '/', routes: [
      StatefulShellRoute.indexedStack(builder: (_, __, shell) => Scaffold(body: shell), branches: [
        StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, __) => const Text('home'))]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/money-home', builder: (_, __) => const AskodoxOneSetupHop(path: '/money-home', agent: 'money')),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
              path: '/mode',
              builder: (_, s) => AskodoxOneSetupHop(path: '/mode', seller: s.uri.queryParameters['seller'] == '1')),
        ]),
      ]),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    for (var i = 1; i <= 2; i++) {
      container.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
      router.go('/money-home');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/', reason: 'visit $i');
      expect(container.read(askodoxAgentProvider), 'money', reason: 'visit $i');
      expect(container.read(askodoxAgentAskProvider), i);
    }
    router.go('/mode?seller=1');
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
    expect(container.read(askodoxSellerModeProvider), isTrue);
    expect(container.read(askodoxAgentProvider), 'shop');
  });
}
