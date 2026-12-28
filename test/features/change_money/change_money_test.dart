import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/change_money/change_money.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

/// Owner 2026-12-25: the change of a cash order, the same figures on both phones (made-up data only).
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

AskodoxJson _change({String door = '', int note = 0, int given = 0, int back = 0, String has = '', bool can = true}) => {
      'due_paise': 40000,
      'note_paise': note,
      'exact': false,
      'carry_paise': note > 40000 ? note - 40000 : 0,
      'has': has,
      'door': door,
      'given_paise': given,
      'back_paise': back,
      'claim_paise': 0,
      'chips': [50000, 100000],
      'can_note': can,
    };

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
  ));
  await tester.pump();
}

void main() {
  test('the round amounts are the same as the server\'s', () {
    expect(askodoxCashNotes(40000), [50000, 100000]);
    expect(askodoxCashNotes(13000), [20000, 50000, 100000]);
    expect(askodoxCashNotes(50000), [60000, 100000]);
  });

  testWidgets('the customer says 1000 before', (tester) async {
    final api = _Api((m, p, b) => {'change': _change(note: 100000)});
    var read = 0;
    await _pump(tester, api, AskodoxChangeCard(orderId: 'o1', change: _change(), te: true, onChanged: () async => read++));
    await tester.tap(find.byKey(const Key('askodoxCashNote-100000')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/order-desk/mine/o1/cash-note'], {'note_paise': 100000});
    expect(read, 1);
  });

  testWidgets('at the door the customer sees the figures and answers yes / change / no', (tester) async {
    final api = _Api((m, p, b) => {'change': _change(door: 'agreed')});
    await _pump(tester, api,
        AskodoxChangeCard(orderId: 'o1', change: _change(door: 'asked', given: 100000, back: 60000, can: false), te: true, onChanged: () async {}));
    expect(find.text('₹600'), findsOneWidget);
    expect(find.textContaining('ఆపు'), findsNothing);
    for (final w in ['వచ్చింది', 'నేను ఇచ్చింది వేరే', 'ఇంకా రాలేదు']) {
      expect(find.text(w), findsOneWidget); // "did it come?" is answered, not approved (owner 2026-12-28)
    }
    await tester.tap(find.byKey(const Key('askodoxChangeEdit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxCashNote-50000')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/order-desk/mine/o1/change'],
        {'answer': 'change', 'seen_given_paise': 100000, 'seen_back_paise': 60000, 'given_paise': 50000});
    await tester.tap(find.byKey(const Key('askodoxChangeYes')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/order-desk/mine/o1/change'] as Map)['answer'], 'yes');
  });

  testWidgets('the delivery person carries the change, writes what was given, and may finish without an answer', (tester) async {
    final api = _Api((m, p, b) => p.endsWith('/door')
        ? {'change': _change(door: 'asked', given: 100000, back: 60000)}
        : p.endsWith('/change')
            ? {'change': _change(note: 100000, has: 'yes')}
            : {'running': [], 'change_open': []});
    bool? go;
    await _pump(
        tester,
        api,
        Builder(
            builder: (context) => Column(children: [
                  AskodoxRiderChange(jobId: 'j1', change: _change(note: 100000), te: true),
                  TextButton(
                      onPressed: () async => go = await askodoxCashAtDoor(context, jobId: 'j1', change: _change(note: 100000), te: true),
                      child: const Text('open')),
                ])));
    await tester.tap(find.byKey(const Key('askodoxRiderChange-yes')));
    await tester.pump();
    expect(api.calls['POST /api/me/delivery-jobs/j1/change'], {'has': 'yes'});
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCashNote-100000')).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.calls['POST /api/me/delivery-jobs/j1/door'], {'given_paise': 100000, 'no_change': false});
    expect(find.byKey(const Key('askodoxDoor-asked')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDoorFinish')));
    await tester.pumpAndSettle();
    expect(go, isTrue);
  });
}
