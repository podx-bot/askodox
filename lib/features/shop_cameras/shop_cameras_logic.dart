import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import '../../core/i18n/app_words.dart';

// Shop CCTV + AI, phase 1 (owner 2026-12-01). The shop's spare phone on the shop Wi-Fi asks the DVR / NVR for ONE
// still picture per camera every few minutes and sends it to ASKODOX; only numbers come back and are kept
// (people in view, racks full / half / empty, counter staffed). The DVR address, user and password stay on THIS
// phone only -- they are never sent to ASKODOX.

/// Brands whose DVRs answer a still picture over HTTP (most CCTV in Indian shops).
const askodoxCamBrands = ['hikvision', 'cpplus', 'dahua', 'other'];

const askodoxCamRoles = ['door', 'rack', 'counter', 'gate', 'kitchen', 'store_room', 'other'];

String askodoxCamRoleName(String role, bool te) => switch (role) {
      'door' => askodoxWords(te, 'లోపలికి వచ్చే దారి', 'Door'),
      'rack' => askodoxWords(te, 'ర్యాక్స్ / సామాను', 'Racks'),
      'counter' => askodoxWords(te, 'కౌంటర్', 'Counter'),
      'gate' => askodoxWords(te, 'గేటు / బయటికి వెళ్ళే దారి', 'Gate / exit'),
      'kitchen' => askodoxWords(te, 'వంటగది', 'Kitchen'),
      'store_room' => askodoxWords(te, 'స్టోర్ రూమ్ / గోడౌన్', 'Store room'),
      _ => askodoxWords(te, 'ఇతర', 'Other'),
    };

/// Camera team slice 4: the server saw smoke / someone at night once and asked for a second look at that camera.
/// It goes before the motion / timer rule, once, when its time comes.
bool askodoxRelookDue(DateTime? due, DateTime now) => due != null && !now.isBefore(due);

String askodoxCamBrandName(String brand) => switch (brand) {
      'hikvision' => 'Hikvision',
      'cpplus' => 'CP Plus',
      'dahua' => 'Dahua',
      _ => 'Other',
    };

/// The DVR's own still-picture address for camera [cam]. [custom] (brand "other") holds `{n}` for the camera number.
String askodoxCamSnapshotUrl(String brand, String host, int cam, {String custom = ''}) {
  var h = host.trim();
  if (h.isEmpty) return '';
  if (!h.startsWith('http://') && !h.startsWith('https://')) h = 'http://$h';
  while (h.endsWith('/')) {
    h = h.substring(0, h.length - 1);
  }
  return switch (brand) {
    'hikvision' => '$h/ISAPI/Streaming/channels/${cam}01/picture',
    'cpplus' || 'dahua' => '$h/cgi-bin/snapshot.cgi?channel=$cam',
    _ => custom.trim().isEmpty ? '' : custom.trim().replaceAll('{n}', '$cam'),
  };
}

/// Fields of a `WWW-Authenticate: Digest ...` header (empty when it is not Digest).
Map<String, String> askodoxDigestChallenge(String header) {
  final h = header.trim();
  if (!h.toLowerCase().startsWith('digest ')) return const {};
  final out = <String, String>{};
  final re = RegExp(r'(\w+)=(?:"([^"]*)"|([^,\s]*))');
  for (final m in re.allMatches(h.substring(7))) {
    out[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3) ?? '';
  }
  return out;
}

String _md5(String s) => md5.convert(utf8.encode(s)).toString();

/// The `Authorization` value answering a Digest challenge (RFC 7616, MD5, qop auth) -- what DVRs ask for.
String askodoxDigestHeader({
  required Map<String, String> challenge,
  required String user,
  required String password,
  required String method,
  required String uri,
  String? cnonce,
  int nc = 1,
}) {
  final realm = challenge['realm'] ?? '';
  final nonce = challenge['nonce'] ?? '';
  final qop = (challenge['qop'] ?? '').split(',').map((q) => q.trim()).contains('auth') ? 'auth' : '';
  final cn = cnonce ?? List.generate(16, (_) => Random.secure().nextInt(16).toRadixString(16)).join();
  final ncs = nc.toRadixString(16).padLeft(8, '0');
  final ha1 = _md5('$user:$realm:$password');
  final ha2 = _md5('$method:$uri');
  final response = qop.isEmpty ? _md5('$ha1:$nonce:$ha2') : _md5('$ha1:$nonce:$ncs:$cn:$qop:$ha2');
  final parts = [
    'username="$user"',
    'realm="$realm"',
    'nonce="$nonce"',
    'uri="$uri"',
    'response="$response"',
    if (challenge['opaque'] != null) 'opaque="${challenge['opaque']}"',
    if (qop.isNotEmpty) ...['qop=$qop', 'nc=$ncs', 'cnonce="$cn"'],
    'algorithm=MD5',
  ];
  return 'Digest ${parts.join(', ')}';
}

