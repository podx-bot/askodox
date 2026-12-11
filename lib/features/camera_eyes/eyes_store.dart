import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'eyes_logic.dart';
import 'eyes_spots.dart';

// Camera eyes: what each phone keeps for itself. All three keys are account-scoped (cleared at sign-out, see
// `askodoxAccountScopedKeys`). The DVR address / user / password stay in the old `askodox.shopcam.v1` key.

/// {business: {key, kid}} -- the pairing key. Both the camera phone and the owner's phone keep it; never the server.
const askodoxEyesKeyPrefs = 'askodox.eyes.key.v1';

/// {business: camera-phone setup (secret, cameras, item, birds per trip, seq)}. Only on the camera phone.
const askodoxEyesPhonePrefs = 'askodox.eyes.phone.v1';

/// {business: the owner's book (cursor, arrivals with their answers, day counts, learning answers)}.
const askodoxEyesBookPrefs = 'askodox.eyes.book.v1';

Future<Map<String, Object?>> askodoxEyesRead(String prefsKey, String businessId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonDecode(prefs.getString(prefsKey) ?? '{}');
    final mine = raw is Map ? raw[businessId] : null;
    return mine is Map ? Map<String, Object?>.from(mine) : <String, Object?>{};
  } catch (_) {
    return <String, Object?>{};
  }
}

/// Saves [value] for [businessId] under [prefsKey]; null removes it.
Future<void> askodoxEyesWrite(String prefsKey, String businessId, Map<String, Object?>? value) async {
  final prefs = await SharedPreferences.getInstance();
  Map<String, Object?> all;
  try {
    final raw = jsonDecode(prefs.getString(prefsKey) ?? '{}');
    all = raw is Map ? Map<String, Object?>.from(raw) : <String, Object?>{};
  } catch (_) {
    all = <String, Object?>{};
  }
  if (value == null) {
    all.remove(businessId);
  } else {
    all[businessId] = value;
  }
  await prefs.setString(prefsKey, jsonEncode(all));
}

/// Old phones on the same Wi-Fi (or this phone's hotspot) used as extra cameras get numbers from 21 up (owner
/// 2026-12-11: "no budget for cameras -- attach the old phones"; no limit on how many, "as many as the Wi-Fi
/// carries"). 0 = this phone's own camera, 1..16 = DVR channels.
const askodoxEyesHelperFirst = 21;

/// The highest camera number kept in a saved setup (a /24 Wi-Fi has at most 254 phones on it).
const askodoxEyesCamMax = askodoxEyesHelperFirst + 254;

bool askodoxEyesIsHelper(int no) => no >= askodoxEyesHelperFirst && no <= askodoxEyesCamMax;

/// The first free old-phone camera number.
int askodoxEyesFreeHelperNo(Iterable<int> taken) {
  var n = askodoxEyesHelperFirst;
  while (taken.contains(n)) {
    n++;
  }
  return n;
}

/// How the main phone reaches one old phone: its id (kept when the Wi-Fi gives it a new address), the address
/// it was last seen at, the pairing token (only these two phones know it) and the phone's model name.
class AskodoxEyesHelperLink {
  const AskodoxEyesHelperLink({required this.id, required this.host, required this.token, this.name = ''});
  final String id, host, token, name;

  AskodoxEyesHelperLink moved(String host) => AskodoxEyesHelperLink(id: id, host: host, token: token, name: name);

  Map<String, Object?> toJson() => {'id': id, 'host': host, 'token': token, 'name': name};

  static AskodoxEyesHelperLink? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}', host = '${raw['host'] ?? ''}', token = '${raw['token'] ?? ''}';
    if (id.isEmpty || host.isEmpty || token.isEmpty) return null;
    return AskodoxEyesHelperLink(id: id, host: host, token: token, name: '${raw['name'] ?? ''}');
  }
}

/// One camera's job on the camera phone.
class AskodoxEyesCam {
  const AskodoxEyesCam({
    required this.no,
    this.name = '',
    this.place = 'door',
    this.line,
    this.zone,
    this.display,
    this.decimals = 2,
    this.night = true,
    this.on = true,
    this.spots = const [],
  });

