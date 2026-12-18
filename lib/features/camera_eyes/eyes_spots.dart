import 'dart:convert';
import 'dart:math' as math;

import 'eyes_logic.dart';

// CAMERA EYES, phase 2 (owner 2026-12-11, docs/designs/camera-eyes-2/design_draft.md sections 1-2). Pure logic, no
// Flutter: SPOTS on a camera (a table, a chair, the counter, the sales scale ...), whether each spot is taken or free
// and for how long, the sales scale, and the shop's working day. Nothing here leaves the phone.

/// Places a spot watches for "taken / free" (dwell). Their spots need an EMPTY picture first.
const askodoxEyesDwellPlaces = {
  'counter',
  'counter_scale',
  'counter_bill',
  'staff',
  'drawer',
  'queue',
  'table',
  'chair',
  'bay',
  'floor',
  'kitchen'
};

/// Phase 3 G: places whose spots also get a people count from the on-phone AI while taken (counts only, never who).
const askodoxEyesPeoplePlaces = {'queue', 'floor', 'chair', 'table', 'counter', 'bay'};

/// Places one camera can have many spots of (each table / chair / bay is its own spot).
const askodoxEyesManyPlaces = {'table', 'chair', 'bay'};

/// At most this many spots on one camera.
const askodoxEyesSpotMax = 12;

/// One watched spot on a camera. [box] = the area (0..1). [digits] = the scale display's digits box when this spot is
/// a scale (unload or counter_scale). [ref] = the spot's EMPTY picture (grey cells inside [box]), taken on the
/// owner's yes; a dwell spot without it gives nothing yet.
class AskodoxEyesSpot {
  const AskodoxEyesSpot({
    required this.id,
    required this.place,
    required this.box,
    this.digits,
    this.ref,
    this.mask,
    this.tableId = '',
    this.tableName = '',
    this.productId = '',
    this.productName = '',
    this.decimals = 2,
    this.on = true,
  });

  final String id, place, tableId, tableName, productId, productName;
  final AskodoxEyesBox box;
  final AskodoxEyesBox? digits;
  final List<int>? ref;

  /// Counter camera: a box (0..1 of the WHOLE picture) pixelated on this phone before the one hand-over picture
  /// leaves it, e.g. the card machine's PIN pad.
  final AskodoxEyesBox? mask;
  final int decimals;
  final bool on;

  bool get dwell => askodoxEyesDwellPlaces.contains(place);
  bool get scale => digits != null && (place == 'unload' || place == 'counter_scale');
  bool get sales => digits != null && place == 'counter_scale';

  AskodoxEyesSpot copyWith({
    AskodoxEyesBox? box,
    AskodoxEyesBox? digits,
    List<int>? ref,
    bool clearRef = false,
    AskodoxEyesBox? mask,
    bool clearMask = false,
    String? tableId,
    String? tableName,
    String? productId,
    String? productName,
    int? decimals,
    bool? on,
  }) =>
      AskodoxEyesSpot(
        id: id,
        place: place,
        box: box ?? this.box,
        digits: digits ?? this.digits,
        ref: clearRef ? null : (ref ?? this.ref),
        mask: clearMask ? null : (mask ?? this.mask),
        tableId: tableId ?? this.tableId,
        tableName: tableName ?? this.tableName,
        productId: productId ?? this.productId,
        productName: productName ?? this.productName,
        decimals: decimals ?? this.decimals,
        on: on ?? this.on,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'place': place,
        'box': box.toJson(),
        if (digits != null) 'digits': digits!.toJson(),
        if (ref != null) 'ref': base64Encode([for (final v in ref!) v.clamp(0, 255)]),
        if (mask != null) 'mask': mask!.toJson(),
        if (tableId.isNotEmpty) 'table_id': tableId,
        if (tableName.isNotEmpty) 'table_name': tableName,
        if (productId.isNotEmpty) 'product_id': productId,
        if (productName.isNotEmpty) 'product_name': productName,
        'decimals': decimals,
        'on': on,
      };

