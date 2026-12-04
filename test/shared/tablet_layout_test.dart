import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/ui/askodox_breakpoints.dart';
import 'package:podx/shared/widgets/header_menu.dart';

/// Owner 2026-12-04: every screen size -- phones, foldables, tablets, iPads -- by the width the page really has.
void main() {
  test('three layout sizes by width, not by device', () {
    expect(askodoxScreenSizeFor(320), AskodoxScreenSize.phone); // small Android phone
    expect(askodoxScreenSizeFor(599), AskodoxScreenSize.phone);
    expect(askodoxScreenSizeFor(600), AskodoxScreenSize.smallTablet); // foldable / 7-8" tab
    expect(askodoxScreenSizeFor(834), AskodoxScreenSize.smallTablet); // iPad portrait
    expect(askodoxScreenSizeFor(900), AskodoxScreenSize.largeTablet);
    expect(askodoxScreenSizeFor(1366), AskodoxScreenSize.largeTablet); // iPad Pro landscape
  });

  test('grid columns grow with the width and stay within bounds', () {
    expect(askodoxGridColumns(300), 2);
    expect(askodoxGridColumns(700), 4);
    expect(askodoxGridColumns(5000), 6);
    expect(askodoxGridColumns(300, minTile: 340, min: 1), 1);
  });

  testWidgets('the menu docked beside the chat: no close button, a choice goes to onPick', (tester) async {
    tester.view.physicalSize = const Size(1280, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final picked = <String>[];
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Row(children: [
            SizedBox(width: 384, child: AskodoxMenuBox(te: false, onPick: picked.add)),
            const Expanded(child: SizedBox()),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMenuDocked')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMenuBox')), findsNothing);
    expect(find.byKey(const Key('askodoxMenuClose')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxMenu-home')));
    await tester.pumpAndSettle();
    expect(picked, ['/'], reason: 'docked: the choice is handed over, no dialog to pop');
  });
}
