import 'dart:async';

/// A TAP IS SEEN AT ONCE (full audit 2026-12-28: on a slow line a tick stood still for half a second or more, and the next tick
/// was thrown away). What the person just changed is shown now, saved behind, and goes back by itself when the save was
/// refused.
///
/// ```dart
/// late final _now = AskodoxShownAtOnce<String>(() { if (mounted) setState(() {}); });
/// final state = _now.of(id) ?? '${row['state']}';                       // in build
/// unawaited(_now.tap(id, 'done', () async => _list = await repo.save(id, 'done'), refused: (e) => say(e)));
/// ```
///
/// - The server's answers lie UNDER what is still on its way: a list that comes back with the first tick does not take
///   the second one off.
/// - Saves of one [lane] go one after the other, in the order of the taps. A server that answers with the whole list needs
///   one lane for the list; rows that are saved each for itself take their own.
/// - Never for money: a payment is shown when the server has it.
class AskodoxShownAtOnce<T extends Object> {
  AskodoxShownAtOnce(this._redraw);

  /// Draws again; does nothing when the page is gone (the saves go on).
  final void Function() _redraw;

  final Map<String, ({T value, int turn})> _mine = {};
  final Map<String, Future<void>> _lanes = {};
  int _turns = 0;

  /// What was tapped for [id] and is still on its way; null = show what the server said.
  T? of(String id) => _mine[id]?.value;
  bool onItsWay(String id) => _mine.containsKey(id);
  bool get quiet => _mine.isEmpty;

  /// [refused]: say it in words; the row is back already. True = saved.
  Future<bool> tap(String id, T value, Future<void> Function() save, {required void Function(Object error) refused, String lane = ''}) {
    final turn = ++_turns;
    _mine[id] = (value: value, turn: turn);
    _redraw();
    return inLine(() async {
      Object? problem;
      try {
        await save();
      } catch (e) {
        problem = e;
      }
      if (_mine[id]?.turn == turn) _mine.remove(id);
      _redraw();
      if (problem != null) refused(problem);
      return problem == null;
    }, lane: lane);
  }

  /// Something else that must keep its place among the taps of [lane] (its answer is the same whole list).
  Future<R> inLine<R>(Future<R> Function() work, {String lane = ''}) {
    final before = _lanes[lane];
    final done = before == null ? work() : before.then((_) => work());
    final tail = done.then<void>((_) {}, onError: (Object _) {});
    _lanes[lane] = tail;
    unawaited(tail.whenComplete(() {
      if (identical(_lanes[lane], tail)) _lanes.remove(lane);
    }));
    return done;
  }
}