  final int no;
  final String name, place;
  final AskodoxEyesLine? line;
  final AskodoxEyesBox? zone, display;
  final int decimals;
  final bool night, on;

  /// Phase 2 spots set at setup (a table, a chair, the sales scale ...), at most [askodoxEyesSpotMax].
  final List<AskodoxEyesSpot> spots;

  /// Every spot this camera watches: its own spots plus the phase 1 zone / display as spots 'z' / 'd' (unless a
  /// spot with that id was saved over them).
  List<AskodoxEyesSpot> get allSpots {
    final ids = {for (final s in spots) s.id};
    return [
      ...spots,
      for (final s in askodoxEyesLegacySpots(place: place, zone: zone, display: display, decimals: decimals))
        if (!ids.contains(s.id)) s,
    ];
  }

  String label(bool te) => name.isNotEmpty
      ? name
      : (no == 0
          ? (te ? 'ఫోన్ కెమెరా' : 'Phone camera')
          : askodoxEyesIsHelper(no)
              // the main phone is phone 1, the old phones are 2, 3, ...
              ? (te ? 'ఫోన్ కెమెరా ${no - askodoxEyesHelperFirst + 2}' : 'Phone camera ${no - askodoxEyesHelperFirst + 2}')
              : (te ? 'కెమెరా $no' : 'Camera $no'));

  /// This camera with [spot] saved (an older one with the same id is replaced; a phase 1 'z' / 'd' becomes a saved
  /// spot this way).
  AskodoxEyesCam withSpot(AskodoxEyesSpot spot) {
    final i = spots.indexWhere((s) => s.id == spot.id);
    if (i < 0 && spots.length >= askodoxEyesSpotMax) return this;
    return copyWith(spots: [
      if (i < 0) ...[...spots, spot] else
        for (final (j, s) in spots.indexed) j == i ? spot : s
    ]);
  }

  /// This camera without spot [id] (the phase 1 zone / display too, when that is the spot).
  AskodoxEyesCam withoutSpot(String id) => copyWith(
        spots: [
          for (final s in spots)
            if (s.id != id) s
        ],
        clearZone: id == 'z',
        clearDisplay: id == 'd',
      );

  AskodoxEyesCam copyWith({
    String? name,
    String? place,
    AskodoxEyesLine? line,
    bool clearLine = false,
    AskodoxEyesBox? zone,
    bool clearZone = false,
    AskodoxEyesBox? display,
    bool clearDisplay = false,
    int? decimals,
    bool? night,
    bool? on,
    List<AskodoxEyesSpot>? spots,
  }) =>
      AskodoxEyesCam(
        no: no,
        name: name ?? this.name,
        place: place ?? this.place,
        line: clearLine ? null : (line ?? this.line),
        zone: clearZone ? null : (zone ?? this.zone),
        display: clearDisplay ? null : (display ?? this.display),
        decimals: decimals ?? this.decimals,
        night: night ?? this.night,
        on: on ?? this.on,
        spots: spots ?? this.spots,
      );

  Map<String, Object?> toJson() => {
        'no': no,
        'name': name,
        'place': place,
        if (line != null) ...line!.toJson(),
        if (zone != null) 'zone': zone!.toJson(),
        if (display != null) 'display': display!.toJson(),
        'decimals': decimals,
        'night': night,
        'on': on,
        if (spots.isNotEmpty) 'spots': [for (final s in spots) s.toJson()],
      };

  static AskodoxEyesCam? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final no = int.tryParse('${raw['no']}');
    if (no == null || no < 0 || no > askodoxEyesCamMax) return null; // 0 = this phone's own camera
    return AskodoxEyesCam(
      no: no,
      name: '${raw['name'] ?? ''}',
      place: '${raw['place'] ?? 'door'}',
      line: AskodoxEyesLine.from(raw['line'], raw['inside']),
      zone: AskodoxEyesBox.from(raw['zone']),
      display: AskodoxEyesBox.from(raw['display']),
      decimals: (int.tryParse('${raw['decimals']}') ?? 2).clamp(0, 3),
      night: raw['night'] != false,
      on: raw['on'] != false,
      spots: [
        for (final s in (raw['spots'] is List ? raw['spots'] as List : const []))
          if (AskodoxEyesSpot.fromJson(s) case final spot?) spot
      ].take(askodoxEyesSpotMax).toList(),
    );
  }
}

