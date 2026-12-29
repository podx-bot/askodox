import 'dart:convert';
import '../../core/i18n/app_words.dart';

/// Cash count (owner 2026-12-01): pure rules -- lines from the reader, batches added together, the slip text.
/// Money is in paise (whole numbers only).

/// One rupee value and how many pieces of it.
class AskodoxCashLine {
  const AskodoxCashLine({required this.kind, required this.value, required this.count});

  /// 'note' or 'coin'.
  final String kind;
  final int value;
  final int count;

  int get amountPaise => value * count * 100;

  AskodoxCashLine withCount(int n) => AskodoxCashLine(kind: kind, value: value, count: n);

  Map<String, Object> toJson() => {'kind': kind, 'value': value, 'count': count};
}

/// Values a person can add by hand (same as the server's list).
const askodoxCashNoteValues = [2000, 500, 200, 100, 50, 20, 10, 5];
const askodoxCashCoinValues = [20, 10, 5, 2, 1];

/// How many slips stay on this phone.
const askodoxCashKeep = 30;

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// The server's `lines` -> lines (unknown kinds / values dropped).
List<AskodoxCashLine> askodoxCashLinesFrom(Object? raw) {
  final out = <AskodoxCashLine>[];
  if (raw is! List) return out;
  for (final row in raw) {
    if (row is! Map) continue;
    final kind = '${row['kind'] ?? ''}';
    final value = _int(row['value']);
    final count = _int(row['count']);
    final allowed = kind == 'note' ? askodoxCashNoteValues : kind == 'coin' ? askodoxCashCoinValues : const <int>[];
    if (allowed.contains(value) && count > 0) out.add(AskodoxCashLine(kind: kind, value: value, count: count));
  }
  return askodoxCashMerge(const [], out);
}

/// Two counts added together (a second photo of more money): same value + kind -> one line. Notes first, big first.
/// A line set to 0 goes away.
List<AskodoxCashLine> askodoxCashMerge(List<AskodoxCashLine> a, List<AskodoxCashLine> b) {
  final counts = <String, int>{};
  for (final line in [...a, ...b]) {
    final key = '${line.kind}:${line.value}';
    counts[key] = (counts[key] ?? 0) + line.count;
  }
  final out = <AskodoxCashLine>[];
  counts.forEach((key, n) {
    if (n <= 0) return;
    final parts = key.split(':');
    out.add(AskodoxCashLine(kind: parts[0], value: int.parse(parts[1]), count: n));
  });
  out.sort((x, y) {
    if (x.kind != y.kind) return x.kind == 'note' ? -1 : 1;
    return y.value.compareTo(x.value);
  });
  return out;
}

/// One value's count changed by hand (+ / - / typed). 0 removes it; a new value is added.
List<AskodoxCashLine> askodoxCashSet(List<AskodoxCashLine> lines, String kind, int value, int count) {
  final rest = [for (final l in lines) if (!(l.kind == kind && l.value == value)) l];
  return askodoxCashMerge(rest, count > 0 ? [AskodoxCashLine(kind: kind, value: value, count: count)] : const []);
}

int askodoxCashTotalPaise(List<AskodoxCashLine> lines) => lines.fold(0, (sum, l) => sum + l.amountPaise);
int askodoxCashPieces(List<AskodoxCashLine> lines) => lines.fold(0, (sum, l) => sum + l.count);

/// Whole rupees with Indian grouping: 185000 paise -> "₹1,850"; paise shown only when there are some.
String askodoxCashRupees(int paise) {
  final rupees = paise ~/ 100;
  final rest = paise % 100;
  final digits = '$rupees';
  String grouped;
  if (digits.length <= 3) {
    grouped = digits;
  } else {
    final last3 = digits.substring(digits.length - 3);
    var head = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (head.length > 2) {
      parts.insert(0, head.substring(head.length - 2));
      head = head.substring(0, head.length - 2);
    }
    if (head.isNotEmpty) parts.insert(0, head);
    grouped = '${parts.join(',')},$last3';
  }
  return rest == 0 ? '₹$grouped' : '₹$grouped.${rest.toString().padLeft(2, '0')}';
}

