import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:camera/camera.dart' show CameraController, CameraPreview;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/push_registration.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../pos/data/pos_payment_alerts.dart' show AskodoxPaymentAlertsBridge;
import '../pos/data/pos_hardware.dart' show askodoxDecodeForScan, askodoxDecodeAllBarcodesPixels;
import '../pos/data/pos_repository.dart';
import '../shop_cameras/shop_cameras_logic.dart';
import '../shop_cameras/cam_sign_in.dart';
import '../shop_cameras/shop_cameras_screen.dart' show askodoxShopCamPrefsKey;
import 'screen_rest.dart';
import 'eyes_crypto.dart';
import 'eyes_dual.dart';
import 'eyes_dvr.dart';
import 'eyes_helper.dart';
import 'eyes_keep.dart';
import 'eyes_logic.dart';
import 'eyes_onvif.dart';
import 'eyes_people.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import 'eyes_plan.dart';
import 'eyes_plan_card.dart';
import 'eyes_clips.dart';
import 'eyes_recorder.dart';
import 'eyes_recordings.dart';
import 'eyes_budget.dart';
import 'eyes_rtsp.dart';
import 'eyes_counter.dart';
import 'eyes_runner.dart';
import 'eyes_session.dart';
import 'eyes_source.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import 'eyes_view.dart';
import 'eyes_vision.dart';
import 'eyes_widgets.dart';
import '../camera_ai/ai_runner.dart' show AskodoxAiNightCheck;
import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import '../camera_ai/ai_frames.dart' show AskodoxAiSquare, askodoxAiBytesSquare;
import '../camera_ai/ai_vision.dart' show AskodoxAiKind, AskodoxAiVision, askodoxAiModels, askodoxAiVisionChannel;
import '../../core/i18n/app_words.dart';
import '../../core/i18n/how_many.dart';
import '../../shared/widgets/teach_card.dart';

const _device = MethodChannel('com.askodox.app/device');

/// How many cameras this phone can watch live by day, from its memory (2 GB -> 1, 3-4 GB -> 2, more -> 4).
int askodoxEyesLiveCamsFor(int? totalMb) {
  if (totalMb == null || totalMb <= 0) return 2;
  if (totalMb <= 2600) return 1;
  if (totalMb <= 4600) return 2;
  return 4;
}

/// `?on=` values that open the camera phone's setup.
const askodoxEyesOnCamera = {'phone', 'oldPhone', 'dvr'};

/// Default place for camera [index] when the AI could not guess: the plan's places in order.
String askodoxEyesDefaultPlace(List<String> places, int index) =>
    places.isEmpty ? 'door' : places[index.clamp(0, places.length - 1)];

/// What the stand guide says and shows while the person places the phone (said aloud once per change).
String askodoxEyesStandLine(AskodoxEyesStand s, bool te) => switch (s) {
      AskodoxEyesStand.dark => askodoxWords(te, 'చాలా చీకటిగా ఉంది. లైట్ ఉన్న వైపు తిప్పండి, లేదా కెమెరా మీద ఏమైనా అడ్డు ఉందేమో చూడండి.', 'It is too dark. Turn it towards the light, or check nothing covers the camera.'),
      AskodoxEyesStand.bright => askodoxWords(te, 'చాలా వెలుగు వస్తోంది. ఎండ / ట్యూబ్ లైట్ నేరుగా కనిపించకుండా కొంచెం తిప్పండి.', 'Too much light. Turn it a little so the sun or tube light is not in the picture.'),
      AskodoxEyesStand.shaking => askodoxWords(te, 'ఫోన్ కదులుతోంది. స్టాండ్ మీద గానీ, గోడకి గానీ కదలకుండా పెట్టండి.', 'The phone is moving. Put it on a stand or against a wall so it stays still.'),
      AskodoxEyesStand.waiting => askodoxWords(te, 'కెమెరా తెరుస్తున్నాను...', 'Opening the camera...'),
      AskodoxEyesStand.ok => askodoxWords(te, 'బాగుంది. సరుకు దించే దారి మొత్తం, కాటా అంకెలు కనిపిస్తుంటే "ఇలా సరే" నొక్కండి.', 'Good. If the whole unloading path and the scale digits are in the picture, tap "This is fine".'),
    };

/// The CAMERA PHONE side: set up once (this phone's camera and / or a DVR, each camera's job, scale, birds per trip,
/// night), pair with the owner's phone, then run with the screen on.
class AskodoxEyesCameraPhone extends ConsumerStatefulWidget {
  const AskodoxEyesCameraPhone({super.key, required this.businessId, required this.plan, this.on = '', this.job = ''});
  final String businessId;

  /// From the one camera page: start the setup here ([askodoxEyesOnCamera]) with [job] given to the camera.
  final String on, job;
  final Map<String, Object?> plan;

  @override
  ConsumerState<AskodoxEyesCameraPhone> createState() => _AskodoxEyesCameraPhoneState();
}

enum _Step { dvr, onvif, rtsp, phoneCam, view, frontCam, helpers, password, planPick, plan, planEdit, planAsk, cams, spots, scale, perTrip, night, pair, run }

class _AskodoxEyesCameraPhoneState extends ConsumerState<AskodoxEyesCameraPhone> with WidgetsBindingObserver {
  // phase 3 F: the page's state lives in [_EyesHold], kept by the app-level session while watching, so leaving the
  // page does not stop it; the words' language and the repository are kept there too (closures of a page that was
  // left still use them)
  bool get _te => _h.te;
  AskodoxPosRepository get _repo => _h.repo;
  AskodoxEyesSession get _session => AskodoxEyesSession.instance;

  late final _EyesHold _h;
  late bool _other; // another business's camera eyes watch on this phone: this page does not hold the session
  final _pass = TextEditingController();
  final _onvifUserCtl = TextEditingController(text: 'admin');
  final _onvifPass = TextEditingController();
  String get _onvifUser => _onvifUserCtl.text.trim().isEmpty ? 'admin' : _onvifUserCtl.text.trim();
  // phase 3 H: RTSP cameras' sign-in (typed once, kept on this phone only) and a typed rtsp:// address
  final _rtspUserCtl = TextEditingController(text: 'admin');
  final _rtspPass = TextEditingController();
  final _rtspUrl = TextEditingController();

  List<Map<String, Object?>> get _places => [
        for (final p in (widget.plan['places'] is List ? widget.plan['places'] as List : const []))
          if (p is Map) Map<String, Object?>.from(p)
      ];
  List<String> get _placeKeys => [for (final p in _places) '${p['key']}'];
  String _placeName(String key) {
    for (final p in _places) {
      if (p['key'] == key) return '${_te ? p['te'] : askodoxInWords(p['en'])}';
    }
    return key;
  }

  /// Places a spot can watch here (from the plan: pieces dwell / occupy), e.g. a table, a chair, the sales scale.
  List<Map<String, Object?>> get _spotPlaces => [
        for (final p in _places)
          if (p['pieces'] is List &&
              ((p['pieces'] as List).contains('dwell') || (p['pieces'] as List).contains('occupy')))
            p
      ];

  List<Map<String, Object?>> _planList(String key) => [
        for (final t in (widget.plan[key] is List ? widget.plan[key] as List : const []))
          if (t is Map) Map<String, Object?>.from(t)
      ];

  /// Cameras the spots step goes through: every day camera that is on.
  List<AskodoxEyesCam> get _spotCams => [
        for (final c in _h._phone.cams)
          // after the plan card only the cameras that still need one empty look are shown, never all of them
          if (_h._planOn ? _h._planEmpty.contains(c.no) : c.on && c.place != 'night') c
      ];

  /// Children / patients, or a shop with trial / treatment rooms (owner 2026-12-22): no setup picture goes to an AI.
  bool get _noGuess => widget.plan['no_guess'] == true || widget.plan['private_rooms'] == true;

  String get _nightFrom => '${(widget.plan['night'] as Map?)?['from'] ?? '22:00'}';
  String get _nightTo => '${(widget.plan['night'] as Map?)?['to'] ?? '06:00'}';

