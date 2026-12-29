import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../shop_cameras/shop_cameras_logic.dart';
import '../shop_cameras/cam_sign_in.dart';

// Camera eyes (owner 2026-12-10): ONE client per DVR on the shop Wi-Fi. It keeps the HTTP client and the Digest
// challenge, so a picture twice a second costs one request (no 401 round trip each time). A wrong password stops at
// the FIRST refusal (Hikvision locks a phone's address after repeated wrong tries) and waits for the owner.

/// Still-picture address for camera [cam]: [sub] = the small second stream (fast), else the main one (sharp).
String askodoxEyesPictureUrl(String brand, String host, int cam, {bool sub = true, String custom = ''}) {
  final main = askodoxCamSnapshotUrl(brand, host, cam, custom: custom);
  if (!sub || main.isEmpty) return main;
  return switch (brand) {
    'hikvision' => main.replaceFirst('/channels/${cam}01/', '/channels/${cam}02/'),
    'cpplus' || 'dahua' => '$main&subtype=1',
    _ => main,
  };
}

enum AskodoxEyesDvrState { ok, wrongPassword, unreachable }

class AskodoxEyesDvr {
  AskodoxEyesDvr({required this.brand, required this.host, required this.user, required this.password,
      this.custom = '', this.uris = const {}, http.Client? client})
      : _client = client ?? http.Client();

  final String brand, host, user, password, custom;

  /// ONVIF (phase 2): channel -> (sub, main) picture addresses the camera itself gave; used instead of the brand's.
  final Map<int, (String, String)> uris;
  final http.Client _client;
  Map<String, String> _challenge = const {};
  int _nc = 0;
  bool _basic = false;
  AskodoxEyesDvrState state = AskodoxEyesDvrState.ok;

  /// Cameras whose small stream did not answer: read from the main stream from then on.
  final _noSub = <int>{};

  void close() => _client.close();

  String _auth(Uri uri) {
    if (_basic) return 'Basic ${base64Encode(utf8.encode('$user:$password'))}';
    _nc++;
    return askodoxDigestHeader(
        challenge: _challenge, user: user, password: password, method: 'GET',
        uri: uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path, nc: _nc);
  }

  Future<http.Response?> _get(Uri uri) async {
    try {
      var res = await _client
          .get(uri, headers: {if (_challenge.isNotEmpty || _basic) 'Authorization': _auth(uri)})
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 401) {
        final fresh = askodoxDigestChallenge(res.headers['www-authenticate'] ?? '');
        // A stale nonce is answered with a new challenge (stale=true): one more try with it is fine.
        final stale = (fresh['stale'] ?? '').toLowerCase() == 'true';
        final firstTime = _challenge.isEmpty && !_basic;
        if (!firstTime && !stale) {
          state = AskodoxEyesDvrState.wrongPassword;
          return null;
        }
        if (fresh.isNotEmpty) {
          await askodoxCamAskedSafely(uri);
        } else if (!await askodoxCamMayAskOpenly(uri)) {
          state = AskodoxEyesDvrState.unreachable; // this is not the recorder that was set up: the password stays here
          return null;
        }
        _challenge = fresh;
        _basic = fresh.isEmpty;
        _nc = 0;
        res = await _client.get(uri, headers: {'Authorization': _auth(uri)}).timeout(const Duration(seconds: 6));
        if (res.statusCode == 401) {
          state = AskodoxEyesDvrState.wrongPassword;
          return null;
        }
      }
      state = AskodoxEyesDvrState.ok;
      return res;
    } catch (_) {
      state = AskodoxEyesDvrState.unreachable;
      return null;
    }
  }

  /// One JPEG of camera [cam], or null. Never retries after a wrong password (the owner is asked first).
  Future<List<int>?> picture(int cam, {bool sub = true}) async {
    if (state == AskodoxEyesDvrState.wrongPassword) return null;
    final useSub = sub && !_noSub.contains(cam);
    final fixed = uris[cam];
    final url = fixed != null
        ? (useSub ? fixed.$1 : fixed.$2)
        : uris.isNotEmpty
            ? ''
            : askodoxEyesPictureUrl(brand, host, cam, sub: useSub, custom: custom);
    final uri = Uri.tryParse(url);
    if (uri == null || url.isEmpty) return null;
    final res = await _get(uri);
    if (res == null) return null;
    if (res.statusCode == 200 && (res.headers['content-type'] ?? '').startsWith('image/')) return res.bodyBytes;
    if (useSub && state == AskodoxEyesDvrState.ok && (fixed == null || fixed.$1 != fixed.$2)) {
      _noSub.add(cam); // this DVR has no small stream for this camera: main from now on
      return picture(cam, sub: false);
    }
    return null;
  }
}

/// A DVR found on the shop Wi-Fi.
class AskodoxEyesFound {
  const AskodoxEyesFound(this.host, this.brand);
  final String host, brand;
}

/// Brand from a DVR's answer to its own info address (401 counts: a DVR that wants a password is still a DVR).
String? askodoxEyesBrandFrom(String path, int status, String body) {
  if (status != 200 && status != 401) return null;
  if (path.contains('/ISAPI/')) return 'hikvision';
  if (path.contains('magicBox')) return body.toLowerCase().contains('cp') ? 'cpplus' : 'dahua';
  return null;
}

/// The phone's own Wi-Fi address (first private IPv4), or null.
Future<String?> askodoxEyesOwnAddress() async {
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        final ip = a.address;
        if (ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
          return ip;
        }
      }
    }
  } catch (_) {}
  return null;
}

/// Looks for DVRs on the phone's own /24 (ports 80, 8080, 81), [batch] at a time, 300 ms each. Only this Wi-Fi.
Future<List<AskodoxEyesFound>> askodoxEyesScan({http.Client? client, String? ownAddress, int batch = 32}) async {
  final own = ownAddress ?? await askodoxEyesOwnAddress();
  if (own == null) return const [];
  final prefix = own.substring(0, own.lastIndexOf('.'));
  final c = client ?? http.Client();
  final found = <AskodoxEyesFound>[];
  const probes = ['/ISAPI/System/deviceInfo', '/cgi-bin/magicBox.cgi?action=getDeviceType'];
  Future<void> probe(String host) async {
    for (final path in probes) {
      try {
        final res = await c.get(Uri.parse('http://$host$path')).timeout(const Duration(milliseconds: 300));
        final brand = askodoxEyesBrandFrom(path, res.statusCode, res.body);
        if (brand != null) {
          found.add(AskodoxEyesFound(host, brand));
          return;
        }
      } catch (_) {}
    }
  }

  try {
    for (final port in const [80, 8080, 81]) {
      final hosts = [
        for (var i = 1; i < 255; i++)
          if ('$prefix.$i' != own) port == 80 ? '$prefix.$i' : '$prefix.$i:$port'
      ];
      for (var i = 0; i < hosts.length; i += batch) {
        await Future.wait([for (final h in hosts.skip(i).take(batch)) probe(h)]);
      }
      if (found.isNotEmpty) break;
    }
  } finally {
    if (client == null) c.close();
  }
  return found;
}
