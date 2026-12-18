import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/profile/presentation/profile_memory_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedIn extends AuthController {
  _SignedIn(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919800000000', role: UserRole.buyer, displayName: 'Ravi'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 't',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

/// A fake /api/me/memory server that records every call.
class _MemoryApi implements ApiClient {
  bool enabled = true;
  bool? chosen;
  final calls = <String>[];
  List<Map<String, Object?>> items = [
    {'id': 1, 'role': 'buyer', 'kind': 'need', 'category': 'electronics', 'subject': '43 inch TV',
      'details': {'budget': 30000}, 'status': 'active', 'visibility': 'private'},
    {'id': 2, 'role': 'service_taker', 'kind': 'need', 'category': 'services', 'subject': 'plumber',
      'details': <String, Object?>{}, 'status': 'updated', 'visibility': 'private'},
  ];
  List<Map<String, Object?>> facts = [
    {'id': 9, 'kind': 'budget', 'label': 'Phone budget', 'value': '₹15,000'},
  ];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    calls.add('GET $path');
    return ApiSuccess(<String, Object?>{'enabled': enabled, if (chosen != null) 'chosen': chosen, 'items': items, 'facts': facts} as T);
  }

  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    calls.add('PUT $path $body');
    enabled = (body as Map)['enabled'] == true;
    if (chosen != null) chosen = true;
    return ApiSuccess(<String, Object?>{'enabled': enabled} as T);
  }

  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    calls.add('PATCH $path $body');
    final id = int.parse(path.split('/').last);
    items = [
      for (final i in items) i['id'] == id ? {...i, ...?(body as Map<String, Object?>?)} : i,
    ];
    return ApiSuccess(<String, Object?>{} as T);
  }

  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    calls.add('DELETE $path');
    if (path.contains('confirm=DELETE')) {
      items = [];
      facts = [];
    } else if (path.contains('/facts/')) {
      final id = int.parse(path.split('/').last);
      facts = [for (final f in facts) if (f['id'] != id) f];
    } else {
      final id = int.parse(path.split('/').last);
      items = [for (final i in items) if (i['id'] != id) i];
    }
    return ApiSuccess(<String, Object?>{} as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<_MemoryApi> _pump(WidgetTester tester, {bool? chosen, bool enabled = true}) async {
  SharedPreferences.setMockInitialValues({});
  final api = _MemoryApi()
    ..chosen = chosen
    ..enabled = enabled;
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authSessionProvider.overrideWith((ref) => _SignedIn(ref.watch(sessionManagerProvider))),
      apiClientProvider.overrideWithValue(api),
    ],
    child: const MaterialApp(home: ProfileMemoryScreen()),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('always on like History: no consent card, no switch (owner 2026-12-01)', (tester) async {
    await _pump(tester, chosen: false);
    expect(find.byKey(const Key('askodoxMemoryConsent')), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byKey(const Key('askodoxMemoryEnabled')), findsNothing, reason: 'only shown to someone who turned it off');
  });

  testWidgets('someone who turned it off earlier can turn it back on', (tester) async {
    final api = await _pump(tester, enabled: false);
    await tester.tap(find.byKey(const Key('askodoxMemoryEnabled')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('PUT /api/me/memory/settings {enabled: true}'));
    expect(find.byKey(const Key('askodoxMemoryEnabled')), findsNothing);
  });

  testWidgets('About you: facts shown and deleted one by one', (tester) async {
    final api = await _pump(tester);
    expect(find.byKey(const Key('askodoxMemoryAboutYou')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMemoryFact-9')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMemoryFactDelete-9')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('DELETE /api/me/memory/facts/9'));
    expect(find.byKey(const ValueKey('askodoxMemoryFact-9')), findsNothing);
  });

  testWidgets('memory grouped by role (Service taker = services / jobs), with statuses', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('askodoxMemoryRole-buyer')), findsOneWidget);
    expect(find.text('Service taker (services / jobs)'), findsOneWidget);
    expect(find.text('43 inch TV'), findsOneWidget);
    expect(find.textContaining('Updated'), findsOneWidget);
    expect(find.textContaining('never OTPs, passwords or card numbers'), findsOneWidget);
  });

  testWidgets('mark completed, correct, delete one, delete all (confirmed)', (tester) async {
    final api = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('askodoxMemoryDone-1')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('PATCH /api/me/memory/1 {status: completed}'));
    expect(find.textContaining('Completed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('askodoxMemoryEdit-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxMemoryEditField')), '50 inch TV');
    await tester.tap(find.byKey(const Key('askodoxMemoryEditSave')));
    await tester.pumpAndSettle();
    expect(find.text('50 inch TV'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMemoryDelete-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxMemoryDelete-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAskYesYes')));
    await tester.pumpAndSettle();
    expect(find.text('plumber'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('askodoxMemoryDeleteAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMemoryDeleteAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMemoryDeleteAllConfirm')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('DELETE /api/me/memory?confirm=DELETE'));
    expect(find.byKey(const Key('askodoxMemoryEmpty')), findsOneWidget);
  });
}
