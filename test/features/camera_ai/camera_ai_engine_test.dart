import 'dart:io';

import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_frames.dart';
import 'package:podx/features/camera_ai/ai_vision.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

// Golden numbers came from the real EfficientDet-Lite0 model run in Python on a test picture with one person in the
// box x 0.625..0.781, y 0.469..0.781 (stretched into the square). Anchors are (cy, cx, h, w).
const _rows = [
  [8540, 0, 0.34375, 0.17213, 0.03825, 0.49725, 0.11475],
  [8900, 0, 0.45312, 0.03825, 0.03825, 0.42075, 0.11475],
  [9260, 0, 0.52344, -0.13388, 0.03825, 0.47813, 0.11475],
  [9620, 0, 0.54688, -0.2295, 0.03825, 0.49725, 0.09563],
  [9980, 0, 0.30078, -0.306, 0.01913, 0.42075, 0.03825],
  [16508, 0, 0.67969, 0.2295, -0.11475, 0.28688, -0.0765],
  [16511, 0, 0.63672, 0.153, -0.0765, 0.03825, -0.34425],
  [16688, 0, 0.81641, -0.01913, -0.11475, 0.28688, -0.09563],
  [16691, 0, 0.85547, -0.01913, -0.09563, 0.05738, -0.36338],
  [16694, 0, 0.32031, 0.0, -0.0765, -0.153, -0.51638],
  [16868, 0, 0.54688, -0.24863, -0.05738, 0.32513, -0.0765],
  [16871, 0, 0.5, -0.19125, -0.03825, 0.0765, -0.306],
];
const _boxes = [
  [0.65385, 0.44159, 0.77974, 0.8107],
  [0.65385, 0.45012, 0.77974, 0.79205],
  [0.65385, 0.42639, 0.77974, 0.7885],
  [0.65504, 0.42642, 0.77855, 0.79553],
  [0.65634, 0.44784, 0.77296, 0.78977],
  [0.64327, 0.4515, 0.77427, 0.82832],
  [0.64823, 0.4444, 0.77451, 0.81465],
  [0.64451, 0.43118, 0.77303, 0.808],
  [0.64602, 0.42948, 0.76991, 0.80689],
  [0.64085, 0.43236, 0.7748, 0.81764],
  [0.65138, 0.40892, 0.78239, 0.80043],
  [0.65258, 0.4145, 0.78379, 0.79919],
];
const _anchors = {
  0: [0.0125, 0.0125, 0.1, 0.1],
  1: [0.0125, 0.0125, 0.070711, 0.141421],
  8: [0.0125, 0.0125, 0.224492, 0.112246],
  9: [0.0125, 0.0375, 0.1, 0.1],
  14399: [0.9875, 0.9875, 0.224492, 0.112246],
  14400: [0.025, 0.025, 0.2, 0.2],
  19205: [1.0, 1.0, 3.591879, 1.795939],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('anchors: 19206 of them, same order and size as the model was trained with', () {
    final a = askodoxAiAnchors();
    expect(a.length, askodoxAiAnchorCount);
    _anchors.forEach((i, want) {
      final got = a[i];
      expect([got.cy, got.cx, got.h, got.w], [for (final v in want) closeTo(v, 1e-5)], reason: 'anchor $i');
    });
  });

  test('decode: the model rows give the person box the Python decoder gave', () {
    for (var i = 0; i < _rows.length; i++) {
      final things = askodoxAiDecode([_rows[i]], minScore: 0.3);
      expect(things, hasLength(1));
      final t = things.single;
      expect(t.label, 'person');
      expect([t.l, t.t, t.r, t.b], [for (final v in _boxes[i]) closeTo(v, 1e-3)], reason: 'row $i');
    }
  });

  test('decode: overlapping person boxes merge into one, inside the true box', () {
    final things = askodoxAiDecode(_rows, minScore: 0.3);
    expect(things.where((t) => t.label == 'person'), hasLength(1));
    final t = things.first;
    expect(t.score, closeTo(0.85547, 1e-4));
    expect(t.cx, inInclusiveRange(0.625, 0.781));
    expect(t.cy, inInclusiveRange(0.469, 0.781));
  });

  test('decode: low scores, unused labels, broken rows and out-of-range anchors are dropped', () {
    expect(askodoxAiDecode(_rows, minScore: 0.9), isEmpty);
    expect(askodoxAiDecode([[8540, 11, 0.9, 0, 0, 0, 0]]), isEmpty); // label 11 is unused ('???')
    expect(askodoxAiDecode([[8540, 0, 0.9]]), isEmpty);
    expect(askodoxAiDecode(['x', null, [99999, 0, 0.9, 0, 0, 0, 0]]), isEmpty);
    expect(askodoxAiDecode([[8540, 0, 'a', 0, 0, 0, 0]]), isEmpty);
  });

  test('decode: different labels on the same spot both stay', () {
    final cow = [..._rows[7]]..[1] = 20;
    final things = askodoxAiDecode([_rows[7], cow]);
    expect(things.map((t) => t.label).toSet(), {'person', 'cow'});
  });

  test('labels: 90 COCO labels, the farm and road ones where the model puts them', () {
    expect(askodoxAiLabels, hasLength(90));
    expect(askodoxAiLabel(0), 'person');
    expect(askodoxAiLabel(2), 'car');
    expect(askodoxAiLabel(12), 'stop sign');
    expect(askodoxAiLabel(19), 'sheep');
    expect(askodoxAiLabel(20), 'cow');
    expect(askodoxAiLabel(11), '');
    expect(askodoxAiLabel(-1), '');
    expect(askodoxAiLabel(500), '');
  });

  test('letterbox: a wide picture sits in the middle band, and boxes come back in picture shares', () {
    final box = AskodoxAiLetterbox.fit(640, 320); // half height
    expect(box.scaleY, 0.5);
    expect(box.padY, 0.25);
    expect(box.y(0.25), 0);
    expect(box.y(0.75), 1);
    expect(box.y(0.5), 0.5);
    expect(box.y(0.1), 0); // in the black band
    expect(box.x(0.3), closeTo(0.3, 1e-9));
    final tall = AskodoxAiLetterbox.fit(240, 480);
    expect(tall.padX, 0.25);
    expect(AskodoxAiLetterbox.fit(0, 10), same(AskodoxAiLetterbox.stretch));
  });

  test('thing: tallness tells standing from lying in the picture\'s own shape', () {
    const t = AskodoxAiThing('cow', 0.9, 0.1, 0.1, 0.3, 0.5); // 0.2 wide, 0.4 tall in shares
    expect(t.tallness(1), closeTo(2, 1e-9));
    expect(t.tallness(2), closeTo(1, 1e-9)); // in a 2:1 picture the same shares are square
    expect(t.iou(t), closeTo(1, 1e-9));
    expect(t.iou(const AskodoxAiThing('cow', 0.9, 0.5, 0.5, 0.6, 0.6)), 0);
  });

  group('frames', () {
    AskodoxAiYuv grey(int w, int h, int value, {int rotate = 0}) => AskodoxAiYuv(
        Uint8List(w * h)..fillRange(0, w * h, value),
        Uint8List(w * h ~/ 4)..fillRange(0, w * h ~/ 4, 128),
        Uint8List(w * h ~/ 4)..fillRange(0, w * h ~/ 4, 128),
        w, h, w, w ~/ 2, 1,
        rotate: rotate);

    int px(AskodoxAiSquare s, int x, int y) => s.rgb[(y * askodoxAiSide + x) * 3];

    test('a wide grey frame fills the middle band and leaves black bars', () {
      final s = askodoxAiYuvSquare(grey(64, 32, 200));
      expect(s.rgb.length, askodoxAiSide * askodoxAiSide * 3);
      expect(s.aspect, 2);
      expect(px(s, 160, 160), greaterThan(150));
      expect(px(s, 160, 10), 0);
      expect(px(s, 160, 310), 0);
    });

    test('a sensor frame turned 90 degrees becomes upright (tall)', () {
      final f = grey(64, 32, 200, rotate: 90);
      final y = f.y;
      for (var x = 0; x < 64; x++) {
        y[x] = 10; // the sensor's top row: after a 90 turn it is the upright picture's right column
      }
      final s = askodoxAiYuvSquare(f);
      expect(s.aspect, 0.5);
      expect(px(s, 10, 160), 0); // side bar
      expect(px(s, 238, 160), lessThan(60)); // right edge of the picture is dark
      expect(px(s, 160, 160), greaterThan(150));
    });

    test('a still picture is letterboxed the same way', () {
      final picture = img.Image(width: 40, height: 80)..clear(img.ColorRgb8(250, 0, 0));
      final s = askodoxAiImageSquare(picture);
      expect(s.aspect, 0.5);
      expect(px(s, 160, 160), greaterThan(200));
      expect(px(s, 5, 160), 0);
      expect(askodoxAiBytesSquare(Uint8List.fromList([1, 2, 3])), isNull);
      expect(askodoxAiBytesSquare(img.encodePng(picture)), isNotNull);
    });
  });

  group('vision', () {
    const channel = MethodChannel('test/vision');
    final calls = <MethodCall>[];
    late Directory dir;

    setUp(() {
      calls.clear();
      dir = Directory.systemTemp.createTempSync('askodox_models');
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      dir.deleteSync(recursive: true);
    });

    void answer(Object? Function(MethodCall call) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return handler(call);
      });
    }

    test('an app without the native part says old_app and never downloads', () async {
      var fetched = 0;
      final v = AskodoxAiVision(channel: channel, folder: () async => dir, fetch: (_) async {
        fetched++;
        return null;
      });
      expect(await v.ready(AskodoxAiKind.detect), AskodoxAiProblem.oldApp);
      expect(fetched, 0);
      expect(await v.listenStart(), AskodoxAiProblem.oldApp);
      expect(await v.detect(AskodoxAiSquare(Uint8List(3), AskodoxAiLetterbox.stretch, 1)), isNull);
    });

    test('a file that does not match the pinned sha256 is refused and not kept', () async {
      answer((c) => c.method == 'runtime' ? 'ok' : {'ok': true});
      final v = AskodoxAiVision(
          channel: channel,
          folder: () async => dir,
          fetch: (_) async => Uint8List(askodoxAiModels[AskodoxAiKind.sound]!.bytes)); // right size, wrong bytes
      expect(await v.ready(AskodoxAiKind.sound), AskodoxAiProblem.download);
      expect(dir.listSync(), isEmpty);
      expect(calls.map((c) => c.method), ['runtime']);
    });

    test('a model already on the phone loads without a download; detect decodes the rows', () async {
      final model = askodoxAiModels[AskodoxAiKind.detect]!;
      File('${dir.path}/${model.name}').writeAsBytesSync(Uint8List(model.bytes));
      answer((c) => switch (c.method) {
            'runtime' => 'ok',
            'load' => {'ok': true},
            'detect' => {'ok': true, 'rows': _rows, 'ms': 42},
            _ => null,
          });
      final v = AskodoxAiVision(channel: channel, folder: () async => dir, fetch: (_) async => fail('no download'));
      expect(await v.ready(AskodoxAiKind.detect), isNull);
      expect(v.loaded(AskodoxAiKind.detect), isTrue);
      expect(calls[1].arguments, {'kind': 'detect', 'path': '${dir.path}/${model.name}'});
      final look = await v.detect(AskodoxAiSquare(Uint8List(3), AskodoxAiLetterbox.stretch, 1));
      expect(look!.ms, 42);
      expect(look.things.single.label, 'person');
    });

    test('a busy model skips the look; sounds come back by class index', () async {
      final model = askodoxAiModels[AskodoxAiKind.sound]!;
      File('${dir.path}/${model.name}').writeAsBytesSync(Uint8List(model.bytes));
      answer((c) => switch (c.method) {
            'runtime' => 'ok',
            'load' => {'ok': true},
            'listenStart' => 'permission',
            'hear' => {'ok': true, 'scores': {'20': 0.8, '11': 0.1}, 'rms': 0.3},
            _ => null,
          });
      final v = AskodoxAiVision(channel: channel, folder: () async => dir);
      expect(await v.ready(AskodoxAiKind.sound), isNull);
      expect(await v.listenStart(), AskodoxAiProblem.permission);
      final heard = await v.hear();
      expect(heard!.of(AskodoxAiSound.babyCry), 0.8);
      expect(heard.of(AskodoxAiSound.glass), 0);
      expect(heard.loudness, 0.3);
    });

    test('the pinned sha256 helper matches a known value', () {
      expect(askodoxAiSha256(Uint8List.fromList('abc'.codeUnits)),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    });
  });
}
