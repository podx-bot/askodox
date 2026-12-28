import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'eyes_onvif.dart' show askodoxOnvifPrivate;
import 'eyes_store.dart';

// Camera eyes phase 3 H (docs/designs/camera-eyes-3, "H. RTSP cameras" + V2 H): cheap DVRs (XMEye /
// "NetSurveillance", Godrej, Zebronics, unbranded NVRs) and Wi-Fi cameras (Tapo / VIGI, Imou, EZVIZ) that give NO
// picture URL, only RTSP on port 554. The phone's own decoder reads them (AskodoxEyesRtsp.kt, channel
// com.askodox.app/rtsp, next release only). An older app (no native part) says "this camera needs the new ASKODOX
// version" and skips them. Addresses and passwords stay on the camera phone (prefs) and are never logged.

/// Camera number of RTSP source [source] (0-based, at most 8), channel [channel] (1..64): 1800 + 64 x source + channel.
int askodoxRtspCam(int source, int channel) => askodoxEyesRtspBase + 64 * source + channel;

/// (source index, channel) for an RTSP camera number, or null.
(int, int)? askodoxRtspSplit(int cam) {
  if (!askodoxEyesIsRtsp(cam)) return null;
  final n = cam - askodoxEyesRtspBase - 1;
  return (n ~/ 64, n % 64 + 1);
}

/// The brands whose RTSP address is known. [generic] = the installer types the whole address.
enum AskodoxRtspBrand { xmeye, hikvision, dahua, cpplus, uniview, tapo, vigi, imou, ezviz, generic }

extension AskodoxRtspBrandX on AskodoxRtspBrand {
  /// A recorder with channels (1..16 asked), not a single Wi-Fi camera.
  bool get recorder => switch (this) {
        AskodoxRtspBrand.xmeye ||
        AskodoxRtspBrand.hikvision ||
        AskodoxRtspBrand.dahua ||
        AskodoxRtspBrand.cpplus ||
        AskodoxRtspBrand.uniview =>
          true,
        _ => false,
      };

  String get label => switch (this) {
        AskodoxRtspBrand.xmeye => 'XMEye',
        AskodoxRtspBrand.hikvision => 'Hikvision',
        AskodoxRtspBrand.dahua => 'Dahua',
        AskodoxRtspBrand.cpplus => 'CP Plus',
        AskodoxRtspBrand.uniview => 'Uniview',
        AskodoxRtspBrand.tapo => 'Tapo',
        AskodoxRtspBrand.vigi => 'VIGI',
        AskodoxRtspBrand.imou => 'Imou',
        AskodoxRtspBrand.ezviz => 'EZVIZ',
        AskodoxRtspBrand.generic => 'RTSP',
      };
}

AskodoxRtspBrand askodoxRtspBrandFrom(Object? raw) =>
    AskodoxRtspBrand.values.where((b) => b.name == '$raw').firstOrNull ?? AskodoxRtspBrand.generic;

final _ipv4 = RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$');

/// Only a shop-Wi-Fi address (192.168.x.x, 10.x.x.x, 172.16-31.x.x) written as numbers: never a name, never the
/// internet (V2 H: "typed URLs must be private addresses").
bool askodoxRtspPrivateHost(String host) =>
    _ipv4.hasMatch(host) && host.split('.').every((p) => int.parse(p) <= 255) && askodoxOnvifPrivate(host);

/// The host of a typed rtsp:// address when it is a private address, else null.
String? askodoxRtspTypedHost(String url) {
  final t = url.trim();
  if (!t.toLowerCase().startsWith('rtsp://')) return null;
  var authority = t.substring(7);
  final slash = authority.indexOf('/');
  if (slash >= 0) authority = authority.substring(0, slash);
  final at = authority.lastIndexOf('@');
  if (at >= 0) authority = authority.substring(at + 1);
  final colon = authority.lastIndexOf(':');
  final host = colon > 0 ? authority.substring(0, colon) : authority;
  if (colon > 0 && int.tryParse(authority.substring(colon + 1)) == null) return null;
  return askodoxRtspPrivateHost(host) ? host : null;
}

