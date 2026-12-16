import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/bill_pad_logic.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/bill_steps_screen.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: the bill page has its own number pad (no phone keyboard) and fills itself from a photo.
class _Api implements ApiClient {
  final quick = <Map<String, Object?>>[];
  Map<String, Object?> goods = const {};

  static final _rows = [
    for (final (id, name, no, price, unit) in const [
      ('tea', 'Tea', 1, 1000, 'pcs'),
      ('cof', 'Coffee', 2, 1500, 'pcs'),
      ('chk', 'Chicken', 3, 24000, 'kg'),
    ])
      {'id': id, 'name': name, 'unit': unit, 'price_paise': price, 'item_no': no, 'available': true, 'price_includes_tax': true, 'active': true},
  ];

  Future<ApiResult<T>> _go<T>(String path, Object? body) async {
    Object? out = <String, Object?>{};
    if (path.endsWith('/desk/menu')) out = {'items': _rows};
    if (path.endsWith('/products')) out = {'products': _rows};
    if (path == '/api/me/payment-methods') out = {'methods': []};
    if (path.endsWith('/camera-work/goods')) out = goods;
    if (path.endsWith('/quick-bill')) {
      quick.add(Map<String, Object?>.from(body! as Map));
      out = {'id': 'inv1', 'number': 'B/1', 'totals': {'grand_total_paise': 5500}, 'pending_paise': 0};
    }
    return ApiSuccess(out as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

class _Camera implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async =>
      [ChatAttachment(name: 'tray.jpg', bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/jpeg')];
}

Future<void> _pump(WidgetTester tester, _Api api, {Size size = const Size(360, 780)}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxMediaPickerProvider.overrideWithValue(_Camera()),
    ],
    child: const MaterialApp(home: AskodoxBillStepsScreen(businessId: 'b1')),
  ));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, List<String> keys) async {
  for (final k in keys) {
    final pad = find.byKey(Key('askodoxPadKey-$k'));
    final target = pad.evaluate().isNotEmpty ? pad : find.byKey(Key('askodoxBillTile-$k'));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
  }
}

void main() {
  setUp(AskodoxFastBillDesk.resetForTests);

  test('pad rules: counts, weights, grams, the count said first', () {
    String type(String keys, String unit) => keys.split('').fold('', (now, k) => askodoxPadPress(now, k, unit));
    expect(askodoxPadMilli(type('12', 'pcs'), 'pcs'), 12000);
    expect(type('1234', 'pcs'), '123', reason: 'never thousands of a thing by a slip');
    expect(type('1.5', 'pcs'), '15', reason: 'no dot for counted things');
    expect(askodoxPadMilli(type('1.5', 'kg'), 'kg'), 1500);
    expect(askodoxPadMilli(type('1.', 'kg'), 'kg'), 1000);
    expect(askodoxPadMilli(type('.25', 'kg'), 'kg'), 250);
    expect(askodoxPadMilli(type('250', 'kg'), 'kg'), 250, reason: '250 = grams');
    expect(askodoxPadMilli(type('250', 'g'), 'g'), 250000);
    expect(askodoxPadPress('12', 'del', 'pcs'), '1');
    expect(askodoxPadCountFirst('2', 'pcs'), 2000);
    expect(askodoxPadCountFirst('500', 'pcs'), isNull, reason: 'Rs 500, not 500 teas');
    expect(askodoxPadCountFirst('500', 'kg'), 500);
    expect(askodoxPadCountFirst('', 'pcs'), isNull);
  });

  testWidgets('item then count, and count then item: no keyboard, the right total', (tester) async {
    await _pump(tester, _Api());
    expect(find.byKey(const Key('askodoxBillPad')), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await _press(tester, ['cof', '2', 'tea', '3']);
    expect(find.text('Cash · ₹60'), findsOneWidget);
    expect(find.text('Tea · 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsClear')));
    await tester.pump();
    await _press(tester, ['2', 'cof', '3', 'tea']);
    expect(find.text('Cash · ₹60'), findsOneWidget);
    await _press(tester, ['tea', 'del', 'del']);
    expect(find.text('Cash · ₹50'), findsOneWidget, reason: 'a tap adds one, del takes one away');
  });

  testWidgets('a weight on the pad: 250 = 250 g', (tester) async {
    await _pump(tester, _Api());
    await _press(tester, ['chk', '2', '5', '0']);
    expect(find.text('Chicken · 250 g'), findsOneWidget);
    expect(find.text('Cash · ₹60'), findsOneWidget);
  });

  testWidgets('only an amount, then Cash: a bill with one line and no item name', (tester) async {
    final api = _Api();
    await _pump(tester, api);
    await _press(tester, ['5', '5']);
    expect(find.text('Cash · ₹55'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillFastCash')));
    await tester.pumpAndSettle();
    expect(api.quick.single['lines'], [
      {'name': '', 'amount_paise': 5500}
    ]);
    expect(find.byKey(const Key('askodoxBillSteps3')), findsOneWidget);
  });

  testWidgets('Show: clear things are on the tiles, lookalikes are asked, nothing is billed by the camera', (tester) async {
    final api = _Api()
      ..goods = {
        'read': true,
        'items': [
          {'product_id': 'cof', 'count': 2, 'weigh': false},
        ],
        'asks': [
          {'count': 3, 'name': 'cup', 'product_ids': ['tea', 'cof']},
        ],
        'others': [],
      };
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('askodoxBillShow')));
    await tester.pumpAndSettle();
    expect(find.text('I see 3 — which item?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillAskItem-tea')));
    await tester.pumpAndSettle();
    expect(find.text('Cash · ₹60'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(api.quick, isEmpty);
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
  });

  testWidgets('a small phone: pad, tiles and the bill card fit', (tester) async {
    await _pump(tester, _Api(), size: const Size(320, 568));
    await _press(tester, ['cof', '2']);
    await tester.tap(find.byKey(const Key('askodoxBillFastCash')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
