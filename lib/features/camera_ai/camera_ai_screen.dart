import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart' show CameraPreview;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/push_registration.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../camera_eyes/screen_rest.dart';
import '../camera_eyes/eyes_dual.dart' show askodoxEyesHeat, askodoxEyesLowBattery;
import '../camera_eyes/eyes_source.dart';
import '../pos/data/pos_repository.dart';
import 'ai_detect.dart';
import 'ai_frames.dart';
import 'ai_jobs.dart';
import 'ai_ride.dart';
import 'ai_runner.dart';
import 'ai_vision.dart';
import 'ai_voice.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/big_tile.dart';
import '../../shared/widgets/teach_card.dart';

const _device = MethodChannel('com.askodox.app/device');

/// The jobs a page offers: the Me side (anyone: farm, road, home, exercise) or a shop (all, with the night guard).
List<AskodoxAiJob> askodoxCameraAiJobs({required bool shop}) => [
      AskodoxAiJob.gate,
      AskodoxAiJob.produce,
      AskodoxAiJob.vehicle,
      AskodoxAiJob.home,
      AskodoxAiJob.birth,
      if (shop) AskodoxAiJob.night,
      AskodoxAiJob.exercise,
    ];

/// Name and one line per job (te / en).
(String, String) askodoxCameraAiJobName(AskodoxAiJob job, bool te) => switch (job) {
      AskodoxAiJob.gate => te
          ? ('గేటు దగ్గర లెక్క', 'పశువులు, గొర్రెలు, కోళ్ళు, మనుషులు, బండ్లు: ఎన్ని వెళ్ళాయి, ఎన్ని వచ్చాయి')
          : (askodoxWordsFor('Count at the gate'), askodoxWordsFor('Cattle, sheep, birds, people, vehicles: how many went out, how many came back')),
      AskodoxAiJob.produce => te
          ? ('పండినవి / పచ్చివి లెక్క', 'టమోటా, మామిడి, అరటి, మిర్చి, నిమ్మ: రంగు చూసి గ్రేడ్ వారీగా సుమారు లెక్క')
          : (askodoxWordsFor('Ripe / raw count'), askodoxWordsFor('Tomato, mango, banana, chilli, lemon: a rough count per grade by colour')),
      AskodoxAiJob.vehicle => te
          ? ('బండి నడిపేటప్పుడు', 'స్పీడ్ ఎక్కువైతే, ముందు బండి దగ్గరైతే, రెడ్ సిగ్నల్, నిద్ర వస్తే చెబుతుంది')
          : (askodoxWordsFor('While driving'), askodoxWordsFor('Says when you go too fast, the vehicle ahead is close, a red signal, or you look sleepy')),
      AskodoxAiJob.home => te
          ? ('ఇంట్లో పాప / పెద్దవాళ్ళు', 'పాప ఏడుపు, పడిపోవడం, అరుపు, పొగ అలారం: మీ వేరే ఫోన్‌కి చెబుతుంది')
          : (askodoxWordsFor('Baby / elder at home'), askodoxWordsFor('Baby crying, a fall, a scream, a smoke alarm: tells your other phone')),
      AskodoxAiJob.birth => te
          ? ('పశువు ఈనే సమయం', 'షెడ్‌లో పశువు అశాంతిగా ఉంటే, పడుకుని లేవకపోతే చెబుతుంది')
          : (askodoxWordsFor('Animal close to giving birth'), askodoxWordsFor('Says when an animal in the shed is very restless or lies flat')),
      AskodoxAiJob.night => te
          ? ('రాత్రి కాపలా', 'కెమెరా కళ్ళలో: పిల్లి / కుక్క వస్తే అలారం మోగదు, మనిషి వస్తే మోగుతుంది')
          : (askodoxWordsFor('Night guard'), askodoxWordsFor('In camera eyes: a cat or dog no longer rings the alarm, a person still does')),
      AskodoxAiJob.exercise => te
          ? ('వ్యాయామం లెక్క', 'స్కిప్పింగ్, గుంజీలు, జంపింగ్ జాక్స్: ఎన్నిసార్లు చేశారో లెక్కిస్తుంది')
          : (askodoxWordsFor('Exercise count'), askodoxWordsFor('Skipping, squats, jumping jacks: counts how many you did')),
    };

/// Two or three words for the job's picture tile (te / en); the long line stands on the job's own page.
(String, String) askodoxCameraAiTile(AskodoxAiJob job) => switch (job) {
      AskodoxAiJob.gate => ('గేటు లెక్క', 'Gate count'),
      AskodoxAiJob.produce => ('పండ్లు, కాయలు', 'Fruit, vegetables'),
      AskodoxAiJob.vehicle => ('బండి నడుపుతున్నా', 'I am driving'),
      AskodoxAiJob.home => ('పాప, పెద్దవాళ్ళు', 'Baby, elders'),
      AskodoxAiJob.birth => ('పశువు ఈనడం', 'Animal birth'),
      AskodoxAiJob.night => ('రాత్రి కాపలా', 'Night guard'),
      AskodoxAiJob.exercise => ('వ్యాయామం', 'Exercise'),
    };

IconData _jobIcon(AskodoxAiJob job) => switch (job) {
      AskodoxAiJob.gate => Icons.format_list_numbered,
      AskodoxAiJob.produce => Icons.eco_rounded,
      AskodoxAiJob.vehicle => Icons.two_wheeler,
      AskodoxAiJob.home => Icons.home_outlined,
      AskodoxAiJob.birth => Icons.pets_outlined,
      AskodoxAiJob.night => Icons.nightlight_round,
      AskodoxAiJob.exercise => Icons.accessibility_new,
    };

/// What the riding watch looks at: both cameras, the road alone, or the rider's eyes alone.
enum AskodoxAiRide { both, road, eyes }

/// The jobs in the order the person's words point to (chat "?job=vehicle", or a word such as "బండి").
List<AskodoxAiJob> askodoxCameraAiOrder(List<AskodoxAiJob> jobs, String hint) {
  final h = hint.toLowerCase();
  int score(AskodoxAiJob j) {
    if (h.isEmpty) return 0;
    if (h == j.name) return 3;
    final words = switch (j) {
      AskodoxAiJob.gate => ['count', 'gate', 'cattle', 'buffalo', 'లెక్క', 'పశువ', 'గేదె', 'గొర్రె', 'కోళ్ళ'],
      AskodoxAiJob.produce => ['tomato', 'ripe', 'grade', 'sort', 'టమోటా', 'పండిన', 'మామిడి'],
      AskodoxAiJob.vehicle => ['speed', 'drive', 'signal', 'bike', 'car', 'స్పీడ్', 'బండి', 'సిగ్నల్', 'నిద్ర'],
      AskodoxAiJob.home => ['baby', 'fall', 'elder', 'cry', 'పాప', 'పడిపో', 'ఏడుపు'],
      AskodoxAiJob.birth => ['birth', 'calving', 'ఈనే', 'ఈత'],
      AskodoxAiJob.night => ['night', 'thief', 'రాత్రి', 'దొంగ'],
      AskodoxAiJob.exercise => ['exercise', 'skip', 'squat', 'వ్యాయామ', 'స్కిప్'],
    };
    return words.any(h.contains) ? 2 : 0;
  }

  final list = [...jobs];
  list.sort((a, b) => score(b).compareTo(score(a)));
  return list;
}

