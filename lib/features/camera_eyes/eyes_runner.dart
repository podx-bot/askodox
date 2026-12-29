import 'dart:async';
import 'dart:convert';

import '../shop_cameras/shop_cameras_logic.dart';
import 'eyes_budget.dart';
import 'eyes_counter.dart';
import 'eyes_crypto.dart';
import 'eyes_logic.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import '../../core/i18n/app_words.dart';

// Camera eyes: the loop on the CAMERA PHONE (the screen stays on while it runs, the phone on its charger).
// By day it counts trips across each camera's line, people in a zone, and reads the scale while goods are unloaded.
// By night it watches for movement and asks the server for ONE alarm on the owner's phone.
// Only sealed boxes of numbers leave the phone (and, rarely, one small crop of the scale digits).

/// Everything the runner needs from outside, so tests can stand in for the DVR, the reader and the server.
class AskodoxEyesRunnerIo {
  const AskodoxEyesRunnerIo({
    required this.picture,
    required this.grey,
    required this.readDisplay,
    required this.crop,
    required this.ask,
    required this.putBox,
    required this.alert,
    required this.alive,
    required this.savePhone,
    this.look,
    this.table,
    this.generation,
    this.holdBack,
    this.motionAt,
    this.ptzHome,
    this.people,
    this.crowd,
    this.counterSee,
  });

  /// Counter camera (design counter-camera, binding 14): ONE picture of camera [cam] -> PIN pad [mask] pixelated, faces
  /// blurred, cut to [box] -> the server asks the shop "బిల్లు వేయనా?". [seq] stays the same when the same picture is
  /// tried again. Returns 'seen', 'none' (nothing to bill), 'stopped' (off / stopped today: no more pictures today)
  /// or 'fail' (no net / not safe to send).
  /// [crossed] = board 11: things counted crossing the counter's line since the last picture (0 = not counted).
  final Future<String> Function(int cam, AskodoxEyesBox box, AskodoxEyesBox? mask, int seq, int crossed)? counterSee;

  /// Phase 3 E: turn a moving (PTZ) camera back to its saved ASKODOX place; true when the camera said done.
  final Future<bool> Function(int cam)? ptzHome;

  /// Phase 3 G: how many people the on-phone AI sees inside [box] of camera [cam] now; null = no AI here.
  final Future<int?> Function(int cam, AskodoxEyesBox box)? people;

  /// Crowd counting (owner 2026-12-20, his choice per phone): the people the on-phone AI sees on camera [cam]'s whole
  /// view now, looked at piece by piece (boxes 0..1). Null function = off on this phone; a null answer = not now
  /// (no AI file, warm phone, low battery, no picture): the line counts from movement as before.
  final Future<List<AskodoxEyesBox>?> Function(int cam)? crowd;

  /// Phase 3: when a recorder / IP camera itself last reported movement (ONVIF events); null = not known. Used only
  /// to look at that camera sooner (and at night on the next tick).
  final DateTime? Function(int cam)? motionAt;

  /// Camera AI (owner 2026-12-11, design camera-ai-modes 7): just before a night alarm rings, a few looks with the
  /// on-phone AI. True = in good light it saw only a cat / dog / bird, no person: this alarm is held back. Null /
  /// false / any failure = the alarm rings exactly as before.
  final Future<bool> Function(int cam)? holdBack;

  /// How many times a phone camera has been (re)opened (taking turns between back and front): when it changes,
  /// the runner forgets that camera's tracks and night baseline. Null / 0 for cameras that never reopen.
  final int Function(int cam)? generation;

  /// Phase 2: the camera marks a table taken ([sat] true) or free again. Returns true when the server took it.
  final Future<bool> Function(String tableId, bool sat)? table;

  /// Optional fast path: a grey grid straight from the camera (the phone's own camera), skipping the JPEG.
  /// Returns null when this camera has no fast path (a DVR channel); then [picture] + [grey] are used.
  final Future<List<int>?> Function(int cam, int w, int h)? look;

  /// One JPEG of camera [cam]; [sub] = the small fast stream.
  final Future<List<int>?> Function(int cam, {bool sub}) picture;
  final Future<List<int>?> Function(List<int> jpeg, int w, int h) grey;
  final Future<double?> Function(List<int> jpeg, AskodoxEyesBox box, int decimals) readDisplay;

  /// Small base64 JPEG of the display box, for the AI's one look.
  final String? Function(List<int> jpeg, AskodoxEyesBox box) crop;
  final Future<double?> Function(String base64Jpeg, int decimals) ask;

  /// [hint] = which fixed words the owner's tray shows (server list: arrival, practice, offline, day_report,
  /// counter_wait); [news] without a hint = the phase 1 hourly line.
  final Future<bool> Function(String box, {bool news, String? hint}) putBox;
  final Future<void> Function(String camName) alert;

  /// Returns the server's time (to keep the phone's clock honest), or null.
  final Future<DateTime?> Function(String? guardFrom, String? guardTo) alive;
  final Future<void> Function(AskodoxEyesPhone phone) savePhone;
}

class _SpotState {
  _SpotState(this.cam, this.spot, {required double maxKg})
      : watch = spot.dwell ? AskodoxEyesSpotWatch(spot) : null,
        unload = spot.scale && !spot.sales ? AskodoxEyesScale(decimals: spot.decimals) : null,
        sale = spot.sales ? AskodoxEyesSaleScale(decimals: spot.decimals, maxKg: maxKg) : null,
        table = spot.place == 'table' && spot.tableId.isNotEmpty ? AskodoxEyesTableRule() : null,
        handover = spot.place == 'counter_bill' ? AskodoxCounterHandover() : null,
        moving = spot.place == 'counter_bill' ? AskodoxCounterMoving() : null;
  final AskodoxEyesCam cam;
  final AskodoxEyesSpot spot;
  final AskodoxEyesSpotWatch? watch;
  final AskodoxEyesScale? unload;
  final AskodoxEyesSaleScale? sale;
  final AskodoxEyesTableRule? table;
  final AskodoxCounterHandover? handover;
  final AskodoxCounterMoving? moving;

