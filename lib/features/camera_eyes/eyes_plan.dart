import 'dart:math' as math;

import 'eyes_counter.dart';
import 'eyes_logic.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';

// THE ONE PLAN CARD (owner 2026-12-22, docs/designs/kit-camera-tasks section 13, 6-15). Pure logic, no Flutter: what
// each camera of this shop may do (the server's plan_options), the AI's one look turned into rows, and the rows turned
// into cameras only after the owner's yes. A task whose line / box is missing is never on: no default marks.

/// How many cameras go to the server in one call.
const askodoxEyesPlanBatch = 8;

/// The shop plans, lowest first (shop_plans.py).
const askodoxEyesPlanKeys = ['silver', 'gold', 'platinum', 'diamond'];

/// One thing a fixed camera of this shop may be given.
class AskodoxEyesPlanOption {
  const AskodoxEyesPlanOption(
      {required this.key,
      required this.te,
      required this.en,
      required this.way,
      required this.place,
      this.runs = 'eyes',
      this.plan = '',
      this.mark = ''});
  final String key, te, en, way, place, runs, plan;

  /// What must be drawn before it can be on: '' | line | display | handover | boxes.
  final String mark;

  static AskodoxEyesPlanOption? from(Object? raw) {
    if (raw is! Map) return null;
    String s(String k) => '${raw[k] ?? ''}';
    if (s('key').isEmpty || s('way').isEmpty) return null;
    return AskodoxEyesPlanOption(
        key: s('key'), te: s('te'), en: s('en'), way: s('way'), place: s('place'), runs: s('runs'), plan: s('plan'), mark: s('mark'));
  }
}

List<AskodoxEyesPlanOption> askodoxEyesPlanOptions(Object? raw) => [
      if (raw is List)
        for (final o in raw)
          if (AskodoxEyesPlanOption.from(o) case final v?) v
    ];

/// The choices for camera [no]: an RTSP camera gives grey only, so no scale is read on it.
List<AskodoxEyesPlanOption> askodoxEyesPlanChoices(List<AskodoxEyesPlanOption> all, int no) =>
    askodoxEyesIsRtsp(no) ? [for (final o in all) if (o.way != 'scale') o] : all;

/// Is [task] above the plan this shop has? Only when the shop plans decide it (`on`); today they are off.
bool askodoxEyesPlanLocked(AskodoxEyesPlanOption? task, Object? shopPlan) {
  if (task == null || task.plan.isEmpty || shopPlan is! Map || shopPlan['on'] != true) return false;
  return askodoxEyesPlanKeys.indexOf('${shopPlan['has'] ?? ''}') < askodoxEyesPlanKeys.indexOf(task.plan);
}

/// One camera on the plan card.
class AskodoxEyesPlanRow {
  const AskodoxEyesPlanRow(
      {required this.no,
      this.task,
      this.on = false,
      this.private = false,
      this.asked = false,
      this.off = false,
      this.line,
      this.display,
      this.handover,
      this.pin,
      this.boxes = const []});
  final int no;
  final AskodoxEyesPlanOption? task;

  /// The AI was sure, or the owner chose it.
  final bool on;

  /// A trial room / bed / toilet was seen: this camera stays off, whatever else was said.
  final bool private;

  /// An answer came for this camera (or its picture could not be made safe to send): it is not looked at again.
  final bool asked;

  /// The owner said "no work for this camera".
  final bool off;
  final AskodoxEyesLine? line;
  final AskodoxEyesBox? display, handover, pin;
  final List<AskodoxEyesBox> boxes;

  bool get marked => switch (task?.mark ?? '') {
        'line' => line != null,
        'display' => display != null,
        'handover' => handover != null,
        'boxes' => boxes.isNotEmpty,
        _ => true,
      };

  /// Will this camera work after the yes?
  bool get ready => on && !private && task != null && marked;

  /// Still needs the owner ("?" on the card). Switched off by him, or a private room, is not a question.
  bool get unsure => !private && !ready && !off;

  AskodoxEyesPlanRow copyWith(
          {AskodoxEyesPlanOption? task,
          bool? on,
          AskodoxEyesLine? line,
          AskodoxEyesBox? display,
          AskodoxEyesBox? handover,
          List<AskodoxEyesBox>? boxes}) =>
      AskodoxEyesPlanRow(
          no: no,
          task: task ?? this.task,
          on: on ?? this.on,
          private: private,
          asked: asked,
          line: line ?? this.line,
          display: display ?? this.display,
          handover: handover ?? this.handover,
          pin: pin,
          boxes: boxes ?? this.boxes);

