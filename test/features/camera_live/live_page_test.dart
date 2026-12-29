import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:podx/features/camera_eyes/eyes_helper_phone.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_painter.dart';
import 'package:podx/features/camera_live/live_pictures.dart';
import 'package:podx/features/camera_live/live_panel.dart' show askodoxLiveConsentLine;
import 'package:podx/features/fast_bill/fast_bill_widgets.dart' show AskodoxHoldMic;
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/page_brain.dart';
import 'package:podx/services/in_app_assistant_service.dart' show AskodoxAppAction;
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/home/application/conversation_archive.dart' show askodoxChatRequestProvider;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/yield/clip_story.dart';
import 'package:podx/features/yield/clip_watch.dart' show AskodoxClipRecord;
import 'package:podx/features/yield/unload_live.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart' show AskodoxPageChatBar;
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-27: the page the owner opens, with a camera, a finder and a server that are made here.
class _Camera extends CameraPlatform {
  final log = <String>[];
  bool refuseMic = false, dead = false, taken = false, noVideo = false;
  Completer<void>? slow; // Android takes its time to open it
  int open = 0, _next = 0, light = 120, walker = 0;
  void Function(CameraImageData)? recordTo;
  StreamController<CameraImageData>? frames;

  @override
  Future<List<CameraDescription>> availableCameras() async =>
      const [CameraDescription(name: '0', lensDirection: CameraLensDirection.back, sensorOrientation: 0)];
  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async {
    if (refuseMic && s.enableAudio) throw PlatformException(code: 'AudioAccessDenied');
    if (slow case final w?) await w.future;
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
  'key': 'scale', 'te': 'కాటా', 'en': 'scale', 'state': 'clear', 'box': [0.3, 0.3, 0.7, 0.6], 'sure': true,
  'display': [0.4, 0.5, 0.55, 0.55], 'say_te': '', 'say_en': '', //
};
const _noCash = {'key': 'cashbox', 'te': 'గల్లా పెట్టె', 'en': 'cash box', 'state': 'not_seen', 'box': null};
final _cash = {..._noCash, 'state': 'clear', 'box': const [0.0, 0.7, 0.3, 0.95], 'sure': true};
const _knife = {'te': 'కత్తి', 'en': 'knife', 'box': [0.75, 0.75, 0.95, 0.95]};

/// What the brain makes of his words.
AskodoxJson _order(String te, String en, {String kind = 'happens', List<int> n = const [], String say = '', String mode = 'add'}) => {
      'read': true, 'yes': false, 'names': const <Object?>[], 'mode': mode, 'stop': const <Object?>[], 'look': false, 'not_camera': false,
      'orders': [{'kind': kind, 'te': te, 'en': en, 'what': 'TOLD WHEN $en', 'n': n}],
      'say_te': say, 'say_en': say, //
    };
/// A number work with what the brain wrote for it.
AskodoxJson _worked(Map<String, Object?> calc, {String say = ''}) => {
      ..._order('x', 'x', say: say),
      'orders': [{'kind': 'number', 'te': 'బరువు లెక్క', 'en': 'Weight worked out', 'what': 'the weight', 'n': const [1], 'calc': calc}], //
    };
const _said = {'read': true, 'yes': false, 'names': <Object?>[], 'orders': <Object?>[], 'mode': 'add', 'stop': <Object?>[], 'look': false, 'not_camera': false, 'say_te': '', 'say_en': ''};

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  List<Object?> places = [_scale, _cash], things = const [];
  AskodoxPosException? refuse, refuseWords, refuseWatch, refuseRead;
  AskodoxJson? answer;
  AskodoxJson clip = const {'read': false};
  Completer<void>? wait, waitWords;

  /// What the next words and the next looks bring (the last one stays).
  List<AskodoxJson> words = []; // the last one answers whatever comes after it
  final seen = <AskodoxJson>[];
  String shown = '';
  int looks = 0, reads = 0;
  final marks = <List<Object?>>[];
  final asked = <Map<String, Object?>>[], watched = <Map<String, Object?>>[];
  final clips = <int>[], alerts = <int>[];

  @override
  Future<AskodoxJson> eyesLiveLook(String id, String base64Jpeg, {String want = '', List<Map<String, Object?>> marks = const []}) async {
    looks++;
    this.marks.add(marks);
    if (wait case final w?) await w.future;
    if (refuse case final e?) throw e;
    return answer ??
        {
          'read': true, 'dark': false, 'places': places, 'things': things,
          'can': const [{'te': 'ప్రతి బరువు రాయి', 'en': 'Write every weight'}, {'te': 'ఎవరైనా వస్తే చెప్పు', 'en': 'Tell me when somebody comes'}], //
        };
  }

  @override
  Future<AskodoxJson> eyesLiveOrder(String id, Map<String, Object?> body) async {
    asked.add(jsonDecode(jsonEncode(body)) as Map<String, Object?>);
    if (waitWords case final w?) await w.future;
    if (refuseWords case final e?) throw e;
    return words.length > 1 ? words.removeAt(0) : (words.firstOrNull ?? _said);
  }

  @override
  Future<AskodoxJson> eyesLiveWatch(String id, Map<String, Object?> body) async {
    watched.add(jsonDecode(jsonEncode(body)) as Map<String, Object?>);
    if (refuseWatch case final e?) throw e;
    return seen.isEmpty ? const {'read': true, 'now_te': 'ఒకరు ఉన్నారు', 'now_en': 'One person is here', 'events': <Object?>[]} : seen.removeAt(0);
  }

  @override
  Future<String> eyesLiveRead(String id, String base64Jpeg, String name) async {
    reads++;
    if (refuseRead case final e?) throw e;
    return shown;
  }

  @override
  Future<AskodoxJson> eyesClipLook(String id, List<(int, String)> stills, int seconds) async {
    clips.add(stills.length);
    return clip;
  }

  @override
  Future<AskodoxJson> eyesOwnAlert(String id, {String kind = 'rush', required int people, String pushToken = ''}) async {
    alerts.add(people);
    return const {'reason': 'sent'};
  }
}

/// Moments are written down here, not on a disk (a test's own time never waits for one).
class _Moments extends AskodoxLiveMomentStore {
  const _Moments(this.kept);
  final List<String> kept;
  @override
  Future<AskodoxLiveMoment> add(String shop, AskodoxLiveMoment m, Uint8List? jpeg) async {
    kept.add('$shop ${m.en}${jpeg == null ? '' : ' +picture'}');
    return m;
  }

  @override
  Future<void> remove(String shop, DateTime at, {String te = ''}) async => kept.removeLast(); // the one put away last
  @override
  Future<File?> picture(AskodoxLiveMoment m) async => null;
  @override
  Future<void> tidy(DateTime now) async {}
}

class _World {
  _World(this.tester);
  final WidgetTester tester;
  final camera = _Camera();
  final repo = _Repo();
  String? Function(String words, List<(String, String)> before) brain = (_, __) => null;

  /// The one brain's whole answer (its page, its chips), instead of [brain]; noAnswer = it gave none.
  AskodoxPageAnswer? told;
  bool noAnswer = false;
  final spoken = <String>[], native = <String>[], kept = <String>[];

  bool look = true;
  String say = '';
  final turns = StreamController<(double, double, double)>.broadcast(sync: true);
  final leans = StreamController<(double, double, double)>.broadcast(sync: true);
  DateTime now = DateTime(2026, 12, 27, 19);
  List<AskodoxAiThing> things = const [AskodoxAiThing('person', 0.9, 0.1, 0.2, 0.3, 0.7)];
  String digits = '';
  int made = 0;
  bool blurs = true, finder = true;
  Completer<void>? blurring;
  Map<String, Object?> health = {'deviceTotalMb': 6000, 'thermalStatus': 0, 'batteryPercent': 80};
  final upright = <int>[];
  final dim = <bool>[];
  bool dimmed = false, lit = false;
  late GoRouter router;

  Future<void> open(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    CameraPlatform.instance = camera;
    final calls = tester.binding.defaultBinaryMessenger;
    calls.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
      native.add(call.method);
      if (call.method == 'screenDim' && ((call.arguments as Map)['on'] as bool) != dimmed) dim.add(dimmed = !dimmed);
      if (call.method == 'keepScreenOn') lit = (call.arguments as Map)['on'] as bool;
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
        GoRoute(path: 'pos/:id/unload-live', builder: (_, s) => AskodoxUnloadLiveScreen(businessId: s.pathParameters['id']!, look: look, say: say)),
        GoRoute(path: 'other', builder: (_, __) => const Text('OTHER')),
        GoRoute(path: 'pos/:id/camera-eyes', builder: (_, s) => Text('EYES ${s.uri.queryParameters['on']}')),
      ]),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(repo),
        askodoxUnloadSaverProvider.overrideWithValue((path, name) async => true),
        askodoxClipSafeProvider.overrideWithValue((jpeg) async => jpeg),
        askodoxGuideSpeakerProvider.overrideWithValue((text, lang) async => spoken.add(text)),
        askodoxAnswerSpeakerProvider.overrideWithValue((text, lang) async => spoken.add(text)),
        askodoxLiveMomentStoreProvider.overrideWithValue(_Moments(kept)),
        askodoxLiveClockProvider.overrideWithValue(() => now),
        askodoxPageBrainProvider.overrideWithValue((ask) async {
          if (noAnswer) return null;
          if (told case final t?) return t;
          final said = brain(ask.words, [for (var i = 0; i + 1 < ask.history.length; i += 2) (ask.history[i].$2, ask.history[i + 1].$2)]);
          return said == null ? const AskodoxPageAnswer('', toChat: true) : AskodoxPageAnswer(said);
        }),
        askodoxLiveSensesProvider.overrideWithValue(AskodoxLiveSenses(
          see: (f) async => finder ? AskodoxAiLook(things, 5) : null,
          picture: (f, visible) async {
            made++;
            return blurs ? Uint8List.fromList(kTransparentImage) : null;
          },
          parts: (frames, visible, part, {bool small = false}) async {
            if (blurring case final b?) await b.future;
            return blurs ? [for (final _ in frames) Uint8List.fromList(kTransparentImage)] : null;
          },
          small: (f, visible) async => Uint8List.fromList(kTransparentImage),
          cells: (f, box) => const [],
          digits: (f, scale, display, _) async => [AskodoxLiveText(digits, display ?? const AskodoxEyesBox(0.42, 0.52, 0.52, 0.55)), const AskodoxLiveText('Max 30kg e=0.005kg', AskodoxEyesBox(0.1, 0.1, 0.2, 0.105))],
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

  /// He holds the button and says it.
  Future<void> talk(String words, {bool complete = true}) async {
    final mic = tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic));
    mic.onListening!(true);
    await run(0.3);
    mic.onListening!(false);
    mic.onWords(words, complete);
    await run(0.3);
  }

  /// Another app comes to the front / he is back.
  Future<void> away(bool on) async {
    for (final s in on
        ? [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]
        : [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await run(1);
  }

  /// "1 scale, 2 cash box": every mark on the picture.
  String get marks => [for (final b in boxes) if (b.name.isNotEmpty && b.name != 'people') '${b.n} ${b.name}'].join(', ');
  /// Down the panel to [key].
  Future<void> reach(String key) async {
    final panel = find.byKey(const Key('askodoxClipPanel'));
    for (var i = 0; i < 40 && find.byKey(ValueKey(key)).hitTestable().evaluate().isEmpty; i++) {
      await tester.drag(panel, const Offset(0, -60), warnIfMissed: false);
      await run(0.1);
    }
  }

  List<AskodoxLiveBox> get boxes => tester.widget<AskodoxLiveBoxes>(find.byType(AskodoxLiveBoxes)).boxes.value;
  List<String> names(AskodoxLiveKind kind) => [for (final b in boxes) if (b.kind == kind) b.name];
  bool watches(String what) => find.text('👁 $what', skipOffstage: false).evaluate().isNotEmpty;
  bool there(String key) => find.byKey(ValueKey(key), skipOffstage: false).evaluate().isNotEmpty;
  String words(String key) => tester.widget<Text>(find.byKey(ValueKey(key), skipOffstage: false)).data!;
}

const _yes = {askodoxLiveAiPrefs: 'yes'}, _no = {askodoxLiveAiPrefs: 'no'};
final kTransparentImage = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, //
  0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01,
  0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
];

