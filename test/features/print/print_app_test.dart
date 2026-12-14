import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/shop_page_names.dart';
import 'package:podx/features/print/print_customer_screen.dart';
import 'package:podx/features/print/print_logic.dart';
import 'package:podx/features/print/print_order_card.dart';
import 'package:podx/features/print/print_setup_screen.dart';
import 'package:podx/features/print/print_track_card.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// QR print, the app piece (owner 2026-12-13, design docs/designs/qr-print 15.10). Made-up data only.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final uploads = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null);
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
      {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async {
    uploads.add(fileName);
    return ApiSuccess(Uri.parse('$path/pf_tok${uploads.length}?pages=3&kind=pdf'));
  }
}

class _Picker implements AskodoxMediaPicker {
  final sources = <String>[];
  @override
  Future<List<ChatAttachment>> pick(String source) async {
    sources.add(source);
    return [ChatAttachment(name: 'notes.pdf', bytes: Uint8List.fromList(const [37, 80, 68, 70]), mimeType: 'application/pdf')];
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

const _biz = 'biz_print01';

AskodoxJson _info() => {
      'business_id': _biz,
      'name': 'Test Xerox',
      'code': 'ASKODOX-ORDER:$_biz',
      'open': true,
      'ready': true,
      'rates': [
        {'colour': 'bw', 'sides': 1, 'size': 'A4', 'price_paise': 200, 'name': 'B&W print A4 · one side'},
        {'colour': 'colour', 'sides': 1, 'size': 'A4', 'price_paise': 1000, 'name': 'Colour print A4 · one side'},
      ],
      'limits': {'files': 10, 'copies': 50},
    };

void main() {
  test('order code -> shop, app link -> print page, one page name apart from Printer', () {
    expect(askodoxPrintShopOfCode('ASKODOX-ORDER:biz_abc123'), 'biz_abc123');
    expect(askodoxPrintShopOfCode('ASKODOX-ORDER:biz_abc123:tbl_1'), 'biz_abc123');
    expect(askodoxPrintShopOfCode('hello'), '');
    expect(askodoxPrintLinkRoute('/s/ravi-xerox/print'), '/order-desk/print?slug=ravi-xerox');
    expect(askodoxPrintLinkRoute('/s/ravi-xerox'), isNull);
    expect(askodoxShopPageName('/pos/A/print'), ('Print orders', 'ప్రింట్ ఆర్డర్లు'));
    expect(askodoxShopPageName('/pos/A/printer'), ('Printer', 'ప్రింటర్'));
    expect(askodoxShopPageName('/my-shop/print'), ('Print orders', 'ప్రింట్ ఆర్డర్లు'));
    expect(askodoxPrintPosterUrl('ravi'), 'https://askodox.com/s/ravi/print');
  });

  testWidgets('customer: file -> how -> the server total -> send opens the order', (tester) async {
    _phone(tester);
    final api = _Api((m, path, b) {
      if (m == 'GET' && path == '/api/pos/order-desk/$_biz/print') return _info();
      if (m == 'GET' && path.contains('/print/files/')) return {'token': 'pf_tok1', 'draft': 'pd_1'};
      if (path.endsWith('/print/quote')) {
        return {
          'total_paise': 600,
          'summary': '3 pages B&W',
          'pay': 'counter',
          'lines': [
            {'qty': 3, 'name': 'B&W print A4', 'line_total_paise': 600}
          ],
        };
      }
      if (path == '/api/pos/order-desk/orders') return {'id': 'o77'};
      return <String, Object?>{};
    });
    final picker = _Picker();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (c, s) => const AskodoxPrintOrderScreen(code: 'ASKODOX-ORDER:$_biz')),
      GoRoute(path: '/order-desk/track/:oid', builder: (c, s) => Text('track ${s.pathParameters['oid']}')),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxMediaPickerProvider.overrideWithValue(picker),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintOrder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintPickFile')));
    await tester.pumpAndSettle();
    expect(picker.sources, ['files']);
    expect(api.uploads, ['notes.pdf']);
    expect(find.byKey(const Key('askodoxPrintFile-0')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintNext')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintHow-0')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintHere-yes')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxPrintQuote')));
    await tester.pumpAndSettle();
    final quoted = api.calls['POST /api/pos/order-desk/$_biz/print/quote'] as Map;
    expect(quoted['draft'], 'pd_1');
    expect(quoted['pay'], 'counter');
    expect((quoted['files'] as List).single, containsPair('token', 'pf_tok1'));
    expect(find.byKey(const Key('askodoxPrintTotal')), findsOneWidget);
    expect(find.textContaining('6'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxPrintSend')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/order-desk/orders'] as Map;
    expect(sent['code'], 'ASKODOX-ORDER:$_biz');
    expect((sent['print'] as Map)['seen_total'], 600);
    expect(find.text('track o77'), findsOneWidget);
  });