/// The RTSP address of [ch] for [brand] at [host] (null: generic without a usable typed address). [sub] = the small
/// stream (counting needs no more). XMEye puts the sign-in in the address, so its password is percent-encoded there.
String? askodoxEyesRtspUrl(AskodoxRtspBrand brand, String host, int ch,
    {String user = '', String pass = '', int port = 554, String typed = '', bool sub = true}) {
  if (brand == AskodoxRtspBrand.generic) return askodoxRtspTypedHost(typed) == null ? null : typed.trim();
  if (!askodoxRtspPrivateHost(host)) return null;
  final base = 'rtsp://$host:$port';
  return switch (brand) {
    AskodoxRtspBrand.xmeye => '$base/user=${Uri.encodeComponent(user)}&password=${Uri.encodeComponent(pass)}'
        '&channel=$ch&stream=${sub ? 1 : 0}.sdp?real_stream',
    AskodoxRtspBrand.hikvision => '$base/Streaming/Channels/${ch * 100 + (sub ? 2 : 1)}',
    AskodoxRtspBrand.dahua || AskodoxRtspBrand.cpplus => '$base/cam/realmonitor?channel=$ch&subtype=${sub ? 1 : 0}',
    AskodoxRtspBrand.uniview => '$base/unicast/c$ch/s${sub ? 1 : 0}/live',
    AskodoxRtspBrand.tapo || AskodoxRtspBrand.vigi => '$base/stream${sub ? 2 : 1}',
    AskodoxRtspBrand.imou => '$base/cam/realmonitor?channel=1&subtype=${sub ? 1 : 0}',
    AskodoxRtspBrand.ezviz => '$base/h264/ch1/${sub ? 'sub' : 'main'}/av_stream',
    AskodoxRtspBrand.generic => null,
  };
}

/// One RTSP recorder / camera kept on the camera phone (prefs only, never the server).
class AskodoxRtspSource {
  const AskodoxRtspSource(
      {required this.brand,
      required this.host,
      this.port = 554,
      this.user = '',
      this.password = '',
      this.typed = '',
      this.name = '',
      this.channels = const [1],
      this.uris = const {}});

  final AskodoxRtspBrand brand;
  final String host, user, password, typed, name;
  final int port;

  /// The channels that gave a picture at setup (a Wi-Fi camera has only 1).
  final List<int> channels;

  /// An ONVIF device with no snapshot address (V2 H): channel -> the RTSP address the device itself gave.
  final Map<int, String> uris;

  String? url(int ch) {
    final given = uris[ch];
    if (given != null) return askodoxRtspTypedHost(given) == host ? given : null;
    return askodoxEyesRtspUrl(brand, host, ch, user: user, pass: password, port: port, typed: typed);
  }

  AskodoxRtspSource withChannels(List<int> chans) => AskodoxRtspSource(
      brand: brand,
      host: host,
      port: port,
      user: user,
      password: password,
      typed: typed,
      name: name,
      channels: chans,
      uris: uris);

  Map<String, Object?> toJson() => {
        'brand': brand.name,
        'host': host,
        if (port != 554) 'port': port,
        'user': user,
        'password': password,
        if (typed.isNotEmpty) 'typed': typed,
        if (name.isNotEmpty) 'name': name,
        'channels': channels,
        if (uris.isNotEmpty) 'uris': {for (final e in uris.entries) '${e.key}': e.value},
      };

  static AskodoxRtspSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final brand = askodoxRtspBrandFrom(raw['brand']);
    final typed = '${raw['typed'] ?? ''}';
    final uris = <int, String>{};
    if (raw['uris'] is Map) {
      for (final e in (raw['uris'] as Map).entries) {
        final ch = int.tryParse('${e.key}');
        if (ch != null && ch >= 1 && ch <= 64 && askodoxRtspTypedHost('${e.value}') != null) uris[ch] = '${e.value}';
      }
    }
    final host = brand == AskodoxRtspBrand.generic && uris.isEmpty
        ? (askodoxRtspTypedHost(typed) ?? '')
        : '${raw['host'] ?? ''}';
    if (!askodoxRtspPrivateHost(host)) return null;
    final port = int.tryParse('${raw['port'] ?? 554}') ?? 554;
    final chans = [
      for (final c in (raw['channels'] is List ? raw['channels'] as List : const [1]))
        if (int.tryParse('$c') case final n? when n >= 1 && n <= 64) n
    ];
    return AskodoxRtspSource(
      brand: brand,
      host: host,
      port: port < 1 || port > 65535 ? 554 : port,
      user: '${raw['user'] ?? ''}',
      password: '${raw['password'] ?? ''}',
      typed: brand == AskodoxRtspBrand.generic ? typed : '',
      name: '${raw['name'] ?? ''}',
      channels: chans.isEmpty ? const [1] : chans,
      uris: {
        for (final e in uris.entries)
          if (askodoxRtspTypedHost(e.value) == host) e.key: e.value
      },
    );
  }

  static List<AskodoxRtspSource> list(Object? raw) => [
        for (final x in (raw is List ? raw : const []))
          if (AskodoxRtspSource.fromJson(x) case final s?) s
      ].take(8).toList();
}