  @override
  void initState() {
    super.initState();
    _other = _session.other(widget.businessId);
    _h = _session.holdFor(widget.businessId, _EyesHold.new);
    _h.repo = ref.read(askodoxPosRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
    AskodoxEyeBarWords.takeAsks('/pos/:id/camera-eyes', _planSaid);
    _session.changes.addListener(_changed);
    if (_watching) {
      // shown again while watching: the same run, the same notes; the typed sign-ins come back too
      _pass.text = _h.passText;
      _onvifUserCtl.text = _h.onvifUserText;
      _onvifPass.text = _h.onvifPassText;
      _rtspUserCtl.text = _h.rtspUserText;
      _rtspPass.text = _h.rtspPassText;
      _rtspUrl.text = _h.rtspUrlText;
      _h._step = _Step.run;
      if (widget.job.isNotEmpty) {
        _h._note = askodoxWords(_h.te, 'ఈ ఫోన్ ఇప్పుడు చూస్తోంది. కొత్త పని ఇవ్వాలంటే ముందు ముగించు నొక్కి, కెమెరా పేజీలో మళ్ళీ చెప్పండి.',
            'This phone is watching now. To give it a new job, tap Stop first, then say it again on the camera page.');
      }
      _bindSession();
      _session.showing(true);
      unawaited(_screenRun());
      _stillPlan();
    } else {
      unawaited(_load());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _h.te = Localizations.localeOf(context).languageCode == 'te';
  }

  bool get _watching => !_other && _h._runner != null;

  void _changed() {
    if (mounted) super.setState(() {});
  }

  /// A page that was left (its state still watching) changes the shown page through the session.
  @override
  void setState(VoidCallback fn) {
    if (mounted) {
      super.setState(fn);
    } else {
      fn();
    }
    if (!mounted) _session.changes.value++;
  }

  /// The session can stop / pause / resume this run from anywhere (sign-out, another camera screen).
  void _bindSession() {
    if (_other) return;
    _session.bind(stop: _stop, pause: _pauseOwn, resume: _resumeOwn);
    _session.set(running: _h._runner != null, ownCamera: _h._runner != null && _ownPhoneOn);
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseAsks('/pos/:id/camera-eyes', _planSaid);
    WidgetsBinding.instance.removeObserver(this);
    _session.changes.removeListener(_changed);
    _h._stillTick?.cancel();
    _h._stillTick = null;
    _h._standTick?.cancel();
    _pass.dispose();
    _onvifPass.dispose();
    _onvifUserCtl.dispose();
    final rtspUser = _rtspUserCtl.text, rtspPass = _rtspPass.text, rtspUrl = _rtspUrl.text;
    _rtspUserCtl.dispose();
    _rtspPass.dispose();
    _rtspUrl.dispose();
    if (_watching) {
      // left while watching (phase 3 F): everything keeps running; the window is no longer dimmed, and the screen
      // stays on only when the keep service does not hold the camera
      _h.passText = _pass.text;
      _h.onvifUserText = _onvifUserCtl.text;
      _h.onvifPassText = _onvifPass.text;
      _h.rtspUserText = rtspUser;
      _h.rtspPassText = rtspPass;
      _h.rtspUrlText = rtspUrl;
      _session.showing(false);
      unawaited(_screenRun());
      super.dispose();
      return;
    }
    if (!_other) _session.showing(false);
    unawaited(_h._keep.stop());
    _h._refresh?.cancel();
    unawaited(_h._runner?.stop());
    _onvifStop();
    unawaited(_h._reader?.close());
    _h._dvr?.close();
    _h._recorder?.stop();
    unawaited(_h._phoneCam?.stop());
    unawaited(_h._frontCam?.stop());
    unawaited(_h._dualPhone?.stop());
    _h._helperClient?.close();
    unawaited(_screen(false));
    // not watching: the next page starts from the saved setup, as before
    if (identical(_session.hold, _h)) _session.drop();
    super.dispose();
  }

  // the hold, not the page: it goes on watching when the page is left
  Future<void> _screen(bool on) => on ? AskodoxScreenRest.instance.watch(_h) : AskodoxScreenRest.instance.stop(_h);

  /// While watching: with the keep service the screen may go dark (still dimmed while it shows); without it the
  /// screen stays on, as before.
  Future<void> _screenRun() async {
    // five minutes of light after every touch (owner 2026-12-28); the whole window is dimmed only while the camera eyes page
    // shows (phase 3 F)
    final plan = askodoxEyesKeepPlan(_h._keep.on);
    await AskodoxScreenRest.instance.watch(_h, keepOn: plan.keepScreenOn, dim: _session.shown ? plan.dim : null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _h._life = state;
    if (state == AppLifecycleState.resumed) {
      unawaited(_batteryCheck());
      if (_h._runner != null && _h._dual.keep && !_h._keep.on && _ownPhoneOn) unawaited(_keepStart());
    }
    _stillPlan();
  }

  bool get _ownPhoneOn => _h._phone.cams.any((c) => c.on && askodoxEyesIsOwnPhone(c.no));

  /// Start the screen-off service (only with the page in front: Android allows a camera service only then).
  Future<void> _keepStart() async {
    if (_h._life != AppLifecycleState.resumed) return;
    await _h._keep.start(_te);
    _h._lastKeepRenew = DateTime.now();
    await _screenRun();
    setState(() {});
  }

  /// The run card's small picture from a native side: every 2 s, only while the page shows and the picture is on.
  void _stillPlan() {
    final want = mounted &&
        _h._runner != null &&
        _h._local.preview &&
        _h._life == AppLifecycleState.resumed &&
        _h._dualPhone != null &&
        _previewCtrl == null;
    if (!want) {
      _h._stillTick?.cancel();
      _h._stillTick = null;
      return;
    }
    _h._stillTick ??= Timer.periodic(const Duration(seconds: 2), (_) async {
      final d = _h._dualPhone;
      if (d == null) return;
      final pic = await d.back.colorPicture(outW: 240) ?? await d.front.colorPicture(outW: 240);
      if (pic != null && mounted) setState(() => _h._still = Uint8List.fromList(pic));
    });
  }

  Future<void> _batteryCheck() async {
    if (!_h._dual.keep || !_h._usePhone && !_h._useFront) return;
    try {
      final st = await AskodoxPaymentAlertsBridge().status();
      _h._batteryFree = st['batteryUnrestricted'] == true ? true : (st['batteryUnrestricted'] == false ? false : null);
    } catch (_) {
      _h._batteryFree = null;
    }
    setState(() {});
  }

  /// Owner 2026-12-20 (no ఆపు): the answers are అవును / సరిచెయ్యి / కాదు. కాదు is the short "not now"; the third
  /// కాదు in a row on [prefs] becomes the old long quiet ('stop': not asked again on this phone). Returns the answer
  /// to keep and the count of కాదు in a row to write with it.
  Future<(String, int)> _thirdNo(String prefs, String answer) async {
    if (answer != 'no') return (answer, 0);
    final raw = await askodoxEyesRead(prefs, widget.businessId);
    final nos = (int.tryParse('${raw['nos'] ?? ''}') ?? 0) + 1;
    return (nos >= 3 ? 'stop' : 'no', nos);
  }

  /// yes = open Android's battery page; no = not for 7 days (the third no in a row = not on this phone again).
  Future<void> _batteryAnswer(String answer) async {
    final (kept, nos) = await _thirdNo(AskodoxEyesBatteryAsk.prefs, answer);
    _h._batteryAsk = AskodoxEyesBatteryAsk(answer: kept, at: DateTime.now());
    await askodoxEyesWrite(
        AskodoxEyesBatteryAsk.prefs, widget.businessId, {..._h._batteryAsk.toJson(), if (nos > 0) 'nos': nos});
    if (!mounted) return;
    if (answer == 'yes') await AskodoxPaymentAlertsBridge().openBatterySettings();
    setState(() {});
  }

  /// Phase 3 "too many cameras": yes = switch off the proposed (least important) cameras and start again; no = quiet
  /// today (the third no in a row = never ask on this phone).
  Future<void> _tooManyAnswer(String answer, List<AskodoxEyesCam> off) async {
    final (kept, noCount) = await _thirdNo(AskodoxEyesTooManyAsk.prefs, answer);
    _h._tooManyAsk = AskodoxEyesTooManyAsk(answer: kept, at: _h._runner?.ist ?? DateTime.now());
    await askodoxEyesWrite(AskodoxEyesTooManyAsk.prefs, widget.businessId,
        {..._h._tooManyAsk.toJson(), if (noCount > 0) 'nos': noCount});
    if (answer == 'yes' && off.isNotEmpty) {
      final nos = {for (final c in off) c.no};
      final running = _h._runner != null;
      if (running) await _stop();
      await _savePhone(_h._phone.copyWith(cams: [for (final c in _h._phone.cams) nos.contains(c.no) ? c.copyWith(on: false) : c]));
      if (running) await _start();
    }
    setState(() {});
  }

  /// "Too many cameras" సరిచెయ్యి: watching stops and the camera cards open at the first proposed camera, where
  /// each camera is kept (అవును) or switched off (కాదు); Start on the run card watches again.
  Future<void> _tooManyEdit(List<AskodoxEyesCam> off) async {
    if (_h._runner != null) await _stop();
    if (!mounted) return;
    _toCams(startNo: off.firstOrNull?.no);
  }

  /// The "too many cameras" ask for the run card, or null.
  Widget? _tooManyCard(bool te) {
    final runner = _h._runner;
    if (runner == null || !_h._tooManyAsk.show(runner.ist)) return null;
    final slow = runner.slowCams;
    if (slow.isEmpty) {
      final pool = runner.poolCams.length, gap = askodoxEyesPoolGapS(pool);
      if (gap <= 3) return null;
      return Text(
          te
              ? '$pool కెమెరాలు: ఒక్కోటి సుమారు ప్రతి ${gap.round()} సెకన్లకు ఒకసారి చూస్తుంది (ముఖ్యమైనవి తరచుగా).'
              : askodoxFill('{0} cameras: each is looked at about every {1} s (the important ones more often).', [pool, gap.round()]),
          key: const ValueKey('askodoxEyesPoolGap'),
          style: TextStyle(color: AskodoxLook.muted));
    }
    final off = askodoxEyesOffProposal(runner.poolCams);
    final gap = [for (final c in slow) runner.gapSeconds(c.no)].fold<int>(0, (a, b) => b > a ? b : a);
    final line = askodoxEyesTooManyLine(
        slow: [for (final c in slow) c.label(te)], off: [for (final c in off) c.label(te)], gapS: gap, lang: te ? 'te' : 'en');
    if (off.isEmpty) {
      return Text(line, key: const ValueKey('askodoxEyesTooMany'), style: TextStyle(color: AskodoxLook.warnStrong));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesTooManyAsk'),
        te: te,
        title: askodoxWords(te, 'కెమెరాలు ఎక్కువ', 'Too many cameras'),
        line: line,
        yes: () => _tooManyAnswer('yes', off),
        // సరిచెయ్యి = the person picks which cameras stay on: the camera cards open at the first proposed one
        edit: () => unawaited(_tooManyEdit(off)),
        no: () => _tooManyAnswer('no', off),
      ),
    );
  }

  /// Back / front / both (the person's choice). Cameras 0 and 20 on / off, night with them; while watching it
  /// starts again with the new choice. Front / both before the front camera is set up: set it up first.
  Future<void> _chooseSide(String side) async {
    final hasFront = _h._phone.cams.any((c) => c.no == askodoxEyesFrontCam);
    if (side != 'back' && !hasFront) {
      _h._pendingSide = side;
      await _openFrontCam(fromRun: true);
      return;
    }
    final running = _h._runner != null;
    if (running) await _stop();
    await _setSide(side);
    if (running) await _start();
    setState(() {});
  }

  Future<void> _setSide(String side) async {
    final back = side != 'front', front = side != 'back';
    await _savePhone(_h._phone.copyWith(cams: [
      for (final c in _h._phone.cams)
        c.no == askodoxEyesPhoneCam
            ? c.copyWith(on: back, night: _h._nightOn && back)
            : (c.no == askodoxEyesFrontCam ? c.copyWith(on: front, night: _h._nightOn && front) : c)
    ]));
  }

  Future<void> _setLocal(AskodoxEyesLocal l) async {
    final lightWentOff = _h._local.light == 'auto' && l.light == 'off';
    _h._local = l;
    await _saveDual();
    if (lightWentOff) await _h._dualPhone?.lightOff();
    _stillPlan();
    if (!_h._local.preview) _h._still = null;
    setState(() {});
  }

  Future<void> _load() async {
    _h._phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, widget.businessId));
    final maxKg = double.tryParse('${widget.plan['scale_max_kg'] ?? ''}');
    if (maxKg != null && maxKg != _h._phone.scaleMaxKg) _h._phone = _h._phone.copyWith(scaleMaxKg: maxKg);
    final cam = await askodoxEyesRead(askodoxShopCamPrefsKey, widget.businessId);
    _h._host = '${cam['host'] ?? ''}';
    _h._user = '${cam['user'] ?? 'admin'}';
    _pass.text = '${cam['password'] ?? ''}';
    _h._custom = '${cam['custom'] ?? ''}';
    final b = '${cam['brand'] ?? ''}';
    if (askodoxCamBrands.contains(b)) _h._brand = b;
    final key = await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId);
    _h._key = '${key['key'] ?? ''}';
    _h._kid = '${key['kid'] ?? ''}';
    _h._nightOn = _h._phone.cams.isEmpty
        ? (_places.where((p) => p['key'] == 'night').firstOrNull?['night_default'] == true)
        : _h._phone.cams.any((c) => c.night);
    _h._onvif = AskodoxOnvifSource.list((await askodoxEyesRead(askodoxEyesOnvifPrefs, widget.businessId))['sources']);
    _h._rtsp = AskodoxRtspSource.list((await askodoxEyesRead(askodoxEyesRtspPrefs, widget.businessId))['sources']);
    _h._peopleAnswer = '${(await askodoxEyesRead(askodoxEyesPeopleAskPrefs, widget.businessId))['answer'] ?? ''}';
    _h._crowdAnswer = '${(await askodoxEyesRead(askodoxEyesCrowdAskPrefs, widget.businessId))['answer'] ?? ''}';
    _h._eventAi = Map<String, Object?>.from(await askodoxEyesRead(askodoxEyesEventAiPrefs, widget.businessId));
    // the DVR address is needed only when DVR channels are set up (phone, old phones and IP cameras run without it)
    final needsDvr = _h._phone.cams.any((c) => c.no >= 1 && c.no <= 16);
    _h._usePhone = _h._phone.cams.any((c) => c.no == askodoxEyesPhoneCam);
    _h._useFront = _h._phone.cams.any((c) => c.no == askodoxEyesFrontCam);
    final dual = await askodoxEyesRead(askodoxEyesDualPrefs, widget.businessId);
    _h._backShape = _shapeFrom(dual['back']);
    _h._frontShape = _shapeFrom(dual['front']);
    _h._togetherFailedAt = DateTime.tryParse('${dual['failed_at'] ?? ''}');
    _h._local = AskodoxEyesLocal.from(dual);
    _h._batteryAsk = AskodoxEyesBatteryAsk.from(await askodoxEyesRead(AskodoxEyesBatteryAsk.prefs, widget.businessId));
    _h._tooManyAsk = AskodoxEyesTooManyAsk.from(await askodoxEyesRead(AskodoxEyesTooManyAsk.prefs, widget.businessId));
    _h._dual = await askodoxEyesDualSupport();
    unawaited(_batteryCheck());
    if (_h._phone.registered && _h._phone.cams.isNotEmpty && _h._key.isNotEmpty && (_h._host.isNotEmpty || !needsDvr) && !askodoxEyesOnCamera.contains(widget.on)) {
      _h._step = _Step.run;
    } else if (_h._host.isEmpty && widget.on != 'phone' && widget.on != 'oldPhone') {
      unawaited(_scan());
    } else {
      _h._step = _Step.dvr;
    }
    if (_h._phone.cams.isEmpty) {
      try {
        final raw = await _device.invokeMethod<Map>('deviceHealth');
        _h._phone = _h._phone.copyWith(liveCams: askodoxEyesLiveCamsFor(int.tryParse('${raw?['deviceTotalMb']}')));
      } catch (_) {}
    }
    setState(() {});
    // the one camera page already asked which camera (owner 2026-12-25): start there
    if (widget.on == 'phone') {
      unawaited(_openPhoneCam());
    } else if (widget.on == 'oldPhone') {
      unawaited(_toHelpers());
    }
  }

  static AskodoxEyesLensShape? _shapeFrom(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}', w = int.tryParse('${raw['w']}') ?? 0, h = int.tryParse('${raw['h']}') ?? 0;
    return id.isEmpty || w <= 0 || h <= 0 ? null : (id: id, w: w, h: h);
  }

  static AskodoxEyesLensShape? _shapeOf(AskodoxEyesPhoneCamera? cam) {
    final size = cam?.size;
    if (cam == null || size == null || cam.id.isEmpty) return null;
    return (id: cam.id, w: size.$1, h: size.$2);
  }

  /// The two lenses' ids and picture sizes (so both-at-once sees the same picture as setup) and when both-at-once
  /// last failed on this phone.
  Future<void> _saveDual() => askodoxEyesWrite(askodoxEyesDualPrefs, widget.businessId, {
        ..._h._local.toJson(),
        if (_h._backShape != null) 'back': {'id': _h._backShape!.id, 'w': _h._backShape!.w, 'h': _h._backShape!.h},
        if (_h._frontShape != null) 'front': {'id': _h._frontShape!.id, 'w': _h._frontShape!.w, 'h': _h._frontShape!.h},
        if (_h._togetherFailedAt != null) 'failed_at': _h._togetherFailedAt!.toIso8601String(),
      });

  Future<void> _saveDvr() async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, Object?> all;
    try {
      final raw = jsonDecode(prefs.getString(askodoxShopCamPrefsKey) ?? '{}');
      all = raw is Map ? Map<String, Object?>.from(raw) : {};
    } catch (_) {
      all = {};
    }
    all[widget.businessId] = {'host': _h._host, 'user': _h._user, 'password': _pass.text, 'custom': _h._custom, 'brand': _h._brand};
    await prefs.setString(askodoxShopCamPrefsKey, jsonEncode(all));
  }

  Future<void> _savePhone(AskodoxEyesPhone p) async {
    // while running, the runner saves its own copy (new seq); the old-phone links and recording days are the
    // screen's to change, so keep the screen's latest
    if (_h._runner != null) p = p.copyWith(helpers: _h._phone.helpers, recordDays: _h._phone.recordDays);
    _h._phone = p;
    await askodoxEyesWrite(askodoxEyesPhonePrefs, widget.businessId, p.toJson());
  }

  AskodoxEyesDvr _newDvr() {
    _h._dvr?.close();
    return _h._dvr = AskodoxEyesDvr(brand: _h._brand, host: _h._host, user: _h._user, password: _pass.text, custom: _h._custom);
  }

  // ---------------------------------------------------------------------------------------------- DVR

  Future<void> _scan() async {
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'షాప్ Wi-Fi లో DVR వెతుకుతున్నాను...', 'Looking for the DVR on the shop Wi-Fi...');
    });
    final found = await askodoxEyesScan();
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._found = found;
      if (found.isNotEmpty) {
        _h._host = found.first.host;
        _h._brand = found.first.brand;
        _h._note = '';
      } else {
        _h._note = askodoxWords(_te, 'DVR దొరకలేదు. పర్వాలేదు, ఈ ఫోన్ కెమెరాతోనే చూస్తాను. (DVR ఉంటే: ఈ ఫోన్ అదే Wi-Fi లో ఉండాలి.)', 'No DVR found. No problem, this phone\'s own camera will watch. (With a DVR: this phone must be on its Wi-Fi.)');
      }
    });
    if (found.isEmpty && _h._step == _Step.dvr) {
      // No DVR: IP cameras (ONVIF) answer a quick Wi-Fi question; with none, the phone's own camera is the base.
      final ip = await _findOnvif(quick: true);
      if (!mounted || _h._step != _Step.dvr) return;
      if (ip) {
        setState(() {
          _h._step = _Step.onvif;
          _h._note = '';
        });
        return;
      }
      // phase 3 H: cameras that only speak RTSP (port 554)
      final rtsp = await _findRtsp();
      if (!mounted || _h._step != _Step.dvr) return;
      if (rtsp) {
        setState(() {
          _h._step = _Step.rtsp;
          _h._note = '';
        });
      } else {
        unawaited(_openPhoneCam());
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- ONVIF IP cameras

  /// Looks for ONVIF devices on this phone's Wi-Fi: the quick discovery question, or ([quick] false) also a
  /// direct ask on every address. True when at least one was found.
  Future<bool> _findOnvif({bool quick = false}) async {
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'IP కెమెరాలు (ONVIF) వెతుకుతున్నాను...', 'Looking for IP cameras (ONVIF)...');
    });
    final own = await askodoxEyesOwnAddress();
    final found = own == null ? const <AskodoxOnvifFound>[] : await (quick ? askodoxOnvifDiscover(own) : askodoxOnvifFind(own));
    if (!mounted) return false;
    setState(() {
      _h._busy = false;
      _h._note = '';
      _h._onvifLooked = true;
      // devices not added yet first
      _h._onvifFound = [
        ...found.where((f) => !_h._onvif.any((s) => s.host == f.host)),
        ...found.where((f) => _h._onvif.any((s) => s.host == f.host)),
      ];
      _h._onvifAt = 0;
      _onvifKeepSignIn();
    });
    return found.isNotEmpty;
  }

  void _onvifKeepSignIn() {
    final f = _h._onvifFound.elementAtOrNull(_h._onvifAt);
    final kept = f == null ? null : _h._onvif.where((s) => s.host == f.host).firstOrNull;
    if (kept != null) {
      _onvifUserCtl.text = kept.user;
      _onvifPass.text = kept.password;
    }
  }

  void _openOnvif() {
    setState(() => _h._step = _Step.onvif);
    if (_h._onvifFound.isEmpty) unawaited(_findOnvif());
  }

  /// Signs in to one device ONCE with [user] / [password] (the first refusal stops: cameras lock after wrong tries),
  /// keeps it, and takes a picture of each channel (up to 16). Null when added, else why not.
  Future<AskodoxOnvifState?> _addOnvif(AskodoxOnvifFound f, String user, String password) async {
    final client = AskodoxOnvifClient(service: f.service, user: user, password: password);
    final channels = await client.channels();
    final state = client.state;
    client.close();
    // phase 3 H: channels with no snapshot address are read through their RTSP stream (next release)
    final streamed = client.streams.isEmpty ? false : await _addOnvifStreams(f, user, password, client.streams);
    if (channels.isEmpty) {
      if (streamed) return null;
      return state == AskodoxOnvifState.ok ? AskodoxOnvifState.notOnvif : state;
    }
    // phase 3: its events / PTZ addresses and channel tokens are kept too (read in the same sign-in)
    final src = AskodoxOnvifSource(
            service: f.service,
            user: user,
            password: password,
            name: f.name.isNotEmpty ? f.name : f.hardware,
            uris: channels)
        .withDetails(client);
    final list = [..._h._onvif];
    var i = list.indexWhere((s) => s.host == src.host);
    if (i < 0) {
      if (list.length >= 8) return AskodoxOnvifState.unreachable;
      list.add(src);
      i = list.length - 1;
    } else {
      list[i] = src;
    }
    for (final at in channels.values) {
      await askodoxCamForgetWay(Uri.tryParse(at.$1)); // signed in by hand just now
      await askodoxCamForgetWay(Uri.tryParse(at.$2));
    }
    final dvr = AskodoxEyesDvr(brand: 'onvif', host: src.host, user: user, password: password, uris: channels);
    final pics = <int, List<int>>{};
    for (final ch in (channels.keys.toList()..sort()).take(16)) {
      final p = await dvr.picture(ch, sub: false);
      if (p != null) pics[askodoxOnvifCam(i, ch)] = p;
      if (dvr.state == AskodoxEyesDvrState.wrongPassword) break;
    }
    dvr.close();
    if (pics.isEmpty) {
      return dvr.state == AskodoxEyesDvrState.wrongPassword ? AskodoxOnvifState.wrongPassword : AskodoxOnvifState.notOnvif;
    }
    _h._onvif = list;
    await askodoxEyesWrite(
        askodoxEyesOnvifPrefs, widget.businessId, {'sources': [for (final s in list) s.toJson()]});
    _h._pictures.removeWhere((k, _) => askodoxEyesIsOnvif(k) && (k - 1000) ~/ 100 == i);
    _h._pictures.addAll(pics);
    _h._onvifFresh.add(i);
    return null;
  }

  /// An ONVIF device's channels that give only an RTSP stream: kept as an RTSP source (the device's own addresses,
  /// the same sign-in), one picture each. True when at least one gave a picture.
  Future<bool> _addOnvifStreams(AskodoxOnvifFound f, String user, String password, Map<int, String> streams) async {
    var src = AskodoxRtspSource(
        brand: AskodoxRtspBrand.generic,
        host: Uri.tryParse(f.service)?.host ?? '',
        user: user,
        password: password,
        name: f.name.isNotEmpty ? f.name : f.hardware,
        uris: Map.of(streams));
    final pics = <int, List<int>>{};
    for (final ch in (streams.keys.toList()..sort()).take(16)) {
      final (p, why) = await askodoxRtspPreview(src, ch);
      if (p != null) pics[ch] = p;
      if (why == AskodoxRtspTrouble.wrongPassword || why == AskodoxRtspTrouble.newVersion) {
        if (why == AskodoxRtspTrouble.newVersion && mounted) {
          setState(() => _h._note = askodoxRtspTroubleWords(why, _te ? 'te' : 'en'));
        }
        break;
      }
    }
    if (pics.isEmpty) return false;
    src = src.withChannels(pics.keys.toList()..sort());
    final list = [..._h._rtsp];
    var i = list.indexWhere((s) => s.host == src.host && s.uris.isNotEmpty);
    if (i < 0) {
      if (list.length >= 8) return false;
      list.add(src);
      i = list.length - 1;
    } else {
      list[i] = src;
    }
    _h._rtsp = list;
    await askodoxEyesWrite(askodoxEyesRtspPrefs, widget.businessId, {'sources': [for (final s in list) s.toJson()]});
    _h._pictures.removeWhere((k, _) => askodoxRtspSplit(k)?.$1 == i);
    for (final e in pics.entries) {
      _h._pictures[askodoxRtspCam(i, e.key)] = e.value;
    }
    _h._rtspFresh.add(i);
    return true;
  }

  /// "Look at the cameras" on the ONVIF card: this device first, then every other one found with the same sign-in
  /// (most shops use one password for all; each device is asked only once).
  Future<void> _tryOnvif() async {
    final f = _h._onvifFound.elementAtOrNull(_h._onvifAt);
    if (f == null) return;
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'IP కెమెరా చూస్తున్నాను...', 'Looking at the IP camera...');
    });
    final why = await _addOnvif(f, _onvifUser, _onvifPass.text);
    if (!mounted) return;
    if (why != null) {
      setState(() {
        _h._busy = false;
        _h._note = switch (why) {
          AskodoxOnvifState.wrongPassword => askodoxWords(_te, 'ONVIF యూజర్ / పాస్‌వర్డ్ సరిపోలేదు. ఒక్కసారే ప్రయత్నించాను (కెమెరా లాక్ అవ్వకుండా). చాలా కెమెరాల్లో ONVIF కి వేరే యూజర్ ఉంటుంది: సరిచూసి మళ్ళీ నొక్కండి.', 'ONVIF user / password did not match. I tried only once (so the camera does not lock). Many cameras have a separate ONVIF user: check it and tap again.'),
          AskodoxOnvifState.unreachable => askodoxWords(_te, 'కెమెరా జవాబు ఇవ్వలేదు (లేదా ఇప్పటికే 8 IP కెమెరాలు ఉన్నాయి). Wi-Fi చూడండి.', 'The camera did not answer (or 8 IP cameras are already added). Check the Wi-Fi.'),
          _ => askodoxWords(_te, 'ఈ పరికరం ఫోటో ఇవ్వలేదు. వేరేది ఎంచుకోండి.', 'This device gave no picture. Pick another.'),
        };
      });
      return;
    }
    // the same sign-in on the other devices found (once each, never twice)
    final skipped = <String>[];
    for (final o in _h._onvifFound) {
      if (o.host == f.host || _h._onvif.any((s) => s.host == o.host)) continue;
      if (await _addOnvif(o, _onvifUser, _onvifPass.text) != null) skipped.add(o.name.isEmpty ? o.host : o.name);
      if (!mounted) return;
    }
    final added = _h._pictures.keys.where(askodoxEyesIsOnvif).length;
    if (skipped.isEmpty) {
      setState(() {
        _h._busy = false;
        _h._note = '';
      });
      await _toHelpers();
      return;
    }
    // some devices have another password: ask for those, or go on with what there is ("no")
    setState(() {
      _h._busy = false;
      _h._onvifAt = _h._onvifFound.indexWhere((o) => !_h._onvif.any((s) => s.host == o.host));
      if (_h._onvifAt < 0) _h._onvifAt = 0;
      _onvifPass.clear();
      _h._note = _te
          ? '$added IP కెమెరాలు కలిశాయి. ${skipped.join(', ')} కి వేరే పాస్‌వర్డ్ ఉంది: పెట్టండి, లేదా "వీటితో ముందుకు" నొక్కండి.'
          : askodoxFill('{0} IP cameras added. {1} has another password: type it, or tap "Go on with these".', [added, skipped.join(', ')]);
    });
  }

  /// The message for the shop's camera installer when no ONVIF device answers (copied; the person sends it).
  String get _installerNote => askodoxWords(_te, 'నమస్తే, మా షాప్ కెమెరాల్లో ONVIF ఆన్ చేసి, ONVIF కోసం ఒక యూజర్ (పేరు, పాస్‌వర్డ్) పెట్టగలరా? ASKODOX యాప్ కెమెరాలు చదవడానికి కావాలి.', 'Hi, could you turn on ONVIF on our shop cameras and add an ONVIF user (name and password)? The ASKODOX app needs it to read the cameras.');

  // ---------------------------------------------------------------------------------------------- phone camera

  Future<void> _openPhoneCam() async {
    setState(() {
      _h._step = _Step.phoneCam;
      _h._stand = AskodoxEyesStand.waiting;
      _h._standBefore = null;
    });
    final cam = _h._phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1);
    final ok = await cam.start();
    if (!mounted) return;
    if (!ok) {
      setState(() => _h._note = askodoxWords(_te, 'కెమెరా తెరవలేకపోయాను. ASKODOX కి కెమెరా అనుమతి ఇచ్చారా? (Settings → Apps → ASKODOX → Camera)', 'Could not open the camera. Did ASKODOX get camera permission? (Settings → Apps → ASKODOX → Camera)'));
      return;
    }
    _h._note = '';
    _h._standTick?.cancel();
    _h._standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
    setState(() {});
  }

  void _standLook() {
    final front = _h._step == _Step.frontCam;
    final grey = (front ? _h._frontCam : _h._phoneCam)?.grey(askodoxEyesGridW, askodoxEyesGridH);
    if (grey == null || !mounted) return;
    final hint = askodoxEyesStandHint(grey, _h._standBefore);
    _h._standBefore = grey;
    if (hint == _h._stand) return;
    setState(() => _h._stand = hint);
    // tell AND show: the same line is spoken once each time it changes (the front card says its own line)
    if (hint == AskodoxEyesStand.waiting) return;
    if (front && hint == AskodoxEyesStand.ok) {
      _sayFront();
      return;
    }
    _say(askodoxEyesStandLine(hint, _te));
  }

  void _say(String line) =>
      unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _te ? 'te' : 'en').catchError((_) {}));

  /// The phone is placed: its picture becomes camera 0 (with any DVR cameras already set up after it).
  Future<void> _phonePlaced() async {
    _h._standTick?.cancel();
    setState(() => _h._busy = true);
    final pic = await _h._phoneCam?.picture(sub: false);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _h._busy = false;
        _h._note = askodoxWords(_te, 'కెమెరా నుండి ఫోటో రాలేదు. మళ్ళీ ప్రయత్నించండి.', 'No picture from the camera. Try again.');
      });
      return;
    }
    _h._usePhone = true;
    _h._pictures
      ..remove(askodoxEyesPhoneCam)
      ..[askodoxEyesPhoneCam] = pic;
    _h._backShape = _shapeOf(_h._phoneCam) ?? _h._backShape;
    await _saveDual();
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = '';
    });
    // a new place: nothing of an earlier one counts, not even a look still on its way
    _h._viewJob = null;
    _h._viewTurn++;
    _h._viewWatch = AskodoxEyesViewWatch();
    _h._viewShow = false;
    _h._viewLooking = false;
    _h._viewNote = '';
    _h._view = null;
    if (_noGuess || _viewJobs.isEmpty) return _viewKeep(pic: pic);
    setState(() => _h._step = _Step.view);
    _h._standTick = Timer.periodic(const Duration(seconds: 1), (_) => _viewTick());
    await _viewLook(first: pic);
  }

  // ---------------------------------------------------------------------------------------------- the view talk

  /// The work this phone was given: said while standing it, else from the one camera page.
  String get _job => _h._viewJob ?? widget.job;

  /// Works a fixed camera does by itself (a shelf or a photo job has its own page).
  List<AskodoxEyesPlanOption> get _viewJobs =>
      [for (final o in _planOptions) if (o.runs == 'eyes' && !askodoxEyesPlanLocked(o, _shopPlan)) o];
  AskodoxEyesPlanOption? get _viewWant => _viewJobs.where((o) => o.key == _job).firstOrNull;

  /// One picture, faces blurred on this phone -> what is seen from here (owner 2026-12-25). A picture that could not be
  /// made safe never leaves; whatever goes wrong, the setup can go on.
  Future<void> _viewLook({List<int>? first}) async {
    if (_h._viewLooking || _h._step != _Step.view) return;
    final turn = _h._viewTurn;
    setState(() {
      _h._viewLooking = true;
      _h._viewNote = '';
    });
    _h._viewWatch.looked(_h._phoneCam?.grey(askodoxEyesGridW, askodoxEyesGridH), DateTime.now());
    final want = _viewWant;
    AskodoxEyesView? view;
    var note = askodoxWords(_te, 'ఇప్పుడు చూడలేకపోయాను. ఇలాగే ముందుకు వెళ్ళనా?', 'I could not look just now. Shall I go on like this?');
    try {
      final pic = first ?? await _h._phoneCam?.picture(sub: false);
      final safe = pic == null ? null : await askodoxEyesBlurForGuess(pic);
      if (safe != null && turn == _h._viewTurn) {
        view = AskodoxEyesView.from(await _repo.eyesViewLook(widget.businessId, base64Encode(safe), want: want?.key ?? ''));
      }
    } on AskodoxPosException catch (e) {
      if (e.code == 'daily_cap') {
        note = askodoxWords(_te, 'ఈ రోజుకి చూసే పరిమితి అయిపోయింది. ఇలాగే ముందుకు వెళ్ళనా?', "Today's limit for looking at cameras is reached. Shall I go on like this?");
      }
    } catch (_) {}
    if (turn != _h._viewTurn) return; // the phone was stood again, or the setup went on: this answer is of another place
    if (!mounted || _h._step != _Step.view) {
      _h._viewLooking = false;
      return;
    }
    final other = _viewWant?.key != want?.key; // another work was chosen while this look was on its way
    setState(() {
      _h._viewLooking = false;
      _h._note = '';
      _h._viewNote = view == null && !other ? note : '';
      if (!other) _h._view = view ?? _h._view;
    });
    if (other) return unawaited(_viewLook());
    if (view != null) _say(askodoxEyesViewSay(view, _te, job: want == null ? '' : (_te ? want.te : askodoxInWords(want.en))));
  }

  void _viewTick() {
    if (!mounted || _h._step != _Step.view || _h._viewLooking || _h._view?.fits == true) return;
    final grey = _h._phoneCam?.grey(askodoxEyesGridW, askodoxEyesGridH);
    if (grey != null && _h._viewWatch.due(grey, DateTime.now())) unawaited(_viewLook());
  }

  void _viewPick(String key) {
    setState(() {
      _h._viewJob = key;
      _h._view = null;
    });
    unawaited(_viewLook());
  }

  /// The phone stays where it is: on with the setup.
  Future<void> _viewKeep({List<int>? pic}) async {
    _h._standTick?.cancel();
    _h._viewTurn++;
    _h._viewLooking = false;
    // the plan is made on the picture of where the phone stands NOW, not on the one looked at before it was moved
    final now = pic ?? await _h._phoneCam?.picture(sub: false);
    if (!mounted) return;
    if (now != null) _h._pictures[askodoxEyesPhoneCam] = now;
    if (widget.on == 'phone' && _job.isNotEmpty) {
      _toCams(); // one job on this phone: no front camera, no old phones to go through first
    } else if (_h._dual.hasFront) {
      await _openFrontCam();
    } else {
      await _toHelpers();
    }
  }

  // ---------------------------------------------------------------------------------------------- front camera

  /// The front camera's card: the back camera is let go first (most phones open one camera at a time).
  Future<void> _openFrontCam({bool fromRun = false}) async {
    _h._standTick?.cancel();
    _h._frontFromRun = fromRun;
    _h._frontSaid = false;
    await _h._phoneCam?.stop();
    if (!mounted) return;
    setState(() {
      _h._step = _Step.frontCam;
      _h._stand = AskodoxEyesStand.waiting;
      _h._standBefore = null;
      _h._note = '';
    });
    final cam = _h._frontCam ??= AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1, front: true);
    final ok = await cam.start();
    if (!mounted) return;
    if (!ok) {
      // no front camera after all, or no permission: go on without it
      await _frontOff();
      return;
    }
    _h._standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
    setState(() {});
  }

  /// Both at once on this phone? (Its own answer, for the two lenses ASKODOX uses.)
  bool get _togetherHere {
    final b = _h._backShape?.id ?? '';
    return b.isEmpty ? _h._dual.anyTogether : _h._dual.togetherFor(b, _h._frontCam?.id ?? _h._frontShape?.id ?? '');
  }

  String get _frontPlaceName => _placeName(askodoxEyesFrontPlace(_placeKeys,
      backPlace: _h._phone.cams.where((c) => c.no == askodoxEyesPhoneCam).firstOrNull?.place));

  /// What the front card says (and speaks once): what the front camera can watch, and how this phone runs both.
  String get _frontLine {
    final te = _te, place = _frontPlaceName;
    final how = _togetherHere
        ? (te
            ? 'ఈ ఫోన్ రెండు కెమెరాలు ఒకేసారి చూడగలదు. ఒకేసారి పని చేయకపోయినా, వేడెక్కినా, ${askodoxEyesTurnSlot.inSeconds} సెకన్లకు ఒకసారి మార్చి మార్చి చూస్తాను.'
            : askodoxFill('This phone can watch with both cameras at once. If that does not work, or it gets hot, I switch between them every {0} s.', [askodoxEyesTurnSlot.inSeconds]))
        : (te
            ? 'ఈ ఫోన్ ఒకేసారి ఒక కెమెరా మాత్రమే తెరుస్తుంది: వెనుక, ముందు ${askodoxEyesTurnSlot.inSeconds} సెకన్లకు ఒకసారి మార్చి మార్చి చూస్తాను.'
            : askodoxFill('This phone opens one camera at a time: I switch between back and front every {0} s.', [askodoxEyesTurnSlot.inSeconds]));
    return te
        ? 'ఫోన్ స్క్రీన్ వైపు ఉన్న కెమెరా కూడా వాడనా? ఉదాహరణకి $place చూడవచ్చు. $how ఫోటోలో కావలసినది కనిపిస్తే అవును.'
        : askodoxFill('Use the camera on the screen side too? It could watch the {0}, for example. {1} Tap yes if the picture shows what you want.', [place, how]);
  }

  void _sayFront() {
    if (_h._frontSaid) return;
    _h._frontSaid = true;
    _say(_frontLine);
  }

  Future<void> _frontPlaced() async {
    _h._standTick?.cancel();
    setState(() => _h._busy = true);
    final pic = await _h._frontCam?.picture(sub: false);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _h._busy = false;
        _h._note = askodoxWords(_te, 'కెమెరా నుండి ఫోటో రాలేదు. మళ్ళీ ప్రయత్నించండి.', 'No picture from the camera. Try again.');
      });
      _h._standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
      return;
    }
    _h._useFront = true;
    _h._pictures[askodoxEyesFrontCam] = pic;
    _h._frontShape = _shapeOf(_h._frontCam) ?? _h._frontShape;
    await _saveDual();
    await _h._frontCam?.stop();
    _h._frontCam = null;
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = '';
    });
    if (_h._frontFromRun) {
      _toCams(startNo: askodoxEyesFrontCam);
    } else {
      await _toHelpers();
    }
  }

  /// "no" / "stop" on the front card, or no front camera: this phone watches with its back camera only.
  Future<void> _frontOff() async {
    _h._standTick?.cancel();
    _h._pendingSide = null;
    _h._useFront = false;
    _h._pictures.remove(askodoxEyesFrontCam);
    await _h._frontCam?.stop();
    _h._frontCam = null;
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = '';
    });
    if (_h._frontFromRun) {
      setState(() => _h._step = _Step.run);
    } else {
      await _toHelpers();
    }
  }

  /// A front-camera picture for the cameras step (after a DVR scan), with the back camera let go first.
  Future<List<int>?> _frontPicture() async {
    await _h._phoneCam?.stop();
    final cam = _h._frontCam ??= AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1, front: true);
    final p = await cam.start() && await cam.firstFrame() ? await cam.picture(sub: false) : null;
    _h._frontShape = _shapeOf(cam) ?? _h._frontShape;
    await cam.stop();
    _h._frontCam = null;
    return p;
  }

  /// Old setups have no lens sizes saved: learn them once at start (a second each), so both-at-once can be tried.
  Future<void> _learnShapes(bool back, {bool front = true}) async {
    var changed = false;
    if (back && _h._backShape == null) {
      final cam = AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1);
      if (await cam.start() && await cam.firstFrame()) _h._backShape = _shapeOf(cam);
      await cam.stop();
      changed = true;
    }
    if (front && _h._frontShape == null) {
      final cam = AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1, front: true);
      if (await cam.start() && await cam.firstFrame()) _h._frontShape = _shapeOf(cam);
      await cam.stop();
      changed = true;
    }
    if (changed) await _saveDual();
  }

  Future<void> _phoneOff() async {
    _h._standTick?.cancel();
    _h._usePhone = false;
    await _h._phoneCam?.stop();
    _h._phoneCam = null;
    await _h._frontCam?.stop();
    _h._frontCam = null;
  }

  Future<void> _tryPassword() async {
    setState(() {
      _h._busy = true;
      _h._note = '';
    });
    // Typed by hand just now: whatever stands at this address is looked at anew.
    await askodoxCamForgetWay(Uri.tryParse(askodoxEyesPictureUrl(_h._brand, _h._host, 1, custom: _h._custom)));
    final dvr = _newDvr();
    final pic = await dvr.picture(1);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _h._busy = false;
        _h._note = dvr.state == AskodoxEyesDvrState.wrongPassword
            ? (askodoxWords(_te, 'పాస్‌వర్డ్ సరిపోలేదు. ఒక్కసారి మాత్రమే ప్రయత్నించాను (DVR లాక్ అవ్వకుండా). సరిచూసి మళ్ళీ నొక్కండి.', 'Password did not match. I tried only once (so the DVR does not lock). Check it and tap again.'))
            : (askodoxWords(_te, 'DVR నుండి ఫోటో రాలేదు. Wi-Fi చూడండి.', 'No picture from the DVR. Check the Wi-Fi.'));
      });
      return;
    }
    await _saveDvr();
    await _findCams(dvr, first: pic);
  }

  // ---------------------------------------------------------------------------------------------- cameras

  Future<void> _findCams(AskodoxEyesDvr dvr, {required List<int> first}) async {
    setState(() => _h._note = askodoxWords(_te, 'కెమెరాలు చూస్తున్నాను...', 'Looking at the cameras...'));
    _h._dvrScanned = true;
    _h._pictures
      ..clear()
      ..[1] = first;
    var empty = 0;
    for (var n = 2; n <= 16; n++) {
      final p = await dvr.picture(n, sub: false);
      if (p == null) {
        // one dead channel in the middle does not hide the cameras after it; three in a row after 4 = no more
        if (++empty >= 3 && n > 4) break;
        continue;
      }
      empty = 0;
      _h._pictures[n] = p;
    }
    // this phone reads 16 cameras of one recorder: say so when there are more, never hide it
    _h._dvrMore = _h._pictures.containsKey(16) && await dvr.picture(17, sub: false) != null;
    if (_h._usePhone) {
      final cam = _h._phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1);
      final p = await cam.start() && await cam.firstFrame() ? await cam.picture(sub: false) : null;
      if (p != null) _h._pictures[askodoxEyesPhoneCam] = p;
      _h._backShape = _shapeOf(cam) ?? _h._backShape;
      if (_h._useFront) {
        final f = await _frontPicture();
        if (f != null) _h._pictures[askodoxEyesFrontCam] = f;
      }
      await _saveDual();
    }
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = '';
    });
    await _toHelpers();
  }

  // ---------------------------------------------------------------------------------------------- RTSP (phase 3 H)

  /// Looks at every address of this phone's Wi-Fi for RTSP (port 554), skipping the DVR / IP cameras already known.
  /// True when one was found.
  Future<bool> _findRtsp() async {
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'RTSP కెమెరాలు వెతుకుతున్నాను...', 'Looking for RTSP cameras...');
    });
    final own = await askodoxEyesOwnAddress();
    final found = own == null
        ? const <AskodoxRtspFound>[]
        : await askodoxRtspScan(own, skip: {
            if (_h._host.isNotEmpty) _h._host,
            for (final o in _h._onvif) o.host,
          });
    if (!mounted) return false;
    setState(() {
      _h._busy = false;
      _h._note = '';
      _h._rtspLooked = true;
      _h._rtspFound = [
        ...found.where((f) => !_h._rtsp.any((s) => s.host == f.host)),
        ...found.where((f) => _h._rtsp.any((s) => s.host == f.host)),
      ];
      _h._rtspAt = 0;
      _rtspPick();
    });
    return found.isNotEmpty;
  }

  /// The brand and sign-in for the device asked about now: a kept one's, else the guess from its ports.
  void _rtspPick() {
    final f = _h._rtspFound.elementAtOrNull(_h._rtspAt);
    if (f == null) return;
    final kept = _h._rtsp.where((s) => s.host == f.host).firstOrNull;
    _h._rtspBrand = kept?.brand ?? f.guess;
    if (kept != null) {
      _rtspUserCtl.text = kept.user;
      _rtspPass.text = kept.password;
    }
  }

  void _openRtsp() {
    setState(() {
      _h._step = _Step.rtsp;
      _h._rtspTrouble = AskodoxRtspTrouble.none;
    });
    if (_h._rtspFound.isEmpty && !_h._rtspLooked) unawaited(_findRtsp());
  }

  /// Adds the device asked about (or the typed address): ONE try of channel 1 with the sign-in (cameras lock after
  /// wrong tries), then the other channels of a recorder until two in a row give nothing.
  Future<void> _addRtsp() async {
    final f = _h._rtspFound.elementAtOrNull(_h._rtspAt);
    final brand = _h._rtspBrand;
    final typed = brand == AskodoxRtspBrand.generic ? _rtspUrl.text.trim() : '';
    final host = brand == AskodoxRtspBrand.generic ? (askodoxRtspTypedHost(typed) ?? '') : (f?.host ?? '');
    if (host.isEmpty) {
      setState(() => _h._note = askodoxWords(_te, 'rtsp:// తో మొదలయ్యే, షాప్ Wi-Fi (192.168... / 10...) అడ్రస్ పెట్టండి.', 'Type an rtsp:// address on the shop Wi-Fi (192.168... / 10...).'));
      return;
    }
    final user = _rtspUserCtl.text.trim().isEmpty ? 'admin' : _rtspUserCtl.text.trim();
    var src = AskodoxRtspSource(
        brand: brand, host: host, user: user, password: _rtspPass.text, typed: typed, name: brand.label);
    setState(() {
      _h._busy = true;
      _h._rtspTrouble = AskodoxRtspTrouble.none;
      _h._note = askodoxWords(_te, 'RTSP కెమెరా చూస్తున్నాను...', 'Looking at the RTSP camera...');
    });
    final pics = <int, List<int>>{};
    final (first, why) = await askodoxRtspPreview(src, 1);
    if (!mounted) return;
    if (first == null) {
      setState(() {
        _h._busy = false;
        _h._note = '';
        _h._rtspTrouble = why;
      });
      return;
    }
    pics[1] = first;
    if (brand.recorder) {
      var misses = 0;
      for (var ch = 2; ch <= 16 && misses < 2; ch++) {
        final (p, t) = await askodoxRtspPreview(src, ch);
        if (!mounted) return;
        if (p != null) {
          pics[ch] = p;
          misses = 0;
        } else {
          misses++;
        }
        if (t == AskodoxRtspTrouble.wrongPassword) break;
      }
    }
    src = src.withChannels(pics.keys.toList()..sort());
    final list = [..._h._rtsp];
    var i = list.indexWhere((s) => s.host == host && s.typed == typed);
    if (i < 0) {
      if (list.length >= 8) {
        setState(() {
          _h._busy = false;
          _h._note = askodoxWords(_te, 'ఇప్పటికే 8 RTSP పరికరాలు ఉన్నాయి.', '8 RTSP devices are already added.');
        });
        return;
      }
      list.add(src);
      i = list.length - 1;
    } else {
      list[i] = src;
    }
    _h._rtsp = list;
    await askodoxEyesWrite(askodoxEyesRtspPrefs, widget.businessId, {'sources': [for (final s in list) s.toJson()]});
    _h._pictures.removeWhere((k, _) => askodoxRtspSplit(k)?.$1 == i);
    for (final e in pics.entries) {
      _h._pictures[askodoxRtspCam(i, e.key)] = e.value;
    }
    _h._rtspFresh.add(i);
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = '';
    });
    await _toHelpers();
  }

  bool _rtspKept(int no) {
    final at = askodoxRtspSplit(no);
    return at != null && at.$1 < _h._rtsp.length && _h._rtsp[at.$1].channels.contains(at.$2);
  }

  /// One line per RTSP trouble for the run card (new version needed, wrong password, H.265).
  List<String> _rtspLines(bool te) {
    final hub = _h._runSources?.rtsp;
    if (hub == null) return const [];
    final seen = <String>{};
    return [
      for (final c in _h._phone.cams)
        if (c.on && askodoxEyesIsRtsp(c.no))
          if (hub.trouble(c.no) case final t when t != AskodoxRtspTrouble.none && t != AskodoxRtspTrouble.noAnswer)
            if (seen.add('${t.name}${t == AskodoxRtspTrouble.noHevc ? c.no : ''}'))
              '${c.label(te)}: ${askodoxRtspTroubleWords(t, te ? 'te' : 'en')}'
    ];
  }

  // ---------------------------------------------------------------------------------------------- old phones

  AskodoxEyesHelperClient get _helpers => _h._helperClient ??= AskodoxEyesHelperClient();

  /// Next after this phone's camera / the DVR: old phones on the same Wi-Fi as more cameras.
  Future<void> _toHelpers() async {
    setState(() => _h._step = _Step.helpers);
    if (_h._mainName.isEmpty) {
      try {
        final h = await _device.invokeMethod<Map>('deviceHealth');
        _h._mainName = '${h?['model'] ?? ''}';
      } catch (_) {}
    }
    // pictures of the old phones already paired (they may have been moved)
    for (final e in _h._phone.helpers.entries) {
      final p = await _helpers.picture(e.value, sub: false);
      if (p != null) _h._pictures[e.key] = p;
    }
    await _scanHelpers();
  }

  Future<void> _scanHelpers() async {
    if (!mounted) return;
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'అదే Wi-Fi లో పాత ఫోన్లు వెతుకుతున్నాను...', 'Looking for old phones on the same Wi-Fi...');
    });
    final found = await _helpers.scan();
    if (!mounted) return;
    final known = {for (final l in _h._phone.helpers.values) l.id};
    setState(() {
      _h._busy = false;
      _h._note = '';
      _h._helpersFound = found;
      _h._helpersPicked
        ..clear()
        ..addAll([for (final f in found) if (!known.contains(f.id)) f.id]);
    });
  }

  /// Pairs each picked old phone; the person taps yes ON THAT PHONE too. Then its picture joins the cameras.
  Future<void> _pairHelpers() async {
    final links = Map<int, AskodoxEyesHelperLink>.of(_h._phone.helpers);
    final picked = [for (final f in _h._helpersFound) if (_h._helpersPicked.contains(f.id)) f];
    for (final f in picked) {
      final no = links.entries.where((e) => e.value.id == f.id).map((e) => e.key).firstOrNull ??
          askodoxEyesFreeHelperNo(links.keys);
      if (!mounted) return;
      setState(() {
        _h._busy = true;
        _h._note = _te
            ? '"${f.name}" ఫోన్‌లో "అవును" నొక్కండి (90 సెకన్లు)...'
            : askodoxFill('Tap "yes" on the phone "{0}" (90 seconds)...', [f.name]);
      });
      final link = await _helpers.pair(f, _h._mainName.isEmpty ? 'ASKODOX' : _h._mainName);
      if (link == null) {
        if (mounted) {
          setState(() => _h._note = _te
              ? '"${f.name}" జత కాలేదు (ఆ ఫోన్‌లో కాదు నొక్కారు, లేదా సమయం అయిపోయింది).'
              : askodoxFill('"{0}" did not pair (someone tapped "No" there, or the time ran out).', [f.name]));
        }
        continue;
      }
      links[no] = link;
      await _savePhone(_h._phone.copyWith(helpers: links));
      final p = await _helpers.picture(link, sub: false);
      if (p != null) _h._pictures[no] = p;
    }
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      if (_h._note.contains('90')) _h._note = '';
    });
    _toCams();
  }

  /// One card per camera: this phone's (0), the DVR's (1..16), the old phones' (21 and up).
  void _toCams({int? startNo}) {
    final old = {for (final c in _h._phone.cams) c.no: c};
    final nos = {..._h._pictures.keys, ...old.keys}.toList()..sort();
    // a NEW front camera goes last, so the cameras already set up keep their order
    if (nos.contains(askodoxEyesFrontCam) && !old.containsKey(askodoxEyesFrontCam)) {
      nos
        ..remove(askodoxEyesFrontCam)
        ..add(askodoxEyesFrontCam);
    }
    nos.removeWhere((n) =>
        (n == askodoxEyesPhoneCam && !_h._usePhone) ||
        (n == askodoxEyesFrontCam && !_h._useFront) ||
        (askodoxEyesIsHelper(n) && !_h._phone.helpers.containsKey(n)) ||
        (n >= 1 && n <= 16 && _h._dvrScanned && !_h._pictures.containsKey(n)) ||
        (askodoxEyesIsOnvif(n) && !_onvifKept(n)) ||
        (askodoxEyesIsOnvif(n) && _h._onvifFresh.contains((n - 1000) ~/ 100) && !_h._pictures.containsKey(n)) ||
        (askodoxEyesIsRtsp(n) && !_rtspKept(n)) ||
        (askodoxEyesIsRtsp(n) && _h._rtspFresh.contains(askodoxRtspSplit(n)!.$1) && !_h._pictures.containsKey(n)) ||
        (!old.containsKey(n) && !_h._pictures.containsKey(n)));
    final draft = <AskodoxEyesCam>[];
    var i = 0;
    for (final no in nos) {
      draft.add(old[no] ??
          AskodoxEyesCam(
            no: no,
            place: no == askodoxEyesFrontCam
                ? askodoxEyesFrontPlace(_placeKeys,
                    backPlace: draft.where((c) => c.no == askodoxEyesPhoneCam).firstOrNull?.place)
                : askodoxEyesDefaultPlace(_placeKeys, i),
            line: const AskodoxEyesLine(0.1, 0.55, 0.9, 0.55),
            night: _h._nightOn,
          ));
      i++;
    }
    if (draft.isEmpty) {
      setState(() {
        _h._step = _Step.dvr;
        _h._note = askodoxWords(_te, 'ఒక్క కెమెరా కూడా లేదు. ఈ ఫోన్ కెమెరా గానీ, పాత ఫోన్ గానీ, DVR గానీ కలపండి.', 'No camera yet. Add this phone\'s camera, an old phone or a DVR.');
      });
      return;
    }
    // the one plan card (owner 2026-12-22): NEW cameras with a picture are looked at together, once
    final fresh = [
      for (final c in draft)
        if (_h._pictures.containsKey(c.no) &&
            // a job said for THIS phone is shown on the plan card again; other cameras keep theirs
            (!old.containsKey(c.no) || ((widget.on == 'phone' || _h._viewJob != null) && _job.isNotEmpty && c.no == askodoxEyesPhoneCam)))
          c.no
    ];
    _h._planOn = false;
    if (startNo == null && fresh.isNotEmpty && widget.plan['no_guess'] != true && _planOptions.isNotEmpty) {
      _h._draft = draft;
      _planStart(fresh);
      return;
    }
    final at = startNo == null ? 0 : math.max(0, draft.indexWhere((c) => c.no == startNo));
    setState(() {
      _h._draft = draft;
      _h._camAt = at;
      _h._step = _Step.cams;
    });
    if (!old.containsKey(draft[at].no)) unawaited(_guess(at));
  }

  // ---------------------------------------------------------------------------------------------- the one plan card

  List<AskodoxEyesPlanOption> get _planOptions => askodoxEyesPlanOptions(widget.plan['plan_options']);
  Object? get _shopPlan => widget.plan['shop_plan'];

  void _planStart(List<int> fresh) {
    const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
    _h._planSetup = String.fromCharCodes([for (var i = 0; i < 16; i++) letters.codeUnitAt(_h._rand.nextInt(letters.length))]);
    _h._planRows = [for (final no in fresh) AskodoxEyesPlanRow(no: no)];
    _h._planMay.clear();
    final private = widget.plan['private_rooms'] == true;
    setState(() => _h._step = private ? _Step.planPick : _Step.plan);
    if (!private) {
      _h._planMay.addAll(fresh);
      unawaited(_planLook());
    }
  }

  /// One blurred picture of each camera not looked at yet, 8 a call. What came is kept when the net breaks midway;
  /// a picture that could not be made safe never leaves this phone (that camera is "?").
  Future<void> _planLook() async {
    if (_h._busy) return;
    final options = _planOptions;
    void put(AskodoxEyesPlanRow row) => _h._planRows = [for (final r in _h._planRows) r.no == row.no ? row : r];
    for (final r in _h._planRows) {
      if (!r.asked && !_h._planMay.contains(r.no)) put(AskodoxEyesPlanRow(no: r.no, asked: true));
    }
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'ఒక్కో కెమెరా ఏం చూపిస్తుందో చూస్తున్నాను...', 'Looking at what each camera shows...');
    });
    var note = '';
    final todo = [for (final r in _h._planRows) if (!r.asked) r.no];
    for (var i = 0; i < todo.length && note.isEmpty; i += askodoxEyesPlanBatch) {
      final cams = <Map<String, Object?>>[];
      for (final no in todo.skip(i).take(askodoxEyesPlanBatch)) {
        await Future<void>.delayed(Duration.zero); // the page keeps drawing between two pictures
        Uint8List? safe;
        try {
          safe = await askodoxEyesBlurForGuess(_h._pictures[no] ?? const []);
        } catch (_) {
          safe = null;
        }
        if (!mounted) return;
        if (safe == null || safe.length > 200000) {
          put(AskodoxEyesPlanRow(no: no, asked: true));
          continue;
        }
        cams.add({'no': no, 'data': base64Encode(safe), 'picked': widget.plan['private_rooms'] == true});
      }
      if (cams.isEmpty) continue;
      try {
        final out = await _repo.eyesPlanLook(widget.businessId, _h._planSetup, cams, given: [
          for (final r in _h._planRows)
            if (r.ready) r.task!.key
        ]);
        if (!mounted) return;
        if (out['read'] != true) {
          note = askodoxWords(_te, 'కొన్ని కెమెరాలు చూడలేకపోయాను. మళ్ళీ చూడమనండి, లేదా మీరే చెప్పండి.', 'Some cameras could not be looked at. Look again, or choose yourself.');
          break;
        }
        for (final raw in out['cams'] is List ? out['cams'] as List : const []) {
          final no = raw is Map ? int.tryParse('${raw['no']}') : null;
          if (no != null) put(askodoxEyesPlanRow(no, raw, options, _shopPlan));
        }
      } on AskodoxPosException catch (e) {
        note = e.code == 'daily_cap'
            ? askodoxWords(_te, 'ఈ రోజు కెమెరాలు చూసే పరిమితి అయిపోయింది. మిగిలినవి మీరే చెప్పండి.', 'Today\'s limit for looking at cameras is reached. Choose the rest yourself.')
            : askodoxWords(_te, 'నెట్ రాలేదు. చూసినవి అలాగే ఉన్నాయి, మిగిలినవి మళ్ళీ చూడమనండి.', 'No internet. What I already looked at is kept; ask me to look at the rest again.');
      } catch (_) {
        note = askodoxWords(_te, 'నెట్ రాలేదు. చూసినవి అలాగే ఉన్నాయి, మిగిలినవి మళ్ళీ చూడమనండి.', 'No internet. What I already looked at is kept; ask me to look at the rest again.');
      }
      if (!mounted) return;
    }
    if (_job.isNotEmpty) {
      // a work chosen while standing THIS phone is this phone's; one from the camera page goes where it fits
      final mine = _h._viewJob != null ? _h._planRows.indexWhere((r) => r.no == askodoxEyesPhoneCam && !r.private) : -1;
      final given = options.where((o) => o.key == _job).firstOrNull;
      _h._planRows = mine >= 0 && given != null
          ? [
              for (final (i, r) in _h._planRows.indexed)
                i == mine && r.task?.key != given.key ? askodoxEyesPlanPick(r, given) : r
            ]
          : askodoxEyesPlanWant(_h._planRows, options, _job, _shopPlan);
      final o = options.where((o) => o.key == _job).firstOrNull;
      if (note.isEmpty && o != null && !_h._planRows.any((r) => r.task?.key == o.key)) {
        note = _te
            ? '"${o.te}" ఏ కెమెరా చూడాలో దాని బొమ్మ నొక్కి చెప్పండి.'
            : askodoxFill('Tap the picture of the camera that should do "{0}".', [o.en]);
      }
    }
    setState(() {
      _h._busy = false;
      _h._note = note;
    });
    if (mounted) _say('${AskodoxEyesPlanCard.title(_h._planRows.length, _te)}. ${AskodoxEyesPlanCard.line(_h._planRows, _te)}');
  }

  void _planEdit(int at) => setState(() {
        _h._planAt = at;
        _h._step = _Step.planEdit;
      });

  /// "Not like this, like this" (owner 2026-12-25): on the change step the bar's words choose this camera's job. null =
  /// not for this step (the page help answers).
  Future<String?> _planSaid(String words) async {
    if (_h._step == _Step.view) return _viewSaid(words);
    if (_h._step != _Step.planEdit) return null;
    final at = _h._planAt;
    Map<String, Object?> out;
    try {
      out = await _repo.eyesSay(widget.businessId, words);
    } catch (_) {
      out = const {};
    }
    if (!mounted || _h._step != _Step.planEdit || _h._planAt != at) return '';
    if (out['question'] == true) return null;
    final key = out['task'] is Map ? '${(out['task'] as Map)['key']}' : '';
    final o = askodoxEyesPlanChoices(_planOptions, _h._planRows[at].no).where((o) => o.key == key).firstOrNull;
    if (o == null || askodoxEyesPlanLocked(o, _shopPlan)) {
      return askodoxWords(_te, 'ఆ పని ఈ కెమెరాతో చేయలేను. కింద ఉన్న వాటిలో ఒకటి నొక్కండి.', 'This camera cannot do that. Tap one of these.');
    }
    _planSet(at, askodoxEyesPlanPick(_h._planRows[at], o));
    return _te ? 'సరే, "${o.te}".' : askodoxFill('OK, "{0}".', [o.en]);
  }

  /// His own words while the phone is being stood -> the work; one no fixed camera does is said so, never the nearest one.
  Future<String?> _viewSaid(String words) async {
    final turn = _h._viewTurn;
    Map<String, Object?> out;
    try {
      out = await _repo.eyesSay(widget.businessId, words);
    } catch (_) {
      return askodoxWords(_te, 'నెట్ రాలేదు. మళ్ళీ చెప్పండి, లేదా ఒక పని నొక్కండి.', 'No internet. Say it again, or tap a job.');
    }
    if (!mounted || _h._step != _Step.view || turn != _h._viewTurn) return '';
    if (out['question'] == true) return null;
    final key = out['task'] is Map ? '${(out['task'] as Map)['key']}' : '';
    if (_viewJobs.where((o) => o.key == key).firstOrNull case final o?) {
      _viewPick(o.key);
      return _te ? 'సరే, "${o.te}". ఈ చోటు సరిపోతుందో చూస్తాను.' : askodoxFill('OK, "{0}". Let me see if this place is right.', [o.en]);
    }
    if (_viewWant != null) {
      _h._viewShow = false;
      _viewPick(''); // the works to choose from come back on the card
    }
    return askodoxWords(_te, 'ఆ పని ఇక్కడ పెట్టిన కెమెరాతో ఇంకా చేయలేను. పైన ఉన్న వాటిలో ఒకటి నొక్కండి.',
        'A camera kept here cannot do that yet. Tap one of the jobs above.');
  }

  /// సరిచెయ్యి on the whole plan: the cameras marked "?" one after the other, else the first one.
  void _planEditAll() {
    _h._planWalk = true;
    final i = _h._planRows.indexWhere((r) => r.unsure);
    _planEdit(i < 0 ? math.max(0, _h._planRows.indexWhere((r) => !r.private)) : i);
  }

  void _planSet(int at, AskodoxEyesPlanRow row) =>
      setState(() => _h._planRows = [for (final (i, r) in _h._planRows.indexed) i == at ? row : r]);

  void _planRowDone(AskodoxEyesPlanRow row) {
    _planSet(_h._planAt, row);
    final next = _h._planWalk ? _h._planRows.indexWhere((r) => r.unsure, _h._planAt + 1) : -1;
    if (next >= 0) return _planEdit(next);
    setState(() {
      _h._planWalk = false;
      _h._step = _Step.plan;
    });
  }

  /// అవును: the plan is saved. What needs its own answer (bill counter, a staff spot, tables, the scale's item) is
  /// asked next and stays off until then.
  Future<void> _planYes() async {
    final fresh = {for (final r in _h._planRows) r.no};
    final kept = [for (final c in _h._phone.cams) if (!fresh.contains(c.no) && _h._draft.any((d) => d.no == c.no)) c];
    _h._nightOn = _places.any((p) => p['key'] == 'night' && p['default_on'] == true);
    final made = askodoxEyesPlanCams(
      _h._planRows,
      places: _placeKeys,
      night: _h._nightOn,
      random: _h._rand,
      tables: _planList('tables'),
      products: _planList('products_kg'),
      usedTables: {
        for (final c in kept)
          for (final s in c.allSpots)
            if (s.tableId.isNotEmpty) s.tableId
      },
    );
    _h._planOn = true;
    _h._viewJob = null; // given; a later setup asks again
    _h._note = '';
    _h._planAsks = askodoxEyesPlanAsks(_h._planRows, _placeKeys);
    await _savePhone(_h._phone.copyWith(cams: [...kept, ...made]));
    _planNext();
  }

  void _planNext() {
    if (!mounted) return;
    if (_h._planAsks.isNotEmpty) {
      setState(() => _h._step = _Step.planAsk);
      return;
    }
    final fresh = {for (final r in _h._planRows) r.no};
    _h._planEmpty = askodoxEyesPlanEmptyNos([for (final c in _h._phone.cams) if (fresh.contains(c.no)) c]);
    _h._spotAt = 0;
    _h._spotSel = null;
    if (_spotCams.isNotEmpty) {
      setState(() => _h._step = _Step.spots);
      return;
    }
    _afterSpots();
  }

  Future<void> _planAskDone(bool yes) async {
    final ask = _h._planAsks.first;
    _h._planAsks = _h._planAsks.sublist(1);
    final cam = _h._phone.cams.where((c) => c.no == ask.no).firstOrNull;
    if (yes && cam != null) {
      await _saveCam(cam.withSpot(AskodoxEyesSpot(
        id: askodoxEyesSpotId(_h._rand, [for (final s in cam.allSpots) s.id]),
        place: ask.place,
        box: ask.box,
        mask: ask.mask,
      )));
    }
    _planNext();
  }

  bool _onvifKept(int no) {
    final i = (no - 1000) ~/ 100;
    return i < _h._onvif.length && _h._onvif[i].uris.containsKey(no % 100);
  }

  /// The AI's guess for one camera: faces pixelated on THIS phone first; nothing leaves if that fails.
  Future<void> _guess(int at) async {
    if (at >= _h._draft.length || _noGuess) return; // children / patients: boxes by hand only, no AI look
    final cam = _h._draft[at];
    final pic = _h._pictures[cam.no];
    if (pic == null) return;
    setState(() => _h._busy = true);
    try {
      final safe = await askodoxEyesBlurForGuess(pic);
      if (safe != null) {
        final g = await _repo.eyesGuess(widget.businessId, base64Encode(safe));
        final place = '${g['place'] ?? ''}';
        final line = AskodoxEyesLine.from(g['line'], g['inside']);
        final display = AskodoxEyesBox.from(g['display']);
        // counter camera: where goods are handed over, and the card machine's PIN pad (pixelated before any picture)
        if (AskodoxEyesBox.from(g['handover']) case final b?) _h._handover[cam.no] = b;
        if (AskodoxEyesBox.from(g['pin']) case final b?) _h._pin[cam.no] = b;
        _h._draft[at] = cam.copyWith(
          place: _placeKeys.contains(place) ? place : null,
          line: line,
          // RTSP cameras give grey only in phase 3: no scale digits on them
          display: askodoxEyesIsRtsp(cam.no) ? null : display,
          zone: place == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
        );
      }
    } catch (_) {
      // keep the default guess; the owner says yes / no
    }
    setState(() => _h._busy = false);
  }

  void _nextPlace() {
    final cam = _h._draft[_h._camAt];
    final keys = _placeKeys;
    final next = keys.isEmpty ? 'door' : keys[(keys.indexOf(cam.place) + 1) % keys.length];
    setState(() => _h._draft[_h._camAt] = cam.copyWith(
          place: next,
          zone: next == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
          clearZone: next != 'counter',
        ));
  }

  Future<void> _camDone(bool keep) async {
    if (!keep) _h._draft[_h._camAt] = _h._draft[_h._camAt].copyWith(on: false);
    if (_h._camAt + 1 < _h._draft.length) {
      setState(() => _h._camAt++);
      unawaited(_guess(_h._camAt));
      return;
    }
    final cams = [for (final c in _h._draft) c.copyWith(night: _h._nightOn && c.on)];
    await _savePhone(_h._phone.copyWith(cams: cams));
    _h._spotAt = 0;
    _h._spotSel = null;
    if (_spotPlaces.isNotEmpty && _spotCams.isNotEmpty) {
      setState(() => _h._step = _Step.spots);
      return;
    }
    _afterSpots();
  }

  void _afterSpots() {
    unawaited(_counterOnOff());
    if (_h._planOn && !_h._phone.cams.any((c) => c.on && c.allSpots.any((s) => s.scale))) {
      unawaited(_pair()); // the plan card already said the rest; birds a trip are asked at the first unloading
      return;
    }
    setState(
        () => _h._step = _h._phone.cams.any((c) => c.on && c.allSpots.any((s) => s.scale)) ? _Step.scale : _Step.perTrip);
    if (_h._step == _Step.scale) unawaited(_guessDecimals());
  }

  /// Counter camera ON only when the owner kept a "bill counter" spot (the server keeps the switch; owner / manager).
  Future<void> _counterOnOff() async {
    if (!_spotPlaces.any((p) => p['key'] == 'counter_bill')) return;
    final on = _h._phone.cams.any((c) => c.on && c.allSpots.any((s) => s.on && s.place == 'counter_bill'));
    try {
      await _repo.setCounterState(widget.businessId, on);
    } catch (_) {
      // staff phone or no net: the owner turns it on from their phone
    }
  }

  AskodoxEyesCam? get _spotCam => _h._spotAt < _spotCams.length ? _spotCams[_h._spotAt] : null;

  Future<void> _saveCam(AskodoxEyesCam cam) async {
    await _savePhone(_h._phone.copyWith(cams: [for (final c in _h._phone.cams) c.no == cam.no ? cam : c]));
    setState(() {});
  }

  /// "+ table": a new spot of [place] in the middle of the picture; two taps on the picture move it.
  Future<void> _addSpot(String place) async {
    final cam = _spotCam;
    if (cam == null || cam.allSpots.length >= askodoxEyesSpotMax) return;
    final id = askodoxEyesSpotId(_h._rand, [for (final s in cam.allSpots) s.id]);
    final tables = _planList('tables'), products = _planList('products_kg');
    final used = {
      for (final c in _h._phone.cams)
        for (final s in c.allSpots) s.tableId
    };
    final table = place == 'table' ? tables.where((t) => !used.contains('${t['id']}')).firstOrNull : null;
    final product = place == 'counter_scale' ? products.firstOrNull : null;
    final counter = place == 'counter_bill';
    final spot = AskodoxEyesSpot(
      id: id,
      place: place,
      box: counter
          ? (_h._handover[cam.no] ?? askodoxCounterDefaultBox)
          : const AskodoxEyesBox(0.35, 0.35, 0.65, 0.65),
      mask: counter ? _h._pin[cam.no] : null,
      digits: place == 'counter_scale' && !askodoxEyesIsRtsp(cam.no)
          ? (cam.display ?? const AskodoxEyesBox(0.4, 0.15, 0.6, 0.25))
          : null,
      tableId: '${table?['id'] ?? ''}',
      tableName: '${table?['name'] ?? ''}',
      productId: '${product?['id'] ?? ''}',
      productName: '${product?['name'] ?? ''}',
      decimals: cam.decimals,
    );
    _h._spotSel = id;
    _h._drawDigits = false;
    await _saveCam(cam.withSpot(spot));
  }

  AskodoxEyesSpot? get _selSpot {
    final cam = _spotCam;
    if (cam == null) return null;
    final all = cam.allSpots;
    return all.where((s) => s.id == _h._spotSel).firstOrNull ?? all.lastOrNull;
  }

  Future<void> _spotBox(AskodoxEyesBox box) async {
    final cam = _spotCam, spot = _selSpot;
    if (cam == null || spot == null) return;
    if (_h._drawDigits) {
      _h._drawDigits = false;
      await _saveCam(cam.withSpot(spot.copyWith(digits: box)));
      return;
    }
    // a new box needs a new empty picture
    await _saveCam(cam.withSpot(spot.copyWith(box: box, clearRef: true)));
    if (spot.place == 'counter_scale' && !askodoxEyesIsRtsp(cam.no)) setState(() => _h._drawDigits = true);
  }

  /// The owner said the spots are empty now: one fresh look becomes each spot's empty picture.
  Future<void> _spotsEmpty() async {
    final cam = _spotCam;
    if (cam == null) return;
    setState(() => _h._busy = true);
    try {
      final jpeg = await _sources().picture(cam.no, sub: true);
      final grid = jpeg == null ? null : await askodoxEyesGrey(jpeg);
      if (grid != null) {
        var c = cam;
        for (final s in cam.allSpots) {
          if (!s.dwell) continue;
          final w = AskodoxEyesSpotWatch(s)..takeReference(grid);
          final ref = w.reference;
          // after the plan card this yes also accepts the table's link and the scale's item: only now are they on
          if (ref != null) c = c.withSpot(s.copyWith(ref: ref, on: _h._planOn ? true : null));
        }
        await _saveCam(c);
        if (jpeg != null) _h._pictures[cam.no] = jpeg;
      } else {
        _h._note = askodoxWords(_te, 'కెమెరా ఫోటో రాలేదు. మళ్ళీ అవును నొక్కండి.', 'No picture from the camera. Press yes again.');
      }
    } catch (_) {}
    setState(() => _h._busy = false);
    if (_spotCam?.allSpots.where((s) => s.dwell).every((s) => s.ref != null) ?? false) _nextSpotCam();
  }

  void _nextSpotCam() {
    _h._spotSel = null;
    _h._drawDigits = false;
    if (_h._spotAt + 1 < _spotCams.length) {
      setState(() => _h._spotAt++);
      return;
    }
    _afterSpots();
  }

  int _decimals = 2;
  double? _scaleRead;

  /// Reads the display once now to guess how many digits come after the point.
  Future<void> _guessDecimals() async {
    final cam = _h._phone.cams.where((c) => c.on && c.allSpots.any((s) => s.scale)).firstOrNull;
    final digits = cam?.allSpots.firstWhere((s) => s.scale).digits;
    final pic = cam == null ? null : await _sources().picture(cam.no, sub: false);
    if (cam == null || pic == null || digits == null) return;
    final reader = _h._reader ??= AskodoxEyesDisplayReader();
    for (final d in const [2, 3, 1, 0]) {
      final v = await reader.read(pic, digits, decimals: d);
      if (v != null) {
        if (mounted) {
          setState(() {
            _decimals = d;
            _scaleRead = v;
          });
        }
        return;
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- pair + run

  Future<void> _afterScale() async {
    if (_h._planOn) return _pair();
    setState(() => _h._step = _Step.perTrip);
  }

  Future<void> _pair() async {
    setState(() => _h._busy = true);
    try {
      if (_h._key.isEmpty) {
        _h._key = askodoxEyesNewKey();
        _h._kid = askodoxEyesKid(_h._key);
        await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, {'key': _h._key, 'kid': _h._kid});
      }
      String token = '';
      try {
        token = await ref.read(askodoxPushBackendProvider).token() ?? '';
      } catch (_) {}
      final out = await _repo.eyesDevice(widget.businessId, pushToken: token, kid: _h._kid);
      await _savePhone(_h._phone.copyWith(secret: '${out['secret'] ?? ''}'));
      setState(() {
        _h._qrUntil = DateTime.now().add(const Duration(minutes: 2));
        _h._step = _Step.pair;
      });
    } catch (_) {
      _h._note = askodoxWords(_te, 'జత కాలేదు. నెట్ చూడండి (ఓనర్ / మేనేజర్ మాత్రమే).', 'Could not pair. Check the internet (owner / manager only).');
    }
    setState(() => _h._busy = false);
  }

  /// The RTSP cameras of this run: the most important 1 (2 GB phones) or 2 stay open, the rest one frame at a time.
  AskodoxEyesRtspHub? _rtspHub() {
    final cams = [for (final c in _h._phone.cams) if (c.on && askodoxEyesIsRtsp(c.no)) c];
    if (cams.isEmpty || _h._rtsp.isEmpty) return null;
    final max = _h._phone.liveCams <= 1 ? 1 : 2;
    return AskodoxEyesRtspHub(_h._rtsp,
        keep: askodoxRtspKeep({for (final c in cams) c.no: askodoxEyesCamWeight(c)}, max), maxKeep: max);
  }

  AskodoxEyesSources _sources() => AskodoxEyesSources(
        phone: _h._dualPhone?.back ?? _h._phoneCam,
        front: _h._dualPhone?.front,
        closeLenses: () async {
          await _h._dualPhone?.stop();
          await _h._phoneCam?.stop();
        },
        dvr: _h._phone.cams.any((c) => c.no >= 1 && c.no <= 16) && _h._host.isNotEmpty ? (_h._dvr ?? _newDvr()) : null,
        onvif: _h._phone.cams.any((c) => c.on && askodoxEyesIsOnvif(c.no))
            ? [
                for (final o in _h._onvif)
                  AskodoxEyesDvr(brand: 'onvif', host: o.host, user: o.user, password: o.password, uris: o.uris)
              ]
            : const [],
        rtsp: _rtspHub(),
        helpers: Map.of(_h._phone.helpers),
        helperClient: _h._phone.helpers.isEmpty ? null : _helpers,
        // the router gave an old phone a new address: keep it, so the next start finds it at once
        onMoved: (no, link) {
          _h._phone = _h._phone.copyWith(helpers: {..._h._phone.helpers, no: link});
          unawaited(_savePhone(_h._phone));
        },
      );

  Future<void> _start() async {
    final pending = _h._pendingSide;
    if (pending != null && _h._phone.cams.any((c) => c.no == askodoxEyesFrontCam)) {
      _h._pendingSide = null;
      await _setSide(pending);
    }
    final useBack = _h._phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam);
    final useFront = _h._phone.cams.any((c) => c.on && c.no == askodoxEyesFrontCam);
    if (useFront || (useBack && _h._dual.single)) {
      // this phone's cameras: the person chose back / front / both; ASKODOX picks both at once / turns / back only
      // (hot) and changes it as it goes. Apps with the newer native part open each side natively (cooler) and can
      // light the back flash at night.
      await _h._phoneCam?.stop();
      _h._phoneCam = null;
      await _learnShapes(useBack, front: useFront);
      final dual = _h._dualPhone = AskodoxEyesDualPhone(
        useBack: useBack,
        useFront: useFront,
        support: _h._dual,
        lightAuto: () => _h._local.light == 'auto',
        inNight: () => askodoxEyesInNight(_nightFrom, _nightTo, _h._runner?.ist ?? DateTime.now()),
        backShape: _h._backShape,
        frontShape: _h._frontShape,
        lowMemory: _h._phone.liveCams <= 1,
        togetherFailedAt: _h._togetherFailedAt,
        health: () async => Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {}),
        busy: (cam) => _h._runner?.busy(cam) ?? false,
        onTogetherFailed: () {
          _h._togetherFailedAt = DateTime.now();
          unawaited(_saveDual());
        },
        onChange: () {
          setState(() {});
        },
      );
      if (!await dual.start()) {
        await dual.stop();
        _h._dualPhone = null;
        if (mounted) {
          setState(() => _h._note = askodoxWords(_te, 'ఫోన్ కెమెరా తెరవలేకపోయాను. కెమెరా అనుమతి చూడండి, వేరే యాప్ కెమెరా వాడుతుంటే మూసేయండి.', 'Could not open the phone camera. Check camera permission and close any other app using it.'));
        }
        return;
      }
    } else if (useBack) {
      final cam = _h._phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _h._phone.liveCams <= 1);
      if (!await cam.start() || !await cam.firstFrame()) {
        if (mounted) {
          setState(() => _h._note = askodoxWords(_te, 'ఫోన్ కెమెరా తెరవలేకపోయాను. కెమెరా అనుమతి చూడండి, వేరే యాప్ కెమెరా వాడుతుంటే మూసేయండి.', 'Could not open the phone camera. Check camera permission and close any other app using it.'));
        }
        return;
      }
    }
    final sources = _h._runSources = _sources();
    await _onvifStart(sources);
    await _peopleStart();
    await _chargingNote();
    final reader = _h._reader ??= AskodoxEyesDisplayReader();
    final runner = AskodoxEyesRunner(
      businessId: widget.businessId,
      phone: _h._phone,
      keyB64: _h._key,
      nightFrom: _nightFrom,
      nightTo: _nightTo,
      meat: widget.plan['kind'] == 'meat_fish',
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) => sources.picture(cam, sub: sub),
        look: sources.look,
        generation: sources.generation,
        grey: (jpeg, w, h) => askodoxEyesGrey(jpeg, w: w, h: h),
        readDisplay: (jpeg, box, decimals) => reader.read(jpeg, box, decimals: decimals),
        crop: (jpeg, box) {
          final c = askodoxEyesDisplayCrop(jpeg, box, maxW: 480, quality: 80);
          return c == null ? null : askodoxEyesB64(c);
        },
        ask: (b64, decimals) async {
          try {
            final out = await _repo.eyesAsk(widget.businessId, _h._phone.secret, b64, decimals: decimals);
            return double.tryParse('${out['kg']}');
          } catch (_) {
            return null;
          }
        },
        putBox: (box, {bool news = false, String? hint}) async {
          try {
            await _repo.eyesPutBox(widget.businessId, _h._phone.secret, box, news: news, hint: hint);
            return true;
          } catch (_) {
            return false;
          }
        },
        counterSee: (cam, box, mask, seq, crossed) async {
          final jpeg = await sources.picture(cam, sub: false);
          if (jpeg == null) return 'fail';
          final safe = await askodoxEyesCounterPicture(jpeg, box, mask);
          if (safe == null) return 'none'; // the face check failed: nothing leaves this phone
          try {
            // board 12: barcodes are read HERE (only their numbers leave the phone) and name the item for sure
            final codes = await askodoxEyesCounterCodes(safe);
            final out =
                await _repo.counterSee(widget.businessId, _h._phone.secret, base64Encode(safe), seq,
                    barcodes: codes, crossed: crossed);
            if (out['stopped'] == true) return 'stopped';
            return out['seen'] == true || out['again'] == true ? 'seen' : 'none';
          } catch (_) {
            return 'fail';
          }
        },
        table: (tableId, sat) async {
          try {
            final out = await _repo.eyesTable(widget.businessId, _h._phone.secret, tableId, sat);
            return out['changed'] == true;
          } catch (_) {
            return false;
          }
        },
        alert: (name) async {
          try {
            await _repo.eyesAlert(widget.businessId, _h._phone.secret, name);
          } catch (_) {}
        },
        alive: (from, to) async {
          try {
            final out = await _repo.eyesAlive(widget.businessId, _h._phone.secret, guardFrom: from, guardTo: to);
            return DateTime.tryParse('${out['server_time']}');
          } catch (_) {
            return null;
          }
        },
        savePhone: _savePhone,
        motionAt: (cam) => sources.motionAt[cam],
        ptzHome: _ptzHome,
        people: (cam, box) => _people(sources, cam, box),
        crowd: _crowdOn ? (cam) => _crowd(sources, cam) : null,
        holdBack: (cam) => (_h._nightCheck ??= AskodoxAiNightCheck(vision: AskodoxAiVision.instance))
            .holdBack(() => sources.picture(cam, sub: true)),
      ),
      onNote: (te, en) {
        setState(() => _h._runNote = _te ? te : askodoxInWords(en));
      },
      // 2 GB phones: one AI people count every 5 s at most
      peopleGap: Duration(seconds: _h._phone.liveCams <= 1 ? 5 : 2),
    );
    _h._runner = runner..start();
    await _startRecorder(sources);
    // the camera already gives pictures: now Android may keep it watching with the screen off (old apps / refused:
    // the screen stays on, as before)
    if (_h._dual.keep && _ownPhoneOn) await _keepStart();
    await _screenRun();
    _h._refresh?.cancel();
    _h._refresh = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_watchHelpers());
      unawaited(_watchOwnPhone());
      setState(() {});
    });
    _stillPlan();
    _bindSession();
    setState(() {});
  }

  /// Another camera screen asked for this phone's camera (askodoxCameraClaim): the own lenses close; the runner,
  /// recorder, IP cameras and old phones keep going. Pictures of the own cameras are simply missing meanwhile.
  Future<void> _pauseOwn() async {
    _h._stillTick?.cancel();
    _h._stillTick = null;
    await _h._dualPhone?.stop();
    await _h._phoneCam?.stop();
    setState(() {});
  }

  /// That screen closed: the same lenses open again (the 3-minute "camera stopped" line counts from now).
  Future<void> _resumeOwn() async {
    if (_h._runner == null) return;
    _h._stoppedSentAt = DateTime.now();
    await _h._dualPhone?.start();
    if (_h._dualPhone == null) await _h._phoneCam?.start();
    _stillPlan();
    setState(() {});
  }

  /// This phone's own cameras: renew the screen-off service every minute; no picture at all for 3 minutes -> one
  /// line for the owner (at most once an hour).
  Future<void> _watchOwnPhone() async {
    final runner = _h._runner, d = _h._dualPhone;
    if (runner == null) return;
    final now = DateTime.now();
    // the recorder's rings back off on a warm phone / low battery: keep its health fresh
    if (_h._healthAt == null || now.difference(_h._healthAt!) >= const Duration(minutes: 1)) {
      _h._healthAt = now;
      try {
        _h._health = Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});
      } catch (_) {}
    }
    if (_h._keep.on && (_h._lastKeepRenew == null || now.difference(_h._lastKeepRenew!) >= const Duration(minutes: 1))) {
      _h._lastKeepRenew = now;
      await _h._keep.renew(_te);
      if (!_h._keep.on) await _screenRun(); // the service stopped: keep the screen on instead
    }
    if (d == null || _session.paused) return;
    final stopped = d.stoppedFor();
    if (stopped < const Duration(minutes: 3)) return;
    if (_h._stoppedSentAt != null && now.difference(_h._stoppedSentAt!) < const Duration(hours: 1)) return;
    _h._stoppedSentAt = now;
    final cam = _h._phone.cams.where((c) => c.on && askodoxEyesIsOwnPhone(c.no)).firstOrNull;
    await runner.offline(cam?.label(true) ?? 'ఫోన్ కెమెరా', now.subtract(stopped), stopped: true);
  }

  /// How many channels the device behind IP camera [no] has (1 = a single camera; more = an NVR / DVR, which
  /// records itself); null when not known.
  int? _ipChannels(int no) {
    if (askodoxOnvifSplit(no) case (final i, _)) return i < _h._onvif.length ? _h._onvif[i].uris.length : null;
    if (askodoxRtspSplit(no) case (final i, _)) return i < _h._rtsp.length ? _h._rtsp[i].channels.length : null;
    return null;
  }

  /// Whether this phone can get an RTSP camera's pictures now (it keeps only the 1-2 heaviest open).
  bool _rtspOpen(int no) => !askodoxEyesIsRtsp(no) || (_h._runSources?.rtsp?.keep.contains(no) ?? false);

  /// The cameras whose pictures this phone records: its own, the old phones', and (event clips, owner 2026-12-22)
  /// IP cameras with no recorder behind them.
  List<int> get _recordCams => [
        for (final c in _h._phone.cams)
          if (askodoxEyesRecordHere(c, channels: _ipChannels(c.no), kept: _rtspOpen(c.no))) c.no
      ];

  /// IP cameras ASKODOX guessed "no SD card / recorder, record here" that the owner has not answered about.
  List<AskodoxEyesCam> get _recordHereGuessed => [
        for (final c in _h._phone.cams)
          if (c.on &&
              c.recordHere.isEmpty &&
              (askodoxEyesIsOnvif(c.no) || askodoxEyesIsRtsp(c.no)) &&
              askodoxEyesRecordHere(c, channels: _ipChannels(c.no), kept: _rtspOpen(c.no)))
            c
      ];

  Future<void> _startRecorder(AskodoxEyesSources sources) async {
    _h._recorder?.stop();
    _h._recorder = null;
    if (_h._phone.recordDays <= 0 || _recordCams.isEmpty) return;
    try {
      final dir = await askodoxEyesRecordDir();
      final cams = _recordCams;
      final rings = askodoxEyesRingCams(_h._phone.cams.where((c) => cams.contains(c.no)).toList(), _h._phone.liveCams);
      final rec = AskodoxEyesRecorder(
        dir: dir,
        cams: cams,
        picture: (cam, w) => sources.colorPicture(cam, outW: w),
        motionAt: (cam) => sources.motionAt[cam],
        keepDays: _h._phone.recordDays,
        clipDir: await askodoxEyesClipDir(),
        ringCams: rings,
        ringBytes: askodoxEyesRingBytes(_h._phone.liveCams),
        ipCam: (cam) => askodoxEyesIsOnvif(cam) || askodoxEyesIsRtsp(cam),
        health: () => _h._health,
        grey: (jpeg) => askodoxEyesGrey(jpeg, w: askodoxEyesClipGridW, h: askodoxEyesClipGridH),
        eventLook: _eventLook,
        onClip: (_) {
          if (mounted) setState(() {});
        },
        maxInFlight: _h._phone.liveCams <= 1 ? 2 : 4,
      );
      rec.capBytes = askodoxEyesRecordCap(await askodoxEyesFreeBytes(), await rec.usedAllBytes());
      _h._recorder = rec..start();
    } catch (_) {
      // no recording on this phone; counting goes on
    }
  }

  // ---- event clips: the ONE AI look of a clip (owner 2026-12-22, design docs/designs/event-clips 4)

  /// This phone's answer: 'yes' / 'no' / '' (not asked) and the day's limit.
  String get _eventAiAnswer => '${_h._eventAi['answer'] ?? ''}';
  int get _eventAiLimit => (int.tryParse('${_h._eventAi['limit'] ?? ''}') ?? 100).clamp(1, 300);

  /// Businesses with children / patients / private rooms: no event picture ever goes to the AI.
  bool get _eventAiNever => _noGuess || widget.plan['private_rooms'] == true;

  Future<AskodoxEyesEventLook> _eventLook(int cam, List<int> jpeg) async {
    if (_eventAiNever || _eventAiAnswer != 'yes') return const AskodoxEyesEventLook('off');
    final now = DateTime.now();
    final day = askodoxEyesRecDay(now);
    if (_h._eventAiDay != day) {
      _h._eventAiDay = day;
      _h._eventAiUsed = 0;
      _h._eventAiStop = '';
    }
    if (_h._eventAiStop.isNotEmpty) return AskodoxEyesEventLook(_h._eventAiStop);
    if (_h._eventAiUsed >= _eventAiLimit) return const AskodoxEyesEventLook('cap');
    if (askodoxEyesHeat(_h._health) >= 2) return const AskodoxEyesEventLook('skip');
    // faces AND writing (bills, PIN pads, screens) blurred on this phone, 320 wide; null = nothing leaves the phone
    final safe = await askodoxTrialMomentPicture(jpeg);
    if (safe == null) return const AskodoxEyesEventLook('skip');
    final eyes = _h._phone.cams.where((c) => c.no == cam).firstOrNull;
    final place = eyes?.place ?? '', task = eyes?.task ?? '';
    _h._eventAiUsed++;
    try {
      final out = await _repo.eyesEventLook(widget.businessId, _h._phone.secret, base64Encode(safe), place: place, task: task);
      final te = '${out['te'] ?? ''}', en = '${out['en'] ?? ''}';
      if (te.isEmpty && en.isEmpty) return const AskodoxEyesEventLook('none');
      return AskodoxEyesEventLook('yes', te: te, en: en, kind: '${out['kind'] ?? ''}', job: '${out['job'] ?? ''}');
    } on AskodoxPosException catch (e) {
      // AI Credits low / today's limit / a business where no picture goes to the AI: no more asking today
      if (e.kind == 'limit' || e.code == 'AI_CREDITS_LOW') return AskodoxEyesEventLook(_h._eventAiStop = 'low');
      if (e.code == 'daily_cap') return AskodoxEyesEventLook(_h._eventAiStop = 'cap');
      if (e.kind == 'permission' || e.code == 'no_guess') return AskodoxEyesEventLook(_h._eventAiStop = 'off');
      return const AskodoxEyesEventLook('none');
    } catch (_) {
      return const AskodoxEyesEventLook('none');
    }
  }

  Future<void> _eventAiSet(String answer, {int? limit}) async {
    _h._eventAi = {'answer': answer, 'limit': limit ?? _eventAiLimit};
    _h._eventAiEditing = false;
    await askodoxEyesWrite(askodoxEyesEventAiPrefs, widget.businessId, _h._eventAi);
    if (mounted) setState(() {});
  }

  /// "Something changed: send one photo to the AI to say what happened?" once per phone, and the on / off line after.
  /// అవును = on (100 a day); సరిచెయ్యి = the day's limit (20 / 50 / 100 / 300); కాదు = off (clips still saved).
  Widget? _eventAiCard(bool te) {
    if (_h._runner == null || _h._recorder?.clipDir == null || _eventAiNever) return null;
    if (_eventAiAnswer.isNotEmpty && !_h._eventAiEditing) {
      final on = _eventAiAnswer == 'yes';
      return Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
        Text(
            key: const ValueKey('askodoxEyesEventAiLine'),
            on
                ? (te ? 'ఈవెంట్ AI: ఆన్ (రోజుకి ${askodoxHowMany(_eventAiLimit, 'ఫోటో', 'ఫోటోలు')})' : askodoxFill('Event AI: on ({0} photos a day)', [_eventAiLimit]))
                : askodoxWords(te, 'ఈవెంట్ AI: ఆఫ్ (క్లిప్‌లు ఈ ఫోన్‌లో మాత్రమే)', 'Event AI: off (clips stay on this phone)'),
            style: TextStyle(color: AskodoxLook.muted)),
        TextButton(
            key: const ValueKey('askodoxEyesEventAiChange'),
            onPressed: () => setState(() => _h._eventAiEditing = true),
            child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesEventAiAsk'),
        te: te,
        title: askodoxWords(te, 'ఏం జరిగిందో AI రాయాలా?', 'Should the AI write what happened?'),
        line: askodoxWords(
            te,
            'ఏదైనా మారితే చిన్న క్లిప్ ఈ ఫోన్‌లో సేవ్ అవుతుంది. అప్పుడు ఒక్క ఫోటో (ముఖాలు, రాతలు మసకగా) AI కి పంపి "ఏం జరిగింది" అని ఒక లైన్ రాయనా? ఒక్కో ఫోటోకి AI Credits పోతాయి, రోజుకి $_eventAiLimit దాటదు.',
            'When something changes, a short clip is saved on this phone. Send ONE photo of it (faces and writing blurred) to the AI for a line on what happened? Each photo uses AI Credits, at most $_eventAiLimit a day.'),
        chips: [
          if (_h._eventAiEditing || _h._eventAiLimitOpen)
            for (final n in const [20, 50, 100, 300])
              _chip('askodoxEyesEventAiLimit-$n', te ? 'రోజుకి $n' : askodoxFill('{0} a day', [n]), _eventAiLimit == n,
                  () => _eventAiSet('yes', limit: n)),
        ],
        yes: () => _eventAiSet('yes'),
        edit: () => setState(() => _h._eventAiLimitOpen = true),
        no: () => _eventAiSet('no'),
      ),
    );
  }

  /// "IP camera 2: I think it has no SD card / recorder, so this phone records it." once per phone. అవును = keep;
  /// సరిచెయ్యి = a chip per camera to switch recording here on / off; కాదు = none of them recorded here.
  Widget? _recordHereCard(bool te) {
    if (_h._runner == null || _h._phone.recordDays <= 0) return null;
    final guessed = _recordHereGuessed;
    if (guessed.isEmpty && !_h._recordHereEditing) return null;
    final ip = [
      for (final c in _h._phone.cams)
        if (c.on && (askodoxEyesIsOnvif(c.no) || askodoxEyesIsRtsp(c.no))) c
    ];
    Future<void> setAll(String v, Iterable<AskodoxEyesCam> which) async {
      final nos = {for (final c in which) c.no};
      _h._phone = _h._phone.copyWith(cams: [
        for (final c in _h._phone.cams) nos.contains(c.no) ? c.copyWith(recordHere: v) : c
      ]);
      await _savePhone(_h._phone);
      if (_h._runner != null) _h._runner!.phone = _h._phone;
      if (_h._runSources != null) await _startRecorder(_h._runSources!);
      if (mounted) setState(() {});
    }

    final names = guessed.map((c) => c.label(te)).join(', ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesRecordHereAsk'),
        te: te,
        title: askodoxWords(te, 'IP కెమెరా రికార్డింగ్', 'IP camera recording'),
        line: te
            ? '${names.isEmpty ? 'IP కెమెరాలు' : names}: SD కార్డ్ / DVR లేదు అనుకుని ఈ ఫోన్‌లోనే రికార్డ్ చేసి, ఈవెంట్ క్లిప్‌లు సేవ్ చేస్తున్నాను. సరేనా?'
            : askodoxFill('{0}: I think there is no SD card / DVR, so this phone records them and saves event clips. OK?', [names.isEmpty ? askodoxWordsFor('IP cameras') : names]),
        chips: [
          if (_h._recordHereEditing)
            for (final c in ip)
              _chip(
                  'askodoxEyesRecordHere-${c.no}',
                  te ? '${c.label(true)}: ఈ ఫోన్‌లో రికార్డ్' : askodoxFill('{0}: record here', [c.label(false)]),
                  askodoxEyesRecordHere(c, channels: _ipChannels(c.no), kept: _rtspOpen(c.no)),
                  () => setAll(
                      askodoxEyesRecordHere(c, channels: _ipChannels(c.no), kept: _rtspOpen(c.no)) ? 'no' : 'yes', [c])),
        ],
        yes: () async {
          _h._recordHereEditing = false;
          await setAll('yes', guessed);
        },
        edit: () => setState(() => _h._recordHereEditing = true),
        no: () async {
          _h._recordHereEditing = false;
          await setAll('no', ip);
        },
      ),
    );
  }

  /// "Events today: 4 (14:05 a person came to the counter)" on the run card.
  String? _eventsLine(bool te) {
    final rec = _h._recorder;
    if (rec == null || rec.clipDir == null || rec.clipsMade == 0) return null;
    final last = rec.lastClip;
    final what = last == null ? '' : askodoxEyesClipLabel(last, te);
    final at = last == null ? '' : '${last.start.hour.toString().padLeft(2, '0')}:${last.start.minute.toString().padLeft(2, '0')}';
    return te ? 'ఈవెంట్ క్లిప్‌లు: ${rec.clipsMade} (చివరిది $at — $what)' : askodoxFill('Event clips: {0} (last {1} — {2})', [rec.clipsMade, at, what]);
  }

  /// Old phones: off the Wi-Fi for 2 minutes -> one line for the owner; every minute, their charger / battery.
  Future<void> _watchHelpers() async {
    final sources = _h._runSources, runner = _h._runner;
    if (sources == null || runner == null || _h._phone.helpers.isEmpty) return;
    final now = DateTime.now();
    for (final e in sources.offlineSince.entries) {
      final key = '${e.key}|${e.value.toIso8601String()}';
      if (now.difference(e.value) >= const Duration(minutes: 2) && _h._offlineSent.add(key)) {
        final cam = _h._phone.cams.where((c) => c.no == e.key).firstOrNull;
        await runner.offline(cam?.label(true) ?? 'ఫోన్ కెమెరా', e.value);
      }
    }
    if (_h._lastHealth == null || now.difference(_h._lastHealth!) >= const Duration(minutes: 1)) {
      _h._lastHealth = now;
      for (final no in _h._phone.helpers.keys) {
        final st = await sources.helperStatus(no);
        if (st != null) _h._helperHealth[no] = st;
      }
    }
  }

  /// One line per old phone for the run card: watching / off the Wi-Fi / not charging.
  List<String> _helperLines(bool te) {
    final sources = _h._runSources;
    if (sources == null) return const [];
    return [
      for (final c in _h._phone.cams)
        if (c.on && askodoxEyesIsHelper(c.no))
          () {
            final off = sources.offlineSince[c.no];
            final st = _h._helperHealth[c.no];
            final bat = int.tryParse('${st?['battery'] ?? ''}');
            if (off != null) {
              final at = '${off.hour.toString().padLeft(2, '0')}:${off.minute.toString().padLeft(2, '0')}';
              return te ? '${c.label(true)}: $at నుండి Wi-Fi లో లేదు' : askodoxFill('{0}: off the Wi-Fi since {1}', [c.label(false), at]);
            }
            if (st?['charging'] == false) {
              return te
                  ? '${c.label(true)}: ఛార్జింగ్‌లో లేదు${bat == null ? '' : ' ($bat%)'}'
                  : askodoxFill('{0}: not charging{1}', [c.label(false), bat == null ? '' : ' ($bat%)']);
            }
            return te ? '${c.label(true)}: చూస్తోంది ✓' : askodoxFill('{0}: watching ✓', [c.label(false)]);
          }()
    ];
  }

  /// Many old phones: space / Wi-Fi / taking-turns lines for the run card.
  List<String> _loadLines(bool te) {
    final sources = _h._runSources;
    if (sources == null) return const [];
    return askodoxEyesLoadLines(
      helpers: _h._phone.cams.where((c) => c.on && askodoxEyesIsHelper(c.no)).length,
      batch: askodoxEyesHelperBatch(_h._phone.liveCams),
      wifiBusy: _h._phone.helpers.isNotEmpty && sources.wifiBusy,
      squeezedAt: _h._recorder?.squeezedAt,
      now: DateTime.now(),
      days: _h._phone.recordDays,
      te: te,
    );
  }

  /// The camera phone must sit on its charger: say so when it is not.
  Future<void> _chargingNote() async {
    try {
      final raw = await _device.invokeMethod<Map>('deviceHealth');
      if (raw?['charging'] == false && mounted) {
        setState(() => _h._note = askodoxWords(_te, 'ఫోన్ ఛార్జింగ్‌లో లేదు. రోజంతా చూడాలంటే ఛార్జర్ పెట్టండి.', 'This phone is not charging. Put it on the charger to watch all day.'));
      }
    } catch (_) {}
  }

  Future<void> _stop() async {
    _h._refresh?.cancel();
    _h._stillTick?.cancel();
    _h._stillTick = null;
    _h._still = null;
    try {
      await _h._keep.stop();
    } catch (_) {}
    _h._recorder?.stop();
    _h._recorder = null;
    await _h._runner?.stop();
    _onvifStop();
    final p = _h._runner?.phone;
    if (p != null) await _savePhone(p);
    _h._runner = null;
    _h._runSources = null;
    await _h._phoneCam?.stop();
    _h._phoneCam = null;
    await _h._dualPhone?.stop();
    _h._dualPhone = null;
    await _screen(false);
    if (!_other) _session.set(running: false, ownCamera: false);
    setState(() {});
  }

  // ---------------------------------------------------------------------------------------------- phase 3 E

  /// Each IP camera's own movement events (at night a look at once, by day its turn comes sooner) and, for cameras
  /// that turn, the way back to the ASKODOX place. A save from before phase 3 is read once more (one sign-in) for
  /// its event / PTZ addresses. No events service, or a refused sign-in: the cameras are looked at as before.
  Future<void> _onvifStart(AskodoxEyesSources sources) async {
    _onvifStop();
    final used = <int>{
      for (final c in _h._phone.cams)
        if (c.on && askodoxEyesIsOnvif(c.no))
          if (askodoxOnvifSplit(c.no) case (final i, _)) i
    };
    if (used.isEmpty) return;
    final list = [..._h._onvif];
    var changed = false;
    for (final i in used) {
      if (i >= list.length || !list[i].needsDetails) continue;
      final s = list[i];
      final client = AskodoxOnvifClient(service: s.service, user: s.user, password: s.password);
      final channels = await client.channels();
      client.close();
      if (channels.isNotEmpty) {
        list[i] = s.withDetails(client);
        changed = true;
      }
    }
    if (changed) {
      _h._onvif = list;
      await askodoxEyesWrite(
          askodoxEyesOnvifPrefs, widget.businessId, {'sources': [for (final s in list) s.toJson()]});
    }
    for (final i in used) {
      if (i >= list.length) continue;
      final s = list[i];
      if (s.events.isEmpty || s.chans.isEmpty) continue;
      final client =
          AskodoxOnvifClient(service: s.service, user: s.user, password: s.password, reclockOnce: true);
      final ev = AskodoxOnvifEvents(
        client: client,
        address: s.events,
        chans: s.chans,
        onMotion: (ch) => sources.motionAt[askodoxOnvifCam(i, ch)] = DateTime.now(),
      );
      _h._onvifEvents.add(ev);
      unawaited(ev.run().whenComplete(client.close));
    }
    // cameras that turn start from their place
    for (final c in _h._phone.cams) {
      if (c.on && c.ptz.isNotEmpty) unawaited(_ptzHome(c.no));
    }
  }

  void _onvifStop() {
    for (final ev in _h._onvifEvents) {
      ev.stop();
    }
    _h._onvifEvents.clear();
    for (final c in _h._ptzClients.values) {
      c.close();
    }
    _h._ptzClients.clear();
  }

  /// The PTZ handle of an IP camera's channel, or null (not an IP camera, no PTZ service, no channel token).
  AskodoxOnvifPtz? _ptzOf(int cam) {
    final at = askodoxOnvifSplit(cam);
    if (at == null) return null;
    final s = _h._onvif.elementAtOrNull(at.$1);
    final profile = s?.chans[at.$2]?.$1;
    if (s == null || s.ptz.isEmpty || profile == null || profile.isEmpty) return null;
    final client = _h._ptzClients[at.$1] ??=
        AskodoxOnvifClient(service: s.service, user: s.user, password: s.password, reclockOnce: true);
    if (client.state == AskodoxOnvifState.wrongPassword) return null;
    return AskodoxOnvifPtz(client: client, address: s.ptz, profile: profile);
  }

  /// Turns camera [cam] back to its ASKODOX place. False when it has none or the camera did not answer.
  Future<bool> _ptzHome(int cam) async {
    final preset = (_h._runner?.phone ?? _h._phone).cams.where((c) => c.no == cam).firstOrNull?.ptz ?? '';
    final ptz = preset.isEmpty ? null : _ptzOf(cam);
    if (ptz == null) return false;
    return ptz.goHome(preset);
  }

  /// Setup: "this camera turns: keep the place it shows now". Asks the camera whether it turns, then saves the place
  /// under the name ASKODOX (an existing one is reused).
  Future<void> _ptzKeep(AskodoxEyesCam cam) async {
    final ptz = _ptzOf(cam.no);
    if (ptz == null) return;
    setState(() => _h._busy = true);
    String? token;
    final moves = await ptz.moves();
    if (moves) token = await ptz.keepHere();
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      if (!moves) {
        _h._ptzNo.add(cam.no);
        _h._note = _te ? '${cam.label(true)} తిరగదు, దానికి ఏమీ అవసరం లేదు.' : askodoxFill('{0} does not turn; nothing needed.', [cam.label(false)]);
      } else if (token == null || token.isEmpty) {
        _h._note = askodoxWords(_te, 'ఈ కెమెరా చోటు పెట్టనివ్వలేదు. తర్వాత మళ్ళీ ప్రయత్నించండి.', 'This camera could not save the place. Try again later.');
      } else {
        final i = _h._draft.indexWhere((c) => c.no == cam.no);
        if (i >= 0) _h._draft[i] = _h._draft[i].copyWith(ptz: token);
        _h._note = _te
            ? '${cam.label(true)} ఎవరైనా తిప్పితే, ఈ చోటికి తిరిగి పెడతాను.'
            : askodoxFill('If someone turns {0}, I turn it back to this place.', [cam.label(false)]);
      }
    });
  }

  // ---------------------------------------------------------------------------------------------- phase 3 G

  bool get _peopleSpots =>
      _h._phone.cams.any((c) => c.on && c.allSpots.any((s) => s.dwell && askodoxEyesPeoplePlaces.contains(s.place)));

  /// People counts: the AI file already here -> loaded in the background; else (an app with the on-phone AI, not
  /// asked before) the run card asks once whether to download it. Old apps: nothing, the rough count stays.
  Future<void> _peopleStart() async {
    _h._peopleAskNow = false;
    if (!_peopleSpots) return;
    final v = AskodoxAiVision.instance;
    if (await v.hasFile(AskodoxAiKind.detect)) {
      unawaited(v.ready(AskodoxAiKind.detect));
      return;
    }
    if (_h._peopleAnswer.isNotEmpty) return;
    try {
      _h._peopleAskNow = await askodoxAiVisionChannel.invokeMethod<String>('runtime') == 'ok';
    } catch (_) {}
  }

  /// How many people the on-phone AI sees in [box] of camera [cam] now (the spot's crop + 20%); null = no AI file,
  /// the phone is warm or its battery is low, or no picture.
  Future<int?> _people(AskodoxEyesSources sources, int cam, AskodoxEyesBox box) async {
    final v = AskodoxAiVision.instance;
    final now = DateTime.now();
    if (_h._healthAt == null || now.difference(_h._healthAt!) >= const Duration(minutes: 1)) {
      _h._healthAt = now;
      try {
        _h._health = Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});
      } catch (_) {}
    }
    if (!askodoxEyesPeopleOk(
        loaded: v.loaded(AskodoxAiKind.detect), heat: askodoxEyesHeat(_h._health), lowBattery: askodoxEyesLowBattery(_h._health))) {
      return null;
    }
    final jpeg = await sources.picture(cam, sub: true);
    if (jpeg == null) return null;
    final crop = askodoxEyesPeopleCrop(box);
    if (_crowdOn && (crop.r - crop.l) * (crop.b - crop.t) >= askodoxEyesCrowdTileArea) {
      final people = await _crowdLook(jpeg, crop);
      if (people != null) {
        return people.where((p) => box.has((p.l + p.r) / 2, (p.t + p.b) / 2)).length;
      }
    }
    final cut = askodoxEyesCrop(jpeg, crop, maxW: 320, quality: 85);
    final square = cut == null ? null : askodoxAiBytesSquare(cut);
    if (square == null) return null;
    final seen = await v.detect(square, minScore: 0.5);
    if (seen == null || seen.busy) return null;
    return askodoxEyesPeopleIn(seen.things, crop, box);
  }

  /// Crowd counting: the people on camera [cam]'s whole view, looked at piece by piece; null = not now (no AI file,
  /// warm phone, low battery, no picture). The runner then counts the line from movement, as before.
  Future<List<AskodoxEyesBox>?> _crowd(AskodoxEyesSources sources, int cam) async {
    if (!await _aiMayLook()) return null;
    if (_h._crowdAnswer == 'charging' && _h._health['charging'] != true) return null; // only on the charger
    final jpeg = await sources.picture(cam, sub: true);
    if (jpeg == null) return null;
    return _crowdLook(jpeg, const AskodoxEyesBox(0, 0, 1, 1), checked: true);
  }

  /// The AI file is loaded, the phone is not warm and its battery is not low (health read at most once a minute).
  Future<bool> _aiMayLook() async {
    final now = DateTime.now();
    if (_h._healthAt == null || now.difference(_h._healthAt!) >= const Duration(minutes: 1)) {
      _h._healthAt = now;
      try {
        _h._health = Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});
      } catch (_) {}
    }
    return askodoxEyesPeopleOk(
        loaded: AskodoxAiVision.instance.loaded(AskodoxAiKind.detect),
        heat: askodoxEyesHeat(_h._health),
        lowBattery: askodoxEyesLowBattery(_h._health));
  }

  /// The whole [area] of the picture first, then its overlapping pieces, each shown to the AI at full size; the people
  /// boxes are 0..1 of the frame. Null when the picture can't be read, the AI is busy, or (unless [checked]) the phone
  /// may not look now.
  Future<List<AskodoxEyesBox>?> _crowdLook(List<int> jpeg, AskodoxEyesBox area, {bool checked = false}) async {
    if (!checked && !await _aiMayLook()) return null;
    if (!checked && _h._crowdAnswer == 'charging' && _h._health['charging'] != true) return null;
    // the picture's size decides wide (3 x 2 pieces) or tall (2 x 3); a first cut of the whole area tells it
    final first = await compute(askodoxEyesCrowdSquares, (jpeg, [area.toJson()]));
    if (first == null) return null;
    final wide = (area.r - area.l) * first.w >= (area.b - area.t) * first.h;
    final tiles = askodoxEyesCrowdTiles(area, wide: wide);
    final cut = await compute(askodoxEyesCrowdSquares, (jpeg, [for (final t in tiles) t.toJson()]));
    if (cut == null) return null;
    final v = AskodoxAiVision.instance;
    Future<List<AskodoxAiThing>?> see(AskodoxAiSquare square, double min) async {
      final seen = await v.detect(square, minScore: min);
      return seen == null || seen.busy ? null : seen.things;
    }

    final whole = await see(first.squares.first, 0.35);
    if (whole == null) return null;
    final pieces = <(AskodoxEyesBox, List<AskodoxAiThing>)>[];
    for (final (i, piece) in tiles.indexed) {
      final things = await see(cut.squares[i], 0.2);
      if (things == null) return null;
      pieces.add((piece, things));
    }
    return askodoxEyesCrowdPeople(area, whole, pieces);
  }

  /// Crowd counting is on for this phone: always ('yes') or only while it is on the charger ('charging').
  bool get _crowdOn => _h._crowdAnswer == 'yes' || _h._crowdAnswer == 'charging';

  /// అవును = count crowds piece by piece on this phone; సరిచెయ్యి = only while it is on the charger; కాదు = not on
  /// this phone (no more asking). Owner 2026-12-20: the answers are అవును / సరిచెయ్యి / కాదు (no ఆపు). The runner
  /// picks it up on its next start.
  Future<void> _crowdAnswerSet(String answer) async {
    _h._crowdAnswer = answer;
    await askodoxEyesWrite(askodoxEyesCrowdAskPrefs, widget.businessId, {'answer': answer});
    if (answer != 'no' && !AskodoxAiVision.instance.loaded(AskodoxAiKind.detect)) {
      await _peopleAnswerSet('yes');
    }
    if (!mounted) return;
    setState(() => _h._note = answer == 'no'
        ? _h._note
        : (_te
            ? 'సరే. గుంపుని భాగాలుగా చూసి మనుషులను లెక్కపెడతాను${answer == 'charging' ? ' (ఛార్జర్‌కి పెట్టి ఉన్నప్పుడు మాత్రమే)' : ''}. చూడటం మళ్ళీ మొదలుపెట్టండి.'
            : askodoxFill('OK. Crowds are counted piece by piece{0}. Start the run again.', [answer == 'charging' ? askodoxWordsFor(' (only while on the charger)') : ''])));
  }

  /// Cameras that count a line (door / goods-in) or watch a big people spot: crowd counting helps them.
  bool get _crowdHelps => _h._phone.cams.any((c) =>
      c.on &&
      (c.line != null ||
          c.allSpots.any((s) =>
              s.dwell &&
              askodoxEyesPeoplePlaces.contains(s.place) &&
              (s.box.r - s.box.l) * (s.box.b - s.box.t) >= askodoxEyesCrowdTileArea * 0.7)));

  /// "Count crowds piece by piece?" with the owner's caution (it heats this phone), or the "on" line with సరిచెయ్యి.
  Widget? _crowdCard(bool te) {
    if (_h._runner == null || !_crowdHelps) return null;
    if (_crowdOn && !_h._crowdEditing) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            child: Text(
                te
                    ? 'గుంపు లెక్క: భాగాలుగా చూస్తున్నాను${_h._crowdAnswer == 'charging' ? ' (ఛార్జర్‌లో ఉన్నప్పుడు)' : ' (ఫోన్ వేడెక్కుతుంది, ఛార్జర్‌కి పెట్టి ఉంచండి)'}.'
                    : askodoxFill('Crowd counting: piece by piece{0}.', [_h._crowdAnswer == 'charging' ? askodoxWordsFor(' (while on the charger)') : askodoxWordsFor(' (the phone gets warm; keep it on the charger)')]),
                key: const ValueKey('askodoxEyesCrowdOn'),
                style: TextStyle(color: AskodoxLook.muted)),
          ),
          TextButton(
              key: const ValueKey('askodoxEyesCrowdEdit'),
              onPressed: () => setState(() => _h._crowdEditing = true),
              child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
        ]),
      );
    }
    if (_h._crowdAnswer == 'no' && !_h._crowdEditing) return null;
    void answer(String a) {
      _h._crowdEditing = false;
      unawaited(_crowdAnswerSet(a));
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesCrowdAsk'),
        te: te,
        busy: _h._busy,
        title: askodoxWords(te, 'రద్దీలో మనుషుల లెక్క', 'Counting people in a crowd'),
        line: askodoxWords(te, 'రద్దీని భాగాలుగా చూసి మనుషులను సరిగ్గా లెక్కపెట్టనా? (పరీక్షలో 4 మంది బదులు 18 మందిని చూసింది.)\n'
                'జాగ్రత్త: ఈ ఫోన్ వేడెక్కుతుంది, బ్యాటరీ త్వరగా పాడయ్యే అవకాశం ఉంది. ఛార్జర్‌కి పెట్టి ఉంచండి, '
                'లేదా ఒక పాత ఫోన్‌ని కెమెరా ఫోన్‌గా పెట్టి మీ CCTV / DVR ని దానికి కలపండి. మీ ఇష్టం.', 'Count people in a crowd piece by piece? (In the test it saw 18 people instead of 4.)\n'
                'Careful: this phone gets warm and its battery may wear out sooner. Keep it on the charger, '
                'or use an old phone as the camera phone and connect your CCTV / DVR to it. Your choice.'),
        yesLabel: askodoxWords(te, 'లెక్కపెట్టు', 'Count'),
        editLabel: askodoxWords(te, 'ఛార్జర్‌లో ఉన్నప్పుడే', 'Only on the charger'),
        noLabel: askodoxWords(te, 'వద్దు', 'No'),
        yes: () => answer('yes'),
        edit: () => answer('charging'),
        no: () => answer('no'),
      ),
    );
  }

  /// yes = download the AI file now (one time); no = not this time (the third no in a row = never ask on this
  /// phone; the crowd card's yes still downloads it).
  Future<void> _peopleAnswerSet(String answer) async {
    _h._peopleAskNow = false;
    if (answer == 'no') {
      final (kept, nos) = await _thirdNo(askodoxEyesPeopleAskPrefs, answer);
      if (kept == 'no') {
        await askodoxEyesWrite(askodoxEyesPeopleAskPrefs, widget.businessId, {'answer': '', 'nos': nos});
        if (mounted) setState(() {});
        return;
      }
      answer = kept;
    }
    _h._peopleAnswer = answer;
    await askodoxEyesWrite(askodoxEyesPeopleAskPrefs, widget.businessId, {'answer': answer});
    if (answer != 'yes' || !mounted) {
      setState(() {});
      return;
    }
    setState(() {
      _h._busy = true;
      _h._note = askodoxWords(_te, 'AI ఫైల్ దించుతున్నాను...', 'Downloading the AI file...');
    });
    final problem = await AskodoxAiVision.instance.ready(AskodoxAiKind.detect);
    if (problem != null) {
      // not downloaded: ask again on the next start
      _h._peopleAnswer = '';
      await askodoxEyesWrite(askodoxEyesPeopleAskPrefs, widget.businessId, {'answer': ''});
    }
    if (!mounted) return;
    setState(() {
      _h._busy = false;
      _h._note = problem == null
          ? (askodoxWords(_te, 'ఇప్పుడు మనుషులను AI తో లెక్కపెడతాను (ఈ ఫోన్‌లోనే).', 'People are now counted with the AI (on this phone).'))
          : (askodoxWords(_te, 'AI ఫైల్ దించలేకపోయాను. నెట్ చూసి, తర్వాత మళ్ళీ అడుగుతాను.', 'Could not download the AI file. Check the internet; I will ask again later.'));
    });
  }

  /// "Download the AI file for people counts?" on the run card, or null.
  Widget? _peopleCard(bool te) {
    if (_h._runner == null || !_h._peopleAskNow || _h._peopleAnswer.isNotEmpty) return null;
    final mb = askodoxAiModels[AskodoxAiKind.detect]!.megabytes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesPeopleAsk'),
        te: te,
        busy: _h._busy,
        title: askodoxWords(te, 'మనుషుల లెక్క', 'People counts'),
        line: te
            ? 'మనుషుల లెక్కకు AI ఫైల్ ($mb MB) దించనా? ఒకసారే, ఈ ఫోన్‌లోనే నడుస్తుంది. ఎంతమంది అని మాత్రమే, ముఖాలు / ఎవరో చూడదు.'
            : askodoxFill('Download the AI file for counting people ({0} MB)? Only once; it runs on this phone only. It counts people; it never checks faces or who they are.', [mb]),
        yes: () => _peopleAnswerSet('yes'),
        no: () => _peopleAnswerSet('no'),
      ),
    );
  }

  /// "Someone keeps turning camera N. Leave it as it is this time?" on the run card, or null. అవును = not turned back
  /// for this run ('yes'); సరిచెయ్యి = its saved place is forgotten, never turned back ('stop'; set it again in setup
  /// with "keep this place"); కాదు = keep turning it back ('no').
  Widget? _ptzCard(bool te) {
    final cam = _h._runner?.ptzAsks.firstOrNull;
    if (cam == null) return null;
    Future<void> answer(String a) async {
      await _h._runner?.ptzAnswer(cam.no, a);
      if (a == 'stop') _h._phone = _h._runner?.phone ?? _h._phone;
      setState(() {});
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: ValueKey('askodoxEyesPtzAsk-${cam.no}'),
        te: te,
        title: askodoxWords(te, 'కెమెరా తిప్పుతున్నారు', 'Camera being turned'),
        line: te
            ? '${cam.label(true)} ని ఎవరో మళ్ళీ మళ్ళీ తిప్పుతున్నారు. ఈ సారికి అలాగే వదిలేయనా?'
            : askodoxFill('Someone keeps turning {0}. Leave it as it is this time?', [cam.label(false)]),
        yesLabel: askodoxWords(te, 'ఈ సారికి వదిలేయి', 'Leave it this time'),
        editLabel: askodoxWords(te, 'ఇక తిరిగి పెట్టొద్దు', 'Never turn it back'),
        noLabel: askodoxWords(te, 'తిరిగి పెట్టు', 'Turn it back'),
        yes: () => answer('yes'),
        edit: () => answer('stop'),
        no: () => answer('no'),
      ),
    );
  }

  // ---------------------------------------------------------------------------------------------- build

  /// The small preview on the run card: the plugin camera that is open now (none while both run natively).
  /// Another business's camera eyes watch on this phone (one camera eyes run per phone): stop that one to set up
  /// or start this one.
  Widget _otherCard(bool te) => AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesOtherRun'),
        te: te,
        busy: _h._busy,
        title: askodoxWords(te, 'కెమెరా', 'Camera'),
        line: askodoxWords(te, 'ఈ ఫోన్ కెమెరా ఇంకో షాప్ కోసం చూస్తోంది. అది ముగించి ఈ షాప్‌కి మొదలుపెట్టనా?', 'This phone\'s camera is watching for another shop. End that and start this shop?'),
        yesLabel: askodoxWords(te, 'ఈ షాప్‌కి మొదలుపెట్టు', 'Start for this shop'),
        noLabel: askodoxWords(te, 'అక్కడే చూడనివ్వు', 'Let it watch there'),
        yes: () async {
          setState(() => _h._busy = true);
          await _session.stop();
          _session.holdFor(widget.businessId, () => _h);
          _h._busy = false;
          setState(() => _other = false);
          await _load();
        },
        no: _leave,
      );

  /// The other shop's watch goes on, untouched: this page is left.
  void _leave() {
    final nav = Navigator.of(context);
    nav.canPop() ? nav.pop() : context.go('/pos/${widget.businessId}');
  }

  /// The IP / RTSP camera cards' middle answer, in the order it acts: on with the cameras [added], the next one found
  /// ([more]), else this phone's own camera.
  String _otherCamLabel(bool te, {required bool added, required bool more}) => added
      ? (askodoxWords(te, 'వీటితో ముందుకు', 'Go on with these'))
      : (more ? (askodoxWords(te, 'తర్వాతి కెమెరా', 'Next camera')) : (askodoxWords(te, 'ఫోన్ కెమెరా వాడు', 'Use the phone camera')));

  /// Phase 3 H: an RTSP recorder / camera found on port 554 (or an address typed by the installer), its brand and
  /// the sign-in typed once.
  Widget _rtspCard(bool te) {
    final f = _h._rtspFound.elementAtOrNull(_h._rtspAt);
    final brand = _h._rtspBrand;
    final typing = brand == AskodoxRtspBrand.generic;
    final lang = te ? 'te' : 'en';
    final help = askodoxRtspAccountHelp(brand, lang);
    return AskodoxEyesAsk(
      key: const ValueKey('askodoxEyesRtsp'),
      te: te,
      busy: _h._busy,
      title: askodoxWords(te, 'RTSP కెమెరా', 'RTSP camera'),
      line: typing
          ? (askodoxWords(te, 'కెమెరా RTSP అడ్రస్ (rtsp://192.168...) పెట్టండి. ఇది ఈ ఫోన్‌లోనే ఉంటుంది.', 'Type the camera\'s RTSP address (rtsp://192.168...). It stays on this phone.'))
          : f == null
              ? (!_h._rtspLooked
                  ? (askodoxWords(te, 'Wi-Fi లో RTSP కెమెరాలు వెతకనా?', 'Look for RTSP cameras on the Wi-Fi?'))
                  : (askodoxWords(te, 'RTSP కెమెరా ఏదీ దొరకలేదు. అడ్రస్ తెలిస్తే "RTSP address" ఎంచుకుని పెట్టండి. మళ్ళీ వెతకనా?', 'No RTSP camera found. If you know its address, pick "RTSP address" and type it. Look again?')))
              : (te
                  ? '${brand.label} ${f.host} దొరికింది. బ్రాండ్ సరిచూసి యూజర్, పాస్‌వర్డ్ ఒక్కసారి పెట్టండి. ఇవి ఈ ఫోన్‌లోనే ఉంటాయి, ASKODOX కి వెళ్ళవు.'
                  : askodoxFill('Found {0} at {1}. Check the brand and type the user and password once. They stay on this phone; they never go to ASKODOX.', [brand.label, f.host])),
      yesLabel: f == null && !typing ? (askodoxWords(te, 'వెతుకు', 'Look')) : (askodoxWords(te, 'కెమెరాలు చూడు', 'Look at the cameras')),
      yes: f == null && !typing ? () => unawaited(_findRtsp()) : () => unawaited(_addRtsp()),
      editLabel: _otherCamLabel(te,
          added: _h._pictures.keys.any(askodoxEyesIsRtsp), more: f != null && _h._rtspAt + 1 < _h._rtspFound.length),
      noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
      edit: () {
        if (_h._pictures.keys.any(askodoxEyesIsRtsp)) {
          unawaited(_toHelpers());
        } else if (f != null && _h._rtspAt + 1 < _h._rtspFound.length) {
          setState(() {
            _h._rtspAt++;
            _h._rtspTrouble = AskodoxRtspTrouble.none;
            _rtspPick();
          });
        } else {
          unawaited(_openPhoneCam());
        }
      },
      no: () => setState(() => _h._step = _Step.dvr),
      chips: [
        for (final (i, o) in _h._rtspFound.indexed)
          _chip('askodoxEyesRtspFound-$i', '${_h._rtsp.any((s) => s.host == o.host) ? '✓ ' : ''}${o.host}',
              i == _h._rtspAt, () => setState(() {
            _h._rtspAt = i;
            _h._rtspTrouble = AskodoxRtspTrouble.none;
            _rtspPick();
          })),
        for (final b in AskodoxRtspBrand.values)
          _chip('askodoxEyesRtspBrand-${b.name}', b == AskodoxRtspBrand.generic ? 'RTSP address' : b.label,
              brand == b, () => setState(() {
            _h._rtspBrand = b;
            _h._rtspTrouble = AskodoxRtspTrouble.none;
          })),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (_h._rtspTrouble != AskodoxRtspTrouble.none)
          Text(askodoxRtspTroubleWords(_h._rtspTrouble, lang, brand: brand),
              key: const ValueKey('askodoxEyesRtspTrouble'), style: TextStyle(color: AskodoxLook.warnStrong)),
        if (help != null)
          AskodoxTeach(
            id: 'camera-eyes',
            te: te,
            ask: false, // the line at the end of this card asks
            child: Text(help, key: const ValueKey('askodoxEyesRtspHelp'), style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ),
        if (typing)
          TextField(
            key: const ValueKey('askodoxEyesRtspUrl'),
            controller: _rtspUrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'rtsp://'),
          ),
        if (f != null || typing) ...[
          TextField(
            key: const ValueKey('askodoxEyesRtspUser'),
            controller: _rtspUserCtl,
            decoration: InputDecoration(labelText: askodoxWords(te, 'యూజర్', 'User')),
          ),
          TextField(
            key: const ValueKey('askodoxEyesRtspPass'),
            controller: _rtspPass,
            obscureText: true,
            decoration: InputDecoration(labelText: askodoxWords(te, 'పాస్‌వర్డ్', 'Password')),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: AskodoxTeach(
            id: 'camera-eyes',
            te: te,
            child: Text(
              askodoxWords(te, 'RTSP కెమెరాలు నలుపు తెలుపు బొమ్మ మాత్రమే ఇస్తాయి: లెక్కలు, రాత్రి కాపలా చేస్తాయి, కాటా అంకెలు చదవవు. కాటాకి ఫోన్ కెమెరా / DVR కెమెరా వాడండి.', 'RTSP cameras give a grey picture only: they count and guard at night, but cannot read scale digits. Use the phone camera / a DVR camera for the scale.'),
              key: const ValueKey('askodoxEyesRtspNoScale'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ),
        ),
      ]),
    );
  }

  CameraController? get _previewCtrl {
    final c = _h._dualPhone != null ? _h._dualPhone!.controller : _h._phoneCam?.controller;
    return c != null && c.value.isInitialized ? c : null;
  }

  Widget _chip(String key, String label, bool on, VoidCallback tap) =>
      ChoiceChip(key: ValueKey(key), label: Text(label), selected: on, onSelected: (_) => tap());

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_other) return _otherCard(te);
    final cards = <Widget>[];
    switch (_h._step) {
      case _Step.dvr:
        final brandName = askodoxCamBrandName(_h._brand);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesDvr'),
          te: te,
          busy: _h._busy,
          title: te ? 'DVR' : 'DVR',
          line: _h._host.isEmpty
              ? (askodoxWords(te, 'DVR (CCTV) ఇంకా దొరకలేదు. ఈ ఫోన్ కెమెరాతోనే చూడనా?', 'No DVR (CCTV) found yet. Shall this phone\'s own camera watch?'))
              : (te ? '$brandName DVR ${_h._host} దొరికింది. ఇదేనా?' : askodoxFill('Found {0} DVR at {1}. Is this it?', [brandName, _h._host])),
          yesLabel: _h._host.isEmpty ? (askodoxWords(te, 'ఫోన్ కెమెరాతో చూడు', 'Use the phone camera')) : null,
          yes: _h._host.isEmpty ? _openPhoneCam : () => setState(() => _h._step = _Step.password),
          editLabel: _h._host.isEmpty ? (askodoxWords(te, 'మళ్ళీ వెతుకు', 'Look again')) : null,
          // the middle answer = the next DVR found, or look again
          edit: () {
            final i = _h._found.indexWhere((f) => f.host == _h._host);
            if (i >= 0 && i + 1 < _h._found.length) {
              setState(() {
                _h._host = _h._found[i + 1].host;
                _h._brand = _h._found[i + 1].brand;
              });
            } else {
              unawaited(_scan());
            }
          },
          chips: [
            if (_h._host.isNotEmpty)
              _chip('askodoxEyesUsePhone', askodoxWords(te, '+ ఈ ఫోన్ కెమెరా కూడా', '+ this phone\'s camera too'), _h._usePhone,
                  () => setState(() => _h._usePhone = !_h._usePhone)),
            for (final b in askodoxCamBrands)
              _chip('askodoxEyesBrand-$b', askodoxCamBrandName(b), _h._brand == b, () => setState(() => _h._brand = b)),
            ActionChip(
                key: const ValueKey('askodoxEyesOnvifOpen'),
                label: Text(askodoxWords(te, 'IP కెమెరాలు (ONVIF)', 'IP cameras (ONVIF)')),
                onPressed: _h._busy ? null : _openOnvif),
            ActionChip(
                key: const ValueKey('askodoxEyesRtspOpen'),
                label: Text(askodoxWords(te, 'RTSP కెమెరా / XMEye DVR', 'RTSP camera / XMEye DVR')),
                onPressed: _h._busy ? null : _openRtsp),
          ],
        ));
      case _Step.onvif:
        final f = _h._onvifFound.elementAtOrNull(_h._onvifAt);
        final fName = f == null ? '' : (f.name.isNotEmpty ? f.name : (f.hardware.isNotEmpty ? f.hardware : f.host));
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesOnvif'),
          te: te,
          busy: _h._busy,
          title: askodoxWords(te, 'IP కెమెరాలు (ONVIF)', 'IP cameras (ONVIF)'),
          line: f == null
              ? (!_h._onvifLooked
                  ? (askodoxWords(te, 'Wi-Fi లో IP కెమెరాలు వెతకనా?', 'Look for IP cameras on the Wi-Fi?'))
                  : (askodoxWords(te, 'IP కెమెరా ఏదీ జవాబు ఇవ్వలేదు. చాలా కెమెరాల్లో ONVIF ఆఫ్‌లో ఉంటుంది: ఇన్‌స్టాలర్‌ని ONVIF ఆన్ చేసి ONVIF యూజర్ పెట్టమనండి (మెసేజ్ కింద ఉంది). మళ్ళీ వెతకనా?', 'No IP camera answered. Many cameras have ONVIF off: ask the installer to turn ONVIF on and add an ONVIF user (message below). Look again?')))
              : (te
                  ? '"$fName" (${f.host}) దొరికింది. ONVIF యూజర్, పాస్‌వర్డ్ ఒక్కసారి పెట్టండి. ఇవి ఈ ఫోన్‌లోనే ఉంటాయి, ASKODOX కి వెళ్ళవు.'
                  : askodoxFill('Found "{0}" ({1}). Type the ONVIF user and password once. They stay on this phone; they never go to ASKODOX.', [fName, f.host])),
          yesLabel: f == null ? (askodoxWords(te, 'వెతుకు', 'Look')) : (askodoxWords(te, 'కెమెరాలు చూడు', 'Look at the cameras')),
          yes: f == null ? () => unawaited(_findOnvif()) : _tryOnvif,
          editLabel: _otherCamLabel(te,
              added: _h._pictures.keys.any((k) => askodoxEyesIsOnvif(k) || askodoxEyesIsRtsp(k)),
              more: f != null && _h._onvifAt + 1 < _h._onvifFound.length),
          noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
          edit: () {
            if (_h._pictures.keys.any((k) => askodoxEyesIsOnvif(k) || askodoxEyesIsRtsp(k))) {
              unawaited(_toHelpers());
            } else if (f != null && _h._onvifAt + 1 < _h._onvifFound.length) {
              setState(() {
                _h._onvifAt++;
                _onvifKeepSignIn();
              });
            } else {
              unawaited(_openPhoneCam());
            }
          },
          no: () => setState(() => _h._step = _Step.dvr),
          chips: [
            for (final (i, o) in _h._onvifFound.indexed)
              _chip('askodoxEyesOnvifFound-$i', '${_h._onvif.any((s) => s.host == o.host) ? '✓ ' : ''}${o.name.isNotEmpty ? o.name : o.host}',
                  i == _h._onvifAt, () => setState(() {
                _h._onvifAt = i;
                _onvifKeepSignIn();
              })),
            if (f != null)
              for (final u in const ['admin', 'onvif'])
                _chip('askodoxEyesOnvifUser-$u', u, _onvifUser == u, () => setState(() => _onvifUserCtl.text = u)),
            if (f == null && _h._onvifLooked)
              ActionChip(
                  key: const ValueKey('askodoxEyesOnvifInstaller'),
                  label: Text(askodoxWords(te, 'ఇన్‌స్టాలర్‌కి మెసేజ్ కాపీ', 'Copy message for the installer')),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _installerNote));
                    setState(() => _h._note = askodoxWords(te, 'మెసేజ్ కాపీ అయింది. WhatsApp లో ఇన్‌స్టాలర్‌కి పంపండి.', 'Message copied. Send it to the installer on WhatsApp.'));
                  }),
          ],
          child: f == null
              ? null
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                    key: const ValueKey('askodoxEyesOnvifUserField'),
                    controller: _onvifUserCtl,
                    decoration: InputDecoration(labelText: askodoxWords(te, 'ONVIF యూజర్', 'ONVIF user')),
                    onChanged: (_) => setState(() {}),
                  ),
                  TextField(
                    key: const ValueKey('askodoxEyesOnvifPass'),
                    controller: _onvifPass,
                    obscureText: true,
                    decoration: InputDecoration(labelText: askodoxWords(te, 'ONVIF పాస్‌వర్డ్', 'ONVIF password')),
                  ),
                ]),
        ));
      case _Step.rtsp:
        cards.add(_rtspCard(te));
      case _Step.phoneCam:
        final ctrl = _h._phoneCam?.controller;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPhoneCam'),
          te: te,
          busy: _h._busy,
          title: askodoxWords(te, 'ఫోన్‌ని ఎక్కడ పెట్టాలి', 'Where to place the phone'),
          line: askodoxEyesStandLine(_h._stand, te),
          yesLabel: askodoxWords(te, 'ఇలా సరే', 'This is fine'),
          editLabel: askodoxWords(te, 'DVR వెతుకు', 'Look for a DVR'),
          noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
          yes: _h._stand == AskodoxEyesStand.waiting ? null : _phonePlaced,
          edit: () async {
            await _phoneOff();
            setState(() => _h._step = _Step.dvr);
            unawaited(_scan());
          },
          no: () async {
            await _phoneOff();
            setState(() => _h._step = _Step.dvr);
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (ctrl != null && ctrl.value.isInitialized)
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(ctrl))),
            AskodoxTeach(
              id: 'camera-eyes',
              te: te,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (k, tTe, tEn) in const [
                  ('high', 'ఎత్తుగా: తల పైన, గోడ / స్టాండ్', 'High: above head height, wall or stand'),
                  ('path', 'దించే దారి + కాటా కనిపించాలి', 'Unloading path + scale in view'),
                  ('charge', 'ఛార్జర్ పెట్టి ఉంచండి', 'Keep it on the charger'),
                ])
                  Text('• ${te ? tTe : askodoxInWords(tEn)}', key: ValueKey('askodoxEyesStandTip-$k')),
              ]),
            ),
          ]),
        ));
        cards.add(Text(
            _eventAiAnswer == 'yes' && !_eventAiNever
                ? askodoxWords(te, 'లైవ్‌గా లెక్కపెడుతుంది. రికార్డింగ్ ఈ ఫోన్‌లో మాత్రమే (చివరి 2 రోజులు, మార్చవచ్చు). ఏదైనా మారితే ఒక్క ఫోటో (ముఖాలు, రాతలు మసకగా) AI కి వెళ్తుంది, అక్కడ ఉంచరు.', 'It counts live. Recording stays on this phone only (last 2 days, changeable). When something changes, ONE photo (faces and writing blurred) goes to the AI and is not kept.')
                : askodoxWords(te, 'లైవ్‌గా లెక్కపెడుతుంది. రికార్డింగ్ ఈ ఫోన్‌లో మాత్రమే (చివరి 2 రోజులు, మార్చవచ్చు), ఫోటోలు ASKODOX కి వెళ్ళవు.', 'It counts live. Recording stays on this phone only (last 2 days, changeable); no photos go to ASKODOX.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
      case _Step.view:
        final ctrl = _h._phoneCam?.controller;
        cards.add(AskodoxEyesViewCard(
          te: te,
          view: _h._view,
          looking: _h._viewLooking,
          note: _h._viewNote,
          showing: _h._viewShow,
          job: _viewWant,
          jobs: _viewJobs.take(6).toList(),
          onJob: (o) => _viewPick(o.key),
          onKeep: () => unawaited(_viewKeep()),
          onShow: () {
            setState(() => _h._viewShow = true);
            if (_h._view != null) _say(askodoxEyesViewMove(_h._view!, te));
          },
          onOther: () {
            _h._viewShow = false;
            _viewPick('');
          },
          onAgain: () => unawaited(_viewLook()),
          onBack: () {
            _h._viewTurn++;
            _h._viewLooking = false;
            _h._standTick?.cancel();
            unawaited(_openPhoneCam());
          },
          preview: ctrl == null || !ctrl.value.isInitialized
              ? null
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(ctrl))),
        ));
      case _Step.frontCam:
        final fctrl = _h._frontCam?.controller;
        final standOk = _h._stand == AskodoxEyesStand.ok || _h._stand == AskodoxEyesStand.waiting;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesFrontCam'),
          te: te,
          busy: _h._busy,
          title: askodoxWords(te, 'ముందు కెమెరా కూడా?', 'The front camera too?'),
          line: standOk ? _frontLine : askodoxEyesStandLine(_h._stand, te),
          yesLabel: askodoxWords(te, 'అవును, ఇది కూడా', 'Yes, this too'),
          yes: _h._stand == AskodoxEyesStand.waiting ? null : _frontPlaced,
          no: _frontOff,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (fctrl != null && fctrl.value.isInitialized)
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(fctrl))),
            // where the pictures go and what is never looked at: these lines always stand
            Text('• ${askodoxWords(te, 'రికార్డింగ్ ఈ ఫోన్‌లో మాత్రమే', 'Recording stays on this phone')}',
                key: const ValueKey('askodoxEyesFrontTip-local')),
            if (_noGuess)
              Text('• ${askodoxWords(te, 'AI చూడదు: బాక్సులు మీరే గీయాలి', 'AI does not look: you draw the boxes')}',
                  key: const ValueKey('askodoxEyesFrontTip-noGuess'))
            else
              Text('• ${askodoxWords(te, 'AI చూసే ముందు ముఖాలు మసక', 'Faces blurred before the AI guess')}',
                  key: const ValueKey('askodoxEyesFrontTip-blur')),
            if (widget.plan['private_rooms'] == true)
              Text('• ${askodoxWords(te, 'ట్రయల్ / చేంజింగ్ రూమ్ వైపు పెట్టకండి', 'Never point it at a trial or changing room')}',
                  key: const ValueKey('askodoxEyesFrontTip-private')),
          ]),
        ));
      case _Step.helpers:
        final known = {for (final l in _h._phone.helpers.values) l.id};
        final fresh = [for (final f in _h._helpersFound) if (!known.contains(f.id)) f];
        final picked = fresh.where((f) => _h._helpersPicked.contains(f.id)).length;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesHelpers'),
          te: te,
          busy: _h._busy,
          title: askodoxWords(te, 'పాత ఫోన్లు కెమెరాలుగా', 'Old phones as cameras'),
          line: fresh.isEmpty
              ? (te
                  ? '${_h._phone.helpers.isEmpty ? 'కొత్త కెమెరాలు కొనక్కర్లేదు. ' : ''}పాత ఫోన్‌లో ASKODOX తెరిచి → కెమెరా → "ఇది పాత ఫోన్: ఇంకో కెమెరా" నొక్కండి. రెండు ఫోన్లు ఒకే Wi-Fi లో ఉండాలి; Wi-Fi లేకపోతే ఈ ఫోన్ హాట్‌స్పాట్ ఆన్ చేసి పాత ఫోన్లను దానికి కలపండి. తర్వాత మళ్ళీ వెతకనా?'
                  : askodoxFill('{0}On the old phone open ASKODOX → Camera → "This is an old phone: one more camera". Both phones must be on the same Wi-Fi; with no Wi-Fi, turn on this phone\'s hotspot and join the old phones to it. Look again?', [_h._phone.helpers.isEmpty ? askodoxWordsFor('No need to buy cameras. ') : '']))
              : (te
                  ? '${fresh.length} పాత ఫోన్లు దొరికాయి. $picked కెమెరాలుగా కలపనా? ప్రతి ఫోన్‌లో కూడా "అవును" నొక్కాలి.'
                  : askodoxFill('Found {0} old phones. Add {1} as cameras? Tap "yes" on each of those phones too.', [fresh.length, picked])),
          yesLabel: fresh.isEmpty ? (askodoxWords(te, 'మళ్ళీ వెతుకు', 'Look again')) : (askodoxWords(te, 'కలుపు', 'Add')),
          yes: fresh.isEmpty ? _scanHelpers : (picked == 0 ? null : _pairHelpers),
          // back to the DVR card to change the cameras; the last one goes on with the cameras there are
          editLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
          noLabel: _h._phone.helpers.isEmpty
              ? (askodoxWords(te, 'పాత ఫోన్లు వద్దు', 'No old phones'))
              : (askodoxWords(te, 'వీటితో ముందుకు', 'Go on with these')),
          edit: () => setState(() => _h._step = _Step.dvr),
          no: _toCams,
          chips: [
            for (final f in fresh)
              _chip('askodoxEyesHelperFound-${f.id}',
                  '${f.name.isEmpty ? f.host : f.name}${f.charging == false ? (askodoxWords(te, ' (ఛార్జింగ్ లేదు)', ' (not charging)')) : ''}',
                  _h._helpersPicked.contains(f.id), () => setState(() {
                if (!_h._helpersPicked.remove(f.id)) _h._helpersPicked.add(f.id);
              })),
          ],
          child: _h._phone.helpers.isEmpty
              ? null
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final e in _h._phone.helpers.entries)
                    Text('✓ ${AskodoxEyesCam(no: e.key).label(te)}${e.value.name.isEmpty ? '' : ' (${e.value.name})'}',
                        key: ValueKey('askodoxEyesHelperLinked-${e.key}')),
                ]),
        ));
        cards.add(Text(
            askodoxWords(te, 'పాత ఫోన్లు చిన్న బొమ్మలు షాప్ Wi-Fi లోనే ఈ ఫోన్‌కి పంపుతాయి.', 'Old phones send small pictures to this phone over the shop Wi-Fi only.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        cards.add(AskodoxTeach(
          id: 'camera-eyes',
          te: te,
          child: Text(
              askodoxWords(te, 'Bluetooth బొమ్మలకి చాలా నెమ్మది, అందుకే Wi-Fi / హాట్‌స్పాట్.', 'Bluetooth is too slow for pictures, so use Wi-Fi / hotspot.'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
        ));
      case _Step.password:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPassword'),
          te: te,
          busy: _h._busy,
          title: askodoxWords(te, 'DVR పాస్‌వర్డ్', 'DVR password'),
          line: te
              ? 'DVR పాస్‌వర్డ్ ఈ ఫోన్‌లోనే ఉంటుంది, ASKODOX కి వెళ్ళదు. యూజర్: ${_h._user}'
              : askodoxFill('The DVR password stays on this phone; it never goes to ASKODOX. User: {0}', [_h._user]),
          yesLabel: askodoxWords(te, 'కెమెరాలు చూడు', 'Look at the cameras'),
          yes: _tryPassword,
          noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
          no: () => setState(() => _h._step = _Step.dvr),
          chips: [
            for (final u in const ['admin', 'user'])
              _chip('askodoxEyesUser-$u', u, _h._user == u, () => setState(() => _h._user = u)),
          ],
          child: TextField(
            key: const ValueKey('askodoxEyesPass'),
            controller: _pass,
            obscureText: true,
            decoration: InputDecoration(labelText: askodoxWords(te, 'పాస్‌వర్డ్', 'Password')),
          ),
        ));
      case _Step.planPick:
        cards.add(AskodoxEyesPlanPick(
          te: te,
          nos: [for (final r in _h._planRows) r.no],
          picked: _h._planMay,
          pictures: _h._pictures,
          onPick: (no) => setState(() {
            if (!_h._planMay.remove(no)) _h._planMay.add(no);
          }),
          onYes: () {
            setState(() => _h._step = _Step.plan);
            unawaited(_planLook());
          },
          // the no = no picture goes anywhere; the owner chooses for every camera himself
          onNo: () => setState(() {
            _h._planMay.clear();
            _h._planRows = [for (final r in _h._planRows) AskodoxEyesPlanRow(no: r.no, asked: true)];
            _h._step = _Step.plan;
          }),
        ));
      case _Step.plan:
        cards.add(AskodoxEyesPlanCard(
          te: te,
          rows: _h._planRows,
          pictures: _h._pictures,
          shopPlan: _shopPlan,
          busy: _h._busy,
          onYes: _planYes,
          onEdit: _h._planRows.any((r) => !r.private) ? _planEditAll : null,
          onNo: () => setState(() {
            _h._step = _Step.dvr;
            _h._note = askodoxWords(te, 'ఏమీ సేవ్ చేయలేదు. కావాలంటే మళ్ళీ మొదలుపెట్టండి.', 'Nothing was saved. Start again when you like.');
          }),
          onTap: _planEdit,
          onAgain: _planLook,
        ));
        if (_h._dvrMore) {
          cards.add(Text(
              askodoxWords(te, 'ఈ DVR లో 16 కంటే ఎక్కువ కెమెరాలు ఉన్నాయి. మొదటి 16 మాత్రమే చూశాను.', 'This DVR has more than 16 cameras. I looked at the first 16 only.'),
              key: const ValueKey('askodoxEyesPlanMore'),
              style: TextStyle(color: AskodoxLook.warnStrong)));
        }
        if (_h._planRows.any((r) => r.ready && r.task!.runs == 'rack')) {
          cards.add(Align(
              alignment: AlignmentDirectional.centerStart,
              child: ActionChip(
                  key: const ValueKey('askodoxEyesPlanRacks'),
                  label: Text(askodoxWords(te, 'ఖాళీ అరలు: షాప్ కెమెరాల పేజీ తెరువు', 'Empty shelves: open the shop cameras page')),
                  onPressed: () => context.push('/pos/${widget.businessId}/cameras'))));
        }
      case _Step.planEdit:
        final row = _h._planRows[_h._planAt];
        cards.add(AskodoxEyesPlanEdit(
          te: te,
          row: row,
          at: _h._planAt,
          count: _h._planRows.length,
          options: _planOptions,
          shopPlan: _shopPlan,
          picture: _h._pictures[row.no],
          onRow: (r) => _planSet(_h._planAt, r),
          onDone: _planRowDone,
        ));
      case _Step.planAsk:
        final ask = _h._planAsks.first;
        final pic = _h._pictures[ask.no];
        final bill = ask.place == 'counter_bill';
        cards.add(AskodoxEyesAsk(
          key: ValueKey('askodoxEyesPlanAsk-${ask.no}-${ask.place}'),
          te: te,
          title: '${AskodoxEyesCam(no: ask.no).label(te)}: ${_placeName(ask.place)}',
          line: bill
              ? askodoxWords(te, 'ఈ కౌంటర్ మీద సరుకు పెట్టి ఆగినప్పుడు "బిల్లు వేయనా?" అని మీ ఫోన్‌లో అడగనా? మీ అవును లేకుండా బిల్లు పడదు.', 'When goods are put down on this counter and stay still, shall I ask "make the bill?" on your phone? No bill is made without your yes.')
              : askodoxWords(te, 'ఈ చోటు ఎంతసేపు ఖాళీగా ఉందో లెక్క పెట్టనా? మనుషుల పేర్లు, ముఖాలు ఏమీ ఉండవు.', 'Shall I note how long this place is empty? No names and no faces.'),
          yes: () => _planAskDone(true),
          no: () => _planAskDone(false),
          child: pic == null
              ? null
              : AskodoxEyesPicture(
                  jpeg: pic, spots: [AskodoxEyesSpot(id: 'ask', place: ask.place, box: ask.box, ref: const [0])]),
        ));
        if (bill) {
          cards.add(Text(
              askodoxWords(te, 'అప్పుడు ఒక్క ఫోటో ఏఐకి వెళ్తుంది. PIN ప్యాడ్, ముఖాలు ఈ ఫోన్‌లోనే మసక చేస్తాను. ఫోటో దాచను.', 'Then one picture goes to the AI. The PIN pad and faces are blurred on this phone first. The picture is not kept.'),
              key: const ValueKey('askodoxEyesPlanAskPrivacy'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.cams:
        if (_h._draft.isNotEmpty) {
          final cam = _h._draft[_h._camAt];
          final pic = _h._pictures[cam.no];
          final hasLine = _places.where((p) => p['key'] == cam.place).firstOrNull?['pieces'] is List &&
              ((_places.firstWhere((p) => p['key'] == cam.place)['pieces'] as List).contains('line'));
          cards.add(AskodoxEyesAsk(
            key: ValueKey('askodoxEyesCam-${cam.no}'),
            te: te,
            busy: _h._busy,
            title: '${cam.label(te)} (${_h._camAt + 1}/${_h._draft.length})',
            line: te
                ? 'ఇది "${_placeName(cam.place)}" అనుకుంటున్నాను.${hasLine ? ' నారింజ గీత దాటితే లెక్క (పచ్చ చుక్క = లోపల). గీత మార్చాలంటే ఫోటో పై రెండు చోట్ల నొక్కండి.' : ''} సరేనా?'
                : askodoxFill('I think this is "{0}".{1} OK?', [_placeName(cam.place), hasLine ? askodoxWordsFor(' Crossing the orange line is counted (green dot = inside). Tap two points on the picture to move the line.') : '']),
            yes: () => _camDone(true),
            // సరిచెయ్యి = the next place guess; the last one = this camera off
            edit: _nextPlace,
            noLabel: askodoxWords(te, 'ఈ కెమెరా వద్దు', 'Not this camera'),
            no: () => _camDone(false),
            chips: [
              if (hasLine)
                _chip('askodoxEyesInside-${cam.no}', askodoxWords(te, 'లోపల వైపు మార్చు', 'Swap inside / outside'), false, () {
                  final l = cam.line;
                  if (l == null) return;
                  setState(() => _h._draft[_h._camAt] = cam.copyWith(
                      line: AskodoxEyesLine(l.x1, l.y1, l.x2, l.y2, inside: l.inside == 'a' ? 'b' : 'a')));
                }),
              if (_ptzOf(cam.no) != null && !_h._ptzNo.contains(cam.no))
                _chip(
                    'askodoxEyesPtzKeep-${cam.no}',
                    askodoxWords(te, 'ఇది తిరిగే కెమెరా: ఈ చోటే ఉంచు', 'Turning camera: keep this place'),
                    cam.ptz.isNotEmpty,
                    () => unawaited(_ptzKeep(cam))),
            ],
            child: pic == null
                ? null
                : AskodoxEyesPicture(
                    jpeg: pic,
                    line: hasLine ? cam.line : null,
                    zone: cam.zone,
                    display: cam.display,
                    onLine: hasLine ? (l) => setState(() => _h._draft[_h._camAt] = cam.copyWith(line: l)) : null,
                  ),
          ));
          cards.add(Text(
              _noGuess ? askodoxWords(te, 'ఫోటో ఈ ఫోన్‌లోనే ఉంటుంది. ఇక్కడ ఏఐకి ఏ ఫోటో వెళ్ళదు: చోటు మీరే చెప్పండి.', 'The picture stays on this phone. Here no picture goes to the AI: you tell the place.') :
              askodoxWords(te, 'ఫోటో ఈ ఫోన్‌లోనే ఉంటుంది. గుర్తించడానికి ఒక్క ఫోటో AI కి వెళ్తుంది, ముఖాలు ఈ ఫోన్‌లోనే మసకబారుస్తాను.', 'The picture stays on this phone. One picture goes to the AI to guess, with faces blurred on this phone first.'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.spots:
        final cam = _spotCam;
        if (cam != null) {
          final spots = cam.allSpots;
          final sel = _selSpot;
          final noRef = spots.where((s) => s.dwell && s.ref == null).length;
          final pic = _h._pictures[cam.no];
          String name(AskodoxEyesSpot s) =>
              s.tableName.isNotEmpty ? s.tableName : _placeName(s.place == 'unload' ? 'unload' : s.place);
          final links = [
            for (final (i, s) in spots.indexed)
              if (_h._planOn && (s.tableName.isNotEmpty || s.productName.isNotEmpty))
                '${i + 1} = ${s.tableName.isNotEmpty ? s.tableName : s.productName}'
          ].join(', ');
          cards.add(AskodoxEyesAsk(
            key: ValueKey('askodoxEyesSpots-${cam.no}'),
            te: te,
            busy: _h._busy,
            title: te
                ? '${cam.label(te)}: చోట్లు (${_h._spotAt + 1}/${_spotCams.length})'
                : askodoxFill('{0}: spots ({1}/{2})', [cam.label(te), _h._spotAt + 1, _spotCams.length]),
            line: _h._drawDigits
                ? (askodoxWords(te, 'ఇప్పుడు కాటా అంకెల మీద రెండు మూలలు నొక్కండి (పచ్చ డబ్బా).', 'Now tap two corners around the scale digits (green box).'))
                : spots.isEmpty
                    ? (askodoxWords(te, 'ఈ కెమెరాలో ఏ చోటు చూడాలి? కింద ఎంచుకోండి, ఫోటో పై రెండు మూలలు నొక్కి డబ్బా పెట్టండి.', 'Which spot should this camera watch? Pick below, then tap two corners on the picture.'))
                    : noRef > 0
                        ? (te
                            ? '${links.isEmpty ? '' : 'నేను అనుకున్నవి: $links. '}ఇప్పుడు ఈ $noRef చోట్లు ఖాళీగా ఉన్నాయా? ఖాళీ ఫోటో గుర్తు పెట్టుకోవాలి (ఫోటో ఈ ఫోన్‌లోనే ఉంటుంది).'
                            : askodoxFill('{0}Are these {1} spots empty right now? I need to remember the empty picture (it stays on this phone).', [links.isEmpty ? '' : askodoxFill('My guess: {0}. ', [links]), noRef]))
                        : (askodoxWords(te, 'ఈ చోట్లు సరేనా?', 'Are these spots right?')),
            // nothing picked yet = nothing to say yes to: the one button is "none here"
            yes: spots.isEmpty ? null : (noRef > 0 ? _spotsEmpty : _nextSpotCam),
            yesLabel: spots.isNotEmpty && noRef > 0 ? (askodoxWords(te, 'అవును, ఖాళీ', 'Yes, empty')) : null,
            editLabel: askodoxWords(te, 'చోట్లు మళ్ళీ గీస్తా', 'Draw the spots again'),
            noLabel: spots.isEmpty
                ? askodoxWords(te, 'ఈ కెమెరాలో ఏదీ వద్దు', 'None on this camera')
                : askodoxWords(te, 'ఇప్పుడు ఖాళీ లేదు', 'Not empty now'),
            // the middle answer = this camera's spots are cleared and it stays here to pick them again; the last one = not
            // empty now (next camera), or with no spots: none on this camera. "Are these right?" has yes and draw again only.
            edit: spots.isEmpty
                ? null
                : () async {
                    var c = cam;
                    for (final sp in spots) {
                      c = c.withoutSpot(sp.id);
                    }
                    _h._spotSel = null;
                    _h._drawDigits = false;
                    await _saveCam(c);
                    if (mounted) setState(() {});
                  },
            no: spots.isEmpty
                ? () async {
                    await _saveCam(cam);
                    _nextSpotCam();
                  }
                : (noRef > 0 ? _nextSpotCam : null),
            chips: [
              for (final p in _spotPlaces)
                if (askodoxEyesManyPlaces.contains('${p['key']}') || !spots.any((s) => s.place == p['key']))
                  _chip('askodoxEyesAddSpot-${cam.no}-${p['key']}', '+ ${te ? p['te'] : askodoxInWords(p['en'])}', false,
                      () => _addSpot('${p['key']}')),
              for (final (i, sp) in spots.indexed)
                _chip('askodoxEyesSpot-${cam.no}-${sp.id}', '${i + 1}. ${name(sp)}', sp.id == sel?.id,
                    () => setState(() => _h._spotSel = sp.id)),
              if (sel != null && sel.place == 'table' && _planList('tables').length > 1)
                _chip('askodoxEyesSpotTable-${cam.no}', askodoxWords(te, 'వేరే టేబుల్', 'Other table'), false, () async {
                  final tables = _planList('tables');
                  final i = tables.indexWhere((t) => '${t['id']}' == sel.tableId);
                  final t = tables[(i + 1) % tables.length];
                  await _saveCam(cam.withSpot(sel.copyWith(tableId: '${t['id']}', tableName: '${t['name'] ?? ''}')));
                }),
              if (sel != null && sel.sales && _planList('products_kg').length > 1)
                _chip('askodoxEyesSpotItem-${cam.no}',
                    sel.productName.isEmpty ? (askodoxWords(te, 'సరుకు', 'Item')) : sel.productName, false, () async {
                  final items = _planList('products_kg');
                  final i = items.indexWhere((t) => '${t['id']}' == sel.productId);
                  final t = items[(i + 1) % items.length];
                  await _saveCam(
                      cam.withSpot(sel.copyWith(productId: '${t['id']}', productName: '${t['name'] ?? ''}')));
                }),
              if (sel != null)
                _chip('askodoxEyesSpotDrop-${cam.no}', te ? '${name(sel)} తీసేయి' : askodoxFill('Remove {0}', [name(sel)]), false,
                    () async {
                  _h._spotSel = null;
                  await _saveCam(cam.withoutSpot(sel.id));
                }),
              if (_h._phone.cams.any((c) => c.allSpots.any((s) => s.place == 'table' && s.tableId.isNotEmpty)))
                _chip(
                    'askodoxEyesTablesOn',
                    askodoxWords(te, 'టేబుల్ నిండింది / ఖాళీ నేనే మార్చాలా', 'I mark tables taken / free myself'),
                    _h._phone.tablesOn,
                    () async => _savePhone(_h._phone.copyWith(tablesOn: !_h._phone.tablesOn))),
              if (_h._phone.cams.any((c) => c.allSpots.any((s) => s.place == 'staff')) &&
                  _h._phone.cams.any((c) => c.allSpots.any((s) => s.place == 'counter')))
                _chip('askodoxEyesNudgeOn', askodoxWords(te, 'కౌంటర్ దగ్గర వేచి ఉంటే చెప్పాలా', 'Tell me when people are waiting'),
                    _h._phone.nudgeOn, () async => _savePhone(_h._phone.copyWith(nudgeOn: !_h._phone.nudgeOn))),
            ],
            child: pic == null
                ? null
                : AskodoxEyesPicture(
                    jpeg: pic,
                    line: cam.line,
                    spots: [
                      for (final sp in spots)
                        if (sp.id != sel?.id) sp,
                      if (sel != null) sel,
                    ],
                    onBox: spots.isEmpty ? null : _spotBox,
                  ),
          ));
          if (spots.any((s) => s.place == 'counter_bill')) {
            cards.add(Text(
                askodoxWords(te, 'బిల్లు కౌంటర్: సరుకు పెట్టి ఆగినప్పుడు ఒక్క ఫోటో వెళ్తుంది. PIN ప్యాడ్, ముఖాలు ఈ ఫోన్‌లోనే మసక చేస్తాను. ఫోటో దాచను.', 'Bill counter: one picture is sent when goods are put down and stay still. The PIN pad and faces are blurred on this phone first. The picture is not kept.'),
                key: const ValueKey('askodoxEyesCounterPrivacy'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
          }
          cards.add(Text(
              askodoxWords(te, 'ముఖాలు, మనుషుల పేర్లు ఏమీ గుర్తుపెట్టుకోను: ఎంతసేపు నిండింది అనే అంకెలు మాత్రమే.', 'No faces or names are kept: only how long a spot was taken.'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
          cards.add(AskodoxTeach(
            id: 'camera-eyes',
            te: te,
            child: Text(askodoxWords(te, 'నారింజ డబ్బా = ఇంకా ఖాళీ ఫోటో లేదు.', 'Orange box = no empty picture yet.'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ));
        }
      case _Step.scale:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesScale'),
          te: te,
          title: askodoxWords(te, 'కాటా', 'Scale'),
          line: _scaleRead != null
              ? (te
                  ? 'కాటా పై $_scaleRead kg చదివాను. పాయింట్ తర్వాత $_decimals అంకెలు. సరేనా?'
                  : askodoxFill('I read {0} kg on the scale: {1} digits after the point. OK?', [_scaleRead, _decimals]))
              : (te
                  ? 'కాటా పై పాయింట్ తర్వాత $_decimals అంకెలు ఉంటాయా?'
                  : askodoxFill('Does the scale show {0} digits after the point?', [_decimals])),
          yes: () async {
            await _savePhone(_h._phone.copyWith(cams: [
              for (final c in _h._phone.cams)
                c.copyWith(
                  decimals: c.display == null ? null : _decimals,
                  spots: [for (final s in c.spots) s.scale ? s.copyWith(decimals: _decimals) : s],
                )
            ]));
            await _afterScale();
          },
          // సరిచెయ్యి = the next digits-after-the-point guess; the last one = no scale reading
          noLabel: askodoxWords(te, 'కాటా చదవొద్దు', 'Do not read the scale'),
          edit: () => setState(() => _decimals = (_decimals + 1) % 4),
          no: () async {
            await _savePhone(_h._phone.copyWith(cams: [
              for (final c in _h._phone.cams)
                c.copyWith(clearDisplay: true, spots: [
                  for (final s in c.spots)
                    if (!s.scale) s
                ])
            ]));
            await _afterScale();
          },
          chips: [
            for (final d in const [0, 1, 2, 3])
              _chip('askodoxEyesDecimals-$d', '$d', _decimals == d, () => setState(() => _decimals = d)),
          ],
        ));
      case _Step.perTrip:
        final item = askodoxEyesItem(_h._phone.item);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPerTrip'),
          te: te,
          title: askodoxWords(te, 'ఒక ట్రిప్పులో ఎన్ని?', 'How many in one trip?'),
          line: te
              ? 'బండి నుండి ఒక్కసారి సుమారు ${_h._phone.perTrip} ${item.te} దించుతారు. సరేనా?'
              : askodoxFill('About {0} {1} are carried in one trip from the van. OK?', [_h._phone.perTrip, item.en]),
          yes: () => setState(() => _h._step = _Step.night),
          edit: () {
            const steps = [5, 8, 10, 12, 15, 20];
            final i = steps.indexOf(_h._phone.perTrip);
            unawaited(_savePhone(_h._phone.copyWith(perTrip: steps[(i + 1) % steps.length])));
            setState(() {});
          },
          chips: [
            for (final it in askodoxEyesItems)
              _chip('askodoxEyesItem-${it.key}', te ? it.te : askodoxInWords(it.en), _h._phone.item == it.key, () {
                unawaited(_savePhone(_h._phone.copyWith(item: it.key)));
                setState(() {});
              }),
            for (final n in const [5, 8, 10, 12, 15, 20])
              _chip('askodoxEyesPer-$n', '$n', _h._phone.perTrip == n, () {
                unawaited(_savePhone(_h._phone.copyWith(perTrip: n)));
                setState(() {});
              }),
          ],
        ));
      case _Step.night:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesNight'),
          te: te,
          title: askodoxWords(te, 'రాత్రి కాపలా', 'Night guard'),
          line: (te
                  ? 'రాత్రి $_nightFrom నుండి $_nightTo వరకు కదలిక వస్తే మీ ఫోన్‌లో గట్టిగా అలర్ట్ పెట్టనా? మొదటి రాత్రి ప్రాక్టీస్: ఏమీ మోగదు, ఉదయం ఏం మోగేదో చూపిస్తాను.'
                  : askodoxFill('From {0} to {1}, should your phone ring a loud alert if something moves? The first night is practice: nothing rings, and in the morning I show what would have rung.', [_nightFrom, _nightTo])) +
              (_h._phone.cams.every((c) => askodoxEyesIsOwnPhone(c.no))
                  ? (askodoxWords(te, ' ఫోన్ కెమెరా చీకటిలో చూడలేదు: రాత్రి ఒక చిన్న లైట్ ఆన్‌లో ఉంచండి.', ' A phone camera cannot see in the dark: leave one small light on at night.'))
                  : ''),
          yes: () async {
            _h._nightOn = true;
            await _savePhone(_h._phone.copyWith(cams: [for (final c in _h._phone.cams) c.copyWith(night: c.on)]));
            await _pair();
          },
          no: () async {
            _h._nightOn = false;
            await _savePhone(_h._phone.copyWith(cams: [for (final c in _h._phone.cams) c.copyWith(night: false)]));
            await _pair();
          },
        ));
      case _Step.pair:
        final live = _h._qrUntil != null && DateTime.now().isBefore(_h._qrUntil!);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPair'),
          te: te,
          title: askodoxWords(te, 'ఓనర్ ఫోన్‌తో జత', 'Pair with the owner phone'),
          line: live
              ? (askodoxWords(te, 'ఓనర్ ఫోన్‌లో ASKODOX → కెమెరా → "QR స్కాన్ చేయి" తో ఈ QR స్కాన్ చేయండి. 2 నిమిషాలు మాత్రమే కనిపిస్తుంది.', 'On the owner phone open ASKODOX → Camera → "Scan QR" and scan this. It shows for 2 minutes only.'))
              : (askodoxWords(te, 'QR సమయం అయిపోయింది.', 'The QR has timed out.')),
          yesLabel: askodoxWords(te, 'ప్రారంభించు', 'Start'),
          yes: () => setState(() => _h._step = _Step.run),
          // a fresh QR for 2 more minutes
          editLabel: askodoxWords(te, 'కొత్త QR', 'New QR'),
          edit: live ? null : () => setState(() => _h._qrUntil = DateTime.now().add(const Duration(minutes: 2))),
          child: live
              ? Center(
                  child: QrImageView(
                      key: const ValueKey('askodoxEyesQr'),
                      data: askodoxEyesQr(widget.businessId, _h._kid, _h._key),
                      size: 220,
                      backgroundColor: AskodoxLook.cardA))
              : null,
        ));
      case _Step.run:
        final runner = _h._runner;
        final lines = runner?.todayLines(te) ?? const <String>[];
        final noRef = [
          for (final c in _h._phone.cams)
            if (c.on)
              for (final sp in c.allSpots)
                if (sp.dwell && sp.ref == null && sp.id != 'z') sp
        ].length;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesRun'),
          te: te,
          title: runner == null ? (askodoxWords(te, 'కెమెరా సిద్ధం', 'Camera ready')) : (askodoxWords(te, 'చూస్తున్నాను', 'Watching')),
          line: runner == null
              ? (askodoxWords(te, 'మొదలుపెట్టనా?', 'Start?'))
              : (runner.practiceNight
                  ? (askodoxWords(te, 'ఈ రాత్రి ప్రాక్టీస్ రాత్రి.', 'Tonight is the practice night.'))
                  : (askodoxWords(te, 'రాత్రి కాపలా సిద్ధం.', 'Night guard is on.'))),
          yesLabel: runner == null ? (askodoxWords(te, 'మొదలుపెట్టు', 'Start')) : null,
          yes: runner == null ? _start : null,
          editLabel: askodoxWords(te, 'కెమెరాలు మార్చు', 'Change cameras'),
          // the middle answer = back to setup to change the cameras; while watching, the one control ends the run: ముగించు
          edit: runner == null
              ? () => setState(() {
                    _h._step = _Step.dvr;
                  })
              : null,
          no: runner == null ? null : _stop,
          noLabel: runner == null ? null : (askodoxWords(te, 'ముగించు', 'Stop')),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // before the start this block asks; while watching, the keep-open line (or the event-clip line) does
            if (runner == null)
              AskodoxTeach(
                id: 'camera-eyes',
                te: te,
                child: Text(_h._dual.keep && _ownPhoneOn
                    ? askodoxWords(te, 'ఈ ఫోన్‌ని ఛార్జింగ్‌లో, షాప్ Wi-Fi లో ఉంచండి. స్క్రీన్ ఆఫ్ అయినా, ఫోన్ లాక్ అయినా చూస్తూనే ఉంటాను.', 'Keep this phone charging on the shop Wi-Fi. I keep watching even with the screen off or the phone locked.')
                    : askodoxWords(te, 'ఈ ఫోన్‌ని ఛార్జింగ్‌లో, షాప్ Wi-Fi లో ఉంచండి. స్క్రీన్ ఆన్‌లో ఉంటుంది; 5 నిమిషాలు ఎవరూ తాకకపోతే కాంతి తగ్గిస్తాను, తాకితే మళ్ళీ వస్తుంది.', 'Keep this phone charging on the shop Wi-Fi. The screen stays on; untouched for 5 minutes it gets dim, a touch brings the light back.')),
              ),
            if (runner != null && _h._local.preview && _previewCtrl != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                    height: 120,
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: CameraPreview(_previewCtrl!))),
              )
            else if (runner != null && _h._local.preview && _h._still != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                    height: 120,
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(_h._still!, key: const ValueKey('askodoxEyesStill'), gaplessPlayback: true))),
              ),
            if (_h._dualPhone != null) Text(_h._dualPhone!.line(te), key: const ValueKey('askodoxEyesDualLine')),
            if (_h._dualPhone != null && _h._dualPhone!.lightLine(te).isNotEmpty)
              Text(_h._dualPhone!.lightLine(te), key: const ValueKey('askodoxEyesLightLine')),
            // the person picks which of this phone's cameras watch (newer apps; ASKODOX still picks how)
            if (_h._usePhone && _h._dual.hasFront && _h._dual.single) ...[
              Text(askodoxWords(te, 'కెమెరా:', 'Camera:')),
              Wrap(spacing: 6, children: [
                for (final side in const ['back', 'front', 'both'])
                  _chip(
                      side == 'back'
                          ? 'askodoxEyesSide-back'
                          : (side == 'front' ? 'askodoxEyesSide-front' : 'askodoxEyesSide-both'),
                      switch (side) {
                        'back' => askodoxWords(te, 'వెనుక', 'Back side'),
                        'front' => askodoxWords(te, 'ముందు', 'Front'),
                        _ => askodoxWords(te, 'రెండూ', 'Both'),
                      },
                      askodoxEyesSideOf(
                              back: _h._phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam),
                              front: _h._phone.cams.any((c) => c.on && c.no == askodoxEyesFrontCam)) ==
                          side,
                      () => unawaited(_chooseSide(side))),
              ]),
            ],
            if (runner == null &&
                _h._usePhone &&
                !_h._useFront &&
                _h._dual.hasFront &&
                !_h._dual.single &&
                _h._phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ActionChip(
                  key: const ValueKey('askodoxEyesFrontMore'),
                  avatar: const Icon(Icons.camera_front_rounded, size: 18),
                  label: Text(askodoxWords(te, 'ముందు కెమెరా కూడా కలపనా?', 'Add the front camera too?')),
                  onPressed: () => unawaited(_openFrontCam(fromRun: true)),
                ),
              ),
            if (runner != null && _ownPhoneOn && (_previewCtrl != null || _h._dualPhone != null))
              Wrap(spacing: 6, children: [
                _chip('askodoxEyesPreview-on', askodoxWords(te, 'ఫోటో చూపించు', 'Show picture'), _h._local.preview,
                    () => unawaited(_setLocal(_h._local.copyWith(preview: true)))),
                _chip('askodoxEyesPreview-off', askodoxWords(te, 'దాచు', 'Hide'), !_h._local.preview,
                    () => unawaited(_setLocal(_h._local.copyWith(preview: false)))),
              ]),
            if (_h._phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam) && _h._dual.flashFor(_h._backShape?.id))
              Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(askodoxWords(te, 'రాత్రి లైట్:', 'Night light:')),
                _chip('askodoxEyesLight-auto', askodoxWords(te, 'చీకటైతే వెలిగించు', 'When dark'), _h._local.light == 'auto',
                    () => unawaited(_setLocal(_h._local.copyWith(light: 'auto')))),
                _chip('askodoxEyesLight-off', askodoxWords(te, 'ఆఫ్', 'Off'), _h._local.light == 'off',
                    () => unawaited(_setLocal(_h._local.copyWith(light: 'off')))),
              ]),
            if (runner == null && _h._usePhone && !(_h._dual.keep && _ownPhoneOn))
              AskodoxTeach(
                id: 'camera-eyes',
                te: te,
                ask: false,
                child: Text(
                    askodoxWords(te, 'ఫోన్ కెమెరా స్క్రీన్ ఆన్‌లో ఉన్నంతసేపే చూస్తుంది. ASKODOX ని మూయకండి.', 'The phone camera watches only while the screen is on. Keep ASKODOX open.'),
                    style: TextStyle(color: AskodoxLook.muted)),
              ),
            // what the watch does now always stands; "keep this page open" is the tip
            if (runner != null && _h._dual.keep && _ownPhoneOn)
              Text(
                  _h._keep.on
                      ? askodoxWords(te, 'స్క్రీన్ ఆఫ్ అయినా, ఫోన్ లాక్ అయినా చూస్తూనే ఉన్నాను.', 'Watching even with the screen off or the phone locked.')
                      : askodoxWords(te, 'ఈ ఫోన్ స్క్రీన్ ఆఫ్‌లో చూడనివ్వలేదు: స్క్రీన్ ఆన్‌లో ఉంచుతాను.', 'This phone did not allow watching with the screen off: I keep the screen on.'),
                  key: const ValueKey('askodoxEyesKeepLine'),
                  style: TextStyle(color: AskodoxLook.muted)),
            if (_h._dual.keep && _ownPhoneOn)
              AskodoxTeach(
                id: 'camera-eyes',
                te: te,
                ask: runner != null,
                child: Text(
                    askodoxWords(te, 'ఈ పేజీ తెరిచే ఉంచండి; రీసెంట్ యాప్స్ నుండి ASKODOX ని తీసేయకండి.', 'Keep this page open; do not clear ASKODOX from recent apps.'),
                    style: TextStyle(color: AskodoxLook.muted)),
              ),
            if (_h._dual.keep && _ownPhoneOn && _h._batteryAsk.show(unrestricted: _h._batteryFree, now: DateTime.now()))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: AskodoxEyesAsk(
                  key: const ValueKey('askodoxEyesBatteryAsk'),
                  te: te,
                  title: askodoxWords(te, 'బ్యాటరీ పరిమితి', 'Battery limit'),
                  line: askodoxWords(te, 'స్క్రీన్ ఆఫ్ అయినప్పుడు Android ASKODOX ని ఆపకుండా, బ్యాటరీ పరిమితి తీసేయనా?', 'Remove Android\'s battery limit so it does not stop ASKODOX when the screen is off?'),
                  yes: () => _batteryAnswer('yes'),
                  no: () => _batteryAnswer('no'),
                ),
              ),
            for (final l in lines) Text('• $l', key: ValueKey('askodoxEyesToday-$l')),
            if (noRef > 0)
              Text(
                  te
                      ? '$noRef చోట్లకి ఖాళీ ఫోటో లేదు: అవి ఇంకా ఏమీ లెక్కపెట్టవు. సెటప్‌లో "అవును, ఖాళీ" నొక్కండి.'
                      : askodoxFill('{0} spots have no empty picture yet: they count nothing. Press "Yes, empty" in setup.', [noRef]),
                  key: const ValueKey('askodoxEyesNoRef'),
                  style: TextStyle(color: AskodoxLook.warnStrong)),
            for (final l in _helperLines(te)) Text(l, key: ValueKey('askodoxEyesHelperLine-$l')),
            for (final (i, l) in _rtspLines(te).indexed)
              Text(l, key: ValueKey('askodoxEyesRtspLine-$i'), style: TextStyle(color: AskodoxLook.warnStrong)),
            if (_h._runner case final r? when r.counterStale)
              Text(
                  askodoxWords(te, 'బిల్లు కౌంటర్ 3 గంటలుగా ఖాళీగా కనిపించలేదు. ఖాళీ కౌంటర్ ఫోటో మళ్ళీ తీయండి (సెటప్‌లో "అవును, ఖాళీ").', 'The bill counter has not looked empty for 3 hours. Take the empty counter picture again in setup.'),
                  key: const ValueKey('askodoxEyesCounterStale'),
                  style: TextStyle(color: AskodoxLook.warnStrong)),
            if (_h._runner case final r? when r.counterAsks > 0 || r.counterStopped)
              Text(
                  r.counterStopped
                      ? (askodoxWords(te, 'బిల్లు కౌంటర్: ఈ రోజు ఇక అడగను.', 'Bill counter: not asking again today.'))
                      : (te ? 'బిల్లు కౌంటర్: ${r.counterAsks} సార్లు బిల్లు వేయనా అని అడిగాను.' : askodoxFill('Bill counter: asked {0} times.', [r.counterAsks])),
                  key: const ValueKey('askodoxEyesCounterLine'),
                  style: TextStyle(color: AskodoxLook.muted)),
            if (_tooManyCard(te) case final w?) w,
            if (_ptzCard(te) case final w?) w,
            if (_peopleCard(te) case final w?) w,
            if (_crowdCard(te) case final w?) w,
            if (_recordHereCard(te) case final w?) w,
            if (_eventAiCard(te) case final w?) w,
            if (_h._recorder case final rec? when rec.clipDir != null && rec.clipsMade == 0)
              AskodoxTeach(
                id: 'camera-eyes',
                te: te,
                ask: runner != null && !(_h._dual.keep && _ownPhoneOn), // else the keep-open line above asks
                child: Text(
                    askodoxWords(te, 'ఈవెంట్ క్లిప్‌లు: ఏదైనా మారితే ముందు 10 సె + తర్వాత 10 సె సేవ్ అవుతుంది.',
                        'Event clips: when something changes, 10 s before + 10 s after are saved.'),
                    key: const ValueKey('askodoxEyesEventsLine'),
                    style: TextStyle(color: AskodoxLook.muted)),
              )
            else if (_eventsLine(te) case final l?)
              Text(l, key: const ValueKey('askodoxEyesEventsLine'), style: TextStyle(color: AskodoxLook.muted)),
            if (_h._recorder?.backedOff == true)
              Text(
                  key: const ValueKey('askodoxEyesClipsBackOff'),
                  askodoxWords(te, 'ఫోన్ వేడిగా ఉంది / బ్యాటరీ తక్కువ: ఈవెంట్ క్లిప్ తక్కువ ఫోటోలతో.',
                      'The phone is warm / battery low: event clips with fewer pictures.'),
                  style: TextStyle(color: AskodoxLook.warnStrong)),
            if (_h._recorder?.clipsSqueezedAt != null)
              Text(
                  key: const ValueKey('askodoxEyesClipsSqueezed'),
                  askodoxWords(te, 'ఈవెంట్ క్లిప్‌లకి స్థలం సరిపోవట్లేదు: పాతవి ముందే తీసేస్తున్నాను.',
                      'Not enough space for event clips: the oldest are deleted early.'),
                  style: TextStyle(color: AskodoxLook.warnStrong)),
            for (final (i, l) in _loadLines(te).indexed)
              Text(l, key: ValueKey('askodoxEyesLoad-$i'), style: TextStyle(color: AskodoxLook.warnStrong)),
            if (_recordCams.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(askodoxWords(te, 'రికార్డింగ్ (ఈ ఫోన్‌లో మాత్రమే):', 'Recording (on this phone only):')),
              Wrap(spacing: 6, children: [
                for (final d in const [0, 1, 2, 3, 7])
                  _chip('askodoxEyesRecDays-$d', d == 0 ? (askodoxWords(te, 'ఆఫ్', 'Off')) : (te ? askodoxHowMany(d, 'రోజు', 'రోజులు') : askodoxFill('{0} days', [d])),
                      _h._phone.recordDays == d, () async {
                    _h._phone = _h._phone.copyWith(recordDays: d);
                    await _savePhone(_h._phone);
                    if (d == 0) await AskodoxEyesRecorder.clear();
                    if (_h._runSources != null) await _startRecorder(_h._runSources!);
                    setState(() {});
                  }),
              ]),
              if (_h._phone.recordDays > 0)
                TextButton.icon(
                  key: const ValueKey('askodoxEyesRecordings'),
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  label: Text(askodoxWords(te, 'రికార్డింగ్ చూడు', 'Watch the recording')),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AskodoxEyesRecordingsScreen(
                          names: {for (final c in _h._phone.cams) c.no: c.label(te)}))),
                ),
            ],
            if (_h._runNote.isNotEmpty) Text(_h._runNote, style: TextStyle(color: AskodoxLook.muted)),
          ]),
        ));
    }
    if (_h._note.isNotEmpty) {
      cards.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(_h._note, key: const ValueKey('askodoxEyesNote'))));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
  }
}

