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

  testWidgets('every labelled box of the page is found; hidden, PIN and read-only boxes never', (tester) async {
    final said = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Column(children: [
        TextField(decoration: const InputDecoration(labelText: 'Customer name'), onChanged: said.add),
        const TextField(keyboardType: TextInputType.phone, decoration: InputDecoration(hintText: 'Mobile number')),
        const TextField(obscureText: true, decoration: InputDecoration(labelText: 'PIN')),
        const TextField(readOnly: true, decoration: InputDecoration(labelText: 'Total')),
        const Offstage(child: TextField(decoration: InputDecoration(labelText: 'Other tab'))),
        const TextField(),
      ])),
    ));
    final found = askodoxFindScreenBoxes(tester.binding.rootElement);
    expect(found.map((f) => f.label), ['Customer name', 'Mobile number']);
    expect(found[1].kind, 'phone');
    found.first.apply!('Rama');
    expect(found.first.controller!.text, 'Rama');
    expect(said, ['Rama'], reason: 'a page that keeps the value from onChanged sees it too');

    AskodoxPageBoxes.snapshotScreen();
    expect(AskodoxPageBoxes.current().map((f) => f.key), ['Customer name', 'Mobile number']);
    AskodoxPageBoxes.clearSnapshot();
    expect(AskodoxPageBoxes.current(), isEmpty);
  });
}