/// One camera as the owner set it up. [areas] (owner 2026-12-20): where each rack is on this camera's picture,
/// `[x1, y1, x2, y2]` as 0..1 fractions -- ASKODOX then judges each rack from its own close-up.
class AskodoxShopCam {
  const AskodoxShopCam(
      {required this.no, this.name = '', this.role = 'other', this.racks = const [], this.areas = const {}});
  final int no;
  final String name, role;
  final List<String> racks;
  final Map<String, List<double>> areas;

  Map<String, Object?> toJson() => {'cam_no': no, 'name': name, 'role': role, 'racks': racks, 'areas': areas};

  AskodoxShopCam copyWith({List<String>? racks, Map<String, List<double>>? areas}) =>
      AskodoxShopCam(no: no, name: name, role: role, racks: racks ?? this.racks, areas: areas ?? this.areas);

  static AskodoxShopCam? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final no = int.tryParse('${raw['cam_no']}') ?? 0;
    if (no < 1) return null;
    final racks = [for (final r in (raw['racks'] is List ? raw['racks'] as List : const [])) '$r'];
    final areas = <String, List<double>>{};
    final rawAreas = raw['areas'];
    if (rawAreas is Map) {
      for (final name in racks) {
        final box = askodoxCamBox(rawAreas[name]);
        if (box != null) areas[name] = box;
      }
    }
    return AskodoxShopCam(
      no: no,
      name: '${raw['name'] ?? ''}',
      role: askodoxCamRoles.contains('${raw['role']}') ? '${raw['role']}' : 'other',
      racks: racks,
      areas: areas,
    );
  }
}

/// Smallest side of a rack area (a fraction of the picture), as the server keeps it.
const askodoxCamMinAreaSide = 0.04;

/// `[x1, y1, x2, y2]` as 0..1 fractions, sorted and clamped; null when not 4 numbers or thinner than the minimum.
List<double>? askodoxCamBox(Object? raw) {
  if (raw is! List || raw.length != 4) return null;
  final v = <double>[];
  for (final x in raw) {
    final d = x is num ? x.toDouble() : double.tryParse('$x');
    if (d == null || d.isNaN) return null;
    v.add(d.clamp(0.0, 1.0));
  }
  final x1 = min(v[0], v[2]), x2 = max(v[0], v[2]), y1 = min(v[1], v[3]), y2 = max(v[1], v[3]);
  if (x2 - x1 < askodoxCamMinAreaSide || y2 - y1 < askodoxCamMinAreaSide) return null;
  return [x1, y1, x2, y2];
}

/// What ASKODOX found at setup (`find-racks`) -> {name: box}, keeping the owner's rack order.
Map<String, List<double>> askodoxCamFoundAreas(Object? found) {
  final out = <String, List<double>>{};
  if (found is! List) return out;
  for (final item in found) {
    if (item is! Map) continue;
    final name = '${item['name'] ?? ''}'.trim();
    final box = askodoxCamBox(item['box']);
    if (name.isEmpty || box == null || out.keys.any((k) => k.toLowerCase() == name.toLowerCase())) continue;
    out[name] = box;
  }
  return out;
}

/// Rack names typed with commas -> clean list (max 8, no repeats, any case).
List<String> askodoxCamRackNames(String typed) {
  final out = <String>[];
  for (final part in typed.split(RegExp(r'[,\n،、]'))) {
    final n = part.trim();
    if (n.isEmpty || out.any((o) => o.toLowerCase() == n.toLowerCase())) continue;
    out.add(n.length > 30 ? n.substring(0, 30) : n);
    if (out.length == 8) break;
  }
  return out;
}

