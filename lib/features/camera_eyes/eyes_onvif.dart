import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:http/http.dart' as http;

// Camera eyes phase 2, S1 (docs/designs/camera-eyes-2): IP cameras / NVRs that speak ONVIF, with NO new package.
// Finding: a WS-Discovery probe sent twice from a socket bound to the phone's own Wi-Fi address (answers come back
// to that address, so no multicast lock and no manifest change), plus a direct ONVIF ask on the usual ports.
// Signing in: the device's own clock first (no password needed for it), then a WS-UsernameToken digest made with that
// clock. The FIRST "not authorised" stops everything (some brands lock a phone after repeated wrong tries).
// XML is read by local names (any prefix: tt, trt, tds, wsdd, d, s, env ...).

/// Camera number of ONVIF source [source] (0-based), channel [channel] (1-based): 1000 + 100 x source + channel.
int askodoxOnvifCam(int source, int channel) => 1000 + 100 * source + channel;

/// (source index, channel) for an ONVIF camera number, or null.
(int, int)? askodoxOnvifSplit(int cam) {
  if (cam < 1001) return null;
  final source = (cam - 1000) ~/ 100, channel = (cam - 1000) % 100;
  if (channel == 0) return null;
  return (source, channel);
}

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// The text of every element with local name [name] (any prefix), in order.
List<String> askodoxOnvifTexts(String xml, String name) => [
      for (final m in RegExp('<(?:[A-Za-z0-9_-]+:)?$name(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_-]+:)?$name>')
          .allMatches(xml))
        m.group(1)!.trim()
    ];

String? askodoxOnvifText(String xml, String name) {
  final all = askodoxOnvifTexts(xml, name);
  return all.isEmpty ? null : all.first;
}

/// The opening tags of every element with local name [name], with their attributes (for `token="..."`).
List<(Map<String, String>, String)> askodoxOnvifBlocks(String xml, String name) {
  final out = <(Map<String, String>, String)>[];
  final re = RegExp('<(?:[A-Za-z0-9_-]+:)?$name(\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_-]+:)?$name>');
  for (final m in re.allMatches(xml)) {
    final attrs = <String, String>{};
    for (final a in RegExp(r'([A-Za-z_:][A-Za-z0-9_:.-]*)\s*=\s*"([^"]*)"').allMatches(m.group(1) ?? '')) {
      final k = a.group(1)!;
      attrs[k.contains(':') ? k.substring(k.indexOf(':') + 1) : k] = a.group(2)!;
    }
    out.add((attrs, m.group(2)!));
  }
  return out;
}

String _uuid(Random r) {
  String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
}

/// The WS-Discovery probe for network video devices.
String askodoxOnvifProbe(String messageId) => '<?xml version="1.0" encoding="UTF-8"?>'
    '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" '
    'xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
    'xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
    'xmlns:dn="http://www.onvif.org/ver10/network/wsdl">'
    '<e:Header><w:MessageID>uuid:$messageId</w:MessageID>'
    '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
    '<w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>'
    '<e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>';

/// One ONVIF device found on the shop Wi-Fi.
class AskodoxOnvifFound {
  const AskodoxOnvifFound({required this.service, this.name = '', this.hardware = ''});

  /// The device service address, e.g. http://192.168.1.64/onvif/device_service.
  final String service;
  final String name, hardware;

  String get host => Uri.tryParse(service)?.host ?? '';
}

/// Devices from a probe answer: only private addresses on http(s) (a device may list several addresses).
List<AskodoxOnvifFound> askodoxOnvifProbeMatches(String xml) {
  final out = <AskodoxOnvifFound>[];
  for (final (_, body) in askodoxOnvifBlocks(xml, 'ProbeMatch')) {
    final addrs = (askodoxOnvifText(body, 'XAddrs') ?? '').split(RegExp(r'\s+'));
    final scopes = (askodoxOnvifText(body, 'Scopes') ?? '').split(RegExp(r'\s+'));
    String scope(String key) {
      for (final s in scopes) {
        final i = s.indexOf('/$key/');
        if (i >= 0) return Uri.decodeComponent(s.substring(i + key.length + 2));
      }
      return '';
    }

    for (final a in addrs) {
      final u = Uri.tryParse(a);
      if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || !askodoxOnvifPrivate(u.host)) continue;
      out.add(AskodoxOnvifFound(service: a, name: scope('name'), hardware: scope('hardware')));
      break;
    }
  }
  return out;
}

/// Only addresses inside the shop's own network are ever asked (never the internet).
bool askodoxOnvifPrivate(String host) =>
    host.startsWith('192.168.') || host.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host);

