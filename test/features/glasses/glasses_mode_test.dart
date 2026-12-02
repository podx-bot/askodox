import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/glasses/glasses_mode.dart';
import 'package:podx/features/glasses/glasses_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a press listens, finishes, interrupts or waits by what the chat is doing', () {
    expect(askodoxGlassesPressAction(recording: false, speaking: false, busy: false), AskodoxGlassesPress.listen);
    expect(askodoxGlassesPressAction(recording: true, speaking: false, busy: true), AskodoxGlassesPress.finish);
    expect(askodoxGlassesPressAction(recording: false, speaking: true, busy: true), AskodoxGlassesPress.interrupt);
    expect(askodoxGlassesPressAction(recording: false, speaking: false, busy: true), AskodoxGlassesPress.wait);
  });

  group('switch and presses', () {
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(askodoxGlassesChannel,
          (call) async {
        calls.add(call);
        return {'enabled': true};
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(askodoxGlassesChannel, null));

    test('OFF ignores presses; ON counts them for the chat; the page test keeps them away from the chat', () async {
      final mode = AskodoxGlassesMode(listen: false);
      await Future<void>.delayed(Duration.zero);
      mode.pressed();
      expect(mode.state.presses, 0, reason: 'off by default');

      await mode.set(true);
      expect(calls.single.arguments, {'on': true});
      expect((await SharedPreferences.getInstance()).getBool(askodoxGlassesPrefsKey), isTrue);
      mode.pressed();
      mode.pressed();
      expect(mode.state.presses, 2);

      mode.testing(true);
      mode.pressed();
      expect(mode.state.presses, 2);
      expect(mode.state.testPresses, 1);
      mode.testing(false);
      mode.dispose();
    });

    test('a saved ON tells the phone at start', () async {
      SharedPreferences.setMockInitialValues({askodoxGlassesPrefsKey: true});
      final mode = AskodoxGlassesMode(listen: false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(mode.state.on, isTrue);
      expect(calls.map((c) => c.method), ['setEnabled']);
      mode.dispose();
    });

    testWidgets('page: switch on, then a press shows the tick', (tester) async {
      final mode = AskodoxGlassesMode(listen: false);
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxGlassesProvider.overrideWith((ref) => mode)],
        child: const MaterialApp(home: AskodoxGlassesScreen()),
      ));
      await tester.pump();
      expect(find.byKey(const Key('askodoxGlassesTest')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxGlassesSwitch')));
      await tester.pump();
      expect(find.byKey(const Key('askodoxGlassesTest')), findsOneWidget);
      mode.pressed();
      await tester.pump();
      expect(find.textContaining('✓ (1)'), findsOneWidget);
      expect(mode.state.presses, 0, reason: 'the chat never starts while the test page is open');
    });
  });
}
