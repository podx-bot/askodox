import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/guide/in_app_guide.dart' show AskodoxAnswerSpeaker, askodoxAnswerSpeakerProvider;
import 'package:podx/features/home/presentation/question_mic.dart';
import 'package:podx/features/pos/data/pos_printer.dart';
import 'package:podx/features/print/askodox_paper.dart';
import 'package:podx/features/shopkeeper_talk/kept_paper.dart';
import 'package:podx/features/shopkeeper_talk/see_on_me.dart';
import 'package:podx/features/shopkeeper_talk/shopkeeper_talk_screen.dart';
import 'package:podx/features/shopkeeper_talk/talk_bill_pdf.dart';
import 'package:podx/features/shopkeeper_talk/talk_print.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seller extends MockApiClient {
  final sent = <Map<String, Object?>>[];
  final answers = <Object>[];
  int walkIns = 0;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    if ((body! as Map)['enter'] == true) {
      walkIns++;
      return ApiSuccess<T>({'talk_id': 't0', 'reply': 'Welcome, please sit.', 'goods': const <Object?>[], 'shop': ''} as T);
    }
    sent.add({'path': path, ...(body as Map).cast<String, Object?>()});
    final next = answers.removeAt(0);
    if (next is ApiFailure) return ApiError<T>(next);
    return ApiSuccess<T>(next as T);
  }
}

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class _Printer implements AskodoxPrinterTransport {
  final sent = <String>[];

  @override
  Future<void> write(String deviceId, Uint8List bytes) async {
    expect(bytes.take(2), [0x1B, 0x40]);
    sent.add(deviceId);
  }
}

class _Photos implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async => [ChatAttachment(name: 'me.png', bytes: _png)];
}

Map<String, Object?> _answer(String reply, {List<Object?> goods = const [], Map<String, Object?>? bill}) =>
    {'talk_id': 't1', 'reply': reply, 'goods': goods, 'checkout': bill, 'shop': 'Sri Shirts'};

const _bill = <String, Object?>{
  'lines': [
    {'name': 'Cream shirt', 'option': '42', 'qty': 1, 'amount': 1250, 'price': 1250, 'marked': 1500, 'usual': 1600}
  ],
  'off': 50, 'offer': 'Festival offer', 'delivery': true, 'delivery_fee': 40, 'saved': 250, 'saved_all': 400, 'total': 1240, 'note': '', 'state': 'open',
};

