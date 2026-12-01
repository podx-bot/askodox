import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/rights/rights_help_screen.dart';

class _Fake extends MockApiClient {
  Map<String, Object?>? lastBody;

  static const _situations = [
    {'id': 'traffic_stop', 'title': 'Vehicle stopped for checking'},
    {'id': 'arrest', 'title': 'Being arrested / taken by police'},
  ];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(<String, Object?>{'situations': _situations} as T);

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    lastBody = (body as Map).cast<String, Object?>();
    return ApiSuccess(<String, Object?>{
      'matched': true,
      'situation': 'traffic_stop',
      'title': 'Vehicle stopped for checking',
      'situations': _situations,
      'sides': [
        {'id': 'you_can', 'title': 'Your rights', 'points': [
          {'text': 'Show documents from DigiLocker.', 'law': 'Central Motor Vehicles Rules', 'section': 'Rule 139'}]},
        {'id': 'officer_can', 'title': 'What the officer may do', 'points': [
          {'text': 'Ask for licence and RC.', 'law': 'Motor Vehicles Act 1988', 'section': 'Section 130'}]},
        {'id': 'you_must', 'title': 'What you must do', 'points': [
          {'text': 'Stop when signalled.', 'law': 'Motor Vehicles Act 1988', 'section': 'Section 130'}]},
        {'id': 'dont', 'title': 'Never do', 'points': [
          {'text': 'Never offer money.', 'law': 'Prevention of Corruption Act 1988', 'section': 'Section 8'}]},
      ],
      'help': [{'id': 'emergency', 'number': '112', 'label': 'Emergency'}],
      'note': 'General information, not a lawyer\'s advice.',
    } as T);
  }
}

void main() {
  testWidgets('a case chip shows the four sides with law + section', (tester) async {
    final api = _Fake();
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: const MaterialApp(home: AskodoxRightsHelpScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxRightsInput')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxRightsSituation-traffic_stop')));
    await tester.pumpAndSettle();
    expect(api.lastBody?['situation'], 'traffic_stop');
    expect(find.byKey(const ValueKey('askodoxRightsTabs')), findsOneWidget);
    expect(find.text('Your rights'), findsOneWidget);
    expect(find.text('Never do'), findsOneWidget);
    expect(find.textContaining('Rule 139'), findsOneWidget);
    // Swipe through the tabs to the last side ("Never do").
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byType(TabBarView), const Offset(-600, 0), 2000);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Section 8'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxRightsCall-emergency')), findsOneWidget);
  });
}
