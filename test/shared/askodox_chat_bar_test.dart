import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart';
import 'package:podx/services/voice_transcription_service.dart';
import 'package:podx/shared/widgets/askodox_chat_bar.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart';

/// The Claude-style chat bar on every chat box (owner 2026-12-12): [+] [box] [eye] [mic] [Talk], and while the mic
/// listens [X] [wave] [Stop] [Send], with the words read live in a box above.

class _Stt extends VoiceTranscriptionService {
  const _Stt();
  @override
  Future<String?> transcribeFile(String path, {required String locale}) async => 'two kilos of onions';
}

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(theme: theme, home: Scaffold(body: Center(child: child)));

double _x(WidgetTester tester, String key) => tester.getCenter(find.byKey(Key(key))).dx;

void main() {
  group('AskodoxChatBar', () {
    testWidgets('idle: + , box, eye, mic, Talk in that order; typing turns Talk into Send', (tester) async {
      final box = TextEditingController();
      final sent = <String>[];
      var talk = 0;
      await tester.pumpWidget(_app(AskodoxChatBar(
        controller: box,
        te: true,
        keyPrefix: 'bar',
        onPlus: () {},
        onEye: (_) {},
        onCamera: () {},
        onMic: () {},
        onTalk: () => talk++,
        onSend: () => sent.add(box.text),
      )));
      expect(askodoxChatBarCircled, AskodoxBarSlot.eye, reason: 'the circled place holds the eye');
      final order = ['barPlus', 'barField', 'barEye', 'barMic', 'barTalk'];
      for (final k in order) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      for (var i = 1; i < order.length; i++) {
        expect(_x(tester, order[i - 1]) < _x(tester, order[i]), isTrue, reason: '${order[i - 1]} before ${order[i]}');
      }
      expect(find.byKey(const Key('barCamera')), findsNothing, reason: 'the eye takes the circled place');
      expect(find.byKey(const Key('barSend')), findsNothing);
      expect(find.byTooltip('మాట్లాడు · Talk'), findsOneWidget);
      for (final k in ['barPlus', 'barEye', 'barMic', 'barTalk']) {
        final size = tester.getSize(find.byKey(Key(k)));
        expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$k is a 48 px tap target ($size)');
      }

      await tester.tap(find.byKey(const Key('barTalk')));
      expect(talk, 1, reason: 'Talk opens the voice talk');

      await tester.enterText(find.byKey(const Key('barField')), 'hello');
      await tester.pump();
      expect(find.byKey(const Key('barTalk')), findsNothing);
      expect(find.byTooltip('పంపు · Send'), findsOneWidget);
      await tester.tap(find.byKey(const Key('barSend')));
      expect(sent, ['hello']);
    });

    testWidgets('a bar without the eye shows the camera in that place', (tester) async {
      var camera = 0;
      await tester.pumpWidget(_app(AskodoxChatBar(
        controller: TextEditingController(),
        te: true,
        keyPrefix: 'bar',
        onCamera: () => camera++,
        onMic: () {},
        onSend: () {},
      )));
      expect(find.byKey(const Key('barEye')), findsNothing);
      expect(_x(tester, 'barField') < _x(tester, 'barCamera'), isTrue);
      expect(_x(tester, 'barCamera') < _x(tester, 'barMic'), isTrue);
      expect(find.byTooltip('కెమెరా · Camera'), findsOneWidget);
      await tester.tap(find.byKey(const Key('barCamera')));
      expect(camera, 1);
      expect(find.byKey(const Key('barSend')), findsOneWidget, reason: 'no Talk given: the round button is Send');
    });

    testWidgets('recording: X, wave, Stop, Send -- each calls its own action (light and dark theme)', (tester) async {
      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        final calls = <String>[];
        await tester.pumpWidget(_app(
          AskodoxChatBar(
            controller: TextEditingController(),
            te: true,
            keyPrefix: 'bar',
            onSend: () => calls.add('send'),
            onMic: () {},
            onTalk: () {},
            recording: true,
            waveTick: ValueNotifier(0),
            waveLevel: (i) => i / 24,
            onCancel: () => calls.add('cancel'),
            onStop: () => calls.add('stop'),
            onSendNow: () => calls.add('sendNow'),
          ),
          theme: theme,
        ));
        final order = ['barRecCancel', 'barWave', 'barRecStop', 'barRecSend'];
        for (var i = 1; i < order.length; i++) {
          expect(_x(tester, order[i - 1]) < _x(tester, order[i]), isTrue, reason: '${order[i - 1]} before ${order[i]}');
        }
        expect(find.byKey(const Key('barField')), findsNothing);
        expect(find.byKey(const Key('barTalk')), findsNothing);
        expect(find.byTooltip('వద్దు · Cancel'), findsOneWidget);
        expect(find.byTooltip('ముగించు · Stop'), findsOneWidget); // owner 2026-12-20: no ఆపు
        expect(find.byTooltip('పంపు · Send'), findsOneWidget);
        await tester.tap(find.byKey(const Key('barRecCancel')));
        await tester.tap(find.byKey(const Key('barRecStop')));
        await tester.tap(find.byKey(const Key('barRecSend')));
        expect(calls, ['cancel', 'stop', 'sendNow']);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('AskodoxPageChatBar', () {
    late List<String> device;

    setUp(() {
      device = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
        device.add(call.method);
        return switch (call.method) {
          'startVoiceRecording' => true,
          'voiceRecordingLevel' => 4000,
          'stopVoiceRecording' => '/tmp/askodox-bar.m4a',
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), null);
    });

    Future<List<String>> pumpBar(WidgetTester tester, {VoidCallback? onTalk, TextEditingController? box}) async {
      final sent = <String>[];
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxVoiceTranscriptionServiceProvider.overrideWithValue(const _Stt())],
        child: _app(SizedBox(
          width: 400,
          child: AskodoxPageChatBar(
            keyPrefix: 'page',
            lang: 'te',
            controller: box,
            onTalk: onTalk,
            onSend: sent.add,
          ),
        )),
      ));
      return sent;
    }

    Future<void> startMic(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('pageMic')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(device, contains('startVoiceRecording'));
      expect(find.byKey(const Key('pageRecStop')), findsOneWidget);
      expect(find.byKey(const Key('pageWave')), findsOneWidget);
      expect(find.byType(AskodoxChatBarReading).hitTestable(), findsNothing, reason: 'no words heard yet = no box above the bar');
    }

    testWidgets('Talk calls the talk mode', (tester) async {
      var talk = 0;
      await pumpBar(tester, onTalk: () => talk++);
      await tester.tap(find.byKey(const Key('pageTalk')));
      expect(talk, 1);
    });

    testWidgets('mic -> Stop puts the words in the box; nothing is sent', (tester) async {
      final box = TextEditingController();
      final sent = await pumpBar(tester, box: box);
      await startMic(tester);
      await tester.tap(find.byKey(const Key('pageRecStop')));
      await tester.pump();
      await tester.pump();
      expect(device, contains('stopVoiceRecording'));
      expect(box.text, 'two kilos of onions');
      expect(sent, isEmpty);
      expect(find.byKey(const Key('pageReading')), findsNothing);
      expect(find.byKey(const Key('pageSend')), findsOneWidget, reason: 'words in the box: the round button is Send');
    });

    testWidgets('mic -> Send sends the words at once', (tester) async {
      final box = TextEditingController();
      final sent = await pumpBar(tester, box: box);
      await startMic(tester);
      await tester.tap(find.byKey(const Key('pageRecSend')));
      await tester.pump();
      await tester.pump();
      expect(sent, ['two kilos of onions']);
      expect(box.text, isEmpty);
    });

    testWidgets('the eye bar mic puts the words where the cursor is (owner 2026-12-16); Stop and Send alike',
        (tester) async {
      for (final button in ['askodoxEyeBarRecStop', 'askodoxEyeBarRecSend']) {
        final page = TextEditingController(text: 'Tea 10');
        final sent = <String>[];
        final barFocus = FocusNode();
        await tester.pumpWidget(ProviderScope(
          key: UniqueKey(),
          overrides: [askodoxVoiceTranscriptionServiceProvider.overrideWithValue(const _Stt())],
          child: _app(Column(children: [
            TextField(key: const Key('pageBox'), controller: page),
            AskodoxEyeBar(focusNode: barFocus, onSend: sent.add, onPlus: () {}, onEye: (_) {}),
          ])),
        ));
        await tester.tap(find.byKey(const Key('pageBox')));
        await tester.pump();
        page.selection = const TextSelection.collapsed(offset: 6);
        await tester.tap(find.byKey(const Key('askodoxEyeBarMic')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.tap(find.byKey(Key(button)));
        await tester.pump();
        await tester.pump();
        expect(page.text, 'Tea 10 two kilos of onions');
        expect(sent, isEmpty, reason: 'words for a box are never asked as a question');
        barFocus.dispose();
      }
    });

    testWidgets('mic -> X throws the words away', (tester) async {
      final box = TextEditingController();
      final sent = await pumpBar(tester, box: box);
      await startMic(tester);
      await tester.tap(find.byKey(const Key('pageRecCancel')));
      await tester.pump();
      expect(device, contains('cancelVoiceRecording'));
      expect(device, isNot(contains('stopVoiceRecording')));
      expect(box.text, isEmpty);
      expect(sent, isEmpty);
      expect(find.byKey(const Key('pageReading')), findsNothing);
      expect(find.byKey(const Key('pageTalk')), findsOneWidget, reason: 'back to the idle bar');
    });
  });
}
