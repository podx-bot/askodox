import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:http/http.dart' as http;

import 'eyes_store.dart';
import '../../core/i18n/app_words.dart';

// Camera eyes, MANY PHONES (owner 2026-12-11): no budget for CCTV, so old phones become the cameras. Every old phone
// on the same Wi-Fi (or on the main phone's hotspot when the shop has no Wi-Fi) runs a tiny camera server; the MAIN
// phone finds them, pairs with a tap on BOTH phones, and looks at each one like a DVR channel (numbers 21 and up).
// Only the shop's own Wi-Fi carries the pictures: nothing goes to ASKODOX. Bluetooth is too slow for pictures, so
// it is not used.
// The old phone shrinks its own picture before sending (a 48 x 32 grey grid is 1.5 KB), so even a 2 GB phone and a
// cheap router keep up.

const askodoxEyesHelperPort = 47800;
const _app = 'askodox-eyes';
const _tokenHeader = 'x-askodox-eyes';

/// An old phone seen on the Wi-Fi.
class AskodoxEyesHelperFound {
  const AskodoxEyesHelperFound(
      {required this.id, required this.host, this.name = '', this.paired = false, this.charging, this.battery});
  final String id, host, name;
  final bool paired;
  final bool? charging;
  final int? battery;

  static AskodoxEyesHelperFound? fromHello(String host, Object? raw) {
    if (raw is! Map || raw['app'] != _app) return null;
    final id = '${raw['id'] ?? ''}';
    if (id.isEmpty) return null;
    return AskodoxEyesHelperFound(
      id: id,
      host: host,
      name: '${raw['name'] ?? ''}',
      paired: raw['paired'] == true,
      charging: raw['charging'] is bool ? raw['charging'] as bool : null,
      battery: int.tryParse('${raw['battery'] ?? ''}'),
    );
  }
}

/// A random id or token (URL-safe, no padding).
String askodoxEyesHelperSecret([int bytes = 24]) {
  final r = Random.secure();
  return base64Url.encode([for (var i = 0; i < bytes; i++) r.nextInt(256)]).replaceAll('=', '');
}

bool _same(String a, String b) {
  if (a.isEmpty || a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return d == 0;
}

/// What only a holder of [token] can answer to a question [n] made up a moment ago. The token itself is not in it.
String askodoxEyesHelperProof(String token, String id, String n) =>
    Hmac(sha256, utf8.encode(token)).convert(utf8.encode('$_app|$id|$n')).toString();

/// The OLD PHONE's side: a small server on the shop Wi-Fi that answers only the paired main phone.
class AskodoxEyesHelperServer {
  AskodoxEyesHelperServer({
    required this.id,
    required this.name,
    required this.grey,
    required this.picture,
    required this.status,
    required this.askPair,
    this.token = '',
    this.onPaired,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final String id, name;

  /// '' until paired. Kept on this phone (and the main phone) only.
  String token;
  final List<int>? Function(int w, int h) grey;
  final Future<List<int>?> Function(bool sub) picture;
  final Future<Map<String, Object?>> Function() status;

  /// Shows the yes / no card on THIS phone; true only when the person taps yes.
  final Future<bool> Function(String mainName) askPair;
  final void Function(String token, String mainName)? onPaired;
  final DateTime Function() _clock;

  /// When the main phone last looked (for the "connected" line).
  DateTime? lastSeen;
  HttpServer? _server;
  bool _asking = false;

  int? get port => _server?.port;
  bool get paired => token.isNotEmpty;

  /// Starts listening on every address of this phone (Wi-Fi and hotspot). Returns the port.
  Future<int> start({int port = askodoxEyesHelperPort, InternetAddress? address}) async {
    if (_server != null) return _server!.port;
    final s = await HttpServer.bind(address ?? InternetAddress.anyIPv4, port, shared: true);
    _server = s;
    s.listen((r) => unawaited(_handle(r).catchError((_) {})));
    return s.port;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }

  Future<void> _json(HttpRequest r, int code, Map<String, Object?> body) async {
    r.response
      ..statusCode = code
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await r.response.close();
  }

  Future<void> _bytes(HttpRequest r, List<int>? bytes, ContentType type) async {
    if (bytes == null) {
      r.response.statusCode = HttpStatus.serviceUnavailable;
    } else {
      r.response
        ..headers.contentType = type
        ..add(bytes);
    }
    await r.response.close();
  }

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    if (path == '/$_app/hello') {
      final n = r.uri.queryParameters['n'] ?? '';
      return _json(r, 200, {
        'app': _app, 'v': 1, 'id': id, 'name': name, 'paired': paired, ...await status(),
        if (paired && n.length >= 16 && n.length <= 100) 'proof': askodoxEyesHelperProof(token, id, n),
      });
    }
    if (path == '/$_app/pair' && r.method == 'POST') {
      if (_asking) return _json(r, HttpStatus.conflict, {'error': 'busy'});
      String main = '';
      try {
        final body = jsonDecode(await utf8.decodeStream(r).timeout(const Duration(seconds: 5)));
        if (body is Map) main = '${body['main'] ?? ''}';
      } catch (_) {}
      main = main.length > 40 ? main.substring(0, 40) : main;
      _asking = true;
      bool yes;
      try {
        yes = await askPair(main).timeout(const Duration(seconds: 90), onTimeout: () => false);
      } finally {
        _asking = false;
      }
      if (!yes) return _json(r, HttpStatus.forbidden, {'error': 'no'});
      token = askodoxEyesHelperSecret();
      lastSeen = _clock();
      onPaired?.call(token, main);
      return _json(r, 200, {'id': id, 'token': token, 'name': name});
    }
    // everything else: only the paired main phone
    if (!_same(r.headers.value(_tokenHeader) ?? '', token)) {
      return _json(r, HttpStatus.unauthorized, {'error': 'not paired'});
    }
    lastSeen = _clock();
    switch (path) {
      case '/$_app/look':
        final w = (int.tryParse(r.uri.queryParameters['w'] ?? '') ?? 48).clamp(4, 160);
        final h = (int.tryParse(r.uri.queryParameters['h'] ?? '') ?? 32).clamp(4, 120);
        final g = grey(w, h);
        return _bytes(r, g == null ? null : Uint8List.fromList(g), ContentType.binary);
      case '/$_app/picture':
        return _bytes(r, await picture(r.uri.queryParameters['sub'] != '0'), ContentType('image', 'jpeg'));
      case '/$_app/status':
        return _json(r, 200, await status());
    }
    return _json(r, HttpStatus.notFound, {'error': 'no such path'});
  }
}

/// Every private IPv4 address of this phone: the Wi-Fi's, and the hotspot's when this phone shares its net.
Future<List<String>> askodoxEyesOwnAddresses() async {
  final out = <String>[];
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        final ip = a.address;
        if (ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
          out.add(ip);
        }
      }
    }
  } catch (_) {}
  return out;
}

