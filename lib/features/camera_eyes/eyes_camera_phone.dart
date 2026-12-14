import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:camera/camera.dart' show CameraController, CameraPreview;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/push_registration.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../pos/data/pos_payment_alerts.dart' show AskodoxPaymentAlertsBridge;
import '../pos/data/pos_repository.dart';
import '../shop_cameras/shop_cameras_logic.dart';
import '../shop_cameras/shop_cameras_screen.dart' show askodoxShopCamPrefsKey;
import 'eyes_crypto.dart';
import 'eyes_dual.dart';
import 'eyes_dvr.dart';
import 'eyes_helper.dart';
import 'eyes_keep.dart';
import 'eyes_logic.dart';
import 'eyes_onvif.dart';
import 'eyes_people.dart';
import 'eyes_recorder.dart';
import 'eyes_recordings.dart';
import 'eyes_budget.dart';
import 'eyes_runner.dart';
import 'eyes_source.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import 'eyes_vision.dart';
import 'eyes_widgets.dart';
import '../camera_ai/ai_runner.dart' show AskodoxAiNightCheck;
import '../camera_ai/ai_frames.dart' show askodoxAiBytesSquare;
import '../camera_ai/ai_vision.dart' show AskodoxAiKind, AskodoxAiVision, askodoxAiModels, askodoxAiVisionChannel;

const _device = MethodChannel('com.askodox.app/device');

/// How many cameras this phone can watch live by day, from its memory (2 GB -> 1, 3-4 GB -> 2, more -> 4).
int askodoxEyesLiveCamsFor(int? totalMb) {
  if (totalMb == null || totalMb <= 0) return 2;
  if (totalMb <= 2600) return 1;
  if (totalMb <= 4600) return 2;
  return 4;
}

/// Default place for camera [index] when the AI could not guess: the plan's places in order.
String askodoxEyesDefaultPlace(List<String> places, int index) =>
    places.isEmpty ? 'door' : places[index.clamp(0, places.length - 1)];

/// What the stand guide says and shows while the person places the phone (said aloud once per change).
String askodoxEyesStandLine(AskodoxEyesStand s, bool te) => switch (s) {
      AskodoxEyesStand.dark => te
          ? 'చాలా చీకటిగా ఉంది. లైట్ ఉన్న వైపు తిప్పండి, లేదా కెమెరా మీద ఏమైనా అడ్డు ఉందేమో చూడండి.'
          : 'It is too dark. Turn it towards the light, or check nothing covers the camera.',
      AskodoxEyesStand.bright => te
          ? 'చాలా వెలుగు వస్తోంది. ఎండ / ట్యూబ్ లైట్ నేరుగా కనిపించకుండా కొంచెం తిప్పండి.'
          : 'Too much light. Turn it a little so the sun or tube light is not in the picture.',
      AskodoxEyesStand.shaking => te
          ? 'ఫోన్ కదులుతోంది. Stand మీద గానీ, గోడకి గానీ కదలకుండా పెట్టండి.'
          : 'The phone is moving. Put it on a stand or against a wall so it stays still.',
      AskodoxEyesStand.waiting => te ? 'కెమెరా తెరుస్తున్నాను...' : 'Opening the camera...',
      AskodoxEyesStand.ok => te
          ? 'బాగుంది. సరుకు దించే దారి మొత్తం, కాటా అంకెలు కనిపిస్తుంటే అవును నొక్కండి.'
          : 'Good. If the whole unloading path and the scale digits are in the picture, tap yes.',
    };

/// The CAMERA PHONE side: set up once (this phone's camera and / or a DVR, each camera's job, scale, birds per trip,
/// night), pair with the owner's phone, then run with the screen on.
class AskodoxEyesCameraPhone extends ConsumerStatefulWidget {
  const AskodoxEyesCameraPhone({super.key, required this.businessId, required this.plan});
  final String businessId;
  final Map<String, Object?> plan;

  @override
  ConsumerState<AskodoxEyesCameraPhone> createState() => _AskodoxEyesCameraPhoneState();
}

enum _Step { dvr, onvif, phoneCam, frontCam, helpers, password, cams, spots, scale, perTrip, night, pair, run }

class _AskodoxEyesCameraPhoneState extends ConsumerState<AskodoxEyesCameraPhone> with WidgetsBindingObserver {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  _Step _step = _Step.dvr;
  AskodoxEyesPhone _phone = const AskodoxEyesPhone();
  String _brand = 'hikvision', _host = '', _user = 'admin', _custom = '';
  final _pass = TextEditingController();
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
  final _onvifUserCtl = TextEditingController(text: 'admin');
  final _onvifPass = TextEditingController();
  String get _onvifUser => _onvifUserCtl.text.trim().isEmpty ? 'admin' : _onvifUserCtl.text.trim();
  List<AskodoxOnvifSource> _onvif = const [];
  final Set<int> _onvifFresh = {};

  // phase 3 E: each IP camera's movement events while watching, the sign-ins used to turn cameras back to their
  // ASKODOX place, and devices that answered "I do not turn"
  final List<AskodoxOnvifEvents> _onvifEvents = [];
  final Map<int, AskodoxOnvifClient> _ptzClients = {};
  final Set<int> _ptzNo = {};

  // phase 3 G: people counts with the on-phone AI (the one-time download ask, this phone's warmth / battery)
  String _peopleAnswer = '';
  bool _peopleAskNow = false;
  Map<String, Object?> _health = const {};
  DateTime? _healthAt;

  // cameras step
  final Map<int, List<int>> _pictures = {};
  List<AskodoxEyesCam> _draft = const [];
  int _camAt = 0;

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

  List<Map<String, Object?>> get _places => [
        for (final p in (widget.plan['places'] is List ? widget.plan['places'] as List : const []))
          if (p is Map) Map<String, Object?>.from(p)
      ];
  List<String> get _placeKeys => [for (final p in _places) '${p['key']}'];
  String _placeName(String key) {
    for (final p in _places) {
      if (p['key'] == key) return '${_te ? p['te'] : p['en']}';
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
        for (final c in _phone.cams)
          if (c.on && c.place != 'night') c
      ];

  bool get _noGuess => widget.plan['no_guess'] == true;

  String get _nightFrom => '${(widget.plan['night'] as Map?)?['from'] ?? '22:00'}';
  String get _nightTo => '${(widget.plan['night'] as Map?)?['to'] ?? '06:00'}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stillTick?.cancel();
    unawaited(_keep.stop());
    _refresh?.cancel();
    unawaited(_runner?.stop());
    _onvifStop();
    unawaited(_reader?.close());
    _dvr?.close();
    _standTick?.cancel();
    _recorder?.stop();
    unawaited(_phoneCam?.stop());
    unawaited(_frontCam?.stop());
    unawaited(_dualPhone?.stop());
    _helperClient?.close();
    _pass.dispose();
    _onvifPass.dispose();
    _onvifUserCtl.dispose();
    unawaited(_screen(false));
    super.dispose();
  }

  Future<void> _screen(bool on) async {
    try {
      await _device.invokeMethod('keepScreenOn', {'on': on});
      await _device.invokeMethod('screenDim', {'on': on});
    } catch (_) {}
  }