  static AskodoxEyesSpot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}', place = '${raw['place'] ?? ''}';
    final box = AskodoxEyesBox.from(raw['box']);
    if (id.isEmpty || place.isEmpty || box == null) return null;
    List<int>? ref;
    try {
      if (raw['ref'] is String) ref = base64Decode(raw['ref'] as String).toList();
    } catch (_) {
      ref = null; // a broken empty picture: the spot asks for a new one
    }
    return AskodoxEyesSpot(
      id: id,
      place: place,
      box: box,
      digits: AskodoxEyesBox.from(raw['digits']),
      ref: ref,
      mask: AskodoxEyesBox.from(raw['mask']),
      tableId: '${raw['table_id'] ?? ''}',
      tableName: '${raw['table_name'] ?? ''}',
      productId: '${raw['product_id'] ?? ''}',
      productName: '${raw['product_name'] ?? ''}',
      decimals: (int.tryParse('${raw['decimals']}') ?? 2).clamp(0, 3),
      on: raw['on'] != false,
    );
  }
}

/// A short random id for a new spot.
String askodoxEyesSpotId(math.Random random, Iterable<String> taken) {
  const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
  while (true) {
    final id = String.fromCharCodes([for (var i = 0; i < 4; i++) letters.codeUnitAt(random.nextInt(letters.length))]);
    if (!taken.contains(id)) return id;
  }
}

/// The spots of a camera saved before phase 2: its counting zone and its scale display become spots (ids 'z', 'd').
List<AskodoxEyesSpot> askodoxEyesLegacySpots(
    {required String place, AskodoxEyesBox? zone, AskodoxEyesBox? display, int decimals = 2}) {
  return [
    if (zone != null) AskodoxEyesSpot(id: 'z', place: place == 'counter_scale' ? 'counter' : place, box: zone),
    if (display != null)
      AskodoxEyesSpot(
          id: 'd',
          place: place == 'counter_scale' ? 'counter_scale' : 'unload',
          box: display,
          digits: display,
          decimals: decimals),
  ];
}

/// The grey cells of a [w] x [h] grid inside [box], row by row.
List<int> askodoxEyesCellsIn(AskodoxEyesBox box, List<int> grid, int w, int h) {
  if (grid.length != w * h) return const [];
  final x0 = (box.l * w).floor().clamp(0, w - 1), x1 = (box.r * w).ceil().clamp(x0 + 1, w);
  final y0 = (box.t * h).floor().clamp(0, h - 1), y1 = (box.b * h).ceil().clamp(y0 + 1, h);
  return [
    for (var y = y0; y < y1; y++)
      for (var x = x0; x < x1; x++) grid[y * w + x]
  ];
}

/// Share (0..1) of cells that differ from the empty picture by >= [cellDelta], both brightness-normalised first
/// (each grid's mean taken away), so the sun going behind a cloud does not make a spot look taken.
double askodoxEyesSpotDiff(List<num> ref, List<int> now, {int cellDelta = askodoxEyesCellDelta}) {
  if (ref.isEmpty || ref.length != now.length) return 0;
  final mr = ref.fold<double>(0, (a, v) => a + v) / ref.length;
  final mn = now.fold<double>(0, (a, v) => a + v) / now.length;
  var n = 0;
  for (var i = 0; i < ref.length; i++) {
    if (((now[i] - mn) - (ref[i] - mr)).abs() >= cellDelta) n++;
  }
  return n / ref.length;
}

/// A spot turns TAKEN when this share of its cells differs from its empty picture ...
const askodoxEyesBusyShare = 0.12;

/// ... for this long,
const askodoxEyesBusyAfter = Duration(seconds: 6);

/// and FREE again after this long below [askodoxEyesFreeShare].
const askodoxEyesFreeAfter = Duration(seconds: 20);
const askodoxEyesFreeShare = 0.06;

/// Taken spells shorter than this are not visits (someone walking past).
const askodoxEyesMinVisit = Duration(seconds: 8);

/// One visit to a spot: taken from [from] to [to]; [peak] = the most moving things seen in it at once (rough).
class AskodoxEyesVisit {
  const AskodoxEyesVisit(this.from, this.to, this.peak);
  final DateTime from, to;
  final int peak;
  int get seconds => to.difference(from).inSeconds;
}

/// What one look changed at a spot.
class AskodoxEyesSpotChange {
  const AskodoxEyesSpotChange({this.started = false, this.ended});
  final bool started;
  final AskodoxEyesVisit? ended;
  static const none = AskodoxEyesSpotChange();
}

/// Taken / free for one spot, from its EMPTY picture (not from the moving background: a person sitting still becomes
/// background in about 30 seconds). Times are in seconds, not looks, because DVR cameras are looked at less often.
class AskodoxEyesSpotWatch {
  AskodoxEyesSpotWatch(this.spot) : _ref = spot.ref == null ? null : [for (final v in spot.ref!) v.toDouble()];

