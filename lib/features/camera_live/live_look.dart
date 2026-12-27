import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/i18n/app_words.dart';
import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import '../camera_ai/ai_frames.dart' show AskodoxAiYuv;
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox, askodoxEyesGridH, askodoxEyesGridW;
import '../pos/data/pos_repository.dart' show AskodoxJson, AskodoxPosException;
import 'live_boxes.dart';
import 'live_pictures.dart';
import 'live_talk.dart';

export 'live_boxes.dart';
export 'live_talk.dart';

// THE LIVE LOOK (owner 2026-12-27, docs/designs/live-camera section 8): he opens the camera and at once sees boxes round the
// people and things, is asked "this is the scale, right?", and is told to come closer when it is far, dark or blurred. The
// phone boxes people by itself, free. ONE picture (what he sees, faces blurred here) goes to the server when the phone
// stands still and shows something new -- only after his yes. This class holds the state; the page only draws it.

/// '' = not asked yet, 'yes' = for good, 'once' = this opening only, 'no' = the phone's own boxes only.
const askodoxLiveAiPrefs = 'askodox.live.ai.v1';

/// {business: [things this shop has, said yes on this phone]}: only THAT it has them, never where.
const askodoxLiveKnownPrefs = 'askodox.live.places.v1';

/// 'off' = the page's own voice was turned off with the button on the picture.
const askodoxLiveVoicePrefs = 'askodox.live.voice.v1';

/// Server looks in one opening before the page asks whether to go on (a shop has its own cap for the day).
const askodoxLiveLooks = 20;
const askodoxLiveLookGap = Duration(seconds: 6);

/// A camera frame: the small grey grid is cheap, [copy] takes the whole picture (the camera uses its memory again).
class AskodoxLiveFrame {
  AskodoxLiveFrame({required this.grid, required AskodoxAiYuv? Function() copy}) : _copy = copy;
  final List<int> Function() grid;
  final AskodoxAiYuv? Function() _copy;
  late final AskodoxAiYuv? copy = _copy();
}

/// Why the server's names are not coming (each has its own written line).
enum AskodoxLiveQuiet { none, usedUp, dayCap, notHere, noNet, noBlur }

class AskodoxLiveLook extends ChangeNotifier {
  AskodoxLiveLook({
    required this.senses,
    required this.ask,
    required this.speak,
    required this.hush,
    required this.te,
    this.onKnown,
    this.onSeen,
    Set<String> known = const {},
    DateTime Function()? clock,
  })  : talk = AskodoxLiveTalk(known: known),
        _clock = clock ?? DateTime.now;

  final AskodoxLiveSenses senses;
  final Future<AskodoxJson> Function(String picture, String want) ask;
  final void Function(String line) speak;
  final VoidCallback hush;
  final bool Function() te;
  final void Function(Set<String> known)? onKnown;

  /// Every finished look of the phone's own finder (the recording counts people from it: one caller of the finder).
  final void Function(List<AskodoxAiThing> things)? onSeen;
  final DateTime Function() _clock;

  final AskodoxLiveMotion motion = AskodoxLiveMotion();
  final AskodoxLiveTrack _track = AskodoxLiveTrack();
  final AskodoxLiveScale scale = AskodoxLiveScale();
  final AskodoxLiveEvents events = AskodoxLiveEvents();
  AskodoxLiveTalk talk;

  /// What the painter draws over the live picture / over the still.
  final ValueNotifier<List<AskodoxLiveBox>> boxes = ValueNotifier(const []);

  String consent = '';
  bool recording = false, _paused = false, _gone = false;

  /// 1 = as fast as it can, 3 = warm phone or low battery.
  int slow = 1;
  AskodoxLiveQuiet quiet = AskodoxLiveQuiet.none;
  bool looking = false;

  /// The picture the open question is about.
  Uint8List? still;

  /// While సరిచెయ్యి is open: the box he puts, and the name he picked.
  AskodoxEyesBox? fix;
  String fixKey = '';
  bool fixing = false;

