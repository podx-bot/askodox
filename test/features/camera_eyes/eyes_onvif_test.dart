import 'dart:convert';
import 'dart:math';

import 'package:podx/features/camera_eyes/eyes_dvr.dart';
import 'package:podx/features/camera_eyes/eyes_onvif.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Camera eyes phase 2, S1: ONVIF IP cameras / NVRs. Answers below are shaped like real ones from different brands
// (Hikvision-style tt/trt/tds, Dahua-style SOAP-ENV, CP Plus-style env prefixes, and a generic camera with no prefix).

String _soap(String prefix, String body) => '<?xml version="1.0" encoding="UTF-8"?>'
    '<$prefix:Envelope xmlns:$prefix="http://www.w3.org/2003/05/soap-envelope" '
    'xmlns:tt="http://www.onvif.org/ver10/schema" xmlns:trt="http://www.onvif.org/ver10/media/wsdl" '
    'xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><$prefix:Body>$body</$prefix:Body></$prefix:Envelope>';

const _time = '<tds:GetSystemDateAndTimeResponse><tds:SystemDateAndTime><tt:DateTimeType>NTP</tt:DateTimeType>'
    '<tt:UTCDateTime><tt:Time><tt:Hour>6</tt:Hour><tt:Minute>10</tt:Minute><tt:Second>5</tt:Second></tt:Time>'
    '<tt:Date><tt:Year>2026</tt:Year><tt:Month>12</tt:Month><tt:Day>11</tt:Day></tt:Date></tt:UTCDateTime>'
    '</tds:SystemDateAndTime></tds:GetSystemDateAndTimeResponse>';

String _profile(String token, String source, int w, int h) =>
    '<trt:Profiles token="$token" fixed="true"><tt:Name>$token</tt:Name>'
    '<tt:VideoSourceConfiguration token="V$source"><tt:SourceToken>$source</tt:SourceToken></tt:VideoSourceConfiguration>'
    '<tt:VideoEncoderConfiguration token="E$token"><tt:Encoding>H264</tt:Encoding>'
    '<tt:Resolution><tt:Width>$w</tt:Width><tt:Height>$h</tt:Height></tt:Resolution></tt:VideoEncoderConfiguration>'
    '</trt:Profiles>';