  /// Board 11: the count that went with the picture being sent now (kept for a retry with the same seq).
  int counterCrossed = 0;
  final day = AskodoxEyesSpotDay();

  /// Counter camera: the picture being sent now, and the seq of one that could not be sent (tried again).
  bool counterBusy = false;
  int? counterSeq;
  DateTime? lastMove, lastOcr, peopleAt;
  bool paused = false;
  int saleIx = -1;

  String get key => '${cam.label(false)}#${spot.id}';
}

class _CamState {
  _CamState(this.cam, {double maxKg = 50})
      : tracker = cam.line == null ? null : AskodoxEyesTracker(cam.line!),
        spots = [
          for (final s in cam.allSpots)
            if (s.on) _SpotState(cam, s, maxKg: maxKg)
        ];
  final AskodoxEyesCam cam;
  final AskodoxEyesTracker? tracker;
  final List<_SpotState> spots;
  final sight = AskodoxEyesSight();
  bool sightTold = false; // the owner heard it: he also hears when it sees again
  DateTime? nextSight;
  final guard = AskodoxEyesNightGuard(threshold: askodoxMotionThreshold, w: askodoxMotionW);
  List<double>? background;
  int gen = 0;
  int zoneMax = 0;
  DateTime? lastCross;
  DateTime? nextNight;

  /// Crowd counting: whether the line is fed from the AI's people (true) or from movement (false), and when the AI
  /// last saw anyone. A change of feed starts the line's tracks afresh (one person is never two tracks).
  bool lineFromAi = false;
  DateTime? crowdSeen;

  /// Phase 3: the last look that saw anything move (blobs), for the camera priority boost.
  DateTime? lastMove;

  /// Phase 3 E: the night guard's last look (device clock: compared with the camera's own movement events).
  DateTime? nightLooked;

  /// Phase 3 E, a camera that turns: since when its whole picture is different, when it was last turned back (looks
  /// wait 6 s for it to settle), the returns in the last hour, and "auto-return off for this run".
  DateTime? turnedSince, settleUntil;
  final returns = <DateTime>[];
  bool ptzOff = false, ptzAsked = false;
}

String _wall(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}'
    'T${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

String _day(DateTime ist) => _wall(ist).substring(0, 10);

/// How many old phones the main phone looks at on one tick: 2 on a small (2 GB) phone, 4 otherwise. More phones
/// than that take turns, so each one is still looked at about every second or two.
int askodoxEyesHelperBatch(int liveCams) => liveCams <= 1 ? 2 : 4;

class AskodoxEyesRunner {
  AskodoxEyesRunner({
    required this.businessId,
    required this.phone,
    required this.keyB64,
    required this.nightFrom,
    required this.nightTo,
    required this.io,
    DateTime Function()? clock,
    this.onNote,
    this.meat = true,
    this.peopleGap = const Duration(seconds: 2),
  }) : _clock = clock ?? DateTime.now {
    final day = [
      for (final c in phone.cams)
        if (c.on && (c.line != null || c.allSpots.isNotEmpty)) c
    ];
    // This phone's own camera is looked at on every tick. Old phones shrink their own picture before sending it, so
    // a few are cheap: up to [askodoxEyesHelperBatch] of them every tick, and when more join (no limit, owner
    // 2026-12-11) they take turns. DVR channels are decoded here, so the phone's memory caps them.
    final max = phone.scaleMaxKg;
    _fast = [
      for (final c in day)
        if (askodoxEyesIsOwnPhone(c.no)) _CamState(c, maxKg: max)
    ];
    _helpers = [
      for (final c in day)
        if (askodoxEyesIsHelper(c.no)) _CamState(c, maxKg: max)
    ];
    _helperBatch = askodoxEyesHelperBatch(phone.liveCams);
    // Phase 3 (design camera-eyes-3 A): EVERY recorder / IP camera joins the pool (before: only the first 1 / 2 / 4,
    // the rest were never looked at); one of them per tick, the important places more often.
    _live = [
      for (final c in day.where((c) => !askodoxEyesIsOwnPhone(c.no) && !askodoxEyesIsHelper(c.no)))
        _CamState(c, maxKg: max)
    ];
    _budget = AskodoxEyesBudget({for (final c in _live) c.cam.no: askodoxEyesCamWeight(c.cam)});
    _night = [
      for (final c in phone.cams)
        if (c.on && c.night) _CamState(c)
    ];
    final looked = {for (final c in day) c.no};
    _onlyNight = [
      for (final c in _night)
        if (!looked.contains(c.cam.no)) c
    ];
    // a sale's spot number in the sales box = its place in phone.saleSpots (every camera, in order)
    final sales = [
      for (final c in phone.cams)
        for (final s in c.allSpots)
          if (s.sales) (c.no, s.id)
    ];
    for (final sp in _spots) {
      sp.saleIx = sales.indexOf((sp.cam.no, sp.spot.id));
    }
  }

  Iterable<_SpotState> get _spots => [
        for (final c in [..._fast, ..._helpers, ..._live]) ...c.spots
      ];

  final String businessId, keyB64, nightFrom, nightTo;
  AskodoxEyesPhone phone;
  final AskodoxEyesRunnerIo io;
  final DateTime Function() _clock;
  final void Function(String te, String en)? onNote;

  /// A meat / fish shop (plan kind 'meat_fish'): its stock weighings turn into yield lots. Elsewhere a weighing is
  /// stock only during a busy unloading (see [askodoxEyesIsArrival]).
  final bool meat;

  late final List<_CamState> _fast, _helpers, _live, _night, _onlyNight;

  /// Phase 3 G: the shortest time between two on-phone AI people counts on this phone (5 s on 2 GB phones).
  final Duration peopleGap;
  DateTime? _peopleAt;
  late final int _helperBatch;
  late final AskodoxEyesBudget _budget;
  AskodoxEyesArrival? _arrival;
  final _unloadAt = <DateTime>[];
  final _dayWatch = AskodoxEyesDayWatch();
  String _statsDay = '', _reportSent = '';
  int _doorIn = 0, _salesN = 0, _salesG = 0, _trips = 0;
  /// Camera trial (owner 2026-12-18): the day's numbers per hour (0-23, phone time) for the report's graph.
  final _hDoor = List<int>.filled(24, 0), _hVisits = List<int>.filled(24, 0), _hPeak = List<int>.filled(24, 0);
  DateTime? _lastSales, _lastNudge;
  Duration _offset = Duration.zero;
  int _helperTurn = 0, _unread = 0;
  DateTime? _lastAsk, _lastAlive, _lastCounts;
  bool _countsChanged = false, _wasNight = false, _busy = false;
  final _queue = <(String, bool, String?)>[];
  Timer? _timer;