/// Sends the probe twice from [ownAddress] and gathers answers for [wait].
Future<List<AskodoxOnvifFound>> askodoxOnvifDiscover(String ownAddress,
    {Duration wait = const Duration(seconds: 3)}) async {
  final found = <String, AskodoxOnvifFound>{};
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress(ownAddress), 0);
    final s = socket;
    final probe = utf8.encode(askodoxOnvifProbe(_uuid(Random.secure())));
    final group = InternetAddress('239.255.255.250');
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d == null) return;
      for (final f in askodoxOnvifProbeMatches(utf8.decode(d.data, allowMalformed: true))) {
        found[f.host] = f;
      }
    });
    s.send(probe, group, 3702);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    s.send(probe, group, 3702);
    await Future<void>.delayed(wait);
  } catch (_) {
    // no Wi-Fi / multicast refused: the direct ask below still finds cameras
  } finally {
    socket?.close();
  }
  return found.values.toList();
}

/// A SOAP envelope; [header] goes in the SOAP header (the sign-in).
String askodoxOnvifEnvelope(String body, {String header = ''}) => '<?xml version="1.0" encoding="UTF-8"?>'
    '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" '
    'xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:trt="http://www.onvif.org/ver10/media/wsdl" '
    'xmlns:tt="http://www.onvif.org/ver10/schema">'
    '${header.isEmpty ? '' : '<s:Header>$header</s:Header>'}<s:Body>$body</s:Body></s:Envelope>';

String askodoxOnvifIso(DateTime t) {
  final u = t.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${u.year}-${two(u.month)}-${two(u.day)}T${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
}

/// WS-UsernameToken with PasswordDigest = base64(sha1(nonce + created + password)); [created] is the DEVICE clock.
String askodoxOnvifSecurity(String user, String password, DateTime created, List<int> nonce) {
  final c = askodoxOnvifIso(created);
  final digest = base64Encode(hash.sha1.convert([...nonce, ...utf8.encode(c), ...utf8.encode(password)]).bytes);
  return '<wsse:Security s:mustUnderstand="1" '
      'xmlns:wsse="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd" '
      'xmlns:wsu="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd">'
      '<wsse:UsernameToken><wsse:Username>${_esc(user)}</wsse:Username>'
      '<wsse:Password Type="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest">'
      '$digest</wsse:Password>'
      '<wsse:Nonce EncodingType="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary">'
      '${base64Encode(nonce)}</wsse:Nonce><wsu:Created>$c</wsu:Created></wsse:UsernameToken></wsse:Security>';
}

/// The device's own UTC clock from a GetSystemDateAndTime answer, or null.
DateTime? askodoxOnvifDeviceTime(String xml) {
  final utc = askodoxOnvifBlocks(xml, 'UTCDateTime');
  if (utc.isEmpty) return null;
  final body = utc.first.$2;
  int? n(String k) => int.tryParse(askodoxOnvifText(body, k) ?? '');
  final y = n('Year'), mo = n('Month'), d = n('Day'), h = n('Hour'), mi = n('Minute'), s = n('Second');
  if (y == null || mo == null || d == null || h == null || mi == null || s == null) return null;
  return DateTime.utc(y, mo, d, h, mi, s);
}

/// A "wrong user / password" answer (SOAP fault NotAuthorized or HTTP 401).
bool askodoxOnvifRefused(int status, String body) =>
    status == 401 ||
    RegExp(r'NotAuthorized|FailedAuthentication|Sender not Authorized', caseSensitive: false).hasMatch(body);

/// One media profile: its token, the camera input it shows and its picture size.
class AskodoxOnvifProfile {
  const AskodoxOnvifProfile({required this.token, required this.source, this.width = 0, this.height = 0});
  final String token, source;
  final int width, height;
}

List<AskodoxOnvifProfile> askodoxOnvifProfiles(String xml) {
  final out = <AskodoxOnvifProfile>[];
  for (final (attrs, body) in askodoxOnvifBlocks(xml, 'Profiles')) {
    final token = attrs['token'] ?? '';
    if (token.isEmpty) continue;
    final vsc = askodoxOnvifBlocks(body, 'VideoSourceConfiguration');
    final source = vsc.isEmpty ? '' : (askodoxOnvifText(vsc.first.$2, 'SourceToken') ?? '');
    final enc = askodoxOnvifBlocks(body, 'VideoEncoderConfiguration');
    final res = enc.isEmpty ? const <(Map<String, String>, String)>[] : askodoxOnvifBlocks(enc.first.$2, 'Resolution');
    out.add(AskodoxOnvifProfile(
      token: token,
      source: source,
      width: res.isEmpty ? 0 : int.tryParse(askodoxOnvifText(res.first.$2, 'Width') ?? '') ?? 0,
      height: res.isEmpty ? 0 : int.tryParse(askodoxOnvifText(res.first.$2, 'Height') ?? '') ?? 0,
    ));
  }
  return out;
}

/// Profiles grouped by camera input, channels numbered from 1 in the device's order: (sub, main) profile tokens,
/// sub = the smallest picture (fast), main = the largest (sharp). One profile = the same for both.
Map<int, (String, String)> askodoxOnvifChannels(List<AskodoxOnvifProfile> profiles) {
  final groups = <String, List<AskodoxOnvifProfile>>{};
  for (final p in profiles) {
    groups.putIfAbsent(p.source.isEmpty ? p.token : p.source, () => []).add(p);
  }
  final out = <int, (String, String)>{};
  var ch = 0;
  for (final g in groups.values) {
    if (++ch > 64) break;
    final sorted = [...g]..sort((a, b) => (a.width * a.height).compareTo(b.width * b.height));
    out[ch] = (sorted.first.token, sorted.last.token);
  }
  return out;
}

/// The snapshot address from a GetSnapshotUri answer (kept only on the same private host / network).
String? askodoxOnvifSnapshot(String xml) {
  final uri = askodoxOnvifText(askodoxOnvifBlocks(xml, 'MediaUri').firstOrNull?.$2 ?? xml, 'Uri');
  if (uri == null) return null;
  final clean = uri.replaceAll('&amp;', '&');
  final u = Uri.tryParse(clean);
  if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || !askodoxOnvifPrivate(u.host)) return null;
  return clean;
}