/// The camera phone's setup for one shop.
class AskodoxEyesPhone {
  const AskodoxEyesPhone({
    this.secret = '',
    this.cams = const [],
    this.item = 'chicken',
    this.perTrip = 10,
    this.seq = 0,
    this.practiceDone = '',
    this.liveCams = 2,
    this.helpers = const {},
    this.recordDays = 2,
    this.pendingSales = const [],
    this.tablesOn = false,
    this.nudgeOn = false,
    this.scaleMaxKg = 50,
  });

  final String secret, item, practiceDone;
  final List<AskodoxEyesCam> cams;
  final int perTrip, seq, liveCams;

  /// Old phones paired as cameras: {camera number 21 and up: link}.
  final Map<int, AskodoxEyesHelperLink> helpers;

  /// Recording on THIS phone of the phone cameras (own + old phones): days kept, 0 = off. Oldest is overwritten.
  final int recordDays;

  /// Counter-scale sales not yet taken by the server: [day as yyyymmdd, second of the day, grams, spot index].
  final List<AskodoxEyesSaleRow> pendingSales;

  /// The owner's yes at setup: the camera may mark a table taken / free itself (only its own sittings).
  final bool tablesOn;

  /// The owner's yes at setup: one nudge when people wait at the counter and nobody is at the staff spot.
  final bool nudgeOn;

  /// The sales scale's top value for this shop (50 kg; wholesale 500), from the plan.
  final double scaleMaxKg;

  /// Every spot of every camera that is on, in a fixed order (a spot's index in sales boxes).
  List<AskodoxEyesSpot> get saleSpots => [
        for (final c in cams)
          for (final s in c.allSpots)
            if (s.sales) s
      ];

  bool get registered => secret.isNotEmpty;

  AskodoxEyesPhone copyWith({
    String? secret,
    List<AskodoxEyesCam>? cams,
    String? item,
    int? perTrip,
    int? seq,
    String? practiceDone,
    int? liveCams,
    Map<int, AskodoxEyesHelperLink>? helpers,
    int? recordDays,
    List<AskodoxEyesSaleRow>? pendingSales,
    bool? tablesOn,
    bool? nudgeOn,
    double? scaleMaxKg,
  }) =>
      AskodoxEyesPhone(
        secret: secret ?? this.secret,
        cams: cams ?? this.cams,
        item: item ?? this.item,
        perTrip: perTrip ?? this.perTrip,
        seq: seq ?? this.seq,
        practiceDone: practiceDone ?? this.practiceDone,
        liveCams: liveCams ?? this.liveCams,
        helpers: helpers ?? this.helpers,
        recordDays: recordDays ?? this.recordDays,
        pendingSales: pendingSales ?? this.pendingSales,
        tablesOn: tablesOn ?? this.tablesOn,
        nudgeOn: nudgeOn ?? this.nudgeOn,
        scaleMaxKg: scaleMaxKg ?? this.scaleMaxKg,
      );

  Map<String, Object?> toJson() => {
        'secret': secret,
        'cams': [for (final c in cams) c.toJson()],
        'item': item,
        'per_trip': perTrip,
        'seq': seq,
        'practice_done': practiceDone,
        'live_cams': liveCams,
        'helpers': {for (final e in helpers.entries) '${e.key}': e.value.toJson()},
        'record_days': recordDays,
        if (pendingSales.isNotEmpty) 'pending_sales': pendingSales,
        'tables_on': tablesOn,
        'nudge_on': nudgeOn,
        'scale_max_kg': scaleMaxKg,
      };

