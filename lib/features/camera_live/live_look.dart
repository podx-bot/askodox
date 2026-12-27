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
enum AskodoxLiveQuiet { none, usedUp, dayCap, notHere, noNet, noBlur, noAnswer, nothing }

/// After this many looks in a row that brought nothing it waits for him (a turn of the phone, or "look again").
const askodoxLiveGiveUp = 5;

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
  List<AskodoxLivePlace> _named = const [];

  /// The shop's things the server spoke of last, for his words on the bar (also right after a video, before the next look).
  List<AskodoxLivePlace> get named => talk.places.isEmpty ? _named : talk.places;
  String _want = '';
  int _looks = 0, _most = askodoxLiveLooks, _turn = 0, _failed = 0;
  String _told = '';
  bool _seeing = false, _reading = false, _again = false;
  DateTime? _firstFrame, _gridAt, _lookAt, _dueAt, _askedAt, _readAt;

  /// The boxes belong to a picture from before the phone was turned: they stay away until the next answer.
  bool _old = false;
  double? _darkAt; // how bright the picture was when the server found it too dark
  int _darkLooks = 0;

  /// He tapped "look again" and no answer came yet.
  bool tapped = false;
  DateTime _seeAfter = DateTime(2000);
  DateTime _silentTill = DateTime(2000);
  List<int>? _grid;
  List<AskodoxEyesBox> _rings = const [];

  bool get _allowed => consent == 'yes' || consent == 'once';
  bool get _here => !motion.moved && !_old;
  bool get gaveUp => _failed >= askodoxLiveGiveUp;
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
    final moved = motion.moved, had = _rings.isNotEmpty, dark = _darkAt;
    motion.grid(g, now);
    if (motion.moved && !moved) _turnedAway();
    if (dark != null && askodoxLiveBright(g) - dark >= 20) {
      _darkAt = null;
      _again = true; // the light was put on
    }
    _rings = before == null || !motion.still(now) ? const [] : askodoxLiveMoves(before, g, askodoxEyesGridW, askodoxEyesGridH);
    if (had || _rings.isNotEmpty) _draw(); // a phone without the finder draws nothing else
  }

  void turn((double, double, double) v) {
    if (_gone) return;
    final moved = motion.moved, now = _clock();
    motion.turn(v.$1, v.$2, v.$3, now);
    if (motion.moved && !moved) _turnedAway();
    if (_here && question == null && !_paused && talk.places.any((p) => p.box != null)) _draw(); // it stays on its thing
  }

  void lean((double, double, double) v) {
    if (_gone) return;
    final was = motion.sideways;
    motion.gravity(v.$1, v.$2);
    if (was != motion.sideways) _changed();
  }

  /// The picture shows something else now: a box of the last server picture would lie on the wrong thing.
  void _turnedAway() {
    scale.forget();
    _draw();
    _changed();
  }

  Future<void> _see(AskodoxLiveFrame f) async {
    _seeing = true;
    final copy = f.copy, turn = _turn, at = _clock();
    try {
      final seen = copy == null ? null : await senses.see(copy);
      // a look the phone could not do is no look: the boxes stay as they are
      if (_gone || _paused || turn != _turn || seen == null || seen.busy) return;
      _track.look(seen.things);
      events.people(_track.people, at, turnedAt: motion.turnedAt);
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
    final here = _here;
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
  AskodoxEyesBox? _now(AskodoxEyesBox? was) {
    if (was == null) return null;
    final b = _slid(was);
    if (b.cx < 0 || b.cx > 1 || b.cy < 0 || b.cy > 1) return null;
    return AskodoxEyesBox(b.l.clamp(0.0, 1.0), b.t.clamp(0.0, 1.0), b.r.clamp(0.0, 1.0), b.b.clamp(0.0, 1.0));
  }

  AskodoxEyesBox _slid(AskodoxEyesBox b) {
    final (x, y) = motion.slid(_picture);
    final dx = x / visible.w, dy = y / visible.h;
    return AskodoxEyesBox(b.l + dx, b.t + dy, b.r + dx, b.b + dy);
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
        !(_lookAt == null || motion.moved || (_again && !gaveUp));
    if (wait) {
      _dueAt = null;
      return false;
    }
    _dueAt ??= now;
    // a busy counter or a hand may never stand quite still: the picture of that moment is better than silence
    if (!motion.still(now) && now.difference(_dueAt!) < const Duration(seconds: 5)) return false;
    if (_looks >= _most) {
      quiet = AskodoxLiveQuiet.usedUp;
      tapped = false;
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
    if (motion.moved) {
      _old = true;
    } else if (!_old) {
      // the same view: the boxes keep the place the hand swayed them to
      talk.slide(_slid);
      _others = [for (final o in _others) AskodoxLiveOther(o.te, o.en, _slid(o.box))];
    }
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
      if (!answer.read) {
        quiet = AskodoxLiveQuiet.noAnswer; // nothing was looked at: nothing is claimed
        _nothingCame();
        return;
      }
      _want = '';
      _failed = 0;
      _others = answer.others;
      _named = answer.places;
      still = safe;
      talk.looked(answer.places, want: want, turned: _old, dark: answer.dark);
      _old = false;
      final dark = answer.dark.$1.isNotEmpty;
      _darkLooks = dark ? _darkLooks + 1 : 0;
      _darkAt = dark && _grid != null ? askodoxLiveBright(_grid!) : null;
      // a dark or blurred thing is looked at again also when only the light was put on; not for ever
      _again = (dark && _darkLooks < 3) || (talk.advice?.box != null && !talk.offered);
      quiet = dark || answer.others.isNotEmpty || talk.advice != null || talk.places.any((p) => p.box != null)
          ? AskodoxLiveQuiet.none
          : AskodoxLiveQuiet.nothing;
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
      if (turn == _turn) looking = tapped = false;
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
      if (!talk.offer!.quiet) _say(offerLine(t));
    } else if (talk.advice != null && talk.adviceNew && !talk.advice!.quiet) {
      _say(t ? talk.advice!.say.$1 : talk.advice!.say.$2); // never aloud about the cash box, customers stand there
    }
  }

  void _say(String line) {
    if (line.isEmpty || recording || silent) return;
    speak(line);
  }

  String offerLine(bool t) {
    final name = talk.offer?.name(t) ?? '';
    return t
        ? 'ఇక్కడి నుంచి $name సరిగ్గా కనిపించడం లేదు. అక్కడ ఇంకో ఫోన్ పెడదామా? దానిలో ASKODOX, ఇదే Wi-Fi ఉండాలి.'
        : 'The $name is not seen well from here. Shall we put another phone there? It needs ASKODOX and the same Wi-Fi.';
  }

  /// A payment is being said on this phone just now.
  bool get silent => _clock().isBefore(_silentTill);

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

  /// "That is not the scale" about a name on the picture that nobody asked about. False = no such name there.
  bool refuse(String key) {
    if (!talk.refuse(key)) return false;
    hush();
    scale.forget();
    onKnown?.call(talk.known);
    _draw();
    _changed();
    return true;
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
    _turn++; // a look on its way was not asked for this
    looking = false;
    _want = want;
    _again = tapped = true;
    _lookAt = null;
    _failed = _darkLooks = 0;
    talk.open(want);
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
    if (!_allowed) {
      // taken back: a picture still being made does not go, and the names that came from pictures go away
      _turn++;
      looking = tapped = _again = fixing = false;
      _want = '';
      if (question != null) talk.unanswered();
      talk.offerDone();
      talk.places = const [];
      talk.advice = null;
      _others = const [];
      still = null;
      quiet = AskodoxLiveQuiet.none;
      scale.forget();
      _draw();
    } else {
      _lookAt = null; // looked at now, also when the phone stands on the counter and never turns
      _failed = 0;
    }
    _changed();
  }

  // ------------------------------------------------------------------------------------------------ the scale's number

  bool _digitsDue(DateTime now) {
    if (_reading || !_here || question != null || looking || motion.sideways) return false;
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
      final lines = await senses.digits(copy, askodoxLiveWhole(whole, visible), near, scale.decimals);
      if (_gone || turn != _turn || look != _looks || !_here) return;
      scale.read(askodoxLivePick(lines, near: near, decimals: scale.decimals));
      events.scale(scale.stands, _clock());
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
    looking = tapped = false;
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
    _old = true; // he may stand somewhere else now
    talk.places = const [];
    _others = const [];
    scale.forget();
    _changed();
  }

  /// Recording: nothing is asked or said (the voice would be in his video); the boxes stay.
  void record(bool on) {
    recording = on;
    _turn++;
    looking = tapped = false;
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
