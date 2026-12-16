import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

import '../../config/theme/askodox_look.dart';
import '../camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import '../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import 'yield_math.dart';
import 'yield_store.dart';

/// Owner 2026-12-16: "the old phone is an extra; I keep my OWN phone live while I unload the birds, and the recording is
/// saved on my phone". The phone's back camera records (with sound) while each trip's count and weight go in on the
/// page's own number pad; every part of the video is saved to the phone's gallery (Movies/ASKODOX), nothing is sent to
/// ASKODOX. At the end the trips become today's lot: only the rate is asked.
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
  const AskodoxUnloadLiveScreen({super.key, required this.businessId, this.item = ''});
  final String businessId;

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

  /// Read once: the last part is saved also while the page is closing.
  late final Future<bool> Function(String path, String name) _save;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    _save = ref.read(askodoxUnloadSaverProvider);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _part?.cancel();
    final camera = _camera;
    if (camera != null) unawaited(_closeCamera(camera, _save, _recording));
    unawaited(_screenOn(false));
    super.dispose();
  }

  /// Leaving the page in the middle: the part being recorded is still saved.
  static Future<void> _closeCamera(CameraController camera, Future<bool> Function(String, String) save, bool recording) async {
    try {
      if (recording) {
        final file = await camera.stopVideoRecording();
        if (await save(file.path, _name())) await File(file.path).delete();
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

  static String _name() {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'askodox-unload-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.mp4';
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
      // Clear enough to count the birds later, small enough for a long unloading (about 12 MB a minute).
      final camera = CameraController(back, ResolutionPreset.high, enableAudio: true, videoBitrate: 1600000);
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
      await camera.startVideoRecording();
      _took.start();
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _recording) setState(() {});
      });
      _part ??= Timer.periodic(askodoxUnloadPart, (_) => unawaited(_next()));
      if (mounted) setState(() => _recording = true);
    } catch (_) {
      if (mounted) _say(_te ? 'రికార్డింగ్ మొదలవ్వలేదు. మళ్ళీ నొక్కండి.' : 'Recording did not start. Tap again.');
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
    try {
      path = (await camera.stopVideoRecording()).path;
    } catch (_) {}
    _recording = false;
    if (again) {
      try {
        await camera.startVideoRecording();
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
    final ok = await _save(path, _name());
    if (ok) {
      try {
        await File(path).delete(); // it is in the gallery now; never two copies
      } catch (_) {}
    }
    if (mounted) setState(() => ok ? _saved++ : _notSaved++);
  }

  Future<void> _next() => _stop(again: true);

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
              Text(label, style: const TextStyle(fontSize: 14, color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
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
                    ? 'కెమెరా తెరవలేకపోయాను. సెట్టింగ్స్‌లో ASKODOX కి కెమెరా, మైక్ అనుమతి ఇవ్వండి. లెక్క మాత్రం ఇక్కడే వేసుకోవచ్చు.'
                    : 'The camera did not open. Allow the camera and the mic for ASKODOX in Settings. You can still count here.')
                : (te ? 'కెమెరా తెరుస్తున్నాను…' : 'Opening the camera…'),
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
          label: Text(_recording ? (te ? 'రికార్డ్ అవుతోంది $_clock · ఆపు' : 'Recording $_clock · Stop') : (te ? 'లైవ్ రికార్డింగ్ మొదలుపెట్టు' : 'Start recording'),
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
                    child: Text(te ? 'చివరిది తీసేయి' : 'Undo last')),
            ]),
            if (_saved + _notSaved > 0)
              Text(
                  _notSaved > 0
                      ? (te ? 'వీడియో గ్యాలరీలో సేవ్ కాలేదు. ఈ ఫోన్‌లో ఆండ్రాయిడ్ 10 కావాలి.' : 'The video was not saved to the gallery (Android 10 or newer is needed).')
                      : (te ? 'వీడియో మీ ఫోన్ గ్యాలరీలో సేవ్ అయింది ✓' : 'Video saved in your phone\'s gallery ✓'),
                  key: const Key('askodoxUnloadSaved'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: _notSaved > 0 ? AskodoxLook.warnText : AskodoxLook.good)),
            const SizedBox(height: 4),
            Row(children: [
              _box('askodoxUnloadCount', te ? 'ఈ ట్రిప్‌లో ఎన్ని' : 'Count this trip', _count, !_weighing, () => setState(() => _weighing = false)),
              const SizedBox(width: 8),
              _box('askodoxUnloadKg', te ? 'బరువు (కిలో)' : 'Weight (kg)', _kg, _weighing, () => setState(() => _weighing = true)),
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
                    child: Text(!_weighing && _tripGrams <= 0 ? (te ? 'బరువు' : 'Weight') : (te ? 'ట్రిప్ చేర్చు' : 'Add the trip'),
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
                  child: FittedBox(child: Text(te ? 'దింపడం అయింది' : 'All unloaded', style: const TextStyle(fontWeight: FontWeight.w900))),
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
            Text(te ? '${total.trips} ట్రిప్పులు' : '${total.trips} trips', style: const TextStyle(color: AskodoxLook.muted)),
            if (_item.isEmpty) ...[
              const SizedBox(height: 14),
              Text(te ? 'ఏం దింపారు?' : 'What was it?', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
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
              Text(te ? 'బరువు లేకుండా లెక్క వేయలేను. వెనక్కి వెళ్ళి బరువు రాయండి.' : 'It needs the weight. Go back and enter it.',
                  style: const TextStyle(fontSize: 16, color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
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
                child: Text(te ? 'సేవ్ చేయి' : 'Save', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
            ],
            const SizedBox(height: 10),
            TextButton(
                key: const Key('askodoxUnloadMore'),
                onPressed: () => setState(() => _ending = false),
                child: Text(te ? 'ఇంకా దింపాలి, వెనక్కి' : 'More to unload, back')),
          ]),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final total = askodoxUnloadTotal(_trips);
    return Scaffold(
      key: const Key('askodoxUnloadLive'),
      appBar: AskodoxAppBar(title: Text(te ? 'సరుకు దింపడం · లైవ్' : 'Unloading · live')),
      body: SafeArea(child: Column(children: _ending ? _ended(te, total) : _counting(te, total))),
    );
  }
}
