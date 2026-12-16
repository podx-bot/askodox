import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/fast_bill_widgets.dart';
import 'package:podx/features/fast_bill/quick_items_logic.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_commands.dart';
import 'package:podx/features/steps/presentation/desk_menu_steps_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: items added / changed by one sentence, as fast as the bill. Made-up data only.
const _menu = [
  AskodoxPosItemRef(id: 'tea', name: 'Tea', unit: 'pcs'),
  AskodoxPosItemRef(id: 'sam', name: 'Samosa', unit: 'pcs'),
  AskodoxPosItemRef(id: 'gin', name: 'Ginger Tea', unit: 'pcs'),
];

class _Api implements ApiClient {
  final calls = <(String, Object?)>[];
  List<Map<String, Object?>> parsed = const [];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add(('$method $path', body));
    final Object? out = path.endsWith('/desk/menu/parse')
        ? {'items': parsed, 'gst': false}
        : path.split('?').first.endsWith('/desk/menu')
            ? {
                'items': [
                  {'id': 'tea', 'name': 'Tea', 'unit': 'pcs', 'price_paise': 1000, 'item_no': 1, 'available': true},
                  {'id': 'sam', 'name': 'Samosa', 'unit': 'pcs', 'price_paise': 1200, 'item_no': 2, 'available': true},
                ],
              }
            : <String, Object?>{'created': 1, 'updated': 1};
    return ApiSuccess(out as T);
  }

  List<Object?> sent(String end) => [for (final (k, b) in calls) if (k.startsWith('POST') && k.endsWith(end)) b];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, _Api api) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: const MaterialApp(home: AskodoxDeskMenuStepsScreen(businessId: 'b1')),
  ));
  await tester.pumpAndSettle();
}

Future<void> _say(WidgetTester tester, String words) async {
  tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onWords(words, true);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  test('"over today" / "back" for one or more items; anything unexplained is not guessed', () {
    final over = askodoxHearStock('సమోసా ఈరోజు లేదు', _menu)!;
    expect(over.items.map((i) => i.id), ['sam']);
    expect(over.available, isFalse);
    expect(askodoxHearStock('samosa is back', _menu)!.available, isTrue);
    expect(askodoxHearStock('zebra is over', _menu), isNull);
    expect(askodoxHearStock('టీ రేటు ఎంత', _menu), isNull);
    expect(askodoxHearStock('two tea', _menu), isNull);
  });

  test('rates: order words go, a name with no rate is kept, the same item is never made twice', () {
    expect(askodoxRatesText('టీ రేటు 12 చేయి'), 'టీ 12');
    expect(askodoxNamesWithoutRate('టీ 10, కాఫీ 15, సమోసా'), ['సమోసా']);
    expect(askodoxNamesWithoutRate('టీ 10 రూపాయలు'), isEmpty);
    expect(askodoxSameItem('టీ', _menu)?.id, 'tea');
    expect(askodoxSameItem('lemon tea', _menu), isNull, reason: 'a new item, not "Tea"');
  });

  test('saved by itself only when every rate is there and no rate jumps', () {
    expect(askodoxRatesClear([(name: 'Tea', pricePaise: 1200, oldPaise: 1000)]), isTrue);
    expect(askodoxRatesClear([(name: 'Tea', pricePaise: 12000, oldPaise: 1000)]), isFalse);
    expect(askodoxRatesClear([(name: 'Dosa', pricePaise: 0, oldPaise: 0)]), isFalse);
    expect(askodoxRatesClear(const []), isFalse);
  });

  testWidgets('"tea 12, coffee 15": held 5 seconds, then saved -- no check page', (tester) async {
    final api = _Api()
      ..parsed = [
        {'name': 'టీ', 'price_paise': 1200, 'unit': 'pcs'},
        {'name': 'కాఫీ', 'price_paise': 1500, 'unit': 'pcs'},
      ];
    await _pump(tester, api);
    await _say(tester, 'టీ 12, కాఫీ 15');
    expect(find.byKey(const Key('askodoxHeldCard')), findsOneWidget);
    expect(api.sent('/desk/menu/import'), isEmpty);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    final items = (api.sent('/desk/menu/import').single! as Map)['items'] as List;
    expect([for (final i in items) (i as Map)['name']], ['Tea', 'కాఫీ'], reason: '"టీ" is the Tea the shop has');
  });

  testWidgets('Cancel: nothing is saved; a missing rate opens the check page', (tester) async {
    final api = _Api()
      ..parsed = [
        {'name': 'Dosa', 'price_paise': 5000, 'unit': 'plate'},
      ];
    await _pump(tester, api);
    await _say(tester, 'dosa 50');
    await tester.tap(find.byKey(const Key('askodoxHeldCancel')));
    await tester.pump(const Duration(seconds: 8));
    expect(api.sent('/desk/menu/import'), isEmpty);
    await _say(tester, 'dosa 50, idli');
    expect(find.byKey(const Key('askodoxDeskMenuSteps2')), findsOneWidget);
  });

  testWidgets('"samosa is over today" switches it off after the 5 seconds', (tester) async {
    final api = _Api();
    await _pump(tester, api);
    await _say(tester, 'samosa is over today');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect((api.sent('/desk/menu/sam/availability').single! as Map)['available'], false);
  });
}
