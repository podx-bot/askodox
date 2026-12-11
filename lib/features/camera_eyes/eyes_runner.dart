import 'dart:async';
import 'dart:convert';

import '../shop_cameras/shop_cameras_logic.dart';
import 'eyes_crypto.dart';
import 'eyes_logic.dart';
import 'eyes_store.dart';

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
  });

  /// Optional fast path: a grey grid straight from the camera (the phone's own camera), skipping the JPEG.
  /// Returns null when this camera has no fast path (a DVR channel); then [picture] + [grey] are used.
  final Future<List<int>?> Function(int cam, int w, int h)? look;

  /// One JPEG of camera [cam]; [sub] = the small fast stream.
  final Future<List<int>?> Function(int cam, {bool sub}) picture;
  final Future<List<int>?> Function(List<int> jpeg, int w, int h) grey;
  final Future<double?> Function(List<int> jpeg, AskodoxEyesBox box, int decimals) readDisplay;

  /// Small base64 JPEG of the display box, for the AI's one look.
  final String? Function(List<int> jpeg, AskodoxEyesBox box) crop;
  final Future<double?> Function(String base64Jpeg) ask;
  final Future<bool> Function(String box, {bool news}) putBox;
  final Future<void> Function(String camName) alert;

  /// Returns the server's time (to keep the phone's clock honest), or null.
  final Future<DateTime?> Function(String? guardFrom, String? guardTo) alive;
  final Future<void> Function(AskodoxEyesPhone phone) savePhone;
}

