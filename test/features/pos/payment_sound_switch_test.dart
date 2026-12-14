import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/presentation/payment_sound_people.dart';

/// Owner 2026-12-14: ONE switch for every payment sound on this phone; OFF = silent, Undo puts it back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.askodox.app/payment_alerts');

  testWidgets('the phone switch turns every payment sound off and Undo turns it back on', (tester) async {
    var on = true;
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method} ${call.arguments ?? ''}');
      if (call.method == 'soundOn') return on;
      if (call.method == 'setSoundOn') {
        on = (call.arguments as Map)['on'] == true;
        return on;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: AskodoxPhoneSoundSwitch()))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPhoneSoundAll')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPhoneSoundAll')));
    await tester.pumpAndSettle();
    expect(on, isFalse);
    expect(find.textContaining('Payment sound OFF on this phone'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(on, isTrue);
  });

  testWidgets('an app version without the switch shows nothing', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => throw MissingPluginException());
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: AskodoxPhoneSoundSwitch()))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPhoneSoundAll')), findsNothing);
  });
}