void main() {
  _more();

  test('camera numbers: 1000 + 100 x source + channel, and back', () {
    expect(askodoxOnvifCam(0, 1), 1001);
    expect(askodoxOnvifCam(2, 16), 1216);
    expect(askodoxOnvifSplit(1001), (0, 1));
    expect(askodoxOnvifSplit(1216), (2, 16));
    expect(askodoxOnvifSplit(1100), isNull);
    expect(askodoxOnvifSplit(16), isNull);
    expect(askodoxOnvifSplit(275), isNull);
  });

  test('discovery answers: name and hardware from scopes, private http addresses only', () {
    const xml = '<SOAP-ENV:Envelope xmlns:SOAP-ENV="x" xmlns:d="y"><SOAP-ENV:Body><d:ProbeMatches>'
        '<d:ProbeMatch><d:Scopes>onvif://www.onvif.org/name/HIKVISION%20DS-2CD onvif://www.onvif.org/hardware/DS-2CD1023'
        '</d:Scopes><d:XAddrs>http://169.254.3.4/onvif/device_service http://192.168.1.64/onvif/device_service</d:XAddrs>'
        '</d:ProbeMatch>'
        '<d:ProbeMatch><d:Scopes>onvif://www.onvif.org/name/Cloud</d:Scopes>'
        '<d:XAddrs>http://8.8.8.8/onvif/device_service</d:XAddrs></d:ProbeMatch>'
        '<ProbeMatch><Scopes>onvif://www.onvif.org/hardware/IPC</Scopes><XAddrs>http://10.0.0.9:8899/onvif/device_service</XAddrs></ProbeMatch>'
        '</d:ProbeMatches></SOAP-ENV:Body></SOAP-ENV:Envelope>';
    final found = askodoxOnvifProbeMatches(xml);
    expect(found.length, 2);
    expect(found[0].service, 'http://192.168.1.64/onvif/device_service');
    expect(found[0].host, '192.168.1.64');
    expect(found[0].name, 'HIKVISION DS-2CD');
    expect(found[0].hardware, 'DS-2CD1023');
    expect(found[1].service, 'http://10.0.0.9:8899/onvif/device_service');
    expect(found[1].hardware, 'IPC');
    expect(askodoxOnvifPrivate('172.20.1.1'), isTrue);
    expect(askodoxOnvifPrivate('172.32.1.1'), isFalse);
  });

  test('sign-in digest = base64(sha1(nonce + created + password)), created from the given clock', () {
    final header = askodoxOnvifSecurity('admin', 'pass123', DateTime.utc(2026, 12, 11, 6), List.generate(16, (i) => i));
    expect(header, contains('<wsu:Created>2026-12-11T06:00:00Z</wsu:Created>'));
    expect(header, contains('>rWDXlDxdd9Yvc+cLDFFEM5xawqs=</wsse:Password>'));
    expect(header, contains('<wsse:Username>admin</wsse:Username>'));
    expect(header, isNot(contains('pass123')));
    expect(askodoxOnvifSecurity('a<b', 'p', DateTime.utc(2026), [1]), contains('a&lt;b'));
  });

  test('device clock read with any prefix; refusals recognised', () {
    expect(askodoxOnvifDeviceTime(_soap('env', _time)), DateTime.utc(2026, 12, 11, 6, 10, 5));
    expect(askodoxOnvifDeviceTime(_soap('SOAP-ENV', _time.replaceAll('tt:', '').replaceAll('tds:', ''))),
        DateTime.utc(2026, 12, 11, 6, 10, 5));
    expect(askodoxOnvifDeviceTime('<html>login</html>'), isNull);
    expect(askodoxOnvifRefused(401, ''), isTrue);
    expect(askodoxOnvifRefused(400, '<env:Subcode><env:Value>ter:NotAuthorized</env:Value></env:Subcode>'), isTrue);
    expect(askodoxOnvifRefused(500, 'wsse:FailedAuthentication'), isTrue);
    expect(askodoxOnvifRefused(200, '<ok/>'), isFalse);
  });

  test('profiles grouped by camera input: sub = smallest picture, main = largest', () {
    final xml = _soap(
        'env',
        '<trt:GetProfilesResponse>${_profile('main1', 'VS1', 1920, 1080)}${_profile('sub1', 'VS1', 640, 360)}'
            '${_profile('main2', 'VS2', 2560, 1440)}${_profile('only3', 'VS3', 1280, 720)}</trt:GetProfilesResponse>');
    final profiles = askodoxOnvifProfiles(xml);
    expect(profiles.length, 4);
    expect(profiles.first.source, 'VS1');
    expect(profiles.first.width, 1920);
    expect(askodoxOnvifChannels(profiles), {1: ('sub1', 'main1'), 2: ('main2', 'main2'), 3: ('only3', 'only3')});
  });

  test('snapshot address: &amp; unescaped, internet addresses refused', () {
    expect(
        askodoxOnvifSnapshot(_soap('env',
            '<trt:GetSnapshotUriResponse><trt:MediaUri><tt:Uri>http://192.168.1.108/cgi-bin/snapshot.cgi?channel=1&amp;subtype=1</tt:Uri></trt:MediaUri></trt:GetSnapshotUriResponse>')),
        'http://192.168.1.108/cgi-bin/snapshot.cgi?channel=1&subtype=1');
    expect(
        askodoxOnvifSnapshot(
            '<MediaUri><Uri>http://evil.example.com/a.jpg</Uri></MediaUri>'),
        isNull);
    expect(
        askodoxOnvifMediaService(_soap('env',
            '<tds:GetCapabilitiesResponse><tds:Capabilities><tt:Media><tt:XAddr>http://192.168.1.64/onvif/Media</tt:XAddr></tt:Media></tds:Capabilities></tds:GetCapabilitiesResponse>')),
        'http://192.168.1.64/onvif/Media');
  });

  group('client', () {
    String action(http.Request r) => RegExp(r'action="([^"]+)"').firstMatch(r.headers['Content-Type'] ?? '')?.group(1) ?? '';

    test('clock first, digest made with the DEVICE clock, then channels with (sub, main) pictures', () async {
      final asked = <String>[];
      final created = <String>[];
      final client = MockClient((r) async {
        final a = action(r).split('/').last;
        asked.add('$a ${r.url}');
        final c = RegExp(r'<wsu:Created>([^<]+)</wsu:Created>').firstMatch(r.body)?.group(1);
        if (c != null) created.add(c);
        if (a != 'GetSystemDateAndTime' && c == null) return http.Response('', 401);
        return http.Response(switch (a) {
          'GetSystemDateAndTime' => _soap('env', _time),
          'GetCapabilities' => _soap('env',
              '<tds:GetCapabilitiesResponse><tds:Capabilities><tt:Media><tt:XAddr>http://192.168.1.64/onvif/Media</tt:XAddr></tt:Media></tds:Capabilities></tds:GetCapabilitiesResponse>'),
          'GetProfiles' => _soap('env',
              '<trt:GetProfilesResponse>${_profile('Profile_1', 'VideoSource_1', 1920, 1080)}${_profile('Profile_2', 'VideoSource_1', 640, 480)}</trt:GetProfilesResponse>'),
          'GetSnapshotUri' => _soap('env',
              '<trt:GetSnapshotUriResponse><trt:MediaUri><tt:Uri>http://192.168.1.64/onvif-http/snapshot?${RegExp(r'<trt:ProfileToken>([^<]+)<').firstMatch(r.body)!.group(1)}</tt:Uri></trt:MediaUri></trt:GetSnapshotUriResponse>'),
          _ => '',
        }, 200);
      });
      final onvif = AskodoxOnvifClient(
          service: 'http://192.168.1.64/onvif/device_service',
          user: 'admin',
          password: 'pw',
          client: client,
          random: Random(1),
          // the phone is 3 hours behind the camera: the digest must use the camera's time
          clock: () => DateTime.utc(2026, 12, 11, 3, 10, 5));
      final ch = await onvif.channels();
      expect(onvif.state, AskodoxOnvifState.ok);
      expect(ch, {
        1: ('http://192.168.1.64/onvif-http/snapshot?Profile_2', 'http://192.168.1.64/onvif-http/snapshot?Profile_1')
      });
      expect(asked.first, startsWith('GetSystemDateAndTime'));
      expect(asked.where((a) => a.startsWith('GetProfiles')).single, contains('/onvif/Media'));
      expect(created, everyElement('2026-12-11T06:10:05Z'));
    });

    test('a channel with no snapshot asks GetStreamUri and keeps its private rtsp address (phase 3 H)', () async {
      final client = MockClient((r) async {
        final a = action(r).split('/').last;
        return http.Response(switch (a) {
          'GetSystemDateAndTime' => _soap('env', _time),
          'GetCapabilities' => _soap('env',
              '<tds:GetCapabilitiesResponse><tds:Capabilities><tt:Media><tt:XAddr>http://192.168.1.64/onvif/Media</tt:XAddr></tt:Media></tds:Capabilities></tds:GetCapabilitiesResponse>'),
          'GetProfiles' => _soap('env',
              '<trt:GetProfilesResponse>${_profile('Profile_1', 'VideoSource_1', 1920, 1080)}${_profile('Profile_2', 'VideoSource_1', 640, 480)}</trt:GetProfilesResponse>'),
          'GetStreamUri' => _soap('env',
              '<trt:GetStreamUriResponse><trt:MediaUri><tt:Uri>rtsp://192.168.1.64:554/live/${RegExp(r'<trt:ProfileToken>([^<]+)<').firstMatch(r.body)!.group(1)}</tt:Uri></trt:MediaUri></trt:GetStreamUriResponse>'),
          _ => '',
        }, a == 'GetSnapshotUri' ? 500 : 200);
      });
      final onvif = AskodoxOnvifClient(
          service: 'http://192.168.1.64/onvif/device_service',
          user: 'admin',
          password: 'pw',
          client: client,
          random: Random(1),
          clock: () => DateTime.utc(2026, 12, 11, 6, 10, 5));
      expect(await onvif.channels(), isEmpty);
      expect(onvif.streams, {1: 'rtsp://192.168.1.64:554/live/Profile_2'});
    });

    test('stops at the FIRST wrong-password answer (no second try that could lock the camera)', () async {
      var signed = 0;
      final client = MockClient((r) async {
        if (action(r).endsWith('GetSystemDateAndTime')) return http.Response(_soap('env', _time), 200);
        signed++;
        return http.Response(
            _soap('env', '<env:Fault><env:Code><env:Subcode><env:Value>ter:NotAuthorized</env:Value></env:Subcode></env:Code></env:Fault>'),
            400);
      });
      final onvif = AskodoxOnvifClient(
          service: 'http://192.168.1.64/onvif/device_service', user: 'admin', password: 'wrong', client: client);
      expect(await onvif.channels(), isEmpty);
      expect(onvif.state, AskodoxOnvifState.wrongPassword);
      expect(signed, 1);
      expect(await onvif.channels(), isEmpty);
      expect(signed, 1);
    });

    test('not an ONVIF device, an internet address, or no answer', () async {
      final html = AskodoxOnvifClient(
          service: 'http://192.168.1.5/onvif/device_service',
          user: 'a',
          password: 'b',
          client: MockClient((r) async => http.Response('<html>router</html>', 200)));
      expect(await html.channels(), isEmpty);
      expect(html.state, AskodoxOnvifState.notOnvif);

      var calls = 0;
      final outside = AskodoxOnvifClient(
          service: 'http://camera.example.com/onvif/device_service',
          user: 'a',
          password: 'b',
          client: MockClient((r) async {
            calls++;
            return http.Response(_soap('env', _time), 200);
          }));
      expect(await outside.channels(), isEmpty);
      expect(calls, 0);

      final dead = AskodoxOnvifClient(
          service: 'http://192.168.1.6/onvif/device_service',
          user: 'a',
          password: 'b',
          client: MockClient((r) async => throw const SocketLikeError()));
      expect(await dead.channels(), isEmpty);
      expect(dead.state, AskodoxOnvifState.unreachable);
    });

    test('direct ask finds the device service on an unusual port', () async {
      final client = MockClient((r) async =>
          r.url.port == 8899 ? http.Response(_soap('SOAP-ENV', _time), 200) : http.Response('no', 404));
      expect(await askodoxOnvifAt('192.168.1.77', client: client), 'http://192.168.1.77:8899/onvif/device_service');
      expect(await askodoxOnvifAt('192.168.1.78', client: MockClient((r) async => http.Response('', 404))), isNull);
    });
  });

  test('kept sources: private only, at most 8, channels survive a round trip', () {
    const s = AskodoxOnvifSource(
        service: 'http://192.168.1.64/onvif/device_service',
        user: 'admin',
        password: 'pw',
        name: 'Gate',
        uris: {1: ('http://192.168.1.64/s?2', 'http://192.168.1.64/s?1')});
    final back = AskodoxOnvifSource.fromJson(jsonDecode(jsonEncode(s.toJson())))!;
    expect(back.host, '192.168.1.64');
    expect(back.name, 'Gate');
    expect(back.uris, s.uris);
    expect(AskodoxOnvifSource.fromJson({'service': 'http://1.2.3.4/onvif/device_service'}), isNull);
    expect(AskodoxOnvifSource.list([for (var i = 0; i < 12; i++) s.toJson()]).length, 8);
    expect(AskodoxOnvifSource.list('junk'), isEmpty);
  });
}