/// Everything the camera eyes page knows, kept by [AskodoxEyesSession] so watching goes on when the page is left
/// (phase 3 F) and the page shown again picks up the same run.
class _EyesHold {
  bool te = false;
  late AskodoxPosRepository repo;
  String passText = '', onvifUserText = 'admin', onvifPassText = '';
  String rtspUserText = 'admin', rtspPassText = '', rtspUrlText = '';

  _Step _step = _Step.dvr;
  AskodoxEyesPhone _phone = const AskodoxEyesPhone();
  String _brand = 'hikvision', _host = '', _user = 'admin', _custom = '';
  List<AskodoxEyesFound> _found = const [];
  bool _busy = false, _nightOn = true;
  String _note = '';
  AskodoxEyesDvr? _dvr;

  // this phone's own camera (the base for shops with no CCTV; an extra camera when there is a DVR)
  AskodoxEyesPhoneCamera? _phoneCam;
  bool _usePhone = false;
  AskodoxEyesStand _stand = AskodoxEyesStand.waiting;
  List<int>? _standBefore;
  Timer? _standTick;

  // the view talk (owner 2026-12-25): what this phone sees from where it stands, the work chosen there
  String? _viewJob; // null = nothing said here, '' = "another work", not chosen yet
  String _viewNote = '';
  AskodoxEyesView? _view;
  AskodoxEyesViewWatch _viewWatch = AskodoxEyesViewWatch();
  bool _viewLooking = false, _viewShow = false;
  int _viewTurn = 0; // goes up when the phone is stood again or the setup goes on: older answers are dropped