/// The phone's RTSP reader (AskodoxEyesRtsp.kt). Every call answers at once; tests give a fake.
abstract class AskodoxRtspNative {
  Future<bool> hevc();
  Future<void> open(String id, String url, String user, String pass, {required bool keep, required int max});

  /// {state, grey?}: state is opening / live / auth / nohevc / nocodec / unreachable / noframe / error / closed.
  Future<Map<Object?, Object?>> grey(String id, int w, int h);
  Future<Map<Object?, Object?>> jpeg(String id, int w, {int waitMs = 0});
  Future<void> close(String id);
  Future<void> closeAll();
}

class AskodoxRtspChannel implements AskodoxRtspNative {
  const AskodoxRtspChannel();
  static const _ch = MethodChannel('com.askodox.app/rtsp');

  @override
  Future<bool> hevc() async => await _ch.invokeMethod<bool>('hevc') ?? false;

  @override
  Future<void> open(String id, String url, String user, String pass, {required bool keep, required int max}) =>
      _ch.invokeMethod<bool>('open', {'id': id, 'url': url, 'user': user, 'pass': pass, 'keep': keep, 'max': max});

  @override
  Future<Map<Object?, Object?>> grey(String id, int w, int h) async =>
      await _ch.invokeMethod<Map<Object?, Object?>>('grey', {'id': id, 'w': w, 'h': h}) ?? const {};

  @override
  Future<Map<Object?, Object?>> jpeg(String id, int w, {int waitMs = 0}) async =>
      await _ch.invokeMethod<Map<Object?, Object?>>('jpeg', {'id': id, 'w': w, 'wait': waitMs}) ?? const {};

  @override
  Future<void> close(String id) => _ch.invokeMethod<bool>('close', {'id': id});

  @override
  Future<void> closeAll() => _ch.invokeMethod<bool>('closeAll');
}

/// What stopped an RTSP source / camera (shown on the run card and in setup).
enum AskodoxRtspTrouble { none, newVersion, wrongPassword, noHevc, noAnswer }

/// The RTSP cameras kept open all the time: the [max] most important ones (V2 H: 1 on 2 GB phones, 2 otherwise).
Set<int> askodoxRtspKeep(Map<int, double> weights, int max) {
  final rtsp = weights.entries.where((e) => askodoxEyesIsRtsp(e.key)).toList()
    ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  return {for (final e in rtsp.take(max)) e.key};
}

/// Every RTSP look of a run. Kept cameras stay open; every other one is opened, gives ONE frame and is closed, one
/// at a time (so a 16-channel recorder never opens 16 decoders). Never waits: a camera that is still opening gives
/// null and the pool comes back to it.
class AskodoxEyesRtspHub {
  AskodoxEyesRtspHub(this.sources,
      {this.keep = const {}, this.maxKeep = 1, AskodoxRtspNative? native, DateTime Function()? clock})
      : _native = native ?? const AskodoxRtspChannel(),
        _clock = clock ?? DateTime.now;

  final List<AskodoxRtspSource> sources;
  final Set<int> keep;
  final int maxKeep;
  final AskodoxRtspNative _native;
  final DateTime Function() _clock;

  /// Kept cameras asked to open (re-opened after "closed").
  final Set<int> _open = {};

  /// The one not-kept camera being opened now, and since when.
  (int, DateTime)? _pending;

  /// A not-kept camera's frame taken while another one was asked (used if asked again within 8 s).
  final Map<int, (List<int>, DateTime)> _cached = {};
  final Map<int, DateTime> _retryAt = {};