void main() {
  final paid = <String>[];
  setUp(paid.clear);

  Future<_Seller> pump(WidgetTester tester, {AskodoxAnswerSpeaker? voice, Future<bool> Function(Uint8List, String)? paper, _Printer? printer, List<String>? sent, Widget page = const AskodoxShopkeeperTalkScreen()}) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    final seller = _Seller();
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(seller, 'tok')),
        askodoxMediaPickerProvider.overrideWithValue(_Photos()),
        askodoxTalkMapProvider.overrideWithValue((_, __) async => (label: 'Gandhi Nagar, Vuyyuru, Andhra Pradesh 521165, India', lat: 16.36, lng: 80.84)),
        askodoxTalkPayProvider.overrideWithValue((link) async {
          paid.add(link);
          return true;
        }),
        askodoxPrintWindowProvider.overrideWithValue((_, __) async => null),
        if (printer != null) askodoxPrinterTransportProvider.overrideWithValue(printer),
        if (sent != null)
          askodoxPaperSendProvider.overrideWithValue((_, name) async {
            sent.add(name);
            return true;
          }),
        if (paper != null) askodoxTalkPaperProvider.overrideWithValue(paper),
        if (voice != null) askodoxAnswerSpeakerProvider.overrideWithValue(voice),
        askodoxSeePictureProvider.overrideWithValue((_) async => Uint8List.fromList(_png)),
      ],
      child: MaterialApp(home: page),
    ));
    await tester.pumpAndSettle();
    return seller;
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('askodoxTalkBox')), words);
    await tester.tap(find.byKey(const Key('askodoxTalkSend')));
    await tester.pumpAndSettle();
  }

  testWidgets('a spoken turn: the words come with the voice, and never wait long for a slow one', (tester) async {
    final said = <String>[];
    var starts = Completer<void>();
    final seller = await pump(tester, voice: (text, _) {
      said.add(text);
      return starts.future;
    });
    void speak(String words) => tester.widget<AskodoxQuestionMic>(find.byKey(const Key('askodoxTalkMic'))).onText(words);
    seller.answers.addAll([_answer('Look at this one.'), _answer('It is cotton.'), _answer('Yes.')]);
    speak('a shirt');
    await tester.pump(const Duration(milliseconds: 300));
    expect(said, ['Look at this one.']);
    expect(find.text('Look at this one.'), findsNothing);
    starts.complete();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Look at this one.'), findsOneWidget);
    starts = Completer<void>(); // this voice never starts
    speak('what cloth');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('It is cotton.'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('It is cotton.'), findsOneWidget);
    await say(tester, 'typed'); // typed = words only
    expect(said, ['Look at this one.', 'It is cotton.']);
  });

  testWidgets('a talk, things laid into it, and only the bill has yes / change / no', (tester) async {
    final seller = await pump(tester);
    seller.answers.addAll([
      _answer('Look at this one.', goods: [
        {'id': 'g1', 'name': 'Cream shirt', 'price': 1250, 'usual': 1600, 'image': ''}
      ]),
      _answer('Here is your bill.', bill: _bill),
      _answer('Done.', bill: {..._bill, 'state': 'done'}),
    ]);
    expect(find.text('Welcome, please sit.'), findsOneWidget); // the seller speaks first
    await say(tester, 'a shirt for my father');
    expect(seller.sent.last['talk_id'], 't0');
    expect(find.text('Look at this one.'), findsOneWidget);
    expect(find.text('₹1,250  ₹1,600'), findsOneWidget); // on offer from the first look
    expect(find.byKey(const Key('askodoxTalkYes')), findsNothing);
    await say(tester, 'I take it');
    expect(seller.sent.last['talk_id'], 't1');
    expect(find.text('₹1,240'), findsOneWidget);
    expect(find.text('-₹50'), findsOneWidget);
    expect(find.text('₹1,250 instead of ₹1,600'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('askodoxTalkSavedAll')), matching: find.text('₹400')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkYes')));
    await tester.tap(find.byKey(const Key('askodoxTalkYes')));
    await tester.pumpAndSettle();
    expect(seller.sent.last['text'], 'Yes');
    expect(find.byKey(const Key('askodoxTalkDone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkYes')), findsNothing); // the old bill keeps no live buttons
  });

  test('paise of a real shop are not lost', () {
    expect(askodoxTalkRupees(12.5), '₹12.50');
    expect(askodoxTalkRupees(1240), '₹1,240');
    expect(askodoxTalkRupees(-1240.25), '-₹1,240.25');
  });

  testWidgets('a real shop: its own code goes along, no demo words, and the order opens after the yes', (tester) async {
    final seller = await pump(tester, page: const AskodoxShopkeeperTalkScreen(code: 'biz_1:tbl_2'));
    final bill = {..._bill, 'real': true, 'delivery': false, 'total': 37.5, 'extra': 2, 'note': 'You come for it'};
    seller.answers.addAll([
      _answer('Here is your bill.', bill: bill),
      {
        ..._answer('Your order went to the shop.', bill: {...bill, 'state': 'done', 'order': 'dsk_1'}),
        'orders': [
          {'id': 'dsk_1', 'state': 'going', 'news_in': 0, 'where': '', 'place': '', 'rating': null, 'way': 'shop', 'pay_link': 'upi://pay?pa=shop@upi&am=37.50', 'due': 37.5, 'steps': [
            {'text': 'Order sent.', 'done': true},
            {'text': 'Accepted.', 'done': false}
          ]}
        ],
      },
    ]);
    expect(find.textContaining('real'), findsOneWidget);
    await say(tester, 'three teas');
    expect(seller.sent.last.containsKey('code'), isFalse); // the talk knows its shop already
    expect(find.text('₹37.50'), findsOneWidget);
    expect(find.text('Your bill'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkYes')));
    await tester.tap(find.byKey(const Key('askodoxTalkYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTalkTrack')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkPay')));
    await tester.tap(find.byKey(const Key('askodoxTalkPay')));
    await tester.pumpAndSettle();
    expect(paid, ['upi://pay?pa=shop@upi&am=37.50']);
    expect(find.textContaining('demo'), findsNothing);
    expect(find.byKey(const Key('askodoxTalkStar-5')), findsNothing);
  });

  testWidgets('a real shop has what the practice shop had: turn it, see it on me, and the full bill to show or send', (tester) async {
    final sent = <String>[];
    final seller = await pump(tester, sent: sent, page: const AskodoxShopkeeperTalkScreen(code: 'biz_1'));
    final bill = {
      ..._bill, 'real': true, 'delivery': false, 'off': 0, 'saved': 0, 'saved_all': 0, 'total': 37.5, 'keep_paper': true, 'no': '261231-1', 'shop': 'Sri Sarees',
      'shop_phone': '9000000009', 'buyer': {'name': 'Ravi', 'phone': '9000000001'},
    };
    seller.answers.addAll([
      _answer('Look at this one.', goods: [{'id': 'i1', 'name': 'Green saree', 'price': 900, 'image': '', 'turn': 't_1'}, {'id': 'i2', 'name': 'Plain saree', 'price': 700, 'image': ''}]),
      {..._answer('Add your photo.'), 'see': {'id': 'i1', 'name': 'Green saree', 'image': 'https://x/i1', 'where': 'on_me'}},
      _answer('Here is your bill.', bill: bill),
      {
        ..._answer('Your order went to the shop.', bill: {...bill, 'state': 'done', 'order': 'dsk_1'}),
        'orders': [
          {'id': 'dsk_1', 'state': 'going', 'news_in': 0, 'where': '', 'place': '', 'rating': null, 'way': 'shop', 'steps': const <Object?>[],
            'facts': {'cancelled': false, 'status': 'Accepted.', 'invoice_no': 'A/26/7', 'invoice_total': 40, 'paid': 25, 'due': 15, 'less': 0}}
        ],
      },
      {..._answer('Pick who gets it.'), 'paper': {'how': 'whatsapp', 'bill': {...bill, 'state': 'done', 'order': 'dsk_1'}}},
    ]);
    await say(tester, 'a saree');
    expect(seller.sent.last['can'], ['see', 'turn', 'paper']);
    expect(find.byKey(const Key('askodoxTalkTurn-i1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkTurn-i2')), findsNothing);
    await say(tester, 'how will it look on me');
    expect(find.byKey(const Key('askodoxSeeCamera')), findsOneWidget);
    await say(tester, 'I take it');
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkYes')));
    await tester.tap(find.byKey(const Key('askodoxTalkYes')));
    await tester.pumpAndSettle();
    await say(tester, 'send the bill to my home');
    expect(sent, ['bill_261231-1']);
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkShowPaper')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxTalkShowPaper')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxKeptPaperScreen), findsOneWidget);
    for (final words in ['Accepted.', '₹40', '₹25', '₹2.50']) {
      expect(find.text(words, skipOffstage: false), findsWidgets, reason: words);
    }
    expect(find.textContaining('emo'), findsNothing); // nothing of a practice on a real bill
  });

  test('a real bill on paper: no practice words, paise kept, paid and due as the shop wrote them', () {
    final real = <String, Object?>{..._bill, 'real': true, 'total': 1240, 'invoice_total': 1240, 'paid': 1000, 'due': 240};
    final rows = {for (final (name, value) in askodoxTalkPaperMoney(real, false, askodoxTalkBillRs)) name: value};
    expect(rows['Total'], 'Rs 1,240');
    expect(rows['Paid'], 'Rs 1,000');
    expect(rows['Still to pay'], 'Rs 240');
    expect(rows.keys.any((k) => k.contains('Changed')), isFalse);
    expect(askodoxTalkPaperKind(real, false).contains('emo'), isFalse);
    expect(askodoxTalkBillRs(12.5), 'Rs 12.50');
    expect(askodoxTalkBillRs(-0.5), '- Rs 0.50');
  });

  testWidgets('after the yes the seller brings the news by himself, and stars come when it has come', (tester) async {
    Map<String, Object?> order(String state, int done, int newsIn, [String where = '']) => {
          'id': 'o1', 'state': state, 'news_in': newsIn, 'where': where, 'place': '', 'rating': null,
          'steps': [
            for (final (i, t) in ['Being packed', 'Left the shop', 'Delivered'].indexed) {'text': t, 'done': i < done}
          ],
        };
    final seller = await pump(tester);
    seller.answers.addAll([
      _answer('Here is your bill.', bill: _bill),
      {..._answer('Your bill is ready, I will tell you when it leaves.', bill: {..._bill, 'state': 'done', 'order': 'o1'}), 'orders': [order('going', 1, 30)]},
      {..._answer('It has just left.'), 'orders': [order('going', 2, 30, '2.1 km from you')]},
      const ApiFailure(ApiFailureType.network),
      {..._answer('It is with you now!'), 'orders': [order('done', 3, 0)]},
    ]);
    await say(tester, 'I take it');
    await tester.ensureVisible(find.byKey(const Key('askodoxTalkYes')));
    await tester.tap(find.byKey(const Key('askodoxTalkYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTalkWay')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkStar-5')), findsNothing); // nothing has come yet
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(seller.sent.last['tick'], true);
    expect(find.text('It has just left.'), findsOneWidget);
    expect(find.textContaining('2.1 km from you'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31)); // no net: asked again a little later
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('It is with you now!'), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkStar-5')), findsOneWidget);
    await tester.pump(const Duration(minutes: 5));
    expect(seller.sent, hasLength(5)); // nothing more is asked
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
    expect(seller.walkIns, 2); // welcomed again in the new shop
  });

  testWidgets('see it on me: the photo goes from the talk, the picture comes into the talk', (tester) async {
    final seller = await pump(tester);
    seller.answers.addAll([
      {
        ..._answer('Add your photo here.'),
        'see': {'id': 'g1', 'name': 'Cream shirt', 'image': 'https://img.example/a.png', 'where': 'on_me'},
      },
      {'ok': false, 'code': 'daily_limit'},
      {'ok': true, 'image_base64': base64Encode(_png), 'label': 'AI picture'},
    ]);
    await say(tester, 'how will it look on me');
    await tester.tap(find.byKey(const Key('askodoxSeeGallery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSeeProblem')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSeeGallery')));
    await tester.pumpAndSettle();
    expect(seller.sent.last['path'], '/api/images/try-on');
    expect(seller.sent.last['mode'], 'on_me');
    expect(find.byKey(const Key('askodoxSeePicture')), findsOneWidget);
    expect(find.text('AI picture'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSeeProblem')), findsNothing);
  });

  testWidgets('home delivery: address, PIN code and map in the bill, then stars', (tester) async {
    final seller = await pump(tester);
    const home = {..._bill, 'needs_place': true};
    seller.answers.addAll([
      _answer('Here is your bill.', bill: home),
      _answer('Done. How was it?', bill: {...home, 'state': 'done', 'address': '12, Gandhi Nagar', 'pin': '521165'}),
      _answer('Thank you.', bill: {
        ...home,
        'state': 'done',
        'rating': {'stars': 4, 'words': ''}
      }),
    ]);
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await say(tester, 'send it home');
    await tap('askodoxTalkYes');
    expect(seller.sent, hasLength(1)); // nothing goes without a place
    expect(find.byKey(const Key('askodoxTalkPlaceMissing')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxTalkAddress')), '12');
    await tap('askodoxTalkMap');
    expect(find.text('521165'), findsOneWidget);
    await tap('askodoxTalkYes');
    expect(seller.sent.last['place'],
        {'address': '12, Gandhi Nagar, Vuyyuru, Andhra Pradesh 521165, India', 'pin': '521165', 'lat': 16.36, 'lng': 80.84});
    await tap('askodoxTalkStar-4');
    expect(seller.sent.last['stars'], 4);
    expect(find.text('★'), findsNWidgets(4));
  });

  testWidgets('a clinic bill: who, which doctor, for what; an empty one is asked; then the slip is kept on the phone', (tester) async {
    final sent = <String>[];
    final seller = await pump(tester, sent: sent);
    final visit = <String, Object?>{
      ..._bill, 'delivery': false, 'needs_person': true, 'shop': 'City Clinic', 'shop_address': 'Main Road, Vuyyuru 521165', 'no': 'D251225-1',
      'date': '25-12-2026 11:30', 'buyer': {'name': '', 'phone': '9000000001'},
      'details': [{'label': 'Doctor', 'value': 'Dr. Sita, bones'}, {'label': 'Age', 'value': ''}],
      'person_called': 'Patient name', 'paper_called': 'OP slip', 'keep_paper': true,
      'turn': {'called': 'OP number', 'number': 7, 'ahead': 6, 'at': 'Saturday 26-12-2026, about 10:00 in the morning'},
    };
    seller.answers.addAll([
      _answer('Your bill.', bill: visit),
      _answer('Booked.', bill: {
        ...visit, 'state': 'done', 'buyer': {'name': 'Lakshmi', 'phone': '9000000001'},
        'details': [{'label': 'Doctor', 'value': 'Dr. Sita, bones'}, {'label': 'Age', 'value': '62'}],
      }),
    ]);
    Future<void> tap(String key) async {
      FocusManager.instance.primaryFocus?.unfocus(); // a box being written in pulls the page back to itself
      await tester.pump();
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await say(tester, 'book it');
    expect(find.text('City Clinic'), findsOneWidget);
    expect(find.text('Dr. Sita, bones'), findsOneWidget);
    await tap('askodoxTalkYes');
    expect(seller.sent, hasLength(1)); // the patient and the phone are not known yet
    expect(find.text('Patient name'), findsOneWidget); // never "customer" in a clinic
    expect(find.text('Estimated visiting time'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxTalkFact-Age')), '62');
    await tester.enterText(find.byKey(const Key('askodoxTalkName')), 'Lakshmi');
    await tap('askodoxTalkYes');
    expect(seller.sent.last['buyer'], {'name': 'Lakshmi', 'phone': '9000000001'});
    expect(seller.sent.last['details'], {'Age': '62'});
    expect(find.text('Lakshmi'), findsOneWidget);
    expect(find.text('Customer'), findsNothing);
    // A patient has a phone, not a printer: kept in My bills, shown big, sent on WhatsApp. No printing on the page.
    expect(find.byKey(const Key('askodoxTalkKept')), findsOneWidget);
    expect(find.textContaining('rint'), findsNothing);
    expect(find.text('So far (demo)'), findsNothing); // no order is on its way here
    await tap('askodoxTalkWhatsApp');
    expect(sent, ['bill_D251225-1']);
    await tap('askodoxTalkShowPaper');
    expect(find.byType(AskodoxKeptPaperScreen), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    await tap('askodoxKeptPaperWhatsApp');
    expect(sent, hasLength(2));
  });

  testWidgets('printing opens only when the seller hands it for printing', (tester) async {
    final papers = <String>[];
    final printer = _Printer();
    final seller = await pump(tester, printer: printer, paper: (bytes, name) async {
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      papers.add(name);
      return true;
    });
    final done = {..._bill, 'state': 'done', 'no': 'D251225-3', 'shop': 'Sri Shirts'};
    Future<void> hears(String how) async {
      seller.answers.add({..._answer('Here it is.'), 'paper': {'how': how, 'bill': done}});
      await tester.enterText(find.byKey(const Key('askodoxTalkBox')), 'the paper');
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('askodoxTalkSend')));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
    }

    Future<void> press(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(Key(key)));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
    }

    // No print window in this app version: the paper is asked once, then remembered.
    await hears('print');
    await press('askodoxPaper-A3');
    await hears('print');
    expect(papers, ['bill_D251225-3', 'bill_D251225-3']);
    expect(find.textContaining('A3'), findsOneWidget);
    // A small printer connected to ASKODOX: straight to it, by its own width; the shop's packet label too.
    await tester.runAsync(() => const AskodoxSavedPrinter(id: 'classic:1', name: 'Counter', paperMm: 80).save());
    await hears('packet');
    expect(printer.sent, ['classic:1']);
    expect(find.textContaining('Counter (80 mm)'), findsOneWidget);
    await press('askodoxTalkOtherPrinter');
    expect(find.byKey(const Key('askodoxPaper-58 mm')), findsOneWidget); // another printer, another paper
  });

  testWidgets('the 360 button stands only where sarees are sold', (tester) async {
    final seller = await pump(tester);
    expect(find.byKey(const Key('askodoxTalkCloth')), findsNothing);
    seller.answers.addAll([{..._answer('Look at this saree.'), 'cloth': true}, {..._answer('The doctor is in.'), 'cloth': false}]);
    await say(tester, 'a saree');
    expect(find.byKey(const Key('askodoxTalkCloth')), findsOneWidget);
    await say(tester, 'a doctor');
    expect(find.byKey(const Key('askodoxTalkCloth')), findsNothing);
  });

  testWidgets('the paper for the packet: to, from, where it comes back, its number', (tester) async {
    final parcel = <String, Object?>{
      ..._bill, 'shop': 'Sri Sarees', 'shop_address': 'Bazaar Street, Vuyyuru 521165', 'no': 'D251225-2', 'rules': 'Exchange within 7 days',
      'buyer': {'name': 'రమ్య', 'phone': '9000000001'},
    };
    final label = askodoxTalkLabelPaper(parcel, te: false, place: '12, Gandhi Nagar, Vijayawada - 520001');
    final bill = askodoxTalkBillPaper(parcel, te: true, place: 'విజయవాడ - 520001');
    for (final MapEntry(key: name, value: paper) in AskodoxPrintSize.known.entries) {
      final written = String.fromCharCodes((await tester.runAsync(() => askodoxPaperPdf(label, paper, compress: false)))!);
      for (final words in ['RETURN', '520001', '9000000001', 'D251225-2']) {
        expect(written.contains(words), isTrue, reason: '$words on $name');
      }
      expect(written.contains('/Subtype/Image') || written.contains('/Subtype /Image'), isTrue); // the Telugu name is drawn
      // The page is the printer's own size, not one default.
      final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)').firstMatch(written)!;
      expect(double.parse(box.group(1)!), closeTo(paper.width * 72 / 25.4, 1), reason: name);
      final pdf = (await tester.runAsync(() => askodoxPaperPdf(bill, paper)))!;
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    }
    // WhatsApp gets one picture, nothing to open.
    final picture = (await tester.runAsync(() => askodoxPaperPicture(bill)))!;
    expect(picture.sublist(1, 4), 'PNG'.codeUnits);
    for (final mm in [58, 80]) {
      final roll = (await tester.runAsync(() => askodoxPaperRoll(label, mm)))!;
      expect(roll.sublist(2, 6), [0x1D, 0x76, 0x30, 0x00]); // a picture as wide as this printer's head
      expect(roll[6] + (roll[7] << 8), mm == 58 ? 48 : 72);
    }
    expect(askodoxTalkBillRs(123456), 'Rs 1,23,456');
  });

  test('a PIN code is read out of a map address', () {
    expect(askodoxPinIn('Vuyyuru 521165, India'), '521165');
    expect(askodoxPinIn('Door 1234567'), '');
    expect(askodoxPinIn('Main road'), '');
  });

  test('rupees in Indian groups', () {
    expect(askodoxTalkRupees(999), '₹999');
    expect(askodoxTalkRupees(123456), '₹1,23,456');
    expect(askodoxTalkRupees(-50), '-₹50');
    expect(askodoxTalkRupees(null), '₹0');
  });
}
