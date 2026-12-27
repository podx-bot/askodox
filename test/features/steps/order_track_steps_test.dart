import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/order_track_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';

/// Owner 2026-11-25: My order in 3 pieces (made-up data only).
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

void main() {
  testWidgets('my order: where it is, steps + items, pay cash from the big button', (tester) async {
    final api = _Api((m, path, b) {
      final cash = m == 'POST' && path.endsWith('/pay-choice');
      return {
        'id': 'o1',
        'business_name': 'Test Hotel',
        'kind': 'takeaway',
        'stage': 'cooking',
        'stage_text': {'en': 'Being cooked', 'te': 'వండుతున్నారు'},
        'flow': ['placed', 'accepted', 'cooking', 'ready', 'done'],
        'timeline': [
          {'stage': 'placed', 'at': '2026-11-25T10:00:00'},
          {'stage': 'accepted', 'at': '2026-11-25T10:02:00'},
          {'stage': 'cooking', 'at': '2026-11-25T10:05:00'},
        ],
        'items': [
          {'name': 'Idli', 'qty': 2, 'price_paise': 3000}
        ],
        'estimate_paise': 6000,
        'pay_choice': cash ? 'cash' : null,
        'can_cancel': false,
      };
    });
    await _pump(tester, api, const AskodoxOrderTrackStepsScreen(orderId: 'o1'));
    expect(find.byKey(const Key('askodoxOrderTrackSteps')), findsOneWidget);
    expect(find.text('Being cooked'), findsOneWidget);
    expect(find.text('2 × Idli'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderTrackStepsPay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxOrderTrackStepsCash')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/order-desk/mine/o1/pay-choice'] as Map)['choice'], 'cash');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('owner 2026-12-12: a ready order shows "I got it"; one tap tells the shop', (tester) async {
    final api = _Api((m, path, b) {
      final got = m == 'POST' && path.endsWith('/received');
      return {
        'id': 'o2',
        'business_name': 'Test Shop',
        'kind': 'takeaway',
        'stage': got ? 'handed' : 'packed',
        'stage_text': {'en': got ? 'Handed over' : 'Packed', 'te': got ? 'అందజేశారు' : 'ప్యాక్'},
        'flow': ['placed', 'accepted', 'preparing', 'ready', 'packed', 'handed', 'done'],
        'timeline': const [],
        'items': const [],
        'estimate_paise': 0,
        'can_cancel': false,
      };
    });
    await _pump(tester, api, const AskodoxOrderTrackStepsScreen(orderId: 'o2'));
    final gotIt = find.byKey(const Key('askodoxOrderTrackStepsGotIt'));
    expect(gotIt, findsOneWidget);
    await tester.ensureVisible(gotIt);
    await tester.tap(gotIt);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls.containsKey('POST /api/pos/order-desk/mine/o2/received'), isTrue);
    expect(find.byKey(const Key('askodoxOrderTrackStepsGotIt')), findsNothing);
  });

  testWidgets('owner 2026-12-22: a pay-first order shows the shop\'s pay button and "I have paid", never cash', (tester) async {
    final api = _Api((m, path, b) {
      final said = m == 'POST' && path.endsWith('/paid');
      return {
        'id': 'o3',
        'business_name': 'Test Shop',
        'kind': 'takeaway',
        'stage': 'accepted',
        'stage_text': {'en': 'Accepted', 'te': 'ఒప్పుకున్నారు'},
        'flow': ['placed', 'accepted', 'preparing', 'ready', 'packed', 'handed', 'done'],
        'timeline': const [],
        'items': const [],
        'estimate_paise': 2000,
        'can_cancel': !said,
        'pay_when': 'first',
        'pay_first': {'state': said ? 'said' : 'pay', 'amount_paise': 2000, 'te': '₹20 కట్టండి', 'en': said ? 'Checking' : 'Pay 20'},
        'pay': [
          {'upi_link': 'upi://pay?pa=test@ybl&am=20.00'}
        ],
      };
    });
    await _pump(tester, api, const AskodoxOrderTrackStepsScreen(orderId: 'o3'));
    expect(find.byKey(const Key('askodoxOrderTrackStepsPayNow')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderTrackStepsPay')), findsNothing);
    final said = find.byKey(const Key('askodoxOrderTrackStepsSaidPaid'));
    await tester.ensureVisible(said);
    await tester.tap(said);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls.containsKey('POST /api/pos/order-desk/mine/o3/paid'), isTrue);
    expect(find.byKey(const Key('askodoxOrderTrackStepsPayNow')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  Map<String, Object?> delivery(String stage, {Map<String, Object?>? live}) => {
        'id': 'o4',
        'business_name': 'Test Shop',
        'kind': 'delivery',
        'source': 'shop_qr',
        'stage': stage,
        'stage_text': {'en': stage, 'te': stage},
        'flow': ['placed', 'accepted', 'preparing', 'ready', 'packed', 'out_for_delivery', 'delivered', 'done'],
        'timeline': const [],
        'items': const [],
        'estimate_paise': 0,
        'can_cancel': false,
        'track': {'url': 'https://askodox.test/t/abc', 'status': 'picked'},
        'shop_place': {'address': 'Main bazaar', 'lat': 16.36, 'lng': 80.84},
        if (live != null) 'live': live,
      };

  testWidgets('owner 2026-12-27: who brings it is on the map in the page, and the map goes when it is delivered', (tester) async {
    var order = delivery('packed');
    final api = _Api((m, path, b) => order);
    await _pump(tester, api, const AskodoxOrderTrackStepsScreen(orderId: 'o4'));
    expect(find.byType(AskodoxMap), findsNothing, reason: 'nobody brings it yet');
    expect(find.text('See where it is'), findsOneWidget);

    order = delivery('out_for_delivery', live: {
      'state': 'picked', 'minutes': 6,
      'shop': {'lat': 16.36, 'lng': 80.84}, 'drop': {'lat': 16.37, 'lng': 80.85}, 'rider_at': {'lat': 16.365, 'lng': 80.845},
    });
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<AskodoxMap>(find.byType(AskodoxMap)).marks, hasLength(3));
    expect(find.text('On the way to you · about 6 min'), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderTrackStepsTrackLink')), findsOneWidget, reason: 'the link page stays for sharing');
    expect(find.byKey(const Key('askodoxOrderTrackStepsWay')), findsNothing, reason: 'they come to the buyer');

    order = delivery('out_for_delivery', live: {'state': 'picked', 'shop': {'lat': 16.36, 'lng': 80.84}, 'drop': {'lat': 16.37, 'lng': 80.85}});
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<AskodoxMap>(find.byType(AskodoxMap)).marks, hasLength(2), reason: 'no recent point, no mark');
    expect(find.textContaining('not known right now'), findsOneWidget);

    order = delivery('delivered');
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AskodoxMap), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a parcel shows where the shop is and the way; who sits at its table is not told the way', (tester) async {
    Map<String, Object?> at(String kind, String source, Object? lat) => {
          ...delivery('preparing'), 'kind': kind, 'source': source, 'track': null, 'shop_place': {'address': 'Main bazaar', 'lat': lat, 'lng': lat == null ? null : 80.84},
        };
    var order = at('takeaway', 'shop_qr', 16.36);
    final api = _Api((m, path, b) => order);
    await _pump(tester, api, const AskodoxOrderTrackStepsScreen(orderId: 'o4'));
    expect(tester.widget<AskodoxMap>(find.byType(AskodoxMap)).moves, isFalse);
    expect(find.byKey(const Key('askodoxOrderTrackStepsWay')), findsOneWidget);

    order = at('takeaway', 'shop_qr', null);
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AskodoxMap), findsNothing);
    expect(find.byKey(const Key('askodoxOrderTrackStepsWay')), findsOneWidget, reason: 'the address alone is enough for the way');

    order = at('dine_in', 'table_qr', 16.36);
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('askodoxOrderTrackStepsWay')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