void main() {
  testWidgets('the camera is on at once, people are boxed; no picture leaves before his yes', (tester) async {
    final w = _World(tester);
    await w.open(const {});
    await w.run(9);
    expect(w.camera.log, ['open high', 'look']);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    expect((w.made, w.repo.looks), (0, 0));
    expect(w.words('askodoxLiveConsent'), askodoxLiveConsentLine(false));
    await w.tap('askodoxLiveOn');
    await w.run(3);
    expect(w.repo.looks, 1);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'yes');
    expect(tester.takeException(), isNull);
  });

  testWidgets('it TELLS first, in red with numbers; yes; then it asks what to watch; his words are done and shown', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('గల్లా తెరిస్తే చెప్పు', 'Tell when the cash box opens', n: [2], say: 'I will tell you when the cash box is opened.'));
    await w.open(_yes);
    await w.run(3);
    expect(w.spoken, ['number 1, the scale, number 2, the cash box, number 3, the people. Right?']);
    expect(w.marks, '1 scale, 2 cash box');
    expect({for (final b in w.boxes) (b.n, b.kind)}, {(1, AskodoxLiveKind.mark), (2, AskodoxLiveKind.mark), (3, AskodoxLiveKind.mark)});
    expect(w.there('askodoxLiveWhat'), isFalse, reason: 'one thing at a time');
    await w.tap('askodoxLiveNamesYes');
    expect(w.words('askodoxLiveWhat'), 'What shall I watch now?');
    expect(w.spoken.last, 'What shall I watch now?');
    expect(w.there('askodoxLiveCan-0'), isTrue);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveKnownPrefs), '{"b1":{"scale":"కాటా","cashbox":"గల్లా పెట్టె"}}');

    await w.talk('గల్లా పెట్టె తెరిస్తే నాకు చెప్పు');
    expect(w.words('askodoxLiveHeard'), contains('గల్లా పెట్టె తెరిస్తే'));
    expect((w.repo.asked.single['words'], w.repo.asked.single['asked']), ('గల్లా పెట్టె తెరిస్తే నాకు చెప్పు', 'what'));
    expect(w.repo.asked.single['marks'], [for (final m in [(1, 'కాటా', 'scale'), (2, 'గల్లా పెట్టె', 'cash box'), (3, 'మనుషులు', 'people')]) {'n': m.$1, 'te': m.$2, 'en': m.$3, 'seen': true}]);
    expect(w.spoken.last, 'I will tell you when the cash box is opened.');
    expect(w.watches('Tell when the cash box opens'), isTrue);
    expect(w.there('askodoxLiveWhat'), isFalse);

    // something moves at the box: three pictures at most, and what was seen is written, said and kept with its picture
    await w.run(6);
    w.repo.seen.add(const {
      'read': true, 'now_te': 'పెట్టె తెరిచి ఉంది', 'now_en': 'The box is open', //
      'events': [{'id': 'a', 'sure': true, 'at': 1, 'count': 1, 'te': 'గల్లా పెట్టె తెరిచారు', 'en': 'The cash box was opened'}],
    });
    w.camera.walker = 1;
    for (var i = 0; i < 90 && w.kept.isEmpty; i++) {
      await w.run(0.1);
    }
    expect(w.repo.watched.last['orders'], [{'id': 'a', 'te': 'గల్లా తెరిస్తే చెప్పు', 'en': 'Tell when the cash box opens', 'what': 'TOLD WHEN Tell when the cash box opens', 'n': [2]}]);
    expect((w.repo.watched.last['pictures'] as List).length, inInclusiveRange(1, 3));
    expect((w.repo.watched.last['ago'] as List).last, 0);
    expect(w.words('askodoxLiveNow'), 'Now: The box is open');
    expect(w.words('askodoxLiveCount-a'), 'Seen: 1');
    expect(w.spoken.last, 'The cash box was opened');
    expect(w.words('askodoxLiveTold-a'), endsWith('The cash box was opened'));
    await w.run(20);
    expect(w.there('askodoxLiveHeard'), isFalse, reason: 'the talk makes room for what happens');
    expect(find.byKey(const Key('askodoxLiveMoment-0')), findsOneWidget, reason: 'in sight without scrolling');
    expect(w.kept, ['b1 The cash box was opened +picture']);
    expect(jsonDecode((await SharedPreferences.getInstance()).getString(askodoxLiveOrdersPrefs)!)['b1']['te'], 'గల్లా తెరిస్తే చెప్పు');
    expect(tester.takeException(), isNull);
  });

  testWidgets('every weight on the scale: read on this phone, big beside its mark, a list with its sum, said when it stands', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ప్రతి బరువు రాయి', 'Write every weight', kind: 'number', n: [1]));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ప్రతి బరువు రాయి');
    w.digits = '1.850';
    await w.run(8);
    expect(w.words('askodoxLiveValue-a'), '1.850');
    expect(w.boxes.firstWhere((b) => b.n == 1).value, '1.850');
    expect(w.spoken.last, '1 kilo 850 grams');
    w.digits = '0.000';
    await w.run(4);
    w.digits = '2.400';
    await w.run(8);
    expect(w.words('askodoxLiveSum-a'), '2 weighings · 4.250 kg in all');
    expect((w.repo.reads, w.repo.watched.length), (0, 0), reason: 'the phone reads by itself: no picture, no money');
    // the brain is told what was read: the only numbers it may use
    await w.talk('how much so far');
    expect((w.repo.asked.last['facts'] as List).first, contains('2 weighings so far, together 4.250 kg'));
  });

  testWidgets('the phone cannot read the display: the AI reads it, and never for a day-long still picture', (tester) async {
    final w = _World(tester);
    w.repo
      ..words.add(_order('ప్రతి బరువు రాయి', 'Write every weight', kind: 'number', n: [1]))
      ..shown = '1.850';
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ప్రతి బరువు రాయి');
    await w.run(20);
    expect(w.words('askodoxLiveValue-a'), '1.850');
    expect(w.words('askodoxLiveSum-a'), '1 weighing · 1.850 kg in all');
  });

  testWidgets('"look at the scale, rate 240, tell me the total": what he asked for is the biggest on the page, said, and goes along', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_worked(const {'f': 'x*240', 'show': '₹{v}', 'te': '{v} రూపాయలు', 'en': '{v} rupees', 'adds': true}, say: 'Fine, I will work it out.'));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('కాటాను చూసి రేటు 240 దాని ప్రకారం టోటల్ చెప్పండి');
    expect((w.repo.asked.single['sums'], w.repo.asked.single['data'] is String), (true, true), reason: 'what the camera sees goes with his words');
    expect(w.words('askodoxLiveHow-a'), 'weight × 240');
    w.digits = '1.850';
    await w.run(8);
    expect((w.words('askodoxLiveValue-a'), w.words('askodoxLiveResult-a').trim()), ('1.850', '₹444'));
    expect(w.spoken.last, '1 kilo 850 grams, 444 rupees');
    w.digits = '0.000';
    await w.run(4);
    w.digits = '1.365';
    await w.run(8);
    expect(w.words('askodoxLiveSum-a'), '2 weighings · 3.215 kg in all · ₹771.60');
    expect(w.kept.last, contains('₹444'));
    await w.talk('how much so far');
    expect((w.repo.asked.last['facts'] as List).first, contains('together 3.215 kg = ₹771.60'));
    expect(((w.repo.asked.last['orders'] as List).single as Map)['calc'], containsPair('f', 'x*240'));
    expect((w.repo.asked.last['talk'] as List).single, {'he': 'కాటాను చూసి రేటు 240 దాని ప్రకారం టోటల్ చెప్పండి', 'you': 'Fine, I will work it out.', 'books': false});
    expect(tester.takeException(), isNull);
  });

  testWidgets('the weight lies there already when he asks: the result comes at once', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ప్రతి బరువు రాయి', 'Write every weight', kind: 'number', n: [1]));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ప్రతి బరువు రాయి');
    w.digits = '1.850';
    await w.run(8);
    expect(w.spoken.last, '1 kilo 850 grams');
    w.repo.words = [{..._worked(const {'f': 'x*240', 'show': '₹{v}', 'te': '{v} రూపాయలు', 'en': '{v} rupees', 'adds': true}, say: 'Fine.'), 'mode': 'replace'}];
    await w.talk('రేటు 240');
    expect((w.spoken.last, w.words('askodoxLiveAnswer')), ('1 kilo 850 grams, 444 rupees', '1.850 kg = ₹444'));
    expect(w.words('askodoxLiveSum-b'), '1 weighing · 1.850 kg in all · ₹444', reason: 'the same weighing, not a second one');
  });

  testWidgets('"tell me only above two kilos" and "10 rupees a glass": any sum the brain wrote, no page of its own for it', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_worked(const {'f': '', 'only_if': 'x>2'}));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('రెండు కిలోలు దాటితేనే చెప్పు');
    expect(w.words('askodoxLiveHow-a'), 'told only when weight > 2');
    final said = w.spoken.length;
    w.digits = '1.850';
    await w.run(8);
    expect(w.spoken.length, said);
    w.digits = '0.000';
    await w.run(4);
    w.digits = '2.100';
    await w.run(8);
    expect((w.spoken.length, w.spoken.last), (said + 1, '2 kilos 100 grams'));
    expect(w.words('askodoxLiveSum-a'), '2 weighings · 3.950 kg in all', reason: 'written all the same');
    // a counted thing
    w.repo.words = [{..._order('టీ లెక్క', 'Count the teas'), 'mode': 'replace', 'orders': [{'kind': 'happens', 'te': 'టీ లెక్క', 'en': 'Count the teas', 'what': 'a tea is given', 'n': const <int>[], 'calc': const {'f': 'n*10', 'show': '₹{v}', 'en': '{v} rupees'}}]}];
    await w.talk('ఒక్కో టీ 10');
    w.repo.seen.add(const {
      'read': true, 'now_te': 'x', 'now_en': 'x', 'events': [{'id': 'b', 'sure': true, 'at': 1, 'count': 2, 'te': 'రెండు టీలు ఇచ్చారు', 'en': 'Two teas were given'}], //
    });
    for (var i = 0; i < 90 && w.spoken.last != 'Two teas were given, 20 rupees'; i++) {
      await w.run(1);
    }
    expect(w.words('askodoxLiveCount-b'), 'Seen: 2 · ₹20');
    expect(tester.takeException(), isNull);
  });

  testWidgets('whatever he asks: seen on the picture, or known to the one brain, answered right here; what only the chat can show opens it', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    w.repo.words = [{..._said, 'say_te': 'మూడు ట్రేలు', 'say_en': 'Three trays of shrimp.'}];
    await w.talk('ఇవి ఏంటి');
    expect((w.words('askodoxLiveAnswer'), w.spoken.last), ('Three trays of shrimp.', 'Three trays of shrimp.'));
    expect(((w.repo.asked.last['orders'] as List).length, w.there('askodoxLiveToChat')), (0, false));
    // his books
    w.repo.words = [{..._said, 'not_camera': true, 'say_en': 'I do not know that.'}];
    w.brain = (words, before) => before.last.$2 == 'Three trays of shrimp.' ? 'Today 12 bills, 4,300 rupees. Shall I send it to you?' : null;
    await w.talk('ఈ రోజు అమ్మకం ఎంత');
    expect((w.words('askodoxLiveAnswer'), w.spoken.last, w.there('askodoxLiveToChat')), ('Today 12 bills, 4,300 rupees. Shall I send it to you?', 'Today 12 bills, 4,300 rupees. Shall I send it to you?', false));
    // his yes is for that question
    w.repo.words = [{..._said, 'not_camera': true}];
    w.brain = (words, before) => words == 'అవును' ? 'Sent.' : null;
    await w.talk('అవును');
    expect((w.repo.asked.last['talk'] as List).last['books'], isTrue);
    expect(w.words('askodoxLiveAnswer'), 'Sent.');
    // a page, results: the chat
    w.repo.words = [{..._said, 'not_camera': true}];
    w.brain = (words, before) => null;
    await w.talk('స్టాక్ పేజీ తెరువు');
    expect(w.there('askodoxLiveToChat'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"maybe" is not told; what he says was not so goes, and the next look hears of it', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    w.things = const [];
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    final said = w.spoken.length;
    Map<String, Object?> came(bool sure) => {
          'read': true, 'now_te': 'x', 'now_en': 'x', //
          'events': [{'id': 'a', 'sure': sure, 'at': 1, 'count': 1, 'te': 'ఒకరు వచ్చారు', 'en': 'One person came'}],
        };
    w.repo.seen.add(came(false));
    for (var i = 0; i < 60 && w.repo.watched.isEmpty; i++) {
      await w.run(1);
    }
    await w.run(1);
    expect((w.spoken.length, w.kept.length, w.there('askodoxLiveMoment-0')), (said, 0, false));
    expect((w.repo.watched.first['people'] as List).last, 0);
    expect(w.repo.watched.first['hand'], isFalse);
    w.repo.seen.add(came(true));
    w.camera.walker = 1;
    for (var i = 0; i < 90 && w.kept.isEmpty; i++) {
      await w.run(1);
    }
    expect((w.spoken.last, w.words('askodoxLiveCount-a')), ('One person came', 'Seen: 1'));
    await w.tap('askodoxLiveMoment-0');
    await w.tap('askodoxLiveNotSo');
    expect((w.there('askodoxLiveMoment-0'), w.there('askodoxLiveCount-a'), w.kept.length), (false, false, 0));
    final looks = w.repo.watched.length;
    w.camera.walker = 2;
    for (var i = 0; i < 90 && w.repo.watched.length == looks; i++) {
      await w.run(1);
    }
    expect(w.repo.watched.last['wrong'], ['One person came']);
    expect(w.repo.watched.last['told'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('he says nothing: the names stand, and it watches by itself; his own order takes its place', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.open(_yes);
    await w.run(3);
    await w.run(22);
    expect(w.words('askodoxLiveWhat'), isNotEmpty);
    await w.run(22);
    expect(w.watches('What goes on here'), isTrue);
    expect(w.watches('Every number on the scale'), isTrue);
    expect(w.words('askodoxLiveAnswer'), startsWith('I watch this until you tell me'));
    expect(w.there('askodoxLiveWhat'), isTrue, reason: 'the question stays open');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    expect(w.watches('What goes on here'), isFalse);
    expect(w.watches('Tell when somebody comes'), isTrue);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveOrdersPrefs), contains('somebody comes'));
  });

  testWidgets('no = which one is wrong? touch it, its right name; it is known the next day', (tester) async {
    final w = _World(tester);
    w.repo.things = const [_knife];
    await w.open(_yes);
    await w.run(3);
    expect(w.marks, '1 scale, 2 cash box, 4 knife');
    await w.tap('askodoxLiveNamesNo');
    expect(w.words('askodoxLiveFix'), contains('Touch it on the picture'));
    final view = tester.getRect(find.byKey(const Key('askodoxLiveTouch')));
    await tester.tapAt(view.topLeft + Offset(view.width * 0.85, view.height * 0.85));
    await w.run(0.2);
    expect(w.words('askodoxLiveFixName'), contains('number 4'));
    w.repo.words.add({..._said, 'names': const [{'n': 4, 'te': 'మటన్ కత్తి', 'en': 'mutton knife', 'key': '', 'gone': false}]});
    await w.talk('అది మటన్ కత్తి');
    expect((w.repo.asked.single['asked'], w.repo.asked.single['about']), ('fix', 4));
    await w.tap('askodoxLiveFixed');
    expect(w.marks, contains('4 mutton knife'));
    expect(w.words('askodoxLiveWhat'), isNotEmpty);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveKnownPrefs), contains('మటన్ కత్తి'));
    // on a mark the finger works at any time, also "not needed"
    await tester.tapAt(view.topLeft + Offset(view.width * 0.85, view.height * 0.85));
    await w.run(0.2);
    await w.tap('askodoxLiveRemove');
    await w.tap('askodoxLiveFixed');
    expect(w.marks, '1 scale, 2 cash box');
  });

  testWidgets('all wrong = it looks again and numbers from 1; "2 is not a cash box" by mouth is the brain\'s', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesNo');
    await w.tap('askodoxLiveAllWrong');
    await w.run(3);
    expect(w.repo.looks, 2);
    expect(w.marks, '1 scale, 2 cash box');
    w.repo.words.add({..._said, 'names': const [{'n': 2, 'te': '', 'en': '', 'key': '', 'gone': true}]});
    await w.talk('రెండోది గల్లా పెట్టె కాదు');
    expect(w.marks, '1 scale');
    expect(w.there('askodoxLiveWhat'), isTrue, reason: 'the rest is right');
  });

  testWidgets('a bare yes by mouth needs no server; the next day it only asks "the same as last time?"', (tester) async {
    final w = _World(tester);
    await w.open({
      ..._yes,
      askodoxLiveKnownPrefs: '{"b1":{"scale":"కాటా","cashbox":"గల్లా పెట్టె"}}',
      askodoxLiveOrdersPrefs: '{"b1":{"kind":"happens","te":"ఎవరైనా వస్తే చెప్పు","en":"Tell when somebody comes","what":"TOLD WHEN x"}}',
    });
    await w.run(3);
    expect(w.words('askodoxLiveRecall'), 'Shall I do the same as last time? Tell when somebody comes');
    expect(w.there('askodoxLiveNames'), isFalse);
    await w.talk('అవును');
    expect(w.repo.asked, isEmpty);
    expect(w.watches('Tell when somebody comes'), isTrue);
    await w.tap('askodoxLiveEnd');
    expect(w.words('askodoxLiveWhat'), isNotEmpty);
    expect(w.there('askodoxLiveOrder-a'), isFalse);
  });

  testWidgets('what the buttons say, said by mouth, is the tap: "fix a name" and "something else" need no server', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    expect(w.there('askodoxLiveNamesEdit'), isFalse, reason: 'two answers that do the same are one');
    await w.talk('పేరు మారుస్తా');
    expect(w.words('askodoxLiveFix'), contains('Touch it on the picture'));
    expect(w.repo.asked, isEmpty);
  });

  testWidgets('the older list of things (before 2026-12-28) is not mistaken for names; an older no stays a no, an older yes is asked again', (tester) async {
    final w = _World(tester);
    await w.open(const {askodoxLiveOldAiPrefs: 'yes', askodoxLiveKnownPrefs: '{"b1":["scale"]}'});
    await w.run(3);
    expect(w.repo.looks, 0);
    expect(w.there('askodoxLiveOn'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('change an order: the next words are about it; no ends it', (tester) async {
    final w = _World(tester);
    w.repo.words.addAll([_order('ఒకటి', 'First'), _order('రెండు', 'Second')]);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('first');
    await w.tap('askodoxLiveOrderEdit-a');
    await w.talk('second');
    expect(w.watches('First'), isFalse);
    expect(w.watches('Second'), isTrue);
    await w.tap('askodoxLiveOrderNo-b');
    expect(w.words('askodoxLiveWhat'), isNotEmpty);
  });

  testWidgets('words for the chat go to the chat; no net keeps his words and sends them by itself', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    w.repo.refuseWords = const AskodoxPosException('network');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    expect(w.words('askodoxLiveUnsent'), contains('No internet'));
    w.repo
      ..refuseWords = null
      ..words.add({..._said, 'not_camera': true, 'say_en': 'Ask it in the chat.', 'say_te': 'చాట్‌లో అడగండి.'});
    await w.run(11);
    expect(w.repo.asked.length, 2);
    expect(w.there('askodoxLiveUnsent'), isFalse);
    await w.tap('askodoxLiveToChat');
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(ProviderScope.containerOf(tester.element(find.text('HOME'))).read(askodoxChatRequestProvider)?.prompt, 'ఎవరైనా వస్తే చెప్పు');
  });

  testWidgets('words cut off by the time limit are shown, never done by themselves', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే', complete: false);
    await w.run(15);
    expect(w.repo.asked, isEmpty);
    expect(w.words('askodoxLiveUnsent'), contains('cut off'));
    await w.tap('askodoxLiveSendAgain');
    expect(w.repo.asked.single['words'], 'ఎవరైనా వస్తే');
  });

  testWidgets('said on the page before: done as soon as it has looked', (tester) async {
    final w = _World(tester)..say = 'ఎవరైనా వస్తే చెప్పు';
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.open(_yes);
    await w.run(4);
    expect(w.repo.asked.single['words'], 'ఎవరైనా వస్తే చెప్పు');
    expect(w.watches('Tell when somebody comes'), isTrue);
    expect(w.spoken, isEmpty, reason: 'he said what he wants: no "right?" first');
  });

  testWidgets('typing: the camera stays open under the box', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('x', 'Typed'));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.tap('askodoxLiveType');
    await tester.enterText(find.byKey(const Key('askodoxLiveTypeBox')), 'tell me when the box opens');
    await w.run(1);
    expect(w.camera.open, 1);
    await tester.tap(find.byKey(const Key('askodoxLiveTypeSend')));
    await w.run(1);
    expect(w.repo.asked.single['words'], 'tell me when the box opens');
    expect(w.camera.open, 1);
    expect(w.camera.log.where((l) => l.startsWith('open')).length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a video beside it: silent, but the marks, the work and the counting go on; after it the story only on his tap', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    w.things = [for (var i = 0; i < 6; i++) AskodoxAiThing('person', 0.9, i * 0.15, 0.2, i * 0.15 + 0.12, 0.8)];
    await w.run(3);
    final before = w.spoken.length, looked = w.repo.watched.length;
    await w.tap('askodoxUnloadRecord');
    w.repo.seen.add(const {
      'read': true, 'now_te': 'x', 'now_en': 'x', 'events': [{'id': 'a', 'sure': true, 'at': 1, 'count': 1, 'te': 'కస్టమర్ వచ్చారు', 'en': 'A customer came'}], //
    });
    await w.run(26);
    expect(w.repo.watched.length, greaterThan(looked));
    expect(w.spoken.length, before);
    expect(w.words('askodoxLiveCount-a'), 'Seen: 1');
    expect(w.repo.alerts, [6]);
    await w.tap('askodoxUnloadRecord');
    await w.run(3);
    expect(w.camera.log.last, 'look');
    expect(w.watches('Tell when somebody comes'), isTrue, reason: 'the video changed nothing');
    expect(w.repo.clips, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a work out of the video\'s story is done by the camera right here', (tester) async {
    addTearDown(() => AskodoxUnloadLiveScreen.debugRecord = AskodoxUnloadLiveScreen.debugStills = null);
    AskodoxClipPictures.base = () async => throw const FileSystemException('no folder in a test');
    AskodoxUnloadLiveScreen.debugStills = [(0, <int>[1]), (4, <int>[2])];
    AskodoxUnloadLiveScreen.debugRecord = AskodoxClipRecord(
        clip: 'c.mp4', at: DateTime(2026, 12, 28), seconds: 6, movingSeconds: 6, peopleMost: 1, ai: true, ins: 0, outs: 0, lineFound: false, events: const []);
    final w = _World(tester);
    w.repo
      ..words.add(_order('కౌంటర్ దగ్గర వేచి ఉంటే చెప్పు', 'Tell when people wait'))
      ..clip = const {
        'read': true, 'place': {'te': 'షాప్', 'en': 'Shop'}, 'story': {'te': 'కోశారు', 'en': 'Meat was cut'}, 'moments': <Object?>[], 'kind': 'counter',
        'jobs': [{'key': 'counter_wait', 'te': 'కౌంటర్ దగ్గర వేచి ఉన్నారు', 'en': 'People waiting at the counter', 'runs': 'eyes'}], //
      };
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    expect(w.repo.clips, isEmpty, reason: 'nothing goes before his tap');
    await w.reach('askodoxClipLookAsk');
    await w.tap('askodoxClipLookAsk');
    expect(w.repo.clips, [2]);
    await w.reach('askodoxClipJob-counter_wait');
    await w.tap('askodoxClipJob-counter_wait');
    expect(w.repo.asked.single['words'], 'People waiting at the counter');
    expect(w.watches('Tell when people wait'), isTrue);
  });

  testWidgets('record pressed first: it watches by itself, and asks aloud when the video is over', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxUnloadRecord');
    await w.run(5);
    expect(w.watches('What goes on here'), isTrue);
    await w.tap('askodoxUnloadRecord');
    await w.run(2);
    expect(w.spoken.last, 'What shall I watch now?');
    expect(w.there('askodoxLiveWhat'), isTrue);
  });

  testWidgets('a call or another app: silent and closed; back = the same work goes on, and what was missed is said', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    await w.away(true);
    await w.run(3);
    final spoken = w.spoken.length;
    expect(w.camera.open, 0);
    await w.run(40);
    expect(w.spoken.length, spoken);
    await w.away(false);
    await w.run(4);
    expect(w.camera.open, 1);
    expect(w.watches('Tell when somebody comes'), isTrue);
    expect(w.words('askodoxLiveMissed'), contains('did not watch from'));
  });

  testWidgets('the camera stops giving pictures: opened again once, then said', (tester) async {
    final w = _World(tester);
    await w.open(_no);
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

  testWidgets('nobody for ten minutes and no work given = it rests; with work it goes on', (tester) async {
    final w = _World(tester);
    await w.open(_no);
    w.things = const [];
    w.now = w.now.add(const Duration(minutes: 11));
    w.camera.shoot();
    await w.run(2);
    expect(find.textContaining('Tap and I will look again'), findsOneWidget);
    expect(w.camera.frames, isNull);
    await tester.tap(find.byKey(const Key('askodoxLiveRest')));
    await w.run(2);
    expect(w.there('askodoxLiveRest'), isFalse);
    await w.tap('askodoxLiveOn');
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    w.now = w.now.add(const Duration(minutes: 11));
    w.camera.shoot();
    await w.run(3);
    expect(w.there('askodoxLiveRest'), isFalse);
  });

  testWidgets('very hot with work given: it rests and goes on by itself when it is cooler', (tester) async {
    final w = _World(tester);
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    w.health = {'deviceTotalMb': 6000, 'thermalStatus': 4, 'batteryPercent': 80};
    await w.run(32);
    expect(find.textContaining('I will look again by myself as soon as it is cooler'), findsOneWidget);
    w.health = {'deviceTotalMb': 6000, 'thermalStatus': 0, 'batteryPercent': 80};
    await w.run(34);
    expect(w.there('askodoxLiveRest'), isFalse);
    expect(w.watches('Tell when somebody comes'), isTrue);
    expect(w.there('askodoxLiveMissed'), isTrue);
  });

  testWidgets('the screen: light until five minutes after his last touch, one touch brings it back', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    expect(w.dim, isEmpty, reason: 'nothing darkens the moment the camera is on');
    await w.run(200);
    expect(w.dim, isEmpty);
    await w.run(110);
    expect(w.dim, [true]);
    await tester.tapAt(const Offset(200, 300));
    await w.run(1);
    expect(w.dim, [true, false]);
    w.router.go('/');
    await tester.pumpAndSettle();
    expect(w.lit, isFalse, reason: 'the phone may sleep again');
  });

  testWidgets('the mic refused: it looks all the same; one tap gives it later', (tester) async {
    final w = _World(tester);
    w.camera.refuseMic = true;
    await w.open(_no);
    await w.run(1);
    expect(w.camera.log, contains('open high silent'));
    expect(w.names(AskodoxLiveKind.person), ['Person']);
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

  testWidgets('on its side: hold it upright, nothing is sent; no net and the day\'s end are said', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    w.leans.add((9.7, 0.2, 0));
    await w.run(8);
    expect(w.there('askodoxLiveSideways'), isTrue);
    expect(w.repo.looks, 0);
    w.leans.add((0.2, 9.7, 0));
    w.repo.refuse = const AskodoxPosException('network');
    await w.run(3);
    expect(w.words('askodoxLiveQuiet-noNet'), contains('No internet'));
    w.repo.refuse = const AskodoxPosException('rejected', '', 'daily_cap');
    await w.run(14);
    expect(w.words('askodoxLiveQuiet-namesCap'), contains('today'));
    final n = w.repo.looks;
    await w.run(20);
    expect(w.repo.looks, n);
    w.repo.refuse = null;
  });

  testWidgets('a school or a staff phone: the phone\'s own boxes and the video, no question and no picture', (tester) async {
    final w = _World(tester);
    w.repo.refuse = const AskodoxPosException('permission', '', 'no_guess');
    await w.open(_yes);
    await w.run(4);
    expect(w.there('askodoxLiveQuiet-notHere'), isTrue);
    expect(w.there('askodoxLiveOn'), isFalse);
    expect(w.there('askodoxLiveHold'), isFalse);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    expect(w.there('askodoxUnloadRecord'), isTrue);
    await w.run(30);
    expect(w.repo.looks, 1);
  });

  testWidgets('faces that could not be blurred are never sent', (tester) async {
    final w = _World(tester)..blurs = false;
    await w.open(_yes);
    await w.run(20);
    expect(w.repo.looks, 0);
    expect(w.made, inInclusiveRange(2, 3), reason: 'tried again, each time later');
    expect(w.words('askodoxLiveQuiet-noBlur'), contains('could not be blurred'));
  });

  testWidgets('the AI gave no answer: nothing is claimed, tried a few times, then it waits for him', (tester) async {
    final w = _World(tester);
    w.repo.answer = const {'read': false, 'dark': false, 'say_te': '', 'say_en': '', 'places': <Object?>[], 'things': <Object?>[]};
    await w.open(_yes);
    await w.run(3);
    expect(w.there('askodoxLiveQuiet-noAnswer'), isTrue);
    await w.run(150);
    expect(w.spoken, isEmpty);
    expect(w.repo.looks, 5);
    w.repo.answer = null;
    await w.tap('askodoxLiveAgain');
    await w.run(2);
    expect(w.there('askodoxLiveNames'), isTrue);
  });

  testWidgets('dark: said at once; the light put on = it looks again', (tester) async {
    final w = _World(tester);
    w.camera.light = 20;
    w.repo.answer = const {'read': true, 'dark': true, 'say_te': 'చీకటిగా ఉంది. లైట్ వేయండి.', 'say_en': 'It is dark here. Put on a light.', 'places': <Object?>[], 'things': <Object?>[]};
    w.things = const [];
    await w.open(_yes);
    await w.run(3);
    expect(w.spoken, ['It is dark here. Put on a light.']);
    expect(w.words('askodoxLiveQuiet-dark'), 'It is dark here. Put on a light.');
    w.repo.answer = null;
    w.camera.light = 130;
    await w.run(9);
    expect(w.there('askodoxLiveNames'), isTrue);
  });

  testWidgets('turned to another side: no old mark lies on it, not even when that look fails; the question keeps its own picture', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.run(0.5, turning: 0.8);
    expect(w.there('askodoxLiveStill'), isTrue, reason: 'what he answers about');
    expect(w.marks, '1 scale, 2 cash box');
    await w.tap('askodoxLiveNamesYes');
    expect(w.there('askodoxLiveStill'), isFalse);
    expect(w.marks, '');
    w.repo.refuse = const AskodoxPosException('network');
    await w.run(8);
    expect(w.repo.looks, greaterThan(1));
    expect(w.marks, '');
    w.repo.refuse = null;
    await w.run(20);
    expect(w.marks, '1 scale, 2 cash box');
  });

  testWidgets('his yes can be taken back: a picture being made does not go, names and work go away', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.tap('askodoxLiveNoMore');
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'no');
    expect(w.names(AskodoxLiveKind.mark), isEmpty);
    await w.run(1, turning: 0.8);
    await w.run(20);
    expect((w.repo.looks, w.repo.watched.length), (1, 0));
    expect(w.names(AskodoxLiveKind.person), ['Person']);
    await w.tap('askodoxLiveOn');
    await w.run(3);
    expect(w.repo.looks, 2);
  });

  testWidgets('it never speaks into the open mic, over a payment or behind another app; the speaker button is remembered', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    w.repo.wait = Completer<void>();
    await w.run(2);
    AskodoxPageChatBar.listening.value = true;
    addTearDown(() => AskodoxPageChatBar.listening.value = false);
    w.repo.wait!.complete();
    w.repo.wait = null;
    await w.run(1);
    expect(w.there('askodoxLiveNames'), isTrue, reason: 'written');
    expect(w.spoken, isEmpty, reason: 'the mic would hear its question as his words');
    AskodoxPageChatBar.listening.value = false;
    await w.tap('askodoxLiveNamesYes');
    expect(w.spoken, isNotEmpty);
    w.native.clear();
    await w.away(true);
    expect(w.native, contains('stopSpeaking'));
    await w.away(false);
    final n = w.spoken.length;
    await w.tap('askodoxLiveVoice');
    await w.tap('askodoxUnloadRecord');
    await w.run(2);
    await w.tap('askodoxUnloadRecord');
    await w.run(3);
    expect(w.spoken.length, n);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveVoicePrefs), 'off');
  });

  testWidgets('one talk button: the app\'s bottom bar is away while the page is there, and back after it; leaving closes everything', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    expect(AskodoxEyeBarAway.now.value, {'/pos/:id/unload-live'});
    w.router.go('/');
    await tester.pumpAndSettle();
    expect(AskodoxEyeBarAway.now.value, isEmpty);
    expect(w.camera.open, 0);
    expect(w.turns.hasListener, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera eyes has the camera: a no is one no, his tap asks again; a yes is not asked twice', (tester) async {
    final eyes = AskodoxEyesSession.instance..set(running: true, ownCamera: true);
    addTearDown(eyes.reset);
    final w = _World(tester);
    await w.open(_no);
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
    await w.open(_no);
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
    await w.open(_no);
    await w.run(1);
    expect(find.textContaining('Another app may be using it'), findsOneWidget);
    w.camera.taken = false;
    await tester.tap(find.byKey(const Key('askodoxLiveOpenAgain')));
    await w.run(2);
    expect(w.names(AskodoxLiveKind.person), ['Person']);
  });

  testWidgets('stopped before there was a video: said, and the live picture comes back by itself', (tester) async {
    final w = _World(tester);
    await w.open(_no);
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
    await w.open(_no);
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
    await w.open(_no);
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

  testWidgets('a phone without the finder shows movement', (tester) async {
    final w = _World(tester)..finder = false;
    await w.open(_no);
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

  // Found by fresh readers on 2026-12-28, before the owner saw the page.

  /// The names confirmed and [orders] given.
  Future<_World> working(WidgetTester tester, List<AskodoxJson> orders, {Map<String, Object> prefs = _yes}) async {
    final w = _World(tester);
    w.repo.words.addAll(orders);
    await w.open(prefs);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    for (final o in orders) {
      await w.talk('${((o['orders'] as List).first as Map)['te']}');
    }
    return w;
  }

  final weights = _order('ప్రతి బరువు రాయి', 'Write every weight', kind: 'number', n: [1]);

  testWidgets('weights he asked to be written stay after Finish and after Back, each once', (tester) async {
    final w = await working(tester, [weights]);
    w.digits = '1.850';
    await w.run(6);
    w.digits = '0.000';
    await w.run(4);
    expect(w.kept, ['b1 1.850 kg +picture']);
    expect(w.there('askodoxLiveMoment-0'), isFalse, reason: 'the order itself lists it');
    w.digits = '2.400';
    await w.run(6);
    await w.tap('askodoxLiveEnd');
    expect(w.kept, ['b1 1.850 kg +picture', 'b1 2.400 kg +picture'], reason: 'also the one still on the scale');
    expect(w.there('askodoxLiveMoment-1'), isTrue);
    expect(find.textContaining('7:00 PM  2.400 kg', skipOffstage: false), findsOneWidget);
    await w.talk('ప్రతి బరువు రాయి');
    w.digits = '0.000';
    await w.run(4);
    w.digits = '0.750';
    await w.run(6);
    w.router.go('/');
    await tester.pumpAndSettle();
    expect(w.kept.last, startsWith('b1 0.750 kg'));
    expect(w.kept.length, 3);
  });

  testWidgets('new words about the same display: the list goes on, nothing is counted twice', (tester) async {
    final w = await working(tester, [weights, {...weights, 'mode': 'replace'}]);
    w.digits = '1.850';
    await w.run(6);
    await w.tap('askodoxLiveOrderEdit-b');
    await w.talk('బరువులన్నీ');
    expect(w.repo.asked.last['changing'], 'b');
    await w.run(4);
    expect(w.words('askodoxLiveSum-c'), '1 weighing · 1.850 kg in all');
    expect(w.kept, isEmpty);
  });

  testWidgets('changing one work never ends the others, whatever the brain calls it', (tester) async {
    final w = await working(tester, [_order('One', 'One'), _order('Two', 'Two')]);
    w.repo.words
      ..clear()
      ..add(_order('Three', 'Three', mode: 'replace'));
    await w.tap('askodoxLiveOrderEdit-b');
    await w.talk('three');
    expect([for (final n in ['One', 'Two', 'Three']) w.watches(n)], [true, false, true]);
  });

  testWidgets('Finish, No and "enough" are an end: nothing starts again by itself', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    await w.tap('askodoxLiveEnd');
    final looked = w.repo.watched.length, said = w.spoken.length;
    await w.run(60);
    expect((w.repo.watched.length, w.spoken.length), (looked, said));
    expect(w.there('askodoxLiveWhat'), isTrue);
    w.repo.words.insert(0, _order('మళ్ళీ', 'Again'));
    await w.talk('మళ్ళీ');
    expect(w.watches('Again'), isTrue);
    w.repo.words
      ..clear()
      ..add({..._said, 'stop': [for (final o in w.repo.asked.last['orders'] as List) (o as Map)['id'], 'b'], 'say_en': 'All right, no more.'});
    await w.talk('చాలు, ఇంక వద్దు');
    expect(w.spoken.last, 'All right, no more.');
    await w.run(60);
    expect(w.watches('What goes on here'), isFalse);
  });

  testWidgets('"another side": it waits until the phone was turned', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveAgain');
    expect(w.words('askodoxLiveTurn'), 'All right, turn the phone to that side.');
    await w.run(8);
    expect(w.repo.looks, 1, reason: 'the old side is not taken again');
    await w.run(1, turning: 0.6);
    await w.run(3);
    expect(w.repo.looks, 2);
    expect(w.there('askodoxLiveNames'), isTrue);
    // and if he never turns it, it looks as it is
    await w.tap('askodoxLiveAgain');
    await w.run(24);
    expect(w.repo.looks, 3);
  });

  testWidgets('one question at a time: how to hold the phone is said with the work, not beside "right?"', (tester) async {
    final w = _World(tester);
    w.repo
      ..places = [{..._scale, 'say_te': 'కొంచెం కుడికి', 'say_en': 'A little to the right.'}]
      ..words.add(weights);
    await w.open(_yes);
    await w.run(3);
    expect(find.text('A little to the right.', skipOffstage: false), findsNothing);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('బరువు');
    expect(find.text('A little to the right.', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a display nobody can read: said once, and it does not eat up the day', (tester) async {
    final w = await working(tester, [weights]);
    await w.run(300);
    expect(w.spoken.where((l) => l.startsWith('I cannot read the digits')).length, 1);
    expect(w.words('askodoxLiveUnread-a'), isNotEmpty);
    expect(w.repo.looks, lessThanOrEqualTo(4));
    expect(w.repo.reads, lessThanOrEqualTo(20));
    w.digits = '1.850';
    await w.run(20);
    expect(w.words('askodoxLiveValue-a'), '1.850', reason: 'the phone itself goes on trying');
  });

  testWidgets('only unsure things and nobody answers: asked once, then it goes on', (tester) async {
    final w = _World(tester);
    w.things = const [];
    w.repo.places = [{..._scale, 'sure': false}];
    await w.open(_yes);
    await w.run(3);
    await w.run(120);
    expect(w.repo.looks, 1);
    expect(w.spoken.where((l) => l.endsWith('Right?')).length, 1);
    expect(w.watches('What goes on here'), isTrue);
  });

  testWidgets('no net for minutes: it looks by itself when it is back, as the page says', (tester) async {
    final w = _World(tester);
    w.repo.refuse = const AskodoxPosException('network');
    await w.open(_yes);
    await w.run(240);
    expect(w.words('askodoxLiveQuiet-noNet'), startsWith('No internet'));
    w.repo.refuse = null;
    await w.run(35);
    expect(w.there('askodoxLiveNames'), isTrue);
  });

  testWidgets('the touch that wakes the dim screen opens nothing; a fix step left alone closes by itself', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    await w.run(305);
    expect(w.dim, [true]);
    final scale = tester.getRect(find.byKey(const Key('askodoxLiveTouch')));
    final at = Offset(scale.left + scale.width * 0.5, scale.top + scale.height * 0.45);
    await tester.tapAt(at);
    await w.run(1);
    expect(w.dim, [true, false]);
    expect(w.there('askodoxLiveFixName'), isFalse);
    await tester.tapAt(at);
    await w.run(1);
    expect(w.there('askodoxLiveFixName'), isTrue);
    await w.run(22);
    expect(w.there('askodoxLiveFixName'), isFalse);
    expect(w.watches('Tell when somebody comes'), isTrue);
  });

  testWidgets('it watches by itself: what it watches stands above the question, and its line goes', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(46);
    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key), skipOffstage: false)).dy;
    expect(top('askodoxLiveOrders'), lessThan(top('askodoxLiveWhat')));
    await w.run(22);
    expect(w.there('askodoxLiveAnswer'), isFalse);
    expect(w.there('askodoxLiveWhat'), isTrue);
  });

  testWidgets('a small phone: the answers keep the size of their letters, and it says that it listens', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    tester.view.physicalSize = const Size(360, 640);
    await w.run(3);
    for (final word in ['Yes', 'Fix a name']) {
      final at = find.text(word);
      // the test's letters are square, far wider than real ones: there they were a third of their size before
      expect(tester.getRect(at).height / tester.getSize(at).height, greaterThan(0.8), reason: word);
    }
    expect(w.words('askodoxLiveHold'), contains('hold the mic'));
    tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onListening!(true);
    await w.run(0.3);
    expect(w.words('askodoxLiveHold'), startsWith('I am listening'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('only what happened today stands here', (tester) async {
    await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')], prefs: {
      ..._yes,
      askodoxLiveMomentsPrefs: '{"b1":[{"at":"2026-12-27T07:05:00","te":"ఈరోజు","en":"Today it was"},{"at":"2026-12-23T07:05:00","te":"పాతది","en":"Four days ago"}]}',
    });
    expect(find.textContaining('7:05 AM  Today it was', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('Four days ago', skipOffstage: false), findsNothing);
  });

  testWidgets('names he gave before: it still tells first what it sees', (tester) async {
    final w = _World(tester);
    await w.open({..._yes, askodoxLiveKnownPrefs: '{"b1":{"scale":"కాటా","cashbox":"గల్లా పెట్టె"}}'});
    await w.run(3);
    expect(w.spoken.single, endsWith('Right?'));
    expect(w.there('askodoxLiveNames'), isTrue);
  });

  testWidgets('his no while a picture is being blurred, or while his words are on their way: nothing goes, nothing starts', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    await w.run(10);
    w.blurring = Completer<void>();
    w.camera.walker = 1;
    await w.run(12);
    final sent = w.repo.watched.length;
    await w.reach('askodoxLiveNoMore');
    await w.tap('askodoxLiveNoMore');
    w.blurring!.complete();
    await w.run(5);
    expect(w.repo.watched.length, sent);
    expect(w.there('askodoxLiveOn'), isTrue);
    expect(w.there('askodoxLiveOrders'), isFalse);
  });

  testWidgets('a shop whose pictures may not go: his words are not sent again and again', (tester) async {
    final w = _World(tester);
    w.say = 'write the weights';
    w.repo.refuse = w.repo.refuseWords = const AskodoxPosException('permission', '', 'no_guess');
    await w.open(_yes);
    await w.run(60);
    expect(w.repo.asked.length, lessThanOrEqualTo(1));
    expect(w.there('askodoxLiveUnsent'), isFalse);
    expect(w.words('askodoxLiveQuiet-notHere'), isNotEmpty);
  });

  testWidgets('words that failed on the net go together with the newer ones, never after them', (tester) async {
    final w = await working(tester, [_order('ఒకటి', 'First')]);
    w.repo
      ..waitWords = Completer<void>()
      ..refuseWords = const AskodoxPosException('network');
    await w.talk('count the birds'); // a slow net: no answer yet
    await w.talk('no, only the weights');
    w.repo.waitWords!.complete();
    await tester.pump();
    w.repo
      ..waitWords = null
      ..refuseWords = null;
    await w.run(25);
    expect(w.repo.asked.last['words'], 'count the birds. no, only the weights');
    expect(w.repo.asked.length, lessThanOrEqualTo(4));
    expect(w.there('askodoxLiveUnsent'), isFalse);
  });

  testWidgets('a fourth work waits; none of his three is ended for him', (tester) async {
    final w = await working(tester, [for (final n in ['One', 'Two', 'Three', 'Four']) _order(n, n)]);
    expect([for (final n in ['One', 'Two', 'Three', 'Four']) w.watches(n)], [true, true, true, false]);
    expect(w.words('askodoxLiveQueued'), allOf(contains('Four'), contains('End this')));
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxLiveOrderNo-b')), matching: find.text('End this')), findsOneWidget);
    expect(w.spoken.last, w.words('askodoxLiveQueued'));
    await w.tap('askodoxLiveOrderNo-b');
    expect([for (final n in ['One', 'Two', 'Three', 'Four']) w.watches(n)], [true, false, true, true]);
    expect(w.there('askodoxLiveQueued'), isFalse);
  });

  testWidgets('today\'s looks used up: the phone goes on reading after a nudge, the other work goes on, and tomorrow it looks again', (tester) async {
    final w = await working(tester, [weights, _order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    w.repo.refuse = const AskodoxPosException('failed', '', 'daily_cap');
    await w.run(8);
    await w.run(1, turning: 0.4);
    await w.run(8);
    final looks = w.repo.looks, watched = w.repo.watched.length;
    w.digits = '2.500';
    w.camera.walker = 1;
    await w.run(30);
    expect(w.words('askodoxLiveValue-a'), '2.500');
    expect(w.repo.looks, looks);
    expect(w.repo.watched.length, greaterThan(watched), reason: 'that has a share of its own');
    w.repo.refuse = null;
    w.now = w.now.add(const Duration(hours: 14));
    await w.run(10);
    expect(w.repo.looks, greaterThan(looks));
    expect(w.there('askodoxLiveQuiet-namesCap'), isFalse);
  });

  testWidgets('the camera fails for a moment twice a day: healed each time; for good with work given: tried again by itself', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    for (var i = 0; i < 2; i++) {
      w.camera.dead = true;
      await w.run(5);
      w.camera.dead = false;
      await w.run(70);
      expect(w.there('askodoxLiveRest'), isFalse, reason: 'time ${i + 1}');
    }
    w.camera.dead = true;
    await w.run(14);
    expect(find.textContaining('I will open it again by myself'), findsOneWidget);
    expect(w.lit, isTrue);
    w.camera.dead = false;
    await w.run(34);
    expect(w.there('askodoxLiveRest'), isFalse);
    expect(w.watches('Tell when somebody comes'), isTrue);
  });

  testWidgets('a video started while it rests is watched too', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    w.health = {'deviceTotalMb': 6000, 'thermalStatus': 4, 'batteryPercent': 80};
    await w.run(32);
    expect(w.there('askodoxLiveRest'), isTrue);
    w.health = {'deviceTotalMb': 6000, 'thermalStatus': 0, 'batteryPercent': 80};
    final watched = w.repo.watched.length;
    await w.tap('askodoxUnloadRecord');
    w.camera.walker = 1;
    await w.run(20);
    expect(w.repo.watched.length, greaterThan(watched));
    expect(w.boxes, isNotEmpty);
    await w.tap('askodoxUnloadRecord');
  });

  testWidgets('another page comes over the open typing box: the camera is given back', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.tap('askodoxLiveType');
    await w.run(2);
    expect(w.camera.open, 1);
    unawaited(w.router.push('/other'));
    await w.run(3);
    expect(w.camera.open, 0);
    w.router.pop();
    await w.run(1);
    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await w.run(3);
    expect(w.camera.open, 1);
    expect(tester.takeException(), isNull);
  });

  // Found by the second round of fresh readers, the same night.

  testWidgets('"all wrong" while his words are being worked out: the page is free again', (tester) async {
    final w = _World(tester);
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesNo');
    w.repo.waitWords = Completer<void>();
    await w.talk('number 2 is the money box');
    expect(w.there('askodoxLiveThinking'), isTrue);
    await w.tap('askodoxLiveAllWrong');
    w.repo.waitWords!.complete();
    w.repo.waitWords = null;
    await w.run(3);
    expect(w.there('askodoxLiveThinking'), isFalse);
    await w.tap('askodoxLiveNamesYes');
    w.repo.words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'));
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    expect(w.watches('Tell when somebody comes'), isTrue);
  });

  testWidgets('a call in the middle of a weighing: one weighing, with the weight that stood at the end', (tester) async {
    final w = await working(tester, [weights]);
    w.digits = '1.200';
    await w.run(6);
    await w.away(true);
    expect(w.kept, ['b1 1.200 kg +picture'], reason: 'the phone may close the app now');
    await w.away(false);
    w.digits = '2.000';
    await w.run(8);
    expect(w.words('askodoxLiveSum-a'), '1 weighing · 2.000 kg in all');
    expect(w.there('askodoxLiveMoment-0'), isFalse, reason: 'the order itself lists it');
    await w.tap('askodoxLiveEnd');
    expect(w.kept, ['b1 2.000 kg +picture']);
    expect(find.textContaining('2.000 kg', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('1.200 kg', skipOffstage: false), findsNothing);
  });

  testWidgets('used up for today: said until midnight, whatever another look brings; never "I am looking"', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    w.repo.refuseWatch = const AskodoxPosException('failed', '', 'daily_cap');
    w.camera.walker = 1;
    await w.run(15);
    expect(w.there('askodoxLiveQuiet-dayCap'), isTrue);
    final looks = w.repo.looks;
    await w.run(1, turning: 0.4);
    await w.run(8);
    expect(w.repo.looks, greaterThan(looks));
    expect(w.there('askodoxLiveQuiet-dayCap'), isTrue, reason: 'the names came, but nothing is watched');
    w.repo
      ..refuseWatch = null
      ..refuse = const AskodoxPosException('failed', '', 'daily_cap');
    w.now = w.now.add(const Duration(hours: 14));
    await w.run(10);
    expect(w.there('askodoxLiveQuiet-dayCap'), isFalse);
    expect(w.there('askodoxLiveQuiet-namesCap'), isTrue);
    await w.reach('askodoxLiveNoMore');
    await w.tap('askodoxLiveNoMore');
    await w.tap('askodoxLiveOn');
    await w.run(3);
    expect(w.there('askodoxLiveLooking'), isFalse);
    expect(w.there('askodoxLiveQuiet-namesCap'), isTrue);
    expect(w.there('askodoxLiveWhat'), isTrue, reason: 'he can still say what to watch');
  });

  testWidgets('Change on a work, then only a question or nothing: his next wish is a new work', (tester) async {
    final w = await working(tester, [weights]);
    w.repo.words
      ..clear()
      ..addAll([{..._said, 'say_en': 'Two so far.'}, _order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    await w.tap('askodoxLiveOrderEdit-a');
    await w.talk('how many so far?');
    expect(w.repo.asked.last['changing'], 'a');
    await w.talk('also when somebody comes');
    expect(w.repo.asked.last.containsKey('changing'), isFalse);
    expect([w.watches('Write every weight'), w.watches('Tell when somebody comes')], [true, true]);
    await w.tap('askodoxLiveOrderEdit-a');
    await w.run(22);
    await w.talk('and one more');
    expect(w.repo.asked.last.containsKey('changing'), isFalse, reason: 'he left it as it is');
  });

  testWidgets('a fourth and a fifth work wait, both named; a place that becomes free by itself is used', (tester) async {
    final w = await working(tester, [weights, _order('Two', 'Two'), _order('Three', 'Three'), _order('Four', 'Four'), _order('Five', 'Five')]);
    expect(w.words('askodoxLiveQueued'), allOf(contains('Four'), contains('Five')));
    expect(w.spoken.last, w.words('askodoxLiveQueued'));
    final scale = tester.getRect(find.byKey(const Key('askodoxLiveTouch')));
    await tester.tapAt(Offset(scale.left + scale.width * 0.5, scale.top + scale.height * 0.45));
    await w.run(0.5);
    await w.tap('askodoxLiveRemove'); // there is no scale here
    await w.tap('askodoxLiveFixed');
    expect([for (final n in ['Write every weight', 'Two', 'Three', 'Four', 'Five']) w.watches(n)], [false, true, true, true, false]);
    expect(w.words('askodoxLiveQueued'), allOf(isNot(contains('Four')), contains('Five')));
  });

  testWidgets('Finish also ends what he said before and what waits for the net', (tester) async {
    final w = await working(tester, [_order('One', 'One')]);
    w.repo.waitWords = Completer<void>();
    await w.talk('count the bags');
    await w.talk('write the weights');
    await w.tap('askodoxLiveEnd');
    w.repo.waitWords!.complete();
    w.repo
      ..waitWords = null
      ..words.add(_order('Two', 'Two'));
    final asked = w.repo.asked.length;
    await w.run(30);
    expect(w.repo.asked.length, asked);
    expect(w.watches('Two'), isFalse);
    w.repo.refuseWords = const AskodoxPosException('network');
    await w.talk('count the bags');
    expect(w.there('askodoxLiveUnsent'), isTrue);
  });

  testWidgets('a meter whose digits cannot be read any more: no old number stands there as the present one', (tester) async {
    final w = _World(tester);
    w.repo
      ..places = [const {'key': 'meter', 'te': 'మీటర్', 'en': 'meter', 'state': 'clear', 'box': [0.3, 0.3, 0.7, 0.6], 'sure': true, 'display': [0.4, 0.5, 0.55, 0.55]}]
      ..shown = '36.5'
      ..words.add(_order('మీటర్ చదువు', 'Read the meter', kind: 'number', n: [1]));
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('మీటర్ చదువు');
    await w.run(8);
    expect(w.words('askodoxLiveValue-a'), '36.5');
    w.repo.refuseRead = const AskodoxPosException('network');
    await w.run(4);
    expect(w.there('askodoxLiveValue-a'), isFalse);
    w.repo.refuseRead = null;
    await w.run(20);
    expect(w.words('askodoxLiveValue-a'), '36.5', reason: 'the net is back');
    w.repo.refuseRead = const AskodoxPosException('failed', '', 'daily_cap');
    await w.run(4);
    final reads = w.repo.reads, said = w.spoken.length;
    await w.run(30);
    expect(w.there('askodoxLiveValue-a'), isFalse);
    expect(w.words('askodoxLiveNoReads-a'), contains('again tomorrow'));
    expect((w.repo.reads, w.spoken.length), (reads, said), reason: 'not "come closer": that would not help');
  });

  testWidgets('no pictures for long: the whole gap is told; Finish meanwhile lets the phone sleep', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    w.camera.dead = true;
    await w.run(600);
    w.camera.dead = false;
    await w.run(35);
    expect(w.words('askodoxLiveMissed'), 'I did not watch from 7:00 to 7:10.');
    w.camera.dead = true;
    await w.run(80);
    expect(w.there('askodoxLiveRest'), isTrue);
    expect(w.lit, isTrue);
    await tester.tapAt(const Offset(200, 300)); // ten minutes untouched: the first touch brings the light
    await w.run(0.3);
    await w.tap('askodoxLiveEnd');
    await w.run(6);
    expect(w.lit, isFalse);
  });

  testWidgets('the camera is opened again by itself, but never in the middle of his words', (tester) async {
    final w = await working(tester, [_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    w.camera.dead = true;
    await w.run(14);
    expect(w.there('askodoxLiveRest'), isTrue);
    tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onListening!(true);
    final opened = w.camera.log.where((l) => l.startsWith('open')).length;
    await w.run(40);
    expect(w.camera.log.where((l) => l.startsWith('open')).length, opened);
    tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onListening!(false);
    w.camera.dead = false;
    await w.run(35);
    expect(w.there('askodoxLiveRest'), isFalse);
  });

  testWidgets('the mic can be given later, not in the middle of a video (it would be lost)', (tester) async {
    final w = _World(tester)..camera.refuseMic = true;
    await w.open(_yes);
    await w.run(3);
    expect(w.there('askodoxLiveMic'), isTrue);
    await w.tap('askodoxUnloadRecord');
    await w.run(1);
    expect(w.there('askodoxLiveMic'), isFalse);
    await w.tap('askodoxUnloadRecord');
  });

  testWidgets('an old phone page left while its camera opens: nothing stays on', (tester) async {
    final camera = _Camera()..slow = Completer<void>();
    CameraPlatform.instance = camera;
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async => call.method == 'deviceHealth' ? {'deviceTotalMb': 6000} : true);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: AskodoxEyesHelperPhone(onStop: () {}))));
    await tester.pumpWidget(const SizedBox()); // he went back
    camera.slow!.complete();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(camera.open, 0);
    expect(camera.log, contains('close'));
  });

  testWidgets('the video was an unloading: behind the trip pad nothing is looked at or said', (tester) async {
    addTearDown(() => AskodoxUnloadLiveScreen.debugRecord = AskodoxUnloadLiveScreen.debugStills = null);
    AskodoxClipPictures.base = () async => throw const FileSystemException('no folder in a test');
    AskodoxUnloadLiveScreen.debugStills = [(0, <int>[1])];
    AskodoxUnloadLiveScreen.debugRecord = AskodoxClipRecord(
        clip: 'c.mp4', at: DateTime(2026, 12, 28), seconds: 6, movingSeconds: 6, peopleMost: 1, ai: true, ins: 0, outs: 0, lineFound: false, events: const []);
    final w = _World(tester);
    w.repo
      ..words.add(_order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes'))
      ..clip = const {'read': true, 'place': {'te': 'x', 'en': 'Shop'}, 'story': {'te': 'దింపారు', 'en': 'Goods were unloaded'}, 'moments': <Object?>[], 'jobs': <Object?>[], 'kind': 'unload'};
    await w.open(_yes);
    await w.run(3);
    await w.tap('askodoxLiveNamesYes');
    await w.talk('ఎవరైనా వస్తే చెప్పు');
    await w.reach('askodoxClipLookAsk');
    await w.tap('askodoxClipLookAsk');
    await w.reach('askodoxClipKindYes');
    expect(find.text('Yes, open the trip count'), findsOneWidget);
    await w.tap('askodoxClipKindYes');
    expect(w.there('askodoxUnloadTotal'), isTrue);
    final watched = w.repo.watched.length, looks = w.repo.looks, said = w.spoken.length;
    w.camera.walker = 1;
    await w.run(60);
    expect((w.repo.watched.length, w.repo.looks, w.spoken.length), (watched, looks, said));
    // minutes pass between two loads: the pad stays lit, and his first number counts
    await w.run(300);
    expect((w.lit, w.dimmed), (true, false));
    expect(tester.widgetList<AbsorbPointer>(find.ancestor(of: find.byKey(const Key('askodoxUnloadTotal'), skipOffstage: false), matching: find.byType(AbsorbPointer))).any((a) => a.absorbing), isFalse);
  });

  // Found by a second fresh reader on 2026-12-28, after the owner's phone test (one_screen.md 9.3).

  const rupees = {'f': 'x*240', 'show': '₹{v}', 'te': '{v} రూపాయలు', 'en': '{v} rupees', 'adds': true};

  testWidgets('"now: a customer stands there" goes when nobody is there, and when nothing is watched any more', (tester) async {
    final w = await working(tester, [weights, _order('ఎవరైనా వస్తే చెప్పు', 'Tell when somebody comes')]);
    for (var i = 0; i < 60 && !w.there('askodoxLiveNow'); i++) {
      await w.run(1);
    }
    expect(w.words('askodoxLiveNow'), contains('One person is here'));
    w.repo.seen.add(const {'read': true, 'now_te': '', 'now_en': '', 'events': <Object?>[]});
    final looks = w.repo.watched.length;
    w.camera.walker = 1;
    for (var i = 0; i < 90 && w.repo.watched.length == looks; i++) {
      await w.run(1);
    }
    expect(w.there('askodoxLiveNow'), isFalse);
    w.camera.walker = 0;
    for (var i = 0; i < 90 && !w.there('askodoxLiveNow'); i++) {
      await w.run(1);
    }
    await w.tap('askodoxLiveOrderNo-b');
    expect((w.there('askodoxLiveNow'), w.watches('Write every weight')), (false, true));
  });

  testWidgets('a price for what it counts already: the count goes on', (tester) async {
    final w = await working(tester, [_order('టీ లెక్క', 'Count the teas')]);
    w.repo.seen.add(const {'read': true, 'now_te': '', 'now_en': '', 'events': [{'id': 'a', 'sure': true, 'at': 1, 'count': 2, 'te': 'రెండు టీలు', 'en': 'Two teas'}]});
    for (var i = 0; i < 60 && !w.there('askodoxLiveCount-a'); i++) {
      await w.run(1);
    }
    w.repo.words = [
      {..._said, 'stop': const ['a'], 'orders': [{'kind': 'happens', 'te': 'టీ లెక్క', 'en': 'Count the teas', 'what': 'a tea is given', 'n': const <int>[], 'was': 'a', 'calc': const {'f': 'n*10', 'show': '₹{v}', 'en': '{v} rupees'}}]}
    ];
    await w.talk('ఒక్కో టీ 10, మొత్తం ఎంత');
    expect(w.words('askodoxLiveCount-b'), 'Seen: 2 · ₹20');
  });

  testWidgets('a change that names no number on the picture: the weight on the scale is not written twice', (tester) async {
    final w = await working(tester, [weights]);
    w.digits = '1.850';
    await w.run(6);
    w.repo.words = [
      {..._said, 'stop': const ['a'], 'orders': [{'kind': 'number', 'te': 'బరువు', 'en': 'Weights', 'what': 'the weight', 'n': const <int>[], 'was': 'a', 'calc': rupees}]}
    ];
    await w.talk('రేటు 240');
    await w.run(6);
    expect(w.words('askodoxLiveSum-b'), '1 weighing · 1.850 kg in all · ₹444');
    expect(w.kept, isEmpty);
  });

  testWidgets('the picture that goes with his words is of the moment he let the button go; words sent again keep it', (tester) async {
    final w = await working(tester, [weights]);
    final mic = tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic));
    mic.onListening!(true);
    await w.run(1);
    final made = w.made, looks = w.repo.looks;
    mic.onLetGo!();
    await w.run(0.4);
    expect(w.made, made + 1);
    await w.run(6); // his words are being written down
    mic.onListening!(false);
    w.repo.refuseWords = const AskodoxPosException('network');
    mic.onWords('ఇది ఏంటి', true);
    await w.run(0.5);
    expect((w.repo.asked.last['data'] is String, w.made), (true, made + 1));
    expect(w.there('askodoxLiveUnsent'), isTrue);
    w.repo.refuseWords = null;
    await w.run(12);
    expect((w.repo.asked.last['words'], w.repo.asked.last['data'] is String), ('ఇది ఏంటి', true));
    expect(w.made - w.repo.looks, made + 1 - looks, reason: 'no new picture for the words (a look for the names makes its own)');
  });

  testWidgets('a total he asked for is said: also untouched for long, after a payment, and once more when he asks once more', (tester) async {
    final w = await working(tester, [_worked(rupees, say: 'Fine.')]);
    await w.run(180); // his hands are in the work
    w.digits = '1.850';
    await w.run(8);
    expect(w.spoken.last, '1 kilo 850 grams, 444 rupees');
    w.repo.words = [{..._worked(rupees, say: 'Fine.'), 'stop': const ['a']}];
    await w.talk('ఎంత, మళ్ళీ చెప్పు');
    expect([for (final s in w.spoken) if (s == '1 kilo 850 grams, 444 rupees') s].length, 2);
    // a plain list stays quiet when nobody is there
    w.repo.words = [{...weights, 'mode': 'replace'}];
    await w.talk('బరువులు రాయి చాలు');
    w.digits = '0.000';
    await w.run(180);
    final said = w.spoken.length;
    w.digits = '0.750';
    await w.run(8);
    expect(w.spoken.length, said);
  });

  testWidgets('two questions one after the other: each answer under its own, and a third is not lost', (tester) async {
    final w = await working(tester, [weights]);
    final wait = w.repo.waitWords = Completer<void>();
    w.repo.words = [for (final a in ['First answer', 'Both answers']) {..._said, 'say_te': a, 'say_en': a}];
    await w.talk('నా బాకీ ఎంత');
    await w.talk('ఈ మటన్ ఎంత');
    await w.talk('ఆ ట్రే ఏంటి');
    w.repo.waitWords = Completer<void>();
    wait.complete();
    await w.run(0.5);
    expect((w.words('askodoxLiveHeard'), w.words('askodoxLiveAnswer')), ('You said: నా బాకీ ఎంత', 'First answer'));
    w.repo.waitWords!.complete();
    w.repo.waitWords = null;
    await w.run(1);
    expect(w.repo.asked.last['words'], 'ఈ మటన్ ఎంత. ఆ ట్రే ఏంటి');
    expect((w.words('askodoxLiveHeard'), w.words('askodoxLiveAnswer')), ('You said: ఈ మటన్ ఎంత. ఆ ట్రే ఏంటి', 'Both answers'));
  });

  testWidgets('the one brain answers with a page: the answer stays here, the page is one button; no answer is said as it is', (tester) async {
    final w = await working(tester, [weights]);
    w.repo.words = [{..._said, 'not_camera': true}];
    w.told = const AskodoxPageAnswer('I made a reminder for 6 tomorrow. Right?', chips: ['Yes', 'No'], action: AskodoxAppAction(key: 'my_skills', route: '/other', label: 'Open'));
    await w.talk('రేపు 6కి గుర్తు చెయ్యి');
    expect((w.words('askodoxLiveAnswer'), w.there('askodoxLiveToChat'), w.there('askodoxLiveChip-1')), ('I made a reminder for 6 tomorrow. Right?', false, true));
    await w.tap('askodoxLiveOpens');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('OTHER'), findsOneWidget);
    w.router.pop();
    await w.run(1);
    w
      ..told = null
      ..noAnswer = true;
    await w.talk('ఈ రోజు అమ్మకం ఎంత');
    expect(w.words('askodoxLiveAnswer'), contains('No answer came'));
    expect(w.spoken.last, contains('No answer came'));
  });

  testWidgets('a long answer stays until it has been said and read, in sight above the works', (tester) async {
    final w = await working(tester, [weights]);
    final long = 'This is what I know about it. ' * 9;
    w.repo.words = [{..._said, 'say_te': long, 'say_en': long}];
    await w.talk('దీని గురించి చెప్పు');
    await w.run(25);
    expect(w.there('askodoxLiveAnswer'), isTrue);
    await w.run(20);
    expect(w.there('askodoxLiveAnswer'), isFalse);
  });

  testWidgets('neither yes nor no: it looks once more soon, with the same picture from before; what was seen before a turn is no "before"', (tester) async {
    final w = await working(tester, [_order('మాంసం పెడితే చెప్పు', 'Tell when meat is put')]);
    for (var i = 0; i < 60 && w.repo.watched.isEmpty; i++) {
      await w.run(1);
    }
    await w.run(2);
    w.repo.seen.addAll([for (var i = 0; i < 9; i++) const {'read': true, 'settled': false, 'now_te': '', 'now_en': '', 'events': <Object?>[]}]);
    final looks = w.repo.watched.length;
    w.camera.walker = 1;
    for (var i = 0; i < 90 && w.repo.watched.length == looks; i++) {
      await w.run(1);
    }
    double oldest(Map<String, Object?> look) => ((look['ago'] as List).first as num).toDouble();
    final first = oldest(w.repo.watched.last);
    await w.run(20);
    expect(w.repo.watched.length, looks + 3, reason: 'twice more, not for ever');
    expect(oldest(w.repo.watched[looks + 1]), greaterThan(first));
    await w.run(2, turning: 0.6);
    final at = w.now, seen = w.repo.watched.length;
    for (var i = 0; i < 90 && w.repo.watched.length == seen; i++) {
      await w.run(1);
    }
    expect(oldest(w.repo.watched.last), lessThanOrEqualTo(w.now.difference(at).inMilliseconds / 1000 + 0.2));
  });

  testWidgets('"the same as last time?" says the price it would take', (tester) async {
    final w = _World(tester);
    await w.open({
      ..._yes,
      askodoxLiveKnownPrefs: '{"b1":{"scale":"కాటా","cashbox":"గల్లా పెట్టె"}}',
      askodoxLiveOrdersPrefs: '{"b1":{"kind":"number","te":"బరువు లెక్క","en":"Weight worked out","what":"w","calc":{"f":"x*240","show":"₹{v}","te":"{v} రూపాయలు","en":"{v} rupees","adds":true}}}',
    });
    await w.run(3);
    expect(w.words('askodoxLiveRecall'), 'Shall I do the same as last time? Weight worked out (weight × 240)');
    expect(w.spoken.last, endsWith('Weight worked out, weight times 240'));
  });
}
