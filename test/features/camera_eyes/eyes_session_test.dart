import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart';

class _Hold {
  _Hold(this.name);
  final String name;
}

void main() {
  final s = AskodoxEyesSession.instance;
  setUp(s.reset);
  tearDown(s.reset);

  test('one page state per business is held while watching; another business gets its own', () {
    final a = s.holdFor('b1', () => _Hold('a'));
    expect(s.holdFor('b1', () => _Hold('x')), same(a), reason: 'the page shown again picks up the same state');
    s.set(running: true, ownCamera: true);
    expect(s.other('b1'), isFalse);
    expect(s.other('b2'), isTrue);
    final b = s.holdFor('b2', () => _Hold('b'));
    expect(b.name, 'b');
    expect(s.holdFor('b1', () => _Hold('y')), same(a), reason: 'the watching one stays held');
    s.drop();
    expect(s.hold, same(a), reason: 'nothing is dropped while watching');
    s.set(running: false, ownCamera: false);
    s.drop();
    expect(s.hold, isNull);
    expect(s.holdFor('b1', () => _Hold('z')).name, 'z', reason: 'after stop + close the next page starts fresh');
  });

  test('the Home line shows 10 s after the page is left while watching, not before, not when shown', () {
    final t0 = DateTime(2026, 12, 13, 10);
    s.holdFor('b1', () => _Hold('a'));
    s.set(running: true, ownCamera: false);
    s.showing(true, now: t0);
    expect(s.homeLine(t0.add(const Duration(minutes: 5))), isFalse);
    s.showing(false, now: t0);
    expect(s.homeLine(t0.add(const Duration(seconds: 9))), isFalse);
    expect(s.homeLine(t0.add(const Duration(seconds: 10))), isTrue);
    s.set(running: false, ownCamera: false);
    expect(s.homeLine(t0.add(const Duration(minutes: 1))), isFalse);
    s.showing(false, now: t0);
    expect(s.hiddenAt, isNull, reason: 'leaving a page that is not watching starts no line');
  });

  test('stop / pause / resume go to the page that holds the run; pause only for this phone camera', () async {
    final calls = <String>[];
    s.bind(
      stop: () async => calls.add('stop'),
      pause: () async => calls.add('pause'),
      resume: () async => calls.add('resume'),
    );
    await s.pauseOwn();
    await s.stop();
    expect(calls, isEmpty, reason: 'nothing runs');
    s.set(running: true, ownCamera: false);
    await s.pauseOwn();
    expect(calls, isEmpty, reason: 'only IP cameras / recorder: nothing to pause');
    s.set(running: true, ownCamera: true);
    await s.pauseOwn();
    await s.pauseOwn();
    expect(s.paused, isTrue);
    await s.resumeOwn();
    expect(s.paused, isFalse);
    await s.stop();
    expect(calls, ['pause', 'resume', 'stop']);
    expect(s.running, isFalse);
  });

  test('ask and Home words are in te / hi / en', () {
    expect(askodoxCameraClaimWords('te'), contains('కెమెరా కళ్ళు'));
    expect(askodoxCameraClaimWords('hi'), contains('कैमरा'));
    expect(askodoxCameraClaimWords('ta'), startsWith('Camera eyes'));
    expect(askodoxEyesHomeWords('te'), 'కెమెరా కళ్ళు నడుస్తున్నాయి');
  });

  testWidgets('another camera screen asks; yes pauses camera eyes, no keeps it; nothing asked when idle',
      (tester) async {
    final calls = <String>[];
    s.bind(
      stop: () async => calls.add('stop'),
      pause: () async => calls.add('pause'),
      resume: () async => calls.add('resume'),
    );
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));

    bool? got;
    askodoxCameraClaim(ctx).then((v) => got = v);
    await tester.pump();
    expect(got, isTrue, reason: 'camera eyes not watching: no ask');

    s.set(running: true, ownCamera: true);
    got = null;
    askodoxCameraClaim(ctx).then((v) => got = v);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxCameraClaim')), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(got, isFalse);
    expect(calls, isEmpty);

    askodoxCameraClaim(ctx).then((v) => got = v);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(got, isTrue);
    expect(calls, ['pause']);
    askodoxCameraDone();
    await tester.pump();
    expect(calls, ['pause', 'resume']);
  });

  testWidgets('Home line shows once the page was left 10 s ago and opens the camera eyes page', (tester) async {
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: AskodoxEyesHomeLine())),
      GoRoute(path: '/pos/:id/camera-eyes', builder: (_, st) => Text('eyes ${st.pathParameters['id']}')),
    ]);
    s.holdFor('b9', () => _Hold('a'));
    s.set(running: true, ownCamera: true);
    s.showing(false);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    expect(find.byKey(const ValueKey('askodoxEyesHomeLine')), findsNothing, reason: 'just left');
    s.showing(false, now: DateTime.now().subtract(const Duration(seconds: 12)));
    await tester.pump();
    expect(find.byKey(const ValueKey('askodoxEyesHomeLine')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesHomeLine')));
    await tester.pumpAndSettle();
    expect(find.text('eyes b9'), findsOneWidget);
    s.set(running: false, ownCamera: false);
  });
}
