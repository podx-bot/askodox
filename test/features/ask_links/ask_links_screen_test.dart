import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/ask_links/ask_links_screen.dart';

class _Fake extends MockApiClient {
  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(<String, Object?>{
        'links': [
          {
            'token': 'a' * 32,
            'to_name': 'Ravi',
            'ask': 'Servicing tomorrow 10 am?',
            'open': true,
            'new': true,
            'turns': [
              {'who': 'person', 'text': 'Can I come at 4?'},
            ],
          },
        ],
      } as T);
}

void main() {
  test('share text puts the question first and the askodox.com link', () {
    final text = askodoxAskLinkShareText(ask: 'Coming today?', token: 'b' * 32, te: false);
    expect(text, startsWith('Coming today?'));
    expect(text, contains('https://askodox.com/c/${'b' * 32}'));
  });

  testWidgets('lists links with the last reply', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(_Fake())],
      child: const MaterialApp(home: AskodoxAskLinksScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('askodoxAskLink-${'a' * 32}')), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.text('Can I come at 4?'), findsOneWidget);
    expect(find.byKey(const Key('askodoxAskLinkNew')), findsOneWidget);
  });
}