  // this phone's front camera (number 20): offered after the back camera is placed, when the phone has one. Both
  // at once on phones that can (Android 11+, said by the phone itself), else they take turns; ASKODOX decides.
  AskodoxEyesDualSupport _dual = AskodoxEyesDualSupport.none;
  bool _useFront = false;
  AskodoxEyesPhoneCamera? _frontCam;
  AskodoxEyesDualPhone? _dualPhone;
  AskodoxEyesLensShape? _backShape, _frontShape;
  DateTime? _togetherFailedAt;
  bool _frontSaid = false;
  bool _frontFromRun = false;

  // owner 2026-12-11: the person picks back / front / both; the picture can be hidden; the back flash lights at
  // night; watching goes on with the screen dark or locked (eyes_keep.dart)
  AskodoxEyesLocal _local = const AskodoxEyesLocal();
  final _keep = AskodoxEyesKeep();
  String? _pendingSide; // front / both chosen before the front camera was set up: applied once it is
  Uint8List? _still; // the run card's small picture when a native side runs (no plugin preview)
  Timer? _stillTick;
  AppLifecycleState _life = AppLifecycleState.resumed;
  AskodoxEyesBatteryAsk _batteryAsk = const AskodoxEyesBatteryAsk();
  AskodoxEyesTooManyAsk _tooManyAsk = const AskodoxEyesTooManyAsk();
  bool? _batteryFree;
  DateTime? _lastKeepRenew, _stoppedSentAt;

