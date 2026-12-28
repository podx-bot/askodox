import 'dart:convert';
import 'dart:math' as math;

import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import '../camera_ai/ai_jobs.dart' show AskodoxAiPathFinder;
import '../camera_eyes/eyes_logic.dart';
import '../../core/i18n/app_words.dart';
import 'clip_story.dart' show AskodoxClipStory;

// Owner 2026-12-20, on his own phone: "వీడియో గ్యాలరీలో సేవ్ అయింది, కానీ ఏం చేసింది, ఏం జరిగింది అనేది ఎక్కడ రికార్డ్
// అవుతుంది?". While the own phone records (the unloading page), the phone itself watches the same frames: when things
// moved, how many people the on-phone AI saw (when its file is here), and the trips across the path it finds by itself.
// The result is a small TEXT record kept on the phone with the gallery clip's name; the video never leaves the phone.
// Pure logic. What the AI said about the video (owner 2026-12-25) is kept with it: clip_story.dart.

/// One thing that happened in a clip, [sec] seconds after the recording started.
class AskodoxClipEvent {
  const AskodoxClipEvent(this.sec, this.kind, [this.n = 0]);

  /// 'move' (things started moving), 'still' (stopped), 'people' (the most people at once so far), 'in' / 'out'
  /// (crossed the path's line).
  final String kind;
  final int sec, n;

  Map<String, Object?> toJson() => {'s': sec, 'k': kind, if (n != 0) 'n': n};
  static AskodoxClipEvent? from(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['s'], k = raw['k'];
    if (s is! int || k is! String) return null;
    return AskodoxClipEvent(s, k, raw['n'] is int ? raw['n'] as int : 0);
  }
}

/// What ASKODOX saw in one recorded clip.
class AskodoxClipRecord {
  const AskodoxClipRecord({
    required this.clip,
    required this.at,
    required this.seconds,
    required this.movingSeconds,
    required this.peopleMost,
    required this.ins,
    required this.outs,
    required this.lineFound,
    required this.events,
    this.typedTrips = 0,
    this.ai = false,
    this.kind = '',
    this.story,
  });

  /// What the AI said happened; null = nobody looked (or it said nothing).
  final AskodoxClipStory? story;

  /// What the clip is, as the person said (అవును on ASKODOX's guess, or their pick): one of [askodoxClipKinds]; '' =
  /// not said.
  final String kind;

  /// The gallery file's name (Movies/ASKODOX).
  final String clip;
  final DateTime at;
  final int seconds, movingSeconds, peopleMost, ins, outs, typedTrips;

  /// The phone found the path things walk on (else no trip counts).
  final bool lineFound;

  /// The on-phone person AI looked (else [peopleMost] is 0 and means "not counted").
  final bool ai;
  final List<AskodoxClipEvent> events;

  AskodoxClipRecord withTyped(int trips) => AskodoxClipRecord(
      clip: clip,
      at: at,
      seconds: seconds,
      movingSeconds: movingSeconds,
      peopleMost: peopleMost,
      ins: ins,
      outs: outs,
      lineFound: lineFound,
      events: events,
      typedTrips: trips,
      ai: ai,
      kind: kind,
      story: story);

  AskodoxClipRecord withStory(AskodoxClipStory s) => AskodoxClipRecord(
      clip: clip,
      at: at,
      seconds: seconds,
      movingSeconds: movingSeconds,
      peopleMost: peopleMost,
      ins: ins,
      outs: outs,
      lineFound: lineFound,
      events: events,
      typedTrips: typedTrips,
      ai: ai,
      kind: kind,
      story: s);

  AskodoxClipRecord withKind(String k) => AskodoxClipRecord(
      clip: clip,
      at: at,
      seconds: seconds,
      movingSeconds: movingSeconds,
      peopleMost: peopleMost,
      ins: ins,
      outs: outs,
      lineFound: lineFound,
      events: events,
      typedTrips: typedTrips,
      ai: ai,
      kind: k,
      story: story);

