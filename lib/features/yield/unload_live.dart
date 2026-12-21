import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../camera_ai/ai_frames.dart' show AskodoxAiYuv, askodoxAiYuvSquare;
import '../camera_ai/ai_vision.dart' show AskodoxAiKind, AskodoxAiVision;
import '../camera_eyes/eyes_logic.dart' show askodoxEyesGridH, askodoxEyesGridW;
import '../camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import '../camera_eyes/eyes_source.dart' show askodoxEyesYToGrey;
import 'clip_watch.dart';
import '../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../pos/data/pos_repository.dart' show askodoxPosRepositoryProvider;
import '../../services/push_registration.dart' show askodoxPushBackendProvider;
import 'yield_math.dart';
import 'yield_store.dart';
import '../../core/i18n/app_words.dart';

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

class AskodoxUnloadLiveScreen extends ConsumerStatefulWidget {
  const AskodoxUnloadLiveScreen({super.key, required this.businessId, this.item = '', this.look = false});
  final String businessId;

  /// Any video (from camera eyes): the weight pad shows only after the person says it is unloading.
  final bool look;

  /// A clip record to show as just recorded (tests: no camera there).
  @visibleForTesting
  static AskodoxClipRecord? debugRecord;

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
    if (mounted) setState(() => _aiGetting = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    try {
      await camera.dispose();
    } catch (_) {}
    askodoxCameraDone();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The camera stops working behind another app (a call): what was recorded is saved at once.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) unawaited(_stop());
  }

  static String _name([bool look = false]) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'askodox-${look ? 'clip' : 'unload'}-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.mp4';
  }

  Future<void> _screenOn(bool on) async {
    try {
      await _device.invokeMethod<bool>('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  Future<void> _open() async {
    try {
      if (!await askodoxCameraClaim(context)) {
        if (mounted) setState(() => _noCamera = true);
        return;
      }
      final all = await availableCameras();
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
      _rotate = back.sensorOrientation;
      // Clear enough to count the birds later, small enough for a long unloading (about 12 MB a minute). YUV frames so
      // the phone can watch them while it records.
      final camera = CameraController(back, ResolutionPreset.high,
          enableAudio: true, videoBitrate: 1600000, imageFormatGroup: ImageFormatGroup.yuv420);
      await camera.initialize();
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() => _camera = camera);
      unawaited(_screenOn(true));
    } catch (_) {
      if (mounted) setState(() => _noCamera = true);
    }
  }

  Future<void> _start() async {
    final camera = _camera;
    if (camera == null || _recording || _changing) return;
    _changing = true;
    try {
      await _record0(camera);
      _took.start();
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _recording) setState(() {});
      });
      _part ??= Timer.periodic(askodoxUnloadPart, (_) => unawaited(_next()));
      if (mounted) setState(() => _recording = true);
    } catch (_) {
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
    final record = _endWatch(name);
    if (record != null) {
      unawaited(_keep(widget.businessId, record));
      _record = record;
      _tripAskDone = false;
      _addEdit = null;
      _kindDone = false;
      _kindEdit = false;
      if (!_unloadOn && mounted) {
        // said at once, as the clip goes to the gallery (owner 2026-12-20)
        final te = _te;
        final guess = askodoxClipGuess(record);
        final line = te
            ? '${record.say(true)} ఇది ${askodoxClipKindName(guess, true)} అనుకుంటున్నాను, అవునా?'
            : '${record.say(false)} I think this is ${askodoxClipKindName(guess, false).toLowerCase()}, right?';
        try {
          unawaited(ref.read(askodoxGuideSpeakerProvider)(line, te ? 'te' : 'en').catchError((_) {}));
        } catch (_) {}
      }
    }
    if (again) {
      try {
        await _record0(camera);
        _recording = true;
      } catch (_) {}
    }
    if (!_recording) {
      _took.stop();
      _part?.cancel();
      _part = null;
    }
    _changing = false;
    if (mounted) setState(() {});
    if (path == null) return;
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
    _clipStart = DateTime.now();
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
    final now = DateTime.now();
    if (now.difference(_lastLook) < const Duration(milliseconds: 600)) return;
    _lastLook = now;
    final sec = now.difference(start).inMilliseconds / 1000;
    final y = f.planes.first;
    watch.look(askodoxEyesYToGrey(y.bytes, f.width, f.height, y.bytesPerRow, askodoxEyesGridW, askodoxEyesGridH, rotate: _rotate),
        sec);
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
          ? (te ? 'రద్దీ: $people మంది. యజమాని ఫోన్‌కి ASKODOX అలర్ట్ పంపాను.' : 'Rush: $people people. Sent an ASKODOX alert to the owner\'s phone.')
          : (te ? 'రద్దీ: $people మంది. (అలర్ట్ కొద్దిసేపటి క్రితమే వెళ్ళింది.)' : 'Rush: $people people. (An alert went a short while ago.)');
    } catch (_) {
      _rushLine = te ? 'రద్దీ: $people మంది. నెట్ లేక అలర్ట్ వెళ్ళలేదు.' : 'Rush: $people people. No net, the alert did not go.';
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
                      : 'The camera saw ${r.ins} trips, you typed ${_trips.length}. Add the other $missing like the last trip?')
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
    unawaited(_keep(widget.businessId, kept));
  }

  /// "ASKODOX thinks this is …, right?" with అవును / సరిచెయ్యి (pick the kind) / కాదు; no stop word (owner 2026-12-20).
  Widget? _kindAsk(bool te) {
    final r = _record;
    if (r == null || _kindDone || r.kind.isNotEmpty) return null;
    final guess = askodoxClipGuess(r);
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
            _kindEdit
                ? (askodoxWords(te, 'ఇది ఏ వీడియో?', 'What is this video?'))
                : (te
                    ? 'ASKODOX అనుకుంటోంది: ఇది ${askodoxClipKindName(guess, true)}. అవునా?'
                    : 'ASKODOX thinks this is: ${askodoxClipKindName(guess, false)}. Right?'),
            key: const Key('askodoxClipKindLine'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (!_kindEdit && guess == 'unload')
          Text(askodoxWords(te, 'అవును అంటే ట్రిప్పుల లెక్క (ఎన్ని, బరువు) తెరుస్తాను.', 'Yes opens the trip count (how many, weight).'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (_kindEdit)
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

  /// What ASKODOX reads WHILE it records (owner 2026-12-20).
  List<Widget> _liveLines(bool te) {
    final w = _watch;
    const big = TextStyle(fontSize: 17, fontWeight: FontWeight.w800);
    if (w == null) {
      return [
        Text(askodoxWords(te, 'ఈ ఫోన్ రికార్డ్ చేస్తూ చూడలేదు; వీడియో మాత్రం సేవ్ అవుతుంది.', 'This phone cannot watch while it records; the video is still saved.'),
            style: big)
      ];
    }
    final trips = w.tripsNow;
    final aiOn = AskodoxAiVision.instance.loaded(AskodoxAiKind.detect);
    return [
      Text(te ? 'ASKODOX చూస్తోంది · $_clock' : 'ASKODOX is watching · $_clock',
          key: const Key('askodoxClipLive'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      Text(w.movingNow ? (askodoxWords(te, 'కదలిక ఉంది', 'Movement now')) : (askodoxWords(te, 'ఇప్పుడు కదలిక లేదు', 'No movement now')), style: big),
      Text(
          w.aiLooked
              ? (te ? 'ఇప్పుడు ${w.peopleNow} మంది (ఎక్కువలో ఎక్కువ ${w.peopleMost})' : '${w.peopleNow} people now (most ${w.peopleMost})')
              : aiOn
                  ? (askodoxWords(te, 'మనుషుల్ని లెక్కపెడుతోంది…', 'Counting people…'))
                  : (askodoxWords(te, 'మనుషుల లెక్క AI ఇంకా రాలేదు; కదలిక చూస్తోంది', 'The people AI is not here yet; watching movement')),
          style: big),
      if (trips != null)
        Text(te ? 'దారి దాటినవి: లోపలికి ${trips.$1}, బయటకి ${trips.$2}' : 'Crossed the path: in ${trips.$1}, out ${trips.$2}',
            style: big),
    ];
  }

  Widget? _savedLine(bool te) => _saved + _notSaved > 0
      ? Text(
          _notSaved > 0
              ? (askodoxWords(te, 'వీడియో గ్యాలరీలో సేవ్ కాలేదు. ఈ ఫోన్‌లో ఆండ్రాయిడ్ 10 కావాలి.', 'The video was not saved to the gallery (Android 10 or newer is needed).'))
              : (askodoxWords(te, 'వీడియో మీ ఫోన్ గ్యాలరీలో సేవ్ అయింది ✓', 'Video saved in your phone\'s gallery ✓')),
          key: const Key('askodoxUnloadSaved'),
          style: TextStyle(fontWeight: FontWeight.w700, color: _notSaved > 0 ? AskodoxLook.warnText : AskodoxLook.good))
      : null;

  /// Any video (from camera eyes): the camera, then what ASKODOX reads; no trip / weight pad.
  List<Widget> _looking(bool te) => [
        Expanded(flex: 3, child: _view(te)),
        Expanded(
          flex: 2,
          child: ListView(key: const Key('askodoxClipPanel'), padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), children: [
            if (_recording)
              ..._liveLines(te)
            else if (_record == null)
              Text(
                  askodoxWords(te, 'రికార్డ్ నొక్కండి. ASKODOX చూస్తూ ఏం జరుగుతోందో ఇక్కడే చెప్తుంది. వీడియో మీ గ్యాలరీలోనే ఉంటుంది.', 'Tap record. ASKODOX tells you here what is happening as it watches. The video stays in your gallery.'),
                  key: const Key('askodoxClipHint'),
                  style: const TextStyle(fontSize: 16)),
            if (_aiGetting)
              Text(askodoxWords(te, 'మనుషుల్ని లెక్కపెట్టే AI తెచ్చుకుంటున్నాను (ఒక్కసారే)…', 'Getting the people AI (only once)…'),
                  style: TextStyle(color: AskodoxLook.muted)),
            if (_rushLine.isNotEmpty)
              Text(_rushLine,
                  key: const Key('askodoxClipRush'), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
            if (!_recording) ...[
              if (_savedLine(te) case final w?) w,
              if (_kindAsk(te) case final w?) w, // the one question first, what it saw under it
              if (_seen(te) case final w?) w,
            ],
          ]),
        ),
      ];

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
        child: Text(
            _noCamera
                ? (te
                    ? 'కెమెరా తెరవలేకపోయాను. సెట్టింగ్స్‌లో ASKODOX కి కెమెరా, మైక్ అనుమతి ఇవ్వండి.${_unloadOn ? ' లెక్క మాత్రం ఇక్కడే వేసుకోవచ్చు.' : ''}'
                    : 'The camera did not open. Allow the camera and the mic for ASKODOX in Settings.${_unloadOn ? ' You can still count here.' : ''}')
                : (askodoxWords(te, 'కెమెరా తెరుస్తున్నాను…', 'Opening the camera…')),
            key: const Key('askodoxUnloadNoCamera'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
    }
    final size = camera.value.previewSize;
    return Stack(fit: StackFit.expand, children: [
      ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(width: size?.height ?? 720, height: size?.width ?? 1280, child: CameraPreview(camera)),
        ),
      ),
      if (_recording && _watch != null)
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
                    : 'ASKODOX is watching${_watch!.movingNow ? ' · movement' : ''}${_watch!.peopleNow > 0 ? ' · ${_watch!.peopleNow} people' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      Positioned(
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
          label: Text(_recording ? (te ? 'రికార్డ్ అవుతోంది $_clock · ముగించు' : 'Recording $_clock · Stop') : (askodoxWords(te, 'లైవ్ రికార్డింగ్ మొదలుపెట్టు', 'Start recording')),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
        ),
      ),
    ]);
  }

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
                        : '${total.trips} trips · ${total.count} · ${askodoxYieldKg(total.grams)} kg',
                    key: const Key('askodoxUnloadTotal'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
              if (_trips.isNotEmpty)
                TextButton(
                    key: const Key('askodoxUnloadUndo'),
                    onPressed: () => setState(_trips.removeLast),
                    child: Text(askodoxWords(te, 'చివరిది తీసేయి', 'Undo last'))),
            ]),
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
            Text(te ? 'మొత్తం ${total.count} · ${askodoxYieldKg(total.grams)} కిలో' : '${total.count} in all · ${askodoxYieldKg(total.grams)} kg',
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            Text(te ? '${total.trips} ట్రిప్పులు' : '${total.trips} trips', style: TextStyle(color: AskodoxLook.muted)),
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
              Text(te ? '${askodoxYieldItemName(_item, te)}: కిలో ఎంతకి కొన్నారు?' : '${askodoxYieldItemName(_item, te)}: what did a kilo cost?',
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
                child: Text(askodoxWords(te, 'ఇంకా దింపాలి, వెనక్కి', 'More to unload, back'))),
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
          title: Text(_unloadOn ? (askodoxWords(te, 'సరుకు దింపడం · లైవ్', 'Unloading · live')) : (askodoxWords(te, 'నా ఫోన్ కెమెరా · లైవ్', 'My phone camera · live')),
              key: const Key('askodoxUnloadTitle'))),
      body: SafeArea(
          child: Column(children: _ending ? _ended(te, total) : (_unloadOn ? _counting(te, total) : _looking(te)))),
    );
  }
}
