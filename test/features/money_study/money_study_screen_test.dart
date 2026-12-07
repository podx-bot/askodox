import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/money_home/money_home_pages.dart';
import 'package:podx/features/money_study/money_study_screen.dart';

class _InsurerFake extends MockApiClient {
  Map<String, Object?>? lastBody;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    lastBody = (body as Map).cast<String, Object?>();
    return ApiSuccess(<String, Object?>{
      'found': true,
      'insurer': 'Acme Life',
      'figures': [
        {'key': 'csr', 'value': 99.2, 'year': 'FY2024-25', 'label': 'Claim settlement ratio (count)',
         'source_title': 'Acme disclosures', 'source_url': 'https://acme.example/d'},
        {'key': 'solvency', 'value': 1.92, 'year': '', 'label': 'Solvency ratio (times)',
         'source_title': 'Acme disclosures', 'source_url': 'https://acme.example/d'},
      ],
      'pictures': [
        {'kind': 'ratio', 'caption': 'Acme Life: about 99 of 100 claims paid', 'num': 99, 'den': 100, 'pct': 99.0},
      ],
      'note': 'Numbers from pages found by a web search.',
    } as T);
  }
}

class _Fake extends MockApiClient {
  final paths = <String>[];
  Map<String, Object?>? lastBody;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    paths.add(path);
    if (path.endsWith('/topics')) {
      return ApiSuccess(<String, Object?>{
        'groups': [
          {'id': 'loans', 'title': 'Loans', 'side': 'me', 'topics': [
            {'id': 'loan_basics', 'title': 'Before any loan'}]},
          {'id': 'insurance', 'title': 'Insurance', 'side': 'me', 'topics': [
            {'id': 'ins_company_check', 'title': 'How to check a company'}]},
        ],
      } as T);
    }
    return ApiSuccess(<String, Object?>{
      'topic': 'loan_basics',
      'title': 'Before any loan',
      'group': 'loans',
      'sections': [
        {'id': 'what', 'title': 'What it is', 'points': [{'text': 'EMI = the monthly amount.', 'src': ''}]},
        {'id': 'rules', 'title': 'Rules (your rights)', 'points': [
          {'text': 'No prepayment charge on floating loans.', 'src': 'RBI Pre-payment Charges Directions 2025'}]},
      ],
      'pictures': [
        {'kind': 'flat', 'caption': "What 'flat 12%' really is", 'emi': 9333, 'real_rate': 21.5, 'rate': 12},
        {'kind': 'ratio', 'caption': '99 of 100 claims paid', 'num': 99, 'den': 100, 'pct': 99.0},
      ],
      'related': [{'id': 'loan_compare', 'title': 'Comparing loan offers'}],
      'help': [{'id': 'rbi', 'number': '14448', 'label': 'RBI complaints'}],
      'loan_compare': true,
      'note': 'For learning only, not advice.',
    } as T);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    paths.add(path);
    lastBody = (body as Map).cast<String, Object?>();
    return ApiSuccess(<String, Object?>{
      'rows': [
        {'label': 'Offer 1', 'emi': 8885, 'interest': 6619, 'fee': 1000, 'total_cost': 7619, 'real_rate': 14.0,
         'cheapest': true},
        {'label': 'Offer 2', 'emi': 8979, 'interest': 7745, 'fee': 0, 'total_cost': 7745, 'real_rate': 14.0,
         'cheapest': false},
      ],
      'line': 'Offer 1 costs least in total.',
    } as T);
  }
}

void main() {
  test('rupees use Indian grouping', () {
    expect(askodoxStudyRupees(1234567), '₹12,34,567');
    expect(askodoxStudyRupees(850), '₹850');
    expect(askodoxStudyRupees(100000), '₹1,00,000');
  });

  testWidgets('a topic opens with its sections, pictures and the loan compare', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Fake();
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: const MaterialApp(home: AskodoxMoneyStudyScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxMoneyStudyAsk')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMoneyStudyGroup-insurance')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMoneyStudyTopic-loan_basics')));
    await tester.pumpAndSettle();
    expect(api.paths, contains('/api/money-study/topic/loan_basics'));
    expect(find.text('What it is'), findsOneWidget);
    expect(find.text('RBI Pre-payment Charges Directions 2025'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxStudyPicture-flat')), findsOneWidget);
    expect(find.textContaining('21.5%'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxStudyPicture-ratio')), findsOneWidget);
    // Loan compare starts filled (never an empty box) and shows the cheapest.
    final go = find.byKey(const ValueKey('askodoxLoanCompareGo'));
    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pumpAndSettle();
    expect(api.paths.last, '/api/money-study/compare-loans');
    expect(((api.lastBody?['offers'] as List).first as Map)['amount'], '100000');
    expect(find.textContaining('costs least'), findsWidgets);
    expect(find.byKey(const ValueKey('askodoxMoneyStudyCall-rbi'), skipOffstage: false), findsOneWidget);
  });

  test('agents study page shows only for agent kinds of business', () {
    Set<String> pages(Map<String, Object?> kit) => {
          for (final p in askodoxSellerPages('c1', {'role': 'owner', 'template': 'general', 'kit': kit})) p.id,
        };
    expect(pages({'flows': ['6'], 'page_family': 'service', 'tools': ['agentstudy']}), contains('s.agentstudy'));
    expect(pages({'flows': ['1'], 'page_family': 'retail', 'tools': ['yield']}).contains('s.agentstudy'), isFalse);
  });

  testWidgets("a company's numbers come with their year and source", (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _InsurerFake();
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxInsurerNumbers()))),
    ));
    await tester.tap(find.byKey(const ValueKey('askodoxInsurerPick-LIC')));
    await tester.pumpAndSettle();
    expect(api.lastBody?['name'], 'LIC');
    expect(find.text('Acme Life'), findsOneWidget);
    expect(find.text('99.2%'), findsOneWidget);
    expect(find.text('1.92×'), findsOneWidget);
    expect(find.textContaining('FY2024-25'), findsOneWidget);
    expect(find.textContaining('year not given'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxStudyPicture-ratio')), findsOneWidget);
  });
}
