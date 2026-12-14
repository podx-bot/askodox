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
