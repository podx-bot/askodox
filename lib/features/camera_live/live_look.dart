import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/i18n/app_words.dart';
import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import '../camera_ai/ai_frames.dart' show AskodoxAiYuv;
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox, askodoxEyesGridH, askodoxEyesGridW;
import '../home/presentation/chat_confirm_row.dart' show AskodoxConfirmAnswer, askodoxBareConfirmAnswer;
import '../pos/data/pos_repository.dart' show AskodoxJson, AskodoxPosException;
import 'live_boxes.dart';
import 'live_marks.dart';
import 'live_moments.dart';
import 'live_orders.dart';
import 'live_pictures.dart';
import 'live_sum.dart';
import 'live_talk.dart';
import '../../core/i18n/talk_lines.dart';

export 'live_boxes.dart';
export 'live_marks.dart';
export 'live_moments.dart';
export 'live_orders.dart';
export 'live_talk.dart';

// ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md): the camera goes on and FIRST tells what it sees, numbered in
// red. He says right or not. It asks "what shall I watch?"; he says it in his own words; it does that, live, and shows it.
// The phone boxes people and reads the scale by itself, free; small pictures (faces blurred here) go to the server only after
// his one yes. This class holds the state; the page only draws it and speaks what it is given.

/// 'yes' | 'no' | '' (not asked). A new key on 2026-12-28: the older yes was for one picture at a time.
const askodoxLiveAiPrefs = 'askodox.live.ai.v2';
const askodoxLiveOldAiPrefs = 'askodox.live.ai.v1';

/// {shop: {thing: the name he confirmed or gave}} (before 2026-12-28 a list of things).
const askodoxLiveKnownPrefs = 'askodox.live.places.v1';

/// 'off' = the page's own voice was turned off with the button on the picture.
const askodoxLiveVoicePrefs = 'askodox.live.voice.v1';

const askodoxLiveLookGap = Duration(seconds: 6);

/// He did not answer: it goes on by itself (the question is said in about five of these seconds).
const askodoxLiveWait = Duration(seconds: 20);

/// After this many looks in a row that brought nothing it waits for him (a turn of the phone, or "look again").
const askodoxLiveGiveUp = 5;
const askodoxLiveOrdersMost = 3;

/// A camera frame: the small grey grid is cheap, [copy] takes the whole picture (the camera uses its memory again).
class AskodoxLiveFrame {
  AskodoxLiveFrame({required this.grid, required AskodoxAiYuv? Function() copy}) : _copy = copy;
  final List<int> Function() grid;
  final AskodoxAiYuv? Function() _copy;
  late final AskodoxAiYuv? copy = _copy();
}

/// Where the page stands. off = no picture may go (his no, or this kind of shop): the phone's own boxes only.
enum AskodoxLiveStage { off, looking, names, what, watching }

/// Why the names or the looks are not coming (each has its own written line).
enum AskodoxLiveQuiet { none, dark, dayCap, namesCap, notHere, noNet, noBlur, noAnswer, nothing }

class AskodoxLiveServer {
  const AskodoxLiveServer({required this.look, required this.order, required this.watch, required this.read, this.chat});
  final Future<AskodoxJson> Function(String picture, List<Map<String, Object?>> marks) look;
  final Future<AskodoxJson> Function(Map<String, Object?> body) order, watch;
  final Future<String> Function(String picture, String name) read;

  /// ASKODOX's one brain, for what the camera does not know (his sales, dues, the market): (his words, what was said before) -> the
  /// answer, spoken and shown right here; null = it did not answer.
  final Future<AskodoxLiveTold?> Function(String words, List<(String, String)> before)? chat;
}

/// The one brain's answer. Nothing said and nothing to open = results or a card: only the chat shows those.
class AskodoxLiveTold {
  const AskodoxLiveTold(this.said, {this.open, this.chips = const []});
  final String said;

  /// Opens the page (or the link) the answer is about.
  final void Function()? open;
  final List<String> chips;
}

/// One question and its answer. [books] = the one brain gave it, not the camera's; [asks] = it asked something back.
class AskodoxLiveSaid {
  const AskodoxLiveSaid(this.he, this.you, this.at, {this.books = false, this.asks = false});
  final String he, you;
  final DateTime at;
  final bool books, asks;
}

