import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/shop_cameras/rack_areas_screen.dart';
import 'package:podx/features/shop_cameras/shop_cameras_logic.dart';

// Owner 2026-12-20 ("చెయ్యి"): ASKODOX marks the racks it finds on the camera picture; the owner only says yes,
// or draws a rack with one finger drag (సరిచెయ్యి), or no.
void main() {
  final picture = Uint8List.fromList(img.encodeJpg(img.Image(width: 320, height: 180)));
  const cam = AskodoxShopCam(no: 3, name: 'Racks', role: 'rack', racks: ['Rice', 'Biscuits']);

  Future<AskodoxShopCam?> open(WidgetTester tester, AskodoxFindRacks find, Future<void> Function() act) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AskodoxShopCam? got;
    var done = false;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  got = await Navigator.of(ctx).push<AskodoxShopCam>(MaterialPageRoute(
                      builder: (_) =>
                          AskodoxRackAreasScreen(businessId: 'biz', cam: cam, picture: picture, find: find)));
                  done = true;
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find_('go'));
    await tester.pumpAndSettle();
    await act();
    await tester.pumpAndSettle();
    expect(done, isTrue);
    return got;
  }

  testWidgets('ASKODOX finds the racks and the owner says yes', (tester) async {
    final asked = <List<String>>[];
    final got = await open(tester, (p, m, names) async {
      asked.add(names);
      return {
        'racks': [
          {
            'name': 'Rice',
            'box': [0, 0.5, 0.5, 1]
          },
          {
            'name': 'Biscuits',
            'box': [0.5, 0, 1, 0.5]
          },
        ],
      };
    }, () async {
      expect(find.byKey(const ValueKey('askodoxRackAsk')), findsOneWidget);
      expect(find.text('ASKODOX marked these racks. Are they right?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('askodoxRackYes')));
    });
    expect(asked, [
      ['Rice', 'Biscuits']
    ]);
    expect(got!.areas, {
      'Rice': [0.0, 0.5, 0.5, 1.0],
      'Biscuits': [0.5, 0.0, 1.0, 0.5],
    });
    expect(got.racks, ['Rice', 'Biscuits']);
  });

  testWidgets('nothing found: the owner draws a rack with one drag', (tester) async {
    final got = await open(tester, (p, m, names) async => {'racks': const []}, () async {
      expect(find.byKey(const ValueKey('askodoxRackNote')), findsOneWidget);
      expect(find.text('Done drawing'), findsOneWidget);
      expect(find.text('Leave it'), findsOneWidget);
      final pic = find.byKey(const ValueKey('askodoxRackPicture'));
      final rect = tester.getRect(pic);
      await tester.dragFrom(
          rect.topLeft + Offset(rect.width * 0.1, rect.height * 0.1), Offset(rect.width * 0.4, rect.height * 0.5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('askodoxRackYes')));
      await tester.tap(find.byKey(const ValueKey('askodoxRackYes')));
    });
    final box = got!.areas['Rice']!;
    expect(box[0], closeTo(0.1, 0.03));
    expect(box[2], closeTo(0.5, 0.03));
    expect(got.areas.containsKey('Biscuits'), isFalse);
  });

  testWidgets('change (సరిచెయ్యి) on a found rack lets the owner redraw it by finger', (tester) async {
    final got = await open(tester, (p, m, names) async => {
          'racks': const [
            {'name': 'Rice', 'box': [0, 0.5, 0.5, 1]},
          ],
        }, () async {
      expect(find.text('ASKODOX marked these racks. Are they right?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('askodoxRackEdit')));
      await tester.pumpAndSettle();
      expect(find.text('Tap a rack name, then drag a finger around that rack on the picture.'), findsOneWidget);
      final rect = tester.getRect(find.byKey(const ValueKey('askodoxRackPicture')));
      await tester.dragFrom(
          rect.topLeft + Offset(rect.width * 0.1, rect.height * 0.1), Offset(rect.width * 0.4, rect.height * 0.5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('askodoxRackYes')));
    });
    final box = got!.areas['Rice']!;
    expect(box[0], closeTo(0.1, 0.03));
    expect(box[2], closeTo(0.5, 0.03));
  });

  testWidgets('no (కాదు) keeps everything as it was', (tester) async {
    final got = await open(tester, (p, m, names) async => {'racks': const []}, () async {
      await tester.tap(find.byKey(const ValueKey('askodoxRackStop')));
    });
    expect(got, isNull);
  });
}

Finder find_(String text) => find.text(text);
