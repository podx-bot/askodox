import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/shop_cameras/shop_cameras_logic.dart';

void main() {
  test('snapshot address per DVR brand', () {
    expect(askodoxCamSnapshotUrl('hikvision', '192.168.1.64/', 2),
        'http://192.168.1.64/ISAPI/Streaming/channels/201/picture');
    expect(askodoxCamSnapshotUrl('cpplus', 'http://10.0.0.5', 3), 'http://10.0.0.5/cgi-bin/snapshot.cgi?channel=3');
    expect(askodoxCamSnapshotUrl('other', '1.2.3.4', 4, custom: 'http://1.2.3.4/snap/{n}.jpg'),
        'http://1.2.3.4/snap/4.jpg');
    expect(askodoxCamSnapshotUrl('other', '1.2.3.4', 4), '');
    expect(askodoxCamSnapshotUrl('hikvision', ' ', 1), '');
  });

  test('digest answer matches RFC 2617 example', () {
    final challenge = askodoxDigestChallenge(
        'Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"');
    expect(challenge['realm'], 'testrealm@host.com');
    final header = askodoxDigestHeader(
        challenge: challenge,
        user: 'Mufasa',
        password: 'Circle Of Life',
        method: 'GET',
        uri: '/dir/index.html',
        cnonce: '0a4f113b');
    expect(header, contains('response="6629fae49393a05397450978507c4ef1"'));
    expect(header, contains('qop=auth'));
    expect(askodoxDigestChallenge('Basic realm="x"'), isEmpty);
  });

  test('rack names are cleaned', () {
    expect(askodoxCamRackNames('Rice, oil ,rice,, Biscuits'), ['Rice', 'oil', 'Biscuits']);
  });

  test('today lines say only what was read', () {
    expect(askodoxCamTodayLines(const {}, false), isEmpty);
    final lines = askodoxCamTodayLines(const {
      'busy_hour': 16,
      'peak_people': 9,
      'bills': 40,
      'rack_empty_times': {'Biscuits': 2},
      'counter_unstaffed_times': 1,
    }, false);
    expect(lines, [
      'Busiest: 4 PM (9 people at once)',
      'Bills: 40',
      'Biscuits: looked empty 2 time(s)',
      'Counter with nobody at it: 1 time(s)'
    ]);
    expect(askodoxCamHour(9, true), 'ఉదయం 9');
  });

  test('camera json round trip', () {
    final cam = AskodoxShopCam.fromJson({
      'cam_no': 2,
      'name': 'Racks',
      'role': 'rack',
      'racks': ['Rice']
    });
    expect(cam!.toJson(), {
      'cam_no': 2,
      'name': 'Racks',
      'role': 'rack',
      'racks': ['Rice'],
      'areas': <String, List<double>>{}
    });
    expect(AskodoxShopCam.fromJson({'cam_no': 0}), isNull);
    expect(AskodoxShopCam.fromJson({'cam_no': 1, 'role': 'x'})!.role, 'other');
  });

  test('motion: send only when the scene moved, else a slow still-the-same picture', () {
    final a = List<int>.filled(askodoxMotionW * askodoxMotionH, 100);
    final flicker = [...a]..[0] = 160;
    final moved = [...a];
    for (var i = 0; i < 40; i++) {
      moved[i] = 200;
    }
    expect(askodoxMotionScore(a, a), 0);
    expect(askodoxMotionScore(a, flicker) < askodoxMotionThreshold, isTrue);
    expect(askodoxMotionScore(a, moved) >= askodoxMotionThreshold, isTrue);
    expect(askodoxMotionScore(a, const [1, 2]), 1);
    expect(askodoxMotionSendReason(score: 0, minutesSinceSent: null, everyMin: 15), 'timer');
    expect(askodoxMotionSendReason(score: 0.3, minutesSinceSent: 1, everyMin: 15), isNull);
    expect(askodoxMotionSendReason(score: 0.3, minutesSinceSent: 2, everyMin: 15), 'motion');
    expect(askodoxMotionSendReason(score: 0.01, minutesSinceSent: 29, everyMin: 15), isNull);
    expect(askodoxMotionSendReason(score: 0.01, minutesSinceSent: 30, everyMin: 15), 'timer');
  });

  test('slice 4: new camera places and the second look', () {
    expect(askodoxCamRoles, containsAll(['gate', 'kitchen', 'store_room']));
    expect(askodoxCamRoleName('store_room', true), 'స్టోర్ రూమ్ / గోడౌన్');
    final now = DateTime(2026, 12, 18, 11);
    expect(askodoxRelookDue(null, now), isFalse);
    expect(askodoxRelookDue(now.add(const Duration(seconds: 30)), now), isFalse);
    expect(askodoxRelookDue(now, now), isTrue);
  });

  test('rack areas: boxes are cleaned, kept only for named racks, and found racks keep their order', () {
    expect(askodoxCamBox([0.6, 0.5, 0.1, 0.1]), [0.1, 0.1, 0.6, 0.5]);
    expect(askodoxCamBox([0.2, 0.2, 0.21, 0.9]), isNull, reason: 'too thin to be a rack');
    expect(askodoxCamBox([-1, 0, 2, '0.5']), [0.0, 0.0, 1.0, 0.5]);
    expect(askodoxCamBox(const [1, 2]), isNull);
    final cam = AskodoxShopCam.fromJson({
      'cam_no': 3,
      'role': 'rack',
      'racks': ['Rice', 'Oil'],
      'areas': {
        'Rice': [0, 0.5, 0.5, 1],
        'Ghost': [0, 0, 1, 1],
      },
    })!;
    expect(cam.areas, {
      'Rice': [0.0, 0.5, 0.5, 1.0]
    });
    expect(
        askodoxCamFoundAreas([
          {
            'name': 'Biscuits',
            'box': [0.5, 0, 1, 0.5]
          },
          {
            'name': 'biscuits',
            'box': [0, 0, 1, 1]
          },
          {
            'name': 'Rice',
            'box': [0, 0.5, 0.5, 1]
          },
          {
            'name': '',
            'box': [0, 0, 1, 1]
          },
        ]).keys,
        ['Biscuits', 'Rice']);
  });

  test('no picture leaves the phone unless its faces were blurred', () async {
    expect(await askodoxCamSafePicture([1, 2, 3], (p) async => [9]), [9], reason: 'the blurred copy, never the original');
    expect(await askodoxCamSafePicture([1, 2, 3], (p) async => null), isNull);
    expect(await askodoxCamSafePicture([1, 2, 3], (p) async => throw StateError('no face check')), isNull);
    expect(await askodoxCamSafePicture(const [], (p) async => [9]), isNull);
  });
}