/// The media service address from a GetCapabilities / GetServices answer, or null.
String? askodoxOnvifMediaService(String xml) {
  for (final (_, body) in askodoxOnvifBlocks(xml, 'Media')) {
    final x = askodoxOnvifText(body, 'XAddr');
    if (x != null && Uri.tryParse(x) != null) return x;
  }
  return null;
}

enum AskodoxOnvifState { ok, wrongPassword, unreachable, notOnvif }

/// One ONVIF device: clock, profiles, and per channel the (sub, main) snapshot addresses.
class AskodoxOnvifClient {
  AskodoxOnvifClient({required this.service, required this.user, required this.password, http.Client? client,
      Random? random, DateTime Function()? clock})
      : _client = client ?? http.Client(),
        _random = random ?? Random.secure(),
        _clock = clock ?? DateTime.now;

  final String service, user, password;
  final http.Client _client;
  final Random _random;
  final DateTime Function() _clock;
  Duration _skew = Duration.zero;
  AskodoxOnvifState state = AskodoxOnvifState.ok;

  void close() => _client.close();

  Future<(int, String)?> _post(String url, String body, String action) async {
    final u = Uri.tryParse(url);
    if (u == null || !askodoxOnvifPrivate(u.host)) {
      state = AskodoxOnvifState.notOnvif;
      return null;
    }
    try {
      final res = await _client
          .post(u,
              headers: {'Content-Type': 'application/soap+xml; charset=utf-8; action="$action"'}, body: body)
          .timeout(const Duration(seconds: 6));
      return (res.statusCode, utf8.decode(res.bodyBytes, allowMalformed: true));
    } catch (_) {
      state = AskodoxOnvifState.unreachable;
      return null;
    }
  }

  /// The device clock (no password). False when it is not an ONVIF device.
  Future<bool> clock() async {
    final r = await _post(service, askodoxOnvifEnvelope('<tds:GetSystemDateAndTime/>'),
        'http://www.onvif.org/ver10/device/wsdl/GetSystemDateAndTime');
    if (r == null) return false;
    final t = askodoxOnvifDeviceTime(r.$2);
    if (t == null) {
      state = AskodoxOnvifState.notOnvif;
      return false;
    }
    _skew = t.difference(_clock().toUtc());
    return true;
  }

  Future<String?> _ask(String url, String body, String action) async {
    if (state == AskodoxOnvifState.wrongPassword) return null;
    final nonce = List<int>.generate(16, (_) => _random.nextInt(256));
    final r = await _post(
        url,
        askodoxOnvifEnvelope(body, header: askodoxOnvifSecurity(user, password, _clock().toUtc().add(_skew), nonce)),
        action);
    if (r == null) return null;
    if (askodoxOnvifRefused(r.$1, r.$2)) {
      state = AskodoxOnvifState.wrongPassword; // stop at the FIRST refusal
      return null;
    }
    if (r.$1 != 200) return null;
    state = AskodoxOnvifState.ok;
    return r.$2;
  }