/// Hour 0-23 -> "4 PM" / "సాయంత్రం 4".
String askodoxCamHour(int hour, bool te) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  if (!te) return '$h12 ${hour < 12 ? 'AM' : 'PM'}';
  final part = hour < 12 ? 'ఉదయం' : (hour < 16 ? 'మధ్యాహ్నం' : (hour < 19 ? 'సాయంత్రం' : 'రాత్రి'));
  return '$part $h12';
}

/// The Today page lines, from GET .../cameras/today. Only what was really read; nothing guessed.
List<String> askodoxCamTodayLines(Map<String, Object?> today, bool te) {
  final out = <String>[];
  final busy = int.tryParse('${today['busy_hour'] ?? ''}');
  final peak = int.tryParse('${today['peak_people'] ?? ''}');
  if (busy != null) {
    out.add(te
        ? 'ఎక్కువ రద్దీ: ${askodoxCamHour(busy, te)} గంటకు${peak != null ? ' (ఒకేసారి $peak మంది)' : ''}'
        : askodoxFill('Busiest: {0}{1}', [askodoxCamHour(busy, te), peak != null ? askodoxFill(' ({0} people at once)', [peak]) : '']));
  }
  final bills = int.tryParse('${today['bills'] ?? ''}');
  if (bills != null) out.add(te ? 'బిల్లులు: $bills' : askodoxFill('Bills: {0}', [bills]));
  final empty = today['rack_empty_times'];
  if (empty is Map) {
    for (final e in empty.entries) {
      out.add(te ? '${e.key}: ${e.value} సార్లు ఖాళీగా కనిపించింది' : askodoxFill('{0}: looked empty {1} time(s)', [e.key, e.value]));
    }
  }
  final alone = int.tryParse('${today['counter_unstaffed_times'] ?? ''}');
  if (alone != null && alone > 0) {
    out.add(te ? 'కౌంటర్ దగ్గర ఎవరూ లేరు: $alone సార్లు' : askodoxFill('Nobody at the counter: {0} time(s)', [alone]));
  }
  return out;
}

// MOTION-TRIGGERED PICTURES (owner 2026-12-05, cost): the spare phone looks at each camera every 30 s on the shop
// Wi-Fi (free), compares a tiny grey copy with the last one, and sends a picture to ASKODOX (a paid AI read) only when
// the scene MOVED -- or, when nothing moves, one slow "still the same" picture so racks and an empty counter are
// still counted. Nothing about this leaves the phone except the picture that is sent anyway.

/// Size of the tiny grey copy used to compare two pictures (width x height).
const askodoxMotionW = 24, askodoxMotionH = 16;

/// How often the phone looks (seconds). Looking is free; sending is not.
const askodoxMotionLookSeconds = 30;

/// Smallest gap between two pictures sent because of movement (minutes) -- the server refuses faster ones too.
const askodoxMotionMinGapMin = 2;

/// 0..1: how much of the picture changed between two grey copies (same length). Different sizes = fully changed.
double askodoxMotionScore(List<int> before, List<int> now, {int cellDelta = 28}) {
  if (before.isEmpty || before.length != now.length) return 1;
  var changed = 0;
  for (var i = 0; i < now.length; i++) {
    if ((now[i] - before[i]).abs() >= cellDelta) changed++;
  }
  return changed / now.length;
}

/// A scene counts as moved when at least this share of the grey cells changed (a light flicker changes few cells).
const askodoxMotionThreshold = 0.06;

/// Whether to send a picture now. [minutesSinceSent] null = nothing sent yet (send one to start). [everyMin] = the
/// shop's own reading time; a quiet scene is sent only after twice that (slow "still the same" picture).
String? askodoxMotionSendReason({
  required double score,
  required int? minutesSinceSent,
  required int everyMin,
}) {
  if (minutesSinceSent == null) return 'timer';
  if (score >= askodoxMotionThreshold && minutesSinceSent >= askodoxMotionMinGapMin) return 'motion';
  if (minutesSinceSent >= everyMin * 2) return 'timer';
  return null;
}

/// A shop camera's picture just before it goes to the AI (owner 2026-12-22): faces are blurred on THIS phone by [blur]
/// first. Null = the blur failed, so nothing may be sent.
Future<List<int>?> askodoxCamSafePicture(List<int> picture, Future<List<int>?> Function(List<int>) blur) async {
  if (picture.isEmpty) return null;
  try {
    final safe = await blur(picture);
    return safe == null || safe.isEmpty ? null : safe;
  } catch (_) {
    return null;
  }
}