  static AskodoxEyesPhone fromJson(Map<String, Object?> raw) => AskodoxEyesPhone(
        secret: '${raw['secret'] ?? ''}',
        cams: [
          for (final c in (raw['cams'] is List ? raw['cams'] as List : const []))
            if (AskodoxEyesCam.fromJson(c) case final cam?) cam
        ],
        item: '${raw['item'] ?? 'chicken'}',
        perTrip: (int.tryParse('${raw['per_trip']}') ?? 10).clamp(1, 200),
        seq: int.tryParse('${raw['seq']}') ?? 0,
        practiceDone: '${raw['practice_done'] ?? ''}',
        liveCams: (int.tryParse('${raw['live_cams']}') ?? 2).clamp(1, 4),
        helpers: {
          if (raw['helpers'] is Map)
            for (final e in (raw['helpers'] as Map).entries)
              if ((int.tryParse('${e.key}'), AskodoxEyesHelperLink.fromJson(e.value)) case (final no?, final link?)
                  when askodoxEyesIsHelper(no))
                no: link
        },
        recordDays: (int.tryParse('${raw['record_days']}') ?? 2).clamp(0, 7),
        pendingSales: [
          for (final r in (raw['pending_sales'] is List ? raw['pending_sales'] as List : const []))
            if (r is List && r.length == 4 && r.every((v) => v is int)) [for (final v in r) v as int]
        ].reversed.take(askodoxEyesPendingMax).toList().reversed.toList(),
        tablesOn: raw['tables_on'] == true,
        nudgeOn: raw['nudge_on'] == true,
        scaleMaxKg: (double.tryParse('${raw['scale_max_kg']}') ?? 50).clamp(1, 1000).toDouble(),
      );
}

// ------------------------------------------------------------------------------------------------ owner's book

/// One arrival as the owner's phone keeps it. [answer]: '' (not yet), 'yes', 'no', 'stop'.
class AskodoxEyesBookArrival {
  const AskodoxEyesBookArrival({
    required this.id,
    required this.at,
    required this.kg,
    required this.trips,
    required this.item,
    required this.perTrip,
    this.ai = false,
    this.answer = '',
    this.real,
  });

  final String id, at, item, answer;
  final double kg;
  final int trips, perTrip;
  final bool ai;
  final int? real;

  AskodoxEyesBookArrival answered(String a, {int? real}) => AskodoxEyesBookArrival(
      id: id, at: at, kg: kg, trips: trips, item: item, perTrip: perTrip, ai: ai, answer: a, real: real ?? this.real);

  Map<String, Object?> toJson() => {
        'id': id,
        'at': at,
        'kg': kg,
        'trips': trips,
        'item': item,
        'per_trip': perTrip,
        if (ai) 'ai': true,
        'answer': answer,
        if (real != null) 'real': real,
      };

  static AskodoxEyesBookArrival? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kg = double.tryParse('${raw['kg']}');
    if (kg == null) return null;
    return AskodoxEyesBookArrival(
      id: '${raw['id'] ?? ''}',
      at: '${raw['at'] ?? ''}',
      kg: kg,
      trips: int.tryParse('${raw['trips']}') ?? 0,
      item: '${raw['item'] ?? 'chicken'}',
      perTrip: int.tryParse('${raw['per_trip']}') ?? 10,
      ai: raw['ai'] == true,
      answer: '${raw['answer'] ?? ''}',
      real: int.tryParse('${raw['real'] ?? ''}'),
    );
  }
}

/// The owner's book: what came from the camera phone, and the owner's answers. Kept 30 days / 200 arrivals.
class AskodoxEyesBook {
  AskodoxEyesBook({
    this.cursor = 0,
    this.lastSeq = 0,
    List<AskodoxEyesBookArrival>? arrivals,
    Map<String, Map<String, Object?>>? days,
    this.arrivalsOff = false,
    this.practice = 0,
    List<String>? offline,
  })  : arrivals = arrivals ?? [],
        days = days ?? {},
        offline = offline ?? [];

  int cursor, lastSeq, practice;

  /// "camera name|since" for a phone camera that dropped off the shop Wi-Fi (newest last, 20 kept).
  final List<String> offline;
  bool arrivalsOff;
  final List<AskodoxEyesBookArrival> arrivals;

