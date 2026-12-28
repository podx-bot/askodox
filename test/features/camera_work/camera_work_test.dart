import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_work/camera_work_logic.dart';
import 'package:podx/features/camera_work/camera_work_screen.dart';
import 'package:podx/features/guide/eye_bar.dart' show AskodoxEyeBarWords;
import 'package:podx/features/guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';

/// Owner 2026-12-11 "కెమెరా ముందర పెట్టుకుంటే ఆ పనులు అయిపోవాలి": a bill / packet / returned bill / shop video shown to
/// the camera is read, shown as one card, and saved only after అవును. The video asks "with voice, or just video?".
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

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
          {required List<int> bytes,
          required String fileName,
          ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

class _Picker implements AskodoxMediaPicker {
  _Picker(this.files);
  final List<ChatAttachment> files;
  @override
  Future<List<ChatAttachment>> pick(String source) async => files;
}

const _b = '/api/pos/businesses/b1/camera-work';
final _jpg = Uint8List.fromList(List.filled(64, 7));

Map<String, Object?> _sale() => {
      'kind': 'sale_slip',
      'alternatives': ['product', 'supplier_bill', 'issued_bill'],
      'photo_sha256': 'abc',
      'read': {
        'card_nonce': 'cam-123456789',
        'bill_no': '42',
        'bill_date': '2026-12-11',
        'pay_proposal': 'cash',
        'missing_permissions': <Object?>[],
        'customer': {'name': '', 'phone': ''},
        'lines': [
          {
            'name': 'Rice 1kg',
            'product_id': 'p1',
            'product_name': 'Rice 1kg',
            'sure': true,
            'qty_milli': 2000,
            'unit': 'pcs',
            'unit_price_paise': 6000,
            'slip_price_paise': 6000,
            'rate_bp': 500,
            'blocked': ''
          },
          {
            'name': 'Dal',
            'product_id': null,
            'sure': false,
            'qty_milli': 1000,
            'unit': 'kg',
            'unit_price_paise': 12000,
            'slip_price_paise': 12000,
            'rate_bp': 0,
            'blocked': ''
          },
        ],
      },
    };

final _spoken = <String>[];

Future<_Api> _pump(WidgetTester tester, Object? Function(String, String, Object?) reply,
    {List<ChatAttachment> files = const [], AskodoxCameraWorkPhoto? photo}) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  _spoken.clear();
  final api = _Api(reply);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => const AskodoxCameraWorkScreen(businessId: 'b1')),
    GoRoute(path: '/pos/:id/invoices', builder: (_, __) => const Scaffold(body: Text('BILLS'))),
    GoRoute(path: '/pos/:id/returns', builder: (_, __) => const Scaffold(body: Text('RETURNS'))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxMediaPickerProvider.overrideWithValue(_Picker(files)),
      askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
      if (photo != null) askodoxCameraWorkPhotoProvider.overrideWith((ref) => photo),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return api;
}

Object? _kinds(String m, String p) => p == '$_b/kinds'
    ? {
        'kinds': [
          {'kind': 'product', 'line': 'Show a packet: it is added to the items.', 'chip': 'Packet'},
        ]
      }
    : null;

