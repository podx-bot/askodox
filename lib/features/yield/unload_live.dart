import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/askodox_release_phase.dart' show askodoxRouteShownNow;
import '../../core/net/outbound_clicks.dart' show askodoxOpenOutside;
import '../camera_ai/ai_frames.dart' show AskodoxAiYuv, askodoxAiYuvSquare;
import '../camera_ai/ai_vision.dart' show AskodoxAiKind, AskodoxAiVision;
import '../camera_eyes/eyes_logic.dart' show askodoxEyesGridH, askodoxEyesGridW;
import '../camera_eyes/eyes_camera_phone.dart' show askodoxEyesLiveCamsFor;
import '../camera_eyes/eyes_dual.dart' show askodoxEyesHeat, askodoxEyesLowBattery;
import '../camera_eyes/eyes_session.dart' show AskodoxEyesSession, askodoxCameraClaim, askodoxCameraDone;
import '../camera_eyes/eyes_source.dart' show askodoxEyesFrameColorJpeg, askodoxEyesYToGrey;
import '../camera_eyes/eyes_vision.dart' show askodoxEyesBlurForGuess;
import '../camera_eyes/screen_rest.dart';
import '../camera_live/live_look.dart';
import '../camera_live/live_panel.dart';
import '../camera_live/live_pictures.dart' show askodoxLiveClockProvider, askodoxLiveSensesProvider;
import 'clip_story.dart';
import 'clip_watch.dart';
import '../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import '../../shared/widgets/chat_pins.dart' show askodoxShellTabRoutes;
import '../../shared/widgets/rich_reply.dart' show askodoxPlainReply;
import '../guide/eye_bar.dart' show AskodoxEyeBarAway;
import '../../shared/widgets/askodox_page_chat_bar.dart' show AskodoxPageChatBar;
import '../guide/guide_help.dart' show askodoxGuideHelpProvider;
import '../guide/page_brain.dart' show AskodoxPageAsk, askodoxPageBrainProvider;
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../home/presentation/askodox_primary_home_screen.dart' show askodoxAppActionRoute;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../phone_os/phone_os.dart' show askodoxPhoneOsChannel;
import '../pos/data/pos_payment_alerts.dart' show AskodoxPaymentAlertsBridge, askodoxPaymentAlertsBridgeProvider;
import '../pos/data/pos_repository.dart' show AskodoxPosException, askodoxPosRepositoryProvider;
import '../../services/push_registration.dart' show askodoxPushBackendProvider;
import 'yield_math.dart';
import 'yield_store.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/how_many.dart';

/// Owner 2026-12-16: "the old phone is an extra; I keep my OWN phone live while I unload the birds, and the recording is
/// saved on my phone". The phone's back camera records (with sound) while each trip's count and weight go in on the
/// page's own number pad; every part of the video is saved to the phone's gallery (Movies/ASKODOX), nothing is sent to
/// ASKODOX. At the end the trips become today's lot: only the rate is asked.
/// Owner 2026-12-20: while it records, the phone also WATCHES the same frames (clip_watch.dart): movement, people (the
/// on-phone AI, when its file is here) and trips across the walking path. A small text record per gallery clip is kept
/// on the phone and shown here and on the camera page; the video still never leaves the phone.
/// Owner 2026-12-20 (his meat-shop counter video landed on the weight pad): opened from camera eyes the page is for ANY
/// video ([AskodoxUnloadLiveScreen.look]): no trip / weight pad; while it records ASKODOX says what it reads (movement,
/// people, trips across a path); at the stop it shows and speaks a summary and asks what the video is (అవును /
/// సరిచెయ్యి / కాదు). Only 'unload' opens the pad. A rush (5+ people for 20 s) sends one loud ASKODOX alarm to the
/// owner's phone (never WhatsApp).
/// Owner 2026-12-25 (his chicken stall was called "work going on"): at the stop some stills of the video, faces blurred on
/// this phone, go once to the AI after his one yes; it says the place, what happened and when (small squares), and asks
/// what a camera should watch there (clip_story.dart).
/// Owner 2026-12-27: opened with `look=1` the picture is LIVE at once, without recording (camera_live/, docs/designs/live-camera).
/// Owner 2026-12-28 ("I understood nothing ... tell me first what you see, mark it in red, I say yes or no; then ask me what to
/// read; then do it and show me"): ONE SCREEN (one_screen.md): what it sees, numbered -> right? -> what shall I watch? -> it
/// watches, live. A video is a small button beside it and changes none of that. The trip pad is as it was.
class AskodoxUnloadTrip {
  const AskodoxUnloadTrip(this.count, this.grams);
  final int count, grams;
}

({int trips, int count, int grams}) askodoxUnloadTotal(List<AskodoxUnloadTrip> trips) => (
      trips: trips.length,
      count: trips.fold(0, (s, t) => s + t.count),
      grams: trips.fold(0, (s, t) => s + t.grams),
    );

/// One key on the pad for a count (no dot) or a weight.
String askodoxUnloadKey(String now, String key, {required bool weight}) {
  if (key == 'C') return '';
  if (key == 'del') return now.isEmpty ? '' : now.substring(0, now.length - 1);
  if (key == '.') return !weight || now.contains('.') ? now : '${now.isEmpty ? '0' : now}.';
  final next = now == '0' ? key : '$now$key';
  if (next.contains('.')) return next.split('.').last.length > 3 ? now : next;
  return next.length > 4 ? now : next;
}

/// A new file at least this often: a call, a flat battery or a closed app loses only the last part.
const askodoxUnloadPart = Duration(minutes: 5);

const _device = MethodChannel('com.askodox.app/device');

/// Puts a recorded part in the phone's gallery; false = it could not (an older phone). Replaced in tests.
final askodoxUnloadSaverProvider = Provider<Future<bool> Function(String path, String name)>((ref) => (path, name) async {
      try {
        return await _device.invokeMethod<bool>('saveImageToGallery', {'path': path, 'mime': 'video/mp4', 'name': name}) ?? false;
      } catch (_) {
        return false;
      }
    });

/// Faces blurred on this phone; null = not safe, that picture is not sent. Replaced in tests.
final askodoxClipSafeProvider =
    Provider<Future<List<int>?> Function(List<int> jpeg)>((ref) => (jpeg) => askodoxEyesBlurForGuess(jpeg, maxW: 720));

/// Where the AI's look at the recorded video stands.
enum _Look { none, busy, done, off, failed }

class AskodoxUnloadLiveScreen extends ConsumerStatefulWidget {
  const AskodoxUnloadLiveScreen({super.key, required this.businessId, this.item = '', this.look = false, this.say = ''});
  final String businessId;

  /// Said on the page before: the first thing the camera is told, once it has told what it sees.
  final String say;

  /// Any video (from camera eyes): the weight pad shows only after the person says it is unloading.
  final bool look;

  /// A clip record to show as just recorded (tests: no camera there).
  @visibleForTesting
  static AskodoxClipRecord? debugRecord;

  /// Stills of [debugRecord] (tests).
  @visibleForTesting
  static List<(int, List<int>)>? debugStills;

  /// The thing being unloaded (a yield item); '' = asked at the end.
  final String item;

  @override
  ConsumerState<AskodoxUnloadLiveScreen> createState() => _AskodoxUnloadLiveScreenState();
}

