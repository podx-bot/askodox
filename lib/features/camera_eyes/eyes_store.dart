import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'eyes_logic.dart';
import 'eyes_fill.dart';
import 'eyes_spots.dart';
import '../../core/i18n/app_words.dart';

// Camera eyes: what each phone keeps for itself. All three keys are account-scoped (cleared at sign-out, see
// `askodoxAccountScopedKeys`). The DVR address / user / password stay in the old `askodox.shopcam.v1` key.

/// {business: {key, kid}} -- the pairing key. Both the camera phone and the owner's phone keep it; never the server.
const askodoxEyesKeyPrefs = 'askodox.eyes.key.v1';

/// {business: camera-phone setup (secret, cameras, item, birds per trip, seq)}. Only on the camera phone.
const askodoxEyesPhonePrefs = 'askodox.eyes.phone.v1';

/// ONVIF IP cameras on the camera phone (service address, the sign-in typed once, picture addresses): this phone
/// only, never the server.
const askodoxEyesOnvifPrefs = 'askodox.eyes.onvif.v1';

/// RTSP recorders / cameras on the camera phone (brand, address, the sign-in typed once, channels): this phone only,
/// never the server.
const askodoxEyesRtspPrefs = 'askodox.eyes.rtsp.v1';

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

/// The camera number that means "this phone's own FRONT camera" (owner 2026-12-11: "front and back together").
/// 0 is its back camera; 17..20 were never DVR channels (those are 1..16).
const askodoxEyesFrontCam = 20;

/// This phone's own cameras (back 0, front 20): looked at on every tick, recorded on this phone.
bool askodoxEyesIsOwnPhone(int no) => no == 0 || no == askodoxEyesFrontCam;

/// ONVIF IP cameras / NVRs (phase 2): 1000 + 100 x source + channel, at most 8 sources of 64 channels each.
bool askodoxEyesIsOnvif(int no) => no > 1000 && no < 1800 && no % 100 >= 1 && no % 100 <= 64;

