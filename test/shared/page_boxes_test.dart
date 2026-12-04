import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/page_boxes.dart';

// Owner 2026-12-04: the ONE Ask button fills the boxes on screen; a box counts only while it is on screen.
void main() {
  testWidgets('boxes register while on screen; same labels get their own keys', (tester) async {
    final a = TextEditingController(), b = TextEditingController(), c = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Column(children: [
        AskodoxPageBox(controller: a, label: 'Name', child: TextField(controller: a)),
        AskodoxPageBox(controller: b, label: 'Phone', kind: 'phone', child: TextField(controller: b)),
        AskodoxPageBox(controller: c, label: 'Name', child: TextField(controller: c)),
      ])),
    ));
    final boxes = AskodoxPageBoxes.current();
    expect(boxes.map((f) => f.key), ['Name', 'Phone', 'Name 2']);
    expect(boxes[1].kind, 'phone');
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(AskodoxPageBoxes.current(), isEmpty, reason: 'a page that closed leaves nothing behind');
  });
}