  /// Channel -> (sub, main) snapshot addresses. Empty on a wrong password (see [state]) or no answer.
  Future<Map<int, (String, String)>> channels() async {
    if (!await clock()) return const {};
    var media = service;
    final caps = await _ask(service,
        '<tds:GetCapabilities><tds:Category>Media</tds:Category></tds:GetCapabilities>',
        'http://www.onvif.org/ver10/device/wsdl/GetCapabilities');
    if (state == AskodoxOnvifState.wrongPassword) return const {};
    final m = caps == null ? null : askodoxOnvifMediaService(caps);
    if (m != null && askodoxOnvifPrivate(Uri.parse(m).host)) media = m;
    final xml = await _ask(media, '<trt:GetProfiles/>', 'http://www.onvif.org/ver10/media/wsdl/GetProfiles');
    if (xml == null) return const {};
    final out = <int, (String, String)>{};
    final uris = <String, String?>{};
    Future<String?> snap(String token) async => uris[token] ??= askodoxOnvifSnapshot(await _ask(
            media,
            '<trt:GetSnapshotUri><trt:ProfileToken>${_esc(token)}</trt:ProfileToken></trt:GetSnapshotUri>',
            'http://www.onvif.org/ver10/media/wsdl/GetSnapshotUri') ??
        '');
    for (final e in askodoxOnvifChannels(askodoxOnvifProfiles(xml)).entries) {
      final sub = await snap(e.value.$1);
      final main = await snap(e.value.$2);
      if (state == AskodoxOnvifState.wrongPassword) return const {};
      if (sub == null && main == null) continue;
      out[e.key] = (sub ?? main!, main ?? sub!);
    }
    return out;
  }
}

/// Direct ONVIF ask (no password) on the usual ports of [host]: the device service address, or null.
Future<String?> askodoxOnvifAt(String host, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    for (final port in const [80, 8000, 8080, 8899, 2020]) {
      final url = 'http://$host${port == 80 ? '' : ':$port'}/onvif/device_service';
      try {
        final res = await c
            .post(Uri.parse(url),
                headers: {'Content-Type': 'application/soap+xml; charset=utf-8'},
                body: askodoxOnvifEnvelope('<tds:GetSystemDateAndTime/>'))
            .timeout(const Duration(milliseconds: 400));
        if (askodoxOnvifDeviceTime(utf8.decode(res.bodyBytes, allowMalformed: true)) != null) return url;
      } catch (_) {}
    }
  } finally {
    if (client == null) c.close();
  }
  return null;
}

/// Finds ONVIF cameras: the discovery probe first, then a direct ask on every address of the phone's own /24.
Future<List<AskodoxOnvifFound>> askodoxOnvifFind(String ownAddress, {http.Client? client, int batch = 32}) async {
  final found = {for (final f in await askodoxOnvifDiscover(ownAddress)) f.host: f};
  if (found.isNotEmpty) return found.values.toList();
  final prefix = ownAddress.substring(0, ownAddress.lastIndexOf('.'));
  final c = client ?? http.Client();
  try {
    final hosts = [
      for (var i = 1; i < 255; i++)
        if ('$prefix.$i' != ownAddress) '$prefix.$i'
    ];
    for (var i = 0; i < hosts.length; i += batch) {
      await Future.wait([
        for (final h in hosts.skip(i).take(batch))
          askodoxOnvifAt(h, client: c).then((url) {
            if (url != null) found[h] = AskodoxOnvifFound(service: url);
          })
      ]);
    }
  } finally {
    if (client == null) c.close();
  }
  return found.values.toList();
}

/// One ONVIF camera / recorder kept on the camera phone (prefs only, never the server): its service address, the
/// sign-in typed once, and per channel the (sub, main) picture addresses it gave.
class AskodoxOnvifSource {
  const AskodoxOnvifSource({required this.service, required this.user, required this.password, this.name = '',
      this.uris = const {}});

  final String service, user, password, name;
  final Map<int, (String, String)> uris;

  String get host => Uri.tryParse(service)?.host ?? '';

  Map<String, Object?> toJson() => {
        'service': service,
        'user': user,
        'password': password,
        if (name.isNotEmpty) 'name': name,
        'uris': {for (final e in uris.entries) '${e.key}': [e.value.$1, e.value.$2]},
      };

  static AskodoxOnvifSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final service = '${raw['service'] ?? ''}';
    final u = Uri.tryParse(service);
    if (u == null || !askodoxOnvifPrivate(u.host)) return null;
    final uris = <int, (String, String)>{};
    if (raw['uris'] is Map) {
      for (final e in (raw['uris'] as Map).entries) {
        final ch = int.tryParse('${e.key}');
        final v = e.value;
        if (ch == null || ch < 1 || ch > 64 || v is! List || v.length < 2) continue;
        uris[ch] = ('${v[0]}', '${v[1]}');
      }
    }
    return AskodoxOnvifSource(
      service: service,
      user: '${raw['user'] ?? ''}',
      password: '${raw['password'] ?? ''}',
      name: '${raw['name'] ?? ''}',
      uris: uris,
    );
  }

  static List<AskodoxOnvifSource> list(Object? raw) => [
        for (final x in (raw is List ? raw : const []))
          if (AskodoxOnvifSource.fromJson(x) case final s?) s
      ].take(8).toList();
}