  /// Day totals per camera name: {place, in, out, zone}.
  final Map<String, Map<String, Object?>> today = {};
  String _today = '';

  bool get running => _timer != null;
  DateTime get ist => askodoxEyesIst(_clock(), _offset);
  bool get practiceNight => phone.practiceDone.isEmpty;

  void start() {
    _timer ??= Timer.periodic(const Duration(milliseconds: 600), (_) => tick());
    unawaited(tick());
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    final now = ist;
    for (final sp in _spots) {
      final s = sp.sale?.flush();
      if (s != null) await _sale(sp, s, now);
    }
    await _closeArrival(force: true);
    await _sendCounts(force: true);
    await _sendSales(force: true);
    await _keepReferences();
  }

  /// The spots' empty pictures follow the day light; keep them so the next start begins from today's light.
  Future<void> _keepReferences() async {
    final refs = {
      for (final sp in _spots)
        if (sp.watch?.reference case final r?) (sp.cam.no, sp.spot.id): r
    };
    if (refs.isEmpty) return;
    phone = phone.copyWith(cams: [
      for (final c in phone.cams)
        c.spots.isEmpty
            ? c
            : c.copyWith(spots: [
                for (final s in c.spots)
                  if (refs[(c.no, s.id)] case final r?) s.copyWith(ref: r) else s
              ])
    ]);
    await io.savePhone(phone);
  }