  Map<String, Object?> toJson() => {
        'clip': clip,
        'at': at.toIso8601String(),
        'sec': seconds,
        'moving': movingSeconds,
        'people': peopleMost,
        'ai': ai,
        'in': ins,
        'out': outs,
        'line': lineFound,
        'typed': typedTrips,
        if (kind.isNotEmpty) 'kind': kind,
        if (story != null) 'story': story!.toJson(),
        'events': [for (final e in events) e.toJson()],
      };

  static AskodoxClipRecord? from(Object? raw) {
    if (raw is! Map) return null;
    final at = DateTime.tryParse('${raw['at']}');
    if (at == null || raw['clip'] is! String) return null;
    int n(String k) => raw[k] is int ? raw[k] as int : 0;
    return AskodoxClipRecord(
      clip: raw['clip'] as String,
      at: at,
      seconds: n('sec'),
      movingSeconds: n('moving'),
      peopleMost: n('people'),
      ai: raw['ai'] == true,
      ins: n('in'),
      outs: n('out'),
      lineFound: raw['line'] == true,
      typedTrips: n('typed'),
      kind: raw['kind'] is String ? raw['kind'] as String : '',
      story: AskodoxClipStory.from(raw['story']),
      events: [for (final e in (raw['events'] is List ? raw['events'] as List : const [])) AskodoxClipEvent.from(e)]
          .whereType<AskodoxClipEvent>()
          .toList(),
    );
  }

  /// "m:ss" of a second in the clip.
  static String clock(int sec) => '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

  /// The record in a few short lines, Telugu or English.
  List<String> lines(bool te) => story != null
      ? [
          for (final l in [story!.placeOf(te), story!.storyOf(te)])
            if (l.isNotEmpty) l
        ]
      : [
        if (kind.isNotEmpty) '${askodoxWords(te, 'వీడియో', 'Video')}: ${askodoxClipKindName(kind, te)}',
        if (movingSeconds > 0)
          te ? 'కదలిక: $movingSeconds సెకన్లు (${clock(seconds)} లో)' : askodoxFill('Movement: {0} s (of {1})', [movingSeconds, clock(seconds)])
        else
          askodoxWords(te, 'కదలిక కనిపించలేదు', 'No movement seen'),
        if (ai) te ? 'ఒకేసారి ఎక్కువలో ఎక్కువ: $peopleMost మంది' : askodoxFill('Most people at once: {0}', [peopleMost]),
        if (lineFound)
          te ? 'దారి దాటినవి: లోపలికి $ins, బయటకి $outs' : askodoxFill('Crossed the path: in {0}, out {1}', [ins, outs])
        else if (movingSeconds > 0)
          askodoxWords(te, 'నడిచే దారి తెలియలేదు (ట్రిప్పులు లెక్కపెట్టలేదు)', 'No clear walking path (trips not counted)'),
      ];

  /// One spoken sentence when the recording stops (owner 2026-12-20: "సేవ్ అయ్యేటప్పుడే ఏం రీడ్ చేసాము చెప్పాలి").
  String say(bool te) {
    final parts = <String>[
      if (movingSeconds > 0)
        te ? '${clock(seconds)} వీడియోలో $movingSeconds సెకన్లు కదలిక' : askodoxFill('Movement for {0} seconds of {1}', [movingSeconds, clock(seconds)])
      else
        askodoxWords(te, 'ఈ వీడియోలో కదలిక కనిపించలేదు', 'No movement in this video'),
      if (ai && peopleMost > 0) te ? 'ఒకేసారి $peopleMost మంది' : askodoxFill('{0} people at once', [peopleMost]),
      if (lineFound && ins + outs > 0) te ? 'దారి దాటినవి లోపలికి $ins, బయటకి $outs' : askodoxFill('crossed the path: in {0}, out {1}', [ins, outs]),
    ];
    return '${parts.join(te ? ', ' : ', ')}.';
  }