void _more() {
  test('a saved setup keeps IP cameras (1001 and up) and names them', () {
    final cam = AskodoxEyesCam.fromJson({'no': 1203, 'place': 'counter'})!;
    expect(cam.no, 1203);
    expect(cam.label(true), 'IP కెమెరా 3.3');
    expect(const AskodoxEyesCam(no: 1004).label(false), 'IP camera 4');
    expect(AskodoxEyesCam.fromJson({'no': 1100}), isNull);
    expect(AskodoxEyesCam.fromJson({'no': 900}), isNull);
    expect(askodoxEyesIsOnvif(askodoxOnvifCam(7, 64)), isTrue);
    expect(askodoxEyesIsOnvif(askodoxOnvifCam(8, 1)), isFalse);
    expect(askodoxEyesIsHelper(1001), isFalse);
  });

  test('pictures of IP cameras come from the address the camera gave (sub for counting, main when sharp)', () async {
    final asked = <String>[];
    final jpeg = [0xff, 0xd8, 0xff, 0xd9];
    final client = MockClient((r) async {
      asked.add(r.url.toString());
      return http.Response.bytes(jpeg, 200, headers: {'content-type': 'image/jpeg'});
    });
    final ip = AskodoxEyesDvr(
        brand: 'onvif',
        host: '192.168.1.70',
        user: 'admin',
        password: 'pw',
        client: client,
        uris: {2: ('http://192.168.1.70/snap?sub2', 'http://192.168.1.70/snap?main2')});
    final sources = AskodoxEyesSources(onvif: [ip]);
    expect(await sources.picture(askodoxOnvifCam(0, 2)), jpeg);
    expect(await sources.picture(askodoxOnvifCam(0, 2), sub: false), jpeg);
    expect(await sources.picture(askodoxOnvifCam(0, 3)), isNull); // a channel the camera did not list
    expect(await sources.picture(askodoxOnvifCam(1, 1)), isNull); // no second device
    expect(asked, ['http://192.168.1.70/snap?sub2', 'http://192.168.1.70/snap?main2']);
  });
}

class SocketLikeError implements Exception {
  const SocketLikeError();
}
