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
import 'package:podx/features/camera_eyes/eyes_session.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_painter.dart';
import 'package:podx/features/camera_live/live_pictures.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/yield/clip_story.dart';
import 'package:podx/features/yield/unload_live.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart' show AskodoxPageChatBar;
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-27: the page the owner opens, with a camera, a finder and a server that are made here.
class _Camera extends CameraPlatform {
  final log = <String>[];
  bool refuseMic = false, dead = false, taken = false, noVideo = false;
  int open = 0, _next = 0, light = 120, walker = 0;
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
  Stream<CameraInitializedEvent> onCameraInitialized(int id) => taken
      ? StreamController<CameraInitializedEvent>().stream // Android never answers when another app holds the camera
      : Stream.value(CameraInitializedEvent(id, 1280, 720, ExposureMode.auto, true, FocusMode.auto, true));
  @override
  Stream<CameraErrorEvent> onCameraError(int id) {
    final c = StreamController<CameraErrorEvent>();
    if (taken) c.add(CameraErrorEvent(id, 'camera in use'));
    return c.stream;
  }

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
    if (noVideo) throw PlatformException(code: 'RuntimeException', message: 'stop failed: -1007');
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
    CameraImagePlane plane(int w, int h) {
      final bytes = Uint8List(w * h)..fillRange(0, w * h, light);
      for (var y = h ~/ 3; y < h ~/ 3 * 2 && walker > 0; y++) {
        bytes.fillRange(y * w + w ~/ 3, y * w + w ~/ 3 * 2, 230);
      }
      return CameraImagePlane(bytes: bytes, bytesPerRow: w, bytesPerPixel: 1);
    }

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
  AskodoxJson? answer;
  Completer<void>? wait;
  final wants = <String>[], clips = <int>[], alerts = <int>[];