  /// The owner's own "no work here".
  AskodoxEyesPlanRow switchedOff() => AskodoxEyesPlanRow(no: no, private: private, asked: true, off: true);
}

/// One server row -> one card row. On only when the AI was sure, the mark is there and the shop's plan holds it.
AskodoxEyesPlanRow askodoxEyesPlanRow(int no, Object? raw, List<AskodoxEyesPlanOption> options, Object? shopPlan) {
  if (raw is! Map) return AskodoxEyesPlanRow(no: no, asked: true);
  if (raw['private'] == true) return AskodoxEyesPlanRow(no: no, asked: true, private: true);
  final task = askodoxEyesPlanChoices(options, no).where((o) => o.key == '${raw['task'] ?? ''}').firstOrNull;
  if (task == null) return AskodoxEyesPlanRow(no: no, asked: true);
  final row = AskodoxEyesPlanRow(
    no: no,
    task: task,
    asked: true,
    line: AskodoxEyesLine.from(raw['line'], raw['inside']),
    display: askodoxEyesIsRtsp(no) ? null : AskodoxEyesBox.from(raw['display']),
    handover: AskodoxEyesBox.from(raw['handover']),
    pin: AskodoxEyesBox.from(raw['pin']),
    boxes: [
      for (final b in raw['boxes'] is List ? raw['boxes'] as List : const [])
        if (AskodoxEyesBox.from(b) case final v?) v
    ],
  );
  return row.copyWith(on: raw['sure'] == true && row.marked && !askodoxEyesPlanLocked(task, shopPlan));
}

/// సరిచెయ్యి on one camera: the next choice (its marks are kept; a missing one is drawn by the owner).
AskodoxEyesPlanRow askodoxEyesPlanNext(AskodoxEyesPlanRow row, List<AskodoxEyesPlanOption> options, Object? shopPlan) {
  final open = [
    for (final o in askodoxEyesPlanChoices(options, row.no))
      if (!askodoxEyesPlanLocked(o, shopPlan)) o
  ];
  if (open.isEmpty) return row;
  final i = open.indexWhere((o) => o.key == row.task?.key);
  return askodoxEyesPlanPick(row, open[(i + 1) % open.length]);
}

/// The owner chose [task] for this camera himself.
AskodoxEyesPlanRow askodoxEyesPlanPick(AskodoxEyesPlanRow row, AskodoxEyesPlanOption task) => AskodoxEyesPlanRow(
    no: row.no,
    task: task,
    on: true,
    private: row.private,
    asked: true,
    line: row.line,
    display: row.display,
    handover: row.handover,
    pin: row.pin,
    boxes: row.boxes);

/// A question that is asked by itself after the plan's yes, off until answered (bill counter, a staff spot).
class AskodoxEyesPlanAsk {
  const AskodoxEyesPlanAsk(this.no, this.place, this.box, [this.mask]);
  final int no;
  final String place;
  final AskodoxEyesBox box;
  final AskodoxEyesBox? mask;
}

/// What is still asked one by one after the yes. [places] = the plan's places.
List<AskodoxEyesPlanAsk> askodoxEyesPlanAsks(List<AskodoxEyesPlanRow> rows, List<String> places) => [
      for (final r in rows)
        if (r.ready && r.task!.runs == 'eyes')
          if (r.task!.way == 'counter' && places.contains('counter_bill'))
            AskodoxEyesPlanAsk(r.no, 'counter_bill', r.handover!, r.pin)
          else if (r.task!.place == 'staff' && places.contains('staff') && r.boxes.isNotEmpty)
            AskodoxEyesPlanAsk(r.no, 'staff', r.boxes.first)
    ];

