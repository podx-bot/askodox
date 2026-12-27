import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/care_talk_screen.dart';
import 'package:podx/features/shopkeeper_talk/demo_talk_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Something needed now for real (owner 2026-12-26): one person, the other side is a real phone.
class _Askodox extends MockApiClient {
  final sent = <Map<String, Object?>>[];
  final answers = <Map<String, Object?>>[];
  final news = <Map<String, Object?>>[];
  int looks = 0;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    final asked = (body! as Map).cast<String, Object?>();
    if (asked['tick'] == true) {
      looks++;
      return ApiSuccess<T>((news.isEmpty ? <String, Object?>{'talk_id': 'r1', 'quiet': true, 'live': true} : news.removeAt(0)) as T);
    }
    sent.add(asked);
    return ApiSuccess<T>(answers.removeAt(0) as T);
  }
}

Map<String, Object?> _answer(String reply, {String side = 'customer', String which = '', String card = '', String state = 'open', bool live = false, int seconds = 0, Map<String, Object?> more = const {}}) {
  final paper = {
    'which': which, 'id': which, 'title': 'Paper $card', 'place': 'ASKODOX', 'state': state, 'note': '', 'card': card,
    'rows': [
      {'left': 'Fare', 'right': '₹80'},
    ],
  };
  return {
    'talk_id': 'r1', 'reply': reply, 'side': side, 'quiet': false, 'paper': which.isEmpty ? null : paper, 'papers': [if (which.isNotEmpty) paper], 'guide': null, 'stage': '', 'place': 'ASKODOX', 'real': true, 'live': live,
    'seconds': seconds, 'pin': null, 'doors': const [], 'apps': const [], 'pay': null, 'sides': [{'id': side, 'words': side}], ...more,
  };
}

Future<void> _open(WidgetTester tester, _Askodox api, Widget page) async {
  SharedPreferences.setMockInitialValues({});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
  await tester.binding.setSurfaceSize(const Size(360, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(overrides: [askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok'))], child: MaterialApp(home: page)));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('what was said in the chat is said here once, without a welcome before it', (tester) async {
    final api = _Askodox()..answers.add(_answer('Look at the slip.', which: 'slip', card: 'one'));
    await _open(tester, api, const AskodoxDemoTalkScreen(demand: true, real: true, say: 'An auto from the bus stand'));
    await tester.pumpAndSettle();
    expect(api.sent.single['text'], 'An auto from the bus stand');
    expect(api.sent.single.containsKey('enter'), isFalse);
    expect(api.sent.single['real'], true);
    expect(find.text('An auto from the bus stand'), findsOneWidget);
  });

  testWidgets('a customer: from the demo to a real one, a yes to the paper that waits, news without asking', (tester) async {
    final api = _Askodox()
      ..answers.addAll([
        {..._answer('Good evening!'), 'real': null},
        _answer('Good evening! What do you need?'),
        _answer('Look at the slip.', which: 'slip', card: 'one'),
        _answer('I am asking the people near you.', live: true),
      ])
      ..news.add(_answer('Ravi is ready for ₹95. All right?', which: 'price', card: 'two', live: true));
    await _open(tester, api, const AskodoxDemoTalkScreen(demand: true));
    expect(api.sent.single.containsKey('real'), false); // the demo is as it was
    await tester.tap(find.byKey(const Key('askodoxDemandReal')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.sent.last['real'], true);
    expect(api.sent.last['enter'], true);
    expect(find.byKey(const Key('askodoxCareSide-worker')), findsNothing); // nobody plays the other one
    await tester.enterText(find.byKey(const Key('askodoxCareBox')), 'An auto to the station');
    await tester.tap(find.byKey(const Key('askodoxCareSend')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('demo'), findsNWidgets(1)); // only the button back
    await tester.ensureVisible(find.byKey(const Key('askodoxCareYes')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('askodoxCareYes')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.sent.last['yes'], true);
    expect(api.sent.last['card'], 'one');
    expect(api.looks, 0);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.looks, 1);
    expect(find.text('Ravi is ready for ₹95. All right?'), findsOneWidget);
    api.answers.add(_answer('I ask the next one.', live: false));
    await tester.ensureVisible(find.byKey(const Key('askodoxCareNo')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('askodoxCareNo')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.sent.last['no'], true);
    expect(api.sent.last['card'], 'two');
    await tester.pump(const Duration(seconds: 12));
    expect(api.looks, 1); // nothing runs: nothing is asked
    expect(tester.takeException(), isNull);
  });

  testWidgets('the one who is asked: the offer of the push, the time left, yes', (tester) async {
    final api = _Askodox()
      ..answers.addAll([
        _answer('Bus stand to the station, 5 km, ₹80. Will you go?', side: 'worker', which: 'offer', card: 'x', live: true, seconds: 20),
        _answer('It is yours.', side: 'worker', live: true),
      ]);
    await _open(tester, api, const AskodoxCareTalkScreen(demand: true, real: true, job: 'dj_1'));
    expect(api.sent.single['job'], 'dj_1');
    expect(find.byKey(const Key('askodoxDemandReal')), findsNothing); // this page is that work
    expect(find.text('20 seconds left'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('18 seconds left'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxCareYes')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('askodoxCareYes')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.sent.last['card'], 'x');
    expect(find.byKey(const Key('askodoxDemandLeft')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a place to mark, a shop, the money and other apps are buttons', (tester) async {
    final api = _Askodox()
      ..answers.add(_answer('Show me the place.', more: {
        'pin': {'which': 'from', 'words': 'My house'},
        'doors': [{'id': 'shop-0', 'words': 'Sri Lakshmi', 'route': '/shopkeeper-talk?code=x'}],
        'apps': [{'id': 'uber', 'name': 'Uber', 'url': 'https://m.uber.com/ul/', 'package': ''}],
        'pay': {'rupees': 80, 'upi_link': 'upi://pay?pa=x@y'},
      }));
    await _open(tester, api, const AskodoxCareTalkScreen(demand: true, real: true));
    expect(find.text('Show it on the map: My house'), findsOneWidget);
    for (final key in ['askodoxDemandDoor-shop-0', 'askodoxDemandPay', 'askodoxDemandApp-uber']) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
