import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../api/api_client.dart';
import '../api/api_models.dart';

/// Thrown by an [AskodoxShopAsk] when watching cannot work (signed out, not this shop's team, an older server).
class AskodoxShopWatchStop implements Exception {
  const AskodoxShopWatchStop();
}

/// One wait on `GET /api/pos/businesses/{id}/changes`: `{boot, v}`, null on a network / server error.
typedef AskodoxShopAsk = Future<Map<String, Object?>?> Function(String businessId, int since, String boot);

/// The real ask: straight to the API (no POS retry, no "server refused" nudge), held up to 25 s by the server.
AskodoxShopAsk askodoxShopAsk(ApiClient api) => (businessId, since, boot) async {
      final result = await api.get<Object?>('/api/pos/businesses/${Uri.encodeComponent(businessId)}/changes',
          options: ApiRequestOptions(
              timeout: const Duration(seconds: 35), query: {'since': since, 'boot': boot, 'wait': 25}));
      if (result is ApiSuccess<Object?>) {
        final data = result.data;
        return data is Map ? data.map((k, v) => MapEntry('$k', v)) : null;
      }
      final code = (result as ApiError<Object?>).failure.statusCode;
      if (code == 401 || code == 403 || code == 404) throw const AskodoxShopWatchStop();
      return null;
    };

/// Live refresh for an open shop page (owner 2026-12-10, speed fix 5): the server answers the moment anything in the
/// shop changes (a customer order, a table request, a staff action) and the page reloads at once, instead of asking
/// every 3-10 s. While the watch is healthy the page's own timer only does a safety load every [safetyEvery]; when it
/// is not (offline, old server, error) [pollDue] is always true, so the page polls exactly as before.
///
/// Off until [live] is set (only `main()` sets it), so tests and previews keep their old polling and open no waits.
class AskodoxShopWatch with WidgetsBindingObserver {
  AskodoxShopWatch({
    required this.businessId,
    required this.ask,
    required this.onChange,
    this.safetyEvery = const Duration(seconds: 15),
    this.settle = const Duration(milliseconds: 500),
    this.minGap = const Duration(seconds: 1),
    Random? random,
  }) : _random = random ?? Random();

  static bool live = false;

  /// "New order" and other shop pushes that arrive while ASKODOX is open (their route is `/desk/{business id}`).
  static final StreamController<String> _pushed = StreamController<String>.broadcast();

  /// Called for every push shown while the app is open; a shop route wakes that shop's open pages at once.
  static void pushed(String? route) {
    final r = (route ?? '').trim();
    if (!r.startsWith('/desk/')) return;
    final id = r.substring(6).split(RegExp(r'[/?#]')).first;
    if (id.isNotEmpty) _pushed.add(id);
  }

  final String businessId;
  final AskodoxShopAsk ask;

  /// Reloads the page's data. Called one at a time; a change during a reload runs it once more afterwards.
  final Future<void> Function() onChange;
  final Duration safetyEvery;
  final Duration settle;
  final Duration minGap;
  final Random _random;

  int _gen = 0;
  bool _running = false;
  bool _healthy = false;
  bool _paused = false;
  bool _loading = false;
  bool _again = false;
  Timer? _settleTimer;
  StreamSubscription<String>? _pushSub;
  DateTime _lastLoad = DateTime.now();

  /// True while the server is answering, so the page may relax its own timer.
  bool get healthy => _running && _healthy && !_paused;

  void start() {
    if (!live || _running || businessId.isEmpty) return;
    _running = true;
    _paused = false;
    WidgetsBinding.instance.addObserver(this);
    _pushSub = _pushed.stream.where((id) => id == businessId).listen((_) => _changed());
    unawaited(_loop(++_gen));
  }

  void stop() {
    if (!_running) return;
    _running = false;
    _healthy = false;
    _gen++;
    _settleTimer?.cancel();
    _settleTimer = null;
    unawaited(_pushSub?.cancel());
    _pushSub = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  /// For the page's existing timer: true when it should load now. While the app is in the background nothing loads.
  bool pollDue() {
    if (!_running) return true;
    if (_paused) return false;
    final now = DateTime.now();
    if (!_healthy || now.difference(_lastLoad) >= safetyEvery) {
      _lastLoad = now;
      return true;
    }
    return false;
  }

  /// The page loaded by itself (after its own action): the safety load counts from here.
  void markLoaded() => _lastLoad = DateTime.now();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_running) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_paused) return;
      _paused = true;
      _healthy = false;
      _gen++; // the waiting ask is dropped when it answers
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      _changed(); // whatever changed while the phone was away
      unawaited(_loop(++_gen));
    }
  }

  Future<void> _loop(int gen) async {
    var since = -1;
    var boot = '';
    var failures = 0;
    while (gen == _gen) {
      final started = DateTime.now();
      Map<String, Object?>? answer;
      try {
        answer = await ask(businessId, since, boot);
      } on AskodoxShopWatchStop {
        if (gen == _gen) _healthy = false;
        return; // the page polls as before; a resume tries again
      } catch (_) {
        answer = null;
      }
      if (gen != _gen) return;
      if (answer == null) {
        _healthy = false;
        failures++;
        await Future<void>.delayed(Duration(seconds: min(30, 1 << min(failures, 5))));
        continue;
      }
      failures = 0;
      final newBoot = '${answer['boot'] ?? ''}';
      final v = answer['v'] is num ? (answer['v'] as num).toInt() : int.tryParse('${answer['v']}') ?? 0;
      if (boot.isNotEmpty && newBoot != boot) {
        _changed(spread: true); // the server restarted: every shop reloads, spread over 3 s
      } else if (boot.isNotEmpty && v > since) {
        _changed();
      }
      boot = newBoot;
      since = v;
      _healthy = true;
      final spent = DateTime.now().difference(started);
      if (spent < minGap) await Future<void>.delayed(minGap - spent);
    }
  }

  void _changed({bool spread = false}) {
    if (!_running) return;
    if (_settleTimer != null) return; // already reloading soon: one reload covers a burst of changes
    final wait = spread ? settle + Duration(milliseconds: _random.nextInt(3000)) : settle;
    _settleTimer = Timer(wait, () {
      _settleTimer = null;
      unawaited(_reload());
    });
  }

  Future<void> _reload() async {
    if (!_running) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      do {
        _again = false;
        _lastLoad = DateTime.now();
        try {
          await onChange();
        } catch (_) {}
      } while (_again && _running);
    } finally {
      _loading = false;
    }
  }
}
