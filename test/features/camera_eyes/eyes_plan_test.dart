import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_plan.dart';
import 'package:podx/features/camera_eyes/eyes_plan_card.dart';

// The one plan card (owner 2026-12-22, docs/designs/kit-camera-tasks section 13, 6-15). Made-up data only.

const _places = ['unload', 'door', 'counter', 'counter_scale', 'table', 'staff', 'drawer', 'counter_bill', 'night'];
final _options = askodoxEyesPlanOptions([
  {'key': 'gate_count', 'te': 'గేట్ లెక్క', 'en': 'People in and out', 'way': 'line', 'place': 'door', 'runs': 'eyes', 'plan': 'silver', 'mark': 'line'},
  {'key': 'counter_goods', 'te': 'కౌంటర్ సరుకు', 'en': 'Goods on the counter', 'way': 'counter', 'place': 'counter_bill', 'runs': 'eyes', 'plan': 'gold', 'mark': 'handover'},
  {'key': 'scale_sale', 'te': 'అమ్మే కాటా', 'en': 'Selling scale', 'way': 'scale', 'place': 'counter_scale', 'runs': 'eyes', 'plan': 'gold', 'mark': 'display'},
  {'key': 'tables_busy', 'te': 'టేబుల్స్', 'en': 'Tables taken', 'way': 'spot', 'place': 'table', 'runs': 'eyes', 'plan': 'gold', 'mark': 'boxes'},
  {'key': 'guard_present', 'te': 'గార్డ్', 'en': 'Guard at the post', 'way': 'spot', 'place': 'staff', 'runs': 'eyes', 'plan': 'gold', 'mark': 'boxes'},
  {'key': 'rack_empty', 'te': 'ఖాళీ అర', 'en': 'Empty shelves', 'way': 'rack', 'place': 'rack', 'runs': 'rack', 'plan': 'platinum', 'mark': ''},
  {'key': 'night_guard', 'te': 'రాత్రి కాపలా', 'en': 'Night watch', 'way': 'night', 'place': 'night', 'runs': 'eyes', 'plan': 'silver', 'mark': ''},
  'junk',
]);
const _off = {'on': false, 'has': ''};

AskodoxEyesPlanRow _row(int no, Map<String, Object?> raw, [Object? plan = _off]) =>
    askodoxEyesPlanRow(no, raw, _options, plan);

final _jpeg = img.encodeJpg(img.Image(width: 16, height: 9));

Future<void> _show(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))));
}

