import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_vision.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart' show AskodoxEyesBox;
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_painter.dart';
import 'package:podx/features/camera_live/live_pictures.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/yield/clip_story.dart';
import 'package:podx/features/yield/unload_live.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-27: the page the owner opens, with a camera, a finder and a server that are made here.
class _Camera extends CameraPlatform {
  final log = <String>[];
  bool refuseMic = false, dead = false;
  int open = 0, _next = 0;
  void Function(CameraImageData)? recordTo;
  StreamController<CameraImageData>? frames;

  @override
  Future<List<CameraDescription>> availableCameras() async =>
      const [CameraDescription(name: '0', lensDirection: CameraLensDirection.back, sensorOrientation: 0)];
  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async {
    if (refuseMic && s.enableAudio) throw PlatformException(code: 'AudioAccessDenied');
    log.add('open ${s.resolutionPreset!.name}${s.enableAudio ? '' : ' silent'}');
    open++;
    return ++_next;
  }

  @override
  Future<void> initializeCamera(int id, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}
  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) =>
      Stream.value(CameraInitializedEvent(id, 1280, 720, ExposureMode.auto, true, FocusMode.auto, true));
  @override
  Stream<CameraErrorEvent> onCameraError(int id) => StreamController<CameraErrorEvent>().stream;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() => const Stream.empty();
  @override
  bool supportsImageStreaming() => true;
  @override
  Stream<CameraImageData> onStreamedFrameAvailable(int id, {CameraImageStreamOptions? options}) {
    log.add('look');
    final c = frames = StreamController<CameraImageData>(sync: true);
    c.onCancel = () async {
      // async: a plain cancel() answers outside the test's own time and the plugin would wait for ever
      log.add('look off');
      if (identical(frames, c)) frames = null;
    };
    return c.stream;
  }

  @override
  Future<void> startVideoCapturing(VideoCaptureOptions o) async {
    log.add('record');
    recordTo = o.streamCallback;
  }

  @override
  Future<XFile> stopVideoRecording(int id) async {
    log.add('record off');
    recordTo = null;
    return XFile('/nowhere/clip.mp4');
  }

  @override
  Widget buildPreview(int id) => const ColoredBox(color: Color(0xFF223344));
  @override
  Future<void> dispose(int id) async {
    log.add('close');
    open--;
  }

  void shoot() {
    if (dead) return;
    CameraImagePlane plane(int w, int h) => CameraImagePlane(bytes: Uint8List(w * h)..fillRange(0, w * h, 120), bytesPerRow: w, bytesPerPixel: 1);
    final f = CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35), width: 72, height: 128, planes: [plane(72, 128), plane(36, 64), plane(36, 64)]);
    frames?.add(f);
    recordTo?.call(f);
  }
}

class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _scale = {
  'key': 'scale', 'te': 'కాటా', 'en': 'scale', 'state': 'clear', 'box': [0.3, 0.3, 0.7, 0.6], 'sure': true, 'quiet': false,
  'display': [0.4, 0.5, 0.55, 0.55], 'ask_te': 'ఇది కాటా కదా?', 'ask_en': 'This is the scale, right?', 'say_te': '', 'say_en': '', //
};
final _far = {
  ..._scale, 'state': 'far', 'display': null, 'say_te': 'కాటా దూరంగా ఉంది. కొంచెం దగ్గరగా రండి.',
  'say_en': 'The scale is far. Please come a little closer.', //
};
const _noCash = {'key': 'cashbox', 'te': 'గల్లా పెట్టె', 'en': 'cash box', 'state': 'not_seen', 'box': null, 'quiet': true};
final _cash = {
  ..._noCash, 'state': 'clear', 'box': [0.0, 0.7, 0.3, 0.95], 'sure': true, 'ask_te': 'ఇది గల్లా పెట్టె కదా?',
  'ask_en': 'This is the cash box, right?', //
};

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  List<Object?> places = const [_scale, _noCash];
  AskodoxPosException? refuse;
  final wants = <String>[], clips = <int>[], alerts = <int>[];

  @override
  Future<AskodoxJson> eyesLiveLook(String id, String base64Jpeg, {String want = ''}) async {
    wants.add(want);
    if (refuse case final e?) throw e;
    return {'read': true, 'dark': false, 'places': places, 'things': const <Object?>[]};
  }

  @override
  Future<AskodoxJson> eyesClipLook(String id, List<(int, String)> stills, int seconds) async {
    clips.add(stills.length);
    return const {'read': false};
  }

  @override
  Future<AskodoxJson> eyesOwnAlert(String id, {String kind = 'rush', required int people, String pushToken = ''}) async {
    alerts.add(people);
    return const {'reason': 'sent'};
  }
}

