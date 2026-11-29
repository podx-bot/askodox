import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAppActionRoute;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/order_split_screen.dart';

/// Canvas "Order" (owner 2026-11-29): a spoken order -> parts -> usual person -> tasks (made-up data only).
class _Api implements ApiClient {
  final calls = <String>[];
  final bodies = <Object?>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    bodies.add(body);
    final p = path.split('?').first;
    Object reply = {'ok': true};
    if (p.endsWith('/attendance/today')) {
      reply = {
        'people': [
          {'ref': '1111', 'name': 'Ravi', 'role': 'kitchen'},
          {'ref': '2222', 'name': 'Sita', 'role': 'attendant'},
        ]
      };
    } else if (p.endsWith('/tasks/chips')) {
      reply = {
        'chips': [
          {'chip': 'chicken biryani', 'title': 'Chicken biryani × 2', 'ref': '1111'},
          {'chip': 'packets', 'title': 'Packets', 'ref': '2222'},
        ]
      };
    }
    return ApiSuccess(reply as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

void main() {
  test('parts of a spoken order and who usually does them', () {
    expect(askodoxOrderSplitLines('4 chicken biryani, 2 extra packets and 1 kilo mutton, order quick'),
        ['4 chicken biryani', '2 extra packets', '1 kilo mutton']);
    final chips = [
      {'title': 'Chicken biryani × 2', 'ref': '1111'},
      {'title': 'Packets', 'ref': '2222'},
    ];
    expect(askodoxOrderSplitPerson('4 chicken biryani', chips), '1111');
    expect(askodoxOrderSplitPerson('2 extra packets', chips), '2222');
    expect(askodoxOrderSplitPerson('1 kilo mutton', chips), '');
    expect(askodoxAppActionRoute('/my-shop/split', '4 biryani'), '/my-shop/split?say=4+biryani');
  });

  testWidgets('OK sends each part with a person as a task; the counter part sends nothing', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final api = _Api();
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: const MaterialApp(
          home: AskodoxOrderSplitScreen(businessId: 'b1', said: '4 chicken biryani, 2 extra packets, 1 kilo mutton')),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOrderSplitCard')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxOrderSplitRow-2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderSplitSend')));
    await tester.pumpAndSettle();
    final tasks = [for (final (i, c) in api.calls.indexed) if (c == 'POST /api/pos/businesses/b1/tasks') api.bodies[i]];
    expect(tasks.length, 2);
    expect((tasks.first as Map)['ref'], '1111');
    expect((tasks.last as Map)['ref'], '2222');
    expect(find.byKey(const Key('askodoxOrderSplitDone')), findsOneWidget);
  });
}