  final AskodoxEyesSpot spot;
  List<double>? _ref;
  bool busy = false;
  DateTime? _over, _under, _from, _freeSince, _busySince;
  int _peak = 0;

  /// The last look's share of changed cells (for the run card).
  double share = 0;

  bool get ready => _ref != null;

  /// When the spot last turned free (null = never seen free yet).
  DateTime? get freeSince => busy ? null : _freeSince;

  /// When the spot turned taken (null while free).
  DateTime? get busySince => busy ? _busySince : null;

  /// The most moving things seen in the spot during this visit (0 while free).
  int get peakNow => busy ? _peak : 0;

  /// Phase 3 G: the on-phone AI counted [people] in the spot: the visit's peak is the larger of that and the rough
  /// count from moving things.
  void seen(int people) {
    if (busy && people > _peak) _peak = people;
  }

  /// The spot's empty picture now (it follows the day light slowly), to save.
  List<int>? get reference => _ref == null ? null : [for (final v in _ref!) v.round().clamp(0, 255)];

  /// The owner said the spot is empty now: this look becomes its empty picture.
  void takeReference(List<int> grid, {int w = askodoxEyesGridW, int h = askodoxEyesGridH}) {
    final cells = askodoxEyesCellsIn(spot.box, grid, w, h);
    if (cells.isEmpty) return;
    _ref = [for (final v in cells) v.toDouble()];
    busy = false;
    _over = _under = _from = null;
  }

  /// One look at the whole camera grid. [blobs] = that camera's moving things (for the rough "how many").
  AskodoxEyesSpotChange feed(List<int> grid, List<AskodoxEyesBlob> blobs, DateTime now,
      {int w = askodoxEyesGridW, int h = askodoxEyesGridH}) {
    final ref = _ref;
    if (ref == null) return AskodoxEyesSpotChange.none;
    final cells = askodoxEyesCellsIn(spot.box, grid, w, h);
    if (cells.length != ref.length) return AskodoxEyesSpotChange.none;
    share = askodoxEyesSpotDiff(ref, cells);
    if (!busy) {
      _freeSince ??= now;
      if (share >= askodoxEyesBusyShare) {
        _over ??= now;
        if (now.difference(_over!) >= askodoxEyesBusyAfter) {
          busy = true;
          _from = _over;
          _busySince = _over;
          _over = null;
          _under = null;
          _peak = askodoxEyesZoneCount(blobs, spot.box);
          return const AskodoxEyesSpotChange(started: true);
        }
      } else {
        _over = null;
        // still empty: the empty picture follows the day light (slowly, only while the spot is clearly free)
        if (share < askodoxEyesFreeShare) {
          for (var i = 0; i < ref.length; i++) {
            ref[i] += (cells[i] - ref[i]) * 0.02;
          }
        }
      }
      return AskodoxEyesSpotChange.none;
    }
    _peak = math.max(_peak, askodoxEyesZoneCount(blobs, spot.box));
    if (share < askodoxEyesFreeShare) {
      _under ??= now;
      if (now.difference(_under!) >= askodoxEyesFreeAfter) {
        busy = false;
        final visit = AskodoxEyesVisit(_from!, _under!, _peak);
        _freeSince = _under;
        _under = _from = null;
        _peak = 0;
        return visit.to.difference(visit.from) >= askodoxEyesMinVisit
            ? AskodoxEyesSpotChange(ended: visit)
            : AskodoxEyesSpotChange.none;
      }
    } else {
      _under = null;
    }
    return AskodoxEyesSpotChange.none;
  }
}

/// A spot's visits added up over the day: [count, avg seconds, longest seconds, busy seconds].
class AskodoxEyesSpotDay {
  int visits = 0, busyS = 0, maxS = 0, peak = 0;

  void add(AskodoxEyesVisit v) {
    visits++;
    busyS += v.seconds;
    maxS = math.max(maxS, v.seconds);
    peak = math.max(peak, v.peak);
  }

  List<int> get row => [visits, visits == 0 ? 0 : (busyS / visits).round(), maxS, busyS];
}

// ------------------------------------------------------------------------------------------------ sales scale