class _World {
  _World(this.tester);
  final WidgetTester tester;
  final camera = _Camera();
  final repo = _Repo();
  final spoken = <String>[];
  final turns = StreamController<(double, double, double)>.broadcast(sync: true);
  final leans = StreamController<(double, double, double)>.broadcast(sync: true);
  DateTime now = DateTime(2026, 12, 27, 19);
  List<AskodoxAiThing> things = const [AskodoxAiThing('person', 0.9, 0.1, 0.2, 0.3, 0.7)];
  String digits = '';
  int pictures = 0;
  bool blurs = true;
  Map<String, Object?> health = {'deviceTotalMb': 6000, 'thermalStatus': 0, 'batteryPercent': 80};
  final upright = <int>[];
  late GoRouter router;

  Future<void> open(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    CameraPlatform.instance = camera;
    final calls = tester.binding.defaultBinaryMessenger;
    calls.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async => call.method == 'deviceHealth' ? health : true);
    calls.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') upright.add((call.arguments as List).length);
      return null;
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    router = GoRouter(initialLocation: '/pos/b1/unload-live?look=1', routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('HOME'), routes: [
        GoRoute(path: 'pos/:id/unload-live', builder: (_, s) => AskodoxUnloadLiveScreen(businessId: s.pathParameters['id']!, look: true)),
        GoRoute(path: 'pos/:id/camera-eyes', builder: (_, s) => Text('EYES ${s.uri.queryParameters['on']}')),
      ]),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(repo),
        askodoxUnloadSaverProvider.overrideWithValue((path, name) async => true),
        askodoxClipSafeProvider.overrideWithValue((jpeg) async => jpeg),
        askodoxGuideSpeakerProvider.overrideWithValue((text, lang) async => spoken.add(text)),
        askodoxLiveClockProvider.overrideWithValue(() => now),
        askodoxLiveSensesProvider.overrideWithValue(AskodoxLiveSenses(
          see: (f) async => AskodoxAiLook(things, 5),
          picture: (f, visible) async {
            pictures++;
            return blurs ? Uint8List.fromList(kTransparentImage) : null;
          },
          digits: (f, scale, display) async => [AskodoxLiveText(digits, display), const AskodoxLiveText('Max 30kg e=0.005kg', AskodoxEyesBox(0.1, 0.1, 0.2, 0.105))],
          turns: () => turns.stream,
          gravity: () => leans.stream,
        )),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await run(1);
  }

  /// [seconds] pass: a camera picture and a standing phone every 100 ms (also the page's own once-a-second look).
  Future<void> run(num seconds, {double turning = 0}) async {
    for (var i = 0; i < seconds * 10; i++) {
      now = now.add(const Duration(milliseconds: 100));
      turns.add((0, turning, 0));
      camera.shoot();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pump();
    await tester.tap(find.byKey(ValueKey(key)));
    await run(0.3);
  }

  List<AskodoxLiveBox> get boxes => tester.widget<AskodoxLiveBoxes>(find.byType(AskodoxLiveBoxes)).boxes.value;
  List<String> names(AskodoxLiveKind kind) => [for (final b in boxes) if (b.kind == kind) b.name];
  bool there(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
  String words(String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;
}

const _yes = {askodoxLiveAiPrefs: 'yes'};
final kTransparentImage = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, //
  0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01,
  0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
];

void main() {
  testWidgets('live at once: people are boxed without a recording; no picture leaves before his yes', (tester) async {
    final w = _World(tester);
    await w.open(const {});
    await w.run(9);
    expect(w.camera.log, ['open high', 'look']);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    expect(w.pictures, 0);
    expect(w.repo.wants, isEmpty);
    expect(w.spoken.single, contains('faces blurred on this phone'));
    await w.tap('askodoxLiveConsent-yes');
    await w.run(3);
    expect(w.repo.wants, ['']);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'yes');
    expect(w.words('askodoxLiveNow-0'), 'One person is here');
    expect(tester.takeException(), isNull);
  });

  testWidgets('no = only the boxes of this phone, with a way back; only this time is not kept', (tester) async {
    final w = _World(tester);
    await w.open(const {});
    await w.tap('askodoxLiveConsent-no');
    await w.run(9);
    expect(w.repo.wants, isEmpty);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    await w.tap('askodoxLiveAgain');
    await w.tap('askodoxLiveConsent-edit');
    await w.tap('askodoxLiveAllow-once');
    await w.run(3);
    expect(w.repo.wants, ['']);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), isNull);
  });

  testWidgets('"this is the scale, right?" over the still it was seen on; yes = its name stays, kept for this shop', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    expect(find.text('This is the scale, right?'), findsOneWidget);
    expect(w.spoken, ['This is the scale, right?']);
    expect(w.there('askodoxLiveStill'), isTrue, reason: 'the box belongs to that picture, not to the moving one');
    expect(w.names(AskodoxLiveKind.asked), ['scale']);
    expect(w.names(AskodoxLiveKind.person), isEmpty);
    await w.tap('askodoxLiveAsk-yes');
    expect(w.there('askodoxLiveStill'), isFalse);
    expect(w.names(AskodoxLiveKind.confirmed), ['scale']);
    expect(w.words('askodoxLiveMine'), contains('scale ✓'));
    expect(w.words('askodoxLiveOut'), contains('cash box'));
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveKnownPrefs), '{"b1":["scale"]}');
    // turned away: the name goes at once, and it looks again when the phone stands still
    await w.run(0.4, turning: 0.6);
    expect(w.names(AskodoxLiveKind.confirmed), isEmpty);
    await w.run(8);
    expect(w.repo.wants.length, 2);
    expect(w.there('askodoxLiveAsk-yes'), isFalse, reason: 'he said it already');
    expect(w.names(AskodoxLiveKind.confirmed), ['scale']);
  });

  testWidgets('change: one tap puts the box, another name; the answers also by mouth', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    final say = AskodoxEyeBarWords.quickFor('/pos/:id/unload-live')!;
    expect(say('what are the sales today'), isFalse);
    expect(say('change'), isTrue);
    await w.run(0.2);
    await tester.tapAt(tester.getTopLeft(find.byKey(const Key('askodoxLiveStill'))) + const Offset(100, 100));
    await w.run(0.2);
    expect(w.boxes.single.box.cx, closeTo(0.25, 0.01));
    final wide = w.boxes.single.box.w;
    await w.tap('askodoxLiveSmaller');
    expect(w.boxes.single.box.w, lessThan(wide));
    await w.tap('askodoxLiveName-cashbox');
    expect(w.names(AskodoxLiveKind.asked), ['cash box']);
    await w.tap('askodoxLiveAsk-yes');
    expect(w.names(AskodoxLiveKind.confirmed), ['cash box']);
    await w.run(7);
    expect(w.repo.wants.last, 'cashbox', reason: 'looked at again with that in mind');
  });

  testWidgets('"not the scale, the cash box" said on the bar; the cash box question is written, never said aloud', (tester) async {
    final w = _World(tester);
    w.repo.places = [_noCash, _cash];
    await w.open(_yes);
    await w.run(3);
    expect(find.text('This is the cash box, right?'), findsOneWidget);
    expect(w.spoken, isEmpty);
    expect(AskodoxEyeBarWords.quickFor('/pos/:id/unload-live')!('కాదు'), isTrue);
    await w.run(0.2);
    expect(w.there('askodoxLiveAsk-yes'), isFalse);
    expect(w.names(AskodoxLiveKind.place), isEmpty);
  });

  testWidgets('far: come closer, said once; after the third look another phone, which opens the page for it', (tester) async {
    final w = _World(tester);
    w.repo.places = [_far, _noCash];
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveAsk-yes');
    expect(w.words('askodoxLiveAdvice'), contains('closer'));
    await w.run(7);
    expect(w.repo.wants.length, 2);
    expect(w.spoken.where((s) => s.contains('closer')).length, 1);
    await w.run(7);
    expect(w.there('askodoxLiveOffer-yes'), isTrue);
    await w.run(20);
    expect(w.repo.wants.length, 3, reason: 'it waits for his answer');
    await w.tap('askodoxLiveOffer-edit');
    await w.tap('askodoxLiveOther-dvr');
    await tester.pumpAndSettle();
    expect(find.text('EYES dvr'), findsOneWidget);
    expect(w.camera.open, 0, reason: 'the other page needs the camera');
  });

  testWidgets('the number beside the scale only when it is sure; an empty scale is "weighed"', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveAsk-yes');
    w.digits = '3605';
    await w.run(5);
    expect(w.names(AskodoxLiveKind.confirmed), ['scale'], reason: 'no point was read');
    w.digits = '3.605';
    await w.run(5);
    expect(w.names(AskodoxLiveKind.confirmed), ['scale · 3.605']);
    expect(w.words('askodoxLiveNow-0'), 'Goods on the scale: 3.605');
    w.digits = '0.000';
    await w.run(5);
    expect(w.words('askodoxLiveNow-0'), 'Weighed, the scale is empty (3.605)');
    expect(w.spoken, ['This is the scale, right?'], reason: 'numbers are never said');
  });

  testWidgets('recording: silent, no picture to the server, the rush alarm still counts people; then the story first', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(1.5);
    w.things = [for (var i = 0; i < 6; i++) AskodoxAiThing('person', 0.9, i * 0.15, 0.2, i * 0.15 + 0.12, 0.8)];
    final before = w.spoken.length;
    await w.tap('askodoxUnloadRecord');
    final asked = w.repo.wants.length;
    await w.run(26);
    expect(w.repo.wants.length, asked);
    expect(w.spoken.length, before);
    expect(w.names(AskodoxLiveKind.person).length, 6);
    expect(w.repo.alerts, [6]);
    await w.tap('askodoxUnloadRecord');
    expect(w.there('askodoxLiveAsk-yes'), isFalse);
    expect(w.camera.log.last, 'record off', reason: 'no live look beside the video\'s own question');
    await w.run(9);
    expect(w.repo.wants.length, asked);
    if (w.there('askodoxClipLookAsk-no')) await w.tap('askodoxClipLookAsk-no');
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxLiveMore')), 80,
        scrollable: find.descendant(of: find.byKey(const Key('askodoxClipPanel')), matching: find.byType(Scrollable)));
    await w.tap('askodoxLiveMore');
    await w.run(3);
    expect(w.camera.log.last, 'look');
    expect(w.repo.wants.length, asked + 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a call or another app: silent and closed; back = open again', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(1.2);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await w.run(3);
    final spoken = w.spoken.length;
    expect(w.camera.open, 0);
    expect(w.boxes, isEmpty);
    await w.run(10);
    expect(w.spoken.length, spoken);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await w.run(4);
    expect(w.camera.open, 1);
    expect(w.there('askodoxLiveAsk-yes'), isTrue);
  });

  testWidgets('the camera stops giving pictures: opened again once, then said', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    w.camera.dead = true;
    await w.run(6);
    expect(w.camera.log.where((l) => l.startsWith('open')).length, 2);
    await w.run(6);
    expect(find.textContaining('The camera stopped'), findsOneWidget);
    w.camera.dead = false;
    await tester.tap(find.byKey(const Key('askodoxLiveRest')));
    await w.run(2);
    expect(w.there('askodoxLiveRest'), isFalse);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    expect(w.camera.open, 1);
  });

  testWidgets('nobody for ten minutes = it rests; a hand on the page keeps it', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    w.things = const [];
    w.now = w.now.add(const Duration(minutes: 11));
    w.camera.shoot();
    await w.run(2);
    expect(find.textContaining('Tap and I look again'), findsOneWidget);
    expect(w.camera.frames, isNull);
    await tester.tap(find.byKey(const Key('askodoxLiveRest')));
    await w.run(2);
    expect(w.there('askodoxLiveRest'), isFalse);
  });

  testWidgets('the mic refused: it looks all the same and says that a video has no sound', (tester) async {
    final w = _World(tester);
    w.camera.refuseMic = true;
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.run(1);
    expect(w.camera.log, contains('open high silent'));
    expect(find.textContaining('no sound'), findsOneWidget);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  testWidgets('on its side: hold it upright, nothing is sent; no net and the day\'s end are said, boxes go on', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    w.leans.add((9.7, 0.2, 0));
    await w.run(8);
    expect(w.there('askodoxLiveSideways'), isTrue);
    expect(w.repo.wants, isEmpty);
    w.leans.add((0.2, 9.7, 0));
    w.repo.refuse = const AskodoxPosException('network');
    await w.run(3);
    expect(w.words('askodoxLiveQuiet'), contains('No net'));
    w.repo.refuse = const AskodoxPosException('rejected', '', 'daily_cap');
    await w.run(14);
    expect(w.words('askodoxLiveQuiet'), contains('used up'));
    final n = w.repo.wants.length;
    await w.run(20);
    expect(w.repo.wants.length, n);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  testWidgets('faces that could not be blurred are never sent', (tester) async {
    final w = _World(tester)..blurs = false;
    await w.open(_yes);
    await w.run(20);
    expect(w.repo.wants, isEmpty);
    expect(w.pictures, inInclusiveRange(2, 3), reason: 'tried again, each time later');
    expect(w.words('askodoxLiveQuiet'), contains('could not be blurred'));
  });

  testWidgets('the speaker button silences the page and is remembered; leaving closes everything', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.tap('askodoxLiveVoice');
    await w.run(3);
    expect(w.spoken, isEmpty);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveVoicePrefs), 'off');
    w.router.go('/');
    await tester.pumpAndSettle();
    expect(w.camera.open, 0);
    expect(w.turns.hasListener, isFalse);
    expect(AskodoxEyeBarWords.quickFor('/pos/:id/unload-live'), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no answer for a while: the live picture comes back', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    expect(w.there('askodoxLiveStill'), isTrue);
    await w.run(26);
    expect(w.there('askodoxLiveStill'), isFalse);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  test('which alert: asked only when a work really rings the phone', () {
    expect(askodoxClipAskWords(false), 'What should the camera watch here?');
    expect(askodoxClipAskWords(true, rings: true), contains('ఏ అలర్ట్ కావాలి'));
    final story = AskodoxClipStory.from(const {
      'story': {'te': 'x', 'en': 'x'},
      'jobs': [{'key': 'queue_wait', 'te': 'x', 'en': 'Waiting', 'runs': 'eyes', 'rings': true}],
    })!;
    expect(story.say(false), endsWith('Which alert?'));
    expect(AskodoxClipStory.from(story.toJson())!.rings, isTrue);
  });
}