  testWidgets('shop: a paid print order -> Print claims it; a printing one -> Printed', (tester) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({askodoxPrintDownloadsSeenKey: true});
    AskodoxJson order(String stage, String state, {bool sent = false}) => {
          'id': 'o5',
          'stage': stage,
          'customer_name': 'Ravi',
          'print': {
            'token': 7,
            'pay_mode': 'first',
            'total_paise': 1200,
            'summary': '6 pages B&W',
            'state': state,
            'ready_to_print': state == 'ready',
            'billed': true,
            'sent': sent,
            'files': [
              {'fid': 'f1', 'name': 'notes.pdf', 'kind': 'pdf', 'pages': 3, 'range': 'all', 'copies': 2, 'colour': 'bw',
               'sides': 1, 'size': 'A4'}
            ],
          },
        };
    final api = _Api((m, path, b) => path.endsWith('/print/claim')
        ? {'order_id': 'o5', 'stage': 'preparing', 'link': {'url': '/api/pos/print/f/x.y'}}
        : <String, Object?>{});
    var reloads = 0;
    Future<void> reload() async => reloads++;
    Future<void> show(AskodoxJson o) => tester.pumpWidget(ProviderScope(
          overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
          child: MaterialApp(
              home: Scaffold(body: AskodoxPrintOrderCard(businessId: 'b1', order: o, onChanged: reload))),
        ));
    await show(order('accepted', 'ready'));
    expect(find.byKey(const Key('askodoxPrintCard-o5')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPrintMoney-o5')), findsNothing, reason: 'billed = money already in');
    await tester.tap(find.byKey(const Key('askodoxPrintClaim-o5')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/orders/o5/print/claim'), isTrue);
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/orders/o5/print/ok'), isFalse,
        reason: 'money in = ready, no extra print ok');
    expect(reloads, 1);
    await show(order('preparing', 'printing', sent: true));
    await tester.tap(find.byKey(const Key('askodoxPrintPrinted-o5')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/orders/o5/print/printed'), isTrue);
  });

  testWidgets('shop: money not in yet -> Print asks first; no = nothing sent', (tester) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({askodoxPrintDownloadsSeenKey: true});
    final api = _Api((m, path, b) => <String, Object?>{});
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(
          home: Scaffold(
              body: AskodoxPrintOrderCard(businessId: 'b1', onChanged: () async {}, order: const {
        'id': 'o6',
        'stage': 'accepted',
        'print': {'token': 8, 'pay_mode': 'first', 'total_paise': 400, 'state': 'waiting_money', 'files': []},
      }))),
    ));
    expect(find.byKey(const Key('askodoxPrintMoney-o6')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintClaim-o6')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintRiskNo')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintRiskNo')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.contains('/print/')), isEmpty);
  });

  testWidgets('setup: rates said -> preview -> yes saves; computer code -> which one -> yes pairs', (tester) async {
    _phone(tester);
    var saved = false;
    final api = _Api((m, path, b) {
      if (m == 'PUT' && path.endsWith('/print/rates')) {
        saved = true;
        return {'saved': true};
      }
      if (m == 'GET' && path == '/api/pos/businesses/b1') {
        return {'id': 'b1', 'name': 'Test Xerox', 'my_role': 'owner', 'permissions': ['sell', 'reports']};
      }
      if (m == 'GET' && path.endsWith('/print/rates')) {
        return {
          'rates': [
            if (saved) {'colour': 'bw', 'sides': 1, 'size': 'A4', 'price_paise': 200, 'name': 'B&W print A4', 'name_te': 'B&W'}
          ],
          'suggestions': {'bw:1:A4': 150},
          'ready': false,
        };
      }
      if (path.endsWith('/print/rates/preview')) {
        return {
          'rows': [
            {'colour': 'bw', 'sides': 1, 'size': 'A4', 'price_paise': 200, 'name': 'B&W print A4 · one side', 'name_te': 'B&W'}
          ],
          'unparsed': [],
          'gst_needed': false,
        };
      }
      if (m == 'GET' && path.contains('/desk/orders')) return {'orders': []};
      if (m == 'GET' && path.endsWith('/print/devices')) return {'devices': []};
      if (path.endsWith('/print/devices/preview')) return {'browser': 'Chrome', 'os': 'Windows', 'seconds_ago': 4};
      if (path.endsWith('/print/devices')) return {'id': 'd1', 'state': 'asked', 'line': 'ok'};
      if (m == 'GET' && path.endsWith('/link')) return {'link': null, 'suggested_slug': 'test-xerox'};
      return <String, Object?>{};
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: const MaterialApp(home: AskodoxPrintSetupScreen(businessId: 'b1')),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPrintSetupRatesText')), 'B&W 2');
    await tester.tap(find.byKey(const Key('askodoxPrintSetupRates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintSetupPreview')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxPrintSetupRatesYes')));
    await tester.tap(find.byKey(const Key('askodoxPrintSetupRatesYes')));
    await tester.pumpAndSettle();
    final put = api.calls['PUT /api/pos/businesses/b1/print/rates'] as Map;
    expect(put['answer'], 'yes');
    expect((put['rows'] as List).single, containsPair('price_paise', 200));
    expect(find.byKey(const Key('askodoxPrintSetupRate-bw-1-A4')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxPrintSetupToQr')));
    await tester.tap(find.byKey(const Key('askodoxPrintSetupToQr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintSetupUpi')), findsOneWidget, reason: 'rates but no owner UPI yet');
    expect(find.byKey(const Key('askodoxPrintSetupLinkYes')), findsOneWidget, reason: 'no shop link: one yes makes it');
    await tester.pump(const Duration(seconds: 6)); // the "Rates saved" note goes
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPrintSetupToPc')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPrintSetupCode')), '123456');
    await tester.tap(find.byKey(const Key('askodoxPrintSetupDevice')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chrome · Windows'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxPrintSetupPcYes')));
    await tester.tap(find.byKey(const Key('askodoxPrintSetupPcYes')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/print/devices'] as Map)['code'], '123456');
    expect(find.byKey(const Key('askodoxPrintSetupAutoLater')), findsOneWidget);
  });

  testWidgets('customer track: token big, exact amount with paise, "I have paid" tells the shop', (tester) async {
    _phone(tester);
    final api = _Api((m, path, b) => path.endsWith('/print/pay')
        ? {'amount_paise': 1203, 'payee': 'Test Xerox', 'upi_id': 'shop@upi', 'upi_link': 'upi://pay?pa=shop@upi&am=12.03'}
        : {'ok': true});
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: AskodoxPrintTrackCard(orderId: 'o9', order: const {
        'stage': 'accepted',
        'print': {'token': 12, 'pay_mode': 'first', 'total_paise': 1200, 'state': 'waiting_money', 'files': []},
      })))),
    ));
    expect(find.text('12'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPrintPay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPrintPayAmount')), findsOneWidget);
    expect(find.textContaining('12.03'), findsOneWidget, reason: 'the paise let the payment voice match it');
    await tester.ensureVisible(find.byKey(const Key('askodoxPrintPaid')));
    await tester.tap(find.byKey(const Key('askodoxPrintPaid')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/order-desk/mine/o9/print/paid'), isTrue);
  });
}
