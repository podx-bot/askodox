import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'package:podx/features/paymail/paymail_logic.dart';
import 'package:podx/features/paymail/paymail_screen.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server implements ApiClient {
  final posts = <String>[];

  ApiResult<T> _ok<T>(Map<String, Object?> data) => ApiSuccess<T>(data as T);

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async => switch (path) {
        '/api/me/paymail' => _ok<T>({'address': null, 'forwarding': {'state': 'none'}}),
        '/api/me/paymail/banks' => _ok<T>({
            'banks': [
              {'id': 'hdfc', 'name': 'HDFC Bank', 'sms': ['HDFCBK']},
              {'id': 'sbi', 'name': 'SBI', 'sms': ['SBIINB']},
            ]
          }),
        _ => _ok<T>({'ids': []}),
      };

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    posts.add(path);
    return switch (path) {
      '/api/me/paymail' => _ok<T>({'address': 'pay-abc@fwd.askodox.com', 'forwarding': {'state': 'none'}}),
      '/api/me/paymail/filter' => _ok<T>({'query': 'from:(hdfcbank.net)'}),
      _ => _ok<T>({}),
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

void main() {
  const channel = MethodChannel('askodox.test/paymail_alerts');

  testWidgets('one yes: banks found on the phone go straight to the Gmail steps; banks can still be changed',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'events') {
        return jsonEncode([
          {'bank_sms_from': 'AD-HDFCBK-S', 'direction': 'in', 'amount_paise': 10000},
        ]);
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final server = _Server();
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(server, 'tok')),
        askodoxPaymentAlertsBridgeProvider.overrideWithValue(AskodoxPaymentAlertsBridge(channel)),
        askodoxGuideSpeakerProvider.overrideWithValue((text, language) async {}),
      ],
      child: const MaterialApp(locale: Locale('en'), home: AskodoxPayMailScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxPayMailSetupYes')), 200);
    await tester.tap(find.byKey(const Key('askodoxPayMailSetupYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPayMailGuide')), findsOneWidget, reason: 'no separate bank screen when banks were found');
    expect(find.byKey(const Key('askodoxPayMailBanks')), findsNothing);
    expect(server.posts, containsAll(['/api/me/paymail', '/api/me/paymail/filter']));
    // "Back" on a Gmail step = the step before; "Done, next" / "Back" / "Later", no stop answer
    expect(find.byKey(const Key('askodoxPayMailStepStop')), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxPayMailStepEdit')), 200);
    expect(find.text(askodoxPayMailWord('doneNext', 'te')).evaluate().length + find.text(askodoxPayMailWord('doneNext', 'en')).evaluate().length, 1);
    await tester.tap(find.byKey(const Key('askodoxPayMailStepEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPayMailBanks')), findsOneWidget, reason: 'step 1 -> back to the banks');
  });
}
