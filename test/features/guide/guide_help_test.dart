import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/guide_help.dart';
import 'package:podx/features/guide/guide_help_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('guide help settings (owner 2026-12-14: one switch)', () {
    test('a fresh phone asks the new-account question; an eye already closed counts as answered', () {
      final fresh = AskodoxGuideHelp.fromJson(const {}, eyeOn: null);
      expect(fresh.questionDue(DateTime(2026, 12, 14)), isTrue);
      final closed = AskodoxGuideHelp.fromJson(const {}, eyeOn: false);
      expect(closed.questionDue(DateTime(2026, 12, 14)), isFalse);
    });

    test('ask later waits 20 hours', () async {
      SharedPreferences.setMockInitialValues({});
      final n = AskodoxGuideHelpNotifier(autoload: false);
      await n.load();
      final now = DateTime(2026, 12, 14, 9);
      await n.askLater(now);
      expect(n.state.questionDue(now.add(const Duration(hours: 19))), isFalse);
      expect(n.state.questionDue(now.add(const Duration(hours: 21))), isTrue);
      await n.answered();
      expect(n.state.questionDue(now.add(const Duration(days: 9))), isFalse);
    });

    test('the switch, each kind and a stopped page all decide', () {
      final h = AskodoxGuideHelp.fromJson(const {'asked': true, 'boxes': false, 'off_pages': ['/money']});
      expect(h.allows(AskodoxGuideKind.page, '/pos/:id/sale', on: true), isTrue);
      expect(h.allows(AskodoxGuideKind.page, '/pos/:id/sale', on: false), isFalse);
      expect(h.allows(AskodoxGuideKind.boxes, '/pos/:id/sale', on: true), isFalse);
      expect(h.allows(AskodoxGuideKind.page, '/money', on: true), isFalse);
      final back = AskodoxGuideHelp.fromJson(h.toJson());
      expect(back.boxes, isFalse);
      expect(back.offPages, {'/money'});
    });

    test('the stop offer comes after 3 uses, again at 10 after no, never after stop', () async {
      SharedPreferences.setMockInitialValues({});
      final n = AskodoxGuideHelpNotifier(autoload: false);
      await n.load();
      const p = '/pos/:id/sale';
      for (var i = 0; i < 2; i++) {
        await n.countUse(p);
      }
      expect(n.state.offerStopDue(p, on: true), isFalse);
      await n.countUse(p);
      expect(n.state.offerStopDue(p, on: true), isTrue);
      expect(n.state.offerStopDue(p, on: false), isFalse);
      await n.offered(p);
      expect(n.state.offerStopDue(p, on: true), isFalse);
      while ((n.state.uses[p] ?? 0) < askodoxGuideOfferAgainUses) {
        await n.countUse(p);
      }
      expect(n.state.offerStopDue(p, on: true), isTrue);
      await n.neverAskOn(p);
      expect(n.state.offerStopDue(p, on: true), isFalse);
    });

    testWidgets('the guide help page: one switch is the eye, kinds follow it, stopped pages come back', (tester) async {
      tester.view.physicalSize = const Size(400, 2600); // the whole page at once
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        askodoxGuideHelpPrefsKey: '{"asked":true,"off_pages":["/money"]}',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(askodoxGuideHelpProvider.notifier).load();
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AskodoxGuideHelpScreen()),
      ));
      await tester.pumpAndSettle();
      expect(container.read(askodoxEyeOnProvider), isTrue);
      expect(find.byKey(const Key('askodoxGuideHelpOff-/money')), findsOneWidget);

      await tester.tap(find.byKey(const Key('askodoxGuideHelpKind-boxes')));
      await tester.pumpAndSettle();
      expect(container.read(askodoxGuideHelpProvider).boxes, isFalse);

      await tester.tap(find.byKey(const Key('askodoxGuideHelpSwitch')));
      await tester.pumpAndSettle();
      expect(container.read(askodoxEyeOnProvider), isFalse);
      final kind = tester.widget<SwitchListTile>(find.byKey(const Key('askodoxGuideHelpKind-page')));
      expect(kind.onChanged, isNull, reason: 'kinds wait for the one switch');

      await tester.tap(find.byKey(const Key('askodoxGuideHelpAllPagesOn')));
      await tester.pumpAndSettle();
      expect(container.read(askodoxGuideHelpProvider).offPages, isEmpty);
    });
  });
}
