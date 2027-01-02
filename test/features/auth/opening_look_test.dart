import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/app_files/app_picture.dart';
import 'package:podx/features/auth/domain/opening_words.dart';
import 'package:podx/features/auth/domain/opening_words_more.dart';
import 'package:podx/features/auth/presentation/opening_look.dart';
import 'package:podx/features/auth/presentation/opening_preview.dart';

Widget _page(Widget child, {double letters = 1}) => MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters), disableAnimations: true),
          child: child,
        ),
      ),
    );

void main() {
  test('every picture of these pages is served by our own server', () {
    final served = File('backend/app/api/routes/app_files.py').readAsStringSync();
    final names = [
      askodoxOpeningPictures.welcome, askodoxOpeningPictures.buy, askodoxOpeningPictures.sell, askodoxOpeningPictures.join,
      askodoxOpeningPictures.code, askodoxOpeningPictures.bag, askodoxOpeningPictures.owner,
      for (final p in AskodoxOpeningSlides.pages) p.$2,
    ];
    for (final name in names) {
      final word = name.replaceFirst('opening-', '').replaceFirst('-v1.webp', '');
      expect(served, contains('OPENING_FILES = tuple(f"opening-{name}-v1.webp"'));
      final list = served.split('OPENING_FILES = ')[1].split('\n\n').first;
      // A first picture by its word, a changed one (-v2 and on) by its whole name.
      expect(list, contains(name.endsWith('-v1.webp') ? '"$word"' : '"$name"'), reason: name);
      expect(File('backend/app/assets/app_files/$name').existsSync(), isTrue, reason: name);
    }
  });

  testWidgets('the name is bigger than the bag on the language page (owner 2027-01-02)', (tester) async {
    final bytes = File('backend/app/assets/app_files/opening-bag-v2.webp').readAsBytesSync();
    AskodoxAppPictures.instance.fetch = (_) async => bytes;
    addTearDown(() => AskodoxAppPictures.instance.fetch = null);
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_page(Scaffold(body: AskodoxOpeningLanguages(
      title: 'Which language?',
      languages: const [('te', 'తెలుగు', 'Telugu'), ('en', 'English', 'English')],
      chosen: 'te',
      onPick: (_) {},
      button: const SizedBox(height: 50),
      corner: const SizedBox(width: 48, height: 48),
    ))));
    await tester.pump();
    final name = tester.getSize(find.byType(AskodoxOpeningLogo).first);
    final bag = tester.getSize(find.byType(AskodoxAppPicture).first);
    expect(name.width, greaterThan(bag.width * 2));
    expect(bag.width, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('six boxes show the one field; typing, pasting and clearing go through it', (tester) async {
    final code = TextEditingController();
    final focus = FocusNode();
    addTearDown(code.dispose);
    addTearDown(focus.dispose);
    final said = <String>[];
    await tester.pumpWidget(_page(Scaffold(
      body: AskodoxCodeBoxes(controller: code, focus: focus, enabled: true, label: '6-digit code', onChanged: said.add),
    )));
    expect(find.byType(TextField), findsOneWidget, reason: 'one field for a screen reader and for the phone to fill');
    await tester.enterText(find.byKey(const ValueKey('otp-input')), '48 29-15');
    await tester.pump();
    expect(said.last, '482915');
    for (final (i, digit) in ['4', '8', '2', '9', '1', '5'].indexed) {
      expect(find.descendant(of: find.byKey(Key('askodoxCodeBox-$i')), matching: find.text(digit)), findsOneWidget);
    }
    // A tap in the middle never splits the code, and a digit after a full one starts the next code.
    code.selection = const TextSelection.collapsed(offset: 1);
    expect(code.selection.baseOffset, 6);
    await tester.enterText(find.byKey(const ValueKey('otp-input')), '4829157');
    await tester.pump();
    expect(code.text, '7');
    code.clear();
    await tester.pump();
    expect(find.descendant(of: find.byKey(const Key('askodoxCodeBox-0')), matching: find.text('4')), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('otp-input'))).height, greaterThanOrEqualTo(48));
  });

  for (final size in const [Size(320, 520), Size(360, 760), Size(900, 1280), Size(1180, 820)]) {
    testWidgets('first page, languages and pictures fit ${size.width.toInt()} x ${size.height.toInt()} in every language', (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      for (final language in ['te', 'en', ...askodoxOpeningMore.keys]) {
        await tester.pumpWidget(_page(AskodoxOpeningPreview(key: ValueKey(language), language: language), letters: 1.3));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text(askodoxOpeningWord('welcomeLine', language)), findsOneWidget);
        await tester.tap(find.byKey(const Key('askodoxOpeningBegin')));
        await tester.pump(const Duration(milliseconds: 50));
        final own = find.byKey(ValueKey('askodoxLanguageBox-$language'));
        await tester.ensureVisible(own);
        await tester.pump();
        await tester.tap(own);
        await tester.pump(const Duration(milliseconds: 50));
        for (final page in ['buyTitle', 'sellTitle', 'joinTitle']) {
          expect(find.text(askodoxOpeningWord(page, language)), findsOneWidget, reason: '$language $page');
          if (page == 'joinTitle') break; // the last one closes the look
          await tester.tap(find.byKey(const Key('askodoxOpeningNext')));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull, reason: '$language at $size');
      }
    });
  }

  testWidgets('a picture is fetched once, and its place is held until it is here', (tester) async {
    final bytes = Uint8List.fromList(File('backend/app/assets/app_files/opening-bag-v1.webp').readAsBytesSync());
    var asked = 0;
    AskodoxAppPictures.instance.fetch = (name) async {
      asked++;
      return name == 'opening-test-a.webp' ? bytes : null;
    };
    addTearDown(() => AskodoxAppPictures.instance.fetch = null);
    Widget two() => _page(const Column(children: [
          Expanded(child: AskodoxAppPicture('opening-test-a.webp', fallback: Text('wait'))),
          Expanded(child: AskodoxAppPicture('opening-test-a.webp', fallback: Text('wait'))),
        ]));
    await tester.pumpWidget(two());
    expect(find.text('wait'), findsNWidgets(2));
    await tester.pump();
    await tester.pump();
    expect(find.byType(Image), findsNWidgets(2));
    expect(asked, 1);
    await tester.pumpWidget(_page(const AskodoxAppPicture('opening-test-none.webp', fallback: Text('wait'))));
    await tester.pump();
    await tester.pump();
    expect(find.text('wait'), findsOneWidget, reason: 'no net: the page stands without its picture');
    expect(tester.takeException(), isNull);
  });
}
