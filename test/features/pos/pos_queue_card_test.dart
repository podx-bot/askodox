// Owner 2026-12-18 audit: the offline-bills card lived only on the old shop dashboard (/pos/:id). That page is gone,
// so the card now sits on the shop side page; it shows only when bills wait.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_queue_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(const ProviderScope(
    child: MaterialApp(home: Scaffold(body: AskodoxPosQueueCard(businessId: 'b1'))),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('nothing shows while no bill waits', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);
    expect(find.byKey(const Key('askodoxPosQueue')), findsNothing);
  });

  testWidgets('waiting and refused bills show with Send now', (tester) async {
    SharedPreferences.setMockInitialValues({
      askodoxPosQueueKey: jsonEncode([
        {'status': 'pending', 'txn': 'a'},
        {'status': 'pending', 'txn': 'b'},
        {'status': 'rejected', 'txn': 'c'},
      ]),
    });
    await _pump(tester);
    expect(find.byKey(const Key('askodoxPosQueue')), findsOneWidget);
    expect(find.text('2 bills waiting to send'), findsOneWidget);
    expect(find.textContaining('1 rejected'), findsOneWidget);
    expect(find.byKey(const Key('askodoxPosQueueSend')), findsOneWidget);
  });

  test('the shop side page carries the card', () {
    const path = 'lib/features/money_home/money_home_screen.dart';
    expect(File(path).readAsStringSync().contains('AskodoxPosQueueCard('), isTrue, reason: path);
  });
}
