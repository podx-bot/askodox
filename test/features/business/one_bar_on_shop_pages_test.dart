import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/business/presentation/biz_hub.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

class _Api implements ApiClient {
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    final words = '${(body as Map?)?['text'] ?? ''}';
    return ApiSuccess((words.contains('sell')
        ? <String, Object?>{'reply': 'Today Rs 250', 'open': null, 'intent': 'answer'}
        : <String, Object?>{'reply': 'I did not understand', 'open': null, 'intent': 'unknown'}) as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Owner phone 2026-12-16: My Business showed two chat bars, one above the other.
void main() {
  tearDown(() {
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
  });

  Widget app() => ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(_Api(), authToken: 't'))],
        child: MaterialApp.router(
          routerConfig: GoRouter(initialLocation: '/biz/b1/orders', routes: [
            GoRoute(
              path: '/biz/:id/orders',
              builder: (_, s) => Scaffold(
                  body: Column(children: [const Spacer(), AskodoxAskBar(businessId: s.pathParameters['id']!, page: 'orders')])),
            ),
          ]),
        ),
      );

  testWidgets('with the page bar on, the shop page draws no bar of its own and the page bar does its work', (tester) async {
    askodoxAskEverywhereOn = true;
    askodoxEyeBarOn = true;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAskText')), findsNothing);
    final ask = AskodoxEyeBarWords.askerFor('/biz/:id/orders');
    expect(ask, isNotNull);
    expect(await ask!('how much did we sell today'), 'Today Rs 250');
    expect(await ask('what is this page'), isNull, reason: 'not shop work: the page help answers');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(AskodoxEyeBarWords.askerFor('/biz/:id/orders'), isNull, reason: 'gone with the page');
  });

  testWidgets('without the page bar the shop page keeps its own bar', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAskText')), findsOneWidget);
    expect(AskodoxEyeBarWords.askerFor('/biz/:id/orders'), isNull);
  });
}