class _AskodoxUnloadLiveScreenState extends ConsumerState<AskodoxUnloadLiveScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  bool _noCamera = false;
  bool _recording = false;
  bool _changing = false;
  final _took = Stopwatch();
  Timer? _tick, _part;
  int _saved = 0, _notSaved = 0;

  final List<AskodoxUnloadTrip> _trips = [];
  String _count = '', _kg = '', _rate = '';
  bool _weighing = false; // the pad writes the weight (else the count)
  bool _ending = false;
  late String _item = widget.item;

  // the phone's own look at what it records (owner 2026-12-20)
  AskodoxClipWatch? _watch;
  DateTime? _clipStart;
  DateTime _lastLook = DateTime(2000), _lastAi = DateTime(2000);
  int _rotate = 90;
  bool _aiBusy = false;
  AskodoxClipRecord? _record;
  bool _tripAskDone = false;
  int? _addEdit; // సరిచెయ్యి: how many seen trips to add, changed with - / +
  late bool _unloadOn = !widget.look; // the trip / weight pad
  bool _kindDone = false, _kindEdit = false;
  bool _rushSent = false;
  String _rushLine = '';
  bool _aiGetting = false;

  // the AI's look at the stills of the recorded video (owner 2026-12-25)
  AskodoxClipStills? _stills;
  int _partsBefore = 0; // seconds of this video in the parts saved already
  bool _stillBusy = false;
  _Look _look = _Look.none;
  List<(int, List<int>)> _lookStills = const [];
  String _lookNote = '';

  // the live look (owner 2026-12-27): only for any video, never beside the trip pad
  AskodoxLiveLook? _live;
  late final AskodoxPaymentAlertsBridge _payments;
  AskodoxLiveMomentStore _moments = const AskodoxLiveMomentStore();
  BuildContext? _over; // something of this page lies on it (a typed order, a big picture)
  StreamSubscription<Object?>? _turns, _leans;
  Timer? _guard;
  bool _away = false, _front = true, _appFront = true, _opening = false, _streamBusy = false;
  DateTime? _reopenedAt;
  bool _noMic = false, _noAi = false, _voice = true;

  /// Words for the camera from the page before, or a work of the video's story: given to it once pictures may go.
  late String _wish = widget.say.trim();
  String _rest = ''; // '' | idle | hot | stopped
  bool _hot = false; // very hot while recording: written, the video goes on

  /// Camera eyes holds this phone's camera: his answer to "pause it?" stands for this opening (null = not asked).
  bool? _mayTake;
  bool _claiming = false;

  /// The last video, or its last part, was not saved ('' | whole | part): written until the next one starts.
  String _lostVideo = '';
  int _parts = 0; // of this video, saved so far
  bool _dead = false; // the trip pad's camera broke behind another app: opened again when he is back

  /// Why there is no camera (only when [_noCamera]): '' = not allowed | busy (camera eyes keeps it) | failed.
  String _shut = '';
  int _streamFails = 0;
  int _checks = 0;
  DateTime _frameAt = DateTime(2000), _liveAt = DateTime(2000), _touched = DateTime(2000);
  DateTime Function() _now = DateTime.now;

  /// Read once: the last part is saved also while the page is closing.
  late final Future<bool> Function(String path, String name) _save;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    _save = ref.read(askodoxUnloadSaverProvider);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
    unawaited(_getAi());
    final debug = AskodoxUnloadLiveScreen.debugRecord;
    if (debug != null) _record = debug;
    if (widget.look) {
      AskodoxEyeBarAway.away(this, '/pos/:id/unload-live'); // one talk button on this page, not two
      _startLive();
    }
    if (debug != null && widget.look) _lookStills = AskodoxUnloadLiveScreen.debugStills ?? const [];
  }

  // ------------------------------------------------------------------------------------------ the live look (2026-12-27)

  void _startLive() {
    _now = ref.read(askodoxLiveClockProvider);
    _touched = _now();
    final senses = ref.read(askodoxLiveSensesProvider), repo = ref.read(askodoxPosRepositoryProvider), id = widget.businessId;
    final store = _moments = ref.read(askodoxLiveMomentStoreProvider);
    final live = _live = AskodoxLiveLook(
      senses: senses,
      server: AskodoxLiveServer(
        look: (picture, marks) => repo.eyesLiveLook(id, picture, marks: marks),
        order: (body) => repo.eyesLiveOrder(id, body),
        watch: (body) => repo.eyesLiveWatch(id, body),
        read: (picture, name) => repo.eyesLiveRead(id, picture, name),
        chat: _oneBrain,
      ),
      say: _speak,
      hush: askodoxHushGuide,
      te: () => mounted && _te,
      keep: (m, picture) => store.add(id, m, picture),
      unkeep: (at, te) => store.remove(id, at, te: te),
      onKnown: (known) => unawaited(_keepFor(askodoxLiveKnownPrefs, known)),
      onOrder: (order) => unawaited(_keepFor(askodoxLiveOrdersPrefs, order)),
      clock: _now,
      onSeen: (things) => _countPeople(things.where((t) => t.label == 'person' && t.score >= 0.4).length),
    );
    live.addListener(_liveChanged);
    _payments = ref.read(askodoxPaymentAlertsBridgeProvider)..alsoOnEvent(live.moneyCame, on: true);
    try {
      _turns = senses.turns().listen(live.turn, onError: (_) {});
      _leans = senses.gravity().listen(live.lean, onError: (_) {});
    } catch (_) {}
    _guard = Timer.periodic(const Duration(seconds: 1), (_) => _check());
    unawaited(_loadLive(live, store));
  }

  /// What the camera does not know (his sales, dues, the market, a reminder): ASKODOX's one brain answers right here, its page or link
  /// behind one button. Null = it did not answer.
  Future<AskodoxLiveTold?> _oneBrain(String words, List<(String, String)> before) async {
    final said = await ref.read(askodoxPageBrainProvider)(AskodoxPageAsk(
        words: words, lang: _te ? 'te' : 'en', title: askodoxWords(_te, 'లైవ్ కెమెరా', 'Live camera'), shop: widget.businessId, //
        history: [for (final (he, you) in before) ...[('user', he), ('assistant', you)]]));
    if (said == null || !mounted) return null;
    final link = RegExp(r'\[([^\]]*)\]\((https?://[^)\s]+)\)');
    final uri = Uri.tryParse(link.firstMatch(said.reply)?.group(2) ?? '');
    final action = said.action;
    return AskodoxLiveTold(
      said.toChat ? '' : askodoxPlainReply(said.reply.replaceAllMapped(link, (m) => m.group(1)!)).trim(),
      open: action != null && askodoxRouteShownNow(action.route)
          ? () => _toPage(askodoxAppActionRoute(action.route, words))
          : uri != null && uri.hasScheme
              ? () => unawaited(askodoxOpenOutside(null, uri, source: 'live_camera'))
              : null,
      chips: said.chips,
    );
  }

  /// On top of the camera: Back comes back to it.
  void _toPage(String route) {
    if (!mounted) return;
    askodoxShellTabRoutes.contains(route.split('?').first) ? context.go(route) : unawaited(context.push<Object?>(route));
  }

  Future<void> _loadLive(AskodoxLiveLook live, AskodoxLiveMomentStore store) async {
    var consent = '';
    final id = widget.businessId;
    try {
      final prefs = await SharedPreferences.getInstance();
      consent = prefs.getString(askodoxLiveAiPrefs) ?? (prefs.getString(askodoxLiveOldAiPrefs) == 'no' ? 'no' : ''); // an older yes was for less
      _voice = prefs.getString(askodoxLiveVoicePrefs) != 'off';
      Object? mine(String key) {
        final all = jsonDecode(prefs.getString(key) ?? '{}');
        return all is Map ? all[id] : null;
      }

      final known = mine(askodoxLiveKnownPrefs), last = mine(askodoxLiveOrdersPrefs);
      if (known is Map) live.marks.known.addAll({for (final e in known.entries) '${e.key}': '${e.value}'});
      if (last is Map) live.lastOrder = Map<String, Object?>.from(last);
    } catch (_) {}
    live.moments = await store.load(id, _now());
    unawaited(store.tidy(_now()));
    if (!mounted) return;
    live.allow(consent);
    _sayFirst();
  }

  void _sayFirst() {
    final live = _live, words = _wish;
    if (live == null || !live.allowed || words.isEmpty) return;
    _wish = '';
    unawaited(live.hear(words));
  }

  /// {shop: [value]} under [key].
  Future<void> _keepFor(String key, Object? value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = jsonDecode(prefs.getString(key) ?? '{}');
      await prefs.setString(key, jsonEncode({if (all is Map) ...all, widget.businessId: value}));
    } catch (_) {}
  }

  final _scroll = ScrollController();
  Object? _asking;

  void _liveChanged() {
    if (!mounted) return;
    final live = _live!, now = (live.stage, live.fixing, live.picked, live.heard);
    if (now != _asking && _scroll.hasClients) _scroll.jumpTo(0); // a new question or answer is never out of sight
    _asking = now;
    setState(() {});
  }

  Future<void> _allow(String how) async {
    _live?.allow(how);
    try {
      await (await SharedPreferences.getInstance()).setString(askodoxLiveAiPrefs, how);
    } catch (_) {}
    if (mounted) _sayFirst();
  }

  Future<void> _turnVoice() async {
    setState(() => _voice = !_voice);
    if (!_voice) askodoxHushGuide();
    try {
      await (await SharedPreferences.getInstance()).setString(askodoxLiveVoicePrefs, _voice ? 'on' : 'off');
    } catch (_) {}
  }

  /// The live picture works now: any video (not the pad), this page in front.
  bool get _liveOn => widget.look && !_unloadOn && !_away && _rest.isEmpty;

  Future<void> _stream() async {
    final camera = _camera, live = _live;
    if (camera == null || live == null || !_liveOn || _recording || _changing || _streamBusy || camera.value.isStreamingImages) return;
    _streamBusy = true;
    try {
      _frameAt = _now();
      await camera.startImageStream(_onLive);
      _streamFails = 0; // it goes on with the first picture ([_onLive]): a camera that only says "yes" has shown nothing
    } catch (_) {
      _streamFails++;
    } finally {
      _streamBusy = false;
    }
  }

  static Future<void> _quietStream(CameraController? camera) async {
    try {
      if (camera != null && camera.value.isStreamingImages && !camera.value.isRecordingVideo) await camera.stopImageStream();
    } catch (_) {}
  }

  AskodoxLiveFrame _liveFrame(CameraImage f) => AskodoxLiveFrame(
      grid: () => askodoxEyesYToGrey(f.planes.first.bytes, f.width, f.height, f.planes.first.bytesPerRow, askodoxEyesGridW, askodoxEyesGridH,
          rotate: _rotate),
      copy: () => f.planes.length < 3
          ? null
          : AskodoxAiYuv(Uint8List.fromList(f.planes[0].bytes), Uint8List.fromList(f.planes[1].bytes), Uint8List.fromList(f.planes[2].bytes),
              f.width, f.height, f.planes[0].bytesPerRow, f.planes[1].bytesPerRow, f.planes[1].bytesPerPixel ?? 1,
              rotate: _rotate));

  void _onLive(CameraImage f) {
    final live = _live, now = _now();
    _frameAt = now;
    if (live == null || _unloadOn || f.planes.isEmpty || now.difference(_liveAt) < const Duration(milliseconds: 100)) return;
    _liveAt = now;
    if (_rest.isEmpty && !_away) live.resume();
    live.frame(_liveFrame(f));
  }

  /// While recording: one of the live looks every 3 s goes to the rush count (one caller of the phone's finder).
  void _countPeople(int n) {
    final watch = _watch, start = _clipStart, now = _now();
    if (!_recording || watch == null || start == null || now.difference(_lastAi) < const Duration(seconds: 3)) return;
    _lastAi = now;
    watch.people(n, now.difference(start).inMilliseconds / 1000);
    if (watch.rushNow && !_rushSent) unawaited(_sendRush(watch.peopleNow));
    if (mounted) setState(() {});
  }

  /// Another page or another app is in front: silent, the camera is given back.
  Future<void> _leave() async {
    if (_away || !widget.look) return;
    _away = true;
    _live?.pause();
    unawaited(_screenOn(false));
    await _stop();
    if (_camera == null) return;
    await _close();
    askodoxCameraDone();
    if (!_away && mounted) unawaited(_open()); // he was back before the camera was closed
  }

  void _back() {
    if (!_away || !_front || !_appFront || !mounted) return;
    _away = false;
    _touched = _now();
    _rest = '';
    if (_mayTake == false) {
      final eyes = AskodoxEyesSession.instance;
      if (eyes.running && eyes.ownCamera) return; // he said no: only his own tap asks again
      _mayTake = null; // camera eyes was stopped meanwhile
      _noCamera = false;
    }
    unawaited(_open());
  }

  Future<void> _close() async {
    final camera = _camera;
    if (camera == null) return;
    _camera = null;
    if (mounted) setState(() {});
    await _quietStream(camera);
    try {
      await camera.dispose();
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.look) return;
    final front = ModalRoute.of(context)?.isCurrent ?? true;
    // the question about the camera, a typed order or a moment's picture lies on this page: it is not another page
    if (_claiming || _over != null || front == _front) return;
    _inFront(front);
  }

  void _inFront(bool front) {
    _front = front;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _front ? _back() : unawaited(_leave());
    });
  }

  /// A box of this page opened (its own context) or closed (null): the camera stays open under it, unless another page came over both.
  void _overIt(BuildContext? box) {
    _over = box;
    if (box != null || !mounted) return;
    final front = ModalRoute.of(context)?.isCurrent ?? true;
    if (front != _front) _inFront(front);
  }

  void _underBox() {
    final box = _over;
    if (box == null || !_front || !box.mounted || (ModalRoute.of(box)?.isCurrent ?? true)) return;
    _inFront(false);
  }

  void _restNow(String why) {
    if (_rest.isNotEmpty || !mounted || _recording || _changing) return;
    setState(() => _rest = why);
    _live?.pause();
    unawaited(_quietStream(_camera));
    // the phone may go to sleep; then the camera is closed like behind another app. With work given it stays awake: it goes on
    // by itself when it is cooler.
    if (why == 'idle' || !(_live?.ordered ?? false)) unawaited(_screenOn(false));
  }

  /// [still] = by itself, he did not touch it.
  Future<void> _wake({bool still = false}) async {
    if (!still) _touched = _now();
    final stopped = _rest == 'stopped';
    _reopenedAt = still && stopped ? _now() : null;
    setState(() => _rest = '');
    if (stopped) return _reopen();
    unawaited(_screenOn(true));
    await _stream();
  }

  /// The camera closed and opened again; camera eyes is not let in between.
  Future<void> _reopen() async {
    _streamFails = 0;
    _live?.pause();
    await _close();
    await _open();
  }

  /// No pictures come: opened again once by itself, then said with a tap to open it.
  void _lost() {
    final at = _reopenedAt;
    if (at != null && _now().difference(at) < const Duration(minutes: 1)) return _restNow('stopped');
    _reopenedAt = _now();
    unawaited(_reopen());
  }

  /// His tap on the closed camera (also after a no to camera eyes, or once he allowed it in Settings).
  void _tryAgain() {
    _mayTake = null;
    setState(() => _noCamera = false);
    unawaited(_open());
  }

  Future<void> _giveMic() async {
    if (_recording || _changing) return; // the video first: another camera would throw it away
    _noMic = false;
    await _reopen();
    if (_noMic && mounted) {
      _say(askodoxWords(_te, 'ఫోన్ సెట్టింగ్స్‌లో ASKODOX కి మైక్ అనుమతి ఇవ్వండి.', 'Please allow the mic for ASKODOX in the phone settings.'));
    }
  }

  /// Once a second: has the camera stopped, is the phone hot, is anybody still here?
  void _check() {
    if (!mounted || _unloadOn || _away) return;
    _underBox();
    final now = _now(), live = _live, work = live?.ordered ?? false;
    if (_camera == null) {
      // another app had the camera: with work given it is tried again every half minute
      if (work && _noCamera && _shut == 'failed' && !_opening && ++_checks % 30 == 0) unawaited(_open());
      if (!work && _noCamera) unawaited(_screenOn(false));
      return;
    }
    if (_rest.isNotEmpty) {
      // too hot, or no pictures, with work given: tried every half minute, and on again by itself
      // (never in the middle of what he says or types)
      if (work && _rest != 'idle' && !(live?.listening ?? false) && ++_checks % 30 == 0) unawaited(_rest == 'hot' ? _health() : _wake(still: true));
      if (!work) unawaited(_screenOn(false)); // he ended it meanwhile: the phone may sleep
      return;
    }
    if (++_checks % 30 == 1) unawaited(_health());
    live?.tick();
    if (_recording || _changing || _streamBusy) return;
    // nobody here and no work given by him: it rests
    if (now.difference(_touched) > const Duration(minutes: 10) && !(live?.people ?? false) && !(live?.ordered ?? false)) return _restNow('idle');
    if (!(_camera?.value.isStreamingImages ?? false)) return _streamFails >= 2 ? _lost() : unawaited(_stream());
    if (now.difference(_frameAt) > const Duration(seconds: 3)) _lost();
  }

  Future<void> _health() async {
    try {
      final h = Map<String, Object?>.from(await _device.invokeMethod<Map>('deviceHealth') ?? const {});
      final heat = askodoxEyesHeat(h);
      _live?.slow = heat > 0 || askodoxEyesLowBattery(h) ? 3 : 1;
      _hot = heat >= 2;
      if (_hot) {
        _restNow('hot');
      } else if (_rest == 'hot' && mounted && (_live?.ordered ?? false)) {
        await _wake(still: true);
      }
    } catch (_) {}
  }

  String _restLine(bool te) => switch (_rest) {
        '' => '',
        'hot' when _live?.ordered ?? false => askodoxWords(te, 'ఫోన్ చాలా వేడిగా ఉంది. చల్లారగానే నేనే మళ్ళీ చూస్తాను.', 'The phone is very hot. I will look again by myself as soon as it is cooler.'),
        'hot' => askodoxWords(te, 'ఫోన్ చాలా వేడిగా ఉంది, చూడటం ఆపాను. చల్లారాక ఇక్కడ నొక్కండి.', 'The phone is very hot, so I stopped looking. Tap here when it is cooler.'),
        'stopped' when _live?.ordered ?? false => askodoxWords(te, 'కెమెరా నిలిచిపోయింది. నేనే మళ్ళీ తెరుస్తాను. వెంటనే కావాలంటే ఇక్కడ నొక్కండి.', 'The camera stopped. I will open it again by myself. Tap here to open it now.'),
        'stopped' => askodoxWords(te, 'కెమెరా నిలిచిపోయింది. ఇక్కడ నొక్కితే మళ్ళీ తెరుస్తాను.', 'The camera stopped. Tap here and I open it again.'),
        _ => askodoxWords(te, 'ఎవరూ లేరని చూడటం మానేశాను. నొక్కితే మళ్ళీ చూస్తాను.', 'Nobody was here, so I stopped looking. Tap and I will look again.'),
      };

  // ---------------------------------------------------------------------------- what happened in this video (2026-12-25)

  /// How many pictures of the video go to the AI.
  int _stillCount() => _lookStills.length < askodoxClipStillsMost ? _lookStills.length : askodoxClipStillsMost;

  /// The one gate of this page's voice (the ONE page that speaks by itself, his own ask): never into a video or into an open mic,
  /// never over a payment, never from behind another page or app, never when it is off. [fixed] = one of the page's own few
  /// lines (the guide's voice keeps them), else free words: the quick voice. False = nothing was said.
  bool _speak(String line, {bool fixed = false}) {
    if (!mounted || line.isEmpty) return false;
    if (widget.look && (!_voice || _away || _recording || _changing || !ref.read(askodoxGuideHelpProvider).voice)) return false;
    if (widget.look && (AskodoxPageChatBar.listening.value || (_live?.silent ?? false))) return false;
    try {
      unawaited(ref.read(fixed ? askodoxGuideSpeakerProvider : askodoxAnswerSpeakerProvider)(line, _te ? 'te' : 'en').catchError((_) {}));
    } catch (_) {}
    return true;
  }

  /// His tap on "what happened in this video?".
  Future<void> _lookTap() async {
    final record = _record;
    if (record == null) return;
    if (_lookStills.isEmpty) {
      setState(() {
        _look = _Look.failed;
        _lookNote = askodoxWords(_te, 'ఈ ఫోన్ రికార్డ్ చేస్తూ ఫోటోలు తీయలేకపోయింది, అందుకే చూడలేకపోయాను.', 'This phone could not take pictures while recording, so I could not look.');
      });
      return;
    }
    await _tell(record, _lookStills);
  }

  /// Blurs, sends, keeps the answer with the video's record (also when the page was left meanwhile), says it aloud.
  Future<void> _tell(AskodoxClipRecord record, List<(int, List<int>)> stills) async {
    bool here() => mounted && _record?.clip == record.clip;
    if (!mounted) return;
    final repo = ref.read(askodoxPosRepositoryProvider), safe = ref.read(askodoxClipSafeProvider);
    final te = _te, id = widget.businessId, most = askodoxClipStillsMost;
    if (here()) setState(() => _look = _Look.busy);
    var why = '', off = false;
    AskodoxClipStory? story;
    final picked = AskodoxClipStills(most: 1 << 20)..kept.addAll(stills);
    final sent = <(int, String)>[];
    for (final (at, jpeg) in picked.pick(most)) {
      final s = await safe(jpeg);
      if (s != null) sent.add((at, base64Encode(s)));
    }
    if (sent.isEmpty) {
      why = askodoxWords(te, 'ముఖాలు మసక చేయలేకపోయాను, అందుకే ఏ ఫోటో పంపలేదు.', 'The faces could not be blurred, so no picture was sent.');
    } else {
      try {
        story = AskodoxClipStory.from(await repo.eyesClipLook(id, sent, math.max(record.seconds, _partsBefore)));
        if (story == null) why = askodoxWords(te, 'చూశాను, కానీ ఏం జరిగిందో స్పష్టంగా తెలియలేదు. దగ్గరగా, కదలకుండా తీసి చూడండి.', 'I looked, but could not tell what happened. Try closer, holding the phone still.');
      } on AskodoxPosException catch (e) {
        off = e.code == 'no_guess' || e.kind == 'permission' || e.code == 'permission';
        why = switch (e.code) {
          'daily_cap' => askodoxWords(te, 'ఈ రోజుకి చూడగలిగిన వీడియోలు అయిపోయాయి. రేపు మళ్ళీ చూస్తాను.', "Today's limit for looking at videos is reached. I will look again tomorrow."),
          'no_guess' => askodoxWords(te, 'మీ వ్యాపారంలో కెమెరా ఫోటోలు AI కి పంపము (పిల్లలు, రోగులు, ప్రైవేట్ గదులు).', 'In your kind of business no camera picture goes to an AI (children, patients, private rooms).'),
          _ when off => askodoxWords(te, 'వీడియో ఓనర్ లేదా మేనేజర్ ఫోన్‌లోనే చూసి చెప్పగలను.', 'Only the owner\'s or a manager\'s phone can have a video looked at.'),
          _ => askodoxWords(te, 'ఇప్పుడు చూడలేకపోయాను. నెట్ చూసి మళ్లీ ప్రయత్నించండి.', 'I could not look just now. Check the internet and try again.'),
        };
      } catch (_) {
        why = askodoxWords(te, 'ఇప్పుడు చూడలేకపోయాను. నెట్ చూసి మళ్లీ ప్రయత్నించండి.', 'I could not look just now. Check the internet and try again.');
      }
    }
    if (story != null) {
      final times = {for (final m in story.moments) m.at};
      await AskodoxClipPictures.keep(record.clip, stills.where((s) => times.contains(s.$1)));
      final told = (here() ? _record! : record).withStory(story);
      await _keep(id, told);
      if (!here()) return;
      setState(() {
        _record = told;
        _look = _Look.done;
        _lookNote = '';
      });
      _speak(story.say(te));
      return;
    }
    if (!here()) return;
    setState(() {
      _lookStills = stills;
      _look = off ? _Look.off : _Look.failed;
      _lookNote = why;
    });
    _speak(why);
  }

  /// A work of the video's story: the camera does it here.
  void _job(String words) {
    _wish = words;
    _sayFirst(); // not allowed yet: the question for the pictures stands on top, and the work waits for its yes
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// The AI's look: the one question, the wait, what it said with what to watch here, or why it could not.
  Widget? _lookCard(bool te) {
    final story = _record?.story;
    if (story != null) {
      return Column(key: const Key('askodoxClipStory'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AskodoxClipStoryView(clip: _record!.clip, story: story, te: te),
        const SizedBox(height: 12),
        Text(askodoxClipAskWords(te, rings: story.rings), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final j in story.jobs)
            ActionChip(
                key: ValueKey('askodoxClipJob-${j.key}'),
                label: Text('${j.rings ? '🔔 ' : ''}${te ? j.te : askodoxInWords(j.en)}', style: const TextStyle(fontSize: 15)),
                onPressed: () => _job(te ? j.te : askodoxInWords(j.en))),
        ]),
        const SizedBox(height: 8),
      ]);
    }
    return switch (_look) {
      _Look.busy => Padding(
          key: const Key('askodoxClipLookBusy'),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'వీడియో చూస్తున్నాను, ఏం జరిగిందో చెప్తాను…', 'Looking at the video. I will tell you what happened…'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ]),
        ),
      _Look.failed || _Look.off when _lookNote.isNotEmpty => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_lookNote, key: const Key('askodoxClipLookNote'), style: TextStyle(fontSize: 16, color: AskodoxLook.warnText)),
          if (_look == _Look.failed && _lookStills.isNotEmpty)
            TextButton(
                key: const Key('askodoxClipLookAgain'),
                onPressed: () => unawaited(_tell(_record!, _lookStills)),
                child: Text(askodoxWords(te, 'మళ్లీ ప్రయత్నించండి', 'Try again'))),
        ]),
      _ => null,
    };
  }

  /// One still for the AI, every second or two while recording.
  void _still(CameraImage f, double sec) {
    final stills = _stills;
    if (stills == null || _stillBusy || f.planes.length < 3 || !stills.due(sec)) return;
    _stillBusy = true;
    stills.asked(sec);
    final y = f.planes[0], u = f.planes[1], v = f.planes[2];
    unawaited(() async {
      try {
        stills.add(
            sec,
            await askodoxEyesFrameColorJpeg(Uint8List.fromList(y.bytes), Uint8List.fromList(u.bytes), Uint8List.fromList(v.bytes),
                f.width, f.height, y.bytesPerRow, u.bytesPerRow, u.bytesPerPixel ?? 1, _rotate,
                outW: 720)); // hands at a money box were seen at this size, not at 640 (real AI, his own video)
      } catch (_) {
      } finally {
        _stillBusy = false;
      }
    }());
  }

  /// The person AI (owner 2026-12-20: his phone had no file, so no people line): loaded, or fetched once (~4 MB from
  /// ASKODOX, no AI cost). Without it the page still watches movement and the path.
  Future<void> _getAi() async {
    final vision = AskodoxAiVision.instance;
    if (vision.loaded(AskodoxAiKind.detect)) return;
    try {
      if (!await vision.hasFile(AskodoxAiKind.detect)) {
        if (mounted) setState(() => _aiGetting = true);
      }
      await vision.ready(AskodoxAiKind.detect);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _aiGetting = false;
        _noAi = !vision.loaded(AskodoxAiKind.detect);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AskodoxEyeBarAway.back(this);
    _scroll.dispose();
    final live = _live;
    if (live != null) {
      _payments.alsoOnEvent(live.moneyCame, on: false);
      _guard?.cancel();
      _turns?.cancel();
      _leans?.cancel();
      live.removeListener(_liveChanged);
      live.dispose();
      askodoxHushGuide();
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    _tick?.cancel();
    _part?.cancel();
    final camera = _camera;
    final name = _name(widget.look);
    if (_recording) unawaited(_keep(widget.businessId, _endWatch(name)));
    if (camera != null) unawaited(_closeCamera(camera, _save, _recording, name));
    unawaited(_screenOn(false));
    super.dispose();
  }

  /// Leaving the page in the middle: the part being recorded is still saved.
  static Future<void> _closeCamera(
      CameraController camera, Future<bool> Function(String, String) save, bool recording, String name) async {
    try {
      if (recording) {
        final file = await camera.stopVideoRecording();
        if (await save(file.path, name)) await File(file.path).delete();
      }
    } catch (_) {}
    await _quietStream(camera);
    try {
      await camera.dispose();
    } catch (_) {}
    askodoxCameraDone();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The camera stops working behind another app (a call): what was recorded is saved at once.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _appFront = false;
      if (widget.look) askodoxHushGuide(); // also a video's story, and a line whose voice is still being fetched
      unawaited(widget.look ? _leave() : _stop());
    } else if (state == AppLifecycleState.resumed) {
      _appFront = true;
      _back();
      if (_dead) {
        _dead = false;
        unawaited(_reopen());
      }
    }
  }

  static String _name([bool look = false]) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'askodox-${look ? 'clip' : 'unload'}-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.mp4';
  }

  Future<void> _screenOn(bool on) => on ? AskodoxScreenRest.instance.watch(this, dim: widget.look && !_unloadOn) : AskodoxScreenRest.instance.stop(this);

  Future<bool> _smallPhone() async {
    try {
      final h = await _device.invokeMethod<Map>('deviceHealth');
      return askodoxEyesLiveCamsFor(int.tryParse('${h?['deviceTotalMb']}')) <= 1;
    } catch (_) {
      return false;
    }
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    CameraController? opened;
    try {
      final eyes = AskodoxEyesSession.instance;
      if (_mayTake == true) {
        await eyes.pauseOwn(); // he said yes once in this opening
      } else {
        final asked = eyes.running && eyes.ownCamera && !eyes.paused;
        _claiming = true;
        final may = await askodoxCameraClaim(context);
        _claiming = false;
        if (asked) _mayTake = may; // only his real answer is kept
        if (!may) {
          _shut = 'busy';
          if (mounted) setState(() => _noCamera = true);
          return;
        }
        if (mounted && widget.look && !(ModalRoute.of(context)?.isCurrent ?? true)) {
          _front = false; // another page came over it while it was asked
          _away = true;
        }
      }
      if (widget.look) unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]));
      final all = await availableCameras();
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
      _rotate = back.sensorOrientation;
      // Clear enough to count the birds later, small enough for a long unloading (about 12 MB a minute). YUV frames so
      // the phone can watch them while it records. The live look hands every frame over: a 2 GB phone gets a smaller one.
      final preset = widget.look && await _smallPhone() ? ResolutionPreset.medium : ResolutionPreset.high;
      CameraController make({bool sound = true}) => CameraController(back, preset,
          enableAudio: sound, videoBitrate: 1600000, imageFormatGroup: ImageFormatGroup.yuv420);
      // the mic was refused: not asked again at every return, only looked up whether it is allowed by now
      final sound = !_noMic || await _micAllowed();
      var camera = opened = make(sound: sound);
      try {
        await _init(camera);
        _noMic = !sound;
      } on CameraException catch (e) {
        if (!widget.look || !e.code.startsWith('Audio')) rethrow;
        await camera.dispose(); // looking needs no microphone
        camera = opened = make(sound: false);
        await _init(camera);
        _noMic = true;
      }
      if (!mounted || _away) {
        await camera.dispose();
        askodoxCameraDone();
        return;
      }
      setState(() {
        _camera = camera;
        _noCamera = false;
      });
      unawaited(_screenOn(true));
      unawaited(_stream());
    } catch (e) {
      // never waited for: a camera that did not open does not answer to closing either
      if (opened != null) unawaited(opened.dispose().catchError((Object _) {}));
      askodoxCameraDone();
      _shut = e is CameraException && e.code.contains('AccessDenied') || e is CameraException && e.code.contains('Restricted') ? '' : 'failed';
      if (mounted) setState(() => _noCamera = true);
      if (!(_live?.ordered ?? false)) unawaited(_screenOn(false)); // no camera: the phone may sleep
    } finally {
      _opening = _claiming = false;
    }
    if (mounted && !_away && _camera == null && !_noCamera && _front && _appFront) unawaited(_open()); // came back while it opened
  }

  /// Opens it. The plugin only reports "another app holds the camera / its driver died" and never finishes: that is told
  /// here. No time limit: Android's own permission question is asked inside.
  Future<void> _init(CameraController camera) {
    final done = Completer<void>();
    void look() {
      if (camera.value.hasError && !camera.value.isInitialized && !done.isCompleted) {
        done.completeError(CameraException('failed', camera.value.errorDescription));
      }
    }

    camera.addListener(look);
    camera.initialize().then((_) {
      if (!done.isCompleted) done.complete();
    }, onError: (Object e) {
      if (!done.isCompleted) done.completeError(e);
    });
    return done.future.whenComplete(() => camera.removeListener(look));
  }

  Future<bool> _micAllowed() async {
    try {
      return (await askodoxPhoneOsChannel.invokeMethod<Map>('status'))?['mic_camera'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _start() async {
    if (_rest == 'stopped' && !_recording && !_changing) {
      _rest = '';
      await _reopen(); // that camera gives nothing any more, no video either
    }
    final camera = _camera;
    if (camera == null || _recording || _changing || (_live?.listening ?? false)) return; // one microphone: his words first
    _changing = true;
    if (_rest.isNotEmpty) unawaited(_screenOn(true));
    _rest = _lostVideo = '';
    _parts = 0;
    _touched = _now();
    final live = _unloadOn ? null : _live;
    if (live != null) {
      _record = null; // a new video: the last one's story is kept with it on the camera page
      _look = _Look.none;
      _lookNote = '';
      live
        ..resume() // it may have rested (nobody here, or hot)
        ..record(true); // only the voice is silent: marks, orders and looks go on
    }
    _stills = widget.look && !_unloadOn ? AskodoxClipStills() : null;
    _lookStills = const [];
    _partsBefore = 0;
    try {
      await _quietStream(camera);
      await _record0(camera);
      _took.start();
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _recording) setState(() {});
      });
      _part ??= Timer.periodic(askodoxUnloadPart, (_) => unawaited(_next()));
      if (mounted) setState(() => _recording = true);
    } catch (_) {
      _live?.record(false);
      if (mounted) _say(askodoxWords(_te, 'రికార్డింగ్ మొదలవ్వలేదు. మళ్ళీ నొక్కండి.', 'Recording did not start. Tap again.'));
    } finally {
      _changing = false;
    }
  }

  /// This part is saved; with [again] the next one starts at once.
  Future<void> _stop({bool again = false}) async {
    final camera = _camera;
    if (camera == null || !_recording || _changing) return;
    _changing = true;
    String? path;
    final name = _name(widget.look && !_unloadOn);
    try {
      path = (await camera.stopVideoRecording()).path;
    } catch (_) {}
    _recording = false;
    // no video came (stopped before its first picture, or the camera was lost): this camera is of no use any more
    final broken = path == null;
    final watched = _endWatch(name), record = broken ? null : watched;
    _partsBefore += watched?.seconds ?? 0; // a long video is saved in parts; its story is about all of it
    if (record != null) {
      unawaited(_keep(widget.businessId, record));
      _record = record;
      _tripAskDone = false;
      _addEdit = null;
      _kindDone = false;
      _kindEdit = false;
      _look = _Look.none;
      _lookNote = '';
    }
    if (again && !broken) {
      try {
        await _record0(camera);
        _recording = true;
      } catch (_) {}
    }
    if (!_recording) {
      _took.stop();
      _part?.cancel();
      _part = null;
      _lookStills = [...?_stills?.kept];
      _stills = null;
    }
    _changing = false;
    if (!_recording) _live?.record(false);
    if (mounted) setState(() {});
    if (path == null) {
      _lostVideo = _parts > 0 ? 'part' : 'whole'; // stays on the page: he may be in a call just now
      if (!mounted) return;
      setState(() {});
      if (_away) return; // opened again when he is back
      _appFront ? unawaited(_reopen()) : _dead = true;
      return;
    }
    _parts++;
    final ok = await _save(path, name);
    if (ok) {
      try {
        await File(path).delete(); // it is in the gallery now; never two copies
      } catch (_) {}
    }
    if (mounted) setState(() => ok ? _saved++ : _notSaved++);
  }

  Future<void> _next() => _stop(again: true);

  /// Starts recording with the phone watching the frames; a phone that can't stream while recording just records.
  Future<void> _record0(CameraController camera) async {
    _watch = AskodoxClipWatch();
    _rushSent = false;
    _rushLine = '';
    _clipStart = _now();
    try {
      await camera.startVideoRecording(onAvailable: _onFrame);
    } catch (_) {
      _watch = null;
      await camera.startVideoRecording();
    }
  }

  /// A frame while recording: a small grey look every 0.6 s, and the person AI every 3 s when its file is here.
  void _onFrame(CameraImage f) {
    final watch = _watch, start = _clipStart;
    if (watch == null || start == null || f.planes.isEmpty) return;
    final now = _now();
    final live = _unloadOn ? null : _live;
    if (live != null) _onLive(f);
    if (now.difference(_lastLook) < const Duration(milliseconds: 600)) return;
    _lastLook = now;
    final sec = now.difference(start).inMilliseconds / 1000;
    final y = f.planes.first;
    watch.look(askodoxEyesYToGrey(y.bytes, f.width, f.height, y.bytesPerRow, askodoxEyesGridW, askodoxEyesGridH, rotate: _rotate),
        sec);
    _still(f, _partsBefore + sec);
    if (live != null) return; // the live look asks the finder and hands the people over (_countPeople)
    final vision = AskodoxAiVision.instance;
    if (_aiBusy || f.planes.length < 3 || !vision.loaded(AskodoxAiKind.detect)) return;
    if (now.difference(_lastAi) < const Duration(seconds: 3)) return;
    _lastAi = now;
    _aiBusy = true;
    final yuv = AskodoxAiYuv(Uint8List.fromList(y.bytes), Uint8List.fromList(f.planes[1].bytes),
        Uint8List.fromList(f.planes[2].bytes), f.width, f.height, y.bytesPerRow, f.planes[1].bytesPerRow,
        f.planes[1].bytesPerPixel ?? 1,
        rotate: _rotate);
    unawaited(() async {
      try {
        final seen = await vision.detect(await compute(askodoxAiYuvSquare, yuv), minScore: 0.4);
        if (seen != null && !seen.busy && identical(watch, _watch)) {
          watch.people(seen.things.where((t) => t.label == 'person').length, sec);
          if (watch.rushNow && !_rushSent) unawaited(_sendRush(watch.peopleNow));
          if (mounted) setState(() {});
        }
      } catch (_) {
      } finally {
        _aiBusy = false;
      }
    }());
  }

  /// One loud ASKODOX alarm to the owner's phone for a rush (the server spaces and caps them); this phone is skipped.
  Future<void> _sendRush(int people) async {
    _rushSent = true;
    final te = _te;
    try {
      String token = '';
      try {
        token = await ref.read(askodoxPushBackendProvider).token() ?? '';
      } catch (_) {}
      final out = await ref
          .read(askodoxPosRepositoryProvider)
          .eyesOwnAlert(widget.businessId, people: people, pushToken: token);
      final sent = out['reason'] == 'sent';
      _rushLine = sent
          ? (te ? 'రద్దీ: $people మంది. యజమాని ఫోన్‌కి ASKODOX అలర్ట్ పంపాను.' : askodoxFill("Rush: {0} people. Sent an ASKODOX alert to the owner's phone.", [people]))
          : (te ? 'రద్దీ: $people మంది. (అలర్ట్ కొద్దిసేపటి క్రితమే వెళ్ళింది.)' : askodoxFill('Rush: {0} people. (An alert went a short while ago.)', [people]));
    } catch (_) {
      _rushLine = te ? 'రద్దీ: $people మంది. నెట్ లేక అలర్ట్ వెళ్ళలేదు.' : askodoxFill('Rush: {0} people. No internet, the alert did not go.', [people]);
    }
    if (mounted) setState(() {});
  }

  /// The record of the part that just ended (null when the phone could not watch it).
  AskodoxClipRecord? _endWatch(String name) {
    final watch = _watch, start = _clipStart;
    _watch = null;
    if (watch == null || start == null) return null;
    return watch.finish(clip: name, at: start).withTyped(_trips.length);
  }

  /// Keeps a clip's record on this phone (newest first).
  static Future<void> _keep(String businessId, AskodoxClipRecord? record) async {
    if (record == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = askodoxClipPrefs(businessId);
      await prefs.setString(key, askodoxClipAdd(prefs.getString(key), record));
    } catch (_) {}
  }

  /// More trips crossed the path than were typed: add the missing ones like the last typed trip.
  void _addSeen(int n) {
    if (_trips.isEmpty || n <= 0) return;
    setState(() {
      for (var i = 0; i < n; i++) {
        _trips.add(_trips.last);
      }
      _tripAskDone = true;
    });
  }

  /// "What ASKODOX saw in this video": the record's lines, its times, and (more trips seen than typed) one question.
  Widget? _seen(bool te) {
    final r = _record;
    if (r == null) return null;
    final missing = r.lineFound && _trips.isNotEmpty ? r.ins - _trips.length : 0;
    return Container(
      key: const Key('askodoxUnloadSeen'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(askodoxWords(te, 'ఈ వీడియోలో ASKODOX చూసింది', 'What ASKODOX saw in this video'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
        for (final l in r.lines(te)) Text(l, style: const TextStyle(fontSize: 15)),
        if (r.timeline(te, max: 4).isNotEmpty)
          Text(r.timeline(te, max: 4).join('   '), style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        if (missing > 0 && !_tripAskDone) ...[
          const SizedBox(height: 6),
          Text(
              _addEdit == null
                  ? (te
                      ? 'కెమెరా ${r.ins} ట్రిప్పులు చూసింది, మీరు ${_trips.length} నొక్కారు. మిగతా $missing చివరి ట్రిప్ లాగే చేర్చనా?'
                      : askodoxFill('The camera saw {0} trips, you typed {1}. Add the other {2} like the last trip?', [r.ins, _trips.length, missing]))
                  : (askodoxWords(te, 'ఎన్ని ట్రిప్పులు చేర్చాలి? ', 'How many trips to add? ')),
              key: const Key('askodoxUnloadSeenAsk'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (_addEdit != null)
            Row(children: [
              IconButton(
                  key: const Key('askodoxUnloadSeenLess'),
                  tooltip: askodoxWords(te, 'ఒకటి తక్కువ', 'One less'),
                  onPressed: _addEdit! > 1 ? () => setState(() => _addEdit = _addEdit! - 1) : null,
                  icon: const Icon(Icons.remove_circle_outline)),
              Text('$_addEdit', key: const Key('askodoxUnloadSeenN'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              IconButton(
                  key: const Key('askodoxUnloadSeenMore'),
                  tooltip: askodoxWords(te, 'ఒకటి ఎక్కువ', 'One more'),
                  onPressed: () => setState(() => _addEdit = _addEdit! + 1),
                  icon: const Icon(Icons.add_circle_outline)),
            ]),
          // owner 2026-12-20: the answers are అవును / సరిచెయ్యి / కాదు (no ఆపు)
          Wrap(spacing: 8, children: [
            FilledButton(
                key: const Key('askodoxUnloadSeenYes'),
                onPressed: () => _addSeen(_addEdit ?? missing),
                child: Text(askodoxWords(te, 'అవును', 'Yes'))),
            if (_addEdit == null)
              OutlinedButton(
                  key: const Key('askodoxUnloadSeenEdit'),
                  onPressed: () => setState(() => _addEdit = missing),
                  child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
            OutlinedButton(
                key: const Key('askodoxUnloadSeenNo'),
                onPressed: () => setState(() => _tripAskDone = true),
                child: Text(askodoxWords(te, 'కాదు', 'No'))),
          ]),
        ],
      ]),
    );
  }

  /// The person said what the clip is: kept with its record; 'unload' opens the trip / weight pad.
  void _setKind(String kind) {
    final r = _record;
    if (r == null) return;
    final kept = r.withKind(kind);
    setState(() {
      _record = kept;
      _kindDone = true;
      _kindEdit = false;
      if (kind == 'unload') _unloadOn = true;
    });
    if (kind == 'unload') {
      // the trip pad: nothing is looked at or said behind it, and the app's own bar is back
      _live?.pause();
      unawaited(_quietStream(_camera));
      if (_camera != null) unawaited(_screenOn(true)); // the pad stays lit: his first number must count
      AskodoxEyeBarAway.back(this);
    }
    unawaited(_keep(widget.businessId, kept));
  }

  /// "ASKODOX thinks this is …, right?" with అవును / సరిచెయ్యి (pick the kind) / కాదు; no stop word (owner 2026-12-20).
  Widget? _kindAsk(bool te) {
    final r = _record;
    if (r == null || _kindDone || r.kind.isNotEmpty || _look == _Look.none || _look == _Look.busy) return null;
    // the AI said what it is: only unloading still asks (its yes opens the trip pad)
    if (r.story != null && r.story!.kind != 'unload') return null;
    final guess = r.story?.kind ?? askodoxClipGuess(r);
    final pick = _kindEdit || guess.isEmpty;
    return Container(
      key: const Key('askodoxClipKind'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AskodoxLook.accent, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(
            pick
                ? (askodoxWords(te, 'కదలిక మాత్రమే చూశాను. ఇది ఏ వీడియో?', 'I only saw movement. What is this video?'))
                : (te
                    ? 'ASKODOX అనుకుంటోంది: ఇది ${askodoxClipKindName(guess, true)}. అవునా?'
                    : askodoxFill('ASKODOX thinks this is: {0}. Right?', [askodoxClipKindName(guess, false)])),
            key: const Key('askodoxClipKindLine'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (!pick && guess == 'unload')
          Text(askodoxWords(te, 'అవును అంటే ట్రిప్పుల లెక్క (ఎన్ని, బరువు) తెరుస్తాను.', 'Yes opens the trip count (how many, weight).'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (pick)
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final k in askodoxClipKinds)
              ActionChip(
                  key: ValueKey('askodoxClipKind-$k'), label: Text(askodoxClipKindName(k, te)), onPressed: () => _setKind(k)),
          ])
        else
          Wrap(spacing: 8, children: [
            FilledButton(
                key: const Key('askodoxClipKindYes'), onPressed: () => _setKind(guess), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
            OutlinedButton(
                key: const Key('askodoxClipKindEdit'),
                onPressed: () => setState(() => _kindEdit = true),
                child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
            OutlinedButton(
                key: const Key('askodoxClipKindNo'),
                onPressed: () => setState(() => _kindDone = true),
                child: Text(askodoxWords(te, 'కాదు', 'No'))),
          ]),
      ]),
    );
  }

  Widget? _lostLine(bool te) => _lostVideo.isEmpty || _recording
      ? null
      : Text(
          _lostVideo == 'part'
              ? askodoxWords(te, 'వీడియో చివరి భాగం సేవ్ కాలేదు. కావాలంటే మళ్ళీ రికార్డ్ నొక్కండి.', 'The last part of the video was not saved. Tap record again if you need it.')
              : askodoxWords(te, 'వీడియో సేవ్ కాలేదు. మళ్ళీ రికార్డ్ నొక్కండి.', 'The video was not saved. Tap record again.'),
          key: const Key('askodoxUnloadLost'),
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.warnText));

  Widget? _savedLine(bool te) => _saved + _notSaved > 0
      ? Text(
          _notSaved > 0
              ? (askodoxWords(te, 'వీడియో గ్యాలరీలో సేవ్ కాలేదు. ఈ ఫోన్‌లో ఆండ్రాయిడ్ 10 కావాలి.', 'The video was not saved to the gallery (Android 10 or newer is needed).'))
              : (askodoxWords(te, 'వీడియో మీ ఫోన్ గ్యాలరీలో సేవ్ అయింది ✓', 'Video saved in your phone\'s gallery ✓')),
          key: const Key('askodoxUnloadSaved'),
          style: TextStyle(fontWeight: FontWeight.w700, color: _notSaved > 0 ? AskodoxLook.warnText : AskodoxLook.good))
      : null;

  /// The last video, under everything else: what happened in it only when he asks.
  List<Widget> _story(bool te) {
    final r = _record;
    if (r == null || _recording) return const [];
    return [
      if (_look == _Look.none && r.story == null) ...[
        OutlinedButton(
            key: const Key('askodoxClipLookAsk'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => unawaited(_lookTap()),
            child: Text(askodoxWords(te, 'ఈ వీడియోలో ఏం జరిగిందో చెప్పు', 'Tell me what happened in this video'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        Text(
            te
                ? 'వీడియో నుంచి ${askodoxHowMany(_stillCount(), 'ఫోటో', 'ఫోటోలు')}, ముఖాలు మసక చేసి, AI కి చూపిస్తాను. వీడియో మీ ఫోన్‌లోనే ఉంటుంది.'
                : askodoxFill('I show the AI {0} pictures from it, faces blurred. The video stays on your phone.', [_stillCount()]),
            style: TextStyle(fontSize: 13.5, color: AskodoxLook.muted)),
      ],
      if (_lookCard(te) case final w?) w, // what happened, with its moments
      if (_kindAsk(te) case final w?) w,
      if (r.story == null && _look != _Look.none && _look != _Look.busy)
        if (_seen(te) case final w?) w,
    ];
  }

  /// Any video (from the camera page): the live picture, and under it ONE thing at a time.
  List<Widget> _looking(bool te) {
    final live = _live;
    final top = [
      if (_lostLine(te) case final w?) w,
      if (_hot && _recording)
        Text(askodoxWords(te, 'ఫోన్ చాలా వేడిగా ఉంది. వీడియో త్వరగా ముగించండి.', 'The phone is very hot. Please end the video soon.'),
            key: const Key('askodoxLiveHot'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
      if (!_recording)
        if (_savedLine(te) case final w?) w,
      if (_rushLine.isNotEmpty) Text(_rushLine, key: const Key('askodoxClipRush'), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
      if (_aiGetting && (live == null || live.stage == AskodoxLiveStage.off))
        Text(askodoxWords(te, 'మనుషుల్ని గుర్తుపట్టే AI తెచ్చుకుంటున్నాను (ఒక్కసారే)…', 'Getting the AI that finds people (only once)…'), style: TextStyle(color: AskodoxLook.muted)),
    ];
    return [
      Expanded(flex: 11, child: _view(te)),
      Expanded(
        flex: 9,
        child: live == null || _camera == null
            ? ListView(key: const Key('askodoxClipPanel'), controller: _scroll, padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), children: [...top, ..._story(te)])
            : AskodoxLivePanel(
                live: live,
                te: te,
                scroll: _scroll,
                top: top,
                story: _story(te),
                noMic: _noMic,
                noAi: _noAi,
                recording: _recording,
                onAllow: (how) => unawaited(_allow(how)),
                onMic: () => unawaited(_giveMic()),
                onChat: _toChat,
                onOver: _overIt,
                picture: _moments.picture),
      ),
    ];
  }

  /// These words are not for a camera.
  void _toChat(String words) {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
    context.go('/');
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  int get _tripCount => int.tryParse(_count) ?? 0;
  int get _tripGrams => askodoxYieldParseGrams(_kg);

  void _add() {
    if (_tripCount <= 0 && _tripGrams <= 0) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _trips.add(AskodoxUnloadTrip(_tripCount, _tripGrams));
      _kg = ''; // the next crate mostly holds the same count: it stays
      _weighing = _tripCount > 0;
    });
  }

  Future<void> _finish() async {
    await _stop();
    if (mounted) setState(() => _ending = true);
  }

  Future<void> _saveLot() async {
    final total = askodoxUnloadTotal(_trips);
    final now = ref.read(askodoxYieldClockProvider)();
    await ref.read(askodoxYieldProvider.notifier).saveBatch(
        widget.businessId,
        AskodoxYieldBatch(
            id: 'lot_${now.microsecondsSinceEpoch}',
            item: _item,
            day: askodoxYieldDayKey(now),
            liveGrams: total.grams,
            ratePaise: askodoxYieldParsePaise(_rate),
            count: total.count));
    if (mounted) context.pushReplacement('/pos/${widget.businessId}/yield');
  }

  String get _clock {
    final s = _took.elapsed.inSeconds;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _box(String key, String label, String value, bool on, VoidCallback onTap) => Expanded(
        child: InkWell(
          key: Key(key),
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: on ? AskodoxLook.accent : AskodoxLook.line, width: on ? 2.5 : 1.5)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 14, color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
              Text(value.isEmpty ? '–' : value, style: const TextStyle(fontSize: 24, height: 1.2, fontWeight: FontWeight.w900)),
            ]),
          ),
        ),
      );

  Widget _view(bool te) {
    final camera = _camera;
    if (camera == null) {
      return Container(
        color: AskodoxLook.raised,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              !_noCamera
                  ? askodoxWords(te, 'కెమెరా తెరుస్తున్నాను…', 'Opening the camera…')
                  : switch (_shut) {
                      'busy' => askodoxWords(te, 'కెమెరా కళ్ళు ఈ కెమెరా వాడుతున్నాయి.', 'Camera eyes is using this camera.'),
                      'failed' => askodoxWords(te, 'కెమెరా తెరుచుకోలేదు. వేరే యాప్ వాడుతోందేమో చూడండి.', 'The camera did not open. Another app may be using it.'),
                      _ => te
                          ? 'కెమెరా తెరవలేకపోయాను. సెట్టింగ్స్‌లో ASKODOX కి కెమెరా, మైక్ అనుమతి ఇవ్వండి.${_unloadOn ? ' లెక్క మాత్రం ఇక్కడే వేసుకోవచ్చు.' : ''}'
                          : askodoxFill('The camera did not open. Allow the camera and the mic for ASKODOX in Settings.{0}', [_unloadOn ? askodoxWordsFor(' You can still count here.') : '']),
                    },
              key: const Key('askodoxUnloadNoCamera'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          if (_noCamera)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: OutlinedButton(
                  key: const Key('askodoxLiveOpenAgain'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                  onPressed: _tryAgain,
                  child: Text(askodoxWords(te, 'కెమెరా మళ్ళీ తెరువు', 'Open the camera again'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
            ),
        ]),
      );
    }
    final size = camera.value.previewSize;
    final live = _unloadOn ? null : _live;
    return LayoutBuilder(builder: (context, box) {
      live?.view(picture: (size?.height ?? 720) / (size?.width ?? 1280), screen: box.maxWidth / box.maxHeight);
      return _picture(te, camera, size, live);
    });
  }

  Widget _picture(bool te, CameraController camera, Size? size, AskodoxLiveLook? live) {
    return Stack(fit: StackFit.expand, children: [
      ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(width: size?.height ?? 720, height: size?.width ?? 1280, child: CameraPreview(camera)),
        ),
      ),
      if (live != null)
        AskodoxLiveOverlay(live: live, te: te, voice: _voice, onVoice: _turnVoice, rest: _restLine(te), onWake: _wake),
      if (live != null) Positioned(left: 8, top: 8, child: _videoPill(te, live)), // the counter's displays stand low in the picture
      if (live == null && _recording && _watch != null)
        Positioned(
          left: 12,
          top: 12,
          child: Container(
            key: const Key('askodoxUnloadWatching'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
            child: Text(
                te
                    ? 'ASKODOX చూస్తోంది${_watch!.movingNow ? ' · కదలిక' : ''}${_watch!.peopleNow > 0 ? ' · ${_watch!.peopleNow} మంది' : ''}'
                    : askodoxFill('ASKODOX is watching{0}{1}', [_watch!.movingNow ? askodoxWordsFor(' · movement') : '', _watch!.peopleNow > 0 ? askodoxFill(' · {0} people', [_watch!.peopleNow]) : '']),
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      if (live == null) Positioned(
        left: 12,
        right: 12,
        bottom: 12,
        child: FilledButton.icon(
          key: const Key('askodoxUnloadRecord'),
          style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
              backgroundColor: _recording ? AskodoxLook.warnStrong : AskodoxLook.accent,
              foregroundColor: AskodoxLook.inkOn(_recording ? AskodoxLook.warnStrong : AskodoxLook.accent)),
          onPressed: _recording ? _stop : _start,
          icon: Icon(_recording ? Icons.stop_rounded : Icons.videocam_rounded),
          label: Text(_recording ? (te ? 'రికార్డ్ అవుతోంది $_clock · ముగించు' : askodoxFill('Recording {0} · Stop', [_clock])) : (askodoxWords(te, 'లైవ్ రికార్డింగ్ మొదలుపెట్టు', 'Start recording')),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
        ),
      ),
    ]);
  }

  /// Beside the live picture a video is the second thing (owner 2026-12-28: he pressed the big button first, and nothing told him
  /// what the camera saw).
  Widget _videoPill(bool te, AskodoxLiveLook live) => FilledButton.icon(
        key: const Key('askodoxUnloadRecord'),
        style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            backgroundColor: _recording ? AskodoxLook.camRec : AskodoxLook.camScrim,
            foregroundColor: AskodoxLook.camText),
        onPressed: live.listening ? null : (_recording ? _stop : _start),
        icon: Icon(_recording ? Icons.stop_rounded : Icons.videocam_rounded),
        label: Text(_recording ? (te ? '$_clock · ముగించు' : askodoxFill('{0} · Stop', [_clock])) : askodoxWords(te, 'వీడియో', 'Video'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
      );

  List<Widget> _counting(bool te, ({int trips, int count, int grams}) total) => [
        Expanded(child: _view(te)),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(
                    te
                        ? '${total.trips} ట్రిప్పులు · ${total.count} · ${askodoxYieldKg(total.grams)} కిలో'
                        : askodoxFill('{0} trips · {1} · {2} kg', [total.trips, total.count, askodoxYieldKg(total.grams)]),
                    key: const Key('askodoxUnloadTotal'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
              if (_trips.isNotEmpty)
                TextButton(
                    key: const Key('askodoxUnloadUndo'),
                    onPressed: () => setState(_trips.removeLast),
                    child: Text(askodoxWords(te, 'చివరిది తీసేయి', 'Undo last'))),
            ]),
            if (_lostLine(te) case final w?) w,
            if (_savedLine(te) case final w?) w,
            if (_seen(te) case final w?) w,
            const SizedBox(height: 4),
            Row(children: [
              _box('askodoxUnloadCount', askodoxWords(te, 'ఈ ట్రిప్‌లో ఎన్ని', 'Count this trip'), _count, !_weighing, () => setState(() => _weighing = false)),
              const SizedBox(width: 8),
              _box('askodoxUnloadKg', askodoxWords(te, 'బరువు (కిలో)', 'Weight (kg)'), _kg, _weighing, () => setState(() => _weighing = true)),
            ]),
            const SizedBox(height: 6),
            AskodoxBillPad(
                dot: _weighing,
                keyHeight: 42,
                onKey: (k) => setState(() {
                      if (_weighing) {
                        _kg = askodoxUnloadKey(_kg, k, weight: true);
                      } else {
                        _count = askodoxUnloadKey(_count, k, weight: false);
                      }
                    })),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                flex: 3,
                child: FilledButton(
                  key: const Key('askodoxUnloadAdd'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  // The count first; with a count and no weight yet the button goes to the weight.
                  onPressed: _tripCount > 0 || _tripGrams > 0
                      ? () => !_weighing && _tripGrams <= 0 ? setState(() => _weighing = true) : _add()
                      : null,
                  child: FittedBox(
                    child: Text(!_weighing && _tripGrams <= 0 ? (askodoxWords(te, 'బరువు', 'Weight')) : (askodoxWords(te, 'ట్రిప్ చేర్చు', 'Add the trip')),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  key: const Key('askodoxUnloadDone'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: _trips.isEmpty ? null : _finish,
                  child: FittedBox(child: Text(askodoxWords(te, 'దింపడం అయింది', 'All unloaded'), style: const TextStyle(fontWeight: FontWeight.w900))),
                ),
              ),
            ]),
          ]),
        ),
      ];

  List<Widget> _ended(bool te, ({int trips, int count, int grams}) total) => [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text(te ? 'మొత్తం ${total.count} · ${askodoxYieldKg(total.grams)} కిలో' : askodoxFill('{0} in all · {1} kg', [total.count, askodoxYieldKg(total.grams)]),
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            Text(te ? '${total.trips} ట్రిప్పులు' : askodoxFill('{0} trips', [total.trips]), style: TextStyle(color: AskodoxLook.muted)),
            if (_item.isEmpty) ...[
              const SizedBox(height: 14),
              Text(askodoxWords(te, 'ఏం దింపారు?', 'What was it?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              Wrap(spacing: 8, children: [
                for (final row in askodoxYieldItems)
                  ChoiceChip(
                      key: ValueKey('askodoxUnloadItem-${row.$1}'),
                      label: Text(askodoxYieldItemName(row.$1, te)),
                      selected: false,
                      onSelected: (_) => setState(() => _item = row.$1)),
              ]),
            ] else if (total.grams <= 0) ...[
              const SizedBox(height: 14),
              Text(askodoxWords(te, 'బరువు లేకుండా లెక్క వేయలేను. వెనక్కి వెళ్ళి బరువు రాయండి.', 'It needs the weight. Go back and enter it.'),
                  style: TextStyle(fontSize: 16, color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
            ] else ...[
              const SizedBox(height: 14),
              Text(te ? '${askodoxYieldItemName(_item, te)}: కిలో ఎంతకి కొన్నారు?' : askodoxFill('{0}: what did a kilo cost?', [askodoxYieldItemName(_item, te)]),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              Text(_rate.isEmpty ? '₹' : '₹$_rate',
                  key: const Key('askodoxUnloadRate'), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900)),
              AskodoxBillPad(dot: true, onKey: (k) => setState(() => _rate = askodoxUnloadKey(_rate, k, weight: true))),
              const SizedBox(height: 10),
              FilledButton(
                key: const Key('askodoxUnloadSaveLot'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: askodoxYieldParsePaise(_rate) > 0 ? _saveLot : null,
                child: Text(askodoxWords(te, 'సేవ్ చేయి', 'Save'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
            ],
            const SizedBox(height: 10),
            TextButton(
                key: const Key('askodoxUnloadMore'),
                onPressed: () => setState(() => _ending = false),
                child: Text(askodoxWords(te, 'ఇంకా దింపాలి, వెనక్కి', 'More to unload, go back'))),
          ]),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final total = askodoxUnloadTotal(_trips);
    return Scaffold(
      key: const Key('askodoxUnloadLive'),
      appBar: AskodoxAppBar(
          title: Text(_unloadOn ? (askodoxWords(te, 'సరుకు దింపడం · లైవ్', 'Unloading · live')) : (askodoxWords(te, 'లైవ్ కెమెరా', 'Live camera')),
              key: const Key('askodoxUnloadTitle'))),
      body: Listener(
        onPointerDown: (_) {
          if (!widget.look) return;
          _touched = _now();
          _live?.touched();
        },
        // the touch that brings the light back is no tap on a thing or a button
        child: ValueListenableBuilder<bool>(
          valueListenable: AskodoxScreenRest.instance.dark,
          builder: (context, dark, child) => AbsorbPointer(absorbing: dark && widget.look && !_unloadOn, child: child),
          child: SafeArea(
              child: Column(children: _ending ? _ended(te, total) : (_unloadOn ? _counting(te, total) : _looking(te)))),
        ),
      ),
    );
  }
}
