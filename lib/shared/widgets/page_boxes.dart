import 'package:flutter/widgets.dart';

import 'askodox_fill_bar.dart' show AskodoxFillField;

/// The typing boxes on the screen right now (owner 2026-12-04, "users only say yes / no / stop"): every
/// [AskodoxPageBox] registers its box while it is on screen, so the ONE Ask button can fill a whole page from what the
/// person says ("Rama, 8125656812, advance 9000") and the person only checks it. Nothing is saved by the filling.
class AskodoxPageBoxes {
  AskodoxPageBoxes._();
  static final _boxes = <Object, AskodoxFillField>{};

  static void add(Object owner, AskodoxFillField field) => _boxes[owner] = field;
  static void remove(Object owner) => _boxes.remove(owner);

  /// The boxes on screen, with unique keys (two boxes with one label get `label`, `label 2`, ...).
  static List<AskodoxFillField> current() {
    final seen = <String, int>{};
    return [
      for (final f in _boxes.values)
        if (f.controller != null)
          AskodoxFillField(_unique(f.key, seen), f.label, kind: f.kind, controller: f.controller),
    ];
  }

  static String _unique(String key, Map<String, int> seen) {
    final n = (seen[key] ?? 0) + 1;
    seen[key] = n;
    return n == 1 ? key : '$key $n';
  }
}

/// Wraps a typing box so the Ask button knows it is on screen ([AskodoxPageBoxes]).
class AskodoxPageBox extends StatefulWidget {
  const AskodoxPageBox({super.key, required this.controller, required this.label, this.kind = 'text', required this.child});
  final TextEditingController controller;
  final String label;

  /// text | number | phone
  final String kind;
  final Widget child;

  @override
  State<AskodoxPageBox> createState() => _AskodoxPageBoxState();
}

class _AskodoxPageBoxState extends State<AskodoxPageBox> {
  void _register() =>
      AskodoxPageBoxes.add(this, AskodoxFillField(widget.label, widget.label, kind: widget.kind, controller: widget.controller));

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(covariant AskodoxPageBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    _register();
  }

  @override
  void dispose() {
    AskodoxPageBoxes.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