String _two(int n) => n.toString().padLeft(2, '0');

String askodoxCashWhen(DateTime at) => '${_two(at.day)}-${_two(at.month)}-${at.year} ${_two(at.hour)}:${_two(at.minute)}';

/// The slip to share (WhatsApp / anywhere): one line per value, pieces, total.
String askodoxCashSlipText(List<AskodoxCashLine> lines, bool te, DateTime at, {String title = ''}) {
  final head = title.trim().isNotEmpty ? title.trim() : (askodoxWords(te, 'క్యాష్ లెక్క', 'Cash count'));
  final rows = [
    for (final l in lines)
      '${askodoxCashRupees(l.value * 100)}${l.kind == 'coin' ? (te ? ' నాణెం' : ' coin') : ''} × ${l.count} = ${askodoxCashRupees(l.amountPaise)}',
  ];
  final pieces = askodoxCashPieces(lines);
  return [
    '$head · ${askodoxCashWhen(at)}',
    ...rows,
    '${askodoxWords(te, 'మొత్తం', 'Total')} ($pieces ${te ? 'పీసులు' : askodoxWordsFor('pieces')}): ${askodoxCashRupees(askodoxCashTotalPaise(lines))}',
    askodoxWords(te, '— ASKODOX క్యాష్ లెక్క', '— ASKODOX Cash count'),
  ].join('\n');
}

/// What the voice says when the count is in.
String askodoxCashSpoken(List<AskodoxCashLine> lines, bool te) {
  final total = askodoxCashTotalPaise(lines) ~/ 100;
  final pieces = askodoxCashPieces(lines);
  return te ? 'మొత్తం $total రూపాయలు, $pieces పీసులు.' : askodoxFill('Total {0} rupees, {1} pieces.', [total, pieces]);
}

/// The reader's honest notes (server `hints`). Never says "fake".
String askodoxCashHintText(String code, bool te) => switch (code) {
      'not_money' => askodoxWords(te, 'ఫోటోలో డబ్బు కనిపించలేదు. నోట్లు పరిచి మళ్ళీ తీయండి.', 'No money seen in the photo. Spread the notes and try again.'),
      'stacked' => askodoxWords(te, 'కొన్ని నోట్లు ఒకదానిమీద ఒకటి ఉన్నాయి — లెక్క సుమారు. విడివిడిగా పరిచి మళ్ళీ తీయండి.', 'Some notes are on top of each other, so this is a rough count. Spread them apart and take it again.'),
      'unclear' => askodoxWords(te, 'కొన్ని పీసుల విలువ చదవలేకపోయాను — చేత్తో సరిచూడండి.', 'Some pieces could not be read. Check them by hand.'),
      'odd' => askodoxWords(te, 'ఒక నోటు కొంచెం వేరుగా కనిపిస్తోంది — చేత్తో చూడండి. అసలు/నకిలీ ఫోన్ చెప్పలేదు; బ్యాంక్ మెషిన్ చెబుతుంది.', 'One currency note looks a little different. Check it by hand: a phone cannot say if a note is real; a bank machine can.'),
      'unreadable' => askodoxWords(te, 'ఈ వీడియో తెరవలేకపోయాను. ఫోన్ కెమెరాతో మళ్ళీ తీయండి.', 'Could not open this video. Record it again with the phone camera.'),
      'too_long' => askodoxWords(te, 'వీడియో 3 నిమిషాల కంటే పెద్దది — మొదటి 3 నిమిషాలే లెక్కించాను. మిగతాది ఇంకో వీడియోగా కలపండి.', 'The video is over 3 minutes: only the first 3 were counted. Add the rest as another video.'),
      _ => '',
    };

/// A video count's honest frame (owner 2026-12-02): the total is APPROXIMATE, with a range and the unread notes.
class AskodoxCashVideoResult {
  const AskodoxCashVideoResult(
      {required this.lines, this.lowPaise = 0, this.highPaise = 0, this.unclear = 0, this.likelyValue = 0, this.confidence = ''});