/// One sale on the counter scale: the last settled weight before the display went back to zero.
class AskodoxEyesSale {
  const AskodoxEyesSale(this.at, this.kg);
  final DateTime at;
  final double kg;
  int get grams => (kg * 1000).round();
}

/// The display is "zero" (nothing on the pan) below this in sale mode.
const askodoxEyesSaleZero = 0.02;

/// The counter scale in SALE mode. A sale = the LAST settled value (three reads in a row within half a step) before
/// the display goes back near 0: a top-up 1.0 -> 1.3 is one 1.3 kg sale, and a live bird then its dressed meat with
/// no zero between them is one sale of the last value. Values over [maxKg] (a misread) are skipped.
class AskodoxEyesSaleScale {
  AskodoxEyesSaleScale({this.decimals = 2, this.maxKg = 50});
  final int decimals;
  final double maxKg;
  final _recent = <double>[];
  double? _settled;
  DateTime? _settledAt;
  double? _last;

  /// The same value this many reads in a row: the runner stops reading the display until the spot moves again.
  int same = 0;

  double get _step => decimals <= 0 ? 1 : 1 / math.pow(10, decimals);

  /// Something is on the pan and settled (a sale will come when it goes back to zero).
  bool get holding => _settled != null;

  /// [value] null = the display could not be read this time.
  AskodoxEyesSale? feed(double? value, DateTime at) {
    if (value == null) return null;
    same = (_last != null && (value - _last!).abs() < 1e-9) ? same + 1 : 1;
    _last = value;
    if (value < askodoxEyesSaleZero) {
      _recent.clear();
      final kg = _settled, when = _settledAt;
      _settled = _settledAt = null;
      return kg == null ? null : AskodoxEyesSale(when!, kg);
    }
    if (value > maxKg) return null;
    _recent.add(value);
    if (_recent.length > 3) _recent.removeAt(0);
    if (_recent.length < 3) return null;
    final tol = math.max(_step * 0.5 + 1e-9, 0.02);
    if (_recent.any((v) => (v - _recent.last).abs() > tol)) return null;
    if (_settled == null || (_settled! - value).abs() > tol) {
      _settled = value;
      _settledAt = at;
    }
    return null;
  }

  /// The day is over (or the runner stops): a value still on the pan counts as its sale.
  AskodoxEyesSale? flush() {
    final kg = _settled, when = _settledAt;
    _settled = _settledAt = null;
    _recent.clear();
    return kg == null ? null : AskodoxEyesSale(when!, kg);
  }
}

/// One scale can be both the unloading scale and the sales scale: a weighing is part of an ARRIVAL when goods were
/// carried in the last 10 minutes AND it is at least 5 kg (or the arrival already has 3 weighings); else a SALE.
/// Phase 3 D: in a shop that is not a meat shop a customer's 5 kg rice bag is a sale, so there a weighing is stock
/// only when it is at least 5 kg AND the unload line was crossed at least 3 times in the last 2 minutes.
bool askodoxEyesIsArrival(double kg,
        {required bool unloadingRecently, int arrivalWeighings = 0, bool meat = true, int recentCrossings = 0}) =>
    unloadingRecently && (meat ? (kg >= 5 || arrivalWeighings >= 3) : (kg >= 5 && recentCrossings >= 3));

/// One sale as the camera phone keeps it until the server has taken it: [day, second of the day, grams, spot index].
typedef AskodoxEyesSaleRow = List<int>;

/// Sales in one sealed box at most (one box stays under 16,000 sealed characters).
const askodoxEyesSalesPerBox = 300;

/// Unsent sales kept on the camera phone at most (oldest dropped first).
const askodoxEyesPendingMax = 3000;

int askodoxEyesDayNumber(String day) => int.tryParse(day.replaceAll('-', '')) ?? 0;

String askodoxEyesDayText(int n) {
  final s = n.toString().padLeft(8, '0');
  return '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6, 8)}';
}