  AskodoxEyesBox visible = const AskodoxEyesBox(0, 0, 1, 1);
  double _aspect = 0.5625, _picture = 0.5625;
  List<AskodoxLiveOther> _others = const [];
  String _want = '';
  int _looks = 0, _most = askodoxLiveLooks, _turn = 0, _failed = 0;
  String _told = '';
  bool _seeing = false, _reading = false, _again = false;
  DateTime? _firstFrame, _gridAt, _lookAt, _dueAt, _askedAt, _readAt, _turnedAt;
  DateTime _seeAfter = DateTime(2000);
  DateTime _silentTill = DateTime(2000);
  List<int>? _grid;
  List<AskodoxEyesBox> _rings = const [];

  bool get _allowed => consent == 'yes' || consent == 'once';
  AskodoxLivePlace? get question => talk.question;

  /// The scale he said yes to, while its digits can be read from here.
  AskodoxLivePlace? get _scaleHere =>
      talk.places.where((p) => p.key == 'scale' && talk.confirmed('scale') && p.box != null).firstOrNull;

  bool get people => _track.people > 0;

  /// The place on the screen and the shape (width / height) of the camera's picture.
  void view({required double picture, required double screen}) {
    _aspect = screen;
    _picture = picture;
    visible = askodoxLiveVisible(picture, screen);
  }

  // ------------------------------------------------------------------------------------------------ the camera's frames

  void frame(AskodoxLiveFrame f) {
    if (_paused || _gone) return;
    final now = _clock();
    _firstFrame ??= now;
    if (_gridAt == null || now.difference(_gridAt!) >= Duration(milliseconds: 500 * slow)) {
      _gridAt = now;
      _newGrid(f.grid(), now);
    }
    if (!_seeing && !now.isBefore(_seeAfter)) unawaited(_see(f));
    final asked = _askedAt;
    if (question != null && !fixing && asked != null && now.difference(asked) >= const Duration(seconds: 25)) _unanswered();
    if (_digitsDue(now)) unawaited(_read(f, now));
    if (_lookDue(now)) unawaited(_look(f, now));
  }

  void _newGrid(List<int> g, DateTime now) {
    final before = _grid;
    _grid = g;
    final moved = motion.moved;
    motion.grid(g);
    if (motion.moved && !moved) _turnedAway(now);
    _rings = before == null || !motion.still(now) ? const [] : askodoxLiveMoves(before, g, askodoxEyesGridW, askodoxEyesGridH);
  }

  void turn((double, double, double) v) {
    if (_gone) return;
    final moved = motion.moved, now = _clock();
    motion.turn(v.$1, v.$2, v.$3, now);
    if (motion.moved && !moved) _turnedAway(now);
    if (!motion.moved && question == null && !_paused && talk.places.any((p) => p.box != null)) _draw(); // it stays on its thing
  }

  void lean((double, double, double) v) {
    if (_gone) return;
    final was = motion.sideways;
    motion.gravity(v.$1, v.$2);
    if (was != motion.sideways) _changed();
  }

  /// The picture shows something else now: a box of the last server picture would lie on the wrong thing.
  void _turnedAway(DateTime now) {
    _turnedAt = now;
    scale.clear();
    _draw();
    _changed();
  }

  Future<void> _see(AskodoxLiveFrame f) async {
    _seeing = true;
    final copy = f.copy, turn = _turn;
    try {
      final seen = copy == null ? null : await senses.see(copy);
      // a look the phone could not do is no look: the boxes stay as they are
      if (_gone || _paused || turn != _turn || seen == null || seen.busy) return;
      _track.look(seen.things);
      final now = _clock(), turned = _turnedAt;
      events.people(_track.people, now, turned: turned != null && now.difference(turned) < const Duration(seconds: 4));
      onSeen?.call(seen.things);
      _draw();
      _changedLines();
    } catch (_) {
    } finally {
      _seeing = false;
      _seeAfter = _clock().add(Duration(milliseconds: (recording ? 700 : 200) * slow));
    }
  }