/// Gate / line count groups the page offers (keys of askodoxAiTargets).
(String, String) askodoxCameraAiTargetName(String key) => switch (key) {
      'cattle' => ('ఆవులు / గేదెలు', 'Cows / buffaloes'),
      'goats_sheep' => ('మేకలు / గొర్రెలు', 'Goats / sheep'),
      'horses' => ('గుర్రాలు', 'Horses'),
      'birds' => ('కోళ్ళు / పక్షులు', 'Hens / birds'),
      'dogs' => ('కుక్కలు', 'Dogs'),
      'people' => ('మనుషులు', 'People'),
      'vehicles' => ('బండ్లు', 'Vehicles'),
      'bottles' => ('సీసాలు', 'Bottles'),
      _ => (key, key),
    };

(String, String) askodoxCameraAiCropName(String key) => switch (key) {
      'tomato' => ('టమోటా', 'Tomato'),
      'mango' => ('మామిడి', 'Mango'),
      'banana' => ('అరటి', 'Banana'),
      'chilli' => ('మిర్చి', 'Chilli'),
      'lemon' => ('నిమ్మ', 'Lemon'),
      _ => (key, key),
    };

(String, String) askodoxCameraAiGradeName(String grade) => switch (grade) {
      'ripe' => ('పండినవి', 'Ripe'),
      'half' => ('సగం పండినవి', 'Half ripe'),
      'raw' => ('పచ్చివి', 'Raw'),
      'spoiled' => ('పాడైనవి', 'Spoiled'),
      _ => (grade, grade),
    };

(String, String) askodoxCameraAiVehicleName(AskodoxAiVehicle v) => switch (v) {
      AskodoxAiVehicle.bike => ('బైక్', 'Bike'),
      AskodoxAiVehicle.car => ('కారు', 'Car'),
      AskodoxAiVehicle.auto => ('ఆటో', 'Auto'),
      AskodoxAiVehicle.tractor => ('ట్రాక్టర్', 'Tractor'),
      AskodoxAiVehicle.lorry => ('లారీ', 'Lorry'),
    };

(String, String) askodoxCameraAiSoundName(AskodoxAiHomeSound s) => switch (s) {
      AskodoxAiHomeSound.babyCry => ('పాప ఏడుపు', 'Baby crying'),
      AskodoxAiHomeSound.scream => ('అరుపు', 'Scream'),
      AskodoxAiHomeSound.smokeAlarm => ('పొగ / ఫైర్ అలారం', 'Smoke / fire alarm'),
      AskodoxAiHomeSound.glass => ('అద్దం పగలడం', 'Glass breaking'),
    };

/// The words of an alert kind a listening phone got (same words as the server's push).
(String, String) askodoxCameraAiKindName(String kind) => switch (kind) {
      'baby_cry' => ('పాప ఏడుస్తోంది', 'The baby is crying'),
      'fall' => ('ఎవరో పడిపోయినట్టు ఉంది, జవాబు రాలేదు', 'Someone may have fallen and did not answer'),
      'scream' => ('అరుపు వినిపించింది', 'A scream was heard'),
      'smoke_alarm' => ('పొగ / ఫైర్ అలారం మోగుతోంది', 'A smoke or fire alarm is ringing'),
      'glass' => ('అద్దం పగిలిన శబ్దం', 'Glass breaking was heard'),
      'herd_missing' => ('పశువులు అన్నీ తిరిగి రాలేదు', 'Not all the animals are back'),
      'birth' => ('ఒక పశువు ఈనే సమయం కావచ్చు', 'An animal may be close to giving birth'),
      _ => (kind, kind),
    };

/// Why the AI is not ready, in one line.
String askodoxCameraAiProblemText(AskodoxAiProblem p, bool te) => switch (p) {
      AskodoxAiProblem.oldApp => askodoxWords(te, 'AI కళ్ళు కొత్త యాప్ వెర్షన్‌లో వస్తాయి. Play Store లో అప్‌డేట్ చేయండి.', 'AI eyes come with the new app version. Please update from the Play Store.'),
      AskodoxAiProblem.noRuntime => askodoxWords(te, 'ఈ ఫోన్‌లో Google Play services AI లేదు / పాతది. Play services అప్‌డేట్ అయ్యాక మళ్ళీ ప్రయత్నించండి.', "This phone's Google Play services cannot run the AI yet. Try again after it updates."),
      AskodoxAiProblem.noFile || AskodoxAiProblem.download => askodoxWords(te, 'AI ఫైల్ డౌన్‌లోడ్ కాలేదు. ఇంటర్నెట్ చూసి మళ్ళీ నొక్కండి (ఒక్కసారి మాత్రమే).', 'Could not download the AI file. Check the internet and tap again (only once).'),
      AskodoxAiProblem.load => askodoxWords(te, 'AI ఈ ఫోన్‌లో తెరుచుకోలేదు.', 'The AI could not open on this phone.'),
      AskodoxAiProblem.permission =>
        askodoxWords(te, 'మైక్ అనుమతి ఇవ్వలేదు. శబ్దాలు వినాలంటే అనుమతి ఇవ్వండి.', 'No microphone permission. Allow it to hear sounds.'),
      AskodoxAiProblem.noMic => askodoxWords(te, 'మైక్ తెరుచుకోలేదు.', 'Could not open the microphone.'),
      AskodoxAiProblem.micBusy =>
        askodoxWords(te, 'మైక్ వేరే యాప్ / కాల్ వాడుతోంది.', 'Another app or a call is using the microphone.'),
    };

/// CAMERA AI / కెమెరా AI (owner 2026-12-11): the phone's camera + on-phone AI does one job while this page is open:
/// counts at a gate, sorts produce by colour, watches the road or the driver, listens and looks at home, watches a
/// pen for a birth, counts exercise. The person only says yes / no / stop; numbers are on the screen, the voice
/// says fixed lines. Every aid job says it is only an aid. Design: docs/designs/camera-ai-modes/design_draft.md.
class AskodoxCameraAiScreen extends ConsumerStatefulWidget {
  const AskodoxCameraAiScreen({super.key, this.businessId, this.job = ''});

  /// Null on the Me side (`/me/camera-ai`).
  final String? businessId;

  /// The chat's hint ("vehicle", or the person's own words): that job is asked first.
  final String job;

  @override
  ConsumerState<AskodoxCameraAiScreen> createState() => _AskodoxCameraAiScreenState();
}

class _AskodoxCameraAiScreenState extends ConsumerState<AskodoxCameraAiScreen> with WidgetsBindingObserver {
  AskodoxAiJob? _job; // the job being set up / running
  bool _running = false, _busy = false;
  String _note = '';

  // setup answers (yes / no cards, nothing typed)
  String _target = 'cattle', _crop = 'tomato';
  AskodoxAiVehicle _vehicle = AskodoxAiVehicle.bike;
  int? _limit;
  bool _joinOpen = false, _edit = false, _pairOpen = false, _carry = false, _fall = true;

  /// The riding watch; [_canBoth] = this phone can run the two cameras together (null = not known yet).
  AskodoxAiRide _ride = AskodoxAiRide.eyes;
  bool? _canBoth;
  final _sounds = <AskodoxAiHomeSound>{AskodoxAiHomeSound.babyCry, AskodoxAiHomeSound.smokeAlarm};

  // running
  AskodoxAiRunner? _runner;
  AskodoxEyesPhoneCamera? _camera;
  AskodoxAiRideEyes? _two;
  Uint8List? _roadJpeg, _faceJpeg;
  double _roadAspect = 3 / 4;
  AskodoxAiVoice? _voice;
  StreamSubscription<Position>? _gps;
  StreamSubscription<AccelerometerEvent>? _accel;
  Timer? _health, _herd, _ask;
  int _backOff = 1;
  TextRecognizer? _reader;
  FaceDetector? _faces;
  String _pushToken = '';