  // old phones on the same Wi-Fi / hotspot as extra cameras (numbers 21 and up)
  AskodoxEyesHelperClient? _helperClient;
  List<AskodoxEyesHelperFound> _helpersFound = const [];
  final Set<String> _helpersPicked = {};
  String _mainName = '';
  bool _dvrScanned = false;

  // ONVIF IP cameras / NVRs (phase 2): devices found on the Wi-Fi, the one asked about, its sign-in (typed once,
  // kept on this phone only) and the devices already added (numbers 1000 + 100 x index + channel)
  List<AskodoxOnvifFound> _onvifFound = const [];
  int _onvifAt = 0;
  bool _onvifLooked = false;
  List<AskodoxOnvifSource> _onvif = const [];
  final Set<int> _onvifFresh = {};

  // phase 3 H: RTSP recorders / cameras (numbers 1800 + 64 x index + channel): devices found on port 554, the one
  // asked about, its brand, the devices added, and why the last try gave no picture
  List<AskodoxRtspFound> _rtspFound = const [];
  int _rtspAt = 0;
  bool _rtspLooked = false;
  AskodoxRtspBrand _rtspBrand = AskodoxRtspBrand.xmeye;
  List<AskodoxRtspSource> _rtsp = const [];
  final Set<int> _rtspFresh = {};
  AskodoxRtspTrouble _rtspTrouble = AskodoxRtspTrouble.none;