  /// Times worth showing, at most [max] (each 'in' / 'out', the first 'move', a new most-people).
  List<String> timeline(bool te, {int max = 8}) {
    String word(AskodoxClipEvent e) => switch (e.kind) {
          'move' => askodoxWords(te, 'కదలిక మొదలు', 'movement starts'),
          'still' => te ? 'ఆగింది' : 'stopped',
          'people' => te ? '${e.n} మంది' : askodoxFill('{0} people', [e.n]),
          'in' => te ? 'లోపలికి ${e.n}' : askodoxFill('in {0}', [e.n]),
          'out' => te ? 'బయటకి ${e.n}' : askodoxFill('out {0}', [e.n]),
          _ => e.kind,
        };
    return [for (final e in events.take(max)) '${clock(e.sec)}  ${word(e)}'];
  }
}

/// Watches one recording: [look] every ~0.6 s with the frame's grey grid, [people] every few seconds when the AI
/// looked. [finish] gives the record.
class AskodoxClipWatch {
  AskodoxClipWatch({this.w = askodoxEyesGridW, this.h = askodoxEyesGridH});
  final int w, h;
  List<double>? _bg;
  final _looks = <(double, List<AskodoxEyesBlob>)>[];
  final _path = AskodoxAiPathFinder();
  final _events = <AskodoxClipEvent>[];
  double? _moveFrom, _lastMove;
  double _moving = 0, _last = 0;
  int _people = 0, _peopleNow = 0;
  bool _ai = false;
  AskodoxEyesTracker? _live;
  double? _rushFrom;

  /// Something moved in the last 2 s (for the live line on the recording).
  bool get movingNow => _lastMove != null && _last - _lastMove! < 2;

  /// People the AI saw on its last look.
  int get peopleNow => _peopleNow;

  /// The most people at once so far; whether the AI has looked at all.
  int get peopleMost => _people;
  bool get aiLooked => _ai;

  /// Trips across the walking path so far (live; the final count comes from [finish]). Null = no path found yet.
  (int, int)? get tripsNow {
    final t = _live;
    return t == null ? null : (t.ins, t.outs);
  }

  /// [askodoxClipRushPeople] or more people for [askodoxClipRushSeconds]: a rush worth one alert.
  bool get rushNow => _rushFrom != null && _last - _rushFrom! >= askodoxClipRushSeconds;

  void look(List<int> grey, double sec) {
    _last = sec;
    final bg = _bg;
    _bg = askodoxEyesBackground(bg, grey);
    if (bg == null) return;
    final blobs = askodoxEyesBlobs([for (final v in bg) v.round()], grey, w, h);
    _looks.add((sec, blobs));
    _path.feed([for (final b in blobs) AskodoxAiThing('person', 1, b.x - 0.01, b.y - 0.01, b.x + 0.01, b.y + 0.01)]);
    if (_live != null) {
      _live!.feed(blobs);
    } else if (_looks.length % 10 == 0) {
      // live trips (owner 2026-12-20: say what it reads WHILE it records): once the path shows, catch up on the looks
      final line = _path.line(inside: 'b');
      if (line != null) {
        final t = AskodoxEyesTracker(line);
        for (final (_, b) in _looks) {
          t.feed(b);
        }
        _live = t;
      }
    }
    if (blobs.isNotEmpty) {
      if (_moveFrom == null) {
        _moveFrom = sec;
        _events.add(AskodoxClipEvent(sec.floor(), 'move'));
      }
      _lastMove = sec;
    } else if (_moveFrom != null && _lastMove != null && sec - _lastMove! >= 3) {
      _moving += _lastMove! - _moveFrom! + 0.6;
      _events.add(AskodoxClipEvent(_lastMove!.ceil(), 'still'));
      _moveFrom = null;
    }
  }

  void people(int n, double sec) {
    _ai = true;
    _peopleNow = n;
    if (n >= askodoxClipRushPeople) {
      _rushFrom ??= sec;
    } else {
      _rushFrom = null;
    }
    if (n > _people) {
      _people = n;
      _events
        ..removeWhere((e) => e.kind == 'people')
        ..add(AskodoxClipEvent(sec.floor(), 'people', n));
    }
  }