void main() {
  group('rules', () {
    test('yes / no from a word or a phrase (a heard stop word too)', () {
      expect(askodoxCameraChoiceOf('అవును'), 'yes');
      expect(askodoxCameraChoiceOf('కాదు'), 'no');
      expect(askodoxCameraChoiceOf('ఆపు'), 'no'); // heard-word: still heard, as కాదు
      expect(askodoxCameraChoiceOf('yes'), 'yes');
      expect(askodoxCameraChoiceOf('rice two kilos'), '');
    });

    test('a kind said in words answers "which bill / what is it?"', () {
      expect(askodoxCameraKindFromWords('సప్లయర్ బిల్లు'), 'supplier_bill');
      expect(askodoxCameraKindFromWords('కస్టమర్ రిటర్న్ తెచ్చాడు'), 'issued_bill');
      expect(askodoxCameraKindFromWords('మనం అమ్మిన బిల్లు'), 'sale_slip');
      expect(askodoxCameraKindFromWords('ఇది మెనూ'), 'menu_board');
      expect(askodoxCameraKindFromWords('అవును'), '');
      expect(askodoxCameraCheckLine('supplier_bill', 'sale_slip', true), contains('మన అమ్మకం బిల్లు కావచ్చు'));
    });

    test('"no" on the payment moves cash -> UPI -> credit -> cash', () {
      expect(askodoxCameraNextPay('cash'), 'upi');
      expect(askodoxCameraNextPay('upi'), 'credit');
      expect(askodoxCameraNextPay('credit'), 'cash');
    });

    test('a sale line with a missing price, an unsure match or an unknown tax rate is not ready', () {
      final l = CameraSaleLine({'name': 'x', 'product_id': 'p', 'sure': false, 'qty_milli': 1000});
      expect(l.missing, containsAll(['price', 'match']));
      l
        ..pricePaise = 100
        ..sure = true;
      expect(l.missing, isEmpty);
      final n = CameraSaleLine({'name': 'y', 'qty_milli': 1000, 'unit_price_paise': 100, 'ask_rate': true});
      expect(n.missing, ['rate']);
      final s = CameraSaleLine(
          {'name': 'z', 'product_id': 'p', 'sure': true, 'qty_milli': 1, 'unit_price_paise': 1, 'blocked': 'serials'});
      expect(s.missing, ['serials']);
    });

    test('a walk-in return is always a refund; a dues customer gets it off the dues', () {
      final read = <String, Object?>{
        'card_nonce': 'camr-1',
        'invoice_id': 'i1',
        'walk_in': true,
        'refund_proposal': {'how': 'refund', 'method': 'upi'}
      };
      final lines = [
        CameraReturnLine({'line_no': 1, 'left_milli': 2000})
      ];
      final body = askodoxCameraReturnBody(read, lines, refund: false);
      expect(body['refund_how'], 'refund');
      expect(body['refund_method'], 'upi');
      expect(body['lines'], [
        {'line_no': 1, 'qty_milli': 2000, 'restock': true}
      ]);
      final owes = askodoxCameraReturnBody({...read, 'walk_in': false}, lines, refund: false);
      expect(owes['refund_how'], 'dues');
    });

    test('the reel asks by clip before the items are added, by name after', () {
      final items = [
        {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'},
        {'name': 'No scene', 'price_paise': 100},
      ];
      final before = askodoxCameraReelBody(items, voice: true, te: true, added: false);
      expect(before['items'], [
        {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'}
      ]);
      expect(before['by_name'], false);
      final after = askodoxCameraReelBody(items, voice: false, te: false, added: true);
      expect(after['items'], [
        {'name': 'Cake', 'price_paise': 50000}
      ]);
      expect(after['by_name'], true);
      expect(after['lang'], 'en');
    });
  });

  testWidgets('a hand slip from the chat: the card, change -> UPI, the new item ok, yes bills it', (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '$_b/read') return _sale();
      if (p == '$_b/sale') return {'number': 'INV-7', 'total_paise': 24000};
      return _kinds(m, p);
    }, photo: AskodoxCameraWorkPhoto(bytes: _jpg, mimeType: 'image/jpeg', at: DateTime.now()));
    expect(api.calls.containsKey('POST $_b/read'), isTrue);
    expect(find.byKey(const Key('askodoxCameraWorkCardTitle')), findsOneWidget);
    expect(find.text('Our own sale bill'), findsOneWidget);
    expect(find.textContaining('Cash'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkEdit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment: UPI'), findsOneWidget);
    expect(api.calls.containsKey('POST $_b/sale'), isFalse); // nothing saved before yes
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST $_b/sale']! as Map;
    expect(body['pay'], 'upi');
    expect(body['card_nonce'], 'cam-123456789');
    expect((body['lines'] as List).length, 2);
    expect((body['lines'] as List).first, containsPair('product_id', 'p1'));
    expect(find.byKey(const Key('askodoxCameraWorkDone')), findsOneWidget);
    expect(find.textContaining('INV-7'), findsOneWidget);
  });

  testWidgets('credit with no customer is not billed', (tester) async {
    final sale = _sale();
    (sale['read']! as Map)['pay_proposal'] = 'credit';
    final api = await _pump(tester, (m, p, b) => p == '$_b/read' ? sale : _kinds(m, p),
        files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST $_b/sale'), isFalse);
    expect(find.byKey(const Key('askodoxCameraWorkNote')), findsOneWidget);
  });

  // Owner 2026-12-28: a button says its own answer; saying those words is pressing it.
  void say(String words) => AskodoxEyeBarWords.forPattern('/pos/:id/camera-work')!(words);

  testWidgets('credit asks to add the customer: "no" keeps the bill, "drop the bill" drops it, "add" adds', (tester) async {
    final sale = _sale();
    (sale['read']! as Map)
      ..['pay_proposal'] = 'credit'
      ..['customer'] = {'name': 'Ravi', 'phone': ''};
    final api = await _pump(tester, (m, p, b) {
      if (p == '$_b/read') return sale;
      if (p.endsWith('/customers')) return {'id': 'c1'};
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    final ask = find.byKey(const Key('askodoxCameraWorkAskCustomer'));
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(find.text('Change payment'), findsOneWidget);
    say('Yes, bill it');
    await tester.pumpAndSettle();
    expect(ask, findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    say('no');
    await tester.pumpAndSettle();
    expect(ask, findsNothing);
    expect(find.text('Yes, bill it'), findsOneWidget); // the bill is still here
    say('yes');
    await tester.pumpAndSettle();
    say('No, back to the bill.');
    await tester.pumpAndSettle();
    expect(find.text('Yes, bill it'), findsOneWidget);
    say('yes');
    await tester.pumpAndSettle();
    say('Add');
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('POST') && k.endsWith('/customers')), hasLength(1));
    expect(ask, findsNothing);
    say('change payment');
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment: Cash'), findsOneWidget);
    expect(api.calls.containsKey('POST $_b/sale'), isFalse);
  });

  testWidgets('"drop the bill" said leaves the card, nothing saved', (tester) async {
    final sale = _sale();
    (sale['read']! as Map)
      ..['pay_proposal'] = 'credit'
      ..['customer'] = {'name': 'Ravi', 'phone': ''};
    final api = await _pump(tester, (m, p, b) => p == '$_b/read' ? sale : _kinds(m, p),
        files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    say('yes');
    await tester.pumpAndSettle();
    say('Drop the bill');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkCardTitle')), findsNothing);
    expect(api.calls.containsKey('POST $_b/sale'), isFalse);
  });

  testWidgets('a bill number that is not ours: each button says what it does and is heard', (tester) async {
    await _pump(tester, (m, p, b) => p == '$_b/read' ? {'kind': 'no_bill', 'seen': {'bill_no': '99'}} : _kinds(m, p),
        files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(find.text('Open bills'), findsOneWidget);
    say('It is something else');
    await tester.pumpAndSettle();
    expect(find.text('What is this?'), findsOneWidget);
    say('Leave it');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkCardTitle')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    say('Open bills');
    await tester.pumpAndSettle();
    expect(find.text('BILLS'), findsOneWidget);
  });

  testWidgets('"no" on a guess shows "what is this?" chips and reads again with that hint', (tester) async {
    final hints = <Object?>[];
    final api = await _pump(tester, (m, p, b) {
      if (p == '$_b/read') {
        hints.add((b! as Map)['hint']);
        return hints.length == 1
            ? {
                'kind': 'product',
                'alternatives': ['supplier_bill', 'sale_slip'],
                'read': {
                  'items': [
                    {'name': 'Oil', 'price_paise': 15000}
                  ]
                }
              }
            : {
                'kind': 'supplier_bill',
                'alternatives': <Object?>[],
                'read': {
                  'items': [
                    {'name': 'Oil'}
                  ]
                }
              };
      }
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(find.text('An item / packet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkChip-sale_slip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkChip-supplier_bill')));
    await tester.pumpAndSettle();
    expect(hints, ['', 'supplier_bill']);
    expect(find.text("A supplier's bill"), findsOneWidget);
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/menu/import'), isFalse);
  });

  testWidgets('a bill a customer brought back: the return card, yes records it', (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '$_b/read') {
        return {
          'kind': 'issued_bill',
          'read': {
            'card_nonce': 'camr-123456789',
            'invoice_id': 'inv1',
            'number': 'INV-3',
            'date': '2026-12-10',
            'walk_in': true,
            'refund_proposal': {'how': 'refund', 'method': 'cash'},
            'missing_permissions': <Object?>[],
            'lines': [
              {
                'line_no': 1,
                'name': 'Soap',
                'unit': 'pcs',
                'qty_milli': 3000,
                'left_milli': 3000,
                'unit_price_paise': 4000,
                'restock': true,
                'tick': true
              },
              {
                'line_no': 2,
                'name': 'Oil',
                'unit': 'pcs',
                'qty_milli': 1000,
                'left_milli': 1000,
                'unit_price_paise': 20000,
                'restock': true,
                'tick': false
              },
            ],
          },
        };
      }
      if (p == '$_b/return') return {'refunded': true, 'total_paise': -12000};
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(find.textContaining('We will give ₹120'), findsOneWidget); // only the soap the photo pointed at
    expect(find.byKey(const Key('askodoxCameraWorkEdit')), findsNothing); // a walk-in has no dues to move it to
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST $_b/return']! as Map;
    expect(body['lines'], [
      {'line_no': 1, 'qty_milli': 3000, 'restock': true}
    ]);
    expect(body['refund_how'], 'refund');
    expect(find.textContaining('Give ₹120'), findsOneWidget);
  });

  testWidgets('a shop video: items added on yes, then "with voice?" makes the video by name', (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '/api/pos/businesses/b1/desk/menu/video') {
        return {
          'items': [
            {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'},
            {'name': 'Bun', 'price_paise': 2000, 'clip': 'tok2'},
          ]
        };
      }
      if (p == '/api/pos/businesses/b1/desk/menu/import') return {'created': 2, 'updated': 0};
      if (p == '$_b/reel') return {'token': 'r1', 'voiced': true, 'clips': 2};
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'v.mp4', bytes: _jpg, mimeType: 'video/mp4')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkVideo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkVideoItem-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/desk/menu/import']! as Map)['items'], hasLength(2));
    expect(find.byKey(const Key('askodoxCameraWorkReelAsk')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkReelVoice')));
    await tester.pumpAndSettle();
    final reel = api.calls['POST $_b/reel']! as Map;
    expect(reel['voice'], true);
    expect(reel['by_name'], true);
    expect(find.byKey(const Key('askodoxCameraWorkReelReady')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCameraWorkReelShare')), findsOneWidget);
  });

  testWidgets('a shop video: "no, just the video" adds nothing and makes it from the scenes', (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '/api/pos/businesses/b1/desk/menu/video') {
        return {
          'items': [
            {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'},
          ]
        };
      }
      if (p == '$_b/reel') return {'token': 'r1', 'voiced': false, 'clips': 1};
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'v.mp4', bytes: _jpg, mimeType: 'video/mp4')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkVideo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCameraWorkNo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCameraWorkReelPlain')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/menu/import'), isFalse);
    final reel = api.calls['POST $_b/reel']! as Map;
    expect(reel['voice'], false);
    expect(reel['items'], [
      {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'}
    ]);
  });

  testWidgets('a shop video: change puts a price box on each item, so an item with no price seen is added too',
      (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '/api/pos/businesses/b1/desk/menu/video') {
        return {
          'items': [
            {'name': 'Cake', 'price_paise': 50000, 'clip': 'tok1'},
            {'name': 'Bun', 'clip': 'tok2'},
          ]
        };
      }
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'v.mp4', bytes: _jpg, mimeType: 'video/mp4')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkVideo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkVideoPrice-1')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCameraWorkVideoPrice-1')), '20');
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    final items = (api.calls['POST /api/pos/businesses/b1/desk/menu/import']! as Map)['items'] as List;
    expect(items, hasLength(2));
    expect((items.last as Map)['price_paise'], 2000);
  });

  testWidgets('a doubtful read asks "is it X?" first; yes shows the card, nothing saved before it', (tester) async {
    final api = await _pump(tester, (m, p, b) {
      if (p == '$_b/read') {
        return {
          'kind': 'supplier_bill',
          'confirm': true,
          'sure': false,
          'maybe': 'sale_slip',
          'alternatives': ['sale_slip', 'issued_bill'],
          'read': {
            'items': [
              {'name': 'Oil'}
            ]
          }
        };
      }
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkCheckKind')), findsOneWidget);
    expect(find.textContaining('I read the supplier bill'), findsNothing);
    expect(_spoken.single, contains("supplier's bill"));
    await tester.tap(find.byKey(const Key('askodoxCameraWorkYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkCheckKind')), findsNothing);
    expect(find.textContaining('I read the supplier bill'), findsOneWidget);
    for (final w in ['Open', 'It is something else', 'Leave it']) {
      expect(find.text(w), findsOneWidget);
    }
    say('no'); // heard-word: the old answer is still understood
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCameraWorkCardTitle')), findsNothing);
    expect(api.calls.keys.where((k) => k.startsWith('POST') && !k.endsWith('/read')), isEmpty);
  });

  testWidgets('"no" to the guess lists the kinds with the next guess first', (tester) async {
    final hints = <Object?>[];
    await _pump(tester, (m, p, b) {
      if (p == '$_b/read') {
        hints.add((b! as Map)['hint']);
        return hints.length == 1
            ? {
                'kind': 'product',
                'confirm': true,
                'maybe': 'shelf',
                'alternatives': ['shelf', 'menu_board'],
                'read': {
                  'items': [
                    {'name': 'Oil', 'price_paise': 15000}
                  ]
                }
              }
            : {
                'kind': 'shelf',
                'alternatives': <Object?>[],
                'read': {
                  'items': [
                    {'name': 'Oil'}
                  ]
                }
              };
      }
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCameraWorkEdit')));
    await tester.pumpAndSettle();
    final chips =
        tester.widgetList<ActionChip>(find.byType(ActionChip)).map((c) => (c.key! as ValueKey).value).toList();
    expect(chips.first, 'askodoxCameraWorkChip-shelf');
    await tester.tap(find.byKey(const Key('askodoxCameraWorkChip-shelf')));
    await tester.pumpAndSettle();
    expect(hints, ['', 'shelf']);
  });

  testWidgets('a bill with no clear names asks which bill, with the bill kinds to pick', (tester) async {
    final hints = <Object?>[];
    await _pump(tester, (m, p, b) {
      if (p == '$_b/read') {
        hints.add((b! as Map)['hint']);
        return hints.length == 1
            ? {
                'kind': 'ask_whose',
                'bill_kinds': ['sale_slip', 'supplier_bill', 'issued_bill'],
                'alternatives': ['sale_slip', 'supplier_bill', 'issued_bill'],
                'seen': {'top_name': 'Ravi'}
              }
            : {
                'kind': 'no_bill',
                'seen': {'bill_no': '4'}
              };
      }
      return _kinds(m, p);
    }, files: [ChatAttachment(name: 'a.jpg', bytes: _jpg, mimeType: 'image/jpeg')]);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkCamera')));
    await tester.pumpAndSettle();
    expect(_spoken.single, contains('Which bill is this?'));
    expect(find.byKey(const Key('askodoxCameraWorkBillChip-supplier_bill')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCameraWorkBillChip-other')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCameraWorkBillChip-issued_bill')));
    await tester.pumpAndSettle();
    expect(hints, ['', 'issued_bill']);
  });
}
