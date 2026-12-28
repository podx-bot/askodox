import 'dart:math' as math;

import '../../core/i18n/app_words.dart';
import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;

// THE LIVE LOOK, pure rules (owner 2026-12-27, docs/designs/live-camera section 8): boxes that follow people and things,
// what stands still, what moved. Every box is a share (0..1); the picture the person SEES is a cut of the camera's picture.

/// What a box on the live picture is: the phone's own finds (no AI allowed), or a numbered mark (owner 2026-12-28: red), or the
/// one he is putting right.
enum AskodoxLiveKind { person, thing, move, mark, picked }

class AskodoxLiveBox {
  const AskodoxLiveBox(this.box, this.kind, this.name, {this.id = 0, this.n = 0, this.value = ''});

  /// The number of the mark (0 = none), and what is read there now.
  final int n;
  final String value;
  final AskodoxEyesBox box;
  final AskodoxLiveKind kind;
  final String name;
  final int id;
}

extension AskodoxLiveGeometry on AskodoxEyesBox {
  double get w => r - l;
  double get h => b - t;
  double get cx => (l + r) / 2;
  double get cy => (t + b) / 2;
  double get area => math.max(0, w) * math.max(0, h);

  double cover(AskodoxEyesBox o) => math.max(0, math.min(r, o.r) - math.max(l, o.l)) * math.max(0, math.min(b, o.b) - math.max(t, o.t));

  double overlap(AskodoxEyesBox o) {
    final both = cover(o), all = area + o.area - both;
    return all <= 0 ? 0 : both / all;
  }
}

/// The part of the camera's picture that is on the screen: the preview FILLS its place, so the rest is cut off. [picture]
/// and [view] = width / height.
AskodoxEyesBox askodoxLiveVisible(double picture, double view) {
  if (!(picture > 0) || !(view > 0) || picture.isInfinite || view.isInfinite) return const AskodoxEyesBox(0, 0, 1, 1);
  if (picture > view) {
    final cut = (1 - view / picture) / 2;
    return AskodoxEyesBox(cut, 0, 1 - cut, 1);
  }
  final cut = (1 - picture / view) / 2;
  return AskodoxEyesBox(0, cut, 1, 1 - cut);
}

/// A box of the camera's picture as shares of what he sees, or null when its middle is not on the screen.
AskodoxEyesBox? askodoxLiveSeen(AskodoxEyesBox b, AskodoxEyesBox visible) {
  if (!visible.has(b.cx, b.cy)) return null;
  double x(double v) => ((v - visible.l) / visible.w).clamp(0.0, 1.0);
  double y(double v) => ((v - visible.t) / visible.h).clamp(0.0, 1.0);
  return AskodoxEyesBox(x(b.l), y(b.t), x(b.r), y(b.b));
}

/// Back again: a box of what he sees as shares of the camera's picture.
AskodoxEyesBox askodoxLiveWhole(AskodoxEyesBox b, AskodoxEyesBox visible) => AskodoxEyesBox(visible.l + b.l * visible.w,
    visible.t + b.t * visible.h, visible.l + b.r * visible.w, visible.t + b.b * visible.h);

/// The things the phone's own finder may name. It knows neither a scale nor a cash box and calls them a microwave or a
/// laptop, so only names that are hard to get wrong in a shop are here; anything else is not drawn.
String askodoxLiveName(String label, bool te) => switch (label) {
      'person' => askodoxWords(te, 'మనిషి', 'Person'),
      'bird' => askodoxWords(te, 'కోడి / పక్షి', 'Bird'),
      'bottle' => askodoxWords(te, 'బాటిల్', 'Bottle'),
      'cup' => askodoxWords(te, 'కప్పు', 'Cup'),
      'bowl' => askodoxWords(te, 'గిన్నె', 'Bowl'),
      'knife' => askodoxWords(te, 'కత్తి', 'Knife'),
      'chair' => askodoxWords(te, 'కుర్చీ', 'Chair'),
      'dining table' => askodoxWords(te, 'టేబుల్', 'Table'),
      'refrigerator' => askodoxWords(te, 'ఫ్రిజ్', 'Fridge'),
      'cell phone' => askodoxWords(te, 'ఫోన్', 'Phone'),
      'bicycle' => askodoxWords(te, 'సైకిల్', 'Bicycle'),
      'motorcycle' => askodoxWords(te, 'బైక్', 'Motorbike'),
      'car' => askodoxWords(te, 'కారు', 'Car'),
      'bus' => askodoxWords(te, 'బస్సు', 'Bus'),
      'truck' => askodoxWords(te, 'లారీ', 'Lorry'),
      'cat' => askodoxWords(te, 'పిల్లి', 'Cat'),
      'dog' => askodoxWords(te, 'కుక్క', 'Dog'),
      'cow' => askodoxWords(te, 'ఆవు', 'Cow'),
      'sheep' => askodoxWords(te, 'మేక / గొర్రె', 'Goat / sheep'),
      _ => '',
    };

