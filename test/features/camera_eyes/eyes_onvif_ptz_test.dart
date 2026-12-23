import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_onvif.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/shop_cameras/shop_cameras_logic.dart';

// Camera eyes phase 3 E (docs/designs/camera-eyes-3): IP cameras' own movement events and cameras that turn (PTZ).
// Answers below are shaped like real ones (Hikvision-style tt/tev/wsnt prefixes, a Dahua-style MotionAlarm, a camera
// that does not say which channel). Made-up addresses and data only.

String _soap(String body) => '<?xml version="1.0" encoding="UTF-8"?>'
    '<env:Envelope xmlns:env="http://www.w3.org/2003/05/soap-envelope" xmlns:tt="http://www.onvif.org/ver10/schema" '
    'xmlns:tev="http://www.onvif.org/ver10/events/wsdl" xmlns:wsnt="http://docs.oasis-open.org/wsn/b-2" '
    'xmlns:tptz="http://www.onvif.org/ver20/ptz/wsdl" xmlns:wsa5="http://www.w3.org/2005/08/addressing">'
    '<env:Body>$body</env:Body></env:Envelope>';

const _time = '<tds:GetSystemDateAndTimeResponse xmlns:tds="http://www.onvif.org/ver10/device/wsdl">'
    '<tds:SystemDateAndTime><tt:UTCDateTime><tt:Time><tt:Hour>6</tt:Hour><tt:Minute>10</tt:Minute>'
    '<tt:Second>5</tt:Second></tt:Time><tt:Date><tt:Year>2026</tt:Year><tt:Month>12</tt:Month><tt:Day>13</tt:Day>'
    '</tt:Date></tt:UTCDateTime></tds:SystemDateAndTime></tds:GetSystemDateAndTimeResponse>';

String _msg(String topic, Map<String, String> source, Map<String, String> data) =>
    '<wsnt:NotificationMessage><wsnt:Topic Dialect="http://www.onvif.org/ver10/tev/topicExpression/ConcreteSet">'
    '$topic</wsnt:Topic><wsnt:Message><tt:Message UtcTime="2026-12-13T06:10:05Z" PropertyOperation="Changed">'
    '<tt:Source>${[for (final e in source.entries) '<tt:SimpleItem Name="${e.key}" Value="${e.value}"/>'].join()}'
    '</tt:Source><tt:Data>${[for (final e in data.entries) '<tt:SimpleItem Name="${e.key}" Value="${e.value}"/>'].join()}'
    '</tt:Data></tt:Message></wsnt:Message></wsnt:NotificationMessage>';

String _pull(List<String> msgs) => _soap('<tev:PullMessagesResponse><tev:CurrentTime>2026-12-13T06:10:05Z'
    '</tev:CurrentTime><tev:TerminationTime>2026-12-13T06:20:05Z</tev:TerminationTime>${msgs.join()}'
    '</tev:PullMessagesResponse>');

const _chans = {1: ('Profile_1', 'VideoSource_1', 'VSC_1'), 2: ('Profile_201', 'VideoSource_2', 'VSC_2')};

String _action(http.Request r) =>
    RegExp(r'action="([^"]+)"').firstMatch(r.headers['Content-Type'] ?? '')?.group(1)?.split('/').last ?? '';

