import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/steps/domain/live_face.dart';
import 'package:podx/features/steps/presentation/live_face_screen.dart';
import 'package:podx/features/steps/presentation/live_move_face.dart';

/// Owner's phone 2026-12-28: "no animation shows how to turn the head or blink", nothing showed that a move was seen, and
/// marking a staff member opened the selfie camera.
void main() {
  const straight = AskodoxFaceSample(faces: 1, trackingId: 7, widthPx: 260, leftEyeOpen: .95, rightEyeOpen: .95);
  final t0 = DateTime(2026, 12, 28, 9);

  Future<void> show(WidgetTester tester, AskodoxLiveCheck check, {bool seen = false, bool tell = false, Size size = const Size(360, 720), double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: Scaffold(
            body: AskodoxLiveFaceBody(te: true, check: check, camera: const ColoredBox(color: Colors.brown), justSeen: seen, tell: tell)),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('the drawn face does the asked move, and a seen move gets its big tick', (tester) async {
    final c = AskodoxLiveCheck([AskodoxLiveMove.turn, AskodoxLiveMove.nod, AskodoxLiveMove.blink])..feed(straight, t0);
    await show(tester, c);
    expect(tester.widget<AskodoxMoveFace>(find.byType(AskodoxMoveFace)).move, AskodoxLiveMove.turn);
    expect(find.text('తల ఒక వైపు తిప్పండి'), findsNWidgets(2)); // asked on top, and first in the list
    expect(find.byKey(const Key('askodoxLiveFaceSeen')), findsNothing);
    c.feed(const AskodoxFaceSample(faces: 1, yaw: 28, trackingId: 7, widthPx: 260, leftEyeOpen: .9, rightEyeOpen: .9), t0.add(const Duration(seconds: 1)));
    await show(tester, c, seen: true);
    expect(find.byKey(const Key('askodoxLiveFaceSeen')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxLiveFaceMove-0-true')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxLiveFaceMove-1-false')), findsOneWidget);
  });

  testWidgets('marking somebody else: the one with the phone is told what to say to them', (tester) async {
    final c = AskodoxLiveCheck([AskodoxLiveMove.blink, AskodoxLiveMove.nod, AskodoxLiveMove.turn])..feed(straight, t0);
    await show(tester, c, tell: true);
    expect(find.text('వాళ్ళకి చెప్పండి: కళ్ళు మూసి తెరవండి'), findsOneWidget);
  });

  testWidgets('fits a small phone with big letters', (tester) async {
    final c = AskodoxLiveCheck([AskodoxLiveMove.nod, AskodoxLiveMove.blink, AskodoxLiveMove.turn])..feed(straight, t0);
    await show(tester, c, tell: true, size: const Size(320, 640), scale: 1.3);
    expect(tester.takeException(), isNull);
  });

  test('the swing goes both ways and rests straight', () {
    expect(askodoxMoveSwing(0), 0);
    expect(askodoxMoveSwing(.26), 1);
    expect(askodoxMoveSwing(.74), -1);
    expect(askodoxMoveSwing(.5), 0);
  });
}
