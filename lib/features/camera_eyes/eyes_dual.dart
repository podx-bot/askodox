import 'dart:async';

import 'package:camera/camera.dart' show CameraController;
import 'package:flutter/services.dart';

import 'eyes_source.dart';
import 'eyes_store.dart';

// Camera eyes: this phone's BACK (camera 0) and FRONT (camera 20) cameras together (owner 2026-12-11: "a phone has
// a front and a back camera; when needed can it record from both?" -> "yes, add it"). ASKODOX finds what the phone
// can do; nobody picks a mode:
//  - together: Android 11+ phones whose maker lists this back + front pair as able to stream at once (native
//    Camera2 in AskodoxEyesDual.kt, the plugin cannot open two cameras);
//  - turns: every other phone with a front camera: back 30 s, front 30 s through the camera plugin, a side that is
//    in the middle of an unloading / a weighing keeps the camera up to a minute more;
//  - back only: the phone is very hot (front paused until it cools).
// Hot or low battery moves together -> turns; back to together only after 10 cool minutes.
// Design: docs/designs/camera-eyes-dual/design_draft.md.

/// Prefs (this phone only): the two lenses' ids and picture sizes seen at setup, and when together last failed.
const askodoxEyesDualPrefs = 'askodox.eyes.dual.v1';

const askodoxEyesDualChannel = MethodChannel('com.askodox.app/eyes_dual');

/// How long each side keeps the camera when the phone takes turns.
const askodoxEyesTurnSlot = Duration(seconds: 30);

/// The most a busy side (an unloading, a weighing) may keep the camera past its slot.
const askodoxEyesTurnHoldMax = Duration(seconds: 60);

/// After a side opens, its light settles this long before any look counts.
const askodoxEyesSettle = Duration(milliseconds: 1200);

/// What the phone can do, from the native side. Old builds (a Dart patch on an app without the native part) have
/// no channel: that reads as "no front camera", so nothing about the front camera is shown.
class AskodoxEyesDualSupport {
  const AskodoxEyesDualSupport(
      {this.sdk = 0, this.backIds = const [], this.frontIds = const [], this.pairs = const []});

  static const none = AskodoxEyesDualSupport();

  final int sdk;
  final List<String> backIds, frontIds;
  final List<List<String>> pairs;

  bool get hasFront => frontIds.isNotEmpty;

  /// The maker lists this exact back + front pair as able to stream at the same time.
  bool togetherFor(String backId, String frontId) =>
      sdk >= 30 && pairs.any((p) => p.contains(backId) && p.contains(frontId));

  /// Some back + front pair can stream together (before the lens ids are known).
  bool get anyTogether => sdk >= 30 && pairs.any((p) => p.any(backIds.contains) && p.any(frontIds.contains));

  static AskodoxEyesDualSupport parse(Object? raw) {
    if (raw is! Map) return none;
    final back = <String>[], front = <String>[];
    for (final c in (raw['cameras'] is List ? raw['cameras'] as List : const [])) {
      if (c is! Map) continue;
      if (c['front'] == true) front.add('${c['id']}');
      if (c['back'] == true) back.add('${c['id']}');
    }
    return AskodoxEyesDualSupport(
      sdk: int.tryParse('${raw['sdk']}') ?? 0,
      backIds: back,
      frontIds: front,
      pairs: [
        for (final p in (raw['pairs'] is List ? raw['pairs'] as List : const []))
          if (p is List) [for (final id in p) '$id']
      ],
    );
  }
}

Future<AskodoxEyesDualSupport> askodoxEyesDualSupport({MethodChannel channel = askodoxEyesDualChannel}) async {
  try {
    return AskodoxEyesDualSupport.parse(await channel.invokeMethod<Object?>('support'));
  } on MissingPluginException {
    return AskodoxEyesDualSupport.none;
  } catch (_) {
    return AskodoxEyesDualSupport.none;
  }
}

enum AskodoxEyesDualMode { together, turns, backOnly, frontOnly }

/// 0 = fine, 1 = hot (take turns), 2 = very hot (front paused). Android's own heat level when the phone gives it
/// (Android 10+), else the battery's temperature.
int askodoxEyesHeat(Map<String, Object?> health) {
  final t = int.tryParse('${health['thermalStatus']}');
  if (t != null) return t >= 4 ? 2 : (t >= 3 ? 1 : 0);
  final c = double.tryParse('${health['batteryTempC']}');
  if (c == null) return 0;
  return c >= 45 ? 2 : (c >= 42 ? 1 : 0);
}