  // pairing + alerts
  List<AskodoxJson> _alerts = const [];
  AskodoxJson _links = const {};
  String _code = '', _qr = '';
  DateTime? _codeUntil;
  final _joinCode = TextEditingController();

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return code == 'te' || code == 'hi' ? code : 'en';
  }

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  AskodoxAiVision get _vision => AskodoxAiVision.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_loadPairs()));
    unawaited(AskodoxAiRideEyes.possible().then((can) {
      if (mounted) {
        setState(() {
          _canBoth = can;
          if (can) _ride = AskodoxAiRide.both;
        });
      }
    }));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_stop(say: false));
    _joinCode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // v1 runs only with the page in front (design 7): leaving it stops the job and says so on return.
    if (state == AppLifecycleState.paused && _running) {
      unawaited(_stop(say: false));
      if (mounted) {
        setState(() => _note = askodoxWords(_te, 'పేజీ మూసేశారు, పని ముగించాను. మళ్ళీ మొదలుపెట్టండి.', 'The page was closed, so the job stopped. Start it again.'));
      }
    }
  }

  Future<void> _loadPairs() async {
    try {
      final a = await _repo.cameraAiAlerts();
      final l = await _repo.cameraAiListeners();
      if (!mounted) return;
      setState(() {
        _alerts = askodoxPosList(a['alerts']);
        _links = l;
      });
    } catch (_) {}
  }

  AskodoxAiSettings get _settings => AskodoxAiSettings(
        job: _job ?? AskodoxAiJob.gate,
        target: _target,
        crop: _crop,
        vehicle: _vehicle,
        limit: _limit,
        driver: _job == AskodoxAiJob.vehicle && _ride == AskodoxAiRide.eyes,
        both: _job == AskodoxAiJob.vehicle && _ride == AskodoxAiRide.both,
        homeSounds: {..._sounds},
        homeFall: _fall,
      );

  // ------------------------------------------------------------------------------------------------ start / stop

  Future<void> _start() async {
    final job = _job;
    if (job == null || _busy) return;
    if (job == AskodoxAiJob.night) {
      final id = widget.businessId;
      if (id != null) context.push('/pos/$id/camera-eyes');
      return;
    }
    setState(() {
      _busy = true;
      _edit = false;
      _note = askodoxWords(_te, 'సిద్ధం చేస్తున్నాను...', 'Getting ready...');
    });
    var alone = '';
    try {
      if (job == AskodoxAiJob.vehicle && _ride == AskodoxAiRide.both) {
        final two = AskodoxAiRideEyes(health: _healthNow);
        // The object finder is needed for the road; without it the eyes alone are still watched.
        if (await _vision.ready(AskodoxAiKind.detect) == null && await two.start()) {
          _two = two;
        } else {
          _ride = AskodoxAiRide.eyes;
          alone = _onlyEyes;
        }
        if (!mounted) return unawaited(two.stop());
      }
      final s = _settings;
      if (s.detects) {
        if (!await _vision.hasFile(AskodoxAiKind.detect) && mounted) {
          setState(() => _note = _te
              ? 'AI ఫైల్ ఒక్కసారి డౌన్‌లోడ్ అవుతోంది (${askodoxAiModels[AskodoxAiKind.detect]!.megabytes} MB)...'
              : askodoxFill('Downloading the AI file once ({0} MB)...', [askodoxAiModels[AskodoxAiKind.detect]!.megabytes]));
        }
        final p = await _vision.ready(AskodoxAiKind.detect);
        if (p != null) return _fail(askodoxCameraAiProblemText(p, _te));
      }
      if (s.listens) {
        final p = await _vision.ready(AskodoxAiKind.sound) ?? await _vision.listenStart();
        if (p != null) return _fail(askodoxCameraAiProblemText(p, _te));
      }
      final needsCamera = _two == null && (job != AskodoxAiJob.home || s.homeFall);
      if (needsCamera) {
        final cam = _camera = AskodoxEyesPhoneCamera(front: s.driver, minGap: askodoxAiLookGap(job));
        if (!await cam.start() || !await cam.firstFrame()) {
          return _fail(askodoxWords(_te, 'కెమెరా తెరవలేకపోయాను. కెమెరా అనుమతి చూడండి, వేరే యాప్ వాడుతుంటే మూసేయండి.', 'Could not open the camera. Check the permission and close any other app using it.'));
        }
      }
      try {
        _pushToken = await ref.read(askodoxPushBackendProvider).token() ?? '';
      } catch (_) {}
      final voice = _voice = AskodoxAiVoice(lang: _lang);
      unawaited(voice.prefetch(askodoxAiJobLines(s)));
      final runner = _runner = AskodoxAiRunner(settings: s, vision: _vision, frame: _frame, onAlert: _onAlert);
      runner.addListener(_changed);
      _running = true;
      _eyesAt = DateTime.now();
      _turn = AskodoxAiFaceTurn();
      _note = alone;
      await _screen(true);
      unawaited(_loop(runner, job));
      if (s.listens) unawaited(_listenLoop(runner));
      if (job == AskodoxAiJob.vehicle) await _startVehicle(runner, s);
      if (job == AskodoxAiJob.home) _startHome(runner);
      if (job == AskodoxAiJob.gate) _herdTimer(runner);
      _health = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(_checkHealth(job)));
      unawaited(_checkHealth(job));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(String why) {
    unawaited(_stop(say: false));
    if (mounted) setState(() => _note = why);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<AskodoxAiSquare?> _frame() async {
    final two = _two;
    if (two != null) {
      final jpeg = await two.road?.colorPicture(outW: 480);
      if (jpeg == null) return null;
      final bytes = _roadJpeg = Uint8List.fromList(jpeg);
      final square = await compute(askodoxAiBytesSquare, bytes);
      if (square != null) _roadAspect = square.aspect;
      return square;
    }
    final raw = _camera?.raw;
    if (raw == null) return null;
    return compute(
        askodoxAiYuvSquare,
        AskodoxAiYuv(raw.y, raw.u, raw.v, raw.w, raw.h, raw.stride, raw.uvStride, raw.uvStep,
            rotate: raw.rotate, mirror: _camera?.front ?? false));
  }

  Future<void> _loop(AskodoxAiRunner runner, AskodoxAiJob job) async {
    final gap = askodoxAiLookGap(job);
    while (_running && identical(runner, _runner)) {
      if (_backOff == 0) {
        await Future<void>.delayed(const Duration(seconds: 5));
        continue;
      }
      final started = DateTime.now();
      final two = _two;
      if (two != null) {
        if (!two.both) {
          unawaited(_oneCamera());
          return;
        }
        await runner.look();
        await _lookAtDriver(runner);
      } else if (runner.settings.driver) {
        await _lookAtDriver(runner);
      } else {
        await runner.look();
      }
      final spent = DateTime.now().difference(started);
      final wait = gap * _backOff - spent;
      await Future<void>.delayed(wait.isNegative ? const Duration(milliseconds: 30) : wait);
    }
  }

  String get _onlyEyes => askodoxWords(_te, 'రెండు కెమెరాలు ఒకేసారి పనిచేయలేదు. మీ కళ్ళు మాత్రమే చూస్తున్నాను, రోడ్డు చూడట్లేదు.',
      'The two cameras did not work together. I watch only your eyes now, not the road.');

  /// Heat, a call or another app took one camera away: the eyes alone go on, and the page and the voice say so.
  Future<void> _oneCamera() async {
    await _stop(say: false);
    if (!mounted) return;
    _ride = AskodoxAiRide.eyes;
    await _start();
    if (mounted && _running) {
      setState(() => _note = _onlyEyes);
      unawaited(_voice?.say(AskodoxAiLine.onlyEyes));
    }
  }

  Future<void> _listenLoop(AskodoxAiRunner runner) async {
    while (_running && identical(runner, _runner)) {
      await runner.listen();
      await Future<void>.delayed(const Duration(milliseconds: 960));
    }
  }

  Future<Map<String, Object?>> _healthNow() async =>
      Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});

  Future<void> _checkHealth(AskodoxAiJob job) async {
    try {
      final h = await _healthNow();
      final b = askodoxAiBackOff(heat: askodoxEyesHeat(h), lowBattery: askodoxEyesLowBattery(h), job: job);
      if (b != _backOff && mounted) setState(() => _backOff = b);
    } catch (_) {}
  }

  Future<void> _screen(bool on) => on ? AskodoxScreenRest.instance.watch(this) : AskodoxScreenRest.instance.stop(this);

  Future<void> _stop({bool say = true}) async {
    final was = _running;
    _running = false;
    _runner?.removeListener(_changed);
    _runner = null;
    for (final t in [_health, _herd, _ask]) {
      t?.cancel();
    }
    _health = _herd = _ask = null;
    await _gps?.cancel();
    await _accel?.cancel();
    _gps = null;
    _accel = null;
    final cam = _camera;
    _camera = null;
    await cam?.stop();
    final two = _two;
    _two = null;
    _roadJpeg = _faceJpeg = null;
    await two?.stop();
    if (_settings.listens) await _vision.listenStop();
    await _reader?.close();
    await _faces?.close();
    _reader = null;
    _faces = null;
    if (was) await _screen(false);
    if (say && mounted) setState(() {});
  }

  // ------------------------------------------------------------------------------------------------ alerts

  void _onAlert(AskodoxAiAlert a) {
    unawaited(_voice?.say(a.line));
    final kind = a.kind;
    if (kind != null) unawaited(_send(kind));
    if (mounted) setState(() {});
  }

  Future<void> _send(String kind) async {
    try {
      await _repo.cameraAiAlert(kind, _lang, pushToken: _pushToken);
    } catch (_) {}
  }

  /// Gate: at the usual back-by time (19:00 until 3 days are known) the herd is checked once.
  void _herdTimer(AskodoxAiRunner runner) {
    if (!const {'cattle', 'goats_sheep', 'horses', 'birds'}.contains(_target)) return;
    final now = DateTime.now();
    final by = askodoxAiBackBy(const []);
    var at = DateTime(now.year, now.month, now.day, by ~/ 60, by % 60);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    _herd = Timer(at.difference(now), () {
      if (identical(runner, _runner)) runner.checkHerd();
    });
  }

  // ------------------------------------------------------------------------------------------------ vehicle

  Future<void> _startVehicle(AskodoxAiRunner runner, AskodoxAiSettings s) async {
    try {
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() => _note = askodoxWords(_te, 'లొకేషన్ అనుమతి లేదు: స్పీడ్ చూడలేను. మిగతావి పనిచేస్తాయి.', 'No location permission: speed is off. The rest works.'));
        }
      } else {
        _gps = Geolocator.getPositionStream(
                locationSettings: const LocationSettings(accuracy: LocationAccuracy.bestForNavigation, distanceFilter: 0))
            .listen((pos) {
          if (!identical(runner, _runner)) return;
          runner.gps(math.max(0, pos.speed) * 3.6, pos.latitude, pos.longitude);
        });
      }
    } catch (_) {}
    if (s.driver || s.both) {
      _faces = FaceDetector(options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast));
    }
    if (!s.driver) {
      _reader = TextRecognizer(script: TextRecognitionScript.latin);
      _ask = Timer.periodic(const Duration(milliseconds: 1500), (_) => unawaited(_readBoard(runner)));
    }
  }

  bool _boardBusy = false;

  /// Speed-limit boards: text on the right half of the road picture, and red around it.
  Future<void> _readBoard(AskodoxAiRunner runner) async {
    final reader = _reader;
    final AskodoxEyesLens? cam = _two?.road ?? _camera;
    if (_boardBusy || reader == null || cam == null || _backOff == 0) return;
    _boardBusy = true;
    File? file;
    try {
      final jpeg = await cam.colorPicture(outW: 480);
      final square = await _frame();
      if (jpeg == null || square == null) return;
      file = await _temp(jpeg);
      final text = await reader.processImage(InputImage.fromFilePath(file.path));
      final pic = img.decodeJpg(Uint8List.fromList(jpeg));
      if (pic == null) return;
      for (final block in text.blocks) {
        final r = block.boundingBox;
        if (r.center.dx < pic.width / 2) continue; // boards stand on the side of the road
        final pad = math.max(r.width, r.height) * 0.6;
        final thing = AskodoxAiThing('board', 1, ((r.left - pad) / pic.width).clamp(0, 1),
            ((r.top - pad) / pic.height).clamp(0, 1), ((r.right + pad) / pic.width).clamp(0, 1),
            ((r.bottom + pad) / pic.height).clamp(0, 1));
        runner.boardRead(block.text, askodoxAiRedShare(square, thing));
      }
    } catch (_) {
    } finally {
      _boardBusy = false;
      if (file != null) unawaited(_drop(file));
    }
  }

  /// The last time the face reader really worked (a face or no face). The page says so when it does not.
  DateTime _eyesAt = DateTime.now();
  AskodoxAiFaceTurn _turn = AskodoxAiFaceTurn();

  Future<void> _lookAtDriver(AskodoxAiRunner runner) async {
    final faces = _faces;
    final AskodoxEyesLens? cam = _two?.rider ?? _camera;
    if (faces == null || cam == null) return;
    File? file;
    try {
      final got = await cam.colorPicture(outW: 480);
      if (got == null) return;
      final jpeg = await compute(askodoxAiTurnJpeg, (got, _turn.turn));
      _faceJpeg = jpeg;
      file = await _temp(jpeg);
      final found = await faces.processImage(InputImage.fromFilePath(file.path));
      if (!identical(runner, _runner)) return;
      _eyesAt = DateTime.now();
      _turn.saw(found.isNotEmpty);
      if (found.isEmpty) {
        runner.face();
      } else {
        found.sort((a, b) => (b.boundingBox.width).compareTo(a.boundingBox.width));
        final f = found.first;
        runner.face(leftOpen: f.leftEyeOpenProbability, rightOpen: f.rightEyeOpenProbability, headX: f.headEulerAngleX);
      }
    } catch (_) {
    } finally {
      if (file != null) unawaited(_drop(file));
    }
  }

  // ------------------------------------------------------------------------------------------------ home

  void _startHome(AskodoxAiRunner runner) {
    _ask = Timer.periodic(const Duration(seconds: 5), (_) => runner.checkFall());
    if (_carry) {
      _accel = accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval).listen((e) {
        if (!identical(runner, _runner)) return;
        runner.accel(math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z) / 9.81);
      });
    }
  }

  // ------------------------------------------------------------------------------------------------ pairing

  Future<void> _pairStart() async {
    try {
      final out = await _repo.cameraAiPairStart();
      if (!mounted) return;
      setState(() {
        _code = '${out['code'] ?? ''}';
        _qr = '${out['qr'] ?? ''}';
        _codeUntil = DateTime.now().add(Duration(seconds: int.tryParse('${out['expires_in']}') ?? 600));
        _note = ''; // "ASKODOX is changing to a new version" stayed here after the server was back (owner 2026-12-29)
      });
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(_te));
    }
  }

  Future<void> _pairJoin() async {
    final code = _joinCode.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) return;
    try {
      final out = await _repo.cameraAiPairJoin(code);
      if (!mounted) return;
      _joinCode.clear();
      setState(() => _note = '${out['state']}' == 'on'
          ? (askodoxWords(_te, 'జత అయ్యింది. ఆ ఫోన్ అలర్ట్‌లు ఇక్కడికి వస్తాయి.', 'Paired. That phone\'s alerts come here.'))
          : (askodoxWords(_te, 'ఆ ఫోన్ వాళ్ళు అవును అనగానే అలర్ట్‌లు వస్తాయి.', 'Alerts start once that phone says yes.')));
      await _loadPairs();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(_te));
    }
  }

  Future<void> _approve(String listener, bool yes) async {
    try {
      await _repo.cameraAiApprove(listener, yes);
      await _loadPairs();
    } catch (_) {}
  }

  Future<void> _remove(String other) async {
    try {
      await _repo.cameraAiRemove(other);
      await _loadPairs();
    } catch (_) {}
  }

  // ------------------------------------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కెమెరా AI', 'Camera AI'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_note, key: const Key('askodoxCameraAiNote'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            if (_running) ..._runningView(te) else if (_job != null) ..._setupView(te) else ..._pickView(te),
            // Another phone's alerts: on the list of jobs, and under the jobs that send alerts themselves.
            if (!_running && _job == null) ..._alertsView(te),
          ],
        ),
      ),
    );
  }

  List<Widget> _pickView(bool te) {
    final jobs = askodoxCameraAiOrder(askodoxCameraAiJobs(shop: widget.businessId != null), widget.job);
    if (widget.job.isEmpty) {
      jobs
        ..remove(AskodoxAiJob.vehicle)
        ..insert(0, AskodoxAiJob.vehicle);
    }
    return [
      Text(askodoxWords(te, 'ఏం చూడాలి?', 'What should I watch?'),
          style: const TextStyle(fontSize: 24, height: 1.4, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      AskodoxBigTiles(tiles: [
        for (final j in jobs)
          AskodoxBigTile(
            key: Key('askodoxCameraAiJob-${j.name}'),
            // the job the person's words point to, else riding, stands first and wide
            wide: j == jobs.first,
            icon: _jobIcon(j),
            label: askodoxWords(te, askodoxCameraAiTile(j).$1, askodoxCameraAiTile(j).$2),
            onTap: () => setState(() {
              _job = j;
              _edit = false;
              _pairOpen = false;
              _note = '';
            }),
          ),
      ]),
      const SizedBox(height: 12),
      Text(askodoxWords(te, 'అంతా ఈ ఫోన్‌లోనే. ఫోటో, శబ్దం బయటికి వెళ్ళవు.', 'All on this phone. No photo or sound leaves it.'),
          style: TextStyle(color: AskodoxLook.muted)),
    ];
  }

  Widget _chips<T>(List<T> values, T selected, String Function(T) name, void Function(T) pick) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in values)
            ChoiceChip(label: Text(name(v)), selected: v == selected, onSelected: (_) => setState(() => pick(v))),
        ],
      );

  String _rideName(AskodoxAiRide r, bool te) => switch (r) {
        AskodoxAiRide.both => askodoxWords(te, 'రోడ్డు, నా కళ్ళు', 'Road and my eyes'),
        AskodoxAiRide.eyes => askodoxWords(te, 'నా కళ్ళు', 'My eyes'),
        AskodoxAiRide.road => askodoxWords(te, 'రోడ్డు', 'Road'),
      };

  /// The ONE question of the job's page: everything is already chosen, the person says yes, change or no.
  String _question(AskodoxAiJob job, bool te) {
    String own((String, String) n) => te ? n.$1 : askodoxInWords(n.$2);
    final limit = _limit ?? askodoxAiDefaultLimit(_vehicle);
    return switch (job) {
      AskodoxAiJob.gate => te
          ? '${own(askodoxCameraAiTargetName(_target))} లెక్కపెట్టనా?'
          : askodoxFill('Count {0}?', [own(askodoxCameraAiTargetName(_target))]),
      AskodoxAiJob.produce => te
          ? '${own(askodoxCameraAiCropName(_crop))} లెక్కపెట్టనా?'
          : askodoxFill('Count {0}?', [own(askodoxCameraAiCropName(_crop))]),
      AskodoxAiJob.vehicle => te
          ? '${own(askodoxCameraAiVehicleName(_vehicle))}, హద్దు $limit. మొదలుపెట్టనా?'
          : askodoxFill('{0}, limit {1} km/h. Start?', [own(askodoxCameraAiVehicleName(_vehicle)), limit]),
      AskodoxAiJob.home => askodoxWords(te, 'ఇల్లు చూస్తూ ఉండనా?', 'Shall I keep watch at home?'),
      AskodoxAiJob.birth => askodoxWords(te, 'షెడ్ చూస్తూ ఉండనా?', 'Shall I watch the shed?'),
      AskodoxAiJob.night => askodoxWords(te, 'రాత్రి కాపలా పెట్టనా?', 'Set the night guard?'),
      AskodoxAiJob.exercise => askodoxWords(te, 'వ్యాయామం లెక్కపెట్టనా?', 'Count your exercise?'),
    };
  }

  /// What is chosen now, in one line under the question ('' = the question says it all).
  String _chosen(AskodoxAiJob job, bool te) => switch (job) {
        AskodoxAiJob.vehicle => _rideName(_ride, te),
        AskodoxAiJob.home => [
            for (final s in AskodoxAiHomeSound.values)
              if (_sounds.contains(s)) te ? askodoxCameraAiSoundName(s).$1 : askodoxInWords(askodoxCameraAiSoundName(s).$2),
            if (_fall) askodoxWords(te, 'పడిపోవడం', 'A fall'),
          ].join(', '),
        _ => '',
      };

  List<Widget> _setupView(bool te) {
    final job = _job!;
    final aid = askodoxAiAidLine(job, _lang);
    final chosen = _chosen(job, te);
    final canEdit = !const {AskodoxAiJob.birth, AskodoxAiJob.exercise, AskodoxAiJob.night}.contains(job);
    final outline = OutlinedButton.styleFrom(foregroundColor: AskodoxLook.text, minimumSize: const Size.fromHeight(56));
    return [
      ExcludeSemantics(child: Icon(_jobIcon(job), size: 84, color: AskodoxLook.accentText)),
      const SizedBox(height: 12),
      Text(_question(job, te),
          key: const Key('askodoxCameraAiQuestion'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, height: 1.4, fontWeight: FontWeight.w700)),
      if (chosen.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(chosen, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.muted)),
      ],
      const SizedBox(height: 16),
      if (aid != null)
        Container(
          key: const Key('askodoxCameraAiAid'),
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(12)),
          child: Text(aid, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      FilledButton(
        key: const Key('askodoxCameraAiStart'),
        style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(64), textStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        onPressed: _busy ? null : _start,
        child: Text(askodoxWords(te, 'అవును', 'Yes')),
      ),
      const SizedBox(height: 12),
      Row(children: [
        if (canEdit) ...[
          Expanded(
            child: OutlinedButton(
              key: const Key('askodoxCameraAiEdit'),
              style: outline,
              onPressed: _busy ? null : () => setState(() => _edit = !_edit),
              child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')),
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxCameraAiNo'),
            style: outline,
            onPressed: _busy
                ? null
                : () => setState(() {
                      _job = null;
                      _note = '';
                    }),
            child: Text(askodoxWords(te, 'కాదు', 'No')),
          ),
        ),
      ]),
      const SizedBox(height: 16),
      if (_edit) ...switch (job) {
        AskodoxAiJob.gate => [
            Text(askodoxWords(te, 'ఏమి లెక్కించాలి?', 'What to count?')),
            const SizedBox(height: 8),
            _chips<String>(askodoxAiTargets.keys.toList(), _target, (k) => te ? askodoxCameraAiTargetName(k).$1 : askodoxCameraAiTargetName(k).$2,
                (k) => _target = k),
          ],
        AskodoxAiJob.produce => [
            Text(askodoxWords(te, 'ఏ పంట?', 'Which crop?')),
            const SizedBox(height: 8),
            _chips<String>(askodoxAiCrops.keys.toList(), _crop, (k) => te ? askodoxCameraAiCropName(k).$1 : askodoxCameraAiCropName(k).$2,
                (k) => _crop = k),
          ],
        AskodoxAiJob.vehicle => [
            Text(askodoxWords(te, 'ఏ బండి?', 'Which vehicle?')),
            const SizedBox(height: 8),
            _chips<AskodoxAiVehicle>(AskodoxAiVehicle.values, _vehicle,
                (v) => te ? askodoxCameraAiVehicleName(v).$1 : askodoxCameraAiVehicleName(v).$2, (v) {
              _vehicle = v;
              _limit = null;
            }),
            const SizedBox(height: 12),
            _limitCard(te),
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'ఏది చూడాలి?', 'What to watch?')),
            const SizedBox(height: 8),
            _chips<AskodoxAiRide>([if (_canBoth ?? false) AskodoxAiRide.both, AskodoxAiRide.eyes, AskodoxAiRide.road], _ride,
                (r) => _rideName(r, te), (r) => _ride = r),
          ],
        AskodoxAiJob.home => [
            Text(askodoxWords(te, 'ఏ శబ్దాలు వినాలి?', 'Which sounds?')),
            for (final s in AskodoxAiHomeSound.values)
              CheckboxListTile(
                value: _sounds.contains(s),
                onChanged: (v) => setState(() => v == true ? _sounds.add(s) : _sounds.remove(s)),
                title: Text(te ? askodoxCameraAiSoundName(s).$1 : askodoxCameraAiSoundName(s).$2),
              ),
            SwitchListTile(
              value: _fall,
              onChanged: (v) => setState(() => _fall = v),
              title: Text(askodoxWords(te, 'కెమెరాతో పడిపోవడం చూడు', 'Watch for a fall with the camera')),
            ),
            SwitchListTile(
              value: _carry,
              onChanged: (v) => setState(() => _carry = v),
              title: Text(askodoxWords(te, 'ఈ ఫోన్ జేబులో పెట్టుకుని తిరుగుతారు', 'I carry this phone in a pocket')),
              subtitle: Text(askodoxWords(te, 'ఫోన్ కింద పడి కదలకపోతే అడుగుతుంది (పేజీ తెరిచి ఉంటేనే).', 'Checks with you if the phone falls and lies still (only while this page is open).')),
            ),
          ],
        AskodoxAiJob.birth || AskodoxAiJob.exercise || AskodoxAiJob.night => const <Widget>[],
      },
      const SizedBox(height: 8),
      if (job == AskodoxAiJob.gate)
        Text(askodoxWords(te, 'గుంపుగా వస్తే లెక్క తక్కువ రావచ్చు.', 'If many people come together, the count may be low.')),
      if (job == AskodoxAiJob.produce)
        Text(askodoxWords(te, 'రంగుతో సుమారు లెక్క (ఒకదానిపై ఒకటి ఉంటే తక్కువ వస్తుంది).', 'This is a rough count by colour (if they are stacked, the count will be low).')),
      if (job == AskodoxAiJob.vehicle && _canBoth == false)
        Text(askodoxWords(te, 'ఈ ఫోన్‌లో ఒకసారికి ఒక్క కెమెరానే పనిచేస్తుంది.', 'This phone can run only one camera at a time.')),
      AskodoxTeach(
        id: 'camera-ai',
        te: te,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_jobTeach(job, te) case final String how) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(how)),
          Text(askodoxWords(te, 'ఈ పేజీ తెరిచే ఉంచండి. 5 నిమిషాలు ఎవరూ తాకకపోతే స్క్రీన్ వెలుగు తగ్గుతుంది; తాకితే మళ్ళీ వస్తుంది.', 'Keep this page open. Untouched for 5 minutes the screen gets dim; a touch brings the light back.')),
        ]),
      ),
      if (job == AskodoxAiJob.home || job == AskodoxAiJob.birth || job == AskodoxAiJob.gate) ..._pairView(te),
    ];
  }

  /// How to set the phone up for [job] (the words that only explain; the count's limits stay beside its choices).
  String? _jobTeach(AskodoxAiJob job, bool te) => switch (job) {
        AskodoxAiJob.gate => askodoxWords(te, 'గేటు / దారి కనిపించేలా ఫోన్ పెట్టండి. నడిచే దారి చూసి లెక్క లైన్ నేనే పెడతాను.', 'Point the phone at the gate or path. I put the counting line across the path myself.'),
        AskodoxAiJob.produce => askodoxWords(te, 'కుప్పని పైనుంచి చూపించండి.', 'Show the pile from above.'),
        AskodoxAiJob.vehicle => askodoxWords(te, 'బైక్ మీద: Bluetooth / హెల్మెట్ ఇయర్‌ఫోన్ కలపండి.', 'On a bike: connect Bluetooth / helmet earphones.'),
        AskodoxAiJob.home => null,
        AskodoxAiJob.birth => askodoxWords(te, 'షెడ్ కనిపించేలా ఫోన్ పెట్టండి, ఛార్జర్ పెట్టండి. మొదటి 2 గంటలు మీ పశువుల మామూలు కదలిక నేర్చుకుంటాను.', "Point the phone at the shed and plug in the charger. For the first 2 hours I learn your animals' usual movements."),
        AskodoxAiJob.exercise => askodoxWords(te, 'మీరు పూర్తిగా కనిపించేలా ఫోన్ కింద పెట్టండి.', 'Stand the phone so your whole body shows.'),
        AskodoxAiJob.night => askodoxWords(te, 'రాత్రి కాపలా కెమెరా కళ్ళ పేజీలో ఉంది. AI ఫైల్ ఉంటే పిల్లి / కుక్క / పక్షికి అలారం మోగదు; మనిషి, చీకటి, అనుమానం ఉంటే మోగుతుంది.', 'The night guard is on the camera eyes page. With the AI file, a cat / dog / bird no longer sets off the alarm; a person, darkness or any doubt still does.'),
      };

  /// "బైక్: 60 సరేనా?" -- yes keeps it, no moves it by 10 (a default limit is the person's own, design 7).
  Widget _limitCard(bool te) {
    final v = _limit ?? askodoxAiDefaultLimit(_vehicle);
    final name = te ? askodoxCameraAiVehicleName(_vehicle).$1 : askodoxCameraAiVehicleName(_vehicle).$2;
    return Card(
      key: const Key('askodoxCameraAiLimit'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(te ? '$name: మీ హద్దు $v km/h సరేనా?' : askodoxFill('{0}: is your limit {1} km/h OK?', [name, v]),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          AskodoxTeach(
              id: 'camera-ai',
              te: te,
              ask: false,
              child: Text(askodoxWords(te, 'బోర్డు మీద లిమిట్ చదివితే అదే వాడతాను.', 'When I read a limit board, I use that instead.'))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FilledButton(
              key: const Key('askodoxCameraAiLimitYes'),
              onPressed: () => setState(() {
                _limit = v;
                _edit = false;
              }),
              child: Text(askodoxWords(te, 'అవును', 'Yes')),
            ),
            OutlinedButton(
              onPressed: () => setState(() {
                _limit = math.max(20, v - 10);
              }),
              child: Text(askodoxWords(te, 'తగ్గించు', 'Lower')),
            ),
            OutlinedButton(
              onPressed: () => setState(() {
                _limit = math.min(120, v + 10);
              }),
              child: Text(askodoxWords(te, 'పెంచు', 'Higher')),
            ),
          ]),
        ]),
      ),
    );
  }

  List<Widget> _pairView(bool te) {
    final listeners = askodoxPosList(_links['listeners']);
    final live = _codeUntil != null && DateTime.now().isBefore(_codeUntil!);
    if (!_pairOpen && listeners.isEmpty) {
      return [
        const SizedBox(height: 12),
        TextButton(
          key: const Key('askodoxCameraAiPairOpen'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => setState(() => _pairOpen = true),
          child: Text(askodoxWords(te, 'అలర్ట్ వేరే ఫోన్‌కి కూడా పంపాలా?', 'Send alerts to another phone too?')),
        ),
      ];
    }
    return [
      const SizedBox(height: 16),
      Text(askodoxWords(te, 'అలర్ట్ వేరే ఫోన్‌కి కూడా పంపాలా?', 'Send alerts to another phone too?'),
          style: const TextStyle(fontWeight: FontWeight.w700)),
      AskodoxTeach(
          id: 'camera-ai',
          te: te,
          ask: false,
          child: Text(askodoxWords(te, 'మీ అకౌంట్ ఉన్న ఫోన్లకి ఎప్పుడూ వస్తాయి. ఇంకొకరికి: ఈ కోడ్ వాళ్ళ ASKODOX లో టైప్ చేయమనండి, మీరు అవును అనాలి.', 'Phones on your account always get them. For someone else: they type this code in their ASKODOX, and you say yes.'))),
      const SizedBox(height: 8),
      if (live && _code.isNotEmpty)
        Row(children: [
          QrImageView(data: _qr, size: 96),
          const SizedBox(width: 12),
          Text(_code, key: const Key('askodoxCameraAiCode'), style: Theme.of(context).textTheme.headlineSmall),
        ])
      else
        OutlinedButton(
          key: const Key('askodoxCameraAiPair'),
          onPressed: _pairStart,
          child: Text(askodoxWords(te, 'కోడ్ చూపించు (10 నిమిషాలు)', 'Show a code (10 minutes)')),
        ),
      for (final l in listeners)
        ListTile(
          dense: true,
          title: Text('${l['who']}'),
          subtitle: Text('${l['state']}' == 'on' ? (askodoxWords(te, 'వింటోంది', 'Listening')) : (askodoxWords(te, 'మీ అవును కోసం', 'Waiting for your yes'))),
          trailing: Wrap(children: [
            if ('${l['state']}' != 'on')
              TextButton(onPressed: () => _approve('${l['id']}', true), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
            TextButton(onPressed: () => _remove('${l['id']}'), child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
          ]),
        ),
    ];
  }

  List<Widget> _alertsView(bool te) {
    final watching = askodoxPosList(_links['watching']);
    return [
      const Divider(height: 32),
      if (!_joinOpen)
        TextButton(
          key: const Key('askodoxCameraAiJoinOpen'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => setState(() => _joinOpen = true),
          child: Text(askodoxWords(te, 'వేరే ఫోన్ అలర్ట్‌లు ఇక్కడ వినాలా?', 'Listen to another phone\'s alerts here?')),
        ),
      if (_joinOpen) Row(children: [
        Expanded(
          child: TextField(
            key: const Key('askodoxCameraAiJoinCode'),
            controller: _joinCode,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: InputDecoration(hintText: askodoxWords(te, 'ఆ ఫోన్‌లోని 6 అంకెల కోడ్', 'The 6-digit code on that phone')),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _pairJoin, child: Text(askodoxWords(te, 'జత చేయి', 'Pair'))),
      ]),
      for (final w in watching)
        ListTile(
          dense: true,
          title: Text('${w['who']}'),
          subtitle: Text('${w['state']}' == 'on' ? (askodoxWords(te, 'వింటున్నాను', 'Listening')) : (askodoxWords(te, 'వాళ్ళ అవును కోసం', 'Waiting for their yes'))),
          trailing: TextButton(onPressed: () => _remove('${w['id']}'), child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
        ),
      if (_alerts.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(askodoxWords(te, 'ఇటీవలి అలర్ట్‌లు', 'Recent alerts'), style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final a in _alerts.take(20))
          ListTile(
            dense: true,
            key: const Key('askodoxCameraAiAlertRow'),
            leading: const Icon(Icons.notifications_active_outlined),
            title: Text(te ? askodoxCameraAiKindName('${a['kind']}').$1 : askodoxCameraAiKindName('${a['kind']}').$2),
            subtitle: Text('${a['mine'] == true ? (askodoxWords(te, 'ఈ అకౌంట్', 'This account')) : a['who']} · ${_when('${a['at']}')}'),
          ),
      ],
    ];
  }

  String _when(String iso) {
    final t = DateTime.tryParse(iso)?.toLocal();
    if (t == null) return iso;
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${t.day}/${t.month} $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  List<Widget> _runningView(bool te) {
    final r = _runner!;
    final job = r.settings.job;
    final cam = _camera?.controller;
    final rate = r.rate.perSecond;
    final other = job == AskodoxAiJob.gate && r.out + r.back == 0 ? r.seen.instead(r.settings.target) : null;
    return [
      if (_two != null) _roadView(r, te),
      if (cam != null && cam.value.isInitialized)
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(fit: StackFit.expand, children: [
              CameraPreview(cam),
              CustomPaint(painter: _BoxesPainter(r.things, r.gate?.line, r.spots)),
            ]),
          ),
        ),
      const SizedBox(height: 8),
      Text(
        _backOff == 0
            ? (askodoxWords(te, 'ఫోన్ చాలా వేడిగా ఉంది, కాసేపు ఆగాను', 'The phone is very hot, so this is paused for a while'))
            : '${askodoxWords(te, 'సెకనుకి', 'Looks per second:')} ${rate.toStringAsFixed(1)}${te ? ' చూపులు' : ''}'
                '${_backOff > 1 ? (askodoxWords(te, ' (వేడి / బ్యాటరీ తక్కువ: నెమ్మదిగా)', ' (warm / low battery: slower)')) : ''}',
        key: const Key('askodoxCameraAiRate'),
      ),
      const SizedBox(height: 8),
      if (other != null) ...[
        Text(
            te
                ? '${askodoxCameraAiTargetName(other).$1} కనిపిస్తున్నాయి. అవి లెక్కపెట్టనా?'
                : askodoxFill('I see {0}. Count those?', [askodoxInWords(askodoxCameraAiTargetName(other).$2)]),
            key: const Key('askodoxCameraAiOther'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('askodoxCameraAiOtherYes'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: _busy ? null : () => unawaited(_countInstead(other)),
          child: Text(askodoxWords(te, 'అవును, అవే', 'Yes, those')),
        ),
        const SizedBox(height: 8),
      ],
      ..._numbers(r, te),
      if (r.lastAlert != null)
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(12)),
          child: Text(askodoxAiLine(r.lastAlert!.line, _lang), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        ),
      if (job == AskodoxAiJob.home && r.lastAlert?.line == AskodoxAiLine.areYouOk)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(
            key: const Key('askodoxCameraAiOk'),
            onPressed: r.answeredOk,
            child: Text(askodoxWords(te, 'నేను బాగున్నాను', 'I\'m OK')),
          ),
        ),
      const SizedBox(height: 12),
      Row(children: [
        if (job == AskodoxAiJob.gate)
          Expanded(
            child: OutlinedButton(onPressed: r.resetCounts, child: Text(askodoxWords(te, 'లెక్క 0 నుంచి', 'Count from 0'))),
          ),
        if (job == AskodoxAiJob.gate) const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            key: const Key('askodoxCameraAiStop'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: AskodoxLook.inkOn(Theme.of(context).colorScheme.error)),
            onPressed: () => unawaited(_stop()),
            // ends the running job (owner 2026-12-20: no ఆపు; a running thing ends with ముగించు)
            child: Text(askodoxWords(te, 'ముగించు', 'Stop')),
          ),
        ),
      ]),
    ];
  }

  Future<void> _countInstead(String target) async {
    await _stop(say: false);
    if (!mounted) return;
    setState(() => _target = target);
    await _start();
  }

  String _speedLine(AskodoxAiRunner r, bool te) =>
      r.knownKmh == null ? askodoxWords(te, 'స్పీడ్ ఇంకా తెలియదు', 'Speed not known yet') : '${r.kmh.round()} km/h';

  /// The road as the back camera gives it, with what was found on it.
  Widget _roadView(AskodoxAiRunner r, bool te) => ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: AspectRatio(
          aspectRatio: 1.15,
          child: Stack(fit: StackFit.expand, children: [
            if (_roadJpeg case final jpeg?)
              FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: 480,
                  height: 480 / _roadAspect,
                  child: Stack(fit: StackFit.expand, children: [
                    Image.memory(jpeg, fit: BoxFit.fill, gaplessPlayback: true),
                    CustomPaint(painter: _BoxesPainter(r.things, null, const [])),
                  ]),
                ),
              )
            else
              ColoredBox(color: AskodoxLook.raised),
            PositionedDirectional(
              start: 12,
              top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: AskodoxLook.camBg, borderRadius: BorderRadius.circular(16)),
                child: Text(askodoxWords(te, 'ముందు రోడ్డు', 'Road ahead'),
                    style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      );

  /// What the eyes look like now: open, closed, not seen, or "I cannot check" (never "watching" when it is not).
  Widget _eyesCard(AskodoxAiRunner r, bool te) {
    final dead = DateTime.now().difference(_eyesAt) > const Duration(seconds: 6);
    final closed = dead ? null : r.drowsy.closed;
    final words = dead
        ? askodoxWords(te, 'చూడలేకపోతున్నాను. ముగించి మళ్ళీ మొదలుపెట్టండి.', 'I cannot check. Stop and start again.')
        : switch (closed) {
            true => askodoxWords(te, 'మూసి ఉన్నాయి', 'They are closed'),
            false => askodoxWords(te, 'తెరిచి ఉన్నాయి', 'They are open'),
            null => askodoxWords(te, 'కనిపించట్లేదు', 'I cannot see them'),
          };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(24), border: Border.all(color: AskodoxLook.line)),
      child: Row(children: [
        if (_faceJpeg case final jpeg?)
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.memory(jpeg, width: 88, height: 108, fit: BoxFit.cover, gaplessPlayback: true),
          )
        else
          Icon(Icons.visibility_outlined, size: 56, color: AskodoxLook.accentText),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'మీ కళ్ళు', 'Your eyes'), style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
            Text(words,
                key: const Key('askodoxCameraAiEyes'),
                style: TextStyle(
                    fontSize: 22,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: closed == false ? AskodoxLook.good : AskodoxLook.bad)),
          ]),
        ),
      ]),
    );
  }

  List<Widget> _numbers(AskodoxAiRunner r, bool te) {
    TextStyle big = Theme.of(context).textTheme.headlineSmall ?? const TextStyle(fontSize: 24);
    switch (r.settings.job) {
      case AskodoxAiJob.gate:
        if (r.gate == null) {
          return [
            Text(askodoxWords(te, 'దారి చూస్తున్నాను... కొన్ని కదిలాక లెక్క లైన్ పెడతాను.', 'Watching the path... I will add the counting line after a few things move.'))
          ];
        }
        final missing = askodoxAiMissing(r.out, r.back);
        return [
          Text('${askodoxWords(te, 'వెళ్ళినవి', 'Went out')}: ${r.out}   ${askodoxWords(te, 'వచ్చినవి', 'Came back')}: ${r.back}',
              key: const Key('askodoxCameraAiCounts'), style: big),
          if (missing > 0) Text(te ? 'ఇంకా రావాల్సినవి: $missing' : askodoxFill('Still out: {0}', [missing])),
          if (r.gate!.crowded) Text(askodoxAiLine(AskodoxAiLine.crowded, _lang)),
        ];
      case AskodoxAiJob.produce:
        return [
          for (final e in r.produce.entries)
            Text('${te ? askodoxCameraAiGradeName(e.key).$1 : askodoxCameraAiGradeName(e.key).$2}: ${te ? 'సుమారు' : askodoxWordsFor('about')} ${e.value}',
                style: big),
          if (r.produce.isEmpty) Text(askodoxWords(te, 'కుప్ప కనిపించట్లేదు', 'No heap seen yet')),
        ];
      case AskodoxAiJob.vehicle:
        if (r.settings.driver) return [_eyesCard(r, te), const SizedBox(height: 8), Text(_speedLine(r, te), style: big)];
        return [
          if (r.settings.both) ...[_eyesCard(r, te), const SizedBox(height: 8)],
          Text(_speedLine(r, te), style: big),
          Text(r.limitFromBoard
              ? '${askodoxWords(te, 'బోర్డు మీద లిమిట్', 'Board limit')}: ${r.limitNow}'
              : '${askodoxWords(te, 'మీరు పెట్టిన హద్దు', 'Your limit')}: ${r.limitNow}'),
          if (r.road.ttc != null) Text('${askodoxWords(te, 'ముందు బండి', 'Ahead')}: ${r.road.ttc!.toStringAsFixed(1)} s'),
          Text('${r.trip.km.toStringAsFixed(1)} km'),
        ];
      case AskodoxAiJob.home:
        return [
          Text(askodoxWords(te, 'వింటున్నాను, చూస్తున్నాను', 'Listening and watching'), style: big),
        ];
      case AskodoxAiJob.birth:
        final t = r.now;
        return [
          Text(r.pen.learning(t)
              ? (askodoxWords(te, 'మామూలు కదలిక నేర్చుకుంటున్నాను (2 గంటలు)', 'Learning the usual movements (2 hours)'))
              : (askodoxWords(te, 'చూస్తున్నాను', 'Watching')), style: big),
          Text('${askodoxWords(te, '10 నిమిషాల్లో కదలికలు', 'Movements in 10 minutes')}: ${r.pen.eventsNow(t)}'),
        ];
      case AskodoxAiJob.exercise:
        return [Text('${r.reps.count}', key: const Key('askodoxCameraAiReps'), style: big.copyWith(fontSize: 64))];
      case AskodoxAiJob.night:
        return const [];
    }
  }
}

Future<File> _temp(List<int> bytes) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/askodox_ai_${DateTime.now().microsecondsSinceEpoch}.jpg');
  return f.writeAsBytes(bytes, flush: true);
}

Future<void> _drop(File f) async {
  try {
    await f.delete();
  } catch (_) {}
}

class _BoxesPainter extends CustomPainter {
  _BoxesPainter(this.things, this.line, this.spots);
  final List<AskodoxAiThing> things;
  final dynamic line;
  final List<AskodoxAiSpot> spots;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = AskodoxLook.camInPlace;
    for (final t in things) {
      canvas.drawRect(Rect.fromLTRB(t.l * size.width, t.t * size.height, t.r * size.width, t.b * size.height), box);
    }
    final l = line;
    if (l != null) {
      canvas.drawLine(Offset(l.x1 * size.width, l.y1 * size.height), Offset(l.x2 * size.width, l.y2 * size.height),
          Paint()
            ..strokeWidth = 4
            ..color = AskodoxLook.accent);
    }
  }

  @override
  bool shouldRepaint(covariant _BoxesPainter old) => true;
}
