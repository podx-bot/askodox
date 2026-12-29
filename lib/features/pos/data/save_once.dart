import 'dart:convert';
import 'dart:math';

String askodoxNewTxnId() {
  final r = Random.secure();
  return 'pos-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-${List.generate(10, (_) => r.nextInt(36).toRadixString(36)).join()}';
}

/// A failed save. [retryable] = no answer came (no net, timed out, the server fell over), so it may be saved already.
abstract interface class AskodoxSaveFailure {
  bool get retryable;
}

/// ONE ID FOR ONE INTENTION (full audit 2026-12-28). The server saved it, the answer was lost, the app says "please tap again": with
/// a new id at every tap the second tap was a second bill, a second stock entry, a second salary advance. Here the same
/// thing said again keeps the first id until an answer came, and the server answers a known id with what it already has.
///
/// ```dart
/// final _once = AskodoxSaveOnce();                          // in the page's State
/// await _once.save(['stock', body], (id) => repo.stock(shop, {...body, 'client_txn_id': id}));
/// ```
///
/// - Another amount, item or person = another thing = a new id. Saved or refused = done: the next one is a new one.
/// - [keep]: after this long the same words are a new intention. The page may also [startOver] by itself (a new bill, or it has
///   just seen what is really saved).
class AskodoxSaveOnce {
  AskodoxSaveOnce({this.keep = const Duration(minutes: 10), DateTime Function()? now}) : _now = now ?? DateTime.now;

  final Duration keep;
  final DateTime Function() _now;
  final Map<String, ({String id, DateTime at})> _open = {};

  String idFor(Object? what) {
    final now = _now();
    _open.removeWhere((_, v) => now.difference(v.at) > keep);
    return _open.putIfAbsent(jsonEncode(what), () => (id: askodoxNewTxnId(), at: now)).id;
  }

  void startOver() => _open.clear();

  void _done(Object? what, String id) {
    final key = jsonEncode(what);
    if (_open[key]?.id == id) _open.remove(key);
  }

  Future<T> save<T>(Object? what, Future<T> Function(String id) send) async {
    final id = idFor(what);
    try {
      final out = await send(id);
      _done(what, id);
      return out;
    } on AskodoxSaveFailure catch (e) {
      if (!e.retryable) _done(what, id);
      rethrow;
    }
  }
}