  // phase 3 E: each IP camera's movement events while watching, the sign-ins used to turn cameras back to their
  // ASKODOX place, and devices that answered "I do not turn"
  final List<AskodoxOnvifEvents> _onvifEvents = [];
  final Map<int, AskodoxOnvifClient> _ptzClients = {};
  final Set<int> _ptzNo = {};

  // phase 3 G: people counts with the on-phone AI (the one-time download ask, this phone's warmth / battery)
  String _peopleAnswer = '';
  bool _peopleAskNow = false;
  // crowd counting piece by piece (owner 2026-12-20): 'yes' / 'charging' / 'no' / '' (not asked) on this phone
  String _crowdAnswer = '';
  bool _crowdEditing = false; // the on line's సరిచెయ్యి: show the question again
  Map<String, Object?> _health = const {};
  DateTime? _healthAt;
  // event clips (owner 2026-12-22): this phone's AI answer {answer, limit}, today's count, a stop until tomorrow
  // ('low' AI Credits / 'cap' / 'off'), and the cards' edit states
  Map<String, Object?> _eventAi = const {};
  String _eventAiDay = '', _eventAiStop = '';
  int _eventAiUsed = 0;
  bool _eventAiEditing = false, _eventAiLimitOpen = false, _recordHereEditing = false;

