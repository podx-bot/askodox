import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/shopkeeper_talk_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seller extends MockApiClient {
  final sent = <Map<String, Object?>>[];
  final answers = <Object>[];

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    sent.add({'path': path, ...(body! as Map).cast<String, Object?>()});
    final next = answers.removeAt(0);
    if (next is ApiFailure) return ApiError<T>(next);
    return ApiSuccess<T>(next as T);
  }
}

Map<String, Object?> _answer(String reply, {List<Object?> goods = const [], Map<String, Object?>? bill}) =>
    {'talk_id': 't1', 'reply': reply, 'goods': goods, 'checkout': bill, 'shop': 'Sri Shirts'};

const _bill = <String, Object?>{
  'lines': [
    {'name': 'Cream shirt', 'option': '42', 'qty': 1, 'amount': 1250}
  ],
  'off': 50, 'offer': 'Festival offer', 'delivery': true, 'delivery_fee': 40, 'saved': 0, 'total': 1240, 'note': '', 'state': 'open',
};

void main() {
  Future<_Seller> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    final seller = _Seller();
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxSignedApiProvider.overrideWithValue(SignedApiClient(seller, 'tok'))],
      child: const MaterialApp(home: AskodoxShopkeeperTalkScreen()),
    ));
    await tester.pumpAndSettle();
    return seller;
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('askodoxTalkBox')), words);
    await tester.tap(find.byKey(const Key('askodoxTalkSend')));
    await tester.pumpAndSettle();
  }

  testWidgets('a talk, things laid into it, and only the bill has yes / change / no', (tester) async {
    final seller = await pump(tester);
    seller.answers.addAll([
      _answer('Look at this one.', goods: [
        {'id': 'g1', 'name': 'Cream shirt', 'price': 1250, 'image': ''}
      ]),
      _answer('Here is your bill.', bill: _bill),
      _answer('Done.', bill: {..._bill, 'state': 'done'}),
    ]);
    await say(tester, 'a shirt for my father');
    expect(find.text('Look at this one.'), findsOneWidget);
    expect(find.text('₹1,250'), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkYes')), findsNothing);
    await say(tester, 'I take it');
    expect(seller.sent.last['talk_id'], 't1');
    expect(find.text('₹1,240'), findsOneWidget);
    expect(find.text('-₹50'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkYes')));
    await tester.tap(find.byKey(const Key('askodoxTalkYes')));
    await tester.pumpAndSettle();
    expect(seller.sent.last['text'], 'Yes');
    expect(find.byKey(const Key('askodoxTalkDone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkYes')), findsNothing); // the old bill keeps no live buttons
  });

  testWidgets('a failed answer gives the words back; a new shop starts clean', (tester) async {
    final seller = await pump(tester);
    seller.answers.addAll([const ApiFailure(ApiFailureType.server, statusCode: 503), _answer('Come in.')]);
    await say(tester, 'rice please');
    expect(find.byKey(const Key('askodoxTalkNote')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('askodoxTalkBox'))).controller!.text, 'rice please');
    await tester.tap(find.byKey(const Key('askodoxTalkSend')));
    await tester.pumpAndSettle();
    expect(find.text('Come in.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTalkNewShop')));
    await tester.pumpAndSettle();
    expect(find.text('Come in.'), findsNothing);
    expect(find.text('Demo shop'), findsOneWidget);
  });

  test('rupees in Indian groups', () {
    expect(askodoxTalkRupees(999), '₹999');
    expect(askodoxTalkRupees(123456), '₹1,23,456');
    expect(askodoxTalkRupees(-50), '-₹50');
    expect(askodoxTalkRupees(null), '₹0');
  });
}