  /// The boxes on the screen: over the still only the thing asked about, else people and things, and the places while
  /// the phone still shows what the server saw.
  void _draw() {
    final t = te(), q = question;
    if (q != null) {
      final box = fixing ? fix : q.box;
      final name = fixing ? _nameOf(fixKey) ?? q.name(t) : q.name(t);
      boxes.value = [if (box != null) AskodoxLiveBox(box, AskodoxLiveKind.asked, name)];
      return;
    }
    final here = !motion.moved;
    final places = [
      if (here)
        for (final p in talk.places)
          if (_now(p.box) case final b?)
            AskodoxLiveBox(b, talk.confirmed(p.key) ? AskodoxLiveKind.confirmed : AskodoxLiveKind.place,
                p.key == 'scale' && scale.shown.isNotEmpty ? '${p.name(t)} · ${scale.shown}' : p.name(t)),
    ];
    final others = [
      if (here)
        for (final o in _others)
          if (_now(o.box) case final b?) AskodoxLiveBox(b, AskodoxLiveKind.thing, t ? o.te : o.en),
    ];
    final taken = [for (final b in [...places, ...others]) b.box];
    final mine = _track.shown(visible, t, places: taken);
    boxes.value = [
      for (final r in _rings)
        if (askodoxLiveSeen(r, visible) case final b? when ![...mine.map((m) => m.box), ...taken].any((o) => o.cover(b) > 0))
          AskodoxLiveBox(b, AskodoxLiveKind.move, askodoxWords(t, 'కదలిక', 'Movement')),
      ...others,
      ...mine,
      ...places,
    ];
  }

  /// A box of the last server picture, where its thing is on the screen now (null = slid off it).
  AskodoxEyesBox? _now(AskodoxEyesBox? b) {
    if (b == null) return null;
    final (x, y) = motion.slid(_picture);
    final dx = x / visible.w, dy = y / visible.h;
    if (b.cx + dx < 0 || b.cx + dx > 1 || b.cy + dy < 0 || b.cy + dy > 1) return null;
    return AskodoxEyesBox((b.l + dx).clamp(0.0, 1.0), (b.t + dy).clamp(0.0, 1.0), (b.r + dx).clamp(0.0, 1.0), (b.b + dy).clamp(0.0, 1.0));
  }

  String? _nameOf(String key) {
    final p = talk.places.where((p) => p.key == key).firstOrNull;
    return p?.name(te());
  }

  // ------------------------------------------------------------------------------------------------ the server's look

  bool _lookDue(DateTime now) {
    final first = _firstFrame;
    final wait = !_allowed || recording || looking || question != null || talk.offer != null || motion.sideways ||
        quiet == AskodoxLiveQuiet.usedUp || quiet == AskodoxLiveQuiet.dayCap || quiet == AskodoxLiveQuiet.notHere ||
        first == null || now.difference(first) < const Duration(seconds: 1) ||
        (_lookAt != null && now.difference(_lookAt!) < askodoxLiveLookGap * (1 + (_failed > 4 ? 4 : _failed))) ||
        !(_lookAt == null || motion.moved || _again);
    if (wait) {
      _dueAt = null;
      return false;
    }
    _dueAt ??= now;
    // a busy counter or a hand may never stand quite still: the picture of that moment is better than silence
    if (!motion.still(now) && now.difference(_dueAt!) < const Duration(seconds: 5)) return false;
    if (_looks >= _most) {
      quiet = AskodoxLiveQuiet.usedUp;
      _changed();
      return false;
    }
    return true;
  }

