import 'dart:async';

/// [work]'s answer, or [fallback] when it has not answered within [limit] (or failed). The work itself is not
/// stopped. Uses a plain Timer (not `Future.timeout`), so fake-async widget tests drive it like any other timer.
Future<T> askodoxWithin<T>(Future<T> work, Duration limit, T fallback) {
  final done = Completer<T>();
  final timer = Timer(limit, () {
    if (!done.isCompleted) done.complete(fallback);
  });
  work.then((value) {
    timer.cancel();
    if (!done.isCompleted) done.complete(value);
  }, onError: (Object _) {
    timer.cancel();
    if (!done.isCompleted) done.complete(fallback);
  });
  return done.future;
}

/// Questions asked one after the other on one page (a month, a day, a filter, the words of a search): only the LAST one's answer
/// is shown (full audit 2026-12-28: on a slow line the answer about October came after the one about November, and October's
/// money stood under November's name).
///
/// ```dart
/// final turn = _latest.next();
/// final d = await repo.report(month);
/// if (!mounted || !_latest.isNow(turn)) return;   // the same line first in the `catch`
/// ```
class AskodoxLatest {
  int _turn = 0;

  int next() => ++_turn;
  bool isNow(int turn) => turn == _turn;
}
