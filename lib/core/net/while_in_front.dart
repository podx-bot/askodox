import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

/// "Ask again every ... while this page is in front" (audit 2026-12-28: pages kept asking the server behind other apps
/// and with the phone locked, every phone, all day). THE one timer for asking again; a page never uses a bare
/// `Timer.periodic` for a server question.
///
/// ```dart
/// late final _again = AskodoxWhileInFront(const Duration(seconds: 8), _load, page: this);
/// initState: _load(); _again.start();      // start(now: true) = the first question too
/// dispose:   _again.stop();
/// _again.stop();                           // nothing more can change (delivered, cancelled)
/// _again.every = const Duration(minutes: 5); // nothing is going on: slower, from now
/// _again.now();                            // something just happened: out of turn
/// ```
///
/// - App left or phone locked: nothing is asked. Back again: asked once at once, then every [every].
/// - [page] given: also nothing while another page lies over it or another tab is open; asked at once when it is seen
///   again (a sheet or a dialog over the page does not count: the page is still seen).
/// - A question still on its way is not asked a second time (one that never ends is given up after a minute).
/// - An error in [ask] is swallowed: the next turn asks again.
class AskodoxWhileInFront with WidgetsBindingObserver {
  AskodoxWhileInFront(Duration every, this.ask, {this.page}) : _every = every;

  /// What to ask. Called one at a time.
  final FutureOr<void> Function() ask;

  /// The page this belongs to; null = the whole app.
  final State? page;

  Duration _every;
  Duration get every => _every;

  /// Another pace from now on (the same pace again changes nothing).
  set every(Duration value) {
    if (value == _every) return;
    _every = value;
    if (_timer != null) _clock();
  }

  /// Is ASKODOX on the screen now? (`inactive` = the notification shade or a permission question over it: still seen.)
  static bool get appInFront => _front(WidgetsBinding.instance.lifecycleState);

  static bool _front(AppLifecycleState? state) => switch (state) {
        AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
        _ => true,
      };

  static const _giveUp = Duration(minutes: 1);

  bool _on = false;
  bool _left = false;
  bool _missed = false;
  bool _more = false;
  Timer? _timer;
  Object? _asking;
  Timer? _askingEnds;
  ValueListenable<TickerModeData>? _seen;

  bool get running => _on;

  /// Is it asking now, or is the app / the page out of sight?
  bool get inFront => _on && !_left && _pageSeen();

  /// Something just happened (booked, paid, a message came): asked out of turn, never twice at the same time. The answer of
  /// a question that is already on its way may be from before it happened: then it is asked once more right after that.
  void now() {
    if (_asking != null) _more = true;
    unawaited(_ask());
  }

  void start({bool now = false}) {
    if (_on) return;
    _on = true;
    _left = !appInFront;
    WidgetsBinding.instance.addObserver(this);
    if (!_left) _clock();
    if (now) unawaited(_ask());
  }

  void stop() {
    if (!_on) return;
    _on = false;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
    _askingEnds?.cancel();
    _askingEnds = null;
    _asking = null;
    _more = false;
    _seen?.removeListener(_seenChanged);
    _seen = null;
  }

  void _clock() {
    _timer?.cancel();
    _timer = Timer.periodic(_every, (_) => unawaited(_ask()));
  }

  /// Nothing (opaque) lies over the page and its tab is the open one.
  bool _pageSeen() {
    final page = this.page;
    if (page == null) return true;
    if (!page.mounted) return false;
    final seen = TickerMode.getValuesNotifier(page.context);
    if (!identical(seen, _seen)) {
      _seen?.removeListener(_seenChanged);
      _seen = seen..addListener(_seenChanged);
    }
    return seen.value.enabled;
  }

  void _seenChanged() {
    if (!_on || _left || !_missed || _seen?.value.enabled != true) return;
    // The page above has just gone: ask after this frame, never while the tree is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_on && !_left && _missed) unawaited(_ask());
    });
  }

  Future<void> _ask() async {
    if (!_on || _left || _asking != null) return;
    if (!_pageSeen()) {
      _missed = true;
      return;
    }
    _missed = _more = false;
    final mine = _asking = Object();
    _askingEnds = Timer(_giveUp, () {
      if (identical(_asking, mine)) _asking = null;
    });
    try {
      await ask();
    } catch (_) {
      // the next turn asks again
    }
    if (!identical(_asking, mine)) return;
    _asking = null;
    _askingEnds?.cancel();
    _askingEnds = null;
    if (_more) unawaited(_ask());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_on) return;
    if (!_front(state)) {
      _left = true;
      _timer?.cancel();
      _timer = null;
    } else if (_left) {
      _left = false;
      _clock();
      unawaited(_ask());
    }
  }
}