/// Cool enough to go back to both at once.
bool askodoxEyesCool(Map<String, Object?> health) {
  final t = int.tryParse('${health['thermalStatus']}');
  if (t != null) return t <= 1;
  final c = double.tryParse('${health['batteryTempC']}');
  return c == null || c < 40;
}

bool askodoxEyesLowBattery(Map<String, Object?> health) {
  if (health['charging'] == true) return false;
  final p = int.tryParse('${health['batteryPercent']}');
  return p != null && p < 25;
}

/// Which mode the phone should run in now. [together] = this phone can stream both at once (and it has not
/// failed lately); [inMode] = how long [current] has run. Pure, so the heat / battery rules are tested.
AskodoxEyesDualMode askodoxEyesDualMode({
  required bool useBack,
  required bool together,
  required Map<String, Object?> health,
  required AskodoxEyesDualMode current,
  required Duration inMode,
  bool lowMemory = false,
}) {
  if (!useBack) return AskodoxEyesDualMode.frontOnly;
  final heat = askodoxEyesHeat(health);
  if (heat >= 2) return AskodoxEyesDualMode.backOnly;
  if (heat == 1 || !together || lowMemory || askodoxEyesLowBattery(health)) return AskodoxEyesDualMode.turns;
  if (current == AskodoxEyesDualMode.together) return AskodoxEyesDualMode.together;
  // coming back up from turns / back only: only after 10 cool minutes, charging or well charged
  final p = int.tryParse('${health['batteryPercent']}') ?? 0;
  final ok =
      inMode >= const Duration(minutes: 10) && askodoxEyesCool(health) && (health['charging'] == true || p >= 40);
  if (ok) return AskodoxEyesDualMode.together;
  return current == AskodoxEyesDualMode.backOnly ? AskodoxEyesDualMode.turns : current;
}

/// Taking turns: which side has the camera. Each side gets [slot]; a side that is busy (unloading, weighing) keeps
/// it up to [holdMax] more; after a hold the other side still gets its full slot.
class AskodoxEyesTurns {
  AskodoxEyesTurns({this.slot = askodoxEyesTurnSlot, this.holdMax = askodoxEyesTurnHoldMax});
  final Duration slot, holdMax;
  bool front = false;
  DateTime? _since;

  /// The side that should have the camera at [now]; [busy] = is that side in the middle of something.
  bool next(DateTime now, bool Function(bool front) busy) {
    final since = _since ??= now;
    final had = now.difference(since);
    if (had < slot) return front;
    if (had < slot + holdMax && busy(front)) return front;
    front = !front;
    _since = now;
    return front;
  }
}

/// One side of the native together mode: frames pulled from AskodoxEyesDual.kt when a look needs one.
class _NativeSide implements AskodoxEyesLens {
  _NativeSide(this.owner, this.name);
  final AskodoxEyesDualPhone owner;
  final String name;
  DateTime? openedAt;
  String? error;

  @override
  bool get ready => openedAt != null && error == null;

  @override
  int get generation => owner._gens[name == 'front'] ?? 0;