  /// Sources stopped after their first "wrong password" (cameras lock after repeated wrong tries).
  final Set<int> wrongPassword = {};
  final Set<int> noHevc = {};
  bool needsNewVersion = false;

  String _id(int cam) => 'eyes-$cam';

  AskodoxRtspTrouble trouble(int cam) {
    final at = askodoxRtspSplit(cam);
    if (at == null) return AskodoxRtspTrouble.none;
    if (needsNewVersion) return AskodoxRtspTrouble.newVersion;
    if (wrongPassword.contains(at.$1)) return AskodoxRtspTrouble.wrongPassword;
    if (noHevc.contains(cam)) return AskodoxRtspTrouble.noHevc;
    final r = _retryAt[cam];
    return r != null && _clock().isBefore(r) ? AskodoxRtspTrouble.noAnswer : AskodoxRtspTrouble.none;
  }

  AskodoxRtspSource? _source(int cam) {
    final at = askodoxRtspSplit(cam);
    if (at == null || at.$1 >= sources.length) return null;
    final s = sources[at.$1];
    return s.channels.contains(at.$2) ? s : null;
  }

  bool _blocked(int cam) {
    final at = askodoxRtspSplit(cam);
    if (at == null || needsNewVersion || wrongPassword.contains(at.$1)) return true;
    final r = _retryAt[cam];
    return r != null && _clock().isBefore(r);
  }

  Future<bool> _openCam(int cam, {required bool kept}) async {
    final s = _source(cam);
    final url = s?.url(askodoxRtspSplit(cam)!.$2);
    if (s == null || url == null) return false;
    try {
      await _native.open(_id(cam), url, s.user, s.password, keep: kept, max: maxKeep);
      return true;
    } on MissingPluginException {
      needsNewVersion = true;
    } catch (_) {
      _retryAt[cam] = _clock().add(const Duration(seconds: 30));
    }
    return false;
  }

  /// Reads the answer's state; the grey grid when there is one.
  List<int>? _take(int cam, Map<Object?, Object?> r) {
    final g = r['grey'];
    if (g is List<int> && g.isNotEmpty) {
      _retryAt.remove(cam);
      return List<int>.of(g);
    }
    final now = _clock();
    switch ('${r['state'] ?? ''}') {
      case 'auth':
        final at = askodoxRtspSplit(cam);
        if (at != null) wrongPassword.add(at.$1);
        _open.remove(cam);
      case 'nohevc':
        noHevc.add(cam);
        _retryAt[cam] = now.add(const Duration(minutes: 10));
        _open.remove(cam);
      case 'unreachable' || 'noframe' || 'nocodec' || 'error':
        _retryAt[cam] = now.add(const Duration(seconds: 30));
        _open.remove(cam);
      case 'closed':
        _open.remove(cam);
    }
    return null;
  }

  bool _failedState(Map<Object?, Object?> r) =>
      const {'auth', 'nohevc', 'unreachable', 'noframe', 'nocodec', 'error', 'closed'}.contains('${r['state']}');

