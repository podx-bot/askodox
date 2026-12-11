
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/workforce_screens.dart';

/// Owner plan 2026-11-24 steps 3-6: authority finds + invites (no phone on cards). The worker's own page `/me/work` is the
/// 3-step page (test/features/steps/my_work_steps_test.dart); its old page was removed 2026-12-11 (tester advice 25).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

const _types = [
  {'key': 'delivery', 'en': 'Delivery', 'te': 'డెలివరీ'},
  {'key': 'cook', 'en': 'Cook', 'te': 'వంటవాళ్ళు'},
];

void main() {
  testWidgets('authority: cards without phone numbers, invite', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce/cards')) {
        return {
          'cards': [
            {'user': 'u9', 'name': 'Raju', 'work_types': [_types.first], 'town': 'Vuyyuru', 'jobs': 3, 'rating': 4.6},
          ],
        };
      }
      if (path.endsWith('/workforce/orders')) return {'orders': []};
      if (path.endsWith('/workforce')) {
        return {
          'authority': {'kind': 'gst', 'gstin': '37AAAAA0000A1Z5', 'address': 'Vuyyuru', 'agency': 0, 'assigned_money': 'cash'},
          'can_browse': true,
          'work_types': _types,
          'team': [],
          'adding_note': 'note',
          'udyam_help': 'free',
        };
      }
      return {'invited': true};
    });
    await _pump(tester, api, const AskodoxAuthorityTeamScreen(businessId: 's1'));
    await tester.tap(find.text('Find'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxWorkerCard-u9')), findsOneWidget);
    expect(find.textContaining('94000'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxWorkerInvite-u9')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls['POST /api/pos/businesses/s1/workforce/invite'], {'worker': 'u9', 'asks': ''});
    expect(tester.takeException(), isNull);
  });

}
