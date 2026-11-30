import 'package:podx/shared/widgets/rich_reply.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const lesson = 'మొక్క ఇలా పెరుగుతుంది:\n>> విత్తనం -> మొలక -> మొక్క\n\nనీళ్ళు ఎంత:\n%% వరి: 40\n%% జొన్న: 10\n\nవిత్తనం తర్వాత ఏమిటి?';

  test('lesson lines become a flow and bars; speech reads plain words', () {
    final blocks = askodoxParseReply(lesson);
    final flow = blocks.whereType<AskodoxFlow>().single;
    expect(flow.steps, ['విత్తనం', 'మొలక', 'మొక్క']);
    final bars = blocks.whereType<AskodoxBars>().single;
    expect(bars.rows.map((r) => r.$2), [40, 10]);
    final plain = askodoxPlainReply(lesson);
    expect(plain, contains('విత్తనం, మొలక, మొక్క'));
    expect(plain, isNot(contains('%%')));
    expect(plain, isNot(contains('>>')));
  });

  testWidgets('the reply draws the flow and the bars', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AskodoxRichReply(lesson, style: TextStyle()))));
    expect(find.byKey(const Key('askodoxLessonFlow')), findsOneWidget);
    expect(find.byKey(const Key('askodoxLessonBars')), findsOneWidget);
    expect(find.text('మొలక'), findsOneWidget);
  });
}