  @override
  Future<AskodoxJson> eyesLiveLook(String id, String base64Jpeg, {String want = ''}) async {
    wants.add(want);
    if (wait case final w?) await w.future;
    if (refuse case final e?) throw e;
    if (answer case final a?) return a;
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
  final spoken = <String>[], native = <String>[];
  bool look = true;
  final turns = StreamController<(double, double, double)>.broadcast(sync: true);
  final leans = StreamController<(double, double, double)>.broadcast(sync: true);
  DateTime now = DateTime(2026, 12, 27, 19);
  List<AskodoxAiThing> things = const [AskodoxAiThing('person', 0.9, 0.1, 0.2, 0.3, 0.7)];
  String digits = '';
  int pictures = 0;
  bool blurs = true, finder = true;
  Map<String, Object?> health = {'deviceTotalMb': 6000, 'thermalStatus': 0, 'batteryPercent': 80};
  final upright = <int>[];
  late GoRouter router;

  Future<void> open(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    CameraPlatform.instance = camera;
    final calls = tester.binding.defaultBinaryMessenger;
    calls.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
      native.add(call.method);
      return call.method == 'deviceHealth' ? health : true;
    });
    calls.setMockMethodCallHandler(const MethodChannel('com.askodox.app/phone_os'), (call) async => {'mic_camera': !camera.refuseMic});
    calls.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') upright.add((call.arguments as List).length);
      return null;
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    router = GoRouter(initialLocation: '/pos/b1/unload-live?look=1', routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('HOME'), routes: [
        GoRoute(path: 'pos/:id/unload-live', builder: (_, s) => AskodoxUnloadLiveScreen(businessId: s.pathParameters['id']!, look: look)),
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
          see: (f) async => finder ? AskodoxAiLook(things, 5) : null,
          picture: (f, visible) async {
            pictures++;
            return blurs ? Uint8List.fromList(kTransparentImage) : null;
          },
          digits: (f, scale, display, _) async => [AskodoxLiveText(digits, display), const AskodoxLiveText('Max 30kg e=0.005kg', AskodoxEyesBox(0.1, 0.1, 0.2, 0.105))],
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

  testWidgets('the AI gave no answer: nothing is claimed, tried again a few times, then it waits for him', (tester) async {
    final w = _World(tester);
    w.repo.answer = const {'read': false, 'dark': false, 'say_te': '', 'say_en': '', 'places': <Object?>[], 'things': <Object?>[]};
    await w.open(_yes);
    await w.run(3);
    expect(w.words('askodoxLiveQuiet'), contains('could not look just now'));
    await w.run(150);
    expect(w.spoken, isEmpty, reason: 'never "I cannot see the scale", never "another phone there?"');
    expect(w.there('askodoxLiveOffer-yes'), isFalse);
    expect(w.repo.wants.length, 5);
    expect(w.words('askodoxLiveQuiet'), contains('tap "Look again"'));
    w.repo.answer = null;
    await w.tap('askodoxLiveAgain');
    await w.run(2);
    expect(w.there('askodoxLiveAsk-yes'), isTrue);
  });

  testWidgets('turned to another side: the old name does not come back on it while the server looks, nor when that look fails', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveAsk-yes');
    expect(w.names(AskodoxLiveKind.confirmed), ['scale']);
    final wait = w.repo.wait = Completer<void>();
    w.repo.refuse = const AskodoxPosException('network');
    await w.run(0.5, turning: 0.8);
    await w.run(8);
    expect(w.repo.wants.length, 2);
    expect(w.names(AskodoxLiveKind.confirmed), isEmpty);
    wait.complete();
    w.repo.wait = null;
    await w.run(3);
    expect(w.words('askodoxLiveQuiet'), contains('No net'));
    expect(w.names(AskodoxLiveKind.confirmed), isEmpty);
    w.repo.refuse = null;
    await w.run(20);
    expect(w.names(AskodoxLiveKind.confirmed), ['scale']);
  });

  testWidgets('dark: said at once, also where no thing was found; the light put on = it looks again', (tester) async {
    final w = _World(tester);
    w.repo.answer = {'read': true, 'dark': true, 'say_te': 'x', 'say_en': 'It is dark here. Please put on a light.', 'places': const [_noCash], 'things': const <Object?>[]};
    await w.open(_yes);
    await w.run(3);
    expect(w.spoken, ['It is dark here. Please put on a light.']);
    expect(w.words('askodoxLiveAdvice'), contains('dark'));
    await w.run(40);
    expect(w.repo.wants.length, 3, reason: 'not for ever');
    expect(w.spoken.length, 1);
    w.repo.answer = null;
    w.camera.light = 170;
    await w.run(8);
    expect(w.there('askodoxLiveAsk-yes'), isTrue);
  });

  testWidgets('nothing it knows in the picture: one quiet line, and "look again" shows that it is looking', (tester) async {
    final w = _World(tester);
    w.repo.places = const [_noCash];
    await w.open(_yes);
    await w.run(3);
    expect(w.words('askodoxLiveQuiet'), contains('nothing I know'));
    expect(w.there('askodoxLiveWait'), isFalse);
    w.repo.wait = Completer<void>();
    await w.tap('askodoxLiveAgain');
    await w.run(2);
    expect(w.words('askodoxLiveWait'), contains('Looking'));
    expect(w.there('askodoxLiveQuiet'), isFalse);
    w.repo.wait!.complete();
    await w.run(1);
    expect(w.there('askodoxLiveWait'), isFalse);
  });

  testWidgets('his yes can be taken back: a picture being made does not go, the names go away', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveAsk-yes');
    await w.tap('askodoxLiveNoMore');
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'no');
    expect(w.names(AskodoxLiveKind.confirmed), isEmpty);
    await w.run(1, turning: 0.8);
    await w.run(20);
    expect(w.repo.wants.length, 1);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    await w.tap('askodoxLiveAgain');
    await w.tap('askodoxLiveConsent-yes');
    await w.run(3);
    expect(w.repo.wants.length, 2);
  });

  testWidgets('camera eyes has the camera: a no is one no, his tap asks again; a yes is not asked twice', (tester) async {
    final eyes = AskodoxEyesSession.instance..set(running: true, ownCamera: true);
    addTearDown(eyes.reset);
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    const claim = ValueKey('askodoxCameraClaim');
    expect(find.byKey(claim), findsOneWidget);
    await tester.tap(find.text('No'));
    await w.run(3);
    expect(find.byKey(claim), findsNothing);
    expect(w.camera.open, 0);
    expect(find.textContaining('Camera eyes is using'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxLiveOpenAgain')));
    await w.run(1);
    await tester.tap(find.text('Yes'));
    await w.run(2);
    expect((w.camera.open, eyes.paused), (1, true));
    w.router.push('/pos/b1/camera-eyes?on=x');
    await tester.pumpAndSettle();
    expect((w.camera.open, eyes.paused), (0, false), reason: 'camera eyes has its camera back meanwhile');
    w.router.pop();
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5)).catchError((Object _) => 0);
    await w.run(2);
    expect(find.byKey(claim), findsNothing);
    expect((w.camera.open, eyes.paused), (1, true));
  });

  testWidgets('camera eyes started or stopped after the live page was opened: asked then, and an old no does not stand for ever', (tester) async {
    final eyes = AskodoxEyesSession.instance;
    addTearDown(eyes.reset);
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    const claim = ValueKey('askodoxCameraClaim');
    expect(find.byKey(claim), findsNothing);
    Future<void> there(void Function() what) async {
      w.router.push('/pos/b1/camera-eyes?on=x');
      await w.run(1);
      what();
      w.router.pop();
      await w.run(2);
    }

    await there(() => eyes.set(running: true, ownCamera: true));
    expect(find.byKey(claim), findsOneWidget, reason: 'he started it a moment ago: never paused without a question');
    expect(eyes.paused, isFalse);
    await tester.tap(find.text('No'));
    await w.run(1);
    expect(w.camera.open, 0);
    await there(eyes.reset);
    expect(find.byKey(claim), findsNothing);
    expect(w.camera.open, 1, reason: 'nothing uses the camera any more');
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  testWidgets('another app holds the camera: said, with a button that opens it', (tester) async {
    final w = _World(tester);
    w.camera.taken = true;
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.run(1);
    expect(find.textContaining('Another app may be using it'), findsOneWidget);
    w.camera.taken = false;
    await tester.tap(find.byKey(const Key('askodoxLiveOpenAgain')));
    await w.run(2);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  testWidgets('stopped before there was a video: said, and the live picture comes back by itself', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.run(1);
    w.camera.noVideo = true;
    await w.tap('askodoxUnloadRecord');
    await w.tap('askodoxUnloadRecord');
    await w.run(2);
    expect(find.textContaining('The video was not saved'), findsOneWidget);
    expect(w.there('askodoxClipLookAsk-yes'), isFalse, reason: 'there is no video to tell about');
    expect(w.camera.log.last, 'look');
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    expect(w.camera.open, 1);
  });

  testWidgets('a call takes the camera while recording: when he is back the page says that the video was lost', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.tap('askodoxUnloadRecord');
    await w.run(3);
    w.camera.noVideo = true;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await w.run(3);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await w.run(12);
    expect(w.words('askodoxUnloadLost'), contains('was not saved'), reason: 'still there, he may have talked for long');
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    w.camera.noVideo = false;
    await w.tap('askodoxUnloadRecord');
    await w.run(2);
    expect(w.there('askodoxUnloadLost'), isFalse);
  });

  testWidgets('the trip pad: a broken recording opens the camera again, the next one works; behind another app only when he is back', (tester) async {
    final w = _World(tester)..look = false;
    await w.open(const {});
    w.camera.noVideo = true;
    await w.tap('askodoxUnloadRecord');
    await w.tap('askodoxUnloadRecord');
    await w.run(1);
    expect(w.words('askodoxUnloadLost'), contains('was not saved'));
    expect(w.camera.open, 1);
    await w.tap('askodoxUnloadRecord');
    expect(w.camera.log.last, 'record');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await w.run(1);
    final before = w.camera.log.length;
    expect(w.camera.log.last, 'record off', reason: 'the other app holds the camera');
    w.camera.noVideo = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await w.run(1);
    expect(w.camera.log.sublist(before), ['close', 'open high']);
    await w.tap('askodoxUnloadRecord');
    expect(w.camera.log.last, 'record');
    await w.tap('askodoxUnloadRecord');
    expect(w.there('askodoxUnloadLost'), isFalse);
  });

  testWidgets('record tapped on the stopped camera: it is opened again first', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    w.camera.dead = true;
    await w.run(12);
    expect(w.there('askodoxLiveRest'), isTrue);
    final opened = w.camera.log.where((l) => l.startsWith('open')).length;
    w.camera.dead = false;
    await w.tap('askodoxUnloadRecord');
    await w.run(1);
    expect(w.camera.log.where((l) => l.startsWith('open')).length, opened + 1);
    expect(w.camera.log.last, 'record');
    expect(w.there('askodoxLiveRest'), isFalse);
  });

  testWidgets('its voice stops when another app comes, also a video\'s question; it never speaks into the open mic or over a payment', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    w.repo.wait = Completer<void>();
    await w.run(2);
    expect(w.repo.wants.length, 1);
    w.native.clear();
    AskodoxPageChatBar.listening.value = true;
    addTearDown(() => AskodoxPageChatBar.listening.value = false);
    await w.run(0.1);
    expect(w.native, contains('stopSpeaking'), reason: 'what it was saying is not recorded as his words');
    w.repo.wait!.complete();
    w.repo.wait = null;
    await w.run(1);
    expect(w.there('askodoxLiveAsk-yes'), isTrue, reason: 'written');
    expect(w.spoken, isEmpty, reason: 'his own question to the bar would hear "is this the scale?" as his yes');
    AskodoxPageChatBar.listening.value = false;
    await w.tap('askodoxLiveAsk-yes');
    await w.tap('askodoxUnloadRecord');
    await w.run(3);
    await w.tap('askodoxUnloadRecord');
    await w.run(1);
    expect(w.spoken, isNotEmpty);
    w.native.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await w.run(0.5);
    expect(w.native, contains('stopSpeaking'), reason: 'the story is not read out over the ringing phone');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await w.run(1);
  });

  testWidgets('yes taken back and given again on a phone that lies still: it looks again; "look again" also lifts the rest', (tester) async {
    final w = _World(tester);
    w.repo.places = const [];
    await w.open(_yes);
    await w.run(3);
    expect(w.repo.wants.length, 1);
    await w.tap('askodoxLiveNoMore');
    await w.tap('askodoxLiveAgain');
    await w.tap('askodoxLiveConsent-yes');
    await w.run(3);
    expect(w.repo.wants.length, 2);
    w.things = const [];
    w.now = w.now.add(const Duration(minutes: 11));
    w.camera.shoot();
    await w.run(2);
    expect(w.there('askodoxLiveRest'), isTrue);
    await w.tap('askodoxLiveAgain');
    await w.run(3);
    expect(w.there('askodoxLiveRest'), isFalse);
    expect(w.repo.wants.length, 3);
  });

  testWidgets('"show me the scale" said while a look is on its way is not forgotten; "not the scale" takes a wrong name away', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    final say = AskodoxEyeBarWords.quickFor('/pos/:id/unload-live')!;
    w.repo.places = [_noCash, {..._scale, 'state': 'not_seen', 'box': null, 'display': null}];
    await w.run(3);
    final slow = w.repo.wait = Completer<void>();
    await w.run(0.4, turning: 0.6);
    await w.run(6);
    expect(w.repo.wants, ['', ''], reason: 'the second look is on its way');
    expect(say('scale'), isTrue);
    w.repo.wait = null;
    slow.complete();
    await w.run(3);
    expect(w.repo.wants, ['', '', 'scale']);
    w.repo.places = const [_scale];
    expect(say('look at the scale'), isTrue);
    await w.run(3);
    await w.tap('askodoxLiveAsk-yes');
    expect(w.names(AskodoxLiveKind.confirmed), ['scale']);
    expect(say('this is not the scale'), isTrue);
    await w.run(0.2);
    expect(w.names(AskodoxLiveKind.confirmed), isEmpty);
    expect(say('this is not the scale'), isFalse, reason: 'no such name on the picture any more: the bar answers');
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveKnownPrefs), '{"b1":[]}');
  });

  testWidgets('recording out of the rest: the picture is free again; very hot while recording = written, the video goes on', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    w.things = const [];
    w.now = w.now.add(const Duration(minutes: 11));
    w.camera.shoot();
    await w.run(2);
    expect(w.there('askodoxLiveRest'), isTrue);
    w.health = {'deviceTotalMb': 6000, 'thermalStatus': 4, 'batteryPercent': 80};
    await w.tap('askodoxUnloadRecord');
    await w.run(32);
    expect(w.there('askodoxLiveRest'), isFalse);
    expect(w.there('askodoxLiveHot'), isTrue);
    expect(w.camera.log.last, 'record');
    await w.tap('askodoxUnloadRecord');
    expect(w.camera.log.last, 'record off');
  });

  testWidgets('the voice is off: silent after a video too, and the button is still there; the next part is never spoken into', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.tap('askodoxUnloadRecord');
    await w.run(301);
    expect(w.camera.log.where((l) => l == 'record').length, 2, reason: 'a new part every five minutes');
    expect(w.spoken, isEmpty);
    await w.tap('askodoxUnloadRecord');
    await w.run(1);
    expect(w.spoken.length, 1, reason: 'once, at the end');
    await w.tap('askodoxLiveVoice');
    await w.tap('askodoxUnloadRecord');
    await w.run(3);
    await w.tap('askodoxUnloadRecord');
    await w.run(2);
    expect(w.there('askodoxClipLookNote') || w.there('askodoxClipLookAsk'), isTrue);
    expect(w.spoken.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the mic given later: one tap, and the line goes', (tester) async {
    final w = _World(tester);
    w.camera.refuseMic = true;
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.run(1);
    w.camera.dead = true;
    await w.run(5); // opened again by itself: silent at once, Android does not ask again
    expect(w.camera.log.where((l) => l == 'open high silent').length, 2);
    w.camera
      ..dead = false
      ..refuseMic = false;
    await w.tap('askodoxLiveMic');
    await w.run(2);
    expect(w.camera.log.lastWhere((l) => l.startsWith('open')), 'open high');
    expect(w.there('askodoxLiveMic'), isFalse);
  });

  testWidgets('a phone without the finder shows movement', (tester) async {
    final w = _World(tester)..finder = false;
    await w.open(const {askodoxLiveAiPrefs: 'no'});
    await w.run(2);
    expect(w.boxes, isEmpty);
    w.camera.walker = 1;
    final seen = <AskodoxLiveKind>{};
    for (var i = 0; i < 10; i++) {
      await w.run(0.1);
      seen.addAll([for (final b in w.boxes) b.kind]);
    }
    expect(seen, {AskodoxLiveKind.move});
    w.camera.walker = 0;
    await w.run(2);
    expect(w.boxes, isEmpty);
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