  // cameras step
  final Map<int, List<int>> _pictures = {};
  // counter camera: the AI's guess of the hand-over zone and the PIN pad, per camera
  final Map<int, AskodoxEyesBox> _handover = {}, _pin = {};
  List<AskodoxEyesCam> _draft = const [];
  int _camAt = 0;

  // the one plan card (owner 2026-12-22): the rows being shown, the cameras that may be looked at, what is still asked
  List<AskodoxEyesPlanRow> _planRows = const [];
  final Set<int> _planMay = {};
  List<AskodoxEyesPlanAsk> _planAsks = const [];
  List<int> _planEmpty = const [];
  String _planSetup = '';
  int _planAt = 0;
  bool _planOn = false, _planWalk = false, _dvrMore = false;

  // spots step (phase 2): one camera at a time, the spot being drawn, and whether its digits are drawn next
  int _spotAt = 0;
  String? _spotSel;
  bool _drawDigits = false;
  final _rand = math.Random();

  // pair step
  String _key = '', _kid = '';
  DateTime? _qrUntil;

  // run step
  AskodoxEyesRunner? _runner;
  AskodoxEyesSources? _runSources;
  AskodoxEyesRecorder? _recorder;
  final Set<String> _offlineSent = {};
  final Map<int, Map<String, Object?>> _helperHealth = {};
  DateTime? _lastHealth;
  AskodoxEyesDisplayReader? _reader;
  AskodoxAiNightCheck? _nightCheck; // camera AI: a cat / dog at night holds the alarm back (design camera-ai-modes 7)
  Timer? _refresh;
  String _runNote = '';
}

/// Board 12: the product barcodes in the counter picture, read on this phone (a background isolate). Empty when none
/// or when the phone can't read them -- the photo alone still asks.
Future<List<String>> askodoxEyesCounterCodes(Uint8List jpeg) async {
  try {
    final image = await askodoxDecodeForScan(jpeg, maxSide: 2000);
    return askodoxCounterProductCodes(await compute(askodoxDecodeAllBarcodesPixels, image));
  } catch (_) {
    return const [];
  }
}