  final List<AskodoxCashLine> lines;
  final int lowPaise;
  final int highPaise;
  final int unclear;
  final int likelyValue;
  final String confidence;

  factory AskodoxCashVideoResult.from(Map<String, Object?> out) => AskodoxCashVideoResult(
        lines: askodoxCashLinesFrom(out['lines']),
        lowPaise: _int(out['low_paise']),
        highPaise: _int(out['high_paise']),
        unclear: _int(out['unclear']),
        likelyValue: askodoxCashNoteValues.contains(_int(out['likely_value'])) ? _int(out['likely_value']) : 0,
        confidence: '${out['confidence'] ?? ''}',
      );

  /// "₹11,100 – ₹12,100" (empty when the server gave no range).
  String range() => highPaise > lowPaise ? '${askodoxCashRupees(lowPaise)} – ${askodoxCashRupees(highPaise)}' : '';
}

/// Live counter (owner 2026-12-02, like a counting machine): each frame says which single note / coin is in the box
/// (0 = none). A piece is counted when it APPEARS: after an empty box or a different value. The same note held still
/// is never counted twice; two notes of the same value need the box emptied between them (the screen says so).
class AskodoxCashLiveTally {
  AskodoxCashLiveTally();

  final List<AskodoxCashLine> added = [];
  String _inBox = '';

  /// One frame's answer -> the piece just counted, or null.
  AskodoxCashLine? see({required String kind, required int value, bool clear = true}) {
    final key = value > 0 && clear && (kind == 'note' || kind == 'coin') ? '$kind:$value' : '';
    if (value <= 0 || kind.isEmpty) {
      _inBox = '';
      return null;
    }
    if (key.isEmpty || key == _inBox) return null; // blurred frame or the same note still there
    final allowed = kind == 'note' ? askodoxCashNoteValues : askodoxCashCoinValues;
    if (!allowed.contains(value)) return null;
    _inBox = key;
    final piece = AskodoxCashLine(kind: kind, value: value, count: 1);
    added.add(piece);
    return piece;
  }

  /// "Remove the last one" (a wrong read). Null when nothing was counted.
  AskodoxCashLine? undo() => added.isEmpty ? null : added.removeLast();

  List<AskodoxCashLine> get lines => askodoxCashMerge(const [], added);
}

/// The spoken word for a live piece ("ఐదు వందలు" / "500").
String askodoxCashSpokenPiece(AskodoxCashLine piece, bool te) {
  if (!te) return '${piece.value}${piece.kind == 'coin' ? ' coin' : ''}';
  const words = {
    2000: 'రెండు వేలు', 500: 'ఐదు వందలు', 200: 'రెండు వందలు', 100: 'వంద', 50: 'యాభై', 20: 'ఇరవై', 10: 'పది',
    5: 'ఐదు', 2: 'రెండు', 1: 'ఒకటి',
  };
  return '${words[piece.value] ?? piece.value}${piece.kind == 'coin' ? ' నాణెం' : ''}';
}

/// One saved count, on this phone only.
class AskodoxCashSlip {
  const AskodoxCashSlip({required this.id, required this.at, required this.lines, this.title = ''});
  final String id;
  final String at;
  final String title;
  final List<AskodoxCashLine> lines;

  Map<String, Object> toJson() => {'id': id, 'at': at, 'title': title, 'lines': [for (final l in lines) l.toJson()]};
}

String askodoxCashEncode(List<AskodoxCashSlip> slips) => jsonEncode([for (final s in slips) s.toJson()]);

List<AskodoxCashSlip> askodoxCashDecode(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [
      for (final row in list)
        if (row is Map && '${row['id'] ?? ''}'.isNotEmpty)
          AskodoxCashSlip(
              id: '${row['id']}', at: '${row['at'] ?? ''}', title: '${row['title'] ?? ''}',
              lines: askodoxCashLinesFrom(row['lines'])),
    ];
  } catch (_) {
    return const [];
  }
}