/// The MAIN PHONE's side: finds old phones, pairs, and looks.
class AskodoxEyesHelperClient {
  AskodoxEyesHelperClient({http.Client? client}) : _c = client ?? http.Client();
  final http.Client _c;

  Uri _u(String host, String path, [Map<String, String>? q]) => Uri.parse('http://$host/$_app/$path').replace(
      queryParameters: q);

  Future<AskodoxEyesHelperFound?> hello(String host, {Duration timeout = const Duration(milliseconds: 400)}) async {
    try {
      final res = await _c.get(_u(host, 'hello')).timeout(timeout);
      if (res.statusCode != 200) return null;
      return AskodoxEyesHelperFound.fromHello(host, jsonDecode(res.body));
    } catch (_) {
      return null;
    }
  }

  /// Does the phone at [link]'s address hold the key of [link]? Asked with a question of this moment; the key is not sent.
  /// True = yes; false = somebody else, or an old phone whose app cannot answer yet; null = nobody answers.
  Future<bool?> holdsKey(AskodoxEyesHelperLink link, {Duration timeout = const Duration(milliseconds: 1500)}) async {
    try {
      final n = askodoxEyesHelperSecret(18);
      final res = await _c.get(_u(link.host, 'hello', {'n': n})).timeout(timeout);
      if (res.statusCode != 200) return false;
      final body = jsonDecode(res.body);
      return body is Map && _same('${body['proof'] ?? ''}', askodoxEyesHelperProof(link.token, link.id, n));
    } on FormatException {
      return false;
    } catch (_) {
      return null;
    }
  }

  /// Looks for old phones on each of this phone's networks (/24), [batch] addresses at a time.
  Future<List<AskodoxEyesHelperFound>> scan({List<String>? own, int port = askodoxEyesHelperPort, int batch = 32}) async {
    final mine = own ?? await askodoxEyesOwnAddresses();
    final hosts = <String>[];
    for (final ip in mine) {
      final prefix = ip.substring(0, ip.lastIndexOf('.'));
      for (var i = 1; i < 255; i++) {
        final h = '$prefix.$i';
        if (h != ip) hosts.add('$h:$port');
      }
    }
    final found = <String, AskodoxEyesHelperFound>{};
    for (var i = 0; i < hosts.length; i += batch) {
      final got = await Future.wait([for (final h in hosts.skip(i).take(batch)) hello(h)]);
      for (final f in got) {
        if (f != null) found.putIfAbsent(f.id, () => f);
      }
    }
    return found.values.toList();
  }

  /// Asks the old phone to pair; its owner taps yes ON THAT PHONE (up to 90 seconds). Null = no / not reached.
  Future<AskodoxEyesHelperLink?> pair(AskodoxEyesHelperFound f, String mainName) async {
    try {
      final res = await _c
          .post(_u(f.host, 'pair'), headers: {'content-type': 'application/json'}, body: jsonEncode({'main': mainName}))
          .timeout(const Duration(seconds: 100));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      if (body is! Map || '${body['token'] ?? ''}'.isEmpty) return null;
      final link = AskodoxEyesHelperLink(id: f.id, host: f.host, token: '${body['token']}', name: f.name);
      return await holdsKey(link) == true ? link.proven() : link;
    } catch (_) {
      return null;
    }
  }