  /// {day: {cam name: {place, in, out}}} -- the latest day totals from the camera phone.
  final Map<String, Map<String, Object?>> days;

  /// The learning factor from the owner's "no, it was N" answers (real vs camera).
  double get factor => askodoxEyesFactor([
        for (final a in arrivals)
          if (a.real != null && a.trips > 0) (a.real!, a.trips * a.perTrip)
      ]);

  /// Adds one opened box. Returns what it was ('arrival', 'counts', 'practice' or '').
  String add(Map<String, Object?> box, int seq) {
    if (seq > lastSeq) lastSeq = seq;
    switch (box['t']) {
      case 'arrival':
        final kg = double.tryParse('${box['kg']}');
        final at = '${box['at'] ?? ''}';
        if (kg == null || at.isEmpty) return '';
        if (arrivals.any((a) => a.id == at)) return ''; // the same arrival sent again
        arrivals.add(AskodoxEyesBookArrival(
          id: at,
          at: at,
          kg: kg,
          trips: int.tryParse('${box['trips']}') ?? 0,
          item: '${box['item'] ?? 'chicken'}',
          perTrip: int.tryParse('${box['per_trip']}') ?? 10,
          ai: box['ai'] == true,
        ));
        if (arrivals.length > 200) arrivals.removeRange(0, arrivals.length - 200);
        return 'arrival';
      case 'counts':
        final day = '${box['day'] ?? ''}';
        final cams = box['cams'];
        if (day.isEmpty || cams is! Map) return '';
        days[day] = Map<String, Object?>.from(cams);
        final keep = days.keys.toList()..sort();
        for (final d in keep.take(keep.length > 30 ? keep.length - 30 : 0)) {
          days.remove(d);
        }
        return 'counts';
      case 'practice':
        practice++;
        return 'practice';
      case 'offline':
        final line = '${box['cam'] ?? ''}|${box['at'] ?? ''}';
        if (offline.contains(line)) return '';
        offline.add(line);
        if (offline.length > 20) offline.removeRange(0, offline.length - 20);
        return 'offline';
    }
    return '';
  }

  /// Arrivals still waiting for the owner's yes / no / stop (newest first).
  List<AskodoxEyesBookArrival> get waiting =>
      arrivalsOff ? const [] : [for (final a in arrivals.reversed) if (a.answer.isEmpty) a];

  void answer(String id, String a, {int? real}) {
    final i = arrivals.indexWhere((x) => x.id == id);
    if (i < 0) return;
    arrivals[i] = arrivals[i].answered(a, real: real);
    if (a == 'stop') arrivalsOff = true;
  }

  /// Door crossings (in) on [day] summed over door cameras.
  int doorIn(String day) {
    var n = 0;
    for (final v in (days[day] ?? const {}).values) {
      if (v is Map && v['place'] == 'door') n += int.tryParse('${v['in']}') ?? 0;
    }
    return n;
  }

  Map<String, Object?> toJson() => {
        'cursor': cursor,
        'last_seq': lastSeq,
        'arrivals': [for (final a in arrivals) a.toJson()],
        'days': days,
        'arrivals_off': arrivalsOff,
        'practice': practice,
        'offline': offline,
      };

  static AskodoxEyesBook fromJson(Map<String, Object?> raw) => AskodoxEyesBook(
        cursor: int.tryParse('${raw['cursor']}') ?? 0,
        lastSeq: int.tryParse('${raw['last_seq']}') ?? 0,
        arrivals: [
          for (final a in (raw['arrivals'] is List ? raw['arrivals'] as List : const []))
            if (AskodoxEyesBookArrival.fromJson(a) case final x?) x
        ],
        days: {
          if (raw['days'] is Map)
            for (final e in (raw['days'] as Map).entries)
              if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map)
        },
        arrivalsOff: raw['arrivals_off'] == true,
        practice: int.tryParse('${raw['practice']}') ?? 0,
        offline: [for (final o in (raw['offline'] is List ? raw['offline'] as List : const [])) '$o'],
      );
}