  Future<void> _look(AskodoxLiveFrame f, DateTime now) async {
    final copy = f.copy;
    if (copy == null) return;
    final turn = _turn, want = _want, seen = visible;
    looking = true;
    _again = false;
    _lookAt = now;
    _dueAt = null;
    _looks++;
    motion.looked();
    scale.clear();
    _changed();
    bool stale() => _gone || turn != _turn;
    try {
      final safe = await senses.picture(copy, seen);
      if (stale()) return;
      if (safe == null) {
        quiet = AskodoxLiveQuiet.noBlur;
        _nothingCame();
        return;
      }
      final answer = AskodoxLiveAnswer.from(await ask(base64Encode(safe), want));
      if (stale()) return;
      quiet = AskodoxLiveQuiet.none;
      _want = '';
      _others = answer.others;
      still = safe;
      talk.looked(answer.places, want: want);
      _failed = answer.read ? 0 : _failed + 1;
      // a dark or blurred thing is looked at again also when only the light was put on; not for ever
      _again = (!answer.read && _failed < 3) || (talk.advice?.box != null && !talk.offered);
      _tell();
    } on AskodoxPosException catch (e) {
      if (stale()) return;
      quiet = switch (e.code) {
        'daily_cap' => AskodoxLiveQuiet.dayCap,
        'no_guess' || 'permission' => AskodoxLiveQuiet.notHere,
        _ => e.kind == 'permission' ? AskodoxLiveQuiet.notHere : AskodoxLiveQuiet.noNet,
      };
      _nothingCame();
    } catch (_) {
      if (stale()) return;
      quiet = AskodoxLiveQuiet.noNet;
      _nothingCame();
    } finally {
      if (turn == _turn) looking = false;
      if (!_gone) {
        _draw();
        _changed();
      }
    }
  }

  /// No picture went, or no answer came: tried again by itself, each time a little later, and not counted as a look.
  void _nothingCame() {
    _failed++;
    _looks--;
    _again = true;
  }

  /// The one thing that is said now.
  void _tell() {
    final t = te(), q = question;
    _askedAt = q == null ? null : _clock();
    if (q != null) {
      if (!q.quiet) _say(t ? q.ask.$1 : q.ask.$2);
    } else if (talk.offer != null) {
      _say(offerLine(t));
    } else if (talk.advice != null && talk.adviceNew) {
      _say(t ? talk.advice!.say.$1 : talk.advice!.say.$2);
    }
  }

  void _say(String line) {
    if (line.isEmpty || recording || _clock().isBefore(_silentTill)) return;
    speak(line);
  }

  String offerLine(bool t) {
    final name = talk.offer?.name(t) ?? '';
    return t
        ? 'ఇక్కడి నుంచి $name సరిగ్గా కనిపించడం లేదు. అక్కడ ఇంకో ఫోన్ పెడదామా? దానిలో ASKODOX, ఇదే Wi-Fi ఉండాలి.'
        : 'The $name is not seen well from here. Shall we put another phone there? It needs ASKODOX and the same Wi-Fi.';
  }

  /// Money came on this phone: that voice is the one to hear.
  void moneyCame() {
    _silentTill = _clock().add(const Duration(seconds: 6));
    hush();
  }

  // ------------------------------------------------------------------------------------------------ his answers

  void yes() {
    if (question == null) return;
    hush();
    final box = fix;
    if (fixing && box != null) {
      talk.fixed(fixKey, box);
      _want = fixKey; // looked at again with that in mind: its digits, and whether it is seen well
      _again = true;
    } else {
      talk.yes();
    }
    _answered();
    onKnown?.call(talk.known);
  }

  void no() {
    if (question == null) return;
    hush();
    if (fixing) {
      fixing = false; // out of the change, back to the question
      _askedAt = _clock();
      _draw();
      _changed();
      return;
    }
    talk.no();
    _answered();
    onKnown?.call(talk.known);
  }

  void edit() {
    final q = question;
    if (q == null) return;
    hush();
    fixing = true;
    fix = q.box;
    fixKey = q.key;
    _draw();
    _changed();
  }

  void rename(String key) {
    if (!fixing) edit();
    if (!fixing) return;
    fixKey = key;
    _draw();
    _changed();
  }

  /// One tap on the still: the box goes there, as big as it was.
  void put(double x, double y) {
    if (!fixing) return;
    final now = fix, w = (now?.w ?? 0.3).clamp(0.12, 0.9), h = (now?.h ?? 0.2).clamp(0.08, 0.9);
    _box(x, y, w, h);
  }

  void size(double by) {
    final now = fix;
    if (!fixing || now == null) return;
    _box(now.cx, now.cy, (now.w * by).clamp(0.08, 1.0), (now.h * by).clamp(0.05, 1.0));
  }