  Future<Map?> _frame({bool uv = false}) async {
    final at = openedAt;
    if (at == null || error != null) return null;
    if (owner._clock().difference(at) < askodoxEyesSettle) return null;
    try {
      final raw = await owner.channel.invokeMethod<Map>('frame', {'side': name, 'uv': uv});
      if (raw == null) return null;
      if (raw['error'] != null) {
        error = '${raw['error']}';
        return null;
      }
      // an old frame (the camera stopped giving new ones) is never used: it would read as a steady weighing
      if ((int.tryParse('${raw['ageMs']}') ?? 99999) > 2000) return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  static int _i(Map f, String k) => int.tryParse('${f[k]}') ?? 0;

  @override
  Future<List<int>?> look(int outW, int outH) async {
    final f = await _frame();
    final y = f?['y'];
    if (f == null || y is! Uint8List) return null;
    return askodoxEyesYToGrey(y, _i(f, 'w'), _i(f, 'h'), _i(f, 'stride'), outW, outH, rotate: _i(f, 'rotate'));
  }

  @override
  Future<List<int>?> picture({bool sub = true}) async {
    final f = await _frame();
    final y = f?['y'];
    if (f == null || y is! Uint8List) return null;
    return askodoxEyesFrameGreyJpeg(y, _i(f, 'w'), _i(f, 'h'), _i(f, 'stride'), _i(f, 'rotate'), sub: sub);
  }

  @override
  Future<List<int>?> colorPicture({int outW = 320}) async {
    final f = await _frame(uv: true);
    final y = f?['y'], u = f?['u'], v = f?['v'];
    if (f == null || y is! Uint8List) return null;
    if (u is! Uint8List || v is! Uint8List) {
      return askodoxEyesFrameGreyJpeg(y, _i(f, 'w'), _i(f, 'h'), _i(f, 'stride'), _i(f, 'rotate'));
    }
    return askodoxEyesFrameColorJpeg(
        y, u, v, _i(f, 'w'), _i(f, 'h'), _i(f, 'stride'), _i(f, 'uvStride'), _i(f, 'uvStep'), _i(f, 'rotate'),
        outW: outW);
  }
}

/// The lens the runner holds for one side: it always points at whatever gives that side's pictures now (the
/// together mode, or the plugin camera while that side has its turn), and gives nothing while the side is off.
class _SideLens implements AskodoxEyesLens {
  _SideLens(this.owner, this.front);
  final AskodoxEyesDualPhone owner;
  final bool front;

  AskodoxEyesLens? get _now => owner._lensFor(front);

  @override
  bool get ready => _now?.ready ?? false;

  @override
  int get generation => owner._gens[front] ?? 0;

  @override
  Future<List<int>?> look(int outW, int outH) async => await _now?.look(outW, outH);

  @override
  Future<List<int>?> picture({bool sub = true}) async => await _now?.picture(sub: sub);

  @override
  Future<List<int>?> colorPicture({int outW = 320}) async => await _now?.colorPicture(outW: outW);
}

/// A lens id and the picture size the plugin gave for it at setup.
typedef AskodoxEyesLensShape = ({String id, int w, int h});

/// This phone's two cameras while camera eyes runs.
class AskodoxEyesDualPhone {
  AskodoxEyesDualPhone({
    required this.useBack,
    required this.support,
    this.backShape,
    this.frontShape,
    this.lowMemory = false,
    this.togetherFailedAt,
    this.health,
    this.busy,
    this.onTogetherFailed,
    this.onChange,
    this.channel = askodoxEyesDualChannel,
    AskodoxEyesPhoneCamera Function(bool front)? plugin,
    DateTime Function()? clock,
  })  : _plugin = plugin ??
            ((front) => AskodoxEyesPhoneCamera(lowMemory: lowMemory, front: front, settle: askodoxEyesSettle)),
        _clock = clock ?? DateTime.now;

  /// Camera 0 is on (false = the front camera alone).
  final bool useBack;
  final AskodoxEyesDualSupport support;
  final AskodoxEyesLensShape? backShape, frontShape;
  final bool lowMemory;

  /// Together failed on this phone at this time: not tried again for 7 days.
  final DateTime? togetherFailedAt;
  final Future<Map<String, Object?>> Function()? health;

  /// Is camera [cam] in the middle of something (unloading, weighing)? From the runner.
  final bool Function(int cam)? busy;
  final void Function()? onTogetherFailed;

  /// The mode changed (for the run card).
  final void Function()? onChange;
  final MethodChannel channel;
  final AskodoxEyesPhoneCamera Function(bool front) _plugin;
  final DateTime Function() _clock;

  AskodoxEyesDualMode mode = AskodoxEyesDualMode.turns;
  DateTime _modeSince = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<bool, int> _gens = {false: 0, true: 0};
  late final _NativeSide _nBack = _NativeSide(this, 'back'), _nFront = _NativeSide(this, 'front');
  late final AskodoxEyesLens back = _SideLens(this, false), front = _SideLens(this, true);
  AskodoxEyesPhoneCamera? _cam; // the plugin camera that has the turn (one at a time)
  bool _camFront = false, _native = false, _switching = false, _failedTogether = false;
  AskodoxEyesTurns _turns = AskodoxEyesTurns();
  Timer? _tick, _minute;
  DateTime? _noFrameSince;

  /// Why the mode is lower than together, for the run card: '' / 'hot' / 'battery'.
  String reason = '';

  /// The plugin camera on screen now (for the run card's small preview); null while both run at once natively.
  CameraController? get controller => _native || _switching ? null : _cam?.controller;

  bool get _canTogether {
    final b = backShape, f = frontShape;
    if (b == null || f == null || _failedTogether) return false;
    final failed = togetherFailedAt;
    if (failed != null && _clock().difference(failed) < const Duration(days: 7)) return false;
    return support.togetherFor(b.id, f.id);
  }

  AskodoxEyesLens? _lensFor(bool front) {
    if (_native) return front ? _nFront : _nBack;
    final c = _cam;
    if (c == null || _switching || _camFront != front) return null;
    return c;
  }

  Future<Map<String, Object?>> _health() async {
    try {
      return await (health?.call() ?? Future.value(const <String, Object?>{}));
    } catch (_) {
      return const {};
    }
  }

  Future<bool> start() async {
    final h = await _health();
    final want = askodoxEyesDualMode(
        useBack: useBack,
        together: _canTogether,
        health: h,
        current: AskodoxEyesDualMode.together,
        inMode: Duration.zero,
        lowMemory: lowMemory);
    final ok = await _apply(want, h);
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => unawaited(tickTurns()));
    _minute ??= Timer.periodic(const Duration(minutes: 1), (_) => unawaited(minute()));
    return ok;
  }

  Future<bool> _apply(AskodoxEyesDualMode want, Map<String, Object?> h) async {
    final heat = askodoxEyesHeat(h);
    reason = want == AskodoxEyesDualMode.together || want == AskodoxEyesDualMode.frontOnly
        ? ''
        : (heat > 0 ? 'hot' : (askodoxEyesLowBattery(h) ? 'battery' : ''));
    if (want == mode && (_native || _cam != null)) return true;
    var ok = true;
    if (want == AskodoxEyesDualMode.together) {
      await _closePlugin();
      ok = await _openNative();
      if (!ok) {
        _failedTogether = true;
        onTogetherFailed?.call();
        want = AskodoxEyesDualMode.turns;
      }
    }
    if (want != AskodoxEyesDualMode.together) {
      await _closeNative();
      final side = want == AskodoxEyesDualMode.frontOnly;
      _turns = AskodoxEyesTurns()..front = side;
      ok = await _openPlugin(side);
    }
    if (mode != want) {
      mode = want;
      _modeSince = _clock();
      onChange?.call();
    }
    return ok;
  }

  Future<bool> _openNative() async {
    final b = backShape!, f = frontShape!;
    try {
      final out = await channel.invokeMethod<Map>('open', {
        'sides': [
          {'side': 'back', 'id': b.id, 'w': b.w, 'h': b.h},
          {'side': 'front', 'id': f.id, 'w': f.w, 'h': f.h},
        ]
      });
      if (out?['ok'] != true) return false;
    } catch (_) {
      return false;
    }
    final now = _clock();
    _nBack
      ..openedAt = now
      ..error = null;
    _nFront
      ..openedAt = now
      ..error = null;
    _gens[false] = _gens[false]! + 1;
    _gens[true] = _gens[true]! + 1;
    _native = true;
    // both must give a picture within 5 s, else this phone takes turns
    final until = now.add(const Duration(seconds: 5));
    while (_clock().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (await _nBack.look(8, 6) != null && await _nFront.look(8, 6) != null) return true;
    }
    await _closeNative();
    return false;
  }

  Future<void> _closeNative() async {
    if (!_native) return;
    _native = false;
    _nBack.openedAt = _nFront.openedAt = null;
    try {
      await channel.invokeMethod('close');
    } catch (_) {}
  }

  Future<bool> _openPlugin(bool front) async {
    _switching = true;
    try {
      await _closePlugin();
      final cam = _plugin(front);
      _camFront = front;
      final ok = await cam.start();
      if (!ok) return false;
      _cam = cam;
      _gens[front] = _gens[front]! + 1;
      _noFrameSince = null;
      return true;
    } finally {
      _switching = false;
    }
  }

  Future<void> _closePlugin() async {
    final c = _cam;
    _cam = null;
    await c?.stop();
  }

  /// Once a second: in turns mode, give the camera to the other side when its slot is over. Public for tests.
  Future<void> tickTurns() async {
    if (mode != AskodoxEyesDualMode.turns || _switching) return;
    final want =
        _turns.next(_clock(), (front) => busy?.call(front ? askodoxEyesFrontCam : askodoxEyesPhoneCam) ?? false);
    if (want != _camFront || _cam == null) await _openPlugin(want);
  }

  /// Once a minute: heat / battery may change the mode; a side that stopped giving pictures (another app took the
  /// camera, the app was in the background) is opened again. Public for tests.
  Future<void> minute() async {
    final h = await _health();
    var want = askodoxEyesDualMode(
        useBack: useBack,
        together: _canTogether,
        health: h,
        current: mode,
        inMode: _clock().difference(_modeSince),
        lowMemory: lowMemory);
    if (_native && (_nBack.error != null || _nFront.error != null)) {
      // a side errored while together (another app took the camera, the app went to the background): open
      // together once more below; if that fails too, this phone takes turns
      await _closeNative();
      mode = AskodoxEyesDualMode.turns;
      _modeSince = _clock();
    }
    final cam = _cam;
    if (!_native && cam != null && !cam.ready) {
      // the plugin side stopped giving pictures: open it again after 30 s
      _noFrameSince ??= _clock();
      if (_clock().difference(_noFrameSince!) >= const Duration(seconds: 30)) await _openPlugin(_camFront);
    } else {
      _noFrameSince = null;
    }
    if (!_native && _cam == null && !_switching && want != AskodoxEyesDualMode.together) {
      await _openPlugin(want == AskodoxEyesDualMode.frontOnly || (want == AskodoxEyesDualMode.turns && _camFront));
    }
    await _apply(want, h);
  }

  /// One line for the run card, in the person's language.
  String line(bool te) {
    final base = switch (mode) {
      AskodoxEyesDualMode.together => te ? 'వెనుక + ముందు కెమెరా: ఒకేసారి' : 'Back + front camera: both at once',
      AskodoxEyesDualMode.turns => te
          ? 'వెనుక + ముందు కెమెరా: ${askodoxEyesTurnSlot.inSeconds} సెకన్లకు ఒకసారి మార్చి మార్చి'
          : 'Back + front camera: taking turns every ${askodoxEyesTurnSlot.inSeconds} s',
      AskodoxEyesDualMode.backOnly => te
          ? 'ఫోన్ బాగా వేడెక్కింది: ముందు కెమెరా ఆపాను, చల్లబడ్డాక మళ్ళీ'
          : 'The phone is very hot: front camera paused until it cools',
      AskodoxEyesDualMode.frontOnly => te ? 'ముందు కెమెరా మాత్రమే' : 'Front camera only',
    };
    final why = switch (reason) {
      'hot' when mode == AskodoxEyesDualMode.turns => te ? ' (ఫోన్ వేడిగా ఉంది)' : ' (the phone is warm)',
      'battery' => te ? ' (బ్యాటరీ తక్కువ, ఛార్జర్ పెట్టండి)' : ' (battery low, plug in the charger)',
      _ => '',
    };
    return '$base$why';
  }

  Future<void> stop() async {
    _tick?.cancel();
    _minute?.cancel();
    _tick = _minute = null;
    await _closeNative();
    await _closePlugin();
  }
}

/// Which plan place the front camera takes by default: the one a phone in the middle of the shop most likely sees
/// on its screen side (the counter, the selling scale, the cash drawer ...), from the places THIS shop's plan has.
String askodoxEyesFrontPlace(List<String> places, {String? backPlace}) {
  // the cash drawer is left out: it is watched only on the owner's own yes (plan opt_in)
  const order = ['counter_scale', 'counter', 'queue', 'table', 'chair', 'bay', 'floor', 'kitchen', 'cut'];
  for (final p in order) {
    if (places.contains(p) && p != backPlace) return p;
  }
  bool open(String p) => p != 'drawer' && p != 'staff' && p != 'night';
  return places.firstWhere((p) => p != backPlace && open(p), orElse: () => places.firstWhere(open, orElse: () => 'door'));
}