/// The next `sales` box to send from the pending list: the oldest day's first [askodoxEyesSalesPerBox] sales.
/// Returns the payload and how many pending rows it carries (to drop once the server took it), or null.
(Map<String, Object?>, int)? askodoxEyesNextSalesBox(List<AskodoxEyesSaleRow> pending, List<AskodoxEyesSpot> spots) {
  if (pending.isEmpty) return null;
  final day = pending.first[0];
  var n = 0;
  while (n < pending.length && n < askodoxEyesSalesPerBox && pending[n][0] == day) {
    n++;
  }
  final rows = pending.take(n).toList();
  final used = {for (final r in rows) r[3]};
  return (
    {
      't': 'sales',
      'day': askodoxEyesDayText(day),
      's': [
        for (final r in rows) [r[1], r[2], r[3]]
      ],
      'spots': [
        for (var i = 0; i < spots.length; i++)
          if (used.contains(i))
            {
              'ix': i,
              if (spots[i].productId.isNotEmpty) 'product_id': spots[i].productId,
              if (spots[i].productName.isNotEmpty) 'product_name': spots[i].productName,
            }
      ],
    },
    n
  );
}

// ------------------------------------------------------------------------------------------------ the working day

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The shop's working day around [ist] (India wall time): from the end of last night's guard window to the start of
/// tonight's, so a hotel closing at 01:30 keeps its after-midnight sales on the day they belong to. Null when the
/// times are not "HH:MM" or the shop has no night (24 hours).
({DateTime from, DateTime to, String day})? askodoxEyesBusinessDay(String nightFrom, String nightTo, DateTime ist) {
  var tonight = askodoxEyesNightWindow(nightFrom, nightTo, ist);
  if (tonight == null) return null;
  // in the morning the window around [ist] is the night that just ENDED: the day's own night is the next one
  if (!ist.isBefore(tonight.$2)) {
    tonight = askodoxEyesNightWindow(nightFrom, nightTo, tonight.$1.add(const Duration(hours: 25)));
    if (tonight == null) return null;
  }
  final last = askodoxEyesNightWindow(nightFrom, nightTo, tonight.$1.subtract(const Duration(hours: 25)));
  if (last == null) return null;
  return (from: last.$2, to: tonight.$1, day: _date(last.$2));
}

/// When the shop opened and closed today, from the first and the last minute any day camera saw movement inside
/// the working day. [open] is true once, the first time (for the "shop opened" box).
class AskodoxEyesDayWatch {
  String day = '';
  DateTime? opened, closed;
  bool _openSent = false;

  /// Movement was seen at [now] on working day [d]. Returns true when this is the day's first movement.
  bool moved(String d, DateTime now) {
    if (d != day) {
      day = d;
      opened = closed = null;
      _openSent = false;
    }
    opened ??= now;
    closed = now;
    if (_openSent) return false;
    _openSent = true;
    return true;
  }
}

// ------------------------------------------------------------------------------------------------ tables + nudge

/// Taken / free tables marked by the camera itself (owner's yes at setup; the server checks the rest: an open
/// order, a QR sitting, the table's last turn). A table taken for 60 s after being free for 2 minutes -> 'sat'; a
/// table the camera marked, free again for 3 minutes -> 'left'. One ask a visit.
class AskodoxEyesTableRule {
  static const freeBefore = Duration(minutes: 2), takenFor = Duration(seconds: 60), freeAfter = Duration(minutes: 3);

  /// The camera's own sitting is open on this table.
  bool sat = false;
  bool _asked = false;
  DateTime? _freeFrom;

  /// 'sat', 'left' or null for this look. After 'sat' the runner sets [sat] when the server took it.
  String? step(AskodoxEyesSpotWatch w, DateTime now) {
    if (!w.ready) return null;
    if (!w.busy) {
      _asked = false;
      _freeFrom = w.freeSince;
      if (sat && _freeFrom != null && now.difference(_freeFrom!) >= freeAfter) {
        sat = false;
        return 'left';
      }
      return null;
    }
    final since = w.busySince;
    if (_asked || sat || since == null || _freeFrom == null) return null;
    if (now.difference(since) < takenFor || since.difference(_freeFrom!) < freeBefore) return null;
    _asked = true;
    return 'sat';
  }
}

/// People waiting at the counter: a counter spot taken for 4 minutes with about 3 or more people, while the staff
/// spot is free. The runner sends at most one nudge an hour.
bool askodoxEyesCounterWait(
    Iterable<AskodoxEyesSpotWatch> counters, Iterable<AskodoxEyesSpotWatch> staff, DateTime now) {
  final staffReady = staff.where((w) => w.ready).toList();
  if (staffReady.isEmpty || staffReady.any((w) => w.busy)) return false;
  return counters.any((w) =>
      w.busy && w.busySince != null && now.difference(w.busySince!) >= const Duration(minutes: 4) && w.peakNow >= 3);
}
