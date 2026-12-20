import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Phase 3 F (design camera-eyes-3 F + V2 F): camera eyes keeps watching when its page is left. One per app process:
/// it holds the camera eyes page's state (runner, sources, lenses, reader, recorder, keep service, the 5 s watch timer)
/// while the person is on other pages; the page only listens when it is shown again. Watching stops only by the Stop
/// button, sign-out, or the keep service ending. Camera AI keeps its own rule (page in front only).
class AskodoxEyesSession {
  AskodoxEyesSession._();
  static final AskodoxEyesSession instance = AskodoxEyesSession._();

  /// The business whose camera eyes page state the app holds, and that state (private to eyes_camera_phone.dart).
  String? businessId;
  Object? hold;

  /// Watching now / this phone's own camera in use / paused for another camera screen / its page on the screen.
  bool running = false, ownCamera = false, paused = false, shown = false;

  /// When its page was left while watching (the Home line shows 10 s after that).
  DateTime? hiddenAt;

  /// Bumped on every change, for the page shown again and the Home line.
  final ValueNotifier<int> changes = ValueNotifier(0);

  Future<void> Function()? _stop, _pause, _resume;

  /// The page state for [id]: the one held when it is this business's or nothing runs; [make] otherwise. A page of
  /// another business while one watches gets a state of its own that is not held ([other] tells).
  T holdFor<T extends Object>(String id, T Function() make) {
    final cur = hold;
    if (cur is T && businessId == id) return cur;
    if (running) return make();
    businessId = id;
    final made = make();
    hold = made;
    return made;
  }

  /// The page was closed while not watching: nothing is held.
  void drop() {
    if (running) return;
    businessId = hold = null;
  }

  bool other(String id) => running && businessId != null && businessId != id;

  /// The page says how to stop, pause and resume the run it holds.
  void bind({
    required Future<void> Function() stop,
    required Future<void> Function() pause,
    required Future<void> Function() resume,
  }) {
    _stop = stop;
    _pause = pause;
    _resume = resume;
  }

  /// The watching state, from the page.
  void set({required bool running, required bool ownCamera}) {
    if (this.running == running && this.ownCamera == ownCamera) return;
    this.running = running;
    this.ownCamera = ownCamera;
    if (!running) {
      paused = false;
      hiddenAt = null;
    }
    changes.value++;
  }

  /// The page is on the screen (true) or was left (false).
  void showing(bool on, {DateTime? now}) {
    shown = on;
    hiddenAt = on || !running ? null : (now ?? DateTime.now());
    changes.value++;
  }

  /// Sign-out, or the person's Stop from somewhere else.
  Future<void> stop() async {
    final s = _stop;
    if (running && s != null) await s();
    set(running: false, ownCamera: false);
  }

  /// Another camera screen takes this phone's camera: its lenses close for a while; recorder / IP cameras / old
  /// phones keep going.
  Future<void> pauseOwn() async {
    if (!running || !ownCamera || paused) return;
    paused = true;
    changes.value++;
    await _pause?.call();
  }

  /// That screen closed: this phone's lenses open again.
  Future<void> resumeOwn() async {
    if (!paused) return;
    paused = false;
    changes.value++;
    if (running) await _resume?.call();
  }

  /// The Home line "కెమెరా కళ్ళు నడుస్తున్నాయి": watching, its page not shown for 10 s.
  bool homeLine(DateTime now) =>
      running && !shown && hiddenAt != null && now.difference(hiddenAt!) >= const Duration(seconds: 10);

  /// Tests only: forget everything.
  @visibleForTesting
  void reset() {
    businessId = hold = _stop = _pause = _resume = hiddenAt = null;
    running = ownCamera = paused = shown = false;
  }
}

/// Words of the camera claim ask (te / hi / en).
String askodoxCameraClaimWords(String lang) => switch (lang) {
      'te' => 'కెమెరా కళ్ళు ఈ ఫోన్ కెమెరా వాడుతున్నాయి. కాసేపు వాటిని పక్కన పెట్టి ఇది తీయనా?',
      'hi' => 'कैमरा आँखें इस फ़ोन का कैमरा इस्तेमाल कर रही हैं। थोड़ी देर रोककर यह खोलूँ?',
      _ => 'Camera eyes is using this phone camera. Pause it for a while and open this?',
    };

/// Every other screen that opens this phone's camera calls this first: when camera eyes holds the camera it asks
/// once; yes pauses camera eyes' own lenses (they open again on [askodoxCameraDone]), no keeps camera eyes and the
/// screen does not open its camera (false).
Future<bool> askodoxCameraClaim(BuildContext context) async {
  final s = AskodoxEyesSession.instance;
  if (!s.running || !s.ownCamera || s.paused) return true;
  // screens call this while they open (initState): ask after the frame
  await WidgetsBinding.instance.endOfFrame;
  if (!context.mounted) return false;
  final lang = Localizations.localeOf(context).languageCode;
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const ValueKey('askodoxCameraClaim'),
      content: Text(askodoxCameraClaimWords(lang)),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: Text(switch (lang) { 'te' => 'కాదు', 'hi' => 'नहीं', _ => 'No' })),
        FilledButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(switch (lang) { 'te' => 'అవును', 'hi' => 'हाँ', _ => 'Yes' })),
      ],
    ),
  );
  if (yes != true) return false;
  await s.pauseOwn();
  return true;
}

/// That screen let the camera go: camera eyes opens its lenses again.
void askodoxCameraDone() => unawaited(AskodoxEyesSession.instance.resumeOwn());

/// Words of the Home line (te / hi / en).
String askodoxEyesHomeWords(String lang) => switch (lang) {
      'te' => 'కెమెరా కళ్ళు నడుస్తున్నాయి',
      'hi' => 'कैमरा आँखें चल रही हैं',
      _ => 'Camera eyes is watching',
    };

/// Home: a small text chip while camera eyes watches and its page has not been shown for 10 s; a tap opens that page.
/// Nothing otherwise.
class AskodoxEyesHomeLine extends StatefulWidget {
  const AskodoxEyesHomeLine({super.key});

  @override
  State<AskodoxEyesHomeLine> createState() => _AskodoxEyesHomeLineState();
}

class _AskodoxEyesHomeLineState extends State<AskodoxEyesHomeLine> {
  final _s = AskodoxEyesSession.instance;
  Timer? _later;

  @override
  void initState() {
    super.initState();
    _s.changes.addListener(_changed);
    _plan();
  }

  @override
  void dispose() {
    _s.changes.removeListener(_changed);
    _later?.cancel();
    super.dispose();
  }

  void _changed() {
    _plan();
    if (mounted) setState(() {});
  }

  /// The line shows 10 s after the page was left: look again then.
  void _plan() {
    _later?.cancel();
    final at = _s.hiddenAt;
    if (!_s.running || _s.shown || at == null) return;
    final wait = const Duration(seconds: 10) - DateTime.now().difference(at);
    if (wait > Duration.zero) {
      _later = Timer(wait + const Duration(milliseconds: 50), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _s.businessId;
    if (id == null || !_s.homeLine(DateTime.now())) return const SizedBox.shrink();
    final lang = Localizations.localeOf(context).languageCode;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          key: const ValueKey('askodoxEyesHomeLine'),
          label: Text('${askodoxEyesHomeWords(lang)} ●'),
          onPressed: () => context.push('/pos/$id/camera-eyes'),
        ),
      ),
    );
  }
}
