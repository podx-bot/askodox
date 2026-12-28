import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/picture_guide_screen.dart';
import 'package:podx/features/guide/picture_guide_steps.dart';

final _spoken = <String>[];

Widget _app(Widget child) => ProviderScope(
      overrides: [askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text))],
      child: MaterialApp(home: child),
    );

void main() {
  test('every phone family has its own taps, each with one thing ringed, ending in a check', () {
    for (final family in ['stock', 'samsung', 'xiaomi', 'list', 'direct']) {
      final steps = askodoxNotificationAccessSteps(family);
      expect(steps.length, greaterThanOrEqualTo(4), reason: family);
      expect(steps.last.action, AskodoxPicAction.checkAccess, reason: family);
      expect(steps.first.action, AskodoxPicAction.openSettings, reason: family);
      // A step whose job is ASKODOX's own button ("I will open it") rings nothing on the drawn page.
      for (final s in steps.take(steps.length - 1).where((s) => s.action == AskodoxPicAction.none)) {
        final ringed = s.shot.hl >= 0 || s.shot.hlTop || s.shot.menuHl >= 0 || s.shot.dialogHl >= 0;
        expect(ringed, isTrue, reason: '$family: ${s.en}');
        expect(s.te, isNotEmpty);
      }
    }
    expect(askodoxPicFamily('samsung'), 'samsung');
    expect(askodoxPicFamily('Redmi'), 'xiaomi');
    expect(askodoxPicFamily('vivo'), 'list');
    expect(askodoxPicFamily('Google'), 'stock');
  });

  test('the Gmail pictures follow the payment mail guide parts and the exact button words', () {
    final steps = askodoxGmailForwardSteps();
    final words = steps.map((s) => s.en).join('\n');
    for (final w in ['Desktop site', 'See all settings', 'Forwarding and POP/IMAP', 'Add a forwarding address', 'Proceed', 'Create filter', 'Forward it to']) {
      expect(words, contains(w));
    }
    for (final start in askodoxGmailPartStart.values) {
      expect(start, lessThan(steps.length));
    }
    expect(steps[askodoxGmailPartStart[2]!].shot.tab, 5, reason: 'part 2 starts at the Forwarding tab');
  });

  testWidgets('phone pictures: next, back, stop', (tester) async {
    await tester.pumpWidget(_app(const AskodoxPictureGuideScreen(kind: 'phone', maker: 'samsung')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxMockScreen), findsOneWidget);
    expect(find.text('Picture 1 of 7'), findsOneWidget);
    expect(find.byKey(const Key('askodoxPicGuideAction-openSettings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPicGuideNext')));
    await tester.pumpAndSettle();
    expect(find.text('Picture 2 of 7'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPicGuideBack')));
    await tester.pumpAndSettle();
    expect(find.text('Picture 1 of 7'), findsOneWidget);
    expect(_spoken, isNotEmpty);
    await tester.tap(find.byKey(const Key('askodoxPicGuideStop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPicGuideEnd')), findsOneWidget);
  });

  testWidgets('Gmail pictures open at the asked part and show the person\'s own address', (tester) async {
    await tester.pumpWidget(_app(const AskodoxPictureGuideScreen(kind: 'gmail', part: 2, address: 'ravi7@fwd.askodox.com')));
    await tester.pumpAndSettle();
    expect(find.text('Picture 5 of 15'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPicGuideNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPicGuideNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ravi7@fwd.askodox.com'), findsWidgets);
    expect(find.byKey(const Key('askodoxPicGuideAction-copyAddress')), findsOneWidget);
  });
}