class AskodoxLiveLook extends ChangeNotifier {
  AskodoxLiveLook({
    required this.senses,
    required this.server,
    required this.say,
    required this.hush,
    required this.te,
    this.keep,
    this.unkeep,
    this.onKnown,
    this.onOrder,
    this.onSeen,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AskodoxLiveSenses senses;
  final AskodoxLiveServer server;

  /// [fixed] = one of the page's own few lines (kept by the voice), else free words. False = the page is silent now.
  final bool Function(String line, {bool fixed}) say;
  final VoidCallback hush;
  final bool Function() te;

  /// Puts a moment away on this phone; gives it back with its picture's name.
  final Future<AskodoxLiveMoment> Function(AskodoxLiveMoment m, Uint8List? picture)? keep;

  /// The weighing written down at that moment goes again (its weight changed afterwards), or the happening of that name: he said
  /// it was not so.
  final Future<void> Function(DateTime at, String te)? unkeep;
  final void Function(Map<String, String> known)? onKnown;
  final void Function(Map<String, Object?>? order)? onOrder;

  /// Every finished look of the phone's own finder (the recording counts people from it: one caller of the finder).
  final void Function(List<AskodoxAiThing> things)? onSeen;
  final DateTime Function() _clock;

  final AskodoxLiveMotion motion = AskodoxLiveMotion();
  final AskodoxLiveTrack _track = AskodoxLiveTrack();
  final AskodoxLiveMarks marks = AskodoxLiveMarks();
  final AskodoxLiveWatch<AskodoxAiYuv> _watch = AskodoxLiveWatch();
  final List<AskodoxLiveOrder> orders = [];

  /// What happened, newest first (this shop, this phone).
  List<AskodoxLiveMoment> moments = [];

  /// What the painter draws over the live picture / over the still.
  final ValueNotifier<List<AskodoxLiveBox>> boxes = ValueNotifier(const []);

  AskodoxLiveStage stage = AskodoxLiveStage.off;
  String consent = '';
  bool recording = false, _paused = false, _gone = false;

  /// 1 = as fast as it can, 3 = warm phone or low battery.
  int slow = 1;
  AskodoxLiveQuiet _quiet = AskodoxLiveQuiet.none;

  /// Why it does not look or does not know. A share that is used up stands until midnight, whatever another look brings.
  AskodoxLiveQuiet get quiet {
    if (_quiet == AskodoxLiveQuiet.notHere || !allowed) return _quiet;
    if (_capped('watch')) return AskodoxLiveQuiet.dayCap;
    final net = _quiet == AskodoxLiveQuiet.noNet || _quiet == AskodoxLiveQuiet.noBlur || _quiet == AskodoxLiveQuiet.noAnswer;
    return _capped('look') && !(net && _happens.isNotEmpty) ? AskodoxLiveQuiet.namesCap : _quiet;
  }

  bool looking = false;

  /// He tapped "look again" and no answer came yet.
  bool tapped = false;

  /// The picture the names belong to.
  Uint8List? still;
  List<AskodoxLiveBox> _stillPeople = const [];

  /// "Which one is wrong?" is open; [picked] = the number he touched.
  bool fixing = false;
  int? picked;

  /// What was heard, the answer to it, and whether it is being worked out.
  String heard = '';
  (String, String) _answer = ('', '');
  (String, String) get answer => _answer;
  set answer((String, String) v) {
    _answer = v;
    answerOpens = null;
    answerChips = const [];
  }

  /// What the one brain offers with its answer: a page, or things to say next.
  void Function()? answerOpens;
  List<String> answerChips = const [];

  /// He asked and an answer stands there (or is coming).
  bool get answered => heard.isNotEmpty && (thinking || answer.$1.isNotEmpty);
  bool thinking = false, notCamera = false;

  /// He holds the button (or types): nothing is said, no card changes.
  bool listening = false;

  /// His words that did not reach the server (no net): sent again by themselves.
  String unsent = '';

  /// Not he but the time limit ended his words: they go only when he says so.
  bool cutOff = false;
  String _first = ''; // said before the first look was answered
  DateTime _saidAt = DateTime(2000);

  /// The last three things that were said, five minutes long: "and for two kilos?" goes on with them.
  final List<AskodoxLiveSaid> _talk = [];

  /// What the camera saw when he let the button go: whatever he asks is about that.
  Future<Uint8List?>? _sight;
  DateTime _sightAt = DateTime(2000);
  Completer<AskodoxAiYuv?>? _wantSight;

  /// The order he is changing (its row's సరిచెయ్యి): the next words are about it.
  String changing = '';

  /// A fourth work, a fifth: each waits until he ends one of the three (which one, he says), the oldest first.
  final List<AskodoxLiveOrder> queued = [];

  /// HE ended the work (ముగించు, ఇది ముగించు, "enough"): nothing starts by itself until he says something new.
  bool _ended = false;

  /// "I show you another side": the look waits until the phone was turned.
  bool turnFirst = false;

  /// Used up for the day: {'look' | 'watch' | 'read': that day}. Each has its own limit.
  final Map<String, int> _full = {};
  int _words = 0; // his words on their way belong to this round

  /// "Like yesterday?"
  AskodoxLiveOrder? recall;
  Map<String, Object?>? lastOrder;

  /// What goes on in front of the camera now.
  (String, String) now = ('', '');
  String missedLine = '';

  /// Ready examples for this place, from the server.
  List<(String, String)> can = const [];
  List<AskodoxLivePlace> choices = const [];
  (String, String) _darkLine = ('', '');
  (String, String) get darkLine => _darkLine;

  AskodoxEyesBox visible = const AskodoxEyesBox(0, 0, 1, 1);
  double _aspect = 0.5625, _picture = 0.5625;
  int _looks = 0, _watched = 0, _turn = 0, _failed = 0, _watchFailed = 0, _next = 0;
  String _told = '';
  bool _seeing = false, _reading = false, _again = false;
  DateTime? _firstFrame, _gridAt, _lookAt, _dueAt, _askedAt, _awayAt, _outAt, _shiftAt, _movedAt, _cellsAt;
  DateTime _touched = DateTime(2000);

  /// The marks belong to a picture from before the phone was turned: they stay away until the next answer.
  bool _old = false;
  double? _darkAt; // how bright the picture was when the server found it too dark
  int _darkLooks = 0;
  DateTime _seeAfter = DateTime(2000), _silentTill = DateTime(2000), _voiceTill = DateTime(2000);
  (String, DateTime, bool)? _waiting;
  List<int>? _grid, _lookedGrid;
  List<AskodoxEyesBox> _rings = const [];
  final List<Map<String, Object?>> _toldEvents = [];

  /// How many people the phone's own finder saw, each time that changed: the server believes no "somebody came" against it.
  final List<(DateTime, int)> _crowd = [];
  DateTime? _seenAt;

  /// When the phone was last not standing still: pictures taken in a hand differ without anything having happened.
  DateTime? _heldAt;

  /// What he said was not so (the newest four).
  final List<(String, DateTime)> _wrong = [];

  bool get allowed => consent == 'yes';
  static int _day(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  bool _capped(String what) => _full[what] == _day(_clock());
  bool get _here => !motion.moved && !_old;
  bool get gaveUp => _failed >= askodoxLiveGiveUp;
  bool get people => _track.people > 0;
  int get peopleNow => _track.people;

  /// He gave it work himself (not what it does while he says nothing).
  bool get ordered => orders.any((o) => !o.auto);
  bool get watching => stage == AskodoxLiveStage.watching;

  /// "What shall I watch?" is still open.
  bool get asksWhat => stage == AskodoxLiveStage.what || (watching && !ordered);
  bool get asks => stage == AskodoxLiveStage.names || stage == AskodoxLiveStage.what;

  /// The question's own picture is shown: he turned the phone while he reads, or he puts a name right.
  bool get showStill => still != null && (fixing || (stage == AskodoxLiveStage.names && !_here));

  /// The place on the screen and the shape (width / height) of the camera's picture.
  void view({required double picture, required double screen}) {
    _aspect = screen;
    _picture = picture;
    visible = askodoxLiveVisible(picture, screen);
  }

  /// Width / height of the place on the screen (the still has the same shape).
  double get aspect => _aspect;

  // ------------------------------------------------------------------------------------------------ the camera's frames

  void frame(AskodoxLiveFrame f) {
    if (_paused || _gone) return;
    final now = _clock();
    _firstFrame ??= now;
    if (_gridAt == null || now.difference(_gridAt!) >= Duration(milliseconds: 500 * slow)) {
      _gridAt = now;
      _newGrid(f, now);
    }
    if (_wantSight case final want?) {
      _wantSight = null;
      want.complete(f.copy);
    }
    if (!_seeing && !now.isBefore(_seeAfter)) unawaited(_see(f));
    if (!_reading) {
      final o = _digitsDue(f, now);
      if (o != null) unawaited(_read(o, f, now));
    }
    if (_watchDue(now)) unawaited(_look3(f, now));
    if (_lookDue(now)) unawaited(_look(f, now));
  }

  void _newGrid(AskodoxLiveFrame f, DateTime now) {
    final g = f.grid(), before = _grid, moved = motion.moved, had = _rings.isNotEmpty, dark = _darkAt;
    _grid = g;
    motion.grid(g, now);
    if (motion.moved && !moved) _turnedAway(now);
    if (dark != null && askodoxLiveBright(g) - dark >= 20) {
      _darkAt = null;
      _again = true; // the light was put on: looked at now
      _lookAt = null;
      _failed = 0;
    }
    final still = motion.still(now);
    if (!still) _heldAt = now;
    final moves = before == null || !still ? const <AskodoxEyesBox>[] : askodoxLiveMoves(before, g, askodoxEyesGridW, askodoxEyesGridH, least: 5);
    if (moves.isNotEmpty) _movedAt = now;
    if (_happens.isNotEmpty) {
      final places = _places();
      var change = 0.0;
      if (before != null && !still) {
        change = 0.001; // the phone is in his hand: something always moves
      } else if (places != null) {
        // the same part the look will show: a hand that comes from the side counts, also when the mark sits a little off
        final part = places.isEmpty ? null : askodoxLiveWhole(askodoxLiveRound(places), visible);
        for (final m in moves) {
          change += part == null ? m.area : part.cover(m);
        }
      }
      _watch.see(now, change, () => f.copy);
    }
    _shifted(g, now, still);
    if (stage != AskodoxLiveStage.off) return;
    _rings = [for (final m in moves) if (m.area * askodoxEyesGridW * askodoxEyesGridH >= 14) m];
    if (had || _rings.isNotEmpty) _draw(); // a phone without the finder draws nothing else
  }

  /// The phone stands still and yet an ordered thing's place looks quite different for ten seconds: somebody moved it.
  void _shifted(List<int> g, DateTime now, bool still) {
    final then = _lookedGrid;
    if (then == null || !still || !watching || !_here) {
      _shiftAt = null;
      return;
    }
    final off = _orderedMarks.any((m) {
      final b = m.box;
      if (b == null || !m.fixed) return false;
      final w = askodoxLiveWhole(b, visible);
      final x0 = (w.l * askodoxEyesGridW).floor().clamp(0, askodoxEyesGridW - 1), x1 = (w.r * askodoxEyesGridW).ceil().clamp(x0 + 1, askodoxEyesGridW);
      final y0 = (w.t * askodoxEyesGridH).floor().clamp(0, askodoxEyesGridH - 1), y1 = (w.b * askodoxEyesGridH).ceil().clamp(y0 + 1, askodoxEyesGridH);
      final a = <int>[], c = <int>[];
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          a.add(then[y * askodoxEyesGridW + x]);
          c.add(g[y * askodoxEyesGridW + x]);
        }
      }
      return askodoxLiveChanged(a, c) >= 0.5;
    });
    if (!off) {
      _shiftAt = null;
    } else if (now.difference(_shiftAt ??= now) >= const Duration(seconds: 10)) {
      _shiftAt = null;
      _again = true;
    }
  }

  void turn((double, double, double) v) {
    if (_gone) return;
    final moved = motion.moved, now = _clock();
    motion.turn(v.$1, v.$2, v.$3, now);
    if (motion.moved && !moved) _turnedAway(now);
    if (_here && !_paused && !showStill && marks.rows.any((m) => m.box != null)) _draw(); // it stays on its thing
  }

  void lean((double, double, double) v) {
    if (_gone) return;
    final was = motion.sideways;
    motion.gravity(v.$1, v.$2);
    if (was != motion.sideways) _changed();
  }

  /// The picture shows something else now: a mark of the last picture would lie on the wrong thing.
  void _turnedAway(DateTime now) {
    for (final o in orders) {
      o.digits.clear(all: true);
    }
    _outAt ??= now;
    _watch.clear(); // the picture before it shows another place: beside the next one everything there would be "new"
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
      final t = _clock();
      if (_crowd.isEmpty || _crowd.last.$2 != _track.people || t.difference(_seenAt ?? t) > const Duration(seconds: 6)) _crowd.add((t, _track.people));
      if (_crowd.length > 200) _crowd.removeRange(0, 100);
      _seenAt = t;
      onSeen?.call(seen.things);
      if (people && (asks || watching)) marks.seePeople();
      _draw();
      _changedLines();
    } catch (_) {
    } finally {
      _seeing = false;
      _seeAfter = _clock().add(Duration(milliseconds: (recording ? 700 : 200) * slow));
    }
  }

  /// The boxes on the screen: the numbered marks in red, and every person with the people's number.
  void _draw() {
    final t = te();
    if (stage == AskodoxLiveStage.off || (stage == AskodoxLiveStage.looking && marks.rows.isEmpty)) {
      final mine = _track.shown(visible, t);
      boxes.value = [
        for (final r in _rings)
          if (askodoxLiveSeen(r, visible) case final b? when !mine.any((o) => o.box.cover(b) > 0))
            AskodoxLiveBox(b, AskodoxLiveKind.move, askodoxWords(t, 'కదలిక', 'Movement')),
        ...mine,
      ];
      return;
    }
    if (showStill) {
      boxes.value = [
        ..._stillPeople,
        for (final m in marks.rows)
          if (m.box != null) _box(m, m.box!, t),
      ];
      return;
    }
    final man = marks.people;
    final crowd = [for (final b in _track.shown(visible, t)) if (b.kind == AskodoxLiveKind.person) b];
    boxes.value = [
      if (man != null)
        for (final (i, b) in crowd.indexed) AskodoxLiveBox(b.box, AskodoxLiveKind.mark, i == 0 ? man.name(t) : '', n: man.n, id: b.id), // the name once
      if (_here)
        for (final m in marks.rows)
          if (_now(m.box) case final b?) _box(m, b, t),
    ];
  }

