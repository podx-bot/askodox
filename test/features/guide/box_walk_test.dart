import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/box_walk.dart';

class _Host extends StatefulWidget {
  const _Host({super.key, required this.fields});
  final List<Widget> fields;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  Widget? layer;
  void show(Widget w) => setState(() => layer = w);

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(children: [
          Column(children: widget.fields),
          if (layer != null) Positioned.fill(child: layer!),
        ]),
      );
}

void main() {
  testWidgets('box guide: each empty box in turn, an example fills it, then a read-back yes', (tester) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final spoken = <String>[];
    bool? ended;
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(MaterialApp(
      home: _Host(key: host, fields: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Shop name')),
        TextField(controller: phone, decoration: const InputDecoration(labelText: 'Phone number')),
      ]),
    ));
    final boxes = askodoxWalkBoxes();
    expect(boxes.length, 2);
    host.currentState!.show(AskodoxBoxWalkLayer(
      boxes: boxes,
      te: false,
      onEnd: (ok) => ended = ok,
      speak: spoken.add,
      words: (box) async =>
          AskodoxWalkWords(askodoxWalkLine(box, false).line, box.controller == name ? const ['Ravi Stores'] : const []),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('askodoxBoxWalk')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBoxWalkCount')), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxBoxWalkExample-0')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(name.text, 'Ravi Stores');

    phone.text = '9876543210';
    await tester.tap(find.byKey(const Key('askodoxBoxWalkNext')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('askodoxBoxWalkReadBack')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBoxWalkYes')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ended, isTrue);
    expect(spoken, isNotEmpty);
  });

  testWidgets('stop ends the box guide without a yes', (tester) async {
    final c = TextEditingController();
    bool? ended;
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(MaterialApp(
      home: _Host(key: host, fields: [TextField(controller: c, decoration: const InputDecoration(labelText: 'Price'))]),
    ));
    host.currentState!.show(AskodoxBoxWalkLayer(boxes: askodoxWalkBoxes(), te: true, onEnd: (ok) => ended = ok));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('askodoxBoxWalkStop')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ended, isFalse);
  });
}
