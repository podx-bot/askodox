import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/home/presentation/talk_bill.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  bool down = true;

  @override
  Future<AskodoxJson> billPaper(String biz, String invoiceId) async {
    if (down) throw StateError('no net');
    return {
      'shop': 'Test Shop', 'number': 'INV/2627/000001', 'total_paise': 48000, 'status': 'paid', 'bill_kind': 'cash', 'cash_paise': 48000,
      'paper_lines': [
        {'name': 'చికెన్', 'qty_milli': 2000, 'unit': 'kg', 'rate_paise': 24000, 'amount_paise': 48000},
      ],
    };
  }
}

void main() {
  testWidgets('a bill made by talk is drawn as the shop paper with print / PDF / share', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AskodoxTalkBill(businessId: 'b1', invoiceId: 'i1', te: true))),
      ),
    ));
    await tester.pumpAndSettle();
    repo.down = false; // the net was away for a moment: one tap brings the paper
    await tester.tap(find.byKey(const Key('askodoxTalkBillAgain')));
    await tester.pumpAndSettle();
    expect(find.text('Test Shop'), findsOneWidget);
    expect(find.textContaining('INV/2627/000001'), findsOneWidget);
    expect(find.text('₹240'), findsOneWidget);
    for (final key in const ['Print', 'Pdf', 'Share']) {
      expect(find.byKey(Key('askodoxTalkBill$key')), findsOneWidget);
    }
    final paper = tester.widget<Container>(find.byKey(const Key('askodoxPaperBill'))).decoration! as BoxDecoration;
    expect(paper.color, AskodoxLook.paperWhite);
    expect(tester.takeException(), isNull);
  });
}