  AskodoxLiveBox _box(AskodoxLiveMark m, AskodoxEyesBox b, bool t) {
    var value = '';
    for (final o in orders) {
      if (o.number && o.marks.contains(m.n)) value = o.digits.shown(m.key == 'scale');
    }
    final name = m.name(t);
    return AskodoxLiveBox(b, picked == m.n ? AskodoxLiveKind.picked : AskodoxLiveKind.mark, name.isEmpty ? '?' : (m.sure ? name : '$name?'), n: m.n, value: value);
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

  // ------------------------------------------------------------------------------------------------ the look that names things

  bool _lookDue(DateTime now) {
    final first = _firstFrame;
    // while he answers, the picture he answers about stays
    if (turnFirst && motion.moved) {
      turnFirst = false;
      _lookAt = null;
    }
    final wait = !allowed || looking || listening || stage == AskodoxLiveStage.names || fixing || turnFirst || motion.sideways || _capped('look') ||
        _quiet == AskodoxLiveQuiet.notHere || first == null || now.difference(first) < const Duration(seconds: 1) ||
        (_lookAt != null && now.difference(_lookAt!) < (_looks > 60 ? const Duration(seconds: 30) : askodoxLiveLookGap * (1 + math.min(_failed, 4)))) ||
        !(_lookAt == null || motion.moved || (_again && (!gaveUp || _unasked)) || _long(now));
    if (wait) {
      _dueAt = null;
      return false;
    }
    _dueAt ??= now;
    // a busy counter or a hand may never stand quite still: the picture of that moment is better than silence
    return motion.still(now) || now.difference(_dueAt!) >= const Duration(seconds: 5);
  }

  /// The picture never reached the server: that is no reason to give up ("as soon as the net is back I look by myself").
  bool get _unasked => _quiet == AskodoxLiveQuiet.noNet || _quiet == AskodoxLiveQuiet.noBlur;

  /// The same view for long: is everything still where it was?
  bool _long(DateTime now) {
    final at = _lookAt, moved = _movedAt;
    if (at == null || !watching) return false;
    final since = now.difference(at);
    return since >= const Duration(minutes: 10) || (since >= const Duration(minutes: 3) && moved != null && moved.isAfter(at));
  }

  Future<void> _look(AskodoxLiveFrame f, DateTime now) async {
    final copy = f.copy;
    if (copy == null) return;
    final turn = _turn, seen = visible;
    looking = true;
    _again = false;
    _lookAt = now;
    _dueAt = null;
    _looks++;
    final turned = motion.moved || _old;
    if (motion.moved) _watch.clear();
    if (motion.moved) {
      _old = true;
    } else if (!_old) {
      marks.slide(_slid); // the same view: the marks keep the place the hand swayed them to
    }
    motion.looked();
    _lookedGrid = _grid;
    final crowd = [for (final b in _track.shown(visible, te())) if (b.kind == AskodoxLiveKind.person) b.box];
    _changed();
    bool stale() => _gone || turn != _turn;
    try {
      final safe = await senses.picture(copy, seen);
      if (stale()) return;
      if (safe == null) return _nothingCame(AskodoxLiveQuiet.noBlur);
      final got = AskodoxLiveAnswer.from(await server.look(base64Encode(safe), [for (final m in marks.rows) if (m.key.isEmpty && m.te.isNotEmpty) m.toJson()]));
      if (stale()) return;
      if (!got.read) return _nothingCame(AskodoxLiveQuiet.noAnswer); // nothing was looked at: nothing is claimed
      _failed = 0;
      choices = got.places;
      if (got.can.isNotEmpty) can = got.can;
      marks.looked(got, turned: turned, ordered: {for (final o in orders) ...o.marks}, people: people);
      if (!fixing) {
        still = safe;
        final n = marks.people?.n;
        _stillPeople = [if (n != null) for (final (i, b) in crowd.indexed) AskodoxLiveBox(b, AskodoxLiveKind.mark, i == 0 ? marks.people!.name(te()) : '', n: n)];
      }
      _old = false;
      final out = _outAt;
      _outAt = null;
      for (final o in orders) {
        o.digits.clear();
        if (out != null && now.difference(out) > const Duration(minutes: 1)) o.weighs.lost();
      }
      _tie();
      final dark = got.dark.$1.isNotEmpty;
      _darkLine = got.dark;
      _darkLooks = dark ? _darkLooks + 1 : 0;
      _darkAt = dark && _grid != null ? askodoxLiveBright(_grid!) : null;
      final found = marks.rows.any((m) => m.box != null || m.people);
      _quiet = dark ? AskodoxLiveQuiet.dark : (found ? AskodoxLiveQuiet.none : AskodoxLiveQuiet.nothing);
      if (dark && _darkLooks == 1) _voice(te() ? got.dark.$1 : got.dark.$2, fixed: true);
      // too dark, or nothing known yet: again, but not for ever
      _again = (dark && _darkLooks < 3) || (!found && stage == AskodoxLiveStage.looking);
      if (!found && stage == AskodoxLiveStage.looking) _failed++;
      if (found && stage == AskodoxLiveStage.looking) _names();
    } on AskodoxPosException catch (e) {
      if (stale()) return;
      if (e.code == 'daily_cap') _full['look'] = _day(now);
      _nothingCame(switch (e.code) {
        'daily_cap' => AskodoxLiveQuiet.none, // [quiet] says it, until midnight
        'no_guess' || 'permission' => AskodoxLiveQuiet.notHere,
        _ => e.kind == 'permission' ? AskodoxLiveQuiet.notHere : AskodoxLiveQuiet.noNet,
      });
      _noNames();
    } catch (_) {
      if (stale()) return;
      _nothingCame(AskodoxLiveQuiet.noNet);
    } finally {
      if (turn == _turn) looking = tapped = false;
      if (!_gone) {
        _draw();
        _changed();
      }
    }
  }

  /// No picture went, or no answer came: tried again by itself, each time a little later, and not counted as a look.
  void _nothingCame(AskodoxLiveQuiet why) {
    _quiet = why;
    _failed++;
    _looks--;
    _again = true;
    if (why == AskodoxLiveQuiet.notHere) {
      stage = AskodoxLiveStage.off;
      _drop((_) => true);
      _first = unsent = heard = ''; // nobody here may answer them
      return;
    }
    // what he said meanwhile does not wait for a picture that is not coming
    if (_first.isNotEmpty) unawaited(_sendFirst());
  }

  /// No new names today: it does not stand there "looking", he can still say what to watch.
  void _noNames() {
    if (!allowed || !_capped('look') || stage != AskodoxLiveStage.looking) return;
    tapped = _again = false;
    _what(said: !thinking && _first.isEmpty);
  }

  // ------------------------------------------------------------------------------------------------ "1 scale, 2 cash box, 3 people: right?"

  void _names() {
    if (_first.isNotEmpty) {
      stage = AskodoxLiveStage.names;
      _askedAt = _clock();
      unawaited(_sendFirst()); // he said already what he wants
      return;
    }
    // first it tells what it sees; only "the same as last time?" may take the place of "right?"
    final last = marks.allKnown ? _fromLast() : null;
    if (last != null) {
      marks.agree();
      recall = last;
      stage = AskodoxLiveStage.what;
      _ask('${marks.seen(te())} ${recallLine(te(), aloud: true)}'.trim());
      return;
    }
    stage = AskodoxLiveStage.names;
    _ask(marks.aloud(te()));
  }

  void _ask(String line, {bool fixed = false}) {
    _askedAt = _clock();
    if (line.isNotEmpty) _voice(line, fixed: fixed);
  }

  /// "Yes, right" ([quietly] = he did not answer, the sure ones stand).
  void yes({bool quietly = false}) {
    if (!quietly) touched();
    if (recall != null) return _begin([recall!]);
    if (stage != AskodoxLiveStage.names) return;
    if (!quietly) hush();
    _closeFix();
    marks.agree();
    _known();
    _what();
  }

  /// "Fix a name" / "something else": to "like last time?" = "what then?"; to the names = "which one is wrong? touch it, or say its number".
  void fix() {
    touched();
    hush();
    if (recall != null) return _what();
    if (marks.rows.isEmpty) return again();
    fixing = true;
    picked = null;
    _draw();
    _changed();
  }

  /// "Done": the names are right now.
  void fixed() {
    touched();
    _closeFix();
    if (stage == AskodoxLiveStage.names) return marks.rows.isEmpty ? again() : yes();
    _draw();
    _changed();
  }

  /// A finger on the picture: on a mark = that one is put right, at any time; while names are put right also a new mark there.
  void touch(double x, double y) {
    if (!asks && !watching) return;
    var at = (x, y);
    if (!showStill && !fixing) {
      if (!_here) return;
      final (dx, dy) = motion.slid(_picture);
      at = (x - dx / visible.w, y - dy / visible.h); // the marks slid with the hand
    }
    final m = marks.touched(at.$1, at.$2) ?? (fixing ? marks.put(at.$1, at.$2) : null);
    if (m != null) pick(m.n);
  }

  void pick(int n) {
    touched();
    hush();
    recall = null;
    fixing = true;
    _dropUnnamed(except: n);
    picked = n;
    _draw();
    _changed();
  }

  void _dropUnnamed({int except = 0}) => marks.rows.removeWhere((m) => m.te.isEmpty && m.n != except);

  void name(String te, String en, {String key = ''}) {
    final n = picked;
    if (n == null) return;
    touched();
    marks.rename(n, te, en, key: key);
    picked = null;
    _again = true; // looked at with that name in mind: its digits, and whether it is seen well
    _known();
    _tie();
    _draw();
    _changed();
  }

  void remove(int n) {
    touched();
    _remove(n);
    picked = null;
    _known();
    final more = fixing;
    if (_next1()) fixing = more; // he may want to put another name right
    if (watching && orders.isEmpty) return _what();
    _draw();
    _changed();
  }

  void _remove(int n) {
    marks.remove(n);
    final about = {for (final o in orders) if (o.marks.contains(n)) o.id};
    for (final o in orders) {
      if (about.contains(o.id)) o.marks = [...o.marks]..remove(n);
    }
    _drop((o) => about.contains(o.id) && o.marks.isEmpty);
    for (final o in queued.where((o) => o.marks.contains(n)).toList()) {
      o.marks = [...o.marks]..remove(n);
      if (o.marks.isEmpty) queued.remove(o);
    }
  }

  /// Orders go, but not what they wrote down: an unfinished weighing and the numbers read stay under "what happened".
  void _drop(bool Function(AskodoxLiveOrder) which) {
    for (final o in orders.where(which).toList()) {
      _closeBook(o);
      orders.remove(o);
    }
  }

  /// "All wrong, look again" ([wrong]) / "I show you another side" ([side]: it waits for the turn). Nothing is banned.
  void again({bool wrong = false, bool side = false}) {
    touched();
    hush();
    _turn++; // a look on its way was not asked for this
    if (wrong) _wordsOver(); // nor do the numbers in what he said fit any more
    looking = false;
    _closeFix();
    recall = null;
    if (wrong) marks.startOver();
    if (!marks.agreed) {
      marks.rows.removeWhere((m) => !m.his);
      if (allowed) stage = AskodoxLiveStage.looking;
      still = null;
    }
    _again = tapped = true;
    _lookAt = null;
    _askedAt = stage == AskodoxLiveStage.what && !_ended ? _clock() : null;
    turnFirst = side && !motion.moved && !_capped('look');
    if (turnFirst) _voice(turnLine(te()), fixed: true);
    _failed = _darkLooks = 0;
    if (_quiet != AskodoxLiveQuiet.notHere) _quiet = AskodoxLiveQuiet.none;
    if (_capped('look')) tapped = _again = false;
    _noNames();
    _draw();
    _changed();
  }

  /// What he said before counts no more, also what is on its way.
  void _wordsOver() {
    _words++;
    thinking = false;
    _first = unsent = heard = '';
    _sight = _unsentSight = null;
    answer = ('', '');
    cutOff = notCamera = false;
  }

  static String turnLine(bool te) => askodoxWords(te, 'సరే, ఫోన్‌ని ఆ వైపు తిప్పండి.', 'All right, turn the phone to that side.');

  void _closeFix() {
    _dropUnnamed();
    fixing = false;
    picked = null;
  }

  void _known() => onKnown?.call(marks.known);

  // ------------------------------------------------------------------------------------------------ "what shall I watch?"

  static String whatLine(bool te) => askodoxWords(te, 'ఇప్పుడు ఏం చూడమంటారు?', 'What shall I watch now?');

  /// With how he wanted it worked out: yesterday's price is never taken without his seeing and hearing it.
  String recallLine(bool te, {bool aloud = false}) {
    final o = recall;
    if (o == null) return '';
    var how = o.calc?.plain(te, scale: _markOf(o)?.key == 'scale' || o.calc!.show.contains('₹')) ?? '';
    if (aloud) {
      how = how
          .replaceAll('×', askodoxWords(te, 'ఇంటూ', 'times'))
          .replaceAll('÷', askodoxWords(te, 'బై', 'divided by'))
          .replaceAll('−', askodoxWords(te, 'మైనస్', 'minus'));
    }
    return '${te ? 'పోయినసారిలాగే చూడనా? ${o.te}' : askodoxFill('Shall I do the same as last time? {0}', [o.en])}${how.isEmpty ? '' : aloud ? ', $how' : ' ($how)'}';
  }

  void _what({bool said = true}) {
    _closeFix();
    recall = null;
    stage = AskodoxLiveStage.what;
    _askedAt = _ended ? null : _clock();
    if (said) _voice(whatLine(te()), fixed: true);
    _draw();
    _changed();
  }

  /// He says nothing: the weights when a scale is there, and always what goes on here.
  void _byItself() {
    final t = _clock(), scale = marks.display, any = askodoxLiveAnything(te());
    _begin([
      if (scale != null)
        AskodoxLiveOrder(_id(), kind: 'number', te: '${scale.te} మీద ప్రతి బరువు', en: 'Every number on the ${scale.en}', what: 'the number on the display', marks: [scale.n], auto: true, since: t),
      AskodoxLiveOrder(_id(), kind: 'happens', te: any.te, en: any.en, what: any.what, auto: true, since: t),
    ]);
    answer = ('మీరు చెప్పేదాకా ఇది చూస్తున్నాను. వేరేది కావాలంటే చెప్పండి.', 'I watch this until you tell me. Say it when you want something else.');
    _saidAt = t;
    _voice(te() ? answer.$1 : answer.$2, fixed: true);
    _changed();
  }

  String _id() => String.fromCharCode(97 + (_next++ % 26));

  AskodoxLiveOrder? _fromLast() {
    final o = lastOrder;
    if (o == null || '${o['te'] ?? ''}'.isEmpty || '${o['kind'] ?? ''}'.isEmpty) return null;
    if (o['kind'] == 'number' && marks.display == null) return null;
    return AskodoxLiveOrder(_id(), kind: '${o['kind']}', te: '${o['te']}', en: '${o['en'] ?? o['te']}', what: '${o['what'] ?? ''}',
        calc: AskodoxLiveCalc.from(o['calc']), since: _clock());
  }

  void _begin(List<AskodoxLiveOrder> more, {bool replace = false, Set<String> instead = const {}}) {
    if (more.isEmpty) return;
    _closeFix();
    recall = null;
    if (!marks.agreed) {
      marks.agree();
      _known();
    }
    _ended = false;
    final own = more.where((o) => !o.auto).lastOrNull;
    bool goes(AskodoxLiveOrder o) => replace || (own != null && o.auto) || instead.contains(o.id);
    _tie(more);
    for (final o in more) {
      // the same work, changed: what it wrote and counted goes with it, nothing is counted twice and nothing is lost
      final was = orders.where((w) => goes(w) && w.number == o.number && (w.id == o.was || (o.number && w.marks.any(o.marks.contains)))).firstOrNull;
      if (was != null) o.takeBook(was);
    }
    _drop((o) => goes(o) && !more.any((n) => identical(n.weighs, o.weighs)));
    orders.removeWhere(goes);
    if (!orders.any((o) => o.id == changing)) changing = '';
    if (replace) queued.clear();
    void start(AskodoxLiveOrder o) {
      if (o.number && _markOf(o)?.key != 'scale') o.digits.ai = true; // the phone's own reader knows weights only
      o.work(); // also what lies on the scale just now
      orders.add(o);
    }

    for (final o in more) {
      if (orders.length < askodoxLiveOrdersMost) {
        start(o);
      } else if (!queued.any((q) => q.te == o.te)) {
        queued.add(o); // none of his works is ended for him
      }
    }
    while (queued.isNotEmpty && orders.length < askodoxLiveOrdersMost) {
      start(queued.removeAt(0)); // his change freed more places than it needed
    }
    if (own != null) onOrder?.call(lastOrder = {'kind': own.kind, 'te': own.te, 'en': own.en, 'what': own.what, if (own.calc case final c?) 'calc': c.toJson()});
    stage = AskodoxLiveStage.watching;
    _askedAt = null;
    missedLine = '';
    _watch.clear();
    _tie();
    _draw();
    _changed();
  }

  /// A display's order belongs to the thing with the digits, also when that is seen only later.
  void _tie([List<AskodoxLiveOrder>? some]) {
    for (final o in some ?? orders) {
      if (!o.number || o.marks.any((n) => marks.at(n) != null)) continue;
      final d = marks.display;
      if (d == null) continue;
      o.marks = [d.n];
      o.digits.ai = d.key != 'scale';
    }
  }

  /// "ఇది ముగించు" on an order's row.
  void end(String id) {
    touched();
    _drop((o) => o.id == id);
    if (changing == id) changing = '';
    if (_next1()) return;
    if (orders.isEmpty) return endAll();
    if (_happens.isEmpty) now = ('', ''); // nobody looks any more
    _watch.clear();
    _draw();
    _changed();
  }

  /// "Three at a time": what waits, and what lets it begin.
  String fullLine(bool te) {
    if (queued.isEmpty) return '';
    final all = [for (final o in queued) te ? o.te : askodoxInWords(o.en)].join('; ');
    if (queued.length > 1) {
      return te
          ? 'ఒకేసారి మూడు పనులే చూడగలను. ఒక్కోదాని పక్కన "ఇది ముగించు" నొక్కితే ఇవి వరుసగా మొదలవుతాయి: $all.'
          : askodoxFill('I can watch three things at a time. Tap "End this" beside one and these begin, one after the other: {0}.', [all]);
    }
    return te
        ? 'ఒకేసారి మూడు పనులే చూడగలను. ఒకదాని పక్కన "ఇది ముగించు" నొక్కితే ఇది మొదలవుతుంది: $all.'
        : askodoxFill('I can watch three things at a time. Tap "End this" beside one and this begins: {0}.', [all]);
  }

  /// The work that waited for a place begins.
  bool _next1() {
    if (queued.isEmpty || orders.length >= askodoxLiveOrdersMost) return false;
    _begin([queued.removeAt(0)]);
    return true;
  }

  /// ముగించు: nothing is watched any more, and it asks again.
  void endAll() {
    touched();
    hush();
    _ended = true;
    _wordsOver();
    queued.clear();
    _drop((_) => true);
    changing = '';
    now = ('', '');
    _toldEvents.clear();
    _wrong.clear();
    _watch.clear();
    _what();
  }

  /// సరిచెయ్యి on an order's row: the next words are about it.
  void change(String id) {
    touched();
    hush();
    changing = changing == id ? '' : id;
    _changed();
  }

  // ------------------------------------------------------------------------------------------------ his words

  /// He is here: the voice comes back, a question waits for him.
  void touched() {
    _touched = _clock();
    if (_askedAt != null) _askedAt = _touched;
  }

  void listen(bool on) {
    if (listening == on) return;
    listening = on;
    touched();
    if (on) {
      _sight = null;
      hush();
    } else if (_sight == null) {
      letGo();
    }
    _changed();
  }

  /// He lets the button go: the picture that goes with his words is of now, not of when they have been written down.
  void letGo() {
    if (!allowed) return;
    _sightAt = _clock();
    _sight = _seen();
  }

  /// The picture of this moment, faces blurred on this phone; null = there is none that may go.
  Future<Uint8List?> _seen() async {
    if (showStill) return still; // he speaks about the picture that stands there
    final want = _wantSight ??= Completer<AskodoxAiYuv?>(), seen = visible;
    final frame = await want.future.timeout(const Duration(milliseconds: 700), onTimeout: () {
      if (identical(_wantSight, want)) _wantSight = null;
      return null;
    });
    if (frame == null || _gone || !allowed) return null;
    try {
      return await senses.picture(frame, seen);
    } catch (_) {
      return null;
    }
  }

  /// What the two buttons under the open question say, said by mouth: the tap itself, no server.
  AskodoxConfirmAnswer? _buttonSaid(String text) {
    final said = text.toLowerCase().replaceAll(RegExp(r'[.,!?।]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    bool one(List<String> lines) => lines.any((l) => l == said);
    if (recall != null) {
      if (one(['అవును అలాగే', 'yes the same', askodoxWordsFor('Yes, the same').toLowerCase().replaceAll(',', '')])) return AskodoxConfirmAnswer.yes;
      return one(['వేరేది', 'something else', askodoxWordsFor('Something else').toLowerCase()]) ? AskodoxConfirmAnswer.no : null;
    }
    return stage == AskodoxLiveStage.names && one(['పేరు మారుస్తా', 'పేరు మార్చు', 'fix a name', askodoxWordsFor('Fix a name').toLowerCase()])
        ? AskodoxConfirmAnswer.edit
        : null;
  }

  /// What he said or typed, in any words.
  Future<void> hear(String words) async {
    final text = words.trim();
    touched();
    if (text.isEmpty || !allowed) return;
    hush();
    final again = text == unsent ? _unsentSight : null; // "send it now": with the picture he said it about
    heard = text;
    answer = ('', '');
    unsent = '';
    cutOff = false;
    notCamera = false;
    // "yes" just after the one brain asked him something is for that
    final books = _talk.isNotEmpty && _talk.last.asks && _touched.difference(_talk.last.at) < const Duration(minutes: 1);
    final bare = asks && !fixing && !books ? (_buttonSaid(text) ?? askodoxBareConfirmAnswer(text)) : null;
    if (bare != null && (stage == AskodoxLiveStage.names || recall != null)) {
      heard = '';
      return bare == AskodoxConfirmAnswer.yes ? yes() : fix();
    }
    if (stage == AskodoxLiveStage.looking && marks.rows.isEmpty && quiet == AskodoxLiveQuiet.none) {
      _first = _first.isEmpty ? text : '$_first. $text'; // "one moment, first I look"
      _saidAt = _touched;
      _changed();
      return;
    }
    await _send(text, kept: again);
  }

  Future<void> _sendFirst() async {
    final text = _first;
    _first = '';
    if (text.isNotEmpty) await _send(text);
  }

  /// The time limit ended it, not he: shown with the send button, never done by itself.
  void heardOnly(String words) {
    if (words.trim().isEmpty || !allowed) return;
    heard = unsent = words.trim();
    _unsentSight = _sight;
    answer = ('', '');
    cutOff = true;
    _changed();
  }

  /// Said, and waiting for the first look.
  bool get waitsForLook => _first.isNotEmpty;

  void forgetWords() {
    unsent = _first = heard = '';
    notCamera = cutOff = false;
    _changed();
  }

  Future<void> _send(String text, {int tries = 0, Future<Uint8List?>? kept}) async {
    if (thinking) {
      _first = _first.isEmpty ? text : '$_first. $text'; // one after the other, none is lost
      return;
    }
    final round = _words;
    bool late() => _gone || round != _words || !allowed;
    final about = fixing ? picked : null;
    final altered = changing;
    final asked = about != null ? 'fix' : (stage == AskodoxLiveStage.names || fixing ? 'names' : (asksWhat ? 'what' : ''));
    // [kept] = words sent once more, with the picture they were said about
    final sight = kept ?? (_sight != null && _clock().difference(_sightAt) < const Duration(seconds: 30) ? _sight! : _seen());
    _sight = null;
    thinking = true;
    _saidAt = _clock();
    _changed();
    _talk.removeWhere((t) => _saidAt.difference(t.at) > const Duration(minutes: 5));
    try {
      final picture = await sight.timeout(const Duration(seconds: 4), onTimeout: () => null);
      if (late()) return;
      final out = await server.order({
        'words': text,
        'marks': [for (final m in marks.rows) if (m.te.isNotEmpty) m.toJson()],
        'orders': [for (final o in orders) {'id': o.id, 'te': o.te, 'en': o.en, 'what': o.what, 'n': o.marks, if (o.calc case final c?) 'calc': c.toJson()}],
        'sums': true, // the brain says how, this phone works it out
        if (_talk.isNotEmpty) 'talk': [for (final t in _talk) {'he': t.he, 'you': t.you, 'books': t.books}],
        if (picture != null) 'data': base64Encode(picture),
        'facts': facts(),
        'asked': asked,
        'about': about ?? 0,
        if (altered.isNotEmpty) 'changing': altered,
      });
      if (late()) return;
      if (out['read'] == true && out['not_camera'] == true) {
        if (server.chat case final chat?) {
          final told = await chat(text, [for (final t in _talk) (t.he, t.you)]);
          if (late()) return;
          thinking = false;
          _touched = _saidAt = _clock();
          unsent = '';
          heard = text;
          if (told == null) {
            answer = ('దీనికి ఇప్పుడు జవాబు అందలేదు. ఇంకోసారి అడగండి.', 'No answer came for this just now. Please ask it once more.');
            _waitFor(answer.$1);
            return _voice(te() ? answer.$1 : answer.$2, fixed: true);
          }
          if (told.said.isNotEmpty || told.open != null) {
            final said = told.said.isNotEmpty ? told.said : askodoxWords(te(), 'అది ఈ పేజీలో ఉంది.', 'That is on this page.');
            answer = (said, said);
            answerOpens = told.open;
            answerChips = told.chips;
            _keepTalk(text, said, books: true, asks: said.contains('?') || told.chips.isNotEmpty);
            _waitFor(said);
            return _voice(said);
          }
          notCamera = true;
          answer = ('ఇది చాట్‌లో చూపిస్తాను. కింద నొక్కండి.', 'I will show this in the chat. Tap below.');
          _waitFor(answer.$1);
          return _voice(te() ? answer.$1 : answer.$2, fixed: true);
        }
      }
      thinking = false;
      _touched = _saidAt = _clock();
      unsent = '';
      heard = text; // the answer stands under its own question, also when he asked the next one meanwhile
      if (out['read'] != true) {
        answer = (askodoxTalk('అర్థం చేసుకోలేకపోయాను. ఇంకోసారి చెప్పండి.'), 'I could not understand that. Please say it once more.');
        _voice(te() ? answer.$1 : answer.$2, fixed: true);
        return;
      }
      _apply(out, altered);
      _keepTalk(text, te() ? answer.$1 : answer.$2);
    } on AskodoxPosException catch (e) {
      if (late()) return;
      thinking = false;
      if (e.code == 'daily_cap') {
        answer = ('ఈ రోజుకి మాటలు తీసుకోవడం అయిపోయింది. రేపు మళ్ళీ చెప్పండి.', 'That is all I can take in today. Tell me again tomorrow.');
      } else if (e.code == 'no_guess' || e.kind == 'permission') {
        _nothingCame(AskodoxLiveQuiet.notHere);
      } else if (e.kind == 'network' || (e.kind == 'failed' && tries < 2)) {
        _keepWords(text, tries + (e.kind == 'network' ? 0 : 1), sight);
      } else {
        answer = ('అది తీసుకోలేకపోయాను. ఇంకోసారి చెప్పండి.', 'I could not get that. Please say it once more.');
        _voice(te() ? answer.$1 : answer.$2, fixed: true);
      }
    } catch (_) {
      if (late()) return;
      thinking = false;
      _keepWords(text, tries, sight);
    } finally {
      if (round == _words) {
        thinking = false;
        _changed();
        if (_first.isNotEmpty && !_gone) unawaited(_sendFirst());
      }
    }
  }

  void _keepTalk(String he, String you, {bool books = false, bool asks = false}) {
    if (you.isEmpty) return;
    String most(String t, int n) => t.length > n ? t.substring(0, n) : t;
    _talk.add(AskodoxLiveSaid(most(he, 400), most(you, 800), _clock(), books: books, asks: asks));
    if (_talk.length > 3) _talk.removeAt(0);
  }

  /// Not sent (no net): kept for later.
  void _keepWords(String text, int tries, Future<Uint8List?> sight) {
    if (_first.isNotEmpty) {
      _first = '$text. $_first'; // he said more meanwhile: both together, in his order, so that the newer word counts
      return;
    }
    heard = unsent = text;
    _saidAt = _clock();
    _unsentSight = sight;
    _tries = tries;
  }

  int _tries = 0;
  Future<Uint8List?>? _unsentSight;

  /// A question that waits for him waits until the answer has been said.
  void _waitFor(String said) {
    if (_askedAt != null) _askedAt = _touched.add(_long2(said));
  }

  void _apply(AskodoxJson out, String altered) {
    List<Object?> rows(String key) => out[key] is List ? out[key] as List : const [];
    final before = stage;
    if (changing == altered) changing = ''; // understood: the next words are not about that work any more
    var renamed = false;
    for (final r in rows('names')) {
      if (r is! Map || r['n'] is! int) continue;
      final n = r['n'] as int, m = marks.at(n);
      if (m == null) continue;
      if (r['gone'] == true) {
        _remove(n);
        renamed = true;
        continue;
      }
      final name = '${r['te'] ?? ''}', key = '${r['key'] ?? ''}';
      if (name.isEmpty || (name == m.te && (key.isEmpty || key == m.key))) continue; // the name it has already
      marks.rename(n, name, '${r['en'] ?? ''}', key: key);
      renamed = true;
    }
    if (renamed) {
      _again = true;
      _known();
    }
    final stop = {for (final id in rows('stop')) '$id'};
    answer = ('${out['say_te'] ?? ''}', '${out['say_en'] ?? ''}');
    notCamera = out['not_camera'] == true;
    if (notCamera && answer.$1.isEmpty) answer = ('ఇది కెమెరా పని కాదు. చాట్‌లో అడగండి.', 'This is not the camera\'s work. Ask it in the chat.');
    final more = [
      for (final r in rows('orders'))
        if (r is Map && '${r['te'] ?? ''}'.isNotEmpty)
          AskodoxLiveOrder(_id(),
              kind: r['kind'] == 'number' ? 'number' : 'happens', te: '${r['te']}', en: '${r['en'] ?? r['te']}', what: '${r['what'] ?? ''}',
              marks: [if (r['n'] is List) for (final n in r['n'] as List) if (n is int && marks.at(n) != null) n],
              calc: AskodoxLiveCalc.from(r['calc']), since: _clock(), was: '${r['was'] ?? ''}'),
    ];
    if (altered.isNotEmpty && more.length == 1 && more.single.was.isEmpty) more.single.was = altered;
    final said = te() ? answer.$1 : answer.$2;
    if (more.isNotEmpty) {
      _begin(more, replace: altered.isEmpty && out['mode'] == 'replace', instead: {...stop, if (altered.isNotEmpty) altered});
      if (more.every(orders.contains)) return _began(more, said);
      answer = ('', ''); // it did not begin: said as it is
      return _voice(fullLine(te()));
    }
    _drop((o) => stop.contains(o.id));
    final next = _next1();
    if (out['look'] == true) {
      final t = answer;
      again();
      answer = t;
      _voice(said);
      return;
    }
    picked = null;
    if (next) return _voice(said);
    if (before == AskodoxLiveStage.watching && orders.isEmpty) {
      _ended = stop.isNotEmpty;
      now = ('', '');
      _toldEvents.clear();
      _what(said: false);
      _voice(said.isEmpty ? whatLine(te()) : said);
      return;
    }
    if ((out['yes'] == true || renamed) && before == AskodoxLiveStage.names && !fixing) {
      yes();
      return;
    }
    if (marks.rows.isEmpty && before == AskodoxLiveStage.names) return again();
    _waitFor(said);
    _draw();
    _voice(said);
  }

  /// It does it from now on. When what he wants worked out is known already (the weight lies there), he hears it at once; when the
  /// display is too far or blurred, what to do about it is said now, not after ten empty reads.
  void _began(List<AskodoxLiveOrder> more, String said) {
    for (final o in more) {
      final row = o.calc == null ? null : o.weighs.last;
      // asked once more, it is said once more
      if (row == null || row.calc == null || (!o.weighs.open && _clock().difference(row.at) > const Duration(minutes: 2))) continue;
      row.said = true;
      final line = _saidOf(o, row);
      if (line.isEmpty) continue;
      answer = (_lineOf(o, row, true), _lineOf(o, row, false));
      return _voice(line);
    }
    _voice(said);
    for (final o in more) {
      final m = o.number ? _markOf(o) : null;
      if (m == null || m.say.$1.isEmpty || o.digits.stands(m.key == 'scale').isNotEmpty) continue;
      return _later(te() ? m.say.$1 : m.say.$2);
    }
  }

  /// "Only above two kilos", "when it is fifty in all": is it to be said now? [once] = not again while it stays so.
  bool _speaks(AskodoxLiveOrder o, Map<String, double> names, {bool once = false}) {
    final c = o.calc;
    if (c == null || c.onlyIf.isEmpty) return true;
    final so = c.speaks(names), was = o.reached;
    o.reached = so;
    return so && !(was && (once || !c.onlyEach));
  }

  /// What is said for a weighing: the weight and what he wanted worked out; '' = he does not want to hear this one.
  String _saidOf(AskodoxLiveOrder o, AskodoxLiveWeigh row) {
    final c = o.calc, weight = o.weighs.said(row, te());
    if (c == null) return weight;
    final names = o.weighs.names(row);
    if (!_speaks(o, names)) return '';
    final v = c.each ? null : c.of(names);
    if (v != null) return '$weight, ${c.said(v, te())}';
    if (c.onlyIf.isEmpty || c.onlyEach) return weight;
    return '$weight, ${askodoxWords(te(), 'మొత్తం', 'in all')} ${askodoxLiveKgSaid(o.weighs.total, te())}';
  }

  static String _lineOf(AskodoxLiveOrder o, AskodoxLiveWeigh row, bool t) {
    final c = o.calc, v = c == null || c.each ? null : c.of(o.weighs.names(row));
    return '${o.weighs.line(row, t)}${v == null ? '' : ' · ${c!.shown(v)}'}';
  }

  /// What was seen so far, in plain lines: the only numbers the answer may use.
  List<String> facts() {
    String at(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
    return [
      for (final o in orders)
        if (o.number && o.weighs.rows.isNotEmpty)
          '${o.id}: ${o.weighs.rows.length} weighings so far, together ${askodoxLiveKg(o.weighs.total)} kg${o.sum == null ? '' : ' = ${_shownSum(o)}'}; the last ones ${o.weighs.rows.reversed.take(4).map((r) => '${o.weighs.line(r, false)} at ${at(r.at)}').join(', ')}'
        else if (o.number && o.readings.isNotEmpty)
          '${o.id}: read ${o.readings.reversed.take(4).map((r) => '${r.value} at ${at(r.at)}').join(', ')}'
        else
          '${o.id}: seen ${o.count} times since ${at(o.since)}${o.result() == null ? '' : ', makes ${o.calc!.shown(o.result()!)}'}',
      if (_weighedToday.isNotEmpty) 'weighings written down earlier today: ${_weighedToday.length}, together ${askodoxLiveKg(_weighedToday.fold(0, (s, m) => s + m.grams))} kg; the last ones ${_weighedToday.take(4).map((m) => '${m.en} at ${at(m.at)}').join(', ')}',
      'people in the picture now: ${_track.people}',
      for (final m in moments.where((m) => m.sure && m.grams == 0 && _clock().difference(m.at) < const Duration(hours: 16)).take(5)) '${at(m.at)}: ${m.en}',
      'it is ${at(_clock())} now',
    ].take(12).toList();
  }

  /// The results of his weighings together, as he wants them written ("₹771.60").
  static String _shownSum(AskodoxLiveOrder o) => (o.calc!.each ? o.weighs.adding ?? o.calc! : o.calc!).shown(o.sum!);

  /// Weighings of today whose order is over.
  List<AskodoxLiveMoment> get _weighedToday => [for (final m in moments) if (m.grams > 0 && _day(m.at) == _day(_clock()) && !stillListed(m)) m];

  /// What happened today, without the weighings a running order lists itself.
  List<AskodoxLiveMoment> get today => [for (final m in moments) if (_day(m.at) == _day(_clock()) && !stillListed(m)) m];

  /// It stands in the list of a running order just now.
  bool stillListed(AskodoxLiveMoment m) => m.grams > 0 && orders.any((o) => o.weighs.rows.any((r) => r.keptAt == m.at));

  // ------------------------------------------------------------------------------------------------ once a second

  void tick() {
    if (_paused || _gone) return;
    final t = _clock();
    if (_full.values.any((d) => d != _day(t))) {
      _full.removeWhere((_, d) => d != _day(t)); // a new day
      _again = true;
      _failed = 0;
      _changed();
    }
    if (turnFirst && t.difference(_touched) >= askodoxLiveWait) turnFirst = false; // he did not turn it: looked at as it is
    if (fixing && !listening && !thinking && t.difference(_touched) >= askodoxLiveWait) {
      // opened by mistake, or he went away: the sure names stand and the work goes on
      _closeFix();
      _askedAt = asks && !_ended ? t : null;
      _draw();
      _changed();
    }
    if (changing.isNotEmpty && !listening && !thinking && t.difference(_touched) >= askodoxLiveWait) {
      changing = ''; // he left it as it is: what he says next is a new work
      _changed();
    }
    final asked = _askedAt;
    if (asked != null && !listening && !thinking && !fixing && t.difference(asked) >= (recording ? const Duration(seconds: 1) : askodoxLiveWait)) {
      _askedAt = null;
      if (stage == AskodoxLiveStage.names) {
        marks.rows.removeWhere((m) => !m.sure && !m.his); // only the sure ones stand without his word
        yes(quietly: true); // also with none left: he is asked what to watch, never the same question again and again
      } else if (stage == AskodoxLiveStage.what) {
        recall = null;
        _byItself();
      }
    }
    if (allowed && _first.isNotEmpty && !thinking && t.difference(_saidAt) >= const Duration(seconds: 10)) unawaited(_sendFirst());
    if (allowed && unsent.isNotEmpty && !cutOff && !thinking && !listening && t.difference(_saidAt) >= const Duration(seconds: 10)) {
      final text = unsent;
      unsent = '';
      unawaited(_send(text, tries: _tries, kept: _unsentSight));
    }
    // it works: his words and the answer make room for what happens
    if (watching && (heard.isNotEmpty || answer.$1.isNotEmpty) && !thinking && !listening && !notCamera && unsent.isEmpty && _first.isEmpty && t.difference(_saidAt) >= const Duration(seconds: 12) + _long2(answer.$1)) {
      heard = '';
      answer = ('', '');
      _changed();
    }
    for (final o in orders) {
      _putAway(o);
      final row = o.number ? o.weighs.toSay(t) : null;
      if (row == null) continue;
      row.said = true;
      _later(_saidOf(o, row), wanted: o.calc != null);
    }
    _speakWaiting(t);
  }

  // ------------------------------------------------------------------------------------------------ the voice

  static Duration _long2(String line) => Duration(milliseconds: math.max(4000, line.length * 85));

  /// An answer or a question: said at once.
  void _voice(String line, {bool fixed = false}) {
    if (line.isEmpty || recording || silent || listening) return;
    if (_waiting?.$3 != true) _waiting = null; // a total he asked for is still said, after this
    if (say(line, fixed: fixed)) _voiceTill = _clock().add(_long2(line));
  }

  /// A moment or a weight: after the line that is being said, the newest one only; nothing when nobody was here for a while.
  /// [wanted] = "work it out and tell me": his hands are in the work, he does not touch the phone; it waits its turn up to a minute.
  void _later(String line, {bool wanted = false}) {
    final t = _clock();
    if (line.isEmpty || (!wanted && (recording || t.difference(_touched) >= const Duration(minutes: 2)))) return;
    if (!wanted && _waiting?.$3 == true) return; // it stands in the list
    _waiting = (line, t, wanted);
    _speakWaiting(t);
  }

  void _speakWaiting(DateTime t) {
    final w = _waiting;
    if (w == null || t.isBefore(_voiceTill)) return;
    final not = silent || listening || recording;
    if (w.$3 && not && t.difference(w.$2) <= const Duration(minutes: 1)) return;
    _waiting = null;
    if (t.difference(w.$2) > (w.$3 ? const Duration(minutes: 1) : const Duration(seconds: 8)) || not) return;
    if (say(w.$1, fixed: false)) _voiceTill = t.add(_long2(w.$1));
  }

  /// A payment is being said on this phone just now.
  bool get silent => _clock().isBefore(_silentTill);

  /// Money came on this phone: that voice is the one to hear.
  void moneyCame() {
    _silentTill = _clock().add(const Duration(seconds: 6));
    hush();
  }

  // ------------------------------------------------------------------------------------------------ a display's digits

  AskodoxLiveMark? _markOf(AskodoxLiveOrder o) => o.marks.map(marks.at).whereType<AskodoxLiveMark>().firstOrNull;
  Iterable<AskodoxLiveMark> get _orderedMarks => orders.expand((o) => o.marks).map(marks.at).whereType<AskodoxLiveMark>();

  /// The fixed thing an order needs is not on the picture ("turn the phone to the scale").
  AskodoxLiveMark? away(AskodoxLiveOrder o) {
    if (looking) return null;
    final m = _markOf(o);
    return m != null && m.fixed && (m.box == null || (!_old && _now(m.box) == null)) ? m : null;
  }

  /// A number is wanted and there is no display anywhere yet.
  bool noDisplay(AskodoxLiveOrder o) => o.number && _markOf(o) == null && !looking;

  AskodoxLiveOrder? _digitsDue(AskodoxLiveFrame f, DateTime now) {
    // turned, and no new look today: this phone still reads a weight anywhere on the picture
    final blind = !_here && _capped('look');
    if ((!_here && !blind) || looking || motion.sideways) return null;
    final ai = allowed && !blind && !_capped('read') && _quiet != AskodoxLiveQuiet.noNet;
    for (final o in orders) {
      if (!o.number) continue;
      final m = _markOf(o), box = blind ? const AskodoxEyesBox(0, 0, 1, 1) : _now(m?.display ?? m?.box);
      if (m == null || box == null) continue;
      final weight = m.key == 'scale';
      o.digits.mayAsk = ai;
      if (!ai && weight) o.digits.ai = false; // the phone goes on alone
      // the picture of the display is compared at most twice a second: it needs the whole frame
      if (o.digits.ai && o.digits.stands(weight).isNotEmpty && _cellsAt != null && now.difference(_cellsAt!) < const Duration(milliseconds: 500)) continue;
      final due = o.digits.due(now, slow, weight, () {
        _cellsAt = now;
        final copy = f.copy;
        return copy == null ? const [] : senses.cells(copy, askodoxLiveWhole(box, visible));
      });
      if (!due) continue;
      if (!o.digits.ai || ai) return o;
      _noDigits(o); // it shows something else now, and the AI cannot be asked
    }
    return null;
  }

  /// What stood there is not known to be true any more: an old number is never shown as the present one.
  void _noDigits(AskodoxLiveOrder o) {
    o.digits.clear(all: true);
    _draw();
    _changedLines();
  }

  /// Only the AI reads this display well, and its share of the day is used up.
  bool noReads(AskodoxLiveOrder o) => o.number && allowed && _capped('read') && _markOf(o) != null && _markOf(o)!.key != 'scale';

  Future<void> _read(AskodoxLiveOrder o, AskodoxLiveFrame f, DateTime now) async {
    final m = _markOf(o), copy = f.copy, turn = _turn, looks = _looks;
    if (m == null || copy == null) return;
    final blind = !_here, all = const AskodoxEyesBox(0, 0, 1, 1);
    final here = blind ? all : _now(m.display ?? m.box), whole = blind ? all : _now(m.box);
    if (here == null || whole == null) return;
    final weight = m.key == 'scale', near = blind ? null : askodoxLiveWhole(here, visible), ai = o.digits.ai;
    _reading = true;
    o.digits.start(now, ai && near != null ? senses.cells(copy, near) : const []);
    try {
      var raw = '';
      if (ai) {
        double c(double v) => v.clamp(0.0, 1.0);
        final part = m.display == null ? here : AskodoxEyesBox(c(here.l - here.w * 0.35), c(here.t - here.h * 0.6), c(here.r + here.w * 0.35), c(here.b + here.h * 0.6));
        final cut = await senses.parts([copy], visible, part, small: false);
        if (cut == null || _gone || _paused || !allowed || turn != _turn) return; // his no, meanwhile: it does not go
        raw = await server.read(base64Encode(cut.first), m.en);
      } else {
        final lines = await senses.digits(copy, askodoxLiveWhole(whole, visible), near, o.digits.scale.decimals);
        raw = askodoxLivePick(lines, near: near, decimals: o.digits.scale.decimals) ?? '';
      }
      if (_gone || turn != _turn || looks != _looks || blind != !_here || ai != o.digits.ai) return;
      final was = o.digits.unread, one = o.digits.got(raw, weight: weight);
      final at = _clock(), stands = o.digits.stands(weight);
      if (weight) {
        if (one != null) o.weighs.glimpse(one);
        final g = AskodoxLiveWeighs.grams(stands);
        if (g != null && o.weighs.value(o.digits.scale.below ? 0 : g, at)) {
          o.weighs.last?.frame = copy;
          o.work();
        }
        _putAway(o);
      } else if (stands.isNotEmpty && o.readings.lastOrNull?.value != stands) {
        o.readings.add(AskodoxLiveReading(stands, at));
        if (o.readings.length > 200) o.readings.removeAt(0);
        if (o.calc case final c?) {
          final names = o.names(stands), v = c.of(names);
          if (_speaks(o, names, once: true)) _later(v == null ? '${te() ? o.te : o.en}: $stands' : c.said(v, te()));
        }
      }
      if (o.digits.unread && !was && !o.digits.told) {
        o.digits.told = true; // said and looked for once, until it was read again or the phone was turned
        _again = true; // perhaps it is not where it was
        if (!noReads(o)) _later(unreadLine(te()));
      }
      _draw();
      _changedLines();
    } on AskodoxPosException catch (e) {
      if (e.code == 'daily_cap') _full['read'] = _day(now);
      if (!_gone && turn == _turn) _noDigits(o); // it had changed, and what it shows now did not come
    } catch (_) {
      if (!_gone && turn == _turn) _noDigits(o);
    } finally {
      _reading = false;
    }
  }

  static String unreadLine(bool te) => askodoxWords(te, 'అంకెలు చదవలేకపోతున్నాను. ఫోన్ కొంచెం దగ్గరగా పెట్టండి.', 'I cannot read the digits. Put the phone a little closer.');

  // ------------------------------------------------------------------------------------------------ did it happen?

  List<AskodoxLiveOrder> get _happens => [for (final o in orders) if (!o.number) o];

  /// Where the orders look (shares of what he sees): empty = the whole picture, null = only fixed things that are out of view.
  List<AskodoxEyesBox>? _places() {
    final out = <AskodoxEyesBox>[];
    var any = false;
    for (final o in _happens) {
      final own = [for (final n in o.marks) if (marks.at(n) case final m?) m];
      if (own.isEmpty || own.any((m) => !m.fixed) || _old) return const [];
      for (final m in own) {
        final b = motion.moved ? null : _now(m.box);
        if (b == null) continue;
        any = true;
        out.add(b);
      }
    }
    return any ? out : null;
  }

  bool _watchDue(DateTime now) {
    if (!watching || !allowed || _happens.isEmpty || motion.sideways || _capped('watch') || _places() == null) return false;
    final hand = !motion.still(now);
    final gap = _watchFailed > 0 ? Duration(seconds: 6 * math.min(1 << _watchFailed, 10)) : askodoxLiveGap(now, _touched, _watched);
    return _watch.due(now, gap: hand && gap < const Duration(seconds: 6) ? const Duration(seconds: 6) : gap, idle: Duration(seconds: people ? 20 : 60));
  }

  Future<void> _look3(AskodoxLiveFrame f, DateTime now) async {
    final copy = f.copy, places = _places();
    if (copy == null || places == null) return;
    final mine = _happens, seen = visible;
    // what was seen before he turned the phone is another place, not "before"
    final turned = motion.turnedAt;
    final frames = [for (final p in _watch.take(now, copy)) if (identical(p.$1, copy) || turned == null || p.$2.isAfter(turned)) p];
    _watch.busy = true;
    _watched++;
    try {
      final safe = await senses.parts([for (final p in frames) p.$1], seen, askodoxLiveRound(places), small: true);
      if (_gone || _paused || !allowed) return; // his no, or another page, meanwhile: they do not go
      if (safe == null) {
        _watchFailed++;
        _quiet = AskodoxLiveQuiet.noBlur;
        return;
      }
      final out = await server.watch({
        'pictures': [for (final p in safe) base64Encode(p)],
        'ago': [for (final p in frames) now.difference(p.$2).inMilliseconds / 1000],
        'orders': [for (final o in mine) {'id': o.id, 'te': o.te, 'en': o.en, 'what': o.what, 'n': o.marks}],
        'marks': [for (final m in marks.rows) if (m.te.isNotEmpty) m.toJson()],
        'told': [
          for (final e in _toldEvents)
            if (mine.any((o) => o.id == e['id'])) {'id': e['id'], 'en': e['en'], 'ago': now.difference(e['at'] as DateTime).inSeconds.clamp(0, 86400)}
        ],
        'people': askodoxLiveCrowd(_seenAt == null || now.difference(_seenAt!) > const Duration(seconds: 8) ? const [] : _crowd, [for (final p in frames) p.$2]),
        'hand': _heldAt != null && !_heldAt!.isBefore(frames.first.$2),
        // for ten minutes: later somebody may really come
        if (_wrong.any((w) => now.difference(w.$2) < const Duration(minutes: 10)))
          'wrong': [for (final w in _wrong) if (now.difference(w.$2) < const Duration(minutes: 10)) w.$1],
      });
      if (_gone || !allowed || orders.isEmpty) return;
      if (out['read'] != true) {
        _watchFailed++; // nothing was looked at: nothing is claimed, and it is looked at again
        if (_watchFailed >= 3) _quiet = AskodoxLiveQuiet.noAnswer;
        return;
      }
      _watchFailed = 0;
      if (_quiet != AskodoxLiveQuiet.dark) _quiet = AskodoxLiveQuiet.none;
      this.now = ('${out['now_te'] ?? ''}', '${out['now_en'] ?? out['now_te'] ?? ''}'); // also when it is empty: the old one is over
      out['settled'] == false ? _watch.unsettled(frames.first, now) : _watch.settled();
      for (final e in out['events'] is List ? out['events'] as List : const []) {
        if (e is! Map || e['sure'] != true) continue; // "maybe" is not told, not even in the list
        final o = orders.where((o) => o.id == '${e['id']}').firstOrNull;
        if (o == null) continue; // he ended it meanwhile
        final i = ((e['at'] is int ? e['at'] as int : frames.length) - 1).clamp(0, frames.length - 1);
        _happened(o, '${e['te']}', '${e['en'] ?? e['te']}', frames[i].$2, frames[i].$1, count: e['count'] is int ? e['count'] as int : 1);
      }
    } on AskodoxPosException catch (e) {
      if (e.code == 'daily_cap') {
        _full['watch'] = _day(now);
        _quiet = AskodoxLiveQuiet.none; // [quiet] says it, until midnight
      } else if (e.code == 'no_guess' || e.code == 'permission' || e.kind == 'permission') {
        _nothingCame(AskodoxLiveQuiet.notHere);
      } else {
        _watchFailed++;
        if (e.code != 'order') _quiet = AskodoxLiveQuiet.noNet;
      }
    } catch (_) {
      _watchFailed++;
      _quiet = AskodoxLiveQuiet.noNet;
    } finally {
      _watch.busy = false;
      _changed();
    }
  }

  void _happened(AskodoxLiveOrder o, String teLine, String enLine, DateTime at, AskodoxAiYuv frame, {required int count}) {
    final m = AskodoxLiveMoment(at, teLine, enLine, order: o.te, count: count);
    moments = [m, ...moments].take(askodoxLiveMomentsMost).toList();
    o
      ..count += count
      ..last = at
      ..told = (teLine, enLine);
    _toldEvents.add({'id': o.id, 'en': enLine, 'at': at});
    if (_toldEvents.length > 6) _toldEvents.removeAt(0);
    final v = o.result(), line = te() ? teLine : enLine;
    if (_speaks(o, o.names())) _later(v == null ? line : '$line, ${o.calc!.said(v, te())}', wanted: o.calc != null);
    _store(m, frame);
  }

  /// "This was not so": it goes from the list and the count, and the next looks are told of it.
  void notSo(AskodoxLiveMoment m) {
    touched();
    hush();
    moments = [for (final x in moments) if (!(x.at == m.at && x.te == m.te && x.grams == m.grams)) x];
    for (final o in orders) {
      if (o.number || o.te != m.order) continue;
      o.count = math.max(0, o.count - m.count);
      if (o.last == m.at) {
        final before = moments.where((x) => x.order == o.te && x.grams == 0 && !x.at.isBefore(o.since)).firstOrNull;
        o
          ..last = before?.at
          ..told = before == null ? ('', '') : (before.te, before.en);
      }
    }
    _toldEvents.removeWhere((e) => e['en'] == m.en && e['at'] == m.at);
    _wrong.add((m.en, _clock()));
    if (_wrong.length > 4) _wrong.removeAt(0);
    final away = unkeep;
    if (away != null) _keeping = _keeping.then((_) => away(m.at, m.te)).catchError((_) {});
    _changed();
  }

  Future<void> _keeping = Future.value(); // one after the other: what is taken back was written before

  void _store(AskodoxLiveMoment m, AskodoxAiYuv? frame) {
    final put = keep, seen = visible;
    if (put == null) return;
    _keeping = _keeping.then((_) async {
      final kept = await put(m, frame == null ? null : await senses.small(frame, seen));
      if (_gone) return;
      moments = [for (final x in moments) identical(x, m) ? kept : x];
      _changed();
    }).catchError((_) {});
  }

  /// This weighing was put away while it still lay there (a call came), and has another weight now.
  void _takeBack(DateTime at) {
    bool it(AskodoxLiveMoment m) => m.grams > 0 && m.at == at;
    moments = [for (final m in moments) if (!it(m)) m];
    final away = unkeep;
    if (away != null) _keeping = _keeping.then((_) => away(at, '')).catchError((_) {});
  }

  /// Every finished weighing is put away with its picture, so that nothing he asked to be written is lost with the page.
  void _putAway(AskodoxLiveOrder o, {bool all = false}) {
    for (final r in o.weighs.toKeep(all: all)) {
      r.kept = true;
      if (r.keptAt case final was?) _takeBack(was);
      r.keptAt = r.at;
      final frame = r.frame;
      r.frame = null;
      final m = AskodoxLiveMoment(r.at, o.weighs.line(r, true), o.weighs.line(r, false), order: o.te, grams: r.grams);
      moments = [m, ...moments].take(askodoxLiveMomentsMost).toList();
      _store(m, frame is AskodoxAiYuv ? frame : null);
    }
  }

  /// The order is over: also what lies on the scale now, and the last numbers of another display.
  void _closeBook(AskodoxLiveOrder o) {
    _putAway(o, all: true);
    if (o.readings.isEmpty) return;
    final read = o.readings.reversed.take(8).map((r) => r.value).join(', ');
    final m = AskodoxLiveMoment(o.readings.last.at, '${o.te}: $read', '${o.en}: $read', order: o.te);
    o.readings.clear();
    moments = [m, ...moments].take(askodoxLiveMomentsMost).toList();
    _store(m, null);
  }

  // ------------------------------------------------------------------------------------------------ on / off

  /// 'yes' = small pictures may go; 'no' / '' = the phone's own boxes only.
  void allow(String how) {
    hush();
    consent = how;
    if (allowed) {
      if (stage == AskodoxLiveStage.off) stage = AskodoxLiveStage.looking;
      _lookAt = null; // looked at now, also when the phone stands on the counter and never turns
      _failed = 0;
      _ended = false;
      _quiet = AskodoxLiveQuiet.none;
      _noNames();
    } else {
      // taken back: a picture still being made does not go, and the names that came from pictures go away
      _turn++;
      _wordsOver();
      looking = tapped = _again = turnFirst = false;
      stage = AskodoxLiveStage.off;
      _closeFix();
      _drop((_) => true);
      queued.clear();
      changing = '';
      marks.clear();
      recall = null;
      still = null;
      _askedAt = null;
      now = ('', '');
      _quiet = AskodoxLiveQuiet.none;
      _draw();
    }
    _changed();
  }

  /// Another page, another app, or a rest (heat): silent, and whatever is on its way is dropped. The work goes on afterwards.
  void pause() {
    listening = false; // also when it rested already: the button he held is gone
    if (_paused) return;
    _paused = true;
    _turn++;
    looking = tapped = false;
    hush();
    if (orders.isNotEmpty) _awayAt = _clock();
    for (final o in orders) {
      _putAway(o, all: true);
    }
    if (fixing) _closeFix();
    _track.clear();
    _rings = const [];
    _waiting = null;
    boxes.value = const [];
    _changed();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _firstFrame = _lookAt = _dueAt = _shiftAt = null;
    _grid = _lookedGrid = null;
    _old = true; // he may stand somewhere else now
    _watch.clear();
    final t = _clock(), from = _awayAt;
    _awayAt = null;
    if (from != null && orders.isNotEmpty && t.difference(from) >= const Duration(seconds: 20)) {
      missedLine = askodoxLiveMissed(from, t, te());
      for (final o in orders) {
        o.digits.clear(all: true);
        if (t.difference(from) > const Duration(minutes: 1)) o.weighs.lost();
      }
    }
    if (stage == AskodoxLiveStage.names) {
      marks.rows.removeWhere((m) => !m.his);
      stage = AskodoxLiveStage.looking;
      still = null;
      _noNames();
    }
    if (_askedAt != null) _askedAt = t;
    turnFirst = false;
    _changed();
  }

  /// Recording: nothing is said (the voice would be in his video). Everything else goes on: marks, orders, looks.
  void record(bool on) {
    if (recording == on) return;
    if (on) hush();
    recording = on;
    if (!on && asksWhat && allowed && !_ended) _ask(whatLine(te()), fixed: true); // he pressed record first: now it asks
    _changed();
  }

  void _changed() {
    if (!_gone) notifyListeners();
  }

  /// A look came: the page is built again only when a written line changed (the boxes draw themselves).
  void _changedLines() {
    final line = '${_track.people > 0}/${marks.rows.length}/${orders.map((o) => '${o.digits.shown(true)}${o.digits.shown(false)}${o.digits.unread}${o.weighs.rows.length}${o.weighs.total}${o.weighs.open}').join('|')}';
    if (line == _told) return;
    _told = line;
    _changed();
  }

  @override
  void dispose() {
    for (final o in orders) {
      _closeBook(o); // Back is no reason to lose what was written
    }
    _gone = true;
    _turn++;
    boxes.dispose();
    super.dispose();
  }
}

/// One box round the ordered places, with room about them: hands come from the side.
AskodoxEyesBox askodoxLiveRound(List<AskodoxEyesBox> places) {
  if (places.isEmpty) return const AskodoxEyesBox(0, 0, 1, 1);
  var b = places.first;
  for (final p in places.skip(1)) {
    b = AskodoxEyesBox(math.min(b.l, p.l), math.min(b.t, p.t), math.max(b.r, p.r), math.max(b.b, p.b));
  }
  final w = math.min(1.0, math.max(b.w * 1.8, 0.4)), h = math.min(1.0, math.max(b.h * 1.8, 0.3));
  final l = (b.cx - w / 2).clamp(0.0, 1.0 - w), t = (b.cy - h / 2).clamp(0.0, 1.0 - h);
  return AskodoxEyesBox(l, t, l + w, t + h);
}
