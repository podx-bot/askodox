import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/creator_camera/frame_guide.dart';

AskodoxFrameBox _face(double cx, double cy, double size) =>
    AskodoxFrameBox(cx - size / 2, cy - size / 2, cx + size / 2, cy + size / 2);

void main() {
  test('one hint for where the face is', () {
    expect(askodoxFrameHint(const []), AskodoxFrameHint.out);
    expect(askodoxFrameHint([_face(0.5, 0.35, 0.2)]), AskodoxFrameHint.ok);
    // The picture is not mirrored: a face on its left = the person must move to THEIR left.
    expect(askodoxFrameHint([_face(0.15, 0.35, 0.2)]), AskodoxFrameHint.moveLeft);
    expect(askodoxFrameHint([_face(0.85, 0.35, 0.2)]), AskodoxFrameHint.moveRight);
    expect(askodoxFrameHint([_face(0.5, 0.4, 0.6)]), AskodoxFrameHint.farther);
    expect(askodoxFrameHint([_face(0.5, 0.35, 0.04)]), AskodoxFrameHint.closer);
    expect(askodoxFrameHint([_face(0.5, 0.75, 0.2)]), AskodoxFrameHint.lowerPhone);
    expect(askodoxFrameHint([const AskodoxFrameBox(0.4, -0.05, 0.6, 0.2)]), AskodoxFrameHint.raisePhone);
    expect(askodoxFrameHint([const AskodoxFrameBox(-0.2, 0.3, 0.04, 0.5)]), AskodoxFrameHint.out, reason: 'half gone');
    // The biggest face leads (a small face in the back does not move the guide).
    expect(askodoxFrameHint([_face(0.9, 0.3, 0.05), _face(0.5, 0.35, 0.25)]), AskodoxFrameHint.ok);
  });

  test('light check', () {
    expect(askodoxLightOf(30), AskodoxLight.dark);
    expect(askodoxLightOf(120), AskodoxLight.ok);
    expect(askodoxLightOf(240), AskodoxLight.bright);
    expect(askodoxAverageLuma(List.filled(1000, 100), step: 7), 100);
    expect(askodoxAverageLuma(const []), 0);
  });

  test('out of the frame pauses from the moment they left, back in place goes on', () {
    final w = AskodoxFrameWatch();
    expect(w.reading(AskodoxFrameHint.ok, 0), AskodoxRecordStep.keep);
    expect(w.reading(AskodoxFrameHint.out, 10000), AskodoxRecordStep.keep);
    expect(w.reading(AskodoxFrameHint.out, 10800), AskodoxRecordStep.keep, reason: 'a quick turn is not leaving');
    expect(w.reading(AskodoxFrameHint.out, 11300), AskodoxRecordStep.pause);
    expect(w.paused, isTrue);
    expect(w.reading(AskodoxFrameHint.moveLeft, 19000), AskodoxRecordStep.keep);
    expect(w.reading(AskodoxFrameHint.ok, 19800), AskodoxRecordStep.resume);
    expect(w.cuts.single.fromMs, 10000);
    expect(w.cuts.single.toMs, 19800);
    expect(w.cuts.single.reason, AskodoxCutReason.out);
  });

  test('a pause by hand is never undone by the camera, and stop closes an open pause', () {
    final w = AskodoxFrameWatch();
    w.pauseByHand(5000);
    expect(w.reading(AskodoxFrameHint.ok, 9000), AskodoxRecordStep.keep);
    expect(w.paused, isTrue);
    w.resumeByHand(12000);
    expect(w.cuts.single.reason, AskodoxCutReason.paused);
    w.pauseByHand(20000);
    w.stop(26000);
    expect(w.cuts.length, 2);
    expect(w.cuts.last.ms, 6000);
  });

  test('auto pause can be switched off', () {
    final w = AskodoxFrameWatch(autoPause: false);
    w.reading(AskodoxFrameHint.out, 0);
    expect(w.reading(AskodoxFrameHint.out, 5000), AskodoxRecordStep.keep);
    expect(w.paused, isFalse);
  });

  test('every hint and line has words in Telugu, Hindi and English', () {
    for (final lang in ['te', 'hi', 'en', 'ta']) {
      for (final h in AskodoxFrameHint.values) {
        expect(askodoxFrameLine(h, lang), isNotEmpty);
      }
      for (final id in ['paused_out', 'resumed', 'paused', 'dark', 'bright', 'start', 'done']) {
        expect(askodoxCameraLine(id, lang, count: 2), isNotEmpty);
      }
    }
    expect(askodoxCameraLine('done', 'te', count: 3), contains('3'));
    expect(askodoxClock(62000), '1:02');
  });

  test('the face is read upright whichever way the phone is held', () {
    // Back camera, sensor 90 (most phones).
    expect(askodoxFrameRotation(sensor: 90, deviceTurn: 0, front: false), 90);
    expect(askodoxFrameRotation(sensor: 90, deviceTurn: 90, front: false), 0);
    expect(askodoxFrameRotation(sensor: 90, deviceTurn: 270, front: false), 180);
    // Front camera, sensor 270.
    expect(askodoxFrameRotation(sensor: 270, deviceTurn: 0, front: true), 270);
    expect(askodoxFrameRotation(sensor: 270, deviceTurn: 90, front: true), 0);
  });

  test('a soft picture and too much zoom are told, a clear one is not', () {
    const w = 64, h = 64;
    final flat = List<int>.filled(w * h, 120);
    final sharp = [for (var y = 0; y < h; y++) for (var x = 0; x < w; x++) ((x ~/ 4 + y ~/ 4) % 2 == 0) ? 30 : 220];
    expect(askodoxSharpness(flat, w, h), 0);
    expect(askodoxSharpness(sharp, w, h), greaterThan(askodoxBlurBelow * 10));
    expect(askodoxSharpness(const [1, 2, 3], w, h), 0, reason: 'too few bytes = no reading');
    expect(askodoxClarityOf(zoom: 1, sharpness: 40, lightOk: true), AskodoxClarity.fine);
    expect(askodoxClarityOf(zoom: 5, sharpness: 40, lightOk: true), AskodoxClarity.zoomTooMuch);
    expect(askodoxClarityOf(zoom: 2.5, sharpness: 3, lightOk: true), AskodoxClarity.zoomBlur);
    expect(askodoxClarityOf(zoom: 1, sharpness: 2, lightOk: true), AskodoxClarity.blur);
    expect(askodoxClarityOf(zoom: 1, sharpness: 4, lightOk: true), AskodoxClarity.fine, reason: 'a little soft without zoom is not said');
    expect(askodoxClarityOf(zoom: 2.5, sharpness: 3, lightOk: false), AskodoxClarity.fine, reason: 'dark: the light line comes first');
    expect(askodoxClarityOf(zoom: 1, sharpness: 0, lightOk: true), AskodoxClarity.fine, reason: 'no reading yet');
    for (final lang in ['te', 'hi', 'en']) {
      for (final c in [AskodoxClarity.zoomTooMuch, AskodoxClarity.zoomBlur, AskodoxClarity.blur]) {
        expect(askodoxClarityLine(c, lang), isNotEmpty);
      }
      expect(askodoxClarityLine(AskodoxClarity.fine, lang), isEmpty);
    }
    expect(askodoxClarityLine(AskodoxClarity.zoomTooMuch, 'te'), contains('దగ్గరికి'));
  });
}
