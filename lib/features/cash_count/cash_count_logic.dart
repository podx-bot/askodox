import 'dart:convert';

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
  final head = title.trim().isNotEmpty ? title.trim() : (te ? 'క్యాష్ లెక్క' : 'Cash count');
  final rows = [
    for (final l in lines)
      '${askodoxCashRupees(l.value * 100)}${l.kind == 'coin' ? (te ? ' నాణెం' : ' coin') : ''} × ${l.count} = ${askodoxCashRupees(l.amountPaise)}',
  ];
  final pieces = askodoxCashPieces(lines);
  return [
    '$head · ${askodoxCashWhen(at)}',
    ...rows,
    '${te ? 'మొత్తం' : 'Total'} ($pieces ${te ? 'పీసులు' : 'pieces'}): ${askodoxCashRupees(askodoxCashTotalPaise(lines))}',
    te ? '— ASKODOX క్యాష్ లెక్క' : '— ASKODOX Cash count',
  ].join('\n');
}

/// What the voice says when the count is in.
String askodoxCashSpoken(List<AskodoxCashLine> lines, bool te) {
  final total = askodoxCashTotalPaise(lines) ~/ 100;
  final pieces = askodoxCashPieces(lines);
  return te ? 'మొత్తం $total రూపాయలు, $pieces పీసులు.' : 'Total $total rupees, $pieces pieces.';
}

/// The reader's honest notes (server `hints`). Never says "fake".
String askodoxCashHintText(String code, bool te) => switch (code) {
      'not_money' => te ? 'ఫోటోలో డబ్బు కనిపించలేదు. నోట్లు పరిచి మళ్ళీ తీయండి.' : 'No money seen in the photo. Spread the notes and try again.',
      'stacked' => te
          ? 'కొన్ని నోట్లు ఒకదానిమీద ఒకటి ఉన్నాయి — లెక్క సుమారు. విడివిడిగా పరిచి మళ్ళీ తీయండి.'
          : 'Some notes are on top of each other, so this is a rough count. Spread them apart and take it again.',
      'unclear' => te ? 'కొన్ని పీసుల విలువ చదవలేకపోయాను — చేత్తో సరిచూడండి.' : 'Some pieces could not be read. Check them by hand.',
      'odd' => te
          ? 'ఒక నోటు కొంచెం వేరుగా కనిపిస్తోంది — చేత్తో చూడండి. అసలు/నకిలీ ఫోన్ చెప్పలేదు; బ్యాంక్ మెషిన్ చెబుతుంది.'
          : 'A note looks a little different. Check it by hand: a phone cannot say if a note is real; a bank machine can.',
      _ => '',
    };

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
