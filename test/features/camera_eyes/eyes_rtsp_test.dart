import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_onvif.dart';
import 'package:podx/features/camera_eyes/eyes_rtsp.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

class _Fake implements AskodoxRtspNative {
  final opened = <String, bool>{};
  final closed = <String>[];
  final Map<String, Map<Object?, Object?>> answers = {};
  bool missing = false;

  @override
  Future<bool> hevc() async => true;

  @override
  Future<void> open(String id, String url, String user, String pass, {required bool keep, required int max}) async {
    if (missing) throw MissingPluginException();
    opened[id] = keep;
  }

  @override
  Future<Map<Object?, Object?>> grey(String id, int w, int h) async {
    if (missing) throw MissingPluginException();
    return answers[id] ?? const {'state': 'opening'};
  }

  @override
  Future<Map<Object?, Object?>> jpeg(String id, int w, {int waitMs = 0}) async =>
      answers[id] ?? const {'state': 'opening'};

  @override
  Future<void> close(String id) async => closed.add(id);

  @override
  Future<void> closeAll() async {}
}

void main() {
  group('camera numbers', () {
    test('RTSP cameras are 1800 + 64 x source + channel, 8 sources', () {
      expect(askodoxRtspCam(0, 1), 1801);
      expect(askodoxRtspCam(1, 3), 1867);
      expect(askodoxRtspCam(7, 64), 2312);
      expect(askodoxRtspSplit(1801), (0, 1));
      expect(askodoxRtspSplit(1864), (0, 64));
      expect(askodoxRtspSplit(1865), (1, 1));
      expect(askodoxRtspSplit(2312), (7, 64));
      expect(askodoxRtspSplit(2313), isNull);
      expect(askodoxRtspSplit(1800), isNull);
      expect(askodoxEyesIsRtsp(1764), isFalse);
      expect(askodoxEyesIsOnvif(1801), isFalse);
    });

    test('the ONVIF split stops below 1800', () {
      expect(askodoxOnvifSplit(1764), (7, 64));
      expect(askodoxOnvifSplit(1801), isNull);
      expect(askodoxOnvifSplit(1867), isNull);
    });

    test('a saved RTSP camera is read back and named by source and channel', () {
      final cam = AskodoxEyesCam.fromJson({'no': 1867, 'place': 'door'});
      expect(cam, isNotNull);
      expect(cam!.label(true), 'RTSP 2 · ch 3');
      expect(cam.label(false), 'RTSP 2 · ch 3');
      expect(AskodoxEyesCam.fromJson({'no': 2313}), isNull);
    });
  });

  group('addresses', () {
    test('only shop Wi-Fi numbers', () {
      expect(askodoxRtspPrivateHost('192.168.1.5'), isTrue);
      expect(askodoxRtspPrivateHost('10.0.0.9'), isTrue);
      expect(askodoxRtspPrivateHost('172.20.1.1'), isTrue);
      expect(askodoxRtspPrivateHost('8.8.8.8'), isFalse);
      expect(askodoxRtspPrivateHost('10.evil.com'), isFalse);
      expect(askodoxRtspPrivateHost('192.168.1.300'), isFalse);
      expect(askodoxRtspTypedHost('rtsp://admin:x@192.168.1.9:554/stream1'), '192.168.1.9');
      expect(askodoxRtspTypedHost('rtsp://192.168.1.9/live'), '192.168.1.9');
      expect(askodoxRtspTypedHost('rtsp://cam.example.com/live'), isNull);
      expect(askodoxRtspTypedHost('http://192.168.1.9/live'), isNull);
    });

    test('brand templates, small stream', () {
      String? u(AskodoxRtspBrand b, {int ch = 2}) =>
          askodoxEyesRtspUrl(b, '192.168.1.20', ch, user: 'admin', pass: 'p@ss&1');
      expect(u(AskodoxRtspBrand.xmeye),
          'rtsp://192.168.1.20:554/user=admin&password=p%40ss%261&channel=2&stream=1.sdp?real_stream');
      expect(u(AskodoxRtspBrand.hikvision), 'rtsp://192.168.1.20:554/Streaming/Channels/202');
      expect(u(AskodoxRtspBrand.dahua), 'rtsp://192.168.1.20:554/cam/realmonitor?channel=2&subtype=1');
      expect(u(AskodoxRtspBrand.cpplus), 'rtsp://192.168.1.20:554/cam/realmonitor?channel=2&subtype=1');
      expect(u(AskodoxRtspBrand.uniview), 'rtsp://192.168.1.20:554/unicast/c2/s1/live');
      expect(u(AskodoxRtspBrand.tapo), 'rtsp://192.168.1.20:554/stream2');
      expect(u(AskodoxRtspBrand.vigi), 'rtsp://192.168.1.20:554/stream2');
      expect(u(AskodoxRtspBrand.imou), 'rtsp://192.168.1.20:554/cam/realmonitor?channel=1&subtype=1');
      expect(u(AskodoxRtspBrand.ezviz), 'rtsp://192.168.1.20:554/h264/ch1/sub/av_stream');
      expect(askodoxEyesRtspUrl(AskodoxRtspBrand.hikvision, '1.2.3.4', 1), isNull);
      expect(
          askodoxEyesRtspUrl(AskodoxRtspBrand.generic, '', 1, typed: ' rtsp://192.168.1.7/live '), 'rtsp://192.168.1.7/live');
      expect(askodoxEyesRtspUrl(AskodoxRtspBrand.generic, '', 1, typed: 'rtsp://1.2.3.4/live'), isNull);
    });

    test('a source is kept and read back; an internet address is dropped', () {
      const s = AskodoxRtspSource(
          brand: AskodoxRtspBrand.xmeye, host: '192.168.1.20', user: 'admin', password: 'x', channels: [1, 2, 4]);
      final back = AskodoxRtspSource.fromJson(s.toJson())!;
      expect(back.brand, AskodoxRtspBrand.xmeye);
      expect(back.channels, [1, 2, 4]);
      expect(back.url(4), contains('channel=4'));
      expect(AskodoxRtspSource.fromJson({'brand': 'hikvision', 'host': '8.8.8.8'}), isNull);
      final typed = AskodoxRtspSource.fromJson({'brand': 'generic', 'typed': 'rtsp://10.0.0.4/ch1'})!;
      expect(typed.host, '10.0.0.4');
      expect(AskodoxRtspSource.list([s.toJson(), 'junk']).length, 1);
    });
  });

  test('the most important RTSP cameras stay open', () {
    expect(askodoxRtspKeep({1801: 2, 1802: 8, 1803: 6, 5: 9}, 1), {1802});
    expect(askodoxRtspKeep({1801: 2, 1802: 8, 1803: 6, 5: 9}, 2), {1802, 1803});
  });

  group('looks', () {
    const src = AskodoxRtspSource(brand: AskodoxRtspBrand.hikvision, host: '192.168.1.20', channels: [1, 2, 3]);

    test('a kept camera opens once, then gives grey grids', () async {
      final fake = _Fake();
      final hub = AskodoxEyesRtspHub([src], keep: {1801}, native: fake);
      expect(await hub.look(1801, 4, 2), isNull);
      expect(fake.opened['eyes-1801'], isTrue);
      expect(await hub.look(1801, 4, 2), isNull); // still opening
      fake.answers['eyes-1801'] = {'state': 'live', 'grey': Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])};
      expect(await hub.look(1801, 4, 2), [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('other cameras open one at a time and give one frame', () async {
      final fake = _Fake();
      var now = DateTime(2026, 12, 13, 10);
      final hub = AskodoxEyesRtspHub([src], native: fake, clock: () => now);
      expect(await hub.look(1802, 4, 2), isNull);
      expect(fake.opened.keys, ['eyes-1802']);
      // another camera asked while 1802 is opening: nothing new is opened
      expect(await hub.look(1803, 4, 2), isNull);
      expect(fake.opened.keys, ['eyes-1802']);
      // 1802's frame came: it is kept for its next turn, and 1803 opens
      fake.answers['eyes-1802'] = {'state': 'live', 'grey': Uint8List.fromList([9, 9])};
      expect(await hub.look(1803, 4, 2), isNull);
      expect(fake.opened.keys, ['eyes-1802', 'eyes-1803']);
      expect(await hub.look(1802, 4, 2), [9, 9]);
      // no key frame in 9 s: the turn goes on, that camera waits 30 s
      now = now.add(const Duration(seconds: 10));
      expect(await hub.look(1801, 4, 2), isNull);
      expect(fake.closed, ['eyes-1803']);
      expect(fake.opened.keys, contains('eyes-1801'));
      expect(hub.trouble(1803), AskodoxRtspTrouble.noAnswer);
    });

    test('a channel that was not kept at setup is never opened', () async {
      final fake = _Fake();
      final hub = AskodoxEyesRtspHub([src], native: fake);
      expect(await hub.look(1805, 4, 2), isNull);
      expect(fake.opened, isEmpty);
    });

    test('a wrong password stops that source after the first refusal', () async {
      final fake = _Fake();
      final hub = AskodoxEyesRtspHub([src], keep: {1801}, native: fake);
      await hub.look(1801, 4, 2);
      fake.answers['eyes-1801'] = {'state': 'auth'};
      expect(await hub.look(1801, 4, 2), isNull);
      expect(hub.trouble(1801), AskodoxRtspTrouble.wrongPassword);
      expect(hub.trouble(1802), AskodoxRtspTrouble.wrongPassword);
      fake.opened.clear();
      expect(await hub.look(1802, 4, 2), isNull);
      expect(fake.opened, isEmpty);
    });

    test('H.265 on a phone without its decoder is said once', () async {
      final fake = _Fake();
      final hub = AskodoxEyesRtspHub([src], keep: {1801}, native: fake);
      await hub.look(1801, 4, 2);
      fake.answers['eyes-1801'] = {'state': 'nohevc'};
      await hub.look(1801, 4, 2);
      expect(hub.trouble(1801), AskodoxRtspTrouble.noHevc);
      expect(askodoxRtspTroubleWords(AskodoxRtspTrouble.noHevc, 'te'), contains('H.264'));
    });

    test('an older app without the reader says it needs the new version', () async {
      final fake = _Fake()..missing = true;
      final hub = AskodoxEyesRtspHub([src], keep: {1801}, native: fake);
      expect(await hub.look(1801, 4, 2), isNull);
      expect(hub.needsNewVersion, isTrue);
      expect(hub.trouble(1801), AskodoxRtspTrouble.newVersion);
      expect(askodoxRtspTroubleWords(AskodoxRtspTrouble.newVersion, 'te'), 'ఈ camera కి కొత్త ASKODOX version కావాలి');
      final (pic, why) = await askodoxRtspPreview(src, 1, native: fake);
      expect(pic, isNull);
      expect(why, AskodoxRtspTrouble.newVersion);
    });

    test('sources send RTSP looks to the hub and note movement', () async {
      final fake = _Fake();
      final hub = AskodoxEyesRtspHub([src], keep: {1801}, native: fake);
      final sources = AskodoxEyesSources(rtsp: hub);
      expect(await sources.look(1801, 2, 2), isNull);
      fake.answers['eyes-1801'] = {'state': 'live', 'grey': Uint8List.fromList([0, 0, 0, 0])};
      expect(await sources.look(1801, 2, 2), [0, 0, 0, 0]);
      // RTSP cameras never fall through to the DVR
      expect(await sources.picture(1802), isNull);
    });
  });

  test('setup preview: a wrong password is told once', () async {
    final fake = _Fake();
    const src = AskodoxRtspSource(brand: AskodoxRtspBrand.tapo, host: '192.168.1.30');
    fake.answers['setup-192.168.1.30-1'] = {'state': 'auth'};
    final (pic, why) = await askodoxRtspPreview(src, 1, native: fake);
    expect(pic, isNull);
    expect(why, AskodoxRtspTrouble.wrongPassword);
    expect(fake.closed, ['setup-192.168.1.30-1']);
    fake.answers['setup-192.168.1.30-1'] = {'state': 'live', 'jpeg': Uint8List.fromList([0xff, 0xd8])};
    final (ok, none) = await askodoxRtspPreview(src, 1, native: fake);
    expect(ok, [0xff, 0xd8]);
    expect(none, AskodoxRtspTrouble.none);
  });

  test('the Wi-Fi scan finds port 554 and spots XMEye by 34567', () async {
    final open = {('192.168.1.20', 554), ('192.168.1.20', 34567), ('192.168.1.31', 554)};
    final found = await askodoxRtspScan('192.168.1.5',
        skip: {'192.168.1.31'}, probe: (h, p) async => open.contains((h, p)));
    expect(found.map((f) => f.host), ['192.168.1.20']);
    expect(found.single.guess, AskodoxRtspBrand.xmeye);
    expect(await askodoxRtspScan('8.8.8.8', probe: (h, p) async => true), isEmpty);
  });

  test('camera account help for Tapo and the safety code for Imou', () {
    expect(askodoxRtspAccountHelp(AskodoxRtspBrand.tapo, 'te'), contains('Camera account'));
    expect(askodoxRtspAccountHelp(AskodoxRtspBrand.ezviz, 'en'), contains('safety code'));
    expect(askodoxRtspAccountHelp(AskodoxRtspBrand.xmeye, 'en'), isNull);
    expect(askodoxRtspTroubleWords(AskodoxRtspTrouble.noAnswer, 'hi', brand: AskodoxRtspBrand.vigi), contains('VIGI'));
  });

  test('ONVIF GetStreamUri: only a private rtsp address is kept', () {
    String answer(String uri) => '<env:Envelope xmlns:env="http://www.w3.org/2003/05/soap-envelope" '
        'xmlns:trt="http://www.onvif.org/ver10/media/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema"><env:Body>'
        '<trt:GetStreamUriResponse><trt:MediaUri><tt:Uri>$uri</tt:Uri></trt:MediaUri></trt:GetStreamUriResponse>'
        '</env:Body></env:Envelope>';
    expect(askodoxOnvifStream(answer('rtsp://192.168.1.64:554/Streaming/Channels/102?transportmode=unicast&amp;profile=Profile_2')),
        'rtsp://192.168.1.64:554/Streaming/Channels/102?transportmode=unicast&profile=Profile_2');
    expect(askodoxOnvifStream(answer('rtsp://203.0.113.9/live')), isNull);
    expect(askodoxOnvifStream(answer('http://192.168.1.64/snap.jpg')), isNull);
    expect(askodoxOnvifStream('<x/>'), isNull);
  });

  test('a source with addresses from the device keeps them only on its own host', () {
    final src = AskodoxRtspSource.fromJson({
      'brand': 'generic',
      'host': '192.168.1.64',
      'channels': [1, 2],
      'uris': {'1': 'rtsp://192.168.1.64/ch1/sub', '2': 'rtsp://192.168.1.99/ch2/sub', '99': 'rtsp://192.168.1.64/x'},
    })!;
    expect(src.uris, {1: 'rtsp://192.168.1.64/ch1/sub'});
    expect(src.url(1), 'rtsp://192.168.1.64/ch1/sub');
    final back = AskodoxRtspSource.fromJson(src.toJson())!;
    expect(back.uris, src.uris);
    expect(back.withChannels([1]).url(1), 'rtsp://192.168.1.64/ch1/sub');
    const odd = AskodoxRtspSource(brand: AskodoxRtspBrand.generic, host: '192.168.1.64', uris: {1: 'rtsp://192.168.1.70/a'});
    expect(odd.url(1), isNull);
    expect(AskodoxRtspSource.fromJson({'brand': 'generic', 'host': '8.8.8.8', 'uris': {'1': 'rtsp://8.8.8.8/a'}}), isNull);
  });
}
