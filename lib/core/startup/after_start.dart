import 'dart:async';

/// The first seconds belong to the page the person looks at (audit 2026-12-28, APPSPEED-9): small questions nobody waits for go
/// out [quiet] after Home was drawn, not together with the ones Home needs. Whoever needs an answer before that calls [now].
class AskodoxAfterStart {
  AskodoxAfterStart._();

  static const quiet = Duration(seconds: 5);

  /// Home may never come (the app opened on another page): then this long after the first question.
  static const longest = Duration(seconds: 20);

  /// On in the real app only (main.dart); a test asks at once.
  static bool waits = false;

  static final Set<Completer<void>> _line = {};
  static Timer? _timer;
  static bool _drawn = false, _over = false;

  static bool get isOver => !waits || _over;

  /// Done when the quiet time is over; at once when it is.
  static Future<void> get over {
    if (isOver) return Future<void>.value();
    _timer ??= Timer(longest, now);
    final one = Completer<void>();
    _line.add(one);
    return one.future;
  }

  static void homeDrawn() {
    if (isOver || _drawn) return;
    _drawn = true;
    _timer?.cancel();
    _timer = Timer(quiet, now);
  }

  static void now() {
    if (isOver) return;
    _over = true;
    _timer?.cancel();
    _timer = null;
    for (final one in _line) {
      one.complete();
    }
    _line.clear();
  }

  /// A new start (tests).
  static void reset() {
    now();
    _timer?.cancel();
    _timer = null;
    _drawn = false;
    _over = false;
  }
}