  void _box(double x, double y, double w, double h) {
    fix = AskodoxEyesBox((x - w / 2).clamp(0.0, 1.0), (y - h / 2).clamp(0.0, 1.0), (x + w / 2).clamp(0.0, 1.0), (y + h / 2).clamp(0.0, 1.0));
    _draw();
    _changed();
  }

  void offerDone() {
    hush();
    talk.offerDone();
    _changed();
  }

  void _answered() {
    fixing = false;
    fix = null;
    _tell();
    if (question == null) still = null;
    if (question == null && talk.advice?.box != null && !talk.offered) _again = true;
    _draw();
    _changed();
  }

  void _unanswered() {
    talk.unanswered();
    _askedAt = null;
    still = null;
    _draw();
    _changed();
  }

  /// He says (or taps) what to look for, or simply "look again".
  void again({String want = ''}) {
    hush();
    _want = want;
    _again = true;
    _lookAt = null;
    _failed = 0;
    if (_looks >= _most) _most += askodoxLiveLooks;
    if (quiet != AskodoxLiveQuiet.notHere) quiet = AskodoxLiveQuiet.none;
    if (question != null) {
      talk.unanswered();
      still = null;
      fixing = false;
    }
    talk.offerDone();
    _draw();
    _changed();
  }

  void allow(String how) {
    hush();
    consent = how;
    _changed();
  }

  // ------------------------------------------------------------------------------------------------ the scale's number

  bool _digitsDue(DateTime now) {
    if (_reading || motion.moved || question != null || looking || motion.sideways) return false;
    if (_scaleHere?.display == null) return false;
    return _readAt == null || now.difference(_readAt!) >= Duration(milliseconds: 1500 * slow);
  }

  Future<void> _read(AskodoxLiveFrame f, DateTime now) async {
    final p = _scaleHere, copy = f.copy, turn = _turn, look = _looks;
    if (p?.display == null || copy == null) return;
    _reading = true;
    _readAt = now;
    try {
      final here = _now(p!.display), whole = _now(p.box);
      if (here == null || whole == null) return;
      final near = askodoxLiveWhole(here, visible);
      final lines = await senses.digits(copy, askodoxLiveWhole(whole, visible), near);
      if (_gone || turn != _turn || look != _looks || motion.moved) return;
      scale.read(askodoxLivePick(lines, near: near, decimals: scale.decimals));
      events.scale(scale.shown, _clock());
      _draw();
      _changedLines();
    } catch (_) {
    } finally {
      _reading = false;
    }
  }

  // ------------------------------------------------------------------------------------------------ on / off

  /// Another page, another app, or a rest: silent, and whatever is on its way is dropped.
  void pause() {
    if (_paused) return;
    _paused = true;
    _turn++;
    looking = false;
    hush();
    if (question != null) talk.unanswered();
    still = null;
    fixing = false;
    _track.clear();
    _rings = const [];
    boxes.value = const [];
    _changed();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _firstFrame = null;
    _lookAt = null;
    _grid = null;
    _dueAt = null;
    talk.places = const [];
    _others = const [];
    scale.clear();
    _changed();
  }

  /// Recording: nothing is asked or said (the voice would be in his video); the boxes stay.
  void record(bool on) {
    recording = on;
    _turn++;
    looking = false;
    if (on) {
      hush();
      if (question != null) talk.unanswered();
      still = null;
      fixing = false;
    }
    _draw();
    _changed();
  }

  void _changed() {
    if (!_gone) notifyListeners();
  }

  /// A look came: the page is built again only when a written line changed (the boxes draw themselves).
  void _changedLines() {
    final now = '${events.rows.map((e) => '${e.kind}${e.n}${e.weight}${e.at.millisecondsSinceEpoch}').join('|')}/${scale.unread}';
    if (now == _told) return;
    _told = now;
    _changed();
  }

  /// Width / height of the place on the screen (the still has the same shape).
  double get aspect => _aspect;

  @override
  void dispose() {
    _gone = true;
    _turn++;
    boxes.dispose();
    super.dispose();
  }
}