/// The camera a row becomes after the owner's yes. Not ready = that camera is off (nothing is counted on it). A table's
/// link and the scale's item are only offered here ([AskodoxEyesSpot.on] false) until the owner says yes to them.
AskodoxEyesCam askodoxEyesPlanCam(
  AskodoxEyesPlanRow row, {
  required List<String> places,
  required bool night,
  required math.Random random,
  List<Map<String, Object?>> tables = const [],
  List<Map<String, Object?>> products = const [],
  Set<String> usedTables = const {},
}) {
  final task = row.task;
  if (!row.ready || task == null) return AskodoxEyesCam(no: row.no, place: 'night', night: false, on: false);
  // racks / animals are watched on their own pages; here this camera can still guard at night
  if (task.runs != 'eyes') return AskodoxEyesCam(no: row.no, place: 'night', night: night, on: night);
  final base = AskodoxEyesCam(no: row.no, place: task.place, night: night);
  AskodoxEyesCam spots(List<AskodoxEyesSpot> list) => base.copyWith(spots: list);
  final ids = <String>[];
  String id() {
    final v = askodoxEyesSpotId(random, ids);
    ids.add(v);
    return v;
  }

  switch (task.way) {
    case 'line':
      return base.copyWith(line: row.line, display: task.place == 'unload' ? row.display : null);
    case 'scale':
      if (task.place == 'unload') return base.copyWith(line: row.line, display: row.display);
      return spots([
        AskodoxEyesSpot(
          id: id(),
          place: task.place,
          box: askodoxCounterGrow(row.display!, 1),
          digits: row.display,
          productId: '${products.firstOrNull?['id'] ?? ''}',
          productName: '${products.firstOrNull?['name'] ?? ''}',
          on: false,
        )
      ]);
    case 'counter':
      // "bill it?" is its own question afterwards; the waiting place in front of it is watched only when it was seen
      return places.contains('counter') && row.boxes.isNotEmpty
          ? base.copyWith(place: 'counter', zone: row.boxes.first)
          : base;
    case 'people' || 'spot':
      if (task.place == 'counter') return base.copyWith(zone: row.boxes.first);
      if (task.place == 'staff') return base;
      final free = [for (final t in tables) if (!usedTables.contains('${t['id']}')) t];
      final many = askodoxEyesManyPlaces.contains(task.place);
      return spots([
        for (final (i, b) in (many ? row.boxes : row.boxes.take(1)).indexed)
          AskodoxEyesSpot(
            id: id(),
            place: task.place,
            box: b,
            tableId: task.place == 'table' && i < free.length ? '${free[i]['id'] ?? ''}' : '',
            tableName: task.place == 'table' && i < free.length ? '${free[i]['name'] ?? ''}' : '',
            on: task.place != 'table',
          )
      ]);
    default:
      return base; // night guard, the kitchen after closing
  }
}

/// Every camera of the plan after the yes; two cameras are never offered the same table.
List<AskodoxEyesCam> askodoxEyesPlanCams(
  List<AskodoxEyesPlanRow> rows, {
  required List<String> places,
  required bool night,
  required math.Random random,
  List<Map<String, Object?>> tables = const [],
  List<Map<String, Object?>> products = const [],
  Set<String> usedTables = const {},
}) {
  final used = {...usedTables};
  final out = <AskodoxEyesCam>[];
  for (final r in rows) {
    final cam = askodoxEyesPlanCam(r,
        places: places, night: night, random: random, tables: tables, products: products, usedTables: used);
    used.addAll([for (final s in cam.spots) if (s.tableId.isNotEmpty) s.tableId]);
    out.add(r.ready ? cam.copyWith(task: r.task!.key) : cam);
  }
  return out;
}

/// Cameras whose spots still need one look while they are empty (and, for tables and the scale, the owner's yes).
List<int> askodoxEyesPlanEmptyNos(List<AskodoxEyesCam> cams) => [
      for (final c in cams)
        if (c.on && c.allSpots.any((s) => s.dwell && s.ref == null)) c.no
    ];

/// The job the owner said (one camera page, owner 2026-12-25) put on the plan: the camera the AI saw fit for it, else the
/// only camera there is. Many cameras and none fits = nothing is changed (he taps the picture). A missing line / box keeps
/// it "?" and off; nothing runs before the card's yes.
List<AskodoxEyesPlanRow> askodoxEyesPlanWant(
    List<AskodoxEyesPlanRow> rows, List<AskodoxEyesPlanOption> options, String want, Object? shopPlan) {
  final o = options.where((o) => o.key == want).firstOrNull;
  if (o == null || askodoxEyesPlanLocked(o, shopPlan)) return rows;
  bool can(AskodoxEyesPlanRow r) => !r.private && askodoxEyesPlanChoices([o], r.no).isNotEmpty;
  final fits = [for (final r in rows) if (can(r) && r.task?.key == want) r.no];
  final open = [for (final r in rows) if (can(r)) r.no];
  final nos = fits.isNotEmpty ? fits : (rows.length == 1 ? open : const <int>[]);
  return [for (final r in rows) nos.contains(r.no) ? askodoxEyesPlanPick(r, o) : r];
}