  /// While watching: with the keep service the screen may go dark (still dimmed while it shows); without it the
  /// screen stays on, as before.
  Future<void> _screenRun() async {
    final plan = askodoxEyesKeepPlan(_keep.on);
    try {
      await _device.invokeMethod('keepScreenOn', {'on': plan.keepScreenOn});
      await _device.invokeMethod('screenDim', {'on': plan.dim});
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _life = state;
    if (state == AppLifecycleState.resumed) {
      unawaited(_batteryCheck());
      if (_runner != null && _dual.keep && !_keep.on && _ownPhoneOn) unawaited(_keepStart());
    }
    _stillPlan();
  }

  bool get _ownPhoneOn => _phone.cams.any((c) => c.on && askodoxEyesIsOwnPhone(c.no));

  /// Start the screen-off service (only with the page in front: Android allows a camera service only then).
  Future<void> _keepStart() async {
    if (_life != AppLifecycleState.resumed) return;
    await _keep.start(_te);
    _lastKeepRenew = DateTime.now();
    await _screenRun();
    if (mounted) setState(() {});
  }

  /// The run card's small picture from a native side: every 2 s, only while the page shows and the picture is on.
  void _stillPlan() {
    final want = _runner != null &&
        _local.preview &&
        _life == AppLifecycleState.resumed &&
        _dualPhone != null &&
        _previewCtrl == null;
    if (!want) {
      _stillTick?.cancel();
      _stillTick = null;
      return;
    }
    _stillTick ??= Timer.periodic(const Duration(seconds: 2), (_) async {
      final d = _dualPhone;
      if (d == null) return;
      final pic = await d.back.colorPicture(outW: 240) ?? await d.front.colorPicture(outW: 240);
      if (pic != null && mounted) setState(() => _still = Uint8List.fromList(pic));
    });
  }

  Future<void> _batteryCheck() async {
    if (!_dual.keep || !_usePhone && !_useFront) return;
    try {
      final st = await AskodoxPaymentAlertsBridge().status();
      _batteryFree = st['batteryUnrestricted'] == true ? true : (st['batteryUnrestricted'] == false ? false : null);
    } catch (_) {
      _batteryFree = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _batteryAnswer(String answer) async {
    _batteryAsk = AskodoxEyesBatteryAsk(answer: answer, at: DateTime.now());
    await askodoxEyesWrite(AskodoxEyesBatteryAsk.prefs, widget.businessId, _batteryAsk.toJson());
    if (answer == 'yes') await AskodoxPaymentAlertsBridge().openBatterySettings();
    if (mounted) setState(() {});
  }

  /// Phase 3 "too many cameras": yes = switch off the proposed (least important) cameras and start again; no = quiet
  /// today; stop = never ask on this phone.
  Future<void> _tooManyAnswer(String answer, List<AskodoxEyesCam> off) async {
    _tooManyAsk = AskodoxEyesTooManyAsk(answer: answer, at: _runner?.ist ?? DateTime.now());
    await askodoxEyesWrite(AskodoxEyesTooManyAsk.prefs, widget.businessId, _tooManyAsk.toJson());
    if (answer == 'yes' && off.isNotEmpty) {
      final nos = {for (final c in off) c.no};
      final running = _runner != null;
      if (running) await _stop();
      await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) nos.contains(c.no) ? c.copyWith(on: false) : c]));
      if (running) await _start();
    }
    if (mounted) setState(() {});
  }

  /// The "too many cameras" ask for the run card, or null.
  Widget? _tooManyCard(bool te) {
    final runner = _runner;
    if (runner == null || !_tooManyAsk.show(runner.ist)) return null;
    final slow = runner.slowCams;
    if (slow.isEmpty) {
      final pool = runner.poolCams.length, gap = askodoxEyesPoolGapS(pool);
      if (gap <= 3) return null;
      return Text(
          te
              ? '$pool కెమెరాలు: ఒక్కోటి సుమారు ప్రతి ${gap.round()} సెకన్లకు ఒకసారి చూస్తుంది (ముఖ్యమైనవి తరచుగా).'
              : '$pool cameras: each is looked at about every ${gap.round()} s (the important ones more often).',
          key: const ValueKey('askodoxEyesPoolGap'),
          style: const TextStyle(color: AskodoxLook.muted));
    }
    final off = askodoxEyesOffProposal(runner.poolCams);
    final gap = [for (final c in slow) runner.gapSeconds(c.no)].fold<int>(0, (a, b) => b > a ? b : a);
    final line = askodoxEyesTooManyLine(
        slow: [for (final c in slow) c.label(te)], off: [for (final c in off) c.label(te)], gapS: gap, lang: te ? 'te' : 'en');
    if (off.isEmpty) {
      return Text(line, key: const ValueKey('askodoxEyesTooMany'), style: const TextStyle(color: AskodoxLook.warnStrong));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesTooManyAsk'),
        te: te,
        title: te ? 'కెమెరాలు ఎక్కువ' : 'Too many cameras',
        line: line,
        yes: () => _tooManyAnswer('yes', off),
        no: () => _tooManyAnswer('no', off),
        stop: () => _tooManyAnswer('stop', off),
      ),
    );
  }

  /// Back / front / both (the person's choice). Cameras 0 and 20 on / off, night with them; while watching it
  /// starts again with the new choice. Front / both before the front camera is set up: set it up first.
  Future<void> _chooseSide(String side) async {
    final hasFront = _phone.cams.any((c) => c.no == askodoxEyesFrontCam);
    if (side != 'back' && !hasFront) {
      _pendingSide = side;
      await _openFrontCam(fromRun: true);
      return;
    }
    final running = _runner != null;
    if (running) await _stop();
    await _setSide(side);
    if (running) await _start();
    if (mounted) setState(() {});
  }

  Future<void> _setSide(String side) async {
    final back = side != 'front', front = side != 'back';
    await _savePhone(_phone.copyWith(cams: [
      for (final c in _phone.cams)
        c.no == askodoxEyesPhoneCam
            ? c.copyWith(on: back, night: _nightOn && back)
            : (c.no == askodoxEyesFrontCam ? c.copyWith(on: front, night: _nightOn && front) : c)
    ]));
  }

  Future<void> _setLocal(AskodoxEyesLocal l) async {
    final lightWentOff = _local.light == 'auto' && l.light == 'off';
    _local = l;
    await _saveDual();
    if (lightWentOff) await _dualPhone?.lightOff();
    _stillPlan();
    if (!_local.preview) _still = null;
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    _phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, widget.businessId));
    final maxKg = double.tryParse('${widget.plan['scale_max_kg'] ?? ''}');
    if (maxKg != null && maxKg != _phone.scaleMaxKg) _phone = _phone.copyWith(scaleMaxKg: maxKg);
    final cam = await askodoxEyesRead(askodoxShopCamPrefsKey, widget.businessId);
    _host = '${cam['host'] ?? ''}';
    _user = '${cam['user'] ?? 'admin'}';
    _pass.text = '${cam['password'] ?? ''}';
    _custom = '${cam['custom'] ?? ''}';
    final b = '${cam['brand'] ?? ''}';
    if (askodoxCamBrands.contains(b)) _brand = b;
    final key = await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId);
    _key = '${key['key'] ?? ''}';
    _kid = '${key['kid'] ?? ''}';
    _nightOn = _phone.cams.isEmpty
        ? (_places.where((p) => p['key'] == 'night').firstOrNull?['night_default'] == true)
        : _phone.cams.any((c) => c.night);
    _onvif = AskodoxOnvifSource.list((await askodoxEyesRead(askodoxEyesOnvifPrefs, widget.businessId))['sources']);
    _peopleAnswer = '${(await askodoxEyesRead(askodoxEyesPeopleAskPrefs, widget.businessId))['answer'] ?? ''}';
    // the DVR address is needed only when DVR channels are set up (phone, old phones and IP cameras run without it)
    final needsDvr = _phone.cams.any((c) => c.no >= 1 && c.no <= 16);
    _usePhone = _phone.cams.any((c) => c.no == askodoxEyesPhoneCam);
    _useFront = _phone.cams.any((c) => c.no == askodoxEyesFrontCam);
    final dual = await askodoxEyesRead(askodoxEyesDualPrefs, widget.businessId);
    _backShape = _shapeFrom(dual['back']);
    _frontShape = _shapeFrom(dual['front']);
    _togetherFailedAt = DateTime.tryParse('${dual['failed_at'] ?? ''}');
    _local = AskodoxEyesLocal.from(dual);
    _batteryAsk = AskodoxEyesBatteryAsk.from(await askodoxEyesRead(AskodoxEyesBatteryAsk.prefs, widget.businessId));
    _tooManyAsk = AskodoxEyesTooManyAsk.from(await askodoxEyesRead(AskodoxEyesTooManyAsk.prefs, widget.businessId));
    _dual = await askodoxEyesDualSupport();
    unawaited(_batteryCheck());
    if (_phone.registered && _phone.cams.isNotEmpty && _key.isNotEmpty && (_host.isNotEmpty || !needsDvr)) {
      _step = _Step.run;
    } else if (_host.isEmpty) {
      unawaited(_scan());
    } else {
      _step = _Step.dvr;
    }
    if (_phone.cams.isEmpty) {
      try {
        final raw = await _device.invokeMethod<Map>('deviceHealth');
        _phone = _phone.copyWith(liveCams: askodoxEyesLiveCamsFor(int.tryParse('${raw?['deviceTotalMb']}')));
      } catch (_) {}
    }
    if (mounted) setState(() {});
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
        ..._local.toJson(),
        if (_backShape != null) 'back': {'id': _backShape!.id, 'w': _backShape!.w, 'h': _backShape!.h},
        if (_frontShape != null) 'front': {'id': _frontShape!.id, 'w': _frontShape!.w, 'h': _frontShape!.h},
        if (_togetherFailedAt != null) 'failed_at': _togetherFailedAt!.toIso8601String(),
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
    all[widget.businessId] = {'host': _host, 'user': _user, 'password': _pass.text, 'custom': _custom, 'brand': _brand};
    await prefs.setString(askodoxShopCamPrefsKey, jsonEncode(all));
  }

  Future<void> _savePhone(AskodoxEyesPhone p) async {
    // while running, the runner saves its own copy (new seq); the old-phone links and recording days are the
    // screen's to change, so keep the screen's latest
    if (_runner != null) p = p.copyWith(helpers: _phone.helpers, recordDays: _phone.recordDays);
    _phone = p;
    await askodoxEyesWrite(askodoxEyesPhonePrefs, widget.businessId, p.toJson());
  }

  AskodoxEyesDvr _newDvr() {
    _dvr?.close();
    return _dvr = AskodoxEyesDvr(brand: _brand, host: _host, user: _user, password: _pass.text, custom: _custom);
  }

  // ---------------------------------------------------------------------------------------------- DVR

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _note = _te ? 'షాప్ Wi-Fi లో DVR వెతుకుతున్నాను...' : 'Looking for the DVR on the shop Wi-Fi...';
    });
    final found = await askodoxEyesScan();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = found;
      if (found.isNotEmpty) {
        _host = found.first.host;
        _brand = found.first.brand;
        _note = '';
      } else {
        _note = _te
            ? 'DVR దొరకలేదు. పర్వాలేదు, ఈ ఫోన్ కెమెరాతోనే చూస్తాను. (DVR ఉంటే: ఈ ఫోన్ అదే Wi-Fi లో ఉండాలి.)'
            : 'No DVR found. No problem, this phone\'s own camera will watch. (With a DVR: this phone must be on its Wi-Fi.)';
      }
    });
    if (found.isEmpty && _step == _Step.dvr) {
      // No DVR: IP cameras (ONVIF) answer a quick Wi-Fi question; with none, the phone's own camera is the base.
      final ip = await _findOnvif(quick: true);
      if (!mounted || _step != _Step.dvr) return;
      if (ip) {
        setState(() {
          _step = _Step.onvif;
          _note = '';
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
      _busy = true;
      _note = _te ? 'IP కెమెరాలు (ONVIF) వెతుకుతున్నాను...' : 'Looking for IP cameras (ONVIF)...';
    });
    final own = await askodoxEyesOwnAddress();
    final found = own == null ? const <AskodoxOnvifFound>[] : await (quick ? askodoxOnvifDiscover(own) : askodoxOnvifFind(own));
    if (!mounted) return false;
    setState(() {
      _busy = false;
      _note = '';
      _onvifLooked = true;
      // devices not added yet first
      _onvifFound = [
        ...found.where((f) => !_onvif.any((s) => s.host == f.host)),
        ...found.where((f) => _onvif.any((s) => s.host == f.host)),
      ];
      _onvifAt = 0;
      _onvifKeepSignIn();
    });
    return found.isNotEmpty;
  }

  void _onvifKeepSignIn() {
    final f = _onvifFound.elementAtOrNull(_onvifAt);
    final kept = f == null ? null : _onvif.where((s) => s.host == f.host).firstOrNull;
    if (kept != null) {
      _onvifUserCtl.text = kept.user;
      _onvifPass.text = kept.password;
    }
  }

  void _openOnvif() {
    setState(() => _step = _Step.onvif);
    if (_onvifFound.isEmpty) unawaited(_findOnvif());
  }

  /// Signs in to one device ONCE with [user] / [password] (the first refusal stops: cameras lock after wrong tries),
  /// keeps it, and takes a picture of each channel (up to 16). Null when added, else why not.
  Future<AskodoxOnvifState?> _addOnvif(AskodoxOnvifFound f, String user, String password) async {
    final client = AskodoxOnvifClient(service: f.service, user: user, password: password);
    final channels = await client.channels();
    final state = client.state;
    client.close();
    if (channels.isEmpty) return state == AskodoxOnvifState.ok ? AskodoxOnvifState.notOnvif : state;
    // phase 3: its events / PTZ addresses and channel tokens are kept too (read in the same sign-in)
    final src = AskodoxOnvifSource(
            service: f.service,
            user: user,
            password: password,
            name: f.name.isNotEmpty ? f.name : f.hardware,
            uris: channels)
        .withDetails(client);
    final list = [..._onvif];
    var i = list.indexWhere((s) => s.host == src.host);
    if (i < 0) {
      if (list.length >= 8) return AskodoxOnvifState.unreachable;
      list.add(src);
      i = list.length - 1;
    } else {
      list[i] = src;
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
    _onvif = list;
    await askodoxEyesWrite(
        askodoxEyesOnvifPrefs, widget.businessId, {'sources': [for (final s in list) s.toJson()]});
    _pictures.removeWhere((k, _) => askodoxEyesIsOnvif(k) && (k - 1000) ~/ 100 == i);
    _pictures.addAll(pics);
    _onvifFresh.add(i);
    return null;
  }

  /// "Look at the cameras" on the ONVIF card: this device first, then every other one found with the same sign-in
  /// (most shops use one password for all; each device is asked only once).
  Future<void> _tryOnvif() async {
    final f = _onvifFound.elementAtOrNull(_onvifAt);
    if (f == null) return;
    setState(() {
      _busy = true;
      _note = _te ? 'IP కెమెరా చూస్తున్నాను...' : 'Looking at the IP camera...';
    });
    final why = await _addOnvif(f, _onvifUser, _onvifPass.text);
    if (!mounted) return;
    if (why != null) {
      setState(() {
        _busy = false;
        _note = switch (why) {
          AskodoxOnvifState.wrongPassword => _te
              ? 'ONVIF యూజర్ / పాస్వర్డ్ సరిపోలేదు. ఒక్కసారే ప్రయత్నించాను (కెమెరా lock అవ్వకుండా). చాలా కెమెరాల్లో ONVIF కి వేరే యూజర్ ఉంటుంది: సరిచూసి మళ్ళీ నొక్కండి.'
              : 'ONVIF user / password did not match. I tried only once (so the camera does not lock). Many cameras have a separate ONVIF user: check it and tap again.',
          AskodoxOnvifState.unreachable => _te
              ? 'కెమెరా జవాబు ఇవ్వలేదు (లేదా ఇప్పటికే 8 IP కెమెరాలు ఉన్నాయి). Wi-Fi చూడండి.'
              : 'The camera did not answer (or 8 IP cameras are already added). Check the Wi-Fi.',
          _ => _te ? 'ఈ పరికరం ఫోటో ఇవ్వలేదు. వేరేది ఎంచుకోండి.' : 'This device gave no picture. Pick another.',
        };
      });
      return;
    }
    // the same sign-in on the other devices found (once each, never twice)
    final skipped = <String>[];
    for (final o in _onvifFound) {
      if (o.host == f.host || _onvif.any((s) => s.host == o.host)) continue;
      if (await _addOnvif(o, _onvifUser, _onvifPass.text) != null) skipped.add(o.name.isEmpty ? o.host : o.name);
      if (!mounted) return;
    }
    final added = _pictures.keys.where(askodoxEyesIsOnvif).length;
    if (skipped.isEmpty) {
      setState(() {
        _busy = false;
        _note = '';
      });
      await _toHelpers();
      return;
    }
    // some devices have another password: ask for those, or go on with what there is ("no")
    setState(() {
      _busy = false;
      _onvifAt = _onvifFound.indexWhere((o) => !_onvif.any((s) => s.host == o.host));
      if (_onvifAt < 0) _onvifAt = 0;
      _onvifPass.clear();
      _note = _te
          ? '$added IP కెమెరాలు కలిశాయి. ${skipped.join(', ')} కి వేరే పాస్వర్డ్ ఉంది: పెట్టండి, లేదా "కాదు" తో ముందుకు.'
          : '$added IP cameras added. ${skipped.join(', ')} has another password: type it, or "no" to go on.';
    });
  }

  /// The message for the shop's camera installer when no ONVIF device answers (copied; the person sends it).
  String get _installerNote => _te
      ? 'నమస్తే, మా షాప్ కెమెరాల్లో ONVIF on చేసి, ONVIF కోసం ఒక user (పేరు, పాస్వర్డ్) పెట్టగలరా? ASKODOX app కెమెరాలు చదవడానికి కావాలి.'
      : 'Hi, could you turn on ONVIF on our shop cameras and add an ONVIF user (name and password)? The ASKODOX app needs it to read the cameras.';

  // ---------------------------------------------------------------------------------------------- phone camera

  Future<void> _openPhoneCam() async {
    setState(() {
      _step = _Step.phoneCam;
      _stand = AskodoxEyesStand.waiting;
      _standBefore = null;
    });
    final cam = _phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1);
    final ok = await cam.start();
    if (!mounted) return;
    if (!ok) {
      setState(() => _note = _te
          ? 'కెమెరా తెరవలేకపోయాను. ASKODOX కి కెమెరా అనుమతి ఇచ్చారా? (Settings → Apps → ASKODOX → Camera)'
          : 'Could not open the camera. Did ASKODOX get camera permission? (Settings → Apps → ASKODOX → Camera)');
      return;
    }
    _note = '';
    _standTick?.cancel();
    _standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
    setState(() {});
  }

  void _standLook() {
    final front = _step == _Step.frontCam;
    final grey = (front ? _frontCam : _phoneCam)?.grey(askodoxEyesGridW, askodoxEyesGridH);
    if (grey == null || !mounted) return;
    final hint = askodoxEyesStandHint(grey, _standBefore);
    _standBefore = grey;
    if (hint == _stand) return;
    setState(() => _stand = hint);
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
    _standTick?.cancel();
    setState(() => _busy = true);
    final pic = await _phoneCam?.picture(sub: false);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _busy = false;
        _note = _te ? 'కెమెరా నుండి ఫోటో రాలేదు. మళ్ళీ ప్రయత్నించండి.' : 'No picture from the camera. Try again.';
      });
      return;
    }
    _usePhone = true;
    _pictures
      ..remove(askodoxEyesPhoneCam)
      ..[askodoxEyesPhoneCam] = pic;
    _backShape = _shapeOf(_phoneCam) ?? _backShape;
    await _saveDual();
    setState(() {
      _busy = false;
      _note = '';
    });
    if (_dual.hasFront) {
      await _openFrontCam();
    } else {
      await _toHelpers();
    }
  }

  // ---------------------------------------------------------------------------------------------- front camera

  /// The front camera's card: the back camera is let go first (most phones open one camera at a time).
  Future<void> _openFrontCam({bool fromRun = false}) async {
    _standTick?.cancel();
    _frontFromRun = fromRun;
    _frontSaid = false;
    await _phoneCam?.stop();
    if (!mounted) return;
    setState(() {
      _step = _Step.frontCam;
      _stand = AskodoxEyesStand.waiting;
      _standBefore = null;
      _note = '';
    });
    final cam = _frontCam ??= AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1, front: true);
    final ok = await cam.start();
    if (!mounted) return;
    if (!ok) {
      // no front camera after all, or no permission: go on without it
      await _frontOff();
      return;
    }
    _standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
    setState(() {});
  }

  /// Both at once on this phone? (Its own answer, for the two lenses ASKODOX uses.)
  bool get _togetherHere {
    final b = _backShape?.id ?? '';
    return b.isEmpty ? _dual.anyTogether : _dual.togetherFor(b, _frontCam?.id ?? _frontShape?.id ?? '');
  }

  String get _frontPlaceName => _placeName(askodoxEyesFrontPlace(_placeKeys,
      backPlace: _phone.cams.where((c) => c.no == askodoxEyesPhoneCam).firstOrNull?.place));

  /// What the front card says (and speaks once): what the front camera can watch, and how this phone runs both.
  String get _frontLine {
    final te = _te, place = _frontPlaceName;
    final how = _togetherHere
        ? (te
            ? 'ఈ ఫోన్ రెండు కెమెరాలు ఒకేసారి చూడగలదు. ఒకేసారి పని చేయకపోయినా, వేడెక్కినా, ${askodoxEyesTurnSlot.inSeconds} సెకన్లకు ఒకసారి మార్చి మార్చి చూస్తాను.'
            : 'This phone can watch with both cameras at once. If that does not work, or it gets hot, I switch between them every ${askodoxEyesTurnSlot.inSeconds} s.')
        : (te
            ? 'ఈ ఫోన్ ఒకేసారి ఒక కెమెరా మాత్రమే తెరుస్తుంది: వెనుక, ముందు ${askodoxEyesTurnSlot.inSeconds} సెకన్లకు ఒకసారి మార్చి మార్చి చూస్తాను.'
            : 'This phone opens one camera at a time: I switch between back and front every ${askodoxEyesTurnSlot.inSeconds} s.');
    return te
        ? 'ఫోన్ screen వైపు ఉన్న కెమెరా కూడా వాడనా? ఉదాహరణకి $place చూడవచ్చు. $how ఫోటోలో కావలసినది కనిపిస్తే అవును.'
        : 'Use the camera on the screen side too? It could watch the $place, for example. $how Tap yes if the picture shows what you want.';
  }

  void _sayFront() {
    if (_frontSaid) return;
    _frontSaid = true;
    _say(_frontLine);
  }

  Future<void> _frontPlaced() async {
    _standTick?.cancel();
    setState(() => _busy = true);
    final pic = await _frontCam?.picture(sub: false);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _busy = false;
        _note = _te ? 'కెమెరా నుండి ఫోటో రాలేదు. మళ్ళీ ప్రయత్నించండి.' : 'No picture from the camera. Try again.';
      });
      _standTick = Timer.periodic(const Duration(seconds: 1), (_) => _standLook());
      return;
    }
    _useFront = true;
    _pictures[askodoxEyesFrontCam] = pic;
    _frontShape = _shapeOf(_frontCam) ?? _frontShape;
    await _saveDual();
    await _frontCam?.stop();
    _frontCam = null;
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = '';
    });
    if (_frontFromRun) {
      _toCams(startNo: askodoxEyesFrontCam);
    } else {
      await _toHelpers();
    }
  }

  /// "no" / "stop" on the front card, or no front camera: this phone watches with its back camera only.
  Future<void> _frontOff() async {
    _standTick?.cancel();
    _pendingSide = null;
    _useFront = false;
    _pictures.remove(askodoxEyesFrontCam);
    await _frontCam?.stop();
    _frontCam = null;
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = '';
    });
    if (_frontFromRun) {
      setState(() => _step = _Step.run);
    } else {
      await _toHelpers();
    }
  }

  /// A front-camera picture for the cameras step (after a DVR scan), with the back camera let go first.
  Future<List<int>?> _frontPicture() async {
    await _phoneCam?.stop();
    final cam = _frontCam ??= AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1, front: true);
    final p = await cam.start() && await cam.firstFrame() ? await cam.picture(sub: false) : null;
    _frontShape = _shapeOf(cam) ?? _frontShape;
    await cam.stop();
    _frontCam = null;
    return p;
  }

  /// Old setups have no lens sizes saved: learn them once at start (a second each), so both-at-once can be tried.
  Future<void> _learnShapes(bool back, {bool front = true}) async {
    var changed = false;
    if (back && _backShape == null) {
      final cam = AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1);
      if (await cam.start() && await cam.firstFrame()) _backShape = _shapeOf(cam);
      await cam.stop();
      changed = true;
    }
    if (front && _frontShape == null) {
      final cam = AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1, front: true);
      if (await cam.start() && await cam.firstFrame()) _frontShape = _shapeOf(cam);
      await cam.stop();
      changed = true;
    }
    if (changed) await _saveDual();
  }

  Future<void> _phoneOff() async {
    _standTick?.cancel();
    _usePhone = false;
    await _phoneCam?.stop();
    _phoneCam = null;
    await _frontCam?.stop();
    _frontCam = null;
  }

  Future<void> _tryPassword() async {
    setState(() {
      _busy = true;
      _note = '';
    });
    final dvr = _newDvr();
    final pic = await dvr.picture(1);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _busy = false;
        _note = dvr.state == AskodoxEyesDvrState.wrongPassword
            ? (_te
                ? 'పాస్వర్డ్ సరిపోలేదు. ఒక్కసారి మాత్రమే ప్రయత్నించాను (DVR lock అవ్వకుండా). సరిచూసి మళ్ళీ నొక్కండి.'
                : 'Password did not match. I tried only once (so the DVR does not lock). Check it and tap again.')
            : (_te ? 'DVR నుండి ఫోటో రాలేదు. Wi-Fi చూడండి.' : 'No picture from the DVR. Check the Wi-Fi.');
      });
      return;
    }
    await _saveDvr();
    await _findCams(dvr, first: pic);
  }

  // ---------------------------------------------------------------------------------------------- cameras

  Future<void> _findCams(AskodoxEyesDvr dvr, {required List<int> first}) async {
    setState(() => _note = _te ? 'కెమెరాలు చూస్తున్నాను...' : 'Looking at the cameras...');
    _dvrScanned = true;
    _pictures
      ..clear()
      ..[1] = first;
    for (var n = 2; n <= 16; n++) {
      final p = await dvr.picture(n, sub: false);
      if (p == null) {
        if (n > 4) break; // past the first empty channel after 4: no more cameras
        continue;
      }
      _pictures[n] = p;
    }
    if (_usePhone) {
      final cam = _phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1);
      final p = await cam.start() && await cam.firstFrame() ? await cam.picture(sub: false) : null;
      if (p != null) _pictures[askodoxEyesPhoneCam] = p;
      _backShape = _shapeOf(cam) ?? _backShape;
      if (_useFront) {
        final f = await _frontPicture();
        if (f != null) _pictures[askodoxEyesFrontCam] = f;
      }
      await _saveDual();
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = '';
    });
    await _toHelpers();
  }

  // ---------------------------------------------------------------------------------------------- old phones

  AskodoxEyesHelperClient get _helpers => _helperClient ??= AskodoxEyesHelperClient();

  /// Next after this phone's camera / the DVR: old phones on the same Wi-Fi as more cameras.
  Future<void> _toHelpers() async {
    setState(() => _step = _Step.helpers);
    if (_mainName.isEmpty) {
      try {
        final h = await _device.invokeMethod<Map>('deviceHealth');
        _mainName = '${h?['model'] ?? ''}';
      } catch (_) {}
    }
    // pictures of the old phones already paired (they may have been moved)
    for (final e in _phone.helpers.entries) {
      final p = await _helpers.picture(e.value, sub: false);
      if (p != null) _pictures[e.key] = p;
    }
    await _scanHelpers();
  }

  Future<void> _scanHelpers() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _note = _te ? 'అదే Wi-Fi లో పాత ఫోన్లు వెతుకుతున్నాను...' : 'Looking for old phones on the same Wi-Fi...';
    });
    final found = await _helpers.scan();
    if (!mounted) return;
    final known = {for (final l in _phone.helpers.values) l.id};
    setState(() {
      _busy = false;
      _note = '';
      _helpersFound = found;
      _helpersPicked
        ..clear()
        ..addAll([for (final f in found) if (!known.contains(f.id)) f.id]);
    });
  }

  /// Pairs each picked old phone; the person taps yes ON THAT PHONE too. Then its picture joins the cameras.
  Future<void> _pairHelpers() async {
    final links = Map<int, AskodoxEyesHelperLink>.of(_phone.helpers);
    final picked = [for (final f in _helpersFound) if (_helpersPicked.contains(f.id)) f];
    for (final f in picked) {
      final no = links.entries.where((e) => e.value.id == f.id).map((e) => e.key).firstOrNull ??
          askodoxEyesFreeHelperNo(links.keys);
      if (!mounted) return;
      setState(() {
        _busy = true;
        _note = _te
            ? '"${f.name}" ఫోన్ లో "అవును" నొక్కండి (90 సెకన్లు)...'
            : 'Tap "yes" on the phone "${f.name}" (90 seconds)...';
      });
      final link = await _helpers.pair(f, _mainName.isEmpty ? 'ASKODOX' : _mainName);
      if (link == null) {
        if (mounted) {
          setState(() => _note = _te
              ? '"${f.name}" జత కాలేదు (ఆ ఫోన్ లో కాదు నొక్కారు, లేదా సమయం అయిపోయింది).'
              : '"${f.name}" did not pair (no was tapped there, or time ran out).');
        }
        continue;
      }
      links[no] = link;
      await _savePhone(_phone.copyWith(helpers: links));
      final p = await _helpers.picture(link, sub: false);
      if (p != null) _pictures[no] = p;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (_note.contains('90')) _note = '';
    });
    _toCams();
  }

  /// One card per camera: this phone's (0), the DVR's (1..16), the old phones' (21 and up).
  void _toCams({int? startNo}) {
    final old = {for (final c in _phone.cams) c.no: c};
    final nos = {..._pictures.keys, ...old.keys}.toList()..sort();
    // a NEW front camera goes last, so the cameras already set up keep their order
    if (nos.contains(askodoxEyesFrontCam) && !old.containsKey(askodoxEyesFrontCam)) {
      nos
        ..remove(askodoxEyesFrontCam)
        ..add(askodoxEyesFrontCam);
    }
    nos.removeWhere((n) =>
        (n == askodoxEyesPhoneCam && !_usePhone) ||
        (n == askodoxEyesFrontCam && !_useFront) ||
        (askodoxEyesIsHelper(n) && !_phone.helpers.containsKey(n)) ||
        (n >= 1 && n <= 16 && _dvrScanned && !_pictures.containsKey(n)) ||
        (askodoxEyesIsOnvif(n) && !_onvifKept(n)) ||
        (askodoxEyesIsOnvif(n) && _onvifFresh.contains((n - 1000) ~/ 100) && !_pictures.containsKey(n)) ||
        (!old.containsKey(n) && !_pictures.containsKey(n)));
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
            night: _nightOn,
          ));
      i++;
    }
    if (draft.isEmpty) {
      setState(() {
        _step = _Step.dvr;
        _note = _te
            ? 'ఒక్క కెమెరా కూడా లేదు. ఈ ఫోన్ కెమెరా గానీ, పాత ఫోన్ గానీ, DVR గానీ కలపండి.'
            : 'No camera yet. Add this phone\'s camera, an old phone or a DVR.';
      });
      return;
    }
    final at = startNo == null ? 0 : math.max(0, draft.indexWhere((c) => c.no == startNo));
    setState(() {
      _draft = draft;
      _camAt = at;
      _step = _Step.cams;
    });
    if (!old.containsKey(draft[at].no)) unawaited(_guess(at));
  }

  bool _onvifKept(int no) {
    final i = (no - 1000) ~/ 100;
    return i < _onvif.length && _onvif[i].uris.containsKey(no % 100);
  }

  /// The AI's guess for one camera: faces pixelated on THIS phone first; nothing leaves if that fails.
  Future<void> _guess(int at) async {
    if (at >= _draft.length || _noGuess) return; // children / patients: boxes by hand only, no AI look
    final cam = _draft[at];
    final pic = _pictures[cam.no];
    if (pic == null) return;
    setState(() => _busy = true);
    try {
      final safe = await askodoxEyesBlurForGuess(pic);
      if (safe != null) {
        final g = await _repo.eyesGuess(widget.businessId, base64Encode(safe));
        final place = '${g['place'] ?? ''}';
        final line = AskodoxEyesLine.from(g['line'], g['inside']);
        final display = AskodoxEyesBox.from(g['display']);
        _draft[at] = cam.copyWith(
          place: _placeKeys.contains(place) ? place : null,
          line: line,
          display: display,
          zone: place == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
        );
      }
    } catch (_) {
      // keep the default guess; the owner says yes / no
    }
    if (mounted) setState(() => _busy = false);
  }

  void _nextPlace() {
    final cam = _draft[_camAt];
    final keys = _placeKeys;
    final next = keys.isEmpty ? 'door' : keys[(keys.indexOf(cam.place) + 1) % keys.length];
    setState(() => _draft[_camAt] = cam.copyWith(
          place: next,
          zone: next == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
          clearZone: next != 'counter',
        ));
  }

  Future<void> _camDone(bool keep) async {
    if (!keep) _draft[_camAt] = _draft[_camAt].copyWith(on: false);
    if (_camAt + 1 < _draft.length) {
      setState(() => _camAt++);
      unawaited(_guess(_camAt));
      return;
    }
    final cams = [for (final c in _draft) c.copyWith(night: _nightOn && c.on)];
    await _savePhone(_phone.copyWith(cams: cams));
    _spotAt = 0;
    _spotSel = null;
    if (_spotPlaces.isNotEmpty && _spotCams.isNotEmpty) {
      setState(() => _step = _Step.spots);
      return;
    }
    _afterSpots();
  }

  void _afterSpots() {
    setState(
        () => _step = _phone.cams.any((c) => c.on && c.allSpots.any((s) => s.scale)) ? _Step.scale : _Step.perTrip);
    if (_step == _Step.scale) unawaited(_guessDecimals());
  }

  AskodoxEyesCam? get _spotCam => _spotAt < _spotCams.length ? _spotCams[_spotAt] : null;

  Future<void> _saveCam(AskodoxEyesCam cam) async {
    await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.no == cam.no ? cam : c]));
    if (mounted) setState(() {});
  }

  /// "+ table": a new spot of [place] in the middle of the picture; two taps on the picture move it.
  Future<void> _addSpot(String place) async {
    final cam = _spotCam;
    if (cam == null || cam.allSpots.length >= askodoxEyesSpotMax) return;
    final id = askodoxEyesSpotId(_rand, [for (final s in cam.allSpots) s.id]);
    final tables = _planList('tables'), products = _planList('products_kg');
    final used = {
      for (final c in _phone.cams)
        for (final s in c.allSpots) s.tableId
    };
    final table = place == 'table' ? tables.where((t) => !used.contains('${t['id']}')).firstOrNull : null;
    final product = place == 'counter_scale' ? products.firstOrNull : null;
    final spot = AskodoxEyesSpot(
      id: id,
      place: place,
      box: const AskodoxEyesBox(0.35, 0.35, 0.65, 0.65),
      digits: place == 'counter_scale' ? (cam.display ?? const AskodoxEyesBox(0.4, 0.15, 0.6, 0.25)) : null,
      tableId: '${table?['id'] ?? ''}',
      tableName: '${table?['name'] ?? ''}',
      productId: '${product?['id'] ?? ''}',
      productName: '${product?['name'] ?? ''}',
      decimals: cam.decimals,
    );
    _spotSel = id;
    _drawDigits = false;
    await _saveCam(cam.withSpot(spot));
  }

  AskodoxEyesSpot? get _selSpot {
    final cam = _spotCam;
    if (cam == null) return null;
    final all = cam.allSpots;
    return all.where((s) => s.id == _spotSel).firstOrNull ?? all.lastOrNull;
  }

  Future<void> _spotBox(AskodoxEyesBox box) async {
    final cam = _spotCam, spot = _selSpot;
    if (cam == null || spot == null) return;
    if (_drawDigits) {
      _drawDigits = false;
      await _saveCam(cam.withSpot(spot.copyWith(digits: box)));
      return;
    }
    // a new box needs a new empty picture
    await _saveCam(cam.withSpot(spot.copyWith(box: box, clearRef: true)));
    if (spot.place == 'counter_scale') setState(() => _drawDigits = true);
  }

  /// The owner said the spots are empty now: one fresh look becomes each spot's empty picture.
  Future<void> _spotsEmpty() async {
    final cam = _spotCam;
    if (cam == null) return;
    setState(() => _busy = true);
    try {
      final jpeg = await _sources().picture(cam.no, sub: true);
      final grid = jpeg == null ? null : await askodoxEyesGrey(jpeg);
      if (grid != null) {
        var c = cam;
        for (final s in cam.allSpots) {
          if (!s.dwell) continue;
          final w = AskodoxEyesSpotWatch(s)..takeReference(grid);
          final ref = w.reference;
          if (ref != null) c = c.withSpot(s.copyWith(ref: ref));
        }
        await _saveCam(c);
        if (jpeg != null) _pictures[cam.no] = jpeg;
      } else {
        _note = _te ? 'కెమెరా ఫోటో రాలేదు. మళ్ళీ అవును నొక్కండి.' : 'No picture from the camera. Press yes again.';
      }
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
    if (_spotCam?.allSpots.where((s) => s.dwell).every((s) => s.ref != null) ?? false) _nextSpotCam();
  }

  void _nextSpotCam() {
    _spotSel = null;
    _drawDigits = false;
    if (_spotAt + 1 < _spotCams.length) {
      setState(() => _spotAt++);
      return;
    }
    _afterSpots();
  }

  int _decimals = 2;
  double? _scaleRead;

  /// Reads the display once now to guess how many digits come after the point.
  Future<void> _guessDecimals() async {
    final cam = _phone.cams.where((c) => c.on && c.allSpots.any((s) => s.scale)).firstOrNull;
    final digits = cam?.allSpots.firstWhere((s) => s.scale).digits;
    final pic = cam == null ? null : await _sources().picture(cam.no, sub: false);
    if (cam == null || pic == null || digits == null) return;
    final reader = _reader ??= AskodoxEyesDisplayReader();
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

  Future<void> _pair() async {
    setState(() => _busy = true);
    try {
      if (_key.isEmpty) {
        _key = askodoxEyesNewKey();
        _kid = askodoxEyesKid(_key);
        await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, {'key': _key, 'kid': _kid});
      }
      String token = '';
      try {
        token = await ref.read(askodoxPushBackendProvider).token() ?? '';
      } catch (_) {}
      final out = await _repo.eyesDevice(widget.businessId, pushToken: token, kid: _kid);
      await _savePhone(_phone.copyWith(secret: '${out['secret'] ?? ''}'));
      setState(() {
        _qrUntil = DateTime.now().add(const Duration(minutes: 2));
        _step = _Step.pair;
      });
    } catch (_) {
      _note = _te ? 'జత కాలేదు. నెట్ చూడండి (ఓనర్ / మేనేజర్ మాత్రమే).' : 'Could not pair. Check the net (owner / manager only).';
    }
    if (mounted) setState(() => _busy = false);
  }

  AskodoxEyesSources _sources() => AskodoxEyesSources(
        phone: _dualPhone?.back ?? _phoneCam,
        front: _dualPhone?.front,
        closeLenses: () async {
          await _dualPhone?.stop();
          await _phoneCam?.stop();
        },
        dvr: _phone.cams.any((c) => c.no >= 1 && c.no <= 16) && _host.isNotEmpty ? (_dvr ?? _newDvr()) : null,
        onvif: _phone.cams.any((c) => c.on && askodoxEyesIsOnvif(c.no))
            ? [
                for (final o in _onvif)
                  AskodoxEyesDvr(brand: 'onvif', host: o.host, user: o.user, password: o.password, uris: o.uris)
              ]
            : const [],
        helpers: Map.of(_phone.helpers),
        helperClient: _phone.helpers.isEmpty ? null : _helpers,
        // the router gave an old phone a new address: keep it, so the next start finds it at once
        onMoved: (no, link) {
          _phone = _phone.copyWith(helpers: {..._phone.helpers, no: link});
          unawaited(_savePhone(_phone));
        },
      );

  Future<void> _start() async {
    final pending = _pendingSide;
    if (pending != null && _phone.cams.any((c) => c.no == askodoxEyesFrontCam)) {
      _pendingSide = null;
      await _setSide(pending);
    }
    final useBack = _phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam);
    final useFront = _phone.cams.any((c) => c.on && c.no == askodoxEyesFrontCam);
    if (useFront || (useBack && _dual.single)) {
      // this phone's cameras: the person chose back / front / both; ASKODOX picks both at once / turns / back only
      // (hot) and changes it as it goes. Apps with the newer native part open each side natively (cooler) and can
      // light the back flash at night.
      await _phoneCam?.stop();
      _phoneCam = null;
      await _learnShapes(useBack, front: useFront);
      final dual = _dualPhone = AskodoxEyesDualPhone(
        useBack: useBack,
        useFront: useFront,
        support: _dual,
        lightAuto: () => _local.light == 'auto',
        inNight: () => askodoxEyesInNight(_nightFrom, _nightTo, _runner?.ist ?? DateTime.now()),
        backShape: _backShape,
        frontShape: _frontShape,
        lowMemory: _phone.liveCams <= 1,
        togetherFailedAt: _togetherFailedAt,
        health: () async => Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {}),
        busy: (cam) => _runner?.busy(cam) ?? false,
        onTogetherFailed: () {
          _togetherFailedAt = DateTime.now();
          unawaited(_saveDual());
        },
        onChange: () {
          if (mounted) setState(() {});
        },
      );
      if (!await dual.start()) {
        await dual.stop();
        _dualPhone = null;
        if (mounted) {
          setState(() => _note = _te
              ? 'ఫోన్ కెమెరా తెరవలేకపోయాను. కెమెరా అనుమతి చూడండి, వేరే app కెమెరా వాడుతుంటే మూసేయండి.'
              : 'Could not open the phone camera. Check camera permission and close any other app using it.');
        }
        return;
      }
    } else if (useBack) {
      final cam = _phoneCam ??= AskodoxEyesPhoneCamera(lowMemory: _phone.liveCams <= 1);
      if (!await cam.start() || !await cam.firstFrame()) {
        if (mounted) {
          setState(() => _note = _te
              ? 'ఫోన్ కెమెరా తెరవలేకపోయాను. కెమెరా అనుమతి చూడండి, వేరే app కెమెరా వాడుతుంటే మూసేయండి.'
              : 'Could not open the phone camera. Check camera permission and close any other app using it.');
        }
        return;
      }
    }
    final sources = _runSources = _sources();
    await _onvifStart(sources);
    await _peopleStart();
    await _chargingNote();
    final reader = _reader ??= AskodoxEyesDisplayReader();
    final runner = AskodoxEyesRunner(
      businessId: widget.businessId,
      phone: _phone,
      keyB64: _key,
      nightFrom: _nightFrom,
      nightTo: _nightTo,
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) => sources.picture(cam, sub: sub),
        look: sources.look,
        generation: sources.generation,
        grey: (jpeg, w, h) => askodoxEyesGrey(jpeg, w: w, h: h),
        readDisplay: (jpeg, box, decimals) => reader.read(jpeg, box, decimals: decimals),
        crop: (jpeg, box) {
          final c = askodoxEyesCrop(jpeg, box, maxW: 320, quality: 80);
          return c == null ? null : askodoxEyesB64(c);
        },
        ask: (b64) async {
          try {
            final out = await _repo.eyesAsk(widget.businessId, _phone.secret, b64);
            return double.tryParse('${out['kg']}');
          } catch (_) {
            return null;
          }
        },
        putBox: (box, {bool news = false, String? hint}) async {
          try {
            await _repo.eyesPutBox(widget.businessId, _phone.secret, box, news: news, hint: hint);
            return true;
          } catch (_) {
            return false;
          }
        },
        table: (tableId, sat) async {
          try {
            final out = await _repo.eyesTable(widget.businessId, _phone.secret, tableId, sat);
            return out['changed'] == true;
          } catch (_) {
            return false;
          }
        },
        alert: (name) async {
          try {
            await _repo.eyesAlert(widget.businessId, _phone.secret, name);
          } catch (_) {}
        },
        alive: (from, to) async {
          try {
            final out = await _repo.eyesAlive(widget.businessId, _phone.secret, guardFrom: from, guardTo: to);
            return DateTime.tryParse('${out['server_time']}');
          } catch (_) {
            return null;
          }
        },
        savePhone: _savePhone,
        motionAt: (cam) => sources.motionAt[cam],
        ptzHome: _ptzHome,
        people: (cam, box) => _people(sources, cam, box),
        holdBack: (cam) => (_nightCheck ??= AskodoxAiNightCheck(vision: AskodoxAiVision.instance))
            .holdBack(() => sources.picture(cam, sub: true)),
      ),
      onNote: (te, en) {
        if (mounted) setState(() => _runNote = _te ? te : en);
      },
      // 2 GB phones: one AI people count every 5 s at most
      peopleGap: Duration(seconds: _phone.liveCams <= 1 ? 5 : 2),
    );
    _runner = runner..start();
    await _startRecorder(sources);
    // the camera already gives pictures: now Android may keep it watching with the screen off (old apps / refused:
    // the screen stays on, as before)
    if (_dual.keep && _ownPhoneOn) await _keepStart();
    await _screenRun();
    _refresh?.cancel();
    _refresh = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_watchHelpers());
      unawaited(_watchOwnPhone());
      if (mounted) setState(() {});
    });
    _stillPlan();
    if (mounted) setState(() {});
  }

  /// This phone's own cameras: renew the screen-off service every minute; no picture at all for 3 minutes -> one
  /// line for the owner (at most once an hour).
  Future<void> _watchOwnPhone() async {
    final runner = _runner, d = _dualPhone;
    if (runner == null) return;
    final now = DateTime.now();
    if (_keep.on && (_lastKeepRenew == null || now.difference(_lastKeepRenew!) >= const Duration(minutes: 1))) {
      _lastKeepRenew = now;
      await _keep.renew(_te);
      if (!_keep.on) await _screenRun(); // the service stopped: keep the screen on instead
    }
    if (d == null) return;
    final stopped = d.stoppedFor();
    if (stopped < const Duration(minutes: 3)) return;
    if (_stoppedSentAt != null && now.difference(_stoppedSentAt!) < const Duration(hours: 1)) return;
    _stoppedSentAt = now;
    final cam = _phone.cams.where((c) => c.on && askodoxEyesIsOwnPhone(c.no)).firstOrNull;
    await runner.offline(cam?.label(true) ?? 'ఫోన్ కెమెరా', now.subtract(stopped), stopped: true);
  }

  /// The phone cameras whose pictures this phone records (its own and the old phones').
  List<int> get _recordCams => [
        for (final c in _phone.cams)
          if (c.on && (askodoxEyesIsOwnPhone(c.no) || askodoxEyesIsHelper(c.no))) c.no
      ];

  Future<void> _startRecorder(AskodoxEyesSources sources) async {
    _recorder?.stop();
    _recorder = null;
    if (_phone.recordDays <= 0 || _recordCams.isEmpty) return;
    try {
      final dir = await askodoxEyesRecordDir();
      final rec = AskodoxEyesRecorder(
        dir: dir,
        cams: _recordCams,
        picture: sources.colorPicture,
        motionAt: (cam) => sources.motionAt[cam],
        keepDays: _phone.recordDays,
      );
      rec.capBytes = askodoxEyesRecordCap(await askodoxEyesFreeBytes(), await rec.usedBytes());
      _recorder = rec..start();
    } catch (_) {
      // no recording on this phone; counting goes on
    }
  }

  /// Old phones: off the Wi-Fi for 2 minutes -> one line for the owner; every minute, their charger / battery.
  Future<void> _watchHelpers() async {
    final sources = _runSources, runner = _runner;
    if (sources == null || runner == null || _phone.helpers.isEmpty) return;
    final now = DateTime.now();
    for (final e in sources.offlineSince.entries) {
      final key = '${e.key}|${e.value.toIso8601String()}';
      if (now.difference(e.value) >= const Duration(minutes: 2) && _offlineSent.add(key)) {
        final cam = _phone.cams.where((c) => c.no == e.key).firstOrNull;
        await runner.offline(cam?.label(true) ?? 'ఫోన్ కెమెరా', e.value);
      }
    }
    if (_lastHealth == null || now.difference(_lastHealth!) >= const Duration(minutes: 1)) {
      _lastHealth = now;
      for (final no in _phone.helpers.keys) {
        final st = await sources.helperStatus(no);
        if (st != null) _helperHealth[no] = st;
      }
    }
  }

  /// One line per old phone for the run card: watching / off the Wi-Fi / not charging.
  List<String> _helperLines(bool te) {
    final sources = _runSources;
    if (sources == null) return const [];
    return [
      for (final c in _phone.cams)
        if (c.on && askodoxEyesIsHelper(c.no))
          () {
            final off = sources.offlineSince[c.no];
            final st = _helperHealth[c.no];
            final bat = int.tryParse('${st?['battery'] ?? ''}');
            if (off != null) {
              final at = '${off.hour.toString().padLeft(2, '0')}:${off.minute.toString().padLeft(2, '0')}';
              return te ? '${c.label(true)}: $at నుండి Wi-Fi లో లేదు' : '${c.label(false)}: off the Wi-Fi since $at';
            }
            if (st?['charging'] == false) {
              return te
                  ? '${c.label(true)}: ఛార్జింగ్ లో లేదు${bat == null ? '' : ' ($bat%)'}'
                  : '${c.label(false)}: not charging${bat == null ? '' : ' ($bat%)'}';
            }
            return te ? '${c.label(true)}: చూస్తోంది ✓' : '${c.label(false)}: watching ✓';
          }()
    ];
  }

  /// Many old phones: space / Wi-Fi / taking-turns lines for the run card.
  List<String> _loadLines(bool te) {
    final sources = _runSources;
    if (sources == null) return const [];
    return askodoxEyesLoadLines(
      helpers: _phone.cams.where((c) => c.on && askodoxEyesIsHelper(c.no)).length,
      batch: askodoxEyesHelperBatch(_phone.liveCams),
      wifiBusy: _phone.helpers.isNotEmpty && sources.wifiBusy,
      squeezedAt: _recorder?.squeezedAt,
      now: DateTime.now(),
      days: _phone.recordDays,
      te: te,
    );
  }

  /// The camera phone must sit on its charger: say so when it is not.
  Future<void> _chargingNote() async {
    try {
      final raw = await _device.invokeMethod<Map>('deviceHealth');
      if (raw?['charging'] == false && mounted) {
        setState(() => _note = _te
            ? 'ఫోన్ ఛార్జింగ్ లో లేదు. రోజంతా చూడాలంటే ఛార్జర్ పెట్టండి.'
            : 'This phone is not charging. Put it on the charger to watch all day.');
      }
    } catch (_) {}
  }

  Future<void> _stop() async {
    _refresh?.cancel();
    _stillTick?.cancel();
    _stillTick = null;
    _still = null;
    try {
      await _keep.stop();
    } catch (_) {}
    _recorder?.stop();
    _recorder = null;
    await _runner?.stop();
    _onvifStop();
    final p = _runner?.phone;
    if (p != null) await _savePhone(p);
    _runner = null;
    _runSources = null;
    await _phoneCam?.stop();
    _phoneCam = null;
    await _dualPhone?.stop();
    _dualPhone = null;
    await _screen(false);
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------------------------- phase 3 E

  /// Each IP camera's own movement events (at night a look at once, by day its turn comes sooner) and, for cameras
  /// that turn, the way back to the ASKODOX place. A save from before phase 3 is read once more (one sign-in) for
  /// its event / PTZ addresses. No events service, or a refused sign-in: the cameras are looked at as before.
  Future<void> _onvifStart(AskodoxEyesSources sources) async {
    _onvifStop();
    final used = <int>{
      for (final c in _phone.cams)
        if (c.on && askodoxEyesIsOnvif(c.no))
          if (askodoxOnvifSplit(c.no) case (final i, _)) i
    };
    if (used.isEmpty) return;
    final list = [..._onvif];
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
      _onvif = list;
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
      _onvifEvents.add(ev);
      unawaited(ev.run().whenComplete(client.close));
    }
    // cameras that turn start from their place
    for (final c in _phone.cams) {
      if (c.on && c.ptz.isNotEmpty) unawaited(_ptzHome(c.no));
    }
  }

  void _onvifStop() {
    for (final ev in _onvifEvents) {
      ev.stop();
    }
    _onvifEvents.clear();
    for (final c in _ptzClients.values) {
      c.close();
    }
    _ptzClients.clear();
  }

  /// The PTZ handle of an IP camera's channel, or null (not an IP camera, no PTZ service, no channel token).
  AskodoxOnvifPtz? _ptzOf(int cam) {
    final at = askodoxOnvifSplit(cam);
    if (at == null) return null;
    final s = _onvif.elementAtOrNull(at.$1);
    final profile = s?.chans[at.$2]?.$1;
    if (s == null || s.ptz.isEmpty || profile == null || profile.isEmpty) return null;
    final client = _ptzClients[at.$1] ??=
        AskodoxOnvifClient(service: s.service, user: s.user, password: s.password, reclockOnce: true);
    if (client.state == AskodoxOnvifState.wrongPassword) return null;
    return AskodoxOnvifPtz(client: client, address: s.ptz, profile: profile);
  }

  /// Turns camera [cam] back to its ASKODOX place. False when it has none or the camera did not answer.
  Future<bool> _ptzHome(int cam) async {
    final preset = (_runner?.phone ?? _phone).cams.where((c) => c.no == cam).firstOrNull?.ptz ?? '';
    final ptz = preset.isEmpty ? null : _ptzOf(cam);
    if (ptz == null) return false;
    return ptz.goHome(preset);
  }

  /// Setup: "this camera turns: keep the place it shows now". Asks the camera whether it turns, then saves the place
  /// under the name ASKODOX (an existing one is reused).
  Future<void> _ptzKeep(AskodoxEyesCam cam) async {
    final ptz = _ptzOf(cam.no);
    if (ptz == null) return;
    setState(() => _busy = true);
    String? token;
    final moves = await ptz.moves();
    if (moves) token = await ptz.keepHere();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!moves) {
        _ptzNo.add(cam.no);
        _note = _te ? '${cam.label(true)} తిరగదు, దానికి ఏమీ అవసరం లేదు.' : '${cam.label(false)} does not turn; nothing needed.';
      } else if (token == null || token.isEmpty) {
        _note = _te
            ? 'ఈ camera చోటు పెట్టనివ్వలేదు. తర్వాత మళ్ళీ ప్రయత్నించండి.'
            : 'The camera did not keep the place. Try again later.';
      } else {
        final i = _draft.indexWhere((c) => c.no == cam.no);
        if (i >= 0) _draft[i] = _draft[i].copyWith(ptz: token);
        _note = _te
            ? '${cam.label(true)} ఎవరైనా తిప్పితే, ఈ చోటికి తిరిగి పెడతాను.'
            : 'If someone turns ${cam.label(false)}, I turn it back to this place.';
      }
    });
  }

  // ---------------------------------------------------------------------------------------------- phase 3 G

  bool get _peopleSpots =>
      _phone.cams.any((c) => c.on && c.allSpots.any((s) => s.dwell && askodoxEyesPeoplePlaces.contains(s.place)));

  /// People counts: the AI file already here -> loaded in the background; else (an app with the on-phone AI, not
  /// asked before) the run card asks once whether to download it. Old apps: nothing, the rough count stays.
  Future<void> _peopleStart() async {
    _peopleAskNow = false;
    if (!_peopleSpots) return;
    final v = AskodoxAiVision.instance;
    if (await v.hasFile(AskodoxAiKind.detect)) {
      unawaited(v.ready(AskodoxAiKind.detect));
      return;
    }
    if (_peopleAnswer.isNotEmpty) return;
    try {
      _peopleAskNow = await askodoxAiVisionChannel.invokeMethod<String>('runtime') == 'ok';
    } catch (_) {}
  }

  /// How many people the on-phone AI sees in [box] of camera [cam] now (the spot's crop + 20%); null = no AI file,
  /// the phone is warm or its battery is low, or no picture.
  Future<int?> _people(AskodoxEyesSources sources, int cam, AskodoxEyesBox box) async {
    final v = AskodoxAiVision.instance;
    final now = DateTime.now();
    if (_healthAt == null || now.difference(_healthAt!) >= const Duration(minutes: 1)) {
      _healthAt = now;
      try {
        _health = Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});
      } catch (_) {}
    }
    if (!askodoxEyesPeopleOk(
        loaded: v.loaded(AskodoxAiKind.detect), heat: askodoxEyesHeat(_health), lowBattery: askodoxEyesLowBattery(_health))) {
      return null;
    }
    final jpeg = await sources.picture(cam, sub: true);
    if (jpeg == null) return null;
    final crop = askodoxEyesPeopleCrop(box);
    final cut = askodoxEyesCrop(jpeg, crop, maxW: 320, quality: 85);
    final square = cut == null ? null : askodoxAiBytesSquare(cut);
    if (square == null) return null;
    final seen = await v.detect(square, minScore: 0.5);
    if (seen == null || seen.busy) return null;
    return askodoxEyesPeopleIn(seen.things, crop, box);
  }

  /// yes = download the AI file now (one time); no = not this time; stop = never ask on this phone.
  Future<void> _peopleAnswerSet(String answer) async {
    _peopleAskNow = false;
    if (answer == 'no') {
      if (mounted) setState(() {});
      return;
    }
    _peopleAnswer = answer;
    await askodoxEyesWrite(askodoxEyesPeopleAskPrefs, widget.businessId, {'answer': answer});
    if (answer != 'yes' || !mounted) {
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      _busy = true;
      _note = _te ? 'AI file దించుతున్నాను...' : 'Downloading the AI file...';
    });
    final problem = await AskodoxAiVision.instance.ready(AskodoxAiKind.detect);
    if (problem != null) {
      // not downloaded: ask again on the next start
      _peopleAnswer = '';
      await askodoxEyesWrite(askodoxEyesPeopleAskPrefs, widget.businessId, {'answer': ''});
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = problem == null
          ? (_te ? 'ఇప్పుడు మనుషులను AI తో లెక్కపెడతాను (ఈ ఫోన్ లోనే).' : 'People are now counted with the AI (on this phone).')
          : (_te ? 'AI file దించలేకపోయాను. నెట్ చూసి, తర్వాత మళ్ళీ అడుగుతాను.' : 'Could not download the AI file. Check the net; I will ask again later.');
    });
  }

  /// "Download the AI file for people counts?" on the run card, or null.
  Widget? _peopleCard(bool te) {
    if (_runner == null || !_peopleAskNow || _peopleAnswer.isNotEmpty) return null;
    final mb = askodoxAiModels[AskodoxAiKind.detect]!.megabytes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesPeopleAsk'),
        te: te,
        busy: _busy,
        title: te ? 'మనుషుల లెక్క' : 'People counts',
        line: te
            ? 'మనుషుల లెక్కకు AI file ($mb MB) దించనా? ఒకసారే, ఈ ఫోన్ లోనే నడుస్తుంది. ఎంతమంది అని మాత్రమే, ముఖాలు / ఎవరు చూడదు.'
            : 'Download the AI file for people counts ($mb MB)? Once; it runs on this phone only. It counts people, never faces or who.',
        yes: () => _peopleAnswerSet('yes'),
        no: () => _peopleAnswerSet('no'),
        stop: () => _peopleAnswerSet('stop'),
      ),
    );
  }

  /// "Someone keeps turning camera N. Stop turning it back?" on the run card, or null.
  Widget? _ptzCard(bool te) {
    final cam = _runner?.ptzAsks.firstOrNull;
    if (cam == null) return null;
    Future<void> answer(String a) async {
      await _runner?.ptzAnswer(cam.no, a);
      if (a == 'stop') _phone = _runner?.phone ?? _phone;
      if (mounted) setState(() {});
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AskodoxEyesAsk(
        key: ValueKey('askodoxEyesPtzAsk-${cam.no}'),
        te: te,
        title: te ? 'Camera తిప్పుతున్నారు' : 'Camera being turned',
        line: te
            ? '${cam.label(true)} ని ఎవరో మళ్ళీ మళ్ళీ తిప్పుతున్నారు. తిరిగి పెట్టడం ఆపనా?'
            : 'Someone keeps turning ${cam.label(false)}. Stop turning it back?',
        yes: () => answer('yes'),
        no: () => answer('no'),
        stop: () => answer('stop'),
      ),
    );
  }

  // ---------------------------------------------------------------------------------------------- build

  /// The small preview on the run card: the plugin camera that is open now (none while both run natively).
  CameraController? get _previewCtrl {
    final c = _dualPhone != null ? _dualPhone!.controller : _phoneCam?.controller;
    return c != null && c.value.isInitialized ? c : null;
  }

  Widget _chip(String key, String label, bool on, VoidCallback tap) =>
      ChoiceChip(key: ValueKey(key), label: Text(label), selected: on, onSelected: (_) => tap());

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final cards = <Widget>[];
    switch (_step) {
      case _Step.dvr:
        final brandName = askodoxCamBrandName(_brand);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesDvr'),
          te: te,
          busy: _busy,
          title: te ? 'DVR' : 'DVR',
          line: _host.isEmpty
              ? (te
                  ? 'DVR (CCTV) ఇంకా దొరకలేదు. ఈ ఫోన్ కెమెరాతోనే చూడనా?'
                  : 'No DVR (CCTV) found yet. Shall this phone\'s own camera watch?')
              : (te ? '$brandName DVR $_host దొరికింది. ఇదేనా?' : 'Found $brandName DVR at $_host. Is this it?'),
          yesLabel: _host.isEmpty ? (te ? 'ఫోన్ కెమెరాతో చూడు' : 'Use the phone camera') : null,
          yes: _host.isEmpty ? _openPhoneCam : () => setState(() => _step = _Step.password),
          no: () {
            final i = _found.indexWhere((f) => f.host == _host);
            if (i >= 0 && i + 1 < _found.length) {
              setState(() {
                _host = _found[i + 1].host;
                _brand = _found[i + 1].brand;
              });
            } else {
              unawaited(_scan());
            }
          },
          chips: [
            if (_host.isNotEmpty)
              _chip('askodoxEyesUsePhone', te ? '+ ఈ ఫోన్ కెమెరా కూడా' : '+ this phone\'s camera too', _usePhone,
                  () => setState(() => _usePhone = !_usePhone)),
            for (final b in askodoxCamBrands)
              _chip('askodoxEyesBrand-$b', askodoxCamBrandName(b), _brand == b, () => setState(() => _brand = b)),
            ActionChip(
                key: const ValueKey('askodoxEyesOnvifOpen'),
                label: Text(te ? 'IP కెమెరాలు (ONVIF)' : 'IP cameras (ONVIF)'),
                onPressed: _busy ? null : _openOnvif),
          ],
        ));
      case _Step.onvif:
        final f = _onvifFound.elementAtOrNull(_onvifAt);
        final fName = f == null ? '' : (f.name.isNotEmpty ? f.name : (f.hardware.isNotEmpty ? f.hardware : f.host));
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesOnvif'),
          te: te,
          busy: _busy,
          title: te ? 'IP కెమెరాలు (ONVIF)' : 'IP cameras (ONVIF)',
          line: f == null
              ? (!_onvifLooked
                  ? (te ? 'Wi-Fi లో IP కెమెరాలు వెతకనా?' : 'Look for IP cameras on the Wi-Fi?')
                  : (te
                      ? 'IP కెమెరా ఏదీ జవాబు ఇవ్వలేదు. చాలా కెమెరాల్లో ONVIF ఆఫ్ లో ఉంటుంది: installer ని ONVIF on చేసి ONVIF user పెట్టమనండి (message కింద ఉంది). మళ్ళీ వెతకనా?'
                      : 'No IP camera answered. Many cameras have ONVIF off: ask the installer to turn ONVIF on and add an ONVIF user (message below). Look again?'))
              : (te
                  ? '"$fName" (${f.host}) దొరికింది. ONVIF యూజర్, పాస్వర్డ్ ఒక్కసారి పెట్టండి. ఇవి ఈ ఫోన్ లోనే ఉంటాయి, ASKODOX కి వెళ్ళవు.'
                  : 'Found "$fName" (${f.host}). Type the ONVIF user and password once. They stay on this phone; they never go to ASKODOX.'),
          yesLabel: f == null ? (te ? 'వెతుకు' : 'Look') : (te ? 'కెమెరాలు చూడు' : 'Look at the cameras'),
          yes: f == null ? () => unawaited(_findOnvif()) : _tryOnvif,
          // "no": not this one -> the next device found; with IP cameras already added, go on with them
          no: () {
            if (_pictures.keys.any(askodoxEyesIsOnvif)) {
              unawaited(_toHelpers());
            } else if (f != null && _onvifAt + 1 < _onvifFound.length) {
              setState(() {
                _onvifAt++;
                _onvifKeepSignIn();
              });
            } else {
              unawaited(_openPhoneCam());
            }
          },
          stop: () => setState(() => _step = _Step.dvr),
          chips: [
            for (final (i, o) in _onvifFound.indexed)
              _chip('askodoxEyesOnvifFound-$i', '${_onvif.any((s) => s.host == o.host) ? '✓ ' : ''}${o.name.isNotEmpty ? o.name : o.host}',
                  i == _onvifAt, () => setState(() {
                _onvifAt = i;
                _onvifKeepSignIn();
              })),
            if (f != null)
              for (final u in const ['admin', 'onvif'])
                _chip('askodoxEyesOnvifUser-$u', u, _onvifUser == u, () => setState(() => _onvifUserCtl.text = u)),
            if (f == null && _onvifLooked)
              ActionChip(
                  key: const ValueKey('askodoxEyesOnvifInstaller'),
                  label: Text(te ? 'installer కి message copy' : 'Copy message for the installer'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _installerNote));
                    if (mounted) setState(() => _note = te ? 'Message copy అయింది. WhatsApp లో installer కి పంపండి.' : 'Message copied. Send it to the installer on WhatsApp.');
                  }),
          ],
          child: f == null
              ? null
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                    key: const ValueKey('askodoxEyesOnvifUserField'),
                    controller: _onvifUserCtl,
                    decoration: InputDecoration(labelText: te ? 'ONVIF యూజర్' : 'ONVIF user'),
                    onChanged: (_) => setState(() {}),
                  ),
                  TextField(
                    key: const ValueKey('askodoxEyesOnvifPass'),
                    controller: _onvifPass,
                    obscureText: true,
                    decoration: InputDecoration(labelText: te ? 'ONVIF పాస్వర్డ్' : 'ONVIF password'),
                  ),
                ]),
        ));
        if (f == null && _onvifLooked) {
          cards.add(Text(_installerNote, style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.phoneCam:
        final ctrl = _phoneCam?.controller;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPhoneCam'),
          te: te,
          busy: _busy,
          title: te ? 'ఫోన్ ని ఎక్కడ పెట్టాలి' : 'Where to place the phone',
          line: askodoxEyesStandLine(_stand, te),
          yesLabel: te ? 'ఇలా సరే' : 'This is right',
          yes: _stand == AskodoxEyesStand.waiting ? null : _phonePlaced,
          no: () async {
            // "no" = look for a DVR instead
            await _phoneOff();
            setState(() => _step = _Step.dvr);
            unawaited(_scan());
          },
          stop: () async {
            await _phoneOff();
            setState(() => _step = _Step.dvr);
          },
          chips: [
            for (final (k, tTe, tEn) in const [
              ('high', 'ఎత్తుగా: తల పైన, గోడ / stand', 'High: above head height, wall or stand'),
              ('path', 'దించే దారి + కాటా కనిపించాలి', 'Unloading path + scale in view'),
              ('charge', 'ఛార్జర్ పెట్టి ఉంచండి', 'Keep it on the charger'),
            ])
              Chip(key: ValueKey('askodoxEyesStandTip-$k'), label: Text(te ? tTe : tEn)),
          ],
          child: ctrl == null || !ctrl.value.isInitialized
              ? null
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(ctrl))),
        ));
        cards.add(Text(
            te
                ? 'లైవ్ గా లెక్కపెడుతుంది. Recording ఈ ఫోన్ లో మాత్రమే (చివరి 2 రోజులు, మార్చవచ్చు), ఫోటోలు ASKODOX కి వెళ్ళవు.'
                : 'It counts live. Recording stays on this phone only (last 2 days, changeable); no photos go to ASKODOX.',
            style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
      case _Step.frontCam:
        final fctrl = _frontCam?.controller;
        final standOk = _stand == AskodoxEyesStand.ok || _stand == AskodoxEyesStand.waiting;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesFrontCam'),
          te: te,
          busy: _busy,
          title: te ? 'ముందు కెమెరా కూడా?' : 'The front camera too?',
          line: standOk ? _frontLine : askodoxEyesStandLine(_stand, te),
          yesLabel: te ? 'అవును, ఇది కూడా' : 'Yes, this too',
          yes: _stand == AskodoxEyesStand.waiting ? null : _frontPlaced,
          no: _frontOff,
          stop: _frontOff,
          chips: [
            Chip(
                key: const ValueKey('askodoxEyesFrontTip-place'),
                label: Text(te ? 'ఉదాహరణ: $_frontPlaceName' : 'For example: $_frontPlaceName')),
            Chip(
                key: const ValueKey('askodoxEyesFrontTip-local'),
                label: Text(te ? 'Recording ఈ ఫోన్ లో మాత్రమే' : 'Recording stays on this phone')),
            if (_noGuess)
              Chip(
                  key: const ValueKey('askodoxEyesFrontTip-noGuess'),
                  label: Text(te ? 'AI చూడదు: boxes మీరే గీయాలి' : 'No AI look: you draw the boxes'))
            else
              Chip(
                  key: const ValueKey('askodoxEyesFrontTip-blur'),
                  label: Text(te ? 'AI guess కి ముందు ముఖాలు blur' : 'Faces blurred before the AI guess')),
            if (widget.plan['private_rooms'] == true)
              Chip(
                  key: const ValueKey('askodoxEyesFrontTip-private'),
                  label: Text(te ? 'Trial / changing room వైపు పెట్టకండి' : 'Never face a trial or changing room')),
          ],
          child: fctrl == null || !fctrl.value.isInitialized
              ? null
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(fctrl))),
        ));
      case _Step.helpers:
        final known = {for (final l in _phone.helpers.values) l.id};
        final fresh = [for (final f in _helpersFound) if (!known.contains(f.id)) f];
        final picked = fresh.where((f) => _helpersPicked.contains(f.id)).length;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesHelpers'),
          te: te,
          busy: _busy,
          title: te ? 'పాత ఫోన్లు కెమెరాలుగా' : 'Old phones as cameras',
          line: fresh.isEmpty
              ? (te
                  ? '${_phone.helpers.isEmpty ? 'కొత్త కెమెరాలు కొనక్కర్లేదు. ' : ''}పాత ఫోన్ లో ASKODOX తెరిచి → కెమెరా కళ్ళు → "ఇది పాత ఫోన్: ఇంకో కెమెరా" నొక్కండి. రెండు ఫోన్లు ఒకే Wi-Fi లో ఉండాలి; Wi-Fi లేకపోతే ఈ ఫోన్ hotspot ఆన్ చేసి పాత ఫోన్లను దానికి కలపండి. తర్వాత మళ్ళీ వెతకనా?'
                  : '${_phone.helpers.isEmpty ? 'No need to buy cameras. ' : ''}On the old phone open ASKODOX → Camera eyes → "This is an old phone: one more camera". Both phones must be on the same Wi-Fi; with no Wi-Fi, turn on this phone\'s hotspot and join the old phones to it. Look again?')
              : (te
                  ? '${fresh.length} పాత ఫోన్లు దొరికాయి. $picked కెమెరాలుగా కలపనా? ప్రతి ఫోన్ లో కూడా "అవును" నొక్కాలి.'
                  : 'Found ${fresh.length} old phones. Add $picked as cameras? Tap "yes" on each of those phones too.'),
          yesLabel: fresh.isEmpty ? (te ? 'మళ్ళీ వెతుకు' : 'Look again') : (te ? 'కలుపు' : 'Add'),
          yes: fresh.isEmpty ? _scanHelpers : (picked == 0 ? null : _pairHelpers),
          // "no" = no old phones (or not now): go on with the cameras there are
          no: _toCams,
          stop: () => setState(() => _step = _Step.dvr),
          chips: [
            for (final f in fresh)
              _chip('askodoxEyesHelperFound-${f.id}',
                  '${f.name.isEmpty ? f.host : f.name}${f.charging == false ? (te ? ' (ఛార్జింగ్ లేదు)' : ' (not charging)') : ''}',
                  _helpersPicked.contains(f.id), () => setState(() {
                if (!_helpersPicked.remove(f.id)) _helpersPicked.add(f.id);
              })),
            for (final e in _phone.helpers.entries)
              Chip(
                  key: ValueKey('askodoxEyesHelperLinked-${e.key}'),
                  label: Text('✓ ${AskodoxEyesCam(no: e.key).label(te)}${e.value.name.isEmpty ? '' : ' (${e.value.name})'}')),
          ],
        ));
        cards.add(Text(
            te
                ? 'పాత ఫోన్లు చిన్న బొమ్మలు shop Wi-Fi లోనే ఈ ఫోన్ కి పంపుతాయి. Bluetooth బొమ్మలకి చాలా నెమ్మది, అందుకే Wi-Fi / hotspot.'
                : 'Old phones send small pictures to this phone over the shop Wi-Fi only. Bluetooth is too slow for pictures, so Wi-Fi / hotspot.',
            style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
      case _Step.password:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPassword'),
          te: te,
          busy: _busy,
          title: te ? 'DVR పాస్వర్డ్' : 'DVR password',
          line: te
              ? 'DVR పాస్వర్డ్ ఈ ఫోన్ లోనే ఉంటుంది, ASKODOX కి వెళ్ళదు. యూజర్: $_user'
              : 'The DVR password stays on this phone; it never goes to ASKODOX. User: $_user',
          yesLabel: te ? 'కెమెరాలు చూడు' : 'Look at the cameras',
          yes: _tryPassword,
          stop: () => setState(() => _step = _Step.dvr),
          chips: [
            for (final u in const ['admin', 'user'])
              _chip('askodoxEyesUser-$u', u, _user == u, () => setState(() => _user = u)),
          ],
          child: TextField(
            key: const ValueKey('askodoxEyesPass'),
            controller: _pass,
            obscureText: true,
            decoration: InputDecoration(labelText: te ? 'పాస్వర్డ్' : 'Password'),
          ),
        ));
      case _Step.cams:
        if (_draft.isNotEmpty) {
          final cam = _draft[_camAt];
          final pic = _pictures[cam.no];
          final hasLine = _places.where((p) => p['key'] == cam.place).firstOrNull?['pieces'] is List &&
              ((_places.firstWhere((p) => p['key'] == cam.place)['pieces'] as List).contains('line'));
          cards.add(AskodoxEyesAsk(
            key: ValueKey('askodoxEyesCam-${cam.no}'),
            te: te,
            busy: _busy,
            title: '${cam.label(te)} (${_camAt + 1}/${_draft.length})',
            line: te
                ? 'ఇది "${_placeName(cam.place)}" అనుకుంటున్నాను.${hasLine ? ' నారింజ గీత దాటితే లెక్క (పచ్చ చుక్క = లోపల). గీత మార్చాలంటే ఫోటో పై రెండు చోట్ల నొక్కండి.' : ''} సరేనా?'
                : 'I think this is "${_placeName(cam.place)}".${hasLine ? ' Crossing the orange line is counted (green dot = inside). Tap two points on the picture to move the line.' : ''} OK?',
            yes: () => _camDone(true),
            no: _nextPlace,
            stop: () => _camDone(false),
            chips: [
              if (hasLine)
                _chip('askodoxEyesInside-${cam.no}', te ? 'లోపల వైపు మార్చు' : 'Swap inside', false, () {
                  final l = cam.line;
                  if (l == null) return;
                  setState(() => _draft[_camAt] = cam.copyWith(
                      line: AskodoxEyesLine(l.x1, l.y1, l.x2, l.y2, inside: l.inside == 'a' ? 'b' : 'a')));
                }),
              if (_ptzOf(cam.no) != null && !_ptzNo.contains(cam.no))
                _chip(
                    'askodoxEyesPtzKeep-${cam.no}',
                    te ? 'ఇది తిరిగే camera: ఈ చోటే ఉంచు' : 'Turning camera: keep this place',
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
                    onLine: hasLine ? (l) => setState(() => _draft[_camAt] = cam.copyWith(line: l)) : null,
                  ),
          ));
          cards.add(Text(
              te
                  ? 'ఫోటో ఈ ఫోన్ లోనే ఉంటుంది. గుర్తించడానికి ఒక్క ఫోటో AI కి వెళ్తుంది, ముఖాలు ఈ ఫోన్ లోనే మసకబారుస్తాను.'
                  : 'The picture stays on this phone. One picture goes to the AI to guess, with faces blurred on this phone first.',
              style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.spots:
        final cam = _spotCam;
        if (cam != null) {
          final spots = cam.allSpots;
          final sel = _selSpot;
          final noRef = spots.where((s) => s.dwell && s.ref == null).length;
          final pic = _pictures[cam.no];
          String name(AskodoxEyesSpot s) =>
              s.tableName.isNotEmpty ? s.tableName : _placeName(s.place == 'unload' ? 'unload' : s.place);
          cards.add(AskodoxEyesAsk(
            key: ValueKey('askodoxEyesSpots-${cam.no}'),
            te: te,
            busy: _busy,
            title: te
                ? '${cam.label(te)}: చోట్లు (${_spotAt + 1}/${_spotCams.length})'
                : '${cam.label(te)}: spots (${_spotAt + 1}/${_spotCams.length})',
            line: _drawDigits
                ? (te
                    ? 'ఇప్పుడు కాటా అంకెల మీద రెండు మూలలు నొక్కండి (పచ్చ డబ్బా).'
                    : 'Now tap two corners around the scale digits (green box).')
                : spots.isEmpty
                    ? (te
                        ? 'ఈ కెమెరాలో ఏ చోటు చూడాలి? కింద ఎంచుకోండి, ఫోటో పై రెండు మూలలు నొక్కి డబ్బా పెట్టండి. ఏదీ వద్దంటే ఆపు.'
                        : 'Which spot should this camera watch? Pick below, then tap two corners on the picture. None: stop.')
                    : noRef > 0
                        ? (te
                            ? 'ఇప్పుడు ఈ $noRef చోట్లు ఖాళీగా ఉన్నాయా? అవును అంటే ఖాళీ ఫోటో గుర్తు పెట్టుకుంటాను (ఫోటో ఈ ఫోన్ లోనే).'
                            : 'Are these $noRef spots empty right now? Yes: I remember the empty picture (it stays on this phone).')
                        : (te ? 'ఈ చోట్లు సరేనా?' : 'Are these spots right?'),
            yes: spots.isEmpty ? _nextSpotCam : (noRef > 0 ? _spotsEmpty : _nextSpotCam),
            yesLabel: spots.isNotEmpty && noRef > 0 ? (te ? 'అవును, ఖాళీ' : 'Yes, empty') : null,
            no: spots.isEmpty ? null : _nextSpotCam,
            stop: () async {
              var c = cam;
              for (final sp in spots) {
                c = c.withoutSpot(sp.id);
              }
              await _saveCam(c);
              _nextSpotCam();
            },
            chips: [
              for (final p in _spotPlaces)
                if (askodoxEyesManyPlaces.contains('${p['key']}') || !spots.any((s) => s.place == p['key']))
                  _chip('askodoxEyesAddSpot-${cam.no}-${p['key']}', '+ ${te ? p['te'] : p['en']}', false,
                      () => _addSpot('${p['key']}')),
              for (final (i, sp) in spots.indexed)
                _chip('askodoxEyesSpot-${cam.no}-${sp.id}', '${i + 1}. ${name(sp)}', sp.id == sel?.id,
                    () => setState(() => _spotSel = sp.id)),
              if (sel != null && sel.place == 'table' && _planList('tables').length > 1)
                _chip('askodoxEyesSpotTable-${cam.no}', te ? 'వేరే టేబుల్' : 'Other table', false, () async {
                  final tables = _planList('tables');
                  final i = tables.indexWhere((t) => '${t['id']}' == sel.tableId);
                  final t = tables[(i + 1) % tables.length];
                  await _saveCam(cam.withSpot(sel.copyWith(tableId: '${t['id']}', tableName: '${t['name'] ?? ''}')));
                }),
              if (sel != null && sel.sales && _planList('products_kg').length > 1)
                _chip('askodoxEyesSpotItem-${cam.no}',
                    sel.productName.isEmpty ? (te ? 'సరుకు' : 'Item') : sel.productName, false, () async {
                  final items = _planList('products_kg');
                  final i = items.indexWhere((t) => '${t['id']}' == sel.productId);
                  final t = items[(i + 1) % items.length];
                  await _saveCam(
                      cam.withSpot(sel.copyWith(productId: '${t['id']}', productName: '${t['name'] ?? ''}')));
                }),
              if (sel != null)
                _chip('askodoxEyesSpotDrop-${cam.no}', te ? '${name(sel)} తీసేయి' : 'Remove ${name(sel)}', false,
                    () async {
                  _spotSel = null;
                  await _saveCam(cam.withoutSpot(sel.id));
                }),
              if (_phone.cams.any((c) => c.allSpots.any((s) => s.place == 'table' && s.tableId.isNotEmpty)))
                _chip(
                    'askodoxEyesTablesOn',
                    te ? 'టేబుల్ నిండింది / ఖాళీ నేనే మార్చాలా' : 'Mark tables taken / free myself',
                    _phone.tablesOn,
                    () async => _savePhone(_phone.copyWith(tablesOn: !_phone.tablesOn))),
              if (_phone.cams.any((c) => c.allSpots.any((s) => s.place == 'staff')) &&
                  _phone.cams.any((c) => c.allSpots.any((s) => s.place == 'counter')))
                _chip('askodoxEyesNudgeOn', te ? 'counter దగ్గర వేచి ఉంటే చెప్పాలా' : 'Tell me when people wait',
                    _phone.nudgeOn, () async => _savePhone(_phone.copyWith(nudgeOn: !_phone.nudgeOn))),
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
          cards.add(Text(
              te
                  ? 'నారింజ డబ్బా = ఇంకా ఖాళీ ఫోటో లేదు. ముఖాలు, మనుషుల పేర్లు ఏమీ గుర్తుపెట్టుకోను: ఎంతసేపు నిండింది అనే అంకెలు మాత్రమే.'
                  : 'Orange box = no empty picture yet. No faces or names are kept: only how long a spot was taken.',
              style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.scale:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesScale'),
          te: te,
          title: te ? 'కాటా' : 'Scale',
          line: _scaleRead != null
              ? (te
                  ? 'కాటా పై $_scaleRead kg చదివాను. point తర్వాత $_decimals అంకెలు. సరేనా?'
                  : 'I read $_scaleRead kg on the scale: $_decimals digits after the point. OK?')
              : (te
                  ? 'కాటా పై point తర్వాత $_decimals అంకెలు ఉంటాయా?'
                  : 'Does the scale show $_decimals digits after the point?'),
          yes: () async {
            await _savePhone(_phone.copyWith(cams: [
              for (final c in _phone.cams)
                c.copyWith(
                  decimals: c.display == null ? null : _decimals,
                  spots: [for (final s in c.spots) s.scale ? s.copyWith(decimals: _decimals) : s],
                )
            ]));
            setState(() => _step = _Step.perTrip);
          },
          no: () => setState(() => _decimals = (_decimals + 1) % 4),
          stop: () async {
            await _savePhone(_phone.copyWith(cams: [
              for (final c in _phone.cams)
                c.copyWith(clearDisplay: true, spots: [
                  for (final s in c.spots)
                    if (!s.scale) s
                ])
            ]));
            setState(() => _step = _Step.perTrip);
          },
          chips: [
            for (final d in const [0, 1, 2, 3])
              _chip('askodoxEyesDecimals-$d', '$d', _decimals == d, () => setState(() => _decimals = d)),
          ],
        ));
      case _Step.perTrip:
        final item = askodoxEyesItem(_phone.item);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPerTrip'),
          te: te,
          title: te ? 'ఒక trip లో ఎన్ని?' : 'How many in one trip?',
          line: te
              ? 'బండి నుండి ఒక్కసారి సుమారు ${_phone.perTrip} ${item.te} దించుతారు. సరేనా? (మీ "కాదు" జవాబులతో నేర్చుకుంటాను)'
              : 'About ${_phone.perTrip} ${item.en} are carried in one trip from the van. OK? (I learn from your "no" answers)',
          yes: () => setState(() => _step = _Step.night),
          no: () {
            const steps = [5, 8, 10, 12, 15, 20];
            final i = steps.indexOf(_phone.perTrip);
            unawaited(_savePhone(_phone.copyWith(perTrip: steps[(i + 1) % steps.length])));
            setState(() {});
          },
          chips: [
            for (final it in askodoxEyesItems)
              _chip('askodoxEyesItem-${it.key}', te ? it.te : it.en, _phone.item == it.key, () {
                unawaited(_savePhone(_phone.copyWith(item: it.key)));
                setState(() {});
              }),
            for (final n in const [5, 8, 10, 12, 15, 20])
              _chip('askodoxEyesPer-$n', '$n', _phone.perTrip == n, () {
                unawaited(_savePhone(_phone.copyWith(perTrip: n)));
                setState(() {});
              }),
          ],
        ));
      case _Step.night:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesNight'),
          te: te,
          title: te ? 'రాత్రి కాపలా' : 'Night guard',
          line: (te
                  ? 'రాత్రి $_nightFrom నుండి $_nightTo వరకు కదలిక వస్తే మీ ఫోన్ లో గట్టిగా alert పెట్టనా? మొదటి రాత్రి practice: ఏమి మోగదు, ఉదయం ఏమి మోగేదో చూపిస్తాను.'
                  : 'From $_nightFrom to $_nightTo, ring a loud alert on your phone on movement? The first night is practice: nothing rings, in the morning I show what would have.') +
              (_phone.cams.every((c) => askodoxEyesIsOwnPhone(c.no))
                  ? (te
                      ? ' ఫోన్ కెమెరా చీకటిలో చూడలేదు: రాత్రి ఒక చిన్న లైట్ ఆన్ లో ఉంచండి.'
                      : ' A phone camera cannot see in the dark: leave one small light on at night.')
                  : ''),
          yes: () async {
            _nightOn = true;
            await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.copyWith(night: c.on)]));
            await _pair();
          },
          no: () async {
            _nightOn = false;
            await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.copyWith(night: false)]));
            await _pair();
          },
        ));
      case _Step.pair:
        final live = _qrUntil != null && DateTime.now().isBefore(_qrUntil!);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPair'),
          te: te,
          title: te ? 'ఓనర్ ఫోన్ తో జత' : 'Pair with the owner phone',
          line: live
              ? (te
                  ? 'ఓనర్ ఫోన్ లో ASKODOX → కెమెరా కళ్ళు → "QR scan" తో ఈ QR scan చేయండి. 2 నిమిషాలు మాత్రమే కనిపిస్తుంది.'
                  : 'On the owner phone open ASKODOX → Camera eyes → "Scan QR" and scan this. It shows for 2 minutes only.')
              : (te ? 'QR సమయం అయిపోయింది.' : 'The QR has timed out.'),
          yesLabel: te ? 'ప్రారంభించు' : 'Start',
          yes: () => setState(() => _step = _Step.run),
          no: live ? null : () => setState(() => _qrUntil = DateTime.now().add(const Duration(minutes: 2))),
          child: live
              ? Center(
                  child: QrImageView(
                      key: const ValueKey('askodoxEyesQr'),
                      data: askodoxEyesQr(widget.businessId, _kid, _key),
                      size: 220,
                      backgroundColor: AskodoxLook.cardA))
              : null,
        ));
      case _Step.run:
        final runner = _runner;
        final lines = runner?.todayLines(te) ?? const <String>[];
        final noRef = [
          for (final c in _phone.cams)
            if (c.on)
              for (final sp in c.allSpots)
                if (sp.dwell && sp.ref == null && sp.id != 'z') sp
        ].length;
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesRun'),
          te: te,
          title: runner == null ? (te ? 'కెమెరా కళ్ళు సిద్ధం' : 'Camera eyes ready') : (te ? 'చూస్తున్నాను' : 'Watching'),
          line: runner == null
              ? (_dual.keep && _ownPhoneOn
                  ? (te
                      ? 'ఈ ఫోన్ ని ఛార్జింగ్ లో, షాప్ Wi-Fi లో ఉంచండి. Screen ఆఫ్ అయినా, ఫోన్ lock అయినా చూస్తూనే ఉంటాను. మొదలుపెట్టనా?'
                      : 'Keep this phone charging on the shop Wi-Fi. I keep watching even with the screen off or the phone locked. Start?')
                  : (te
                      ? 'ఈ ఫోన్ ని ఛార్జింగ్ లో, షాప్ Wi-Fi లో ఉంచండి. Screen ఆన్ లో ఉంటుంది (కాంతి తగ్గిస్తాను). మొదలుపెట్టనా?'
                      : 'Keep this phone charging on the shop Wi-Fi. The screen stays on (dimmed). Start?'))
              : (runner.practiceNight
                  ? (te ? 'ఈ రాత్రి practice రాత్రి.' : 'Tonight is the practice night.')
                  : (te ? 'రాత్రి కాపలా సిద్ధం.' : 'Night guard is on.')),
          yesLabel: runner == null ? (te ? 'మొదలుపెట్టు' : 'Start') : null,
          yes: runner == null ? _start : null,
          no: runner == null
              ? () => setState(() {
                    _step = _Step.dvr;
                  })
              : null,
          stop: runner == null ? null : _stop,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (runner != null && _local.preview && _previewCtrl != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                    height: 120,
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: CameraPreview(_previewCtrl!))),
              )
            else if (runner != null && _local.preview && _still != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                    height: 120,
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(_still!, key: const ValueKey('askodoxEyesStill'), gaplessPlayback: true))),
              ),
            if (_dualPhone != null) Text(_dualPhone!.line(te), key: const ValueKey('askodoxEyesDualLine')),
            if (_dualPhone != null && _dualPhone!.lightLine(te).isNotEmpty)
              Text(_dualPhone!.lightLine(te), key: const ValueKey('askodoxEyesLightLine')),
            // the person picks which of this phone's cameras watch (newer apps; ASKODOX still picks how)
            if (_usePhone && _dual.hasFront && _dual.single) ...[
              Text(te ? 'కెమెరా:' : 'Camera:'),
              Wrap(spacing: 6, children: [
                for (final side in const ['back', 'front', 'both'])
                  _chip(
                      side == 'back'
                          ? 'askodoxEyesSide-back'
                          : (side == 'front' ? 'askodoxEyesSide-front' : 'askodoxEyesSide-both'),
                      switch (side) {
                        'back' => te ? 'వెనుక' : 'Back',
                        'front' => te ? 'ముందు' : 'Front',
                        _ => te ? 'రెండూ' : 'Both',
                      },
                      askodoxEyesSideOf(
                              back: _phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam),
                              front: _phone.cams.any((c) => c.on && c.no == askodoxEyesFrontCam)) ==
                          side,
                      () => unawaited(_chooseSide(side))),
              ]),
            ],
            if (runner == null &&
                _usePhone &&
                !_useFront &&
                _dual.hasFront &&
                !_dual.single &&
                _phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ActionChip(
                  key: const ValueKey('askodoxEyesFrontMore'),
                  avatar: const Icon(Icons.camera_front_rounded, size: 18),
                  label: Text(te ? 'ముందు కెమెరా కూడా కలపనా?' : 'Add the front camera too?'),
                  onPressed: () => unawaited(_openFrontCam(fromRun: true)),
                ),
              ),
            if (runner != null && _ownPhoneOn && (_previewCtrl != null || _dualPhone != null))
              Wrap(spacing: 6, children: [
                _chip('askodoxEyesPreview-on', te ? 'ఫోటో చూపించు' : 'Show picture', _local.preview,
                    () => unawaited(_setLocal(_local.copyWith(preview: true)))),
                _chip('askodoxEyesPreview-off', te ? 'దాచు' : 'Hide', !_local.preview,
                    () => unawaited(_setLocal(_local.copyWith(preview: false)))),
              ]),
            if (_phone.cams.any((c) => c.on && c.no == askodoxEyesPhoneCam) && _dual.flashFor(_backShape?.id))
              Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(te ? 'రాత్రి లైట్:' : 'Night light:'),
                _chip('askodoxEyesLight-auto', te ? 'చీకటైతే వెలిగించు' : 'Auto', _local.light == 'auto',
                    () => unawaited(_setLocal(_local.copyWith(light: 'auto')))),
                _chip('askodoxEyesLight-off', te ? 'ఆఫ్' : 'Off', _local.light == 'off',
                    () => unawaited(_setLocal(_local.copyWith(light: 'off')))),
              ]),
            if (runner == null && _usePhone && !(_dual.keep && _ownPhoneOn))
              Text(
                  te
                      ? 'ఫోన్ కెమెరా screen ఆన్ లో ఉన్నంతసేపే చూస్తుంది. ASKODOX ని మూయకండి.'
                      : 'The phone camera watches only while the screen is on. Keep ASKODOX open.',
                  style: const TextStyle(color: AskodoxLook.muted)),
            if (_dual.keep && _ownPhoneOn)
              Text(
                  runner != null && _keep.on
                      ? (te
                          ? 'Screen ఆఫ్ అయినా, ఫోన్ lock అయినా చూస్తూనే ఉన్నాను. ఈ page తెరిచే ఉంచండి; recent apps నుండి ASKODOX ని తీసేయకండి.'
                          : 'Watching even with the screen off or the phone locked. Keep this page open; do not clear ASKODOX from recent apps.')
                      : (runner != null
                          ? (te
                              ? 'ఈ ఫోన్ screen ఆఫ్ లో చూడనివ్వలేదు: screen ఆన్ లో ఉంచుతాను. ఈ page తెరిచే ఉంచండి.'
                              : 'This phone did not allow watching with the screen off: I keep the screen on. Keep this page open.')
                          : (te
                              ? 'ఈ page తెరిచే ఉంచండి, screen ఆఫ్ అయినా పర్వాలేదు. Recent apps నుండి ASKODOX ని తీసేయకండి.'
                              : 'Keep this page open; the screen may go off. Do not clear ASKODOX from recent apps.')),
                  key: const ValueKey('askodoxEyesKeepLine'),
                  style: const TextStyle(color: AskodoxLook.muted)),
            if (_dual.keep && _ownPhoneOn && _batteryAsk.show(unrestricted: _batteryFree, now: DateTime.now()))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: AskodoxEyesAsk(
                  key: const ValueKey('askodoxEyesBatteryAsk'),
                  te: te,
                  title: te ? 'బ్యాటరీ పరిమితి' : 'Battery limit',
                  line: te
                      ? 'Screen ఆఫ్ అయినప్పుడు Android ASKODOX ని ఆపకుండా, బ్యాటరీ పరిమితి తీసేయనా?'
                      : 'Remove Android\'s battery limit so it does not stop ASKODOX when the screen is off?',
                  yes: () => _batteryAnswer('yes'),
                  no: () => _batteryAnswer('no'),
                  stop: () => _batteryAnswer('stop'),
                ),
              ),
            for (final l in lines) Text('• $l', key: ValueKey('askodoxEyesToday-$l')),
            if (noRef > 0)
              Text(
                  te
                      ? '$noRef చోట్లకి ఖాళీ ఫోటో లేదు: అవి ఇంకా ఏమీ లెక్కపెట్టవు. Setup లో "అవును, ఖాళీ" నొక్కండి.'
                      : '$noRef spots have no empty picture yet: they count nothing. Press "Yes, empty" in setup.',
                  key: const ValueKey('askodoxEyesNoRef'),
                  style: const TextStyle(color: AskodoxLook.warnStrong)),
            for (final l in _helperLines(te)) Text(l, key: ValueKey('askodoxEyesHelperLine-$l')),
            if (_tooManyCard(te) case final w?) w,
            if (_ptzCard(te) case final w?) w,
            if (_peopleCard(te) case final w?) w,
            for (final (i, l) in _loadLines(te).indexed)
              Text(l, key: ValueKey('askodoxEyesLoad-$i'), style: const TextStyle(color: AskodoxLook.warnStrong)),
            if (_recordCams.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(te ? 'Recording (ఈ ఫోన్ లో మాత్రమే):' : 'Recording (on this phone only):'),
              Wrap(spacing: 6, children: [
                for (final d in const [0, 1, 2, 3, 7])
                  _chip('askodoxEyesRecDays-$d', d == 0 ? (te ? 'ఆఫ్' : 'Off') : (te ? '$d రోజులు' : '$d days'),
                      _phone.recordDays == d, () async {
                    _phone = _phone.copyWith(recordDays: d);
                    await _savePhone(_phone);
                    if (d == 0) await AskodoxEyesRecorder.clear();
                    if (_runSources != null) await _startRecorder(_runSources!);
                    if (mounted) setState(() {});
                  }),
              ]),
              if (_phone.recordDays > 0)
                TextButton.icon(
                  key: const ValueKey('askodoxEyesRecordings'),
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  label: Text(te ? 'Recording చూడు' : 'Watch the recording'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AskodoxEyesRecordingsScreen(
                          names: {for (final c in _phone.cams) c.no: c.label(te)}))),
                ),
            ],
            if (_runNote.isNotEmpty) Text(_runNote, style: const TextStyle(color: AskodoxLook.muted)),
          ]),
        ));
    }
    if (_note.isNotEmpty) {
      cards.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(_note, key: const ValueKey('askodoxEyesNote'))));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
  }
}
