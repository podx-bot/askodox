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
    addTearDown(() => rest.stop(1));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('page'))));
    return (sent: sent, rest: rest);
  }

  testWidgets('light at once and for five minutes after the last touch; then dim; a touch = light again', (tester) async {
    final (:sent, :rest) = await start(tester);
    await rest.watch(1);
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
    await rest.stop(1);
    sent.clear();
    await tester.pump(const Duration(minutes: 9));
    expect(sent, isEmpty, reason: 'the page is gone');
  });

  testWidgets('a phone that watches with the screen off: also lit five minutes first, then left to go dark', (tester) async {
    final (:sent, :rest) = await start(tester);
    await rest.watch(1);
    sent.clear();
    await rest.watch(1, keepOn: false, dim: true); // the background service started: only the plan changes
    expect(sent, isEmpty);
    await tester.pump(const Duration(minutes: 5));
    expect(sent, ['keep false', 'dim true']);
    sent.clear();
    await rest.watch(1, keepOn: true, dim: true); // the service was stopped by the phone while it rested
    expect(sent, ['keep true', 'dim true']);
  });

  testWidgets('two pages need it: each takes back only its own (the live camera over a watching camera eyes)', (tester) async {
    final (:sent, :rest) = await start(tester);
    addTearDown(() => rest.stop(2));
    await rest.watch(1); // camera eyes, without the background service
    await rest.watch(2);
    sent.clear();
    await rest.stop(2);
    expect(sent, isEmpty, reason: 'the first one still needs the light');
    await rest.watch(1, keepOn: false); // left to watch with the screen off
    await rest.watch(3, dim: false); // a desk phone: always on, never dim
    await tester.pump(const Duration(minutes: 6));
    expect(sent, ['keep true', 'dim false']);
    await rest.stop(3);
    expect(sent.skip(2), ['keep false', 'dim true']);
  });

  testWidgets('a page nobody sees (camera eyes at work behind the live camera) has no say about the dark', (tester) async {
    final (:sent, :rest) = await start(tester);
    addTearDown(() => rest.stop(2));
    await rest.watch(1, dim: null);
    await rest.watch(2);
    await tester.pump(const Duration(minutes: 5));
    expect(sent.last, 'dim true');
    expect(rest.dark.value, isTrue);
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(rest.dark.value, isFalse);
    await rest.stop(2);
    await tester.pump(const Duration(minutes: 5));
    expect((rest.resting, rest.dark.value), (true, false), reason: 'it stays bright: a touch counts');
  });
}
