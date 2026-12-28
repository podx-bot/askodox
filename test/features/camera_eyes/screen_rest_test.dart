import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/screen_rest.dart';

/// Owner 2026-12-28: "the moment the camera is on the screen goes dark; I must have light for 2 to 5 minutes to set it up".
void main() {
  Future<({List<String> sent, AskodoxScreenRest rest})> start(WidgetTester tester) async {
    final sent = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
      sent.add('${call.method == 'screenDim' ? 'dim' : 'keep'} ${(call.arguments as Map)['on']}');
      return true;
    });
    final rest = AskodoxScreenRest();
    addTearDown(rest.stop);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('page'))));
    return (sent: sent, rest: rest);
  }

  testWidgets('light at once and for five minutes after the last touch; then dim; a touch = light again', (tester) async {
    final (:sent, :rest) = await start(tester);
    await rest.watch();
    expect(sent, ['keep true', 'dim false']);
    sent.clear();
    await tester.pump(const Duration(minutes: 4));
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(minutes: 4));
    expect(sent, isEmpty, reason: 'he is still setting it up');
    await tester.pump(const Duration(minutes: 2));
    expect(sent, ['keep true', 'dim true']);
    expect(rest.resting, isTrue);
    sent.clear();
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(sent, ['keep true', 'dim false']);
    await rest.stop();
    sent.clear();
    await tester.pump(const Duration(minutes: 9));
    expect(sent, isEmpty, reason: 'the page is gone');
  });

  testWidgets('a phone that watches with the screen off: also lit five minutes first, then left to go dark', (tester) async {
    final (:sent, :rest) = await start(tester);
    await rest.watch();
    sent.clear();
    await rest.watch(keepOn: false, dim: true); // the background service started: only the plan changes
    expect(sent, isEmpty);
    await tester.pump(const Duration(minutes: 5));
    expect(sent, ['keep false', 'dim true']);
    sent.clear();
    await rest.watch(keepOn: true, dim: true); // the service was stopped by the phone while it rested
    expect(sent, ['keep true', 'dim true']);
  });
}
