import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/calls/call_engine.dart';
import 'package:podx/features/calls/calls_screens.dart';

class _Fake extends MockApiClient {
  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path == '/api/me/call-settings') {
      return ApiSuccess(<String, Object?>{
        'settings': {'ai_answer': true, 'ai_note': 'Busy till 6', 'label': 'Ram'}
      } as T);
    }
    return ApiSuccess(<String, Object?>{
      'calls': [
        {'id': 'c1', 'peer': 'Ravi', 'side': 'caller', 'state': 'missed', 'end_reason': 'busy'}
      ]
    } as T);
  }
}

void main() {
  test('state words', () {
    expect(askodoxCallStateText('missed', te: false, caller: true, reason: 'busy'), 'On another call');
    expect(askodoxCallStateText('ringing', te: false, caller: false), 'Incoming call');
    expect(askodoxCallFinished('declined'), isTrue);
    expect(askodoxCallFinished('ai'), isFalse);
  });

  testWidgets('calls page shows AI answering settings and recent calls', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(_Fake())],
      child: const MaterialApp(home: AskodoxCallsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCallNumber')), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('askodoxCallAiAnswer'))).value, isTrue);
    expect(find.text('Busy till 6'), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.text('On another call'), findsOneWidget);
    // Owner 2026-12-02: one mode; ASKODOX Answer hides the "if I don't pick up" switch (it always answers).
    expect(find.byKey(const Key('askodoxCallMode-me')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCallMode-answer')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxCallAiAnswer')), findsNothing);
  });
}