void main() {
  group('events: reading', () {
    test('motion topics from different brands; "false" ignored; the channel from its source tokens', () {
      final xml = _pull([
        _msg('tns1:RuleEngine/CellMotionDetector/Motion', {'VideoSourceConfigurationToken': 'VSC_1'}, {'IsMotion': 'true'}),
        _msg('tns1:RuleEngine/CellMotionDetector/Motion', {'VideoSourceConfigurationToken': 'VSC_2'}, {'IsMotion': 'false'}),
        _msg('tns1:VideoSource/MotionAlarm', {'Source': 'VideoSource_2'}, {'State': 'true'}),
        _msg('tns1:Device/Trigger/DigitalInput', {'InputToken': 'DI_1'}, {'LogicalState': 'true'}),
      ]);
      final tokens = askodoxOnvifMotion(xml);
      expect(tokens, {'VSC_1', 'VideoSource_2'});
      expect(askodoxOnvifMotionChannels(tokens, _chans), {1, 2});
      // a line crossing on channel 2 only
      expect(
          askodoxOnvifMotionChannels(
              askodoxOnvifMotion(_pull([_msg('tns1:RuleEngine/LineDetector/Crossed', {'VideoSourceConfigurationToken': 'VSC_2'}, {'ObjectId': '7'})])),
              _chans),
          {2});
      // a camera that does not say which channel: every channel of that device
      expect(
          askodoxOnvifMotionChannels(
              askodoxOnvifMotion(_pull([_msg('tns1:RuleEngine/FieldDetector/ObjectsInside', {}, {'IsInside': 'true'})])),
              _chans),
          {1, 2});
      expect(askodoxOnvifMotion('<html>busy</html>'), isEmpty);
    });

    test('service and pull point addresses: private networks only', () {
      const caps = '<tds:Capabilities><tt:Events><tt:XAddr>http://192.168.1.64/onvif/Events</tt:XAddr></tt:Events>'
          '<tt:PTZ><tt:XAddr>http://203.0.113.9/onvif/PTZ</tt:XAddr></tt:PTZ></tds:Capabilities>';
      expect(askodoxOnvifXAddr(caps, 'Events'), 'http://192.168.1.64/onvif/Events');
      expect(askodoxOnvifXAddr(caps, 'PTZ'), isNull);
      expect(
          askodoxOnvifSubscription(_soap('<tev:CreatePullPointSubscriptionResponse><tev:SubscriptionReference>'
              '<wsa5:Address>http://192.168.1.64/onvif/Subscription?Idx=3&amp;a=1</wsa5:Address>'
              '</tev:SubscriptionReference></tev:CreatePullPointSubscriptionResponse>')),
          'http://192.168.1.64/onvif/Subscription?Idx=3&a=1');
      expect(
          askodoxOnvifSubscription(_soap('<tev:SubscriptionReference><wsa5:Address>http://8.8.8.8/x</wsa5:Address>'
              '</tev:SubscriptionReference>')),
          isNull);
    });

    test('a kept device: event / PTZ addresses and channel tokens round trip; an older save is read again', () {
      const s = AskodoxOnvifSource(
          service: 'http://192.168.1.64/onvif/device_service',
          user: 'admin',
          password: 'pw',
          uris: {1: ('http://192.168.1.64/s1', 'http://192.168.1.64/m1')},
          events: 'http://192.168.1.64/onvif/Events',
          ptz: 'http://192.168.1.64/onvif/PTZ',
          chans: _chans);
      final back = AskodoxOnvifSource.fromJson(s.toJson())!;
      expect(back.events, s.events);
      expect(back.ptz, s.ptz);
      expect(back.chans, _chans);
      expect(back.needsDetails, isFalse);
      final old = AskodoxOnvifSource.fromJson({
        'service': s.service,
        'user': 'admin',
        'password': 'pw',
        'uris': {'1': ['http://192.168.1.64/s1', 'http://192.168.1.64/m1']},
      })!;
      expect(old.needsDetails, isTrue);
      // a camera's saved place travels with it; only IP cameras keep one
      expect(AskodoxEyesCam.fromJson(const AskodoxEyesCam(no: 1001, ptz: 'P9').toJson())!.ptz, 'P9');
      expect(AskodoxEyesCam.fromJson({...const AskodoxEyesCam(no: 3).toJson(), 'ptz': 'P9'})!.ptz, '');
    });
  });

  group('events: the pull loop', () {
    test('pull point, motion -> channel, stop lets the pull point go', () async {
      final asked = <String>[];
      final bodies = <String>[];
      late AskodoxOnvifEvents ev;
      final seen = <int>[];
      final client = MockClient((r) async {
        final a = _action(r);
        asked.add(a);
        bodies.add(r.body);
        return http.Response(
            switch (a) {
              'GetSystemDateAndTime' => _soap(_time),
              'CreatePullPointSubscriptionRequest' => _soap('<tev:CreatePullPointSubscriptionResponse>'
                  '<tev:SubscriptionReference><wsa5:Address>http://192.168.1.64/onvif/Subscription?Idx=3</wsa5:Address>'
                  '</tev:SubscriptionReference></tev:CreatePullPointSubscriptionResponse>'),
              'PullMessagesRequest' => _pull([
                  _msg('tns1:RuleEngine/CellMotionDetector/Motion', {'VideoSourceConfigurationToken': 'VSC_2'},
                      {'IsMotion': 'true'})
                ]),
              _ => _soap(''),
            },
            200);
      });
      ev = AskodoxOnvifEvents(
        client: AskodoxOnvifClient(
            service: 'http://192.168.1.64/onvif/device_service',
            user: 'admin',
            password: 'pw',
            client: client,
            reclockOnce: true),
        address: 'http://192.168.1.64/onvif/Events',
        chans: _chans,
        onMotion: (ch) {
          seen.add(ch);
          ev.stop();
        },
        pause: (_) async {},
      );
      await ev.run();
      expect(seen, [2]);
      expect(asked, ['GetSystemDateAndTime', 'CreatePullPointSubscriptionRequest', 'PullMessagesRequest',
          'UnsubscribeRequest']);
      // the events service is asked with WS-Addressing and the password digest, never the password itself
      expect(bodies[1], contains('<wsa:To>http://192.168.1.64/onvif/Events</wsa:To>'));
      expect(bodies[2], contains('<wsa:To>http://192.168.1.64/onvif/Subscription?Idx=3</wsa:To>'));
      expect(bodies.join(), isNot(contains('>pw<')));
    });

    test('a refusal: the clock is read again and ONE more try; refused again -> events off for this run', () async {
      var signed = 0, clocks = 0;
      final client = MockClient((r) async {
        if (_action(r) == 'GetSystemDateAndTime') {
          clocks++;
          return http.Response(_soap(_time), 200);
        }
        signed++;
        return http.Response(
            _soap('<env:Fault><env:Code><env:Subcode><env:Value>ter:NotAuthorized</env:Value></env:Subcode></env:Code>'
                '</env:Fault>'),
            400);
      });
      final onvif = AskodoxOnvifClient(
          service: 'http://192.168.1.64/onvif/device_service',
          user: 'admin',
          password: 'pw',
          client: client,
          reclockOnce: true);
      final ev = AskodoxOnvifEvents(
          client: onvif, address: 'http://192.168.1.64/onvif/Events', chans: _chans, onMotion: (_) {}, pause: (_) async {});
      await ev.run();
      expect(ev.off, isTrue);
      expect(signed, 2);
      expect(clocks, 2);
    });

    test('no answer: a pause that doubles up to 5 minutes, then it tries again', () async {
      final pauses = <Duration>[];
      late AskodoxOnvifEvents ev;
      final client = MockClient((r) async =>
          _action(r) == 'GetSystemDateAndTime' ? http.Response(_soap(_time), 200) : http.Response('', 503));
      ev = AskodoxOnvifEvents(
        client: AskodoxOnvifClient(
            service: 'http://192.168.1.64/onvif/device_service', user: 'a', password: 'b', client: client),
        address: 'http://192.168.1.64/onvif/Events',
        chans: _chans,
        onMotion: (_) {},
        pause: (d) async {
          pauses.add(d);
          if (pauses.length == 6) ev.stop();
        },
      );
      await ev.run();
      expect(pauses.map((d) => d.inSeconds), [30, 60, 120, 240, 300, 300]);
    });
  });

  group('PTZ', () {
    test('turns? keep this place (the old ASKODOX place reused), and back to it', () async {
      final asked = <String>[];
      final bodies = <String>[];
      final client = MockClient((r) async {
        final a = _action(r);
        asked.add(a);
        bodies.add(r.body);
        return http.Response(
            switch (a) {
              'GetNodes' => _soap('<tptz:GetNodesResponse><tptz:PTZNode token="PTZNODE_1"><tt:Name>PTZ</tt:Name>'
                  '</tptz:PTZNode></tptz:GetNodesResponse>'),
              'GetPresets' => _soap('<tptz:GetPresetsResponse><tptz:Preset token="1"><tt:Name>Gate</tt:Name></tptz:Preset>'
                  '<tptz:Preset token="7"><tt:Name>ASKODOX</tt:Name></tptz:Preset></tptz:GetPresetsResponse>'),
              'SetPreset' => _soap('<tptz:SetPresetResponse><tptz:PresetToken>7</tptz:PresetToken></tptz:SetPresetResponse>'),
              'GotoPreset' => _soap('<tptz:GotoPresetResponse/>'),
              _ => _soap(_time),
            },
            200);
      });
      final ptz = AskodoxOnvifPtz(
          client: AskodoxOnvifClient(
              service: 'http://192.168.1.64/onvif/device_service', user: 'admin', password: 'pw', client: client),
          address: 'http://192.168.1.64/onvif/PTZ',
          profile: 'Profile_1');
      expect(await ptz.moves(), isTrue);
      expect(await ptz.keepHere(), '7');
      expect(bodies.last, contains('<tptz:PresetName>ASKODOX</tptz:PresetName>'));
      expect(bodies.last, contains('<tptz:PresetToken>7</tptz:PresetToken>'));
      expect(await ptz.goHome('7'), isTrue);
      expect(bodies.last, contains('<tptz:ProfileToken>Profile_1</tptz:ProfileToken>'));
      expect(asked, ['GetNodes', 'GetPresets', 'SetPreset', 'GotoPreset']);
      expect(askodoxOnvifPresets(_soap('<tptz:Preset token="3"><tt:Name>A</tt:Name></tptz:Preset>')), {'A': '3'});
    });

    test('a camera that does not turn', () async {
      final ptz = AskodoxOnvifPtz(
          client: AskodoxOnvifClient(
              service: 'http://192.168.1.64/onvif/device_service',
              user: 'admin',
              password: 'pw',
              client: MockClient((r) async => http.Response(_soap('<tptz:GetNodesResponse/>'), 200))),
          address: 'http://192.168.1.64/onvif/PTZ',
          profile: 'Profile_1');
      expect(await ptz.moves(), isFalse);
    });

    test('"turned away" = most of the picture changed, not a change of light, not the dark', () {
      // a shop wall: brighter to the right; turned, the camera sees it the other way round
      final view = [for (var i = 0; i < 64; i++) 40.0 + (i % 32) * 4];
      final away = [for (var i = 0; i < 64; i++) 40 + (31 - i % 32) * 4];
      expect(askodoxEyesTurned(view, away), isTrue);
      expect(askodoxEyesTurned(view, [for (final v in view) (v * 2).round()]), isFalse); // lights on: same view
      expect(askodoxEyesTurned(view, [for (var i = 0; i < 64; i++) i < 16 ? 250 : view[i].round()]), isFalse); // a person
      expect(askodoxEyesTurned(List<double>.filled(64, 3), away), isFalse); // dark
      expect(askodoxEyesTurned(view, const [1, 2]), isFalse);
    });
  });

  group('runner', () {
    final key = askodoxEyesNewKey();

    test('a camera turned away for 10 s in daylight is turned back; twice -> the run card may ask', () async {
      var now = DateTime(2026, 12, 13, 4, 10); // 9:40 AM IST
      final home = <int>[];
      final notes = <String>[];
      AskodoxEyesPhone? saved;
      final flat = [for (var i = 0; i < askodoxEyesGridW * askodoxEyesGridH; i++) 40 + (i % askodoxEyesGridW) * 4];
      final turned = [
        for (var i = 0; i < flat.length; i++) 40 + (askodoxEyesGridW - 1 - i % askodoxEyesGridW) * 4
      ];
      var view = flat;
      final runner = AskodoxEyesRunner(
        businessId: 'B1',
        phone: const AskodoxEyesPhone(
            secret: 's', practiceDone: '2026-12-01', cams: [
              AskodoxEyesCam(no: 1001, line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5), night: false, ptz: '7')
            ]),
        keyB64: key,
        nightFrom: '22:00',
        nightTo: '06:00',
        clock: () => now,
        onNote: (te, en) => notes.add(en),
        io: AskodoxEyesRunnerIo(
          picture: (cam, {bool sub = true}) async => [1, 2, 3],
          grey: (jpeg, w, h) async => w == askodoxEyesGridW ? view : List<int>.filled(w * h, 80),
          readDisplay: (jpeg, box, decimals) async => null,
          crop: (jpeg, box) => 'abc',
          ask: (b64, decimals) async => null,
          putBox: (box, {bool news = false, String? hint}) async => true,
          alert: (name) async {},
          alive: (from, to) async => null,
          savePhone: (p) async => saved = p,
          ptzHome: (cam) async {
            home.add(cam);
            view = flat; // the camera is back at its place
            return true;
          },
        ),
      );
      Future<void> run(Duration d) async {
        final end = now.add(d);
        while (now.isBefore(end)) {
          await runner.tick();
          now = now.add(const Duration(milliseconds: 600));
        }
      }

      await run(const Duration(seconds: 5)); // learns its place
      view = turned;
      await run(const Duration(seconds: 6));
      expect(home, isEmpty); // not yet 10 s
      await run(const Duration(seconds: 6));
      expect(home, [1001]);
      expect(notes.last, contains('turned it back'));
      expect(runner.ptzAsks, isEmpty);

      await run(const Duration(seconds: 12)); // settles, learns again
      view = turned;
      await run(const Duration(seconds: 12));
      expect(home, [1001, 1001]);
      expect(runner.ptzAsks.map((c) => c.no), [1001]);
      await runner.ptzAnswer(1001, 'stop');
      expect(runner.ptzAsks, isEmpty);
      expect(saved!.cams.single.ptz, '');

      view = turned;
      await run(const Duration(seconds: 15));
      expect(home.length, 2); // stopped: not turned back any more
    });

    test('at night an IP camera that reports movement is looked at at once, not after its 5 s turn', () async {
      var now = DateTime(2026, 12, 13, 18, 0); // 11:30 PM IST
      DateTime? event;
      var nightLooks = 0;
      final runner = AskodoxEyesRunner(
        businessId: 'B1',
        phone: const AskodoxEyesPhone(
            secret: 's', practiceDone: '2026-12-01', cams: [AskodoxEyesCam(no: 1001, place: 'door', night: true)]),
        keyB64: key,
        nightFrom: '22:00',
        nightTo: '06:00',
        clock: () => now,
        io: AskodoxEyesRunnerIo(
          picture: (cam, {bool sub = true}) async => [1, 2, 3],
          grey: (jpeg, w, h) async {
            if (w == askodoxMotionW) nightLooks++;
            return List<int>.filled(w * h, 60);
          },
          readDisplay: (jpeg, box, decimals) async => null,
          crop: (jpeg, box) => 'abc',
          ask: (b64, decimals) async => null,
          putBox: (box, {bool news = false, String? hint}) async => true,
          alert: (name) async {},
          alive: (from, to) async => null,
          savePhone: (p) async {},
          motionAt: (cam) => cam == 1001 ? event : null,
        ),
      );
      await runner.tick();
      expect(nightLooks, 1);
      now = now.add(const Duration(milliseconds: 600));
      await runner.tick();
      expect(nightLooks, 1); // its turn is in 5 s
      now = now.add(const Duration(milliseconds: 600));
      event = now; // the camera says "movement"
      await runner.tick();
      expect(nightLooks, 2);
      now = now.add(const Duration(milliseconds: 600));
      await runner.tick();
      expect(nightLooks, 2); // the same event is not looked at twice
    });
  });
}