  /// One step of the loop. Public for tests.
  Future<void> tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final now = ist;
      if (_lastAlive == null || now.difference(_lastAlive!) >= const Duration(minutes: 2)) await _alive(now);
      final night = askodoxEyesInNight(nightFrom, nightTo, now);
      if (_wasNight && !night && practiceNight) {
        phone = phone.copyWith(practiceDone: askodoxEyesNightDay(now.subtract(const Duration(hours: 8))));
        await io.savePhone(phone);
      }
      _wasNight = night;
      if (night) await _nightLook(now);
      final helpers = _helpers.length <= _helperBatch
          ? _helpers
          : [for (var i = 0; i < _helperBatch; i++) _helpers[(_helperTurn + i) % _helpers.length]];
      if (_helpers.length > _helperBatch) _helperTurn = (_helperTurn + _helperBatch) % _helpers.length;
      final quick = [..._fast, ...helpers];
      if (quick.isNotEmpty) await Future.wait([for (final c in quick) _dayLook(c, now)]);
      if (_live.isNotEmpty) await _poolLook(now);
      if (!night) await _sightLook(now);
      await _closeArrival();
      await _dayEnd(now);
      await _nudge(now);
      await _sendCounts();
      await _flush();
      await _sendSales();
    } finally {
      _busy = false;
    }
  }

  Future<void> _alive(DateTime now) async {
    _lastAlive = now;
    final w = askodoxEyesNightWindow(nightFrom, nightTo, now);
    final server = await io.alive(
        _night.isEmpty || w == null ? null : _wall(w.$1), _night.isEmpty || w == null ? null : _wall(w.$2));
    if (server != null) _offset = server.toUtc().difference(_clock().toUtc());
  }

  /// A phone side that was just reopened starts fresh: no old tracks, no old night baseline.
  void _fresh(_CamState c) {
    final g = io.generation?.call(c.cam.no) ?? 0;
    if (g == c.gen) return;
    c.gen = g;
    c.tracker?.reset();
    c.guard.reset();
  }

  /// Is camera [cam] in the middle of something that a camera switch would cut: an unloading (its line crossed in
  /// the last 2 minutes), a weighing on its selling scale, or movement at a scale spot in the last 20 s.
  bool busy(int cam) {
    final now = ist;
    for (final c in [..._fast, ..._helpers, ..._live]) {
      if (c.cam.no != cam) continue;
      if (c.cam.place == 'unload' && c.lastCross != null && now.difference(c.lastCross!) < const Duration(minutes: 2)) {
        return true;
      }
      for (final sp in c.spots) {
        if (sp.sale?.holding == true) return true;
        if ((sp.sale != null || sp.unload != null) &&
            sp.lastMove != null &&
            now.difference(sp.lastMove!) < const Duration(seconds: 20)) {
          return true;
        }
      }
    }
    return false;
  }

  Future<List<int>?> _look(int cam, int w, int h) async {
    final fast = io.look;
    if (fast != null) {
      final g = await fast(cam, w, h);
      if (g != null) return g;
    }
    final jpeg = await io.picture(cam, sub: true);
    if (jpeg == null) return null;
    return io.grey(jpeg, w, h);
  }

  bool _unloadingRecently(DateTime now) => [..._fast, ..._helpers, ..._live].any((c) =>
      c.cam.place == 'unload' && c.lastCross != null && now.difference(c.lastCross!) < const Duration(minutes: 10));

  /// The working day [now] belongs to (null for a 24-hour shop: no open / close, no day report).
  ({DateTime from, DateTime to, String day})? _business(DateTime now) =>
      askodoxEyesBusinessDay(nightFrom, nightTo, now);

  void _statsFor(String day) {
    if (day == _statsDay) return;
    _statsDay = day;
    _doorIn = _salesN = _salesG = 0;
    for (final h in [_hDoor, _hVisits, _hPeak]) {
      h.fillRange(0, 24, 0);
    }
    for (final sp in _spots) {
      sp.day
        ..visits = 0
        ..busyS = 0
        ..maxS = 0
        ..peak = 0;
    }
  }

  /// One recorder / IP camera per tick, picked by [AskodoxEyesBudget].
  Future<void> _poolLook(DateTime now) async {
    final no = _budget.pick(now, boosted: (cam) => _boosted(cam, now));
    if (no == null) return;
    final c = _live.firstWhere((x) => x.cam.no == no);
    // a line counted from looks too far apart would invent or miss crossings: start its tracks fresh
    final last = _budget.lastLook(no);
    if (last != null && now.difference(last) > const Duration(seconds: 3)) c.tracker?.reset();
    if (await _dayLook(c, now)) _budget.looked(no, now);
  }

  bool _boosted(int cam, DateTime now) {
    const recent = Duration(seconds: 10);
    final c = _live.where((x) => x.cam.no == cam).firstOrNull;
    if (c?.lastMove != null && now.difference(c!.lastMove!) < recent) return true;
    final ev = io.motionAt?.call(cam);
    if (ev != null && _clock().difference(ev) < recent) return true;
    return busy(cam);
  }

  /// Recorder / IP cameras that need regular looks (line, scale, tables) but got one less often than every 3 s for
  /// 2 minutes. The camera phone's run card turns them into the "too many cameras" line.
  List<AskodoxEyesCam> get slowCams {
    final now = ist;
    final paced = [for (final c in _live) if (askodoxEyesCamNeedsPace(c.cam)) c.cam.no];
    final slow = _budget.slow(now, paced).toSet();
    return [for (final c in _live) if (slow.contains(c.cam.no)) c.cam];
  }

  /// Every recorder / IP camera in the pool.
  List<AskodoxEyesCam> get poolCams => [for (final c in _live) c.cam];

  /// The measured seconds between looks of [cam] (0 when unknown).
  int gapSeconds(int cam) => (_budget.gapOf(cam, ist)?.inMilliseconds ?? 0) ~/ 1000;

  /// Returns false when no picture came.
  Future<bool> _dayLook(_CamState c, DateTime now) async {
    if (c.settleUntil != null && now.isBefore(c.settleUntil!)) return false;
    final grey = await _look(c.cam.no, askodoxEyesGridW, askodoxEyesGridH);
    if (grey == null) return false;
    _fresh(c);
    await _sees(c, grey, now);
    if (await _turnedBack(c, grey, now)) return true;
    // turned away, not back yet: keep the old view (no learning, no counting from the wrong place)
    if (c.turnedSince != null) return true;
    final bg = c.background;
    c.background = askodoxEyesBackground(bg, grey);
    if (bg == null) return true;
    final blobs = askodoxEyesBlobs([for (final v in bg) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
    if (blobs.isNotEmpty) c.lastMove = now;
    final day = _day(now);
    if (day != _today) {
      _today = day;
      today.clear();
    }
    final biz = _business(now);
    if (biz != null) {
      _statsFor(biz.day);
      // the shop is open: the first movement inside the working day, once a day
      if (blobs.isNotEmpty && !now.isBefore(biz.from) && now.isBefore(biz.to) && _dayWatch.moved(biz.day, now)) {
        await _seal({'t': 'open', 'day': biz.day, 'at': _wall(now)}, news: true);
      }
    }
    final row = today.putIfAbsent(c.cam.label(false), () => {'place': c.cam.place, 'in': 0, 'out': 0});
    if (c.tracker != null) {
      final (ins, outs) = c.tracker!.feed(await _lineThings(c, blobs, now));
      if (ins + outs > 0) {
        c.lastCross = now;
        row['in'] = (row['in'] as int) + ins;
        row['out'] = (row['out'] as int) + outs;
        _countsChanged = true;
        if (c.cam.place == 'door') {
          _doorIn += ins;
          _hDoor[now.hour] += ins;
        }
        if (c.cam.place == 'unload' && ins > 0) {
          _trips += ins;
          for (final sp in c.spots) {
            sp.unload?.addTrips(ins);
          }
          await _crossed(ins, now);
        }
      }
    }
    if (c.cam.zone != null) {
      final n = askodoxEyesZoneCount(blobs, c.cam.zone!);
      if (n > c.zoneMax) {
        c.zoneMax = n;
        row['zone'] = n;
        _countsChanged = true;
      }
    }
    for (final sp in c.spots) {
      await _spotLook(c, sp, grey, blobs, now);
    }
    return true;
  }

  /// What the counting line follows on this look: movement blobs, or (crowd counting on) the people the AI sees, one
  /// point each. The AI looks only while something moves or someone was there in the last 3 s (a still shop costs no
  /// AI). When the AI can't look now the line goes back to movement.
  Future<List<AskodoxEyesBlob>> _lineThings(_CamState c, List<AskodoxEyesBlob> blobs, DateTime now) async {
    final crowd = io.crowd;
    List<AskodoxEyesBlob>? ai;
    final someone = c.crowdSeen != null && now.difference(c.crowdSeen!) < const Duration(seconds: 3);
    if (crowd != null && (blobs.isNotEmpty || someone)) {
      try {
        final seen = await crowd(c.cam.no);
        if (seen != null) {
          ai = [
            for (final b in seen) AskodoxEyesBlob((b.l + b.r) / 2, (b.t + b.b) / 2, 1, (b.r - b.l) * (b.b - b.t)),
          ];
          if (ai.isNotEmpty) c.crowdSeen = now;
        }
      } catch (_) {}
    }
    final fromAi = ai != null || (crowd != null && blobs.isEmpty && c.lineFromAi);
    if (fromAi != c.lineFromAi) {
      c.lineFromAi = fromAi;
      c.tracker?.reset();
    }
    return fromAi ? (ai ?? const []) : blobs;
  }

  Future<void> _spotLook(_CamState c, _SpotState sp, List<int> grey, List<AskodoxEyesBlob> blobs, DateTime now) async {
    if (askodoxEyesZoneCount(blobs, sp.spot.box) > 0) {
      sp.lastMove = now;
      sp.paused = false;
    }
    final w = sp.watch;
    if (w != null) {
      final change = w.feed(grey, blobs, now);
      final v = change.ended;
      if (v != null) {
        sp.day.add(v);
        if (sp.spot.place != 'table' && sp.spot.place != 'drawer') {
          _hVisits[now.hour]++;
          if (v.peak > _hPeak[now.hour]) _hPeak[now.hour] = v.peak;
        }
        final row = today.putIfAbsent(sp.key, () => {'place': sp.spot.place, 'busy_s': 0, 'visits': 0});
        row['visits'] = ((row['visits'] as int?) ?? 0) + 1;
        row['busy_s'] = ((row['busy_s'] as int?) ?? 0) + v.seconds;
        if (v.peak > ((row['zone'] as int?) ?? 0)) row['zone'] = v.peak;
        _countsChanged = true;
      }
      await _people(c, sp, w, now);
      _counter(c, sp, w, grey, now);
      final rule = sp.table, call = io.table;
      if (rule != null && call != null && phone.tablesOn) {
        final biz = _business(now);
        final open = biz == null || (!now.isBefore(biz.from) && now.isBefore(biz.to));
        final step = open ? rule.step(w, now) : null;
        if (step == 'sat') {
          rule.sat = await call(sp.spot.tableId, true);
          if (rule.sat) onNote?.call('${_spotName(sp, true)}: కూర్చున్నారు', '${_spotName(sp, false)}: taken');
        } else if (step == 'left') {
          await call(sp.spot.tableId, false);
          onNote?.call('${_spotName(sp, true)}: ఖాళీ', '${_spotName(sp, false)}: free');
        }
      }
    }
    if (sp.unload != null && _unloadingRecently(now)) await _readScale(c, sp, now);
    if (sp.sale != null) await _readSale(c, sp, now);
  }

  /// Counter camera: the day the server said "no more pictures today" (off, stopped, day closed, night, cap).
  String? _counterStopped;

  /// Pictures sent to ask "బిల్లు వేయనా?" this run.
  int counterAsks = 0;

  /// True when a counter's empty picture could not follow the light for 3 h (the run card asks for a new one).
  bool get counterStale {
    final now = ist;
    return _spots.any((sp) => sp.handover != null && sp.watch != null && askodoxCounterStale(sp.watch!, now));
  }

  /// True when the server said the counter camera is off / stopped for today.
  bool get counterStopped => _counterStopped == _day(ist);

  void _counter(_CamState c, _SpotState sp, AskodoxEyesSpotWatch w, List<int> grey, DateTime now) {
    final hand = sp.handover, see = io.counterSee, ref = w.reference;
    if (hand == null || see == null || ref == null || sp.counterBusy || _counterStopped == _day(now)) return;
    final cells = askodoxEyesCellsIn(sp.spot.box, grey, askodoxEyesGridW, askodoxEyesGridH);
    final moving = sp.moving;
    moving?.feed(ref, cells, askodoxCounterCols(sp.spot.box, askodoxEyesGridW), now);
    // the goods lie still (P1), or board 11: things crossed the line and then nothing crossed for a while
    final still = hand.feed(ref, cells, now);
    if (!still && !(moving?.due(now) ?? false)) return;
    if (!still) hand.heldBy(now);
    if (sp.counterSeq == null) sp.counterCrossed = moving?.take() ?? 0;
    final seq = sp.counterSeq ?? now.millisecondsSinceEpoch;
    final crossed = sp.counterCrossed;
    sp.counterSeq = seq;
    sp.counterBusy = true;
    unawaited(() async {
      var out = 'fail';
      try {
        out = await see(c.cam.no, sp.spot.box, sp.spot.mask, seq, crossed);
      } catch (_) {}
      sp.counterBusy = false;
      if (out == 'fail') {
        hand.forget(); // the same goods get another try on the next still look, with the same seq
        return;
      }
      sp.counterSeq = null;
      if (out == 'stopped') _counterStopped = _day(ist);
      if (out == 'seen') {
        counterAsks++;
        onNote?.call('కౌంటర్: బిల్లు వేయనా అని అడిగాను', 'Counter: asked whether to make the bill');
      }
    }());
  }

  /// Phase 3 G: while a people spot is taken and moving, the on-phone AI counts the people in it once every 10 s
  /// (and at most once per [peopleGap] on the whole phone). No AI (old app / no file / warm phone): the rough count.
  Future<void> _people(_CamState c, _SpotState sp, AskodoxEyesSpotWatch w, DateTime now) async {
    final count = io.people;
    if (count == null || !w.busy || !askodoxEyesPeoplePlaces.contains(sp.spot.place)) return;
    if (sp.lastMove == null || now.difference(sp.lastMove!) > const Duration(seconds: 20)) return;
    if (sp.peopleAt != null && now.difference(sp.peopleAt!) < const Duration(seconds: 10)) return;
    if (_peopleAt != null && now.difference(_peopleAt!) < peopleGap) return;
    sp.peopleAt = now;
    _peopleAt = now;
    int? n;
    try {
      n = await count(c.cam.no, sp.spot.box);
    } catch (_) {}
    if (n != null) w.seen(n);
  }

  String _spotName(_SpotState sp, bool te) =>
      sp.spot.tableName.isNotEmpty ? sp.spot.tableName : (askodoxWords(te, 'టేబుల్', 'Table'));

  /// The sales scale: read only while its spot moved in the last 20 s, at most once a second, and not again after
  /// three identical reads until the spot moves (a 2 GB phone stays cool).
  Future<void> _readSale(_CamState c, _SpotState sp, DateTime now) async {
    final scale = sp.sale!;
    final moved = sp.lastMove != null && now.difference(sp.lastMove!) <= const Duration(seconds: 20);
    if (!moved && !scale.holding) return;
    if (sp.paused) return;
    if (sp.lastOcr != null && now.difference(sp.lastOcr!) < const Duration(seconds: 1)) return;
    sp.lastOcr = now;
    final jpeg = await io.picture(c.cam.no, sub: false);
    if (jpeg == null) return;
    final value = await io.readDisplay(jpeg, sp.spot.digits!, sp.spot.decimals);
    final s = scale.feed(value, now);
    if (scale.same >= 3 && !moved) sp.paused = true;
    if (scale.same >= 3 && scale.holding) sp.paused = true;
    if (s != null) await _sale(sp, s, now);
  }

  Future<void> _sale(_SpotState sp, AskodoxEyesSale s, DateTime now) async {
    final a = _arrival;
    if (askodoxEyesIsArrival(s.kg,
        unloadingRecently: _unloadingRecently(now),
        arrivalWeighings: a?.weighings ?? 0,
        meat: meat,
        recentCrossings: _recentCrossings(now))) {
      // the shop's one scale weighed a delivery: part of the arrival, not a sale
      if (a == null || s.at.difference(a.last) > askodoxEyesArrivalGap) {
        await _closeArrival(force: true);
        _arrival = AskodoxEyesArrival(s.at);
      }
      _arrival!.add(AskodoxEyesWeighing(s.at, s.kg, _trips));
      _trips = 0;
      onNote?.call('సరుకు కాటా ${s.kg} kg', 'Stock weighed ${s.kg} kg');
      return;
    }
    if (sp.saleIx < 0) return;
    final biz = _business(s.at);
    final day = biz?.day ?? _day(s.at);
    final midnight =
        DateTime(int.parse(day.substring(0, 4)), int.parse(day.substring(5, 7)), int.parse(day.substring(8)));
    final row = [askodoxEyesDayNumber(day), s.at.difference(midnight).inSeconds, s.grams, sp.saleIx];
    var pending = [...phone.pendingSales, row];
    if (pending.length > askodoxEyesPendingMax) pending = pending.sublist(pending.length - askodoxEyesPendingMax);
    phone = phone.copyWith(pendingSales: pending);
    await io.savePhone(phone);
    if (biz != null) _statsFor(biz.day);
    _salesN++;
    _salesG += s.grams;
    onNote?.call('కాటా అమ్మకం ${s.kg} kg', 'Scale sale ${s.kg} kg');
  }

  /// Counter-scale sales go in their own boxes (not cumulative): sent every 5 minutes (or when 300 wait), dropped
  /// from the phone only after the server took them.
  Future<void> _sendSales({bool force = false}) async {
    if (phone.pendingSales.isEmpty) return;
    final now = ist;
    if (!force && _lastSales == null) {
      _lastSales = now; // the first send waits 5 minutes too, so a busy hour makes few boxes
      return;
    }
    if (!force &&
        phone.pendingSales.length < askodoxEyesSalesPerBox &&
        _lastSales != null &&
        now.difference(_lastSales!) < const Duration(minutes: 5)) {
      return;
    }
    _lastSales = now;
    for (var round = 0; round < 10; round++) {
      final next = askodoxEyesNextSalesBox(phone.pendingSales, phone.saleSpots);
      if (next == null) return;
      final (payload, n) = next;
      phone = phone.copyWith(seq: phone.seq + 1);
      await io.savePhone(phone);
      final box = await askodoxEyesSeal(payload, keyB64: keyB64, businessId: businessId, seq: phone.seq);
      if (!await io.putBox(box)) return; // no net: kept, tried again in 5 minutes
      phone = phone.copyWith(pendingSales: phone.pendingSales.sublist(n));
      await io.savePhone(phone);
    }
  }

  /// At the end of the working day: one report box (hint day_report) with every spot's numbers.
  Future<void> _dayEnd(DateTime now) async {
    final biz = _business(now);
    if (biz == null || now.isBefore(biz.to) || _reportSent == biz.day || _statsDay != biz.day) return;
    _reportSent = biz.day;
    final seen = _dayWatch.day == biz.day ? _dayWatch : null;
    final spots = _spots.toList();
    if (seen?.opened == null && _salesN == 0 && spots.every((s) => s.day.visits == 0)) return;
    final byPlace = <String, AskodoxEyesSpotDay>{};
    for (final sp in spots) {
      if (sp.watch == null || sp.spot.place == 'table' || sp.spot.place == 'drawer') continue;
      final d = byPlace.putIfAbsent(sp.spot.place, AskodoxEyesSpotDay.new);
      d.visits += sp.day.visits;
      d.busyS += sp.day.busyS;
      if (sp.day.maxS > d.maxS) d.maxS = sp.day.maxS;
      if (sp.day.peak > d.peak) d.peak = sp.day.peak;
    }
    await _seal({
      't': 'day',
      'day': biz.day,
      if (seen?.opened != null) 'opened': _wall(seen!.opened!).substring(11, 16),
      if (seen?.closed != null) 'closed': _wall(seen!.closed!).substring(11, 16),
      'visits': {for (final e in byPlace.entries) e.key: e.value.row},
      'peaks': {
        for (final e in byPlace.entries)
          if (e.value.peak > 0) e.key: e.value.peak
      },
      'tables': [
        for (final sp in spots)
          if (sp.spot.place == 'table' && sp.watch != null)
            {
              'table_id': sp.spot.tableId,
              'name': sp.spot.tableName,
              'visits': sp.day.visits,
              'busy_s': sp.day.busyS,
            }
      ],
      'drawer': [
        for (final sp in spots)
          if (sp.spot.place == 'drawer') sp.day.visits
      ].fold<int>(0, (a, b) => a + b),
      'door_in': _doorIn,
      'hours': {'door_in': List<int>.of(_hDoor), 'visits': List<int>.of(_hVisits), 'peak': List<int>.of(_hPeak)},
      'sales_n': _salesN,
      'sales_g': _salesG,
    }, news: true, hint: 'day_report');
  }

  /// One nudge an hour when people wait at the counter and nobody is at the staff spot (owner's yes at setup).
  Future<void> _nudge(DateTime now) async {
    if (!phone.nudgeOn) return;
    if (_lastNudge != null && now.difference(_lastNudge!) < const Duration(hours: 1)) return;
    final watches = [
      for (final sp in _spots)
        if (sp.watch != null) sp
    ];
    if (!askodoxEyesCounterWait([
      for (final s in watches)
        if (const {'counter', 'counter_scale', 'counter_bill'}.contains(s.spot.place)) s.watch!
    ], [
      for (final s in watches)
        if (s.spot.place == 'staff') s.watch!
    ], now)) {
      return;
    }
    _lastNudge = now;
    await _seal({'t': 'wait', 'at': _wall(now)}, news: true, hint: 'counter_wait');
  }

  Future<void> _readScale(_CamState c, _SpotState sp, DateTime now) async {
    final scale = sp.unload!;
    final jpeg = await io.picture(c.cam.no, sub: false); // the display needs the sharp stream
    if (jpeg == null) return;
    var value = await io.readDisplay(jpeg, sp.spot.digits!, sp.spot.decimals);
    var ai = false;
    if (value == null) {
      _unread++;
      // The phone could not read it six times in a row while goods are being weighed: ONE small crop to the AI,
      // at most every 2 minutes (the server caps a shop's day too).
      if (_unread >= 6 && (_lastAsk == null || now.difference(_lastAsk!) >= const Duration(minutes: 2))) {
        _lastAsk = now;
        _unread = 0;
        final crop = io.crop(jpeg, sp.spot.digits!);
        if (crop != null) {
          final kg = await io.ask(crop, sp.spot.decimals);
          if (kg != null) {
            // one AI read counts as the three steady reads it replaces
            scale.feed(kg, now, unloading: true);
            scale.feed(kg, now, unloading: true);
            value = kg;
            ai = true;
          }
        }
      }
    } else {
      _unread = 0;
    }
    final w = scale.feed(value, now, unloading: true);
    if (w == null) return;
    final a = _arrival;
    if (a == null || w.at.difference(a.last) > askodoxEyesArrivalGap) {
      await _closeArrival(force: true);
      _arrival = AskodoxEyesArrival(w.at);
    }
    _arrival!.add(w, ai: ai);
    onNote?.call('కాటా ${w.kg} kg చదివాను', 'Scale read ${w.kg} kg');
  }

  /// Phase 3 D: goods carried in over the unload line open (or extend) an arrival even with no scale, so a kirana or
  /// vegetable shop also gets "goods came, write the purchase bill?".
  Future<void> _crossed(int ins, DateTime now) async {
    for (var i = 0; i < ins; i++) {
      _unloadAt.add(now);
    }
    _unloadAt.removeWhere((t) => now.difference(t) > const Duration(minutes: 2));
    final a = _arrival;
    if (a == null || now.difference(a.last) > askodoxEyesArrivalGap) {
      await _closeArrival(force: true);
      _arrival = AskodoxEyesArrival(now);
    }
    _arrival!.cross(ins, now);
  }

  int _recentCrossings(DateTime now) =>
      _unloadAt.where((t) => now.difference(t) <= const Duration(minutes: 2)).length;

  Future<void> _closeArrival({bool force = false}) async {
    final a = _arrival;
    if (a == null) return;
    if (!force && ist.difference(a.last) < askodoxEyesArrivalGap) return;
    _arrival = null;
    // one person stepping over the line is not a delivery
    if (!a.worthAsking) return;
    await _seal({...a.toJson(), 't': 'arrival', 'item': phone.item, 'per_trip': phone.perTrip}, news: true, hint: 'arrival');
  }

  Future<void> _sendCounts({bool force = false}) async {
    if (!_countsChanged) return;
    final now = ist;
    if (!force && _lastCounts != null && now.difference(_lastCounts!) < const Duration(minutes: 5)) return;
    _lastCounts = now;
    _countsChanged = false;
    await _seal({'t': 'counts', 'day': _today, 'cams': today});
  }

  /// Cameras whose auto-return the owner may want to stop (turned back twice within an hour): the run card asks once.
  List<AskodoxEyesCam> get ptzAsks => [
        for (final c in [..._fast, ..._helpers, ..._live])
          if (!c.ptzOff && !c.ptzAsked && c.returns.length >= 2) c.cam
      ];

  /// The owner's answer to "someone keeps turning camera N, stop turning it back?": 'yes' = stop for this run,
  /// 'no' = keep turning it back (not asked again), 'stop' = never turn it back (its saved place is forgotten).
  Future<void> ptzAnswer(int cam, String answer) async {
    for (final c in [..._fast, ..._helpers, ..._live]) {
      if (c.cam.no != cam) continue;
      c.ptzAsked = true;
      if (answer == 'yes' || answer == 'stop') c.ptzOff = true;
    }
    if (answer == 'stop') {
      phone = phone.copyWith(cams: [
        for (final x in phone.cams) x.no == cam ? x.copyWith(ptz: '') : x,
      ]);
      await io.savePhone(phone);
    }
  }

  /// Phase 3 E: a moving camera that someone turned away (its whole picture changed for 10 s, in daylight, with
  /// nothing busy there) is turned back to its saved place; then the looks wait 6 s and its learning starts again.
  /// At most 6 returns an hour per camera. True = this look is used up.
  /// A camera that only guards the night: by day one small look now and then, to know that it still sees.
  Future<void> _sightLook(DateTime now) async {
    for (final c in _onlyNight) {
      if (c.nextSight != null && now.isBefore(c.nextSight!)) continue;
      final gap = _onlyNight.length * 5;
      c.nextSight = now.add(Duration(seconds: gap < 20 ? 20 : gap));
      final grey = await _look(c.cam.no, askodoxEyesGridW, askodoxEyesGridH);
      if (grey != null) await _sees(c, grey, now);
      return; // one a tick
    }
  }

  /// Covered or turned away (owner 2026-12-28): told once, and once more quietly when it sees again. By day only: at night
  /// the guard rings on the movement itself, and an infrared picture is another picture.
  Future<void> _sees(_CamState c, List<int> grey, DateTime now) async {
    if (_wasNight) {
      c.sight.reset();
      c.sightTold = false;
      return;
    }
    final since = c.sight.since;
    final what = c.sight.feed(grey, now, turns: c.cam.ptz.isNotEmpty && !c.ptzOff);
    if (what.isEmpty) return;
    if (what == 'covered' && c.sight.dark && _lightsOut(c, now)) return c.sight.hush();
    if (what == 'back' && !c.sightTold) return;
    c.sightTold = what != 'back';
    await _seal({'t': 'blind', 'cam': c.cam.label(true), 'why': what, 'at': _wall(what == 'back' ? now : since ?? now)},
        news: what != 'back', hint: what == 'back' ? null : 'blind');
    onNote?.call('${c.cam.label(true)}: ${askodoxEyesBlindWords(what, true)}', '${c.cam.label(false)}: ${askodoxEyesBlindWords(what, false)}');
  }

  /// Dark in the last two hours before closing, or with another camera at the same time = the lights, not a hand.
  bool _lightsOut(_CamState c, DateTime now) {
    final biz = _business(now);
    if (biz != null && !now.isBefore(biz.to.subtract(const Duration(hours: 2)))) return true;
    return [..._fast, ..._helpers, ..._live, ..._onlyNight].any((o) => o != c && o.sight.dark && o.sight.since != null);
  }

  Future<bool> _turnedBack(_CamState c, List<int> grey, DateTime now) async {
    final bg = c.background;
    if (c.cam.ptz.isEmpty || c.ptzOff || io.ptzHome == null || bg == null || _wasNight) {
      c.turnedSince = null;
      return false;
    }
    if (!askodoxEyesTurned(bg, grey)) {
      c.turnedSince = null;
      return false;
    }
    c.turnedSince ??= now;
    if (now.difference(c.turnedSince!) < const Duration(seconds: 10) || busy(c.cam.no)) return false;
    c.returns.removeWhere((t) => now.difference(t) > const Duration(hours: 1));
    if (c.returns.length >= 6) {
      c.ptzOff = true;
      c.turnedSince = null;
      onNote?.call('${c.cam.label(true)} ని ఎవరో తిప్పుతున్నారు, తిరిగి పెట్టడం ఆఫ్ చేశాను',
          'Someone keeps turning ${c.cam.label(false)}; auto-return stopped');
      return false;
    }
    var ok = false;
    try {
      ok = await io.ptzHome!(c.cam.no);
    } catch (_) {}
    c.turnedSince = null;
    if (!ok) return false;
    c.returns.add(now);
    c.settleUntil = now.add(const Duration(seconds: 6));
    c.background = null;
    c.tracker?.reset();
    onNote?.call('${c.cam.label(true)} తిప్పారు, తిరిగి పెట్టాను', '${c.cam.label(false)} was turned; turned it back');
    return true;
  }

  Future<void> _nightLook(DateTime now) async {
    for (final c in _night) {
      // the camera itself said "movement" since the last look (ONVIF events): look now, not after its 5 s turn
      final ev = askodoxEyesIsOnvif(c.cam.no) ? io.motionAt?.call(c.cam.no) : null;
      final told = ev != null && (c.nightLooked == null || ev.isAfter(c.nightLooked!));
      if (!told && c.nextNight != null && now.isBefore(c.nextNight!)) continue;
      c.nextNight = now.add(c.guard.nextLook); // 3 s, or 1 s right after a look that saw movement
      c.nightLooked = _clock();
      final grey = await _look(c.cam.no, askodoxMotionW, askodoxMotionH);
      if (grey == null) continue;
      _fresh(c);
      final rang = c.guard.feed(grey, now, unloadingRecently: _unloadingRecently(now));
      c.nextNight = now.add(c.guard.nextLook); // the guard asks for quicker looks while something moves
      if (!rang) continue;
      var animal = false;
      try {
        animal = await io.holdBack?.call(c.cam.no) ?? false;
      } catch (_) {}
      if (animal) {
        onNote?.call('${c.cam.label(true)} లో జంతువు మాత్రమే (పిల్లి / కుక్క / పక్షి), అలారం మోగించలేదు',
            'Only an animal at ${c.cam.label(false)} (cat / dog / bird), alarm held back');
        continue;
      }
      if (practiceNight) {
        // First night is practice: the owner sees what WOULD have rung, nothing rings.
        await _seal({'t': 'practice', 'at': _wall(now), 'cam': c.cam.label(true)}, news: true);
      } else {
        await io.alert(c.cam.label(true));
      }
      onNote?.call('${c.cam.label(true)} లో కదలిక', 'Movement at ${c.cam.label(false)}');
    }
  }

  /// A phone camera dropped off the shop Wi-Fi (or its battery died): one line for the owner.
  /// [stopped] = this phone's own camera gives no pictures (Android / another app took it), not a Wi-Fi problem.
  Future<void> offline(String camName, DateTime since, {bool stopped = false}) async {
    await _seal({'t': 'offline', 'cam': camName, 'at': _wall(since), if (stopped) 'why': 'stopped'}, news: true);
    if (stopped) {
      onNote?.call('$camName చూడటం లేదు: ఈ పేజీ తెరిచి ఉంచండి', '$camName is not watching: keep this page open');
    } else {
      onNote?.call('$camName Wi-Fi లో లేదు', '$camName is off the Wi-Fi');
    }
  }

  Future<void> _seal(Map<String, Object?> payload, {bool news = false, String? hint}) async {
    phone = phone.copyWith(seq: phone.seq + 1);
    await io.savePhone(phone);
    final box = await askodoxEyesSeal(payload, keyB64: keyB64, businessId: businessId, seq: phone.seq);
    _queue.add((box, news, hint));
    if (_queue.length > 50) _queue.removeAt(0);
  }

  Future<void> _flush() async {
    while (_queue.isNotEmpty) {
      final (box, news, hint) = _queue.first;
      if (!await io.putBox(box, news: news, hint: hint)) return; // no net: the next tick tries again
      _queue.removeAt(0);
    }
  }

  /// For the screen: what the phone counted today, one short line per camera.
  List<String> todayLines(bool te) => [
        for (final e in today.entries)
          if (e.value['visits'] != null)
            te
                ? '${e.key.split('#').first} (${e.value['place']}): ${e.value['visits']} సార్లు, మొత్తం ${((e.value['busy_s'] as int? ?? 0) / 60).round()} ని'
                : askodoxFill('{0} ({1}): {2} times, {3} min in all', [e.key.split('#').first, e.value['place'], e.value['visits'], ((e.value['busy_s'] as int? ?? 0) / 60).round()])
          else if (te)
            '${e.key}: లోపలికి ${e.value['in']}, బయటకి ${e.value['out']}${e.value['zone'] != null ? ', ఒకేసారి ${e.value['zone']}' : ''}'
          else
            '${e.key}: in ${e.value['in']}, out ${e.value['out']}${e.value['zone'] != null ? ', at once ${e.value['zone']}' : ''}'
      ];
}

/// Base64 for the AI's look (the crop helper gives raw bytes).
String askodoxEyesB64(List<int> bytes) => base64Encode(bytes);
