import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/askodox_remote_flags.dart';
import 'package:podx/features/home/domain/chat_result_policy.dart';
import 'package:podx/features/home/presentation/chat_nothing_found_card.dart';
import 'package:podx/features/matching/data/universal_match_repository.dart';

/// Owner 2026-12-20 ("కట్టు"): when a search finds nothing to buy, the chat offers the closest item (a real search on
/// yes) and then asks nearby ASKODOX shops -- every answer says what it does; medicines never get a substitute.
class _Repo implements UniversalMatchRepository {
  _Repo({this.names = const ['Moong dal', 'Masoor dal']});
  final List<String> names;
  final int shops = 3;
  final asked = <String>[];
  int similarCalls = 0;

  @override
  Future<({List<String> names, String skip})> similarItems(String subject, {String lang = 'en'}) async {
    similarCalls++;
    return (names: names, skip: '');
  }

  @override
  Future<({int shops, int sent})?> askSellers(String dealId) async {
    asked.add(dealId);
    return (shops: shops, sent: shops);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

UniversalMatch _m(Map<String, Object?> json) => UniversalMatch.fromJson({'id': 'r${json.hashCode}', 'title': 't', ...json});

Widget _host(_Repo repo, {bool fromSimilar = false, bool signedIn = true, List<String>? searched}) => ProviderScope(
      overrides: [
        universalMatchRepositoryProvider.overrideWithValue(repo),
        askodoxRemoteFlagsProvider.overrideWith((ref) async => AskodoxRemoteFlags.fallback),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: AskodoxNothingFoundCard(
            subject: 'toor dal',
            dealId: '41',
            lang: 'te',
            fromSimilar: fromSimilar,
            signedIn: signedIn,
            onSearchFor: (name) => searched?.add(name),
          ),
        ),
      ),
    );

void main() {
  test('only a search with nothing to buy gets the card', () {
    AskodoxChatResults r(List<UniversalMatch> m) =>
        AskodoxChatResults(searched: true, matches: m, sourceStatus: const {'askodox': 'no_results'});
    expect(askodoxNothingBuyable(r(const [])), isTrue);
    expect(askodoxNothingBuyable(r([_m({'source': 'online', 'destination_url': 'https://x.in/a'})])), isTrue,
        reason: 'a plain web page is not something to buy here');
    expect(askodoxNothingBuyable(r([_m({'source': 'online', 'destination_url': 'https://x.in/a', 'price': 499})])),
        isFalse, reason: 'a web store row with a price is a place to buy');
    expect(askodoxNothingBuyable(r([_m({'source': 'external', 'segment': 'nearby_external'})])), isFalse);
    expect(askodoxNothingBuyable(r([_m({'source': 'online', 'affiliate': true})])), isFalse);
    expect(askodoxNothingBuyable(r([_m({'source': 'ondc', 'segment': 'ondc', 'open_strategy': 'ondc_cart'})])), isFalse);
    expect(askodoxNothingBuyable(const AskodoxChatResults(searched: true, failed: true)), isFalse);
    expect(askodoxNothingBuyable(const AskodoxChatResults()), isFalse, reason: 'no search ran');
  });

  test('a nearby shop row carries its public phone for the Call button', () {
    final row = _m({'source': 'external', 'segment': 'nearby_external', 'phone': '09848012345'});
    expect(row.phone, '09848012345');
    expect(UniversalMatch.fromJson(row.toJson()).phone, '09848012345');
    expect(_m({'source': 'external', 'phone': ''}).phone, isNull);
  });

  testWidgets('closest item yes searches it, then the shops are asked on a second yes', (tester) async {
    final repo = _Repo();
    final searched = <String>[];
    await tester.pumpWidget(_host(repo, searched: searched));
    await tester.pumpAndSettle();
    expect(find.textContaining('ASKODOX లో కొనడానికి దొరకలేదు'), findsOneWidget);
    expect(find.textContaining('Moong dal'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSimilarName-0')), findsOneWidget, reason: 'the other names as chips');
    await tester.tap(find.byKey(const Key('askodoxSimilarYes')));
    await tester.pumpAndSettle();
    expect(searched, ['Moong dal']);
    expect(find.byKey(const Key('askodoxAskSellersYes')), findsOneWidget, reason: 'the original need can still go');
    expect(find.textContaining('మీ పేరు, నంబర్ వెళ్ళవు'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAskSellersYes')));
    await tester.pumpAndSettle();
    expect(repo.asked, ['41']);
    expect(find.byKey(const Key('askodoxAskSellersDone')), findsOneWidget);
    expect(find.textContaining('3 షాప్‌లకు తెలిసింది'), findsOneWidget);
  });

  testWidgets('"another one" shows the next close name, and on the ask step goes back to the close names', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    expect(find.textContaining('Moong dal'), findsWidgets);
    expect(find.text('వెతుకు'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSimilarEdit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ఇలాంటిది: Moong dal'), findsNothing, reason: 'another close name is offered first');
    await tester.tap(find.byKey(const Key('askodoxSimilarNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAskSellersYes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAskSellersEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSimilarYes')), findsOneWidget);
    expect(repo.asked, isEmpty);
  });

  testWidgets('no names (or a medicine) goes straight to asking the shops; కాదు sends nothing', (tester) async {
    final repo = _Repo(names: const []);
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSimilarYes')), findsNothing);
    expect(find.byKey(const Key('askodoxAskSellersEdit')), findsNothing, reason: 'nothing close to show');
    expect(find.textContaining('ఆపు'), findsNothing, reason: 'owner 2026-12-20: no ఆపు word');
    await tester.tap(find.byKey(const Key('askodoxAskSellersNo')));
    await tester.pumpAndSettle();
    expect(repo.asked, isEmpty);
    expect(find.byKey(const Key('askodoxNothingFound')), findsNothing);
  });

  testWidgets('a search that came from the closest item never suggests again; guests are asked to sign in',
      (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(repo, fromSimilar: true));
    await tester.pumpAndSettle();
    expect(repo.similarCalls, 0);
    expect(find.byKey(const Key('askodoxAskSellersYes')), findsOneWidget);

    final guest = _Repo(names: const []);
    await tester.pumpWidget(_host(guest, signedIn: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAskSellersSignIn')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAskSellersYes')), findsNothing);
  });
}