/// A new box needs this much certainty; one already on the screen stays down to [askodoxLiveStay] (no blinking).
const askodoxLiveStart = 0.5, askodoxLiveStay = 0.35;
const askodoxLiveBoxesMost = 12;

class _Track {
  _Track(this.id, this.label, this.box);
  final int id;
  final String label;
  AskodoxEyesBox box;
  int missed = 0;
}

/// The same person keeps the same box from look to look. A look the phone could not do is not given here at all.
class AskodoxLiveTrack {
  final List<_Track> _kept = [];
  int _next = 1;

  void clear() => _kept.clear();

  /// People on the picture now, each counted once.
  int get people => _kept.where((k) => k.label == 'person' && k.missed == 0).length;

  void look(List<AskodoxAiThing> things) {
    final found = [
      for (final t in things)
        if (t.score >= askodoxLiveStay && askodoxLiveName(t.label, false).isNotEmpty) t
    ]..sort((a, b) => b.score.compareTo(a.score));
    final pairs = <(double, _Track, AskodoxAiThing)>[];
    for (final k in _kept) {
      for (final t in found) {
        if (t.label != k.label) continue;
        final b = AskodoxEyesBox(t.l, t.t, t.r, t.b);
        final wide = math.max(k.box.w, b.w), high = math.max(k.box.h, b.h);
        final far = math.max((b.cx - k.box.cx).abs() / wide, (b.cy - k.box.cy).abs() / high);
        if (far <= 1.2) pairs.add((far - k.box.overlap(b), k, t));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    final done = <Object>{};
    for (final (_, k, t) in pairs) {
      if (done.contains(k) || done.contains(t)) continue;
      done
        ..add(k)
        ..add(t);
      final to = AskodoxEyesBox(t.l, t.t, t.r, t.b);
      final step = math.max((to.cx - k.box.cx).abs() / to.w, (to.cy - k.box.cy).abs() / to.h);
      // a real step goes there at once (a box behind a walking person looks broken), a small shake only half way
      k.box = step > 0.25
          ? to
          : AskodoxEyesBox((k.box.l + to.l) / 2, (k.box.t + to.t) / 2, (k.box.r + to.r) / 2, (k.box.b + to.b) / 2);
      k.missed = 0;
    }
    for (final k in _kept) {
      if (!done.contains(k)) k.missed++;
    }
    _kept.removeWhere((k) => k.missed >= 2);
    for (final t in found) {
      if (!done.contains(t) && t.score >= askodoxLiveStart) _kept.add(_Track(_next++, t.label, AskodoxEyesBox(t.l, t.t, t.r, t.b)));
    }
  }

  /// What is drawn: only what is on the screen, people first; a thing lying on a named place is that place.
  List<AskodoxLiveBox> shown(AskodoxEyesBox visible, bool te, {List<AskodoxEyesBox> places = const []}) {
    final out = <AskodoxLiveBox>[];
    for (final k in _kept) {
      final b = askodoxLiveSeen(k.box, visible);
      if (b == null) continue;
      final person = k.label == 'person';
      if (!person && places.any((p) => p.cover(b) > 0.6 * math.min(p.area, b.area))) continue;
      out.add(AskodoxLiveBox(b, person ? AskodoxLiveKind.person : AskodoxLiveKind.thing, askodoxLiveName(k.label, te), id: k.id));
    }
    int first(AskodoxLiveBox b) => b.kind == AskodoxLiveKind.person ? 0 : 1;
    out.sort((a, b) => first(a) != first(b) ? first(a) - first(b) : b.box.area.compareTo(a.box.area));
    return out.take(askodoxLiveBoxesMost).toList();
  }
}

// ------------------------------------------------------------------------------------------------ still / moved

/// Which share of the picture changed, a lamp or the camera's own brightness taken out first.
double askodoxLiveChanged(List<int> a, List<int> b) {
  if (a.isEmpty || a.length != b.length) return 1;
  var sa = 0, sb = 0;
  for (var i = 0; i < a.length; i++) {
    sa += a[i];
    sb += b[i];
  }
  final shift = (sb - sa) / a.length;
  var n = 0;
  for (var i = 0; i < a.length; i++) {
    if ((b[i] - a[i] - shift).abs() >= 24) n++;
  }
  return n / a.length;
}

double askodoxLiveBright(List<int> g) => g.isEmpty ? 0 : g.fold(0, (s, v) => s + v) / g.length;

/// The biggest moving spots (at most two) of a picture that stands still as a whole. The hand's own sway slides every edge
/// by a cell or two and a lamp lifts the whole picture: a cell moved only when nothing like it stood within two cells.
List<AskodoxEyesBox> askodoxLiveMoves(List<int> before, List<int> now, int w, int h, {int least = 14}) {
  if (before.length != w * h || now.length != w * h || askodoxLiveChanged(before, now) > 0.3) return const [];
  final shift = askodoxLiveBright(now) - askodoxLiveBright(before);
  bool other(int i) {
    final v = now[i] - shift, x = i % w, y = i ~/ w;
    if ((v - before[i]).abs() < 24) return false;
    var low = 1 << 30, high = -1;
    for (var ny = math.max(0, y - 2); ny <= math.min(h - 1, y + 2); ny++) {
      for (var nx = math.max(0, x - 2); nx <= math.min(w - 1, x + 2); nx++) {
        final o = before[ny * w + nx];
        if (o < low) low = o;
        if (o > high) high = o;
      }
    }
    return v < low - 24 || v > high + 24;
  }

  final on = [for (var i = 0; i < now.length; i++) other(i)];
  final spots = <(int, AskodoxEyesBox)>[];
  for (var start = 0; start < on.length; start++) {
    if (!on[start]) continue;
    on[start] = false;
    final todo = [start];
    var n = 0, l = w, t = h, r = 0, b = 0;
    while (todo.isNotEmpty) {
      final i = todo.removeLast(), x = i % w, y = i ~/ w;
      n++;
      l = math.min(l, x);
      r = math.max(r, x + 1);
      t = math.min(t, y);
      b = math.max(b, y + 1);
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1), (2, 0), (-2, 0)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h || !on[ny * w + nx]) continue;
        on[ny * w + nx] = false;
        todo.add(ny * w + nx);
      }
    }
    if (n >= least) spots.add((n, AskodoxEyesBox(l / w, t / h, r / w, b / h)));
  }
  spots.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final s in spots.take(2)) s.$2];
}

