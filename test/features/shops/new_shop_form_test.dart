import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shops/presentation/my_business_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path.split('?').first, null);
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

/// Owner phone 2026-12-15: "+ a new shop" opened the shop he already had, with the new-shop boxes far below it.
void main() {
  testWidgets('a new shop: its boxes are on screen at once, the state is filled, and the new shop is the one in view',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api((m, path, b) => switch ((m, path)) {
          ('POST', '/api/pos/businesses') => <String, Object?>{'id': 'biz_new', 'name': 'Test shop', 'role': 'owner'},
          ('GET', '/api/pos/businesses') => <String, Object?>{
              'businesses': [
                {'id': 'biz_old', 'name': 'Old shop', 'role': 'owner', 'state_code': '37'}
              ]
            },
          ('GET', '/api/pos/meta') => <String, Object?>{
              'states': {'36': 'Telangana', '37': 'Andhra Pradesh'}
            },
          _ => <String, Object?>{},
        });
    final container = ProviderContainer(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AskodoxMyBusinessScreen(startNew: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMyBusinessName')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMyBusinessShop')), findsNothing, reason: 'only the new-shop boxes');
    expect(find.text('Andhra Pradesh'), findsOneWidget, reason: "the old shop's state is filled in");

    await tester.enterText(find.byKey(const Key('askodoxMyBusinessName')), 'Test shop');
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.idle();
    expect(api.calls['POST /api/pos/businesses'],
        {'name': 'Test shop', 'state_code': '37', 'registration_type': 'unregistered'});
    expect(container.read(askodoxMoneyShopProvider), 'biz_new', reason: 'bills go to the shop just made');
    await tester.pumpWidget(const SizedBox());
  });
}