void main() {
  test('a sure answer with its mark is on; no mark, not sure or a private room is not', () {
    final good = _row(1, {'task': 'gate_count', 'sure': true, 'line': [0.1, 0.5, 0.9, 0.5], 'inside': 'b'});
    expect(good.ready, isTrue);
    expect(good.line!.inside, 'b');
    final noLine = _row(2, {'task': 'gate_count', 'sure': true});
    expect((noLine.ready, noLine.unsure, noLine.line), (false, true, null), reason: 'never a default line');
    expect(_row(3, {'task': 'gate_count', 'sure': false, 'line': [0.1, 0.5, 0.9, 0.5]}).unsure, isTrue);
    expect(_row(4, {'task': 'vault', 'sure': true}).unsure, isTrue);
    final room = _row(5, {'private': true, 'task': 'night_guard', 'sure': true});
    expect((room.ready, room.unsure, room.task), (false, false, null));
    expect(askodoxEyesPlanPick(room, _options.last).ready, isFalse, reason: 'a private room is never switched on here');
  });

  test('a task above the shop plan stays off only when the shop plans decide', () {
    final raw = {'task': 'rack_empty', 'sure': true};
    expect(_row(1, raw).ready, isTrue);
    expect(_row(1, raw, {'on': true, 'has': 'silver'}).ready, isFalse);
    expect(_row(1, raw, {'on': true, 'has': 'diamond'}).ready, isTrue);
    expect(askodoxEyesPlanRowText(_row(1, raw, {'on': true, 'has': ''}), {'on': true, 'has': ''}, true), contains('ప్లాటినంలో ఉంది'));
  });

  test('change goes round every choice, and an RTSP camera is never offered a scale', () {
    var row = const AskodoxEyesPlanRow(no: 1, asked: true);
    final seen = <String>[];
    for (var i = 0; i < _options.length; i++) {
      row = askodoxEyesPlanNext(row, _options, _off);
      seen.add(row.task!.key);
    }
    expect(seen.toSet().length, _options.length);
    expect(askodoxEyesPlanChoices(_options, 1801).any((o) => o.way == 'scale'), isFalse);
    expect(askodoxEyesPlanRow(1801, {'task': 'scale_sale', 'sure': true, 'display': [0.1, 0.1, 0.3, 0.2]}, _options, _off).task, isNull);
  });

  test('after the yes: what needs its own answer is off until then, the rest works', () {
    final rows = [
      _row(1, {'task': 'gate_count', 'sure': true, 'line': [0.1, 0.5, 0.9, 0.5]}),
      _row(2, {'task': 'counter_goods', 'sure': true, 'handover': [0.2, 0.3, 0.8, 0.9], 'pin': [0.1, 0.1, 0.2, 0.2]}),
      _row(3, {'task': 'tables_busy', 'sure': true, 'boxes': [[0.1, 0.1, 0.4, 0.4], [0.5, 0.5, 0.9, 0.9]]}),
      _row(4, {'task': 'scale_sale', 'sure': true, 'display': [0.4, 0.4, 0.6, 0.5]}),
      _row(5, {'task': 'guard_present', 'sure': true, 'boxes': [[0.1, 0.1, 0.4, 0.4]]}),
      _row(6, {'task': 'rack_empty', 'sure': true}),
      _row(7, {'task': 'gate_count', 'sure': true}),
      const AskodoxEyesPlanRow(no: 8).switchedOff(),
    ];
    final cams = askodoxEyesPlanCams(rows,
        places: _places,
        night: true,
        random: math.Random(1),
        tables: [
          {'id': 't1', 'name': 'T1'},
          {'id': 't2', 'name': 'T2'},
          {'id': 't3', 'name': 'T3'},
        ],
        products: [
          {'id': 'p1', 'name': 'Rice'}
        ],
        usedTables: {'t1'});
    expect(cams[0].place, 'door');
    expect(cams[0].line, isNotNull);
    expect(cams[1].allSpots, isEmpty, reason: 'the bill counter is asked by itself');
    expect([for (final s in cams[2].spots) (s.tableId, s.on)], [('t2', false), ('t3', false)]);
    expect((cams[3].spots.single.productId, cams[3].spots.single.on, cams[3].spots.single.sales), ('p1', false, true));
    expect(cams[4].allSpots, isEmpty, reason: 'a staff spot is asked by itself');
    expect((cams[5].place, cams[5].on, cams[5].night), ('night', true, true));
    expect((cams[6].on, cams[6].night), (false, false));
    expect(cams[7].on, isFalse);
    final asks = askodoxEyesPlanAsks(rows, _places);
    expect([for (final a in asks) (a.no, a.place)], [(2, 'counter_bill'), (5, 'staff')]);
    expect(asks.first.mask, isNotNull, reason: 'the PIN pad stays blurred');
    expect(askodoxEyesPlanAsks(rows, ['door', 'night']), isEmpty);
    expect(askodoxEyesPlanEmptyNos(cams), [3, 4]);
  });

  testWidgets('one card: yes only when something works, a tap opens that camera, nothing says stop', (tester) async {
    final log = <String>[];
    final rows = [
      _row(1, {'task': 'gate_count', 'sure': true, 'line': [0.1, 0.5, 0.9, 0.5]}),
      _row(2, {'task': null}),
      const AskodoxEyesPlanRow(no: 3),
    ];
    await _show(
        tester,
        AskodoxEyesPlanCard(
          rows: rows,
          pictures: {1: _jpeg, 2: _jpeg},
          te: true,
          shopPlan: _off,
          onYes: () => log.add('yes'),
          onEdit: () => log.add('edit'),
          onNo: () => log.add('no'),
          onTap: (i) => log.add('tap$i'),
          onAgain: () => log.add('again'),
        ));
    expect(find.text('3 కెమెరాలు చూశాను, ఇదీ ప్లాన్'), findsOneWidget);
    expect(find.textContaining('ఆపు'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesPlanCam-1')));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesPlanAgain')));
    for (final b in ['yes', 'edit', 'no']) {
      await tester.tap(find.byKey(ValueKey('askodoxEyesPlan-$b')));
    }
    expect(log, ['tap0', 'again', 'yes', 'edit', 'no']);
    expect(tester.takeException(), isNull);

    await _show(tester, AskodoxEyesPlanCard(rows: const [AskodoxEyesPlanRow(no: 0, asked: true)], pictures: const {}, te: false, onYes: () {}, onEdit: () {}, onNo: () {}));
    expect(find.byKey(const ValueKey('askodoxEyesPlan-yes')), findsNothing);
  });

  testWidgets('changing one camera: pick a work, draw its line, then yes', (tester) async {
    var row = const AskodoxEyesPlanRow(no: 2, asked: true);
    AskodoxEyesPlanRow? done;
    await _show(
        tester,
        StatefulBuilder(
            builder: (context, set) => AskodoxEyesPlanEdit(
                  row: row,
                  at: 1,
                  count: 3,
                  options: _options,
                  te: false,
                  shopPlan: _off,
                  picture: _jpeg,
                  onRow: (r) => set(() => row = r),
                  onDone: (r) => done = r,
                )));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesPlanPick-gate_count')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxEyesPlanEdit-2-yes')), findsNothing, reason: 'no line yet');
    final box = tester.getRect(find.byType(Image));
    await tester.tapAt(box.centerLeft + const Offset(20, 0));
    await tester.pump();
    await tester.tapAt(box.centerRight - const Offset(20, 0));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxEyesPlanEdit-2-yes')));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesPlanEdit-2-yes')));
    expect(done!.ready, isTrue);
    expect(done!.line, isA<AskodoxEyesLine>());
  });

  testWidgets('private rooms: nothing is ticked before, and no yes until one is', (tester) async {
    final picked = <int>{};
    await _show(
        tester,
        StatefulBuilder(
            builder: (context, set) => AskodoxEyesPlanPick(
                nos: const [1, 2], picked: picked, pictures: const {}, te: true, onPick: (n) => set(() => picked.add(n)), onYes: () {}, onNo: () {})));
    expect(find.byKey(const ValueKey('askodoxEyesPlanPick-yes')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesPlanMay-2')));
    await tester.pump();
    expect(picked, {2});
    expect(find.byKey(const ValueKey('askodoxEyesPlanPick-yes')), findsOneWidget);
  });
}
