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
  if (cam < 1001 || cam >= 1800) return null;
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
    'xmlns:tt="http://www.onvif.org/ver10/schema" xmlns:tev="http://www.onvif.org/ver10/events/wsdl" '
    'xmlns:wsnt="http://docs.oasis-open.org/wsn/b-2" xmlns:tptz="http://www.onvif.org/ver20/ptz/wsdl" '
    'xmlns:wsa="http://www.w3.org/2005/08/addressing">'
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
  const AskodoxOnvifProfile(
      {required this.token, required this.source, this.vsc = '', this.width = 0, this.height = 0});

  /// [vsc] = the video source configuration's own token (events may name it instead of the source).
  final String token, source, vsc;
  final int width, height;
}

List<AskodoxOnvifProfile> askodoxOnvifProfiles(String xml) {
  final out = <AskodoxOnvifProfile>[];
  for (final (attrs, body) in askodoxOnvifBlocks(xml, 'Profiles')) {
    final token = attrs['token'] ?? '';
    if (token.isEmpty) continue;
    final vsc = askodoxOnvifBlocks(body, 'VideoSourceConfiguration');
    final source = vsc.isEmpty ? '' : (askodoxOnvifText(vsc.first.$2, 'SourceToken') ?? '');
    final vscToken = vsc.isEmpty ? '' : (vsc.first.$1['token'] ?? '');
    final enc = askodoxOnvifBlocks(body, 'VideoEncoderConfiguration');
    final res = enc.isEmpty ? const <(Map<String, String>, String)>[] : askodoxOnvifBlocks(enc.first.$2, 'Resolution');
    out.add(AskodoxOnvifProfile(
      token: token,
      source: source,
      vsc: vscToken,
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

/// Phase 3 H (V2): the RTSP address in a GetStreamUri answer, private hosts only; null = none.
String? askodoxOnvifStream(String xml) {
  final uri = askodoxOnvifText(askodoxOnvifBlocks(xml, 'MediaUri').firstOrNull?.$2 ?? xml, 'Uri');
  if (uri == null) return null;
  final clean = uri.replaceAll('&amp;', '&');
  final u = Uri.tryParse(clean);
  if (u == null || u.scheme.toLowerCase() != 'rtsp' || !askodoxOnvifPrivate(u.host)) return null;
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
      Random? random, DateTime Function()? clock, this.reclockOnce = false})
      : _client = client ?? http.Client(),
        _random = random ?? Random.secure(),
        _clock = clock ?? DateTime.now;

  final String service, user, password;
  final http.Client _client;
  final Random _random;
  final DateTime Function() _clock;
  Duration _skew = Duration.zero;
  AskodoxOnvifState state = AskodoxOnvifState.ok;

  /// Phase 3 (events / PTZ, design camera-eyes-3 V2 E): before a "wrong password" verdict the device clock is read
  /// again and the call tried ONCE more (a camera whose clock jumped refuses a good password). Setup keeps the
  /// phase 2 rule: the first refusal stops.
  final bool reclockOnce;
  bool _reclocked = false;

  /// Phase 3: from GetCapabilities (all): the events and PTZ service addresses (null = the device has none), and
  /// per channel (main profile token, video source token, video source configuration token).
  String? events, ptz;
  final Map<int, (String, String, String)> chans = {};

  /// Phase 3 H: channels that give NO snapshot address -> their small stream's RTSP address (read by the phone's
  /// RTSP reader instead).
  final Map<int, String> streams = {};

  void close() => _client.close();

  Future<(int, String)?> _post(String url, String body, String action,
      {Duration timeout = const Duration(seconds: 6)}) async {
    final u = Uri.tryParse(url);
    if (u == null || !askodoxOnvifPrivate(u.host)) {
      state = AskodoxOnvifState.notOnvif;
      return null;
    }
    try {
      final res = await _client
          .post(u,
              headers: {'Content-Type': 'application/soap+xml; charset=utf-8; action="$action"'}, body: body)
          .timeout(timeout);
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

  Future<String?> _ask(String url, String body, String action,
      {String addressing = '', Duration timeout = const Duration(seconds: 6)}) async {
    if (state == AskodoxOnvifState.wrongPassword) return null;
    final nonce = List<int>.generate(16, (_) => _random.nextInt(256));
    final r = await _post(
        url,
        askodoxOnvifEnvelope(body,
            header: askodoxOnvifSecurity(user, password, _clock().toUtc().add(_skew), nonce) + addressing),
        action,
        timeout: timeout);
    if (r == null) return null;
    if (askodoxOnvifRefused(r.$1, r.$2)) {
      if (reclockOnce && !_reclocked) {
        _reclocked = true;
        if (await clock()) return _ask(url, body, action, addressing: addressing, timeout: timeout);
      }
      state = AskodoxOnvifState.wrongPassword; // stop at the FIRST refusal (events / PTZ: after one re-clocked try)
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
        '<tds:GetCapabilities><tds:Category>All</tds:Category></tds:GetCapabilities>',
        'http://www.onvif.org/ver10/device/wsdl/GetCapabilities');
    if (state == AskodoxOnvifState.wrongPassword) return const {};
    final m = caps == null ? null : askodoxOnvifMediaService(caps);
    events = caps == null ? null : askodoxOnvifXAddr(caps, 'Events');
    ptz = caps == null ? null : askodoxOnvifXAddr(caps, 'PTZ');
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
    final profiles = askodoxOnvifProfiles(xml);
    final byToken = {for (final p in profiles) p.token: p};
    chans.clear();
    for (final e in askodoxOnvifChannels(profiles).entries) {
      final p = byToken[e.value.$2];
      if (p != null) chans[e.key] = (p.token, p.source, p.vsc);
    }
    streams.clear();
    for (final e in askodoxOnvifChannels(profiles).entries) {
      final sub = await snap(e.value.$1);
      final main = await snap(e.value.$2);
      if (state == AskodoxOnvifState.wrongPassword) return const {};
      if (sub == null && main == null) {
        final stream = await _ask(
            media,
            '<trt:GetStreamUri><trt:StreamSetup><tt:Stream>RTP-Unicast</tt:Stream><tt:Transport>'
            '<tt:Protocol>RTSP</tt:Protocol></tt:Transport></trt:StreamSetup>'
            '<trt:ProfileToken>${_esc(e.value.$1)}</trt:ProfileToken></trt:GetStreamUri>',
            'http://www.onvif.org/ver10/media/wsdl/GetStreamUri');
        if (state == AskodoxOnvifState.wrongPassword) return const {};
        final rtsp = stream == null ? null : askodoxOnvifStream(stream);
        if (rtsp != null) streams[e.key] = rtsp;
        continue;
      }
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
      this.uris = const {}, this.events = '', this.ptz = '', this.chans = const {}});

  final String service, user, password, name;
  final Map<int, (String, String)> uris;

  /// Phase 3: the events / PTZ service addresses ('' = none) and per channel (main profile, source, source
  /// configuration) tokens. An older save has no [chans]: it is read again once when the camera phone starts.
  final String events, ptz;
  final Map<int, (String, String, String)> chans;

  bool get needsDetails => chans.isEmpty;

  AskodoxOnvifSource withDetails(AskodoxOnvifClient c) => AskodoxOnvifSource(
      service: service,
      user: user,
      password: password,
      name: name,
      uris: uris,
      events: c.events ?? '',
      ptz: c.ptz ?? '',
      chans: Map.of(c.chans));

  String get host => Uri.tryParse(service)?.host ?? '';

  Map<String, Object?> toJson() => {
        'service': service,
        'user': user,
        'password': password,
        if (name.isNotEmpty) 'name': name,
        'uris': {for (final e in uris.entries) '${e.key}': [e.value.$1, e.value.$2]},
        if (events.isNotEmpty) 'events': events,
        if (ptz.isNotEmpty) 'ptz': ptz,
        if (chans.isNotEmpty) 'chans': {for (final e in chans.entries) '${e.key}': [e.value.$1, e.value.$2, e.value.$3]},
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
    final chans = <int, (String, String, String)>{};
    if (raw['chans'] is Map) {
      for (final e in (raw['chans'] as Map).entries) {
        final ch = int.tryParse('${e.key}');
        final v = e.value;
        if (ch == null || ch < 1 || ch > 64 || v is! List || v.length < 3) continue;
        chans[ch] = ('${v[0]}', '${v[1]}', '${v[2]}');
      }
    }
    String private(Object? a) {
      final u = Uri.tryParse('${a ?? ''}');
      return u != null && askodoxOnvifPrivate(u.host) ? '$a' : '';
    }

    return AskodoxOnvifSource(
      service: service,
      user: '${raw['user'] ?? ''}',
      password: '${raw['password'] ?? ''}',
      name: '${raw['name'] ?? ''}',
      uris: uris,
      events: private(raw['events']),
      ptz: private(raw['ptz']),
      chans: chans,
    );
  }

  static List<AskodoxOnvifSource> list(Object? raw) => [
        for (final x in (raw is List ? raw : const []))
          if (AskodoxOnvifSource.fromJson(x) case final s?) s
      ].take(8).toList();
}

// ------------------------------------------------------------------------------------------------ phase 3 E: events

/// A service address from a GetCapabilities answer ('Media', 'Events', 'PTZ'), private hosts only; null = none.
String? askodoxOnvifXAddr(String xml, String service) {
  for (final (_, body) in askodoxOnvifBlocks(xml, service)) {
    final x = askodoxOnvifText(body, 'XAddr');
    final u = x == null ? null : Uri.tryParse(x);
    if (u != null && (u.scheme == 'http' || u.scheme == 'https') && askodoxOnvifPrivate(u.host)) return x;
  }
  return null;
}

/// WS-Addressing for the events service (some cameras answer nothing without it).
String askodoxOnvifAddressing(String action, String to, String messageId) =>
    '<wsa:Action>${_esc(action)}</wsa:Action><wsa:MessageID>urn:uuid:$messageId</wsa:MessageID>'
    '<wsa:To>${_esc(to)}</wsa:To>';

/// The pull point address from a CreatePullPointSubscription answer (private hosts only).
String? askodoxOnvifSubscription(String xml) {
  final ref = askodoxOnvifBlocks(xml, 'SubscriptionReference');
  final a = askodoxOnvifText(ref.isEmpty ? xml : ref.first.$2, 'Address')?.replaceAll('&amp;', '&');
  final u = a == null ? null : Uri.tryParse(a);
  if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || !askodoxOnvifPrivate(u.host)) return null;
  return a;
}

/// From one PullMessages answer: the source tokens that report "moving now" ('' = the device did not say which).
/// Motion = `CellMotionDetector/Motion` IsMotion true, `VideoSource/MotionAlarm` State true,
/// `FieldDetector/ObjectsInside` IsInside true, or any `LineDetector/Crossed`.
Set<String> askodoxOnvifMotion(String xml) {
  final out = <String>{};
  for (final (_, msg) in askodoxOnvifBlocks(xml, 'NotificationMessage')) {
    final topic = (askodoxOnvifText(msg, 'Topic') ?? '').toLowerCase();
    final items = <String, String>{};
    for (final m in RegExp(r'<(?:[A-Za-z0-9_-]+:)?SimpleItem\s([^>]*?)/?>').allMatches(msg)) {
      final a = {
        for (final x in RegExp(r'([A-Za-z_]+)\s*=\s*"([^"]*)"').allMatches(m.group(1)!)) x.group(1)!: x.group(2)!
      };
      if (a['Name'] != null) items[a['Name']!] = a['Value'] ?? '';
    }
    bool on(String k) => (items[k] ?? '').toLowerCase() == 'true';
    final motion = topic.endsWith('cellmotiondetector/motion')
        ? on('IsMotion')
        : topic.endsWith('videosource/motionalarm')
            ? on('State')
            : topic.endsWith('fielddetector/objectsinside')
                ? on('IsInside')
                : topic.endsWith('linedetector/crossed');
    if (!motion) continue;
    out.add(items['VideoSourceConfigurationToken'] ??
        items['VideoSourceToken'] ??
        items['Source'] ??
        items['InputToken'] ??
        '');
  }
  return out;
}

/// The channels that [tokens] name: a channel matches its source or its source configuration token; '' = all.
Set<int> askodoxOnvifMotionChannels(Set<String> tokens, Map<int, (String, String, String)> chans) => {
      for (final t in tokens)
        for (final e in chans.entries)
          if (t.isEmpty || e.value.$2 == t || e.value.$3 == t) e.key
    };

const _evCreate = 'http://www.onvif.org/ver10/events/wsdl/EventPortType/CreatePullPointSubscriptionRequest';
const _evPull = 'http://www.onvif.org/ver10/events/wsdl/PullPointSubscription/PullMessagesRequest';
const _evRenew = 'http://docs.oasis-open.org/wsn/bw-2/SubscriptionManager/RenewRequest';
const _evUnsub = 'http://docs.oasis-open.org/wsn/bw-2/SubscriptionManager/UnsubscribeRequest';

/// One ONVIF device's movement events while the camera phone runs: a pull point (10 minutes, renewed every 5),
/// pulled with a 5 s wait. Any fault = a new pull point after a pause (30 s, doubling to 5 minutes). A wrong password
/// (after one re-clocked try) turns events off for this run only; snapshots are a separate client and keep working.
class AskodoxOnvifEvents {
  AskodoxOnvifEvents({
    required this.client,
    required this.address,
    required this.chans,
    required this.onMotion,
    DateTime Function()? clock,
    Future<void> Function(Duration)? pause,
  })  : _now = clock ?? DateTime.now,
        _pause = pause;

  final AskodoxOnvifClient client;
  final String address;
  final Map<int, (String, String, String)> chans;
  final void Function(int channel) onMotion;
  final DateTime Function() _now;
  final Future<void> Function(Duration)? _pause;
  final _random = Random.secure();

  bool _stop = false;
  bool get off => client.state == AskodoxOnvifState.wrongPassword;
  String? _sub;
  Completer<void>? _wake;

  String _id() => _uuid(_random);

  Future<void> run() async {
    var wait = const Duration(seconds: 30);
    if (!await client.clock()) {
      // try again later: the camera may be rebooting
    }
    while (!_stop && !off) {
      final pulled = await _once();
      if (_stop || off) break;
      if (pulled) wait = const Duration(seconds: 30);
      await _sleep(wait);
      final next = wait * 2;
      wait = next > const Duration(minutes: 5) ? const Duration(minutes: 5) : next;
    }
    await _unsubscribe();
  }

  Future<void> _sleep(Duration d) async {
    if (_pause != null) return _pause(d);
    final w = _wake = Completer<void>();
    final t = Timer(d, () {
      if (!w.isCompleted) w.complete();
    });
    await w.future;
    t.cancel();
  }

  /// One pull point: true when at least one pull answered.
  Future<bool> _once() async {
    final created = await client._ask(
        address,
        '<tev:CreatePullPointSubscription><tev:InitialTerminationTime>PT10M</tev:InitialTerminationTime>'
            '</tev:CreatePullPointSubscription>',
        _evCreate,
        addressing: askodoxOnvifAddressing(_evCreate, address, _id()));
    final sub = created == null ? null : askodoxOnvifSubscription(created);
    if (sub == null) return false;
    _sub = sub;
    var renewAt = _now().add(const Duration(minutes: 5));
    var pulled = false;
    while (!_stop) {
      final r = await client._ask(
          sub,
          '<tev:PullMessages><tev:Timeout>PT5S</tev:Timeout><tev:MessageLimit>20</tev:MessageLimit></tev:PullMessages>',
          _evPull,
          addressing: askodoxOnvifAddressing(_evPull, sub, _id()),
          timeout: const Duration(seconds: 10));
      if (r == null) break;
      pulled = true;
      for (final ch in askodoxOnvifMotionChannels(askodoxOnvifMotion(r), chans)) {
        onMotion(ch);
      }
      if (!_now().isBefore(renewAt)) {
        final ok = await client._ask(sub, '<wsnt:Renew><wsnt:TerminationTime>PT10M</wsnt:TerminationTime></wsnt:Renew>',
            _evRenew,
            addressing: askodoxOnvifAddressing(_evRenew, sub, _id()));
        if (ok == null) break;
        renewAt = _now().add(const Duration(minutes: 5));
      }
    }
    await _unsubscribe();
    return pulled;
  }

  Future<void> _unsubscribe() async {
    final sub = _sub;
    _sub = null;
    if (sub == null || off) return;
    await client._ask(sub, '<wsnt:Unsubscribe/>', _evUnsub, addressing: askodoxOnvifAddressing(_evUnsub, sub, _id()));
  }

  /// Stops after the pull that is running (at most about 10 s); the pull point is let go.
  void stop() {
    _stop = true;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }
}

// ------------------------------------------------------------------------------------------------ phase 3 E: PTZ

const askodoxOnvifPresetName = 'ASKODOX';

/// {preset name: token} from a GetPresets answer.
Map<String, String> askodoxOnvifPresets(String xml) => {
      for (final (attrs, body) in askodoxOnvifBlocks(xml, 'Preset'))
        if ((attrs['token'] ?? '').isNotEmpty) (askodoxOnvifText(body, 'Name') ?? ''): attrs['token']!
    };

/// A camera that turns (PTZ): one saved place named ASKODOX, and a way back to it. No patrols, no joystick.
class AskodoxOnvifPtz {
  AskodoxOnvifPtz({required this.client, required this.address, required this.profile});

  final AskodoxOnvifClient client;
  final String address, profile;

  static const _ns = 'http://www.onvif.org/ver20/ptz/wsdl';

  /// True when the device answers GetNodes with at least one PTZ node.
  Future<bool> moves() async {
    final r = await client._ask(address, '<tptz:GetNodes/>', '$_ns/GetNodes');
    return r != null && askodoxOnvifBlocks(r, 'PTZNode').isNotEmpty;
  }

  /// The ASKODOX preset's token: an existing one is reused, else the place shown now is saved under that name.
  Future<String?> keepHere() async {
    final p = '<tptz:ProfileToken>${_esc(profile)}</tptz:ProfileToken>';
    final list = await client._ask(address, '<tptz:GetPresets>$p</tptz:GetPresets>', '$_ns/GetPresets');
    if (client.state == AskodoxOnvifState.wrongPassword) return null;
    final old = list == null ? null : askodoxOnvifPresets(list)[askodoxOnvifPresetName];
    final set = await client._ask(
        address,
        '<tptz:SetPreset>$p<tptz:PresetName>$askodoxOnvifPresetName</tptz:PresetName>'
            '${old == null ? '' : '<tptz:PresetToken>${_esc(old)}</tptz:PresetToken>'}</tptz:SetPreset>',
        '$_ns/SetPreset');
    if (set == null) return null;
    return askodoxOnvifText(set, 'PresetToken') ?? old;
  }

  /// Turns the camera back to [preset].
  Future<bool> goHome(String preset) async =>
      await client._ask(
          address,
          '<tptz:GotoPreset><tptz:ProfileToken>${_esc(profile)}</tptz:ProfileToken>'
              '<tptz:PresetToken>${_esc(preset)}</tptz:PresetToken></tptz:GotoPreset>',
          '$_ns/GotoPreset') !=
      null;
}