  /// A [w] x [h] grey grid of RTSP camera [cam], or null (still opening, stopped, or not an RTSP camera).
  Future<List<int>?> look(int cam, int w, int h) async {
    if (_blocked(cam) || _source(cam) == null) return null;
    try {
      if (keep.contains(cam)) {
        if (!_open.contains(cam)) {
          if (await _openCam(cam, kept: true)) _open.add(cam);
          return null;
        }
        return _take(cam, await _native.grey(_id(cam), w, h));
      }
      final now = _clock();
      final cached = _cached.remove(cam);
      if (cached != null && now.difference(cached.$2) <= const Duration(seconds: 8)) return cached.$1;
      final p = _pending;
      if (p != null) {
        final r = await _native.grey(_id(p.$1), w, h);
        final g = _take(p.$1, r);
        if (g != null || _failedState(r)) {
          _pending = null;
          if (g != null && p.$1 == cam) return g;
          if (g != null) _cached[p.$1] = (g, now);
        } else if (now.difference(p.$2) > const Duration(seconds: 9)) {
          // no key frame in 9 s: give the turn to the next camera
          _pending = null;
          _retryAt[p.$1] = now.add(const Duration(seconds: 30));
          await _native.close(_id(p.$1));
        }
        if (_pending != null) return null;
      }
      if (_blocked(cam)) return null;
      if (await _openCam(cam, kept: false)) _pending = (cam, now);
      return null;
    } on MissingPluginException {
      needsNewVersion = true;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// A colour picture of a KEPT RTSP camera (people count, night check); null for the others (they never wait).
  Future<List<int>?> picture(int cam) async {
    if (!keep.contains(cam) || !_open.contains(cam) || _blocked(cam)) return null;
    try {
      final r = await _native.jpeg(_id(cam), 640, waitMs: 1000);
      final j = r['jpeg'];
      return j is List<int> && j.isNotEmpty ? List<int>.of(j) : null;
    } on MissingPluginException {
      needsNewVersion = true;
    } catch (_) {}
    return null;
  }

  Future<void> close() async {
    try {
      await _native.closeAll();
    } catch (_) {}
    _open.clear();
    _pending = null;
    _cached.clear();
  }
}

/// Setup: ONE look at channel [ch] of [s] (opens, waits up to 8 s for a key frame, a small JPEG, closes).
/// The answer's trouble says why there is no picture.
Future<(List<int>?, AskodoxRtspTrouble)> askodoxRtspPreview(AskodoxRtspSource s, int ch,
    {AskodoxRtspNative native = const AskodoxRtspChannel()}) async {
  final url = s.url(ch);
  if (url == null) return (null, AskodoxRtspTrouble.noAnswer);
  final id = 'setup-${s.host}-$ch';
  try {
    await native.open(id, url, s.user, s.password, keep: true, max: 1);
    final r = await native.jpeg(id, 640, waitMs: 9000);
    await native.close(id);
    final j = r['jpeg'];
    if (j is List<int> && j.isNotEmpty) return (List<int>.of(j), AskodoxRtspTrouble.none);
    return (
      null,
      switch ('${r['state'] ?? ''}') {
        'auth' => AskodoxRtspTrouble.wrongPassword,
        'nohevc' => AskodoxRtspTrouble.noHevc,
        _ => AskodoxRtspTrouble.noAnswer,
      }
    );
  } on MissingPluginException {
    return (null, AskodoxRtspTrouble.newVersion);
  } catch (_) {
    return (null, AskodoxRtspTrouble.noAnswer);
  }
}

/// Is port [port] open at [host]? (short connect, nothing sent)
Future<bool> askodoxRtspPortOpen(String host, int port, {Duration timeout = const Duration(milliseconds: 600)}) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// One RTSP device found on the shop Wi-Fi: [xmeye] when port 34567 (XMEye's own port) is open too.
class AskodoxRtspFound {
  const AskodoxRtspFound(this.host, {this.xmeye = false});
  final String host;
  final bool xmeye;

  AskodoxRtspBrand get guess => xmeye ? AskodoxRtspBrand.xmeye : AskodoxRtspBrand.hikvision;
}

/// Looks at every address of the phone's /24 for port 554 (and 34567), [skip] = hosts already known (a picture
/// URL camera, an ONVIF device). A few at a time, so the shop Wi-Fi is not flooded.
Future<List<AskodoxRtspFound>> askodoxRtspScan(String ownAddress,
    {Set<String> skip = const {}, Future<bool> Function(String host, int port)? probe}) async {
  final parts = ownAddress.split('.');
  if (parts.length != 4 || !askodoxRtspPrivateHost(ownAddress)) return const [];
  final check = probe ?? askodoxRtspPortOpen;
  final prefix = parts.take(3).join('.');
  final hosts = [
    for (var i = 1; i <= 254; i++)
      if ('$prefix.$i' != ownAddress && !skip.contains('$prefix.$i')) '$prefix.$i'
  ];
  final found = <AskodoxRtspFound>[];
  for (var i = 0; i < hosts.length; i += 32) {
    final batch = hosts.skip(i).take(32).toList();
    final open = await Future.wait([for (final h in batch) check(h, 554)]);
    for (var k = 0; k < batch.length; k++) {
      if (!open[k]) continue;
      found.add(AskodoxRtspFound(batch[k], xmeye: await check(batch[k], 34567)));
    }
  }
  return found;
}

/// What setup says for an RTSP trouble, te / hi / en (other languages fall back to en).
String askodoxRtspTroubleWords(AskodoxRtspTrouble t, String lang, {AskodoxRtspBrand? brand}) {
  final l = lang == 'te' || lang == 'hi' ? lang : 'en';
  return switch ((t, l)) {
    (AskodoxRtspTrouble.newVersion, 'te') => 'ఈ కెమెరాకి కొత్త ASKODOX వెర్షన్ కావాలి',
    (AskodoxRtspTrouble.newVersion, 'hi') => 'इस camera के लिए नया ASKODOX version चाहिए',
    (AskodoxRtspTrouble.newVersion, _) => 'This camera needs the new ASKODOX version',
    (AskodoxRtspTrouble.wrongPassword, 'te') =>
      'యూజర్ / పాస్‌వర్డ్ సరిపోలేదు. ఒక్కసారే ప్రయత్నించాను (కెమెరా లాక్ అవ్వకుండా). సరిచూసి మళ్ళీ నొక్కండి.',
    (AskodoxRtspTrouble.wrongPassword, 'hi') =>
      'यूज़र / पासवर्ड सही नहीं है. एक ही बार कोशिश की (camera lock न हो). जाँच कर फिर दबाइए.',
    (AskodoxRtspTrouble.wrongPassword, _) =>
      'User / password did not match. I tried only once (so the camera does not lock). Check and tap again.',
    (AskodoxRtspTrouble.noHevc, 'te') => 'DVR లో sub stream ని H.264 పెట్టండి (Encode / Video settingsలో)',
    (AskodoxRtspTrouble.noHevc, 'hi') => 'DVR में sub stream को H.264 कीजिए (Encode / Video settings में)',
    (AskodoxRtspTrouble.noHevc, _) => 'Set the DVR sub stream to H.264 (in Encode / Video settings)',
    (AskodoxRtspTrouble.noAnswer, 'te') => _account(brand, 'te') ?? 'ఈ కెమెరా ఫోటో ఇవ్వలేదు. బ్రాండ్ మార్చి చూడండి.',
    (AskodoxRtspTrouble.noAnswer, 'hi') => _account(brand, 'hi') ?? 'इस camera ने picture नहीं दी. Brand बदल कर देखिए.',
    (AskodoxRtspTrouble.noAnswer, _) => _account(brand, 'en') ?? 'This camera gave no picture. Try another brand.',
    _ => '',
  };
}

/// Tapo / VIGI need a "camera account" made in their own app; Imou / EZVIZ use the safety code on the sticker.
String? askodoxRtspAccountHelp(AskodoxRtspBrand? brand, String lang) => _account(brand, lang);

String? _account(AskodoxRtspBrand? brand, String lang) => switch ((brand, lang)) {
      (AskodoxRtspBrand.tapo || AskodoxRtspBrand.vigi, 'te') =>
        'Tapo / VIGI యాప్‌లో Camera settings > Advanced > Camera account చేసి, ఆ యూజర్ / పాస్‌వర్డ్ ఇక్కడ పెట్టండి.',
      (AskodoxRtspBrand.tapo || AskodoxRtspBrand.vigi, 'hi') =>
        'Tapo / VIGI app में Camera settings > Advanced > Camera account बनाइए, वही यूज़र / पासवर्ड यहाँ डालिए.',
      (AskodoxRtspBrand.tapo || AskodoxRtspBrand.vigi, _) =>
        'In the Tapo / VIGI app make Camera settings > Advanced > Camera account, and type that user / password here.',
      (AskodoxRtspBrand.imou || AskodoxRtspBrand.ezviz, 'te') =>
        'యూజర్ admin, పాస్‌వర్డ్ = కెమెరా కింద స్టిక్కర్ మీద ఉన్న safety code (Verification code).',
      (AskodoxRtspBrand.imou || AskodoxRtspBrand.ezviz, 'hi') =>
        'यूज़र admin, पासवर्ड = camera के नीचे sticker पर safety code (Verification code).',
      (AskodoxRtspBrand.imou || AskodoxRtspBrand.ezviz, _) =>
        'User admin, password = the safety code (Verification code) on the sticker under the camera.',
      _ => null,
    };