class _CamState {
  _CamState(this.cam) : tracker = cam.line == null ? null : AskodoxEyesTracker(cam.line!);
  final AskodoxEyesCam cam;
  final AskodoxEyesTracker? tracker;
  final guard = AskodoxEyesNightGuard(threshold: askodoxMotionThreshold);
  List<double>? background;
  int zoneMax = 0;
  DateTime? lastCross;
  DateTime? nextNight;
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
  }) : _clock = clock ?? DateTime.now {
    final day = [for (final c in phone.cams) if (c.on && (c.line != null || c.zone != null)) c];
    // This phone's own camera is looked at on every tick. Old phones shrink their own picture before sending it, so
    // a few are cheap: up to [askodoxEyesHelperBatch] of them every tick, and when more join (no limit, owner
    // 2026-12-11) they take turns. DVR channels are decoded here, so the phone's memory caps them.
    _fast = [for (final c in day) if (c.no == 0) _CamState(c)];
    _helpers = [for (final c in day) if (askodoxEyesIsHelper(c.no)) _CamState(c)];
    _helperBatch = askodoxEyesHelperBatch(phone.liveCams);
    _live = [
      for (final c in day.where((c) => c.no != 0 && !askodoxEyesIsHelper(c.no)).take(phone.liveCams)) _CamState(c)
    ];
    _night = [for (final c in phone.cams) if (c.on && c.night) _CamState(c)];
    for (final c in [..._fast, ..._helpers, ..._live]) {
      if (c.cam.display != null) _scale = AskodoxEyesScale(decimals: c.cam.decimals);
    }
  }

  final String businessId, keyB64, nightFrom, nightTo;
  AskodoxEyesPhone phone;
  final AskodoxEyesRunnerIo io;
  final DateTime Function() _clock;
  final void Function(String te, String en)? onNote;

  late final List<_CamState> _fast, _helpers, _live, _night;
  late final int _helperBatch;
  AskodoxEyesScale? _scale;
  AskodoxEyesArrival? _arrival;
  Duration _offset = Duration.zero;
  int _turn = 0, _helperTurn = 0, _unread = 0;
  DateTime? _lastAsk, _lastAlive, _lastCounts;
  bool _countsChanged = false, _wasNight = false, _busy = false;
  final _queue = <(String, bool)>[];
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
    await _closeArrival(force: true);
    await _sendCounts(force: true);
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
      if (_live.isNotEmpty) await _dayLook(_live[_turn++ % _live.length], now);
      await _closeArrival();
      await _sendCounts();
      await _flush();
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

  Future<void> _dayLook(_CamState c, DateTime now) async {
    final grey = await _look(c.cam.no, askodoxEyesGridW, askodoxEyesGridH);
    if (grey == null) return;
    final bg = c.background;
    c.background = askodoxEyesBackground(bg, grey);
    if (bg == null) return;
    final blobs = askodoxEyesBlobs([for (final v in bg) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
    final day = _day(now);
    if (day != _today) {
      _today = day;
      today.clear();
    }
    final row = today.putIfAbsent(c.cam.label(false), () => {'place': c.cam.place, 'in': 0, 'out': 0});
    if (c.tracker != null) {
      final (ins, outs) = c.tracker!.feed(blobs);
      if (ins + outs > 0) {
        c.lastCross = now;
        row['in'] = (row['in'] as int) + ins;
        row['out'] = (row['out'] as int) + outs;
        _countsChanged = true;
        if (c.cam.place == 'unload') _scale?.addTrips(ins);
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
    if (c.cam.display != null && _unloadingRecently(now)) await _readScale(c, now);
  }

  Future<void> _readScale(_CamState c, DateTime now) async {
    final scale = _scale;
    if (scale == null) return;
    final jpeg = await io.picture(c.cam.no, sub: false); // the display needs the sharp stream
    if (jpeg == null) return;
    var value = await io.readDisplay(jpeg, c.cam.display!, c.cam.decimals);
    var ai = false;
    if (value == null) {
      _unread++;
      // The phone could not read it six times in a row while goods are being weighed: ONE small crop to the AI,
      // at most every 2 minutes (the server caps a shop's day too).
      if (_unread >= 6 && (_lastAsk == null || now.difference(_lastAsk!) >= const Duration(minutes: 2))) {
        _lastAsk = now;
        _unread = 0;
        final crop = io.crop(jpeg, c.cam.display!);
        if (crop != null) {
          final kg = await io.ask(crop);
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

  Future<void> _closeArrival({bool force = false}) async {
    final a = _arrival;
    if (a == null) return;
    if (!force && ist.difference(a.last) < askodoxEyesArrivalGap) return;
    _arrival = null;
    await _seal({...a.toJson(), 't': 'arrival', 'item': phone.item, 'per_trip': phone.perTrip}, news: true);
  }

  Future<void> _sendCounts({bool force = false}) async {
    if (!_countsChanged) return;
    final now = ist;
    if (!force && _lastCounts != null && now.difference(_lastCounts!) < const Duration(minutes: 5)) return;
    _lastCounts = now;
    _countsChanged = false;
    await _seal({'t': 'counts', 'day': _today, 'cams': today});
  }

  Future<void> _nightLook(DateTime now) async {
    for (final c in _night) {
      if (c.nextNight != null && now.isBefore(c.nextNight!)) continue;
      c.nextNight = now.add(const Duration(seconds: 5));
      final grey = await _look(c.cam.no, askodoxMotionW, askodoxMotionH);
      if (grey == null) continue;
      if (!c.guard.feed(grey, now, unloadingRecently: _unloadingRecently(now))) continue;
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
  Future<void> offline(String camName, DateTime since) async {
    await _seal({'t': 'offline', 'cam': camName, 'at': _wall(since)}, news: true);
    onNote?.call('$camName Wi-Fi లో లేదు', '$camName is off the Wi-Fi');
  }

  Future<void> _seal(Map<String, Object?> payload, {bool news = false}) async {
    phone = phone.copyWith(seq: phone.seq + 1);
    await io.savePhone(phone);
    final box = await askodoxEyesSeal(payload, keyB64: keyB64, businessId: businessId, seq: phone.seq);
    _queue.add((box, news));
    if (_queue.length > 50) _queue.removeAt(0);
  }

  Future<void> _flush() async {
    while (_queue.isNotEmpty) {
      final (box, news) = _queue.first;
      if (!await io.putBox(box, news: news)) return; // no net: the next tick tries again
      _queue.removeAt(0);
    }
  }

  /// For the screen: what the phone counted today, one short line per camera.
  List<String> todayLines(bool te) => [
        for (final e in today.entries)
          te
              ? '${e.key}: లోపలికి ${e.value['in']}, బయటకి ${e.value['out']}${e.value['zone'] != null ? ', ఒకేసారి ${e.value['zone']}' : ''}'
              : '${e.key}: in ${e.value['in']}, out ${e.value['out']}${e.value['zone'] != null ? ', at once ${e.value['zone']}' : ''}'
      ];
}

/// Base64 for the AI's look (the crop helper gives raw bytes).
String askodoxEyesB64(List<int> bytes) => base64Encode(bytes);
