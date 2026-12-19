import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/home/domain/chat_result_policy.dart';
import 'package:podx/features/matching/data/universal_match_repository.dart';
import 'package:podx/features/ondc/ondc_order_sheet.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-19 "ONDC పని మొదలుపెట్టు": an ONDC shop's row opens the ONDC order sheet, sits right after our own
/// sellers, and the ONE yes covers the price seen; a changed price is said and asked again, never sent silently.
class _NoApi implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(_NoApi(), authToken: 't');
  final quotes = <AskodoxJson>[];
  final confirms = <AskodoxJson>[];
  bool changeOnce = true;

  AskodoxJson _order(int total, String hash) => {
        'id': 'ondc_1',
        'state': 'quoted',
        'quote_hash': hash,
        'quote': {
          'total_paise': total,
          'delivery_time': 'PT60M',
          'lines': [
            {'title': 'Aashirvaad Atta', 'type': 'item', 'qty': 1, 'paise': 6500},
            {'title': 'Delivery charges', 'type': 'delivery', 'paise': total - 6500},
          ],
        },
      };

  @override
  Future<AskodoxJson> ondcQuote(AskodoxJson body) async {
    quotes.add(body);
    return _order(10500, 'hash-1');
  }

  @override
  Future<AskodoxJson> ondcConfirm(String orderId, AskodoxJson body) async {
    confirms.add(body);
    if (changeOnce) {
      changeOnce = false;
      throw AskodoxPosException('conflict', '', 'changed', {'order': _order(13500, 'hash-2')});
    }
    return {'id': orderId, 'state': 'accepted', 'seller_state': 'Pending', 'quote': {'total_paise': 13500}};
  }
}

const _row = <String, Object?>{
  'id': 'ondc-abc',
  'title': 'Aashirvaad Atta (1 kg)',
  'subtitle': 'పరీక్ష కిరాణా',
  'price': 65,
  'source': 'ondc',
  'match_source': 'ondc',
  'origin': 'ondc',
  'segment': 'ondc',
  'open_strategy': 'ondc_cart',
  'destination_url': '',
  'ondc': {
    'search_id': 'search-123456',
    'bpp_id': 'mock-seller',
    'provider_id': 'P-KIRANA',
    'location_id': 'L1',
    'item_id': 'atta1',
    'provider_name': 'పరీక్ష కిరాణా',
    'max_qty': 5,
    'test': true,
    'returnable': true,
    'cancellable': true,
  },
};

void main() {
  test('an ONDC row opens the ONDC sheet and sits with the nearby shops', () {
    final match = UniversalMatch.fromJson(_row);
    expect(chatResultActionFor(match), ChatResultAction.ondcCart);
    expect(askodoxSegmentOf(match), AskodoxResultSegment.ondc);
    expect(askodoxCompareKindOf(match), AskodoxCompareKind.local);
    expect(AskodoxResultSegment.values.indexOf(AskodoxResultSegment.ondc),
        lessThan(AskodoxResultSegment.values.indexOf(AskodoxResultSegment.online)));
    // A restored chat keeps it (toJson feeds the conversation backup).
    final back = UniversalMatch.fromJson(match.toJson());
    expect(chatResultActionFor(back), ChatResultAction.ondcCart);
    expect(back.ondc?['item_id'], 'atta1');
    // A row without the ONDC part keeps its old meaning.
    final plain = UniversalMatch.fromJson({..._row, 'ondc': null, 'open_strategy': null, 'source': 'online'});
    expect(chatResultActionFor(plain), ChatResultAction.openLink);
  });

  testWidgets('one yes at the price seen; a changed price is asked again', (tester) async {
    SharedPreferences.setMockInitialValues({
      askodoxOndcAddressKey:
          '{"name":"Ravi","phone":"9876500111","building":"4-244","locality":"Main road","city":"Vuyyuru",'
              '"state":"AP","area_code":"521165"}',
    });
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
          home: Scaffold(body: AskodoxOndcOrderSheet(match: UniversalMatch.fromJson(_row), te: true))),
    ));
    await tester.pumpAndSettle();
    expect(repo.quotes.single['lines'], [
      {'item_id': 'atta1', 'qty': 1}
    ]);
    expect(find.text('₹105'), findsOneWidget);
    expect(find.textContaining('సరుకు వచ్చాక'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOndcYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOndcChanged')), findsOneWidget);
    expect(find.text('₹135'), findsOneWidget);
    expect(find.byKey(const Key('askodoxOndcPlaced')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxOndcYes')));
    await tester.pumpAndSettle();
    expect(repo.confirms.map((c) => c['quote_hash']), ['hash-1', 'hash-2']);
    expect(repo.confirms.last['client_txn_id'], isNot(repo.confirms.first['client_txn_id']));
    expect(find.byKey(const Key('askodoxOndcPlaced')), findsOneWidget);
  });
}