  /// Addresses that showed that they hold the key; asked again after every miss.
  final _shown = <String>{};

  /// May the key of [link] be sent to its address? A phone that can show that it holds it must have done so first.
  Future<bool> _itself(AskodoxEyesHelperLink link) async {
    if (!link.proves || _shown.contains('${link.id}@${link.host}')) return true;
    if (await holdsKey(link) != true) return false;
    _shown.add('${link.id}@${link.host}');
    return true;
  }

  /// [got] itself; nothing came = whoever answers at that address next has to show the key again.
  T? _came<T>(AskodoxEyesHelperLink link, T? got) {
    if (got == null) _shown.remove('${link.id}@${link.host}');
    return got;
  }

  Future<List<int>?> look(AskodoxEyesHelperLink link, int w, int h) async => _came(link, await _look(link, w, h));

  Future<List<int>?> _look(AskodoxEyesHelperLink link, int w, int h) async {
    if (!await _itself(link)) return null;
    try {
      final res = await _c
          .get(_u(link.host, 'look', {'w': '$w', 'h': '$h'}), headers: {_tokenHeader: link.token})
          .timeout(const Duration(milliseconds: 1500));
      if (res.statusCode != 200 || res.bodyBytes.length != w * h) return null;
      return res.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  Future<List<int>?> picture(AskodoxEyesHelperLink link, {bool sub = true}) async => _came(link, await _picture(link, sub));

  Future<List<int>?> _picture(AskodoxEyesHelperLink link, bool sub) async {
    if (!await _itself(link)) return null;
    try {
      final res = await _c
          .get(_u(link.host, 'picture', {'sub': sub ? '1' : '0'}), headers: {_tokenHeader: link.token})
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200 && res.bodyBytes.isNotEmpty ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> status(AskodoxEyesHelperLink link) async {
    if (!await _itself(link)) return null;
    try {
      final res = await _c.get(_u(link.host, 'status'), headers: {_tokenHeader: link.token}).timeout(
          const Duration(seconds: 2));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      return body is Map ? Map<String, Object?>.from(body) : null;
    } catch (_) {
      return null;
    }
  }

  void close() => _c.close();
}

/// Lines for the main phone's run card when many old phones are on (owner 2026-12-11: no limit on phones, so say
/// when the space, the Wi-Fi or the main phone is stretched). [helpers] = old phones switched on, [batch] = how many
/// the main phone looks at on one tick, [squeezedAt] = when the recording last ran out of space before [days].
List<String> askodoxEyesLoadLines({
  required int helpers,
  required int batch,
  required bool wifiBusy,
  required DateTime? squeezedAt,
  required DateTime now,
  required int days,
  required bool te,
}) {
  final out = <String>[];
  if (squeezedAt != null && now.difference(squeezedAt) < const Duration(hours: 1)) {
    out.add(te
        ? 'ఫోన్‌లో స్థలం సరిపోవట్లేదు: $days రోజుల రికార్డింగ్ మొత్తం ఉండట్లేదు, పాత గంటలు ముందే పోతున్నాయి. '
            'రోజులు తగ్గించండి లేదా ఈ ఫోన్‌లో స్థలం ఖాళీ చేయండి.'
        : askodoxFill('Not enough space on this phone: {0} days of recording do not fit, so the oldest hours are deleted early. Choose fewer days or free some space on this phone.', [days]));
  }
  if (wifiBusy) {
    out.add(askodoxWords(te, 'Wi-Fi కి ఫోన్లు ఎక్కువయ్యాయి: కొన్ని ఫోన్ల బొమ్మ ఆలస్యంగా వస్తోంది. రౌటర్‌ని ఫోన్లకు దగ్గరగా పెట్టండి, '
            'లేదా కొన్ని ఫోన్లు తీసేయండి.', 'The Wi-Fi is busy with many phones: some pictures come late. Move the router closer to the phones, '
            'or take a few phones off.'));
  }
  if (helpers > batch) {
    final secs = ((helpers + batch - 1) ~/ batch * 0.6).toStringAsFixed(1);
    out.add(te
        ? '$helpers పాత ఫోన్లు: ఒకేసారి $batch చూస్తోంది, మిగతావి వంతులవారీగా (ఒక్కో ఫోన్‌ని $secs సెకన్లకు ఒకసారి). '
            'తలుపు దగ్గర లెక్క తప్పుతుంటే ఫోన్లు తగ్గించండి.'
        : askodoxFill('{0} old phones: {1} are watched at the same time, the rest take turns (each about every {2} s). If the door count misses people, use fewer phones.', [helpers, batch, secs]));
  }
  return out;
}