  AskodoxClipRecord finish({required String clip, required DateTime at}) {
    var moving = _moving;
    if (_moveFrom != null && _lastMove != null) moving += _lastMove! - _moveFrom! + 0.6;
    final line = _path.line(inside: 'b');
    var ins = 0, outs = 0;
    final events = [..._events];
    if (line != null) {
      final tracker = AskodoxEyesTracker(line);
      for (final (sec, blobs) in _looks) {
        final (i, o) = tracker.feed(blobs);
        if (i > 0) events.add(AskodoxClipEvent(sec.floor(), 'in', i));
        if (o > 0) events.add(AskodoxClipEvent(sec.floor(), 'out', o));
      }
      ins = tracker.ins;
      outs = tracker.outs;
    }
    events.sort((a, b) => a.sec.compareTo(b.sec));
    return AskodoxClipRecord(
      clip: clip,
      at: at,
      seconds: _last.round(),
      movingSeconds: math.min(_last, moving).round(),
      peopleMost: _people,
      ai: _ai,
      ins: ins,
      outs: outs,
      lineFound: line != null,
      events: events.length > 60 ? events.sublist(0, 60) : events,
    );
  }
}

/// The prefs key of a shop's clip records on this phone (newest first, at most [askodoxClipKeep]).
String askodoxClipPrefs(String businessId) => 'askodox.clipRecords.v1.$businessId';
const askodoxClipKeep = 40;

List<AskodoxClipRecord> askodoxClipList(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    final raw = jsonDecode(json);
    return [for (final r in (raw is List ? raw : const [])) AskodoxClipRecord.from(r)].whereType<AskodoxClipRecord>().toList();
  } catch (_) {
    return const [];
  }
}

String askodoxClipAdd(String? json, AskodoxClipRecord r) {
  final all = [r, ...askodoxClipList(json).where((x) => x.clip != r.clip)];
  return jsonEncode([for (final x in all.take(askodoxClipKeep)) x.toJson()]);
}

/// A rush: this many people for this long while the own phone records -> one loud alert to the owner's phone (the
/// server caps it). Owner 2026-12-20: "అలర్ట్స్ వెంటనే మన ఫోన్‌కి, ASKODOX యాప్‌లోనే" (no WhatsApp).
const askodoxClipRushPeople = 5;
const askodoxClipRushSeconds = 20;

/// What a clip can be, for every kind of business (owner 2026-12-20: "నేను తీసే వీడియో బరువులది కాదు, మరి ఎందుకు
/// అది వచ్చింది"). Only 'unload' opens the trip / weight pad.
const askodoxClipKinds = ['unload', 'counter', 'crowd', 'rack', 'work', 'still', 'other'];

String askodoxClipKindName(String kind, bool te) => switch (kind) {
      'unload' => askodoxWords(te, 'సరుకు దింపడం / ఎక్కించడం', 'Unloading / loading goods'),
      'counter' => askodoxWords(te, 'కౌంటర్ / అమ్మకం', 'Counter / selling'),
      'crowd' => askodoxWords(te, 'జనం / రద్దీ', 'People / a rush'),
      'rack' => askodoxWords(te, 'రాక్ / సరుకు అర', 'Rack / shelf'),
      'work' => askodoxWords(te, 'పని జరుగుతోంది (వంట, రిపేర్, పొలం…)', 'Work going on (kitchen, repair, farm…)'),
      'still' => askodoxWords(te, 'ఏమీ కదలని చోటు', 'A still place'),
      _ => askodoxWords(te, 'ఇంకేదైనా', 'Something else'),
    };

/// ASKODOX's own guess of what the clip is, from what it saw (the person says అవును / సరిచెయ్యి / కాదు). '' = it cannot tell
/// from movement alone: then it says so and asks, never a general word (owner 2026-12-25: his chicken stall was called
/// "work going on (kitchen, repair, farm…)").
String askodoxClipGuess(AskodoxClipRecord r) {
  if (r.movingSeconds == 0) return 'still';
  if (r.lineFound && r.ins >= 2 && (!r.ai || r.peopleMost <= 3)) return 'unload';
  if (r.ai && r.peopleMost >= askodoxClipRushPeople) return 'crowd';
  if (r.ai && r.peopleMost >= 1) return 'counter';
  return '';
}
