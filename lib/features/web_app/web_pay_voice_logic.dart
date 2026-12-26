/// The iPhone payment voice (owner 2026-12-14), the part with no browser in it so tests can run it: which shop
/// payments are new since the page started listening, and which sentence to speak for each.
///
/// The server writes the sentence (`announcement`, one per language, the same words the Android phones speak), so
/// the iPhone says exactly what the shop's Android phone says.
class AskodoxWebPayVoiceTracker {
  final Set<String> _seen = <String>{};
  bool _primed = false;

  /// True once the first list was read (payments from before "Voice on" are never spoken).
  bool get primed => _primed;

  /// Forget everything (another shop was picked, or the voice was turned off and on again).
  void reset() {
    _seen.clear();
    _primed = false;
  }

  /// The payments to speak now, oldest first, at most [max]. The first call only remembers what is already there.
  List<Map<String, Object?>> fresh(List<Map<String, Object?>> events, {int max = 3}) {
    final out = <Map<String, Object?>>[];
    for (final e in events) {
      final id = '${e['id'] ?? ''}';
      if (id.isEmpty || !_seen.add(id)) continue;
      if (_primed) out.add(e);
    }
    if (_seen.length > 500) {
      // Keep the newest ids only; the server list is newest first, so the ids in this list are the ones to keep.
      final keep = events.map((e) => '${e['id'] ?? ''}').where((id) => id.isNotEmpty).toSet();
      _seen.retainAll(keep);
    }
    _primed = true;
    // The server sends newest first; speak in the order the money came.
    final ordered = out.reversed.toList();
    return ordered.length > max ? ordered.sublist(ordered.length - max) : ordered;
  }
}

/// The sentence for [event] in [language]: the server's own words, then Telugu, then English. Empty when none.
String askodoxWebPayVoiceText(Map<String, Object?> event, String language) {
  final a = event['announcement'];
  if (a is! Map) return '';
  for (final lang in [language, 'te', 'en']) {
    final text = '${a[lang] ?? ''}'.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// The amount as people say it ("₹250" or "₹250.50"), for the written card under the voice.
String askodoxWebPayVoiceAmount(Map<String, Object?> event) {
  final p = event['amount_paise'];
  if (p is! num) return '';
  final rupees = p ~/ 100, paise = (p % 100).round();
  return paise == 0 ? '₹$rupees' : '₹$rupees.${paise.toString().padLeft(2, '0')}';
}