/// Knows whether the PHONE stands still and whether it was turned away since the last picture the server saw. The turning
/// sensor tells it; many small phones have none, there the picture itself does.
class AskodoxLiveMotion {
  static const shake = 0.15; // radians a second: more is not standing still
  static const noise = 0.02; // less is the sensor's own drift
  static const away = 8 * math.pi / 180;

  /// How far the picture slides for a turn of one radian, in picture widths (a phone's main camera held upright, 45
  /// degrees wide): a box stays on its thing while the hand sways.
  static const slide = 1.2;

  DateTime? _turnAt, _firstTurn, _shook;
  double _x = 0, _y = 0, _z = 0;

  /// The last time the phone was turned to look at something else: renewed as long as he goes on turning, whether or not
  /// the server looks. People who come into view then did not come into the shop.
  DateTime? turnedAt;
  static const aside = 5 * math.pi / 180;
  double _ax = 0, _ay = 0, _az = 0;
  List<int>? _view; // the same for a phone without the sensor
  bool _moved = false;
  List<int>? _looked, _before;
  double _step = 1; // how much changed between the last two grids
  double _gx = 0, _gy = 0;

  void turn(double x, double y, double z, DateTime at) {
    final last = _turnAt;
    _turnAt = at;
    _firstTurn ??= at;
    final speed = math.sqrt(x * x + y * y + z * z);
    if (speed >= shake) _shook = at;
    if (last == null || speed < noise) return;
    final s = (at.difference(last).inMicroseconds / 1e6).clamp(0.0, 0.5);
    _x += x * s;
    _y += y * s;
    _z += z * s;
    if (math.sqrt(_x * _x + _y * _y + _z * _z) > away) _moved = true;
    _ax += x * s;
    _ay += y * s;
    _az += z * s;
    if (math.sqrt(_ax * _ax + _ay * _ay + _az * _az) > aside) {
      turnedAt = at;
      _ax = _ay = _az = 0;
    }
  }

  void gravity(double x, double y) {
    _gx = x;
    _gy = y;
  }

  /// The phone lies on its side: the picture would be read lying down.
  bool get sideways => _gx.abs() > 7 && _gy.abs() < 5;

  void grid(List<int> g, DateTime at) {
    final before = _before, looked = _looked;
    _before = g;
    _step = before == null ? 1 : askodoxLiveChanged(before, g);
    // the turning sensor already follows the hand; there only another view altogether counts
    if (looked != null && askodoxLiveChanged(looked, g) >= (_turnAt == null ? 0.3 : 0.5)) _moved = true;
    if (_turnAt != null) return;
    final view = _view ??= g;
    if (askodoxLiveChanged(view, g) >= 0.3) {
      turnedAt = at;
      _view = g;
    }
  }

  /// The server gets this picture: from here on "moved" counts anew.
  void looked() {
    _looked = _before;
    _x = _y = _z = 0;
    _moved = false;
  }

  bool get moved => _moved;

  /// Where a thing of the last server picture is now: moved by this share of the picture's width and height. [aspect] =
  /// the camera picture's width / height. Turned to the left = everything slides to the right; tipped up = down.
  (double, double) slid(double aspect) => (_y * slide, _x * slide * aspect);

  bool still(DateTime now) {
    final turn = _turnAt, first = _firstTurn, shook = _shook;
    if (turn != null && first != null && now.difference(turn) < const Duration(seconds: 2)) {
      return now.difference(first) >= const Duration(seconds: 1) &&
          (shook == null || now.difference(shook) >= const Duration(seconds: 1));
    }
    return _step < 0.12;
  }
}