/// RTSP cameras / recorders (phase 3 H): 1800 + 64 x source + channel, at most 8 sources of 64 channels each.
const askodoxEyesRtspBase = 1800;
bool askodoxEyesIsRtsp(int no) => no > askodoxEyesRtspBase && no <= askodoxEyesRtspBase + 64 * 8;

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
  const AskodoxEyesHelperLink({required this.id, required this.host, required this.token, this.name = '', this.proves = false});
  final String id, host, token, name;

  /// This old phone can show that it holds the key without sending it (its app is of 2026-12-28 or later). From then on the
  /// key goes only to an address that showed it: the id alone is told to everybody on the Wi-Fi.
  final bool proves;

  AskodoxEyesHelperLink moved(String host) =>
      AskodoxEyesHelperLink(id: id, host: host, token: token, name: name, proves: proves);
  AskodoxEyesHelperLink proven() => AskodoxEyesHelperLink(id: id, host: host, token: token, name: name, proves: true);

  Map<String, Object?> toJson() => {'id': id, 'host': host, 'token': token, 'name': name, if (proves) 'proves': true};

  static AskodoxEyesHelperLink? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}', host = '${raw['host'] ?? ''}', token = '${raw['token'] ?? ''}';
    if (id.isEmpty || host.isEmpty || token.isEmpty) return null;
    return AskodoxEyesHelperLink(id: id, host: host, token: token, name: '${raw['name'] ?? ''}', proves: raw['proves'] == true);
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
    this.ptz = '',
    this.recordHere = '',
    this.task = '',
  });

  final int no;

  /// Event clips (owner 2026-12-22): record this IP camera on this phone? '' = ASKODOX's guess (a single camera with
  /// no recorder behind it: yes; an NVR / DVR: no), 'yes' / 'no' = the owner's answer. Phone cameras always are.
  final String recordHere;

  /// The job the owner gave this camera on the plan card (a camera task key), '' = none known. It says which moments
  /// are the ones he asked for; what is counted comes from [place] and [spots], never from this.
  final String task;

  /// Phase 3 E: a camera that turns (ONVIF PTZ): the token of its saved "ASKODOX" place ('' = none, or the owner
  /// said no). The camera phone turns it back there when someone turns it away.
  final String ptz;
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
          ? (askodoxWords(te, 'ఫోన్ కెమెరా', 'Phone camera'))
          : no == askodoxEyesFrontCam
              ? (askodoxWords(te, 'ఫోన్ ముందు కెమెరా', 'Phone front camera'))
              : askodoxEyesIsHelper(no)
                  // the main phone is phone 1, the old phones are 2, 3, ...
                  ? (te
                      ? 'ఫోన్ కెమెరా ${no - askodoxEyesHelperFirst + 2}'
                      : askodoxFill('Phone camera {0}', [no - askodoxEyesHelperFirst + 2]))
                  : askodoxEyesIsOnvif(no)
                      // IP camera 3, or 2.3 when there is more than one ONVIF device
                      ? (te ? 'IP కెమెరా ${_onvifNo(no)}' : askodoxFill('IP camera {0}', [_onvifNo(no)]))
                      : askodoxEyesIsRtsp(no)
                          // RTSP 2 · ch 3 (the second RTSP device's channel 3)
                          ? 'RTSP ${(no - askodoxEyesRtspBase - 1) ~/ 64 + 1} · ch ${(no - askodoxEyesRtspBase - 1) % 64 + 1}'
                          : (te ? 'కెమెరా $no' : askodoxFill('Camera {0}', [no])));

  static String _onvifNo(int no) {
    final source = (no - 1000) ~/ 100, ch = no % 100;
    return source == 0 ? '$ch' : '${source + 1}.$ch';
  }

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
    String? ptz,
    String? recordHere,
    String? task,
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
        ptz: ptz ?? this.ptz,
        recordHere: recordHere ?? this.recordHere,
        // another place = another job: the old one is not his order any more
        task: task ?? (place == null || place == this.place ? this.task : ''),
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
        if (ptz.isNotEmpty) 'ptz': ptz,
        if (recordHere.isNotEmpty) 'record_here': recordHere,
        if (task.isNotEmpty) 'task': task,
      };

  static AskodoxEyesCam? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final no = int.tryParse('${raw['no']}');
    // 0 = this phone's own camera, 20 = its front camera, 1..16 DVR, 21.. old phones, 1001.. ONVIF IP cameras,
    // 1801.. RTSP cameras
    if (no == null || no < 0 || (no > askodoxEyesCamMax && !askodoxEyesIsOnvif(no) && !askodoxEyesIsRtsp(no))) {
      return null;
    }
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
      ptz: askodoxEyesIsOnvif(no) ? '${raw['ptz'] ?? ''}' : '',
      recordHere: switch ('${raw['record_here'] ?? ''}') { 'yes' => 'yes', 'no' => 'no', _ => '' },
      task: '${raw['task'] ?? ''}',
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
    this.last = '',
    this.purchase = '',
    this.purchaseOn = '',
    this.purchaseTries = 0,
  });

  final String id, at, item, answer;
  final double kg;
  final int trips, perTrip;
  final bool ai;
  final int? real;

  /// Phase 3 D: the arrival's last weighing or line crossing (wall time), and the purchase-bill question: ''
  /// (not asked), 'opened' (the purchase screen was opened on [purchaseOn], [purchaseTries] times), 'done' (a
  /// purchase was saved from it) or 'no' (not stock).
  final String last, purchase, purchaseOn;
  final int purchaseTries;

  AskodoxEyesBookArrival _copy({String? answer, int? real, String? purchase, String? purchaseOn, int? tries}) =>
      AskodoxEyesBookArrival(
        id: id,
        at: at,
        kg: kg,
        trips: trips,
        item: item,
        perTrip: perTrip,
        ai: ai,
        answer: answer ?? this.answer,
        real: real ?? this.real,
        last: last,
        purchase: purchase ?? this.purchase,
        purchaseOn: purchaseOn ?? this.purchaseOn,
        purchaseTries: tries ?? purchaseTries,
      );

  AskodoxEyesBookArrival answered(String a, {int? real}) => _copy(answer: a, real: real);

  AskodoxEyesBookArrival purchased(String p, {String day = ''}) => p == 'opened'
      ? _copy(purchase: p, purchaseOn: day, tries: purchaseTries + 1)
      : _copy(purchase: p);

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
        if (last.isNotEmpty) 'last': last,
        if (purchase.isNotEmpty) 'purchase': purchase,
        if (purchaseOn.isNotEmpty) 'purchase_on': purchaseOn,
        if (purchaseTries > 0) 'purchase_tries': purchaseTries,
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
      last: '${raw['last'] ?? ''}',
      purchase: '${raw['purchase'] ?? ''}',
      purchaseOn: '${raw['purchase_on'] ?? ''}',
      purchaseTries: int.tryParse('${raw['purchase_tries'] ?? ''}') ?? 0,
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
    this.purchaseOff = false,
    this.practice = 0,
    List<String>? offline,
    List<String>? blind,
    List<AskodoxEyesBookSale>? sales,
    Map<String, String>? salesAnswers,
    Map<String, String>? rowAnswers,
    Map<String, String>? rowItems,
    this.salesOff = false,
    this.scaleSince = '',
    Map<String, String>? opens,
    Map<String, String>? openAnswers,
    this.attendanceOff = false,
    Map<String, Map<String, Object?>>? reports,
    List<String>? reportSeen,
    this.reportsOff = false,
    List<String>? waits,
  })  : arrivals = arrivals ?? [],
        days = days ?? {},
        offline = offline ?? [],
        blind = blind ?? [],
        sales = sales ?? [],
        salesAnswers = salesAnswers ?? {},
        rowAnswers = rowAnswers ?? {},
        rowItems = rowItems ?? {},
        opens = opens ?? {},
        openAnswers = openAnswers ?? {},
        reports = reports ?? {},
        reportSeen = reportSeen ?? [],
        waits = waits ?? [];

  int cursor, lastSeq, practice;

  /// "camera name|since" for a phone camera that dropped off the shop Wi-Fi (newest last, 20 kept).
  final List<String> offline;

  /// "camera name|since|covered or turned|end" (end empty = still so; newest last, 20 kept).
  final List<String> blind;
  bool arrivalsOff;

  /// Phase 3 D: "purchase bill?" cards off for this shop (meat yield cards are separate: [arrivalsOff]).
  bool purchaseOff;
  final List<AskodoxEyesBookArrival> arrivals;

  /// {day: {cam name: {place, in, out}}} -- the latest day totals from the camera phone.
  final Map<String, Map<String, Object?>> days;

  /// Phase 2 F1: the sales-scale weighings (kept until their day is answered, at most 3000), the owner's answer per
  /// day ('ok' / 'notok' in the learning week, 'yes' / 'no' / 'stop' after it), each row's answer ('cash' / 'upi' /
  /// 'no') and the item picked for a row whose scale had none.
  final List<AskodoxEyesBookSale> sales;
  final Map<String, String> salesAnswers, rowAnswers, rowItems;
  bool salesOff;

  /// The first day a sales scale was seen (the learning week starts here).
  String scaleSince;

  /// F3: {day: wall time the shop opened}, the owner's answer per day, and "check-in cards off".
  final Map<String, String> opens, openAnswers;
  bool attendanceOff;

  /// F7: {day: the camera phone's day report}, kept 30 days; days already seen; report cards off.
  final Map<String, Map<String, Object?>> reports;
  final List<String> reportSeen;
  bool reportsOff;

  /// F8: wall times somebody waited at the counter with nobody at the staff spot (newest last, 20 kept).
  final List<String> waits;

  /// Learning-week days the owner said the camera was right.
  int get learnYes => salesAnswers.values.where((a) => a == 'ok').length;

  static void _keep30<T>(Map<String, T> m) {
    final keys = m.keys.toList()..sort();
    for (final d in keys.take(keys.length > 30 ? keys.length - 30 : 0)) {
      m.remove(d);
    }
  }

  /// Sales rows of [day] are no longer needed once the day is answered and every shown row too (or 8 days passed).
  void tidySales(String today) {
    final t = DateTime.tryParse(today);
    sales.removeWhere((s) {
      final d = DateTime.tryParse(s.day);
      if (t != null && d != null && t.difference(d).inDays > 8) return true;
      return false;
    });
    if (sales.length > 3000) sales.removeRange(0, sales.length - 3000);
    final live = {for (final s in sales) s.key};
    rowAnswers.removeWhere((k, _) => !live.contains(k));
    rowItems.removeWhere((k, _) => !live.contains(k));
    _keep30(salesAnswers);
    _keep30(openAnswers);
  }

  /// The learning factor from the owner's "no, it was N" answers (real vs camera).
  double get factor => askodoxEyesFactor([
        for (final a in arrivals)
          if (a.real != null && a.trips > 0) (a.real!, a.trips * a.perTrip)
      ]);

  /// Adds one opened box. Returns what it was ('arrival', 'counts', 'practice', 'offline', 'sales', 'open', 'day',
  /// 'wait' or '').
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
          last: '${box['last'] ?? ''}',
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
        // '|stopped': the camera phone's own camera stopped giving pictures (not off the Wi-Fi)
        final line = '${box['cam'] ?? ''}|${box['at'] ?? ''}${box['why'] == 'stopped' ? '|stopped' : ''}';
        if (offline.contains(line)) return '';
        offline.add(line);
        if (offline.length > 20) offline.removeRange(0, offline.length - 20);
        return 'offline';
      case 'blind':
        final cam = '${box['cam'] ?? ''}'.replaceAll('|', ' '), at = '${box['at'] ?? ''}', why = '${box['why'] ?? ''}';
        if (why == 'back') {
          final i = blind.lastIndexWhere((l) => l.startsWith('$cam|') && l.endsWith('|'));
          if (i >= 0) blind[i] = '${blind[i]}$at';
          return '';
        }
        final line = '$cam|$at|$why|';
        if (blind.any((l) => l.startsWith(line))) return '';
        blind.add(line);
        if (blind.length > 20) blind.removeRange(0, blind.length - 20);
        return 'blind';
      case 'sales':
        final rows = askodoxEyesSalesFromBox(box);
        if (rows.isEmpty) return '';
        final have = {for (final s in sales) s.key};
        var added = 0;
        for (final r in rows) {
          if (have.add(r.key)) {
            sales.add(r);
            added++;
          }
        }
        if (scaleSince.isEmpty || rows.first.day.compareTo(scaleSince) < 0) scaleSince = rows.first.day;
        if (sales.length > 3000) sales.removeRange(0, sales.length - 3000);
        return added > 0 ? 'sales' : '';
      case 'open':
        final day = '${box['day'] ?? ''}';
        final at = '${box['at'] ?? ''}';
        if (day.length != 10 || at.length < 16 || opens.containsKey(day)) return '';
        opens[day] = at;
        _keep30(opens);
        return 'open';
      case 'day':
        final day = '${box['day'] ?? ''}';
        if (day.length != 10 || DateTime.tryParse(day) == null) return '';
        reports[day] = Map<String, Object?>.from(box);
        _keep30(reports);
        return 'day';
      case 'wait':
        final at = '${box['at'] ?? ''}';
        if (at.length < 16 || waits.contains(at)) return '';
        waits.add(at);
        if (waits.length > 20) waits.removeRange(0, waits.length - 20);
        return 'wait';
    }
    return '';
  }

  /// Arrivals still waiting for the owner's yes / no / stop (newest first).
  List<AskodoxEyesBookArrival> get waiting =>
      arrivalsOff ? const [] : [for (final a in arrivals.reversed) if (a.answer.isEmpty) a];

  /// Phase 3 D: arrivals whose purchase bill can be asked about on [today] (India day 'YYYY-MM-DD'): from today or
  /// yesterday, not answered, or opened on an earlier day without a purchase saved (asked again once).
  List<AskodoxEyesBookArrival> purchaseWaiting(String today) {
    if (purchaseOff || today.length < 10) return const [];
    final from = DateTime.parse(today).subtract(const Duration(days: 1));
    final fromDay = from.toIso8601String().substring(0, 10);
    return [
      for (final a in arrivals.reversed)
        if (a.at.length >= 10 &&
            a.at.substring(0, 10).compareTo(fromDay) >= 0 &&
            (a.purchase.isEmpty ||
                (a.purchase == 'opened' && a.purchaseTries < 2 && a.purchaseOn.compareTo(today) < 0)))
          a
    ];
  }

  void purchase(String id, String p, {String day = ''}) {
    final i = arrivals.indexWhere((x) => x.id == id);
    if (i < 0) return;
    if (p == 'stop') {
      purchaseOff = true;
      return;
    }
    arrivals[i] = arrivals[i].purchased(p, day: day);
  }

  AskodoxEyesBookArrival? arrival(String id) {
    for (final a in arrivals) {
      if (a.id == id) return a;
    }
    return null;
  }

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
        if (purchaseOff) 'purchase_off': true,
        'practice': practice,
        'offline': offline,
        if (blind.isNotEmpty) 'blind': blind,
        'sales': [for (final x in sales) x.toJson()],
        'sales_answers': salesAnswers,
        'row_answers': rowAnswers,
        'row_items': rowItems,
        'sales_off': salesOff,
        'scale_since': scaleSince,
        'opens': opens,
        'open_answers': openAnswers,
        'attendance_off': attendanceOff,
        'reports': reports,
        'report_seen': reportSeen,
        'reports_off': reportsOff,
        'waits': waits,
      };

  static Map<String, String> _strings(Object? raw) => {
        if (raw is Map)
          for (final e in raw.entries) '${e.key}': '${e.value}'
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
        purchaseOff: raw['purchase_off'] == true,
        practice: int.tryParse('${raw['practice']}') ?? 0,
        offline: [for (final o in (raw['offline'] is List ? raw['offline'] as List : const [])) '$o'],
        blind: [for (final o in (raw['blind'] is List ? raw['blind'] as List : const [])) '$o'],
        sales: [
          for (final x in (raw['sales'] is List ? raw['sales'] as List : const []))
            if (AskodoxEyesBookSale.fromJson(x) case final s?) s
        ],
        salesAnswers: _strings(raw['sales_answers']),
        rowAnswers: _strings(raw['row_answers']),
        rowItems: _strings(raw['row_items']),
        salesOff: raw['sales_off'] == true,
        scaleSince: '${raw['scale_since'] ?? ''}',
        opens: _strings(raw['opens']),
        openAnswers: _strings(raw['open_answers']),
        attendanceOff: raw['attendance_off'] == true,
        reports: {
          if (raw['reports'] is Map)
            for (final e in (raw['reports'] as Map).entries)
              if (e.value is Map) '${e.key}': Map<String, Object?>.from(e.value as Map)
        },
        reportSeen: [for (final o in (raw['report_seen'] is List ? raw['report_seen'] as List : const [])) '$o'],
        reportsOff: raw['reports_off'] == true,
        waits: [for (final o in (raw['waits'] is List ? raw['waits'] as List : const [])) '$o'],
      );
}
