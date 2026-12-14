import 'package:flutter/material.dart';

import 'askodox_fill_bar.dart' show AskodoxFillField;

/// The typing boxes on the screen right now (owner 2026-12-04, "users only say yes / no / stop"): every
/// [AskodoxPageBox] registers its box while it is on screen, so the ONE Ask button can fill a whole page from what the
/// person says ("Rama, 8125656812, advance 9000") and the person only checks it. Nothing is saved by the filling.
class AskodoxPageBoxes {
  AskodoxPageBoxes._();
  static final _boxes = <Object, AskodoxFillField>{};

  static void add(Object owner, AskodoxFillField field) => _boxes[owner] = field;
  static void remove(Object owner) => _boxes.remove(owner);

  /// Boxes found on the page by [snapshotScreen] (every TextField, no wrapping needed), until [clearSnapshot].
  static List<AskodoxFillField> _found = const [];

  /// The boxes on screen, with unique keys (two boxes with one label get `label`, `label 2`, ...): the registered
  /// [AskodoxPageBox]es first, then the boxes [snapshotScreen] found (one entry per controller).
  static List<AskodoxFillField> current() {
    final seen = <String, int>{};
    final controllers = <TextEditingController>{};
    return [
      for (final f in [..._boxes.values, ..._found])
        if (f.controller != null && controllers.add(f.controller!))
          AskodoxFillField(_unique(f.key, seen), f.label, kind: f.kind, controller: f.controller, apply: f.apply),
    ];
  }

  /// Finds every typing box of the page in front (owner 2026-12-04: "every page, every box" -- not only the ones a
  /// developer wrapped). Call it BEFORE a sheet opens over the page: only boxes of the current route count. Skipped:
  /// hidden boxes (passwords, OTP, PIN: the person types those), read-only boxes, and boxes with no label or hint
  /// (nothing to match the words to).
  static void snapshotScreen() => _found = askodoxFindScreenBoxes(WidgetsBinding.instance.rootElement);

  static void clearSnapshot() => _found = const [];

  static String _unique(String key, Map<String, int> seen) {
    final n = (seen[key] ?? 0) + 1;
    seen[key] = n;
    return n == 1 ? key : '$key $n';
  }
}

/// Every fillable typing box under [root] that belongs to the route in front (pure walk; tests pass their own root).
List<AskodoxFillField> askodoxFindScreenBoxes(Element? root) {
  if (root == null) return const [];
  final out = <AskodoxFillField>[];
  void visit(Element element) {
    final widget = element.widget;
    if (widget is EditableText) {
      final field = _boxOf(element, widget);
      if (field != null) out.add(field);
      return;
    }
    element.visitChildren(visit);
  }

  root.visitChildren(visit);
  return out;
}

/// The same boxes as [askodoxFindScreenBoxes], each with the element of its whole box (the [InputDecorator] around
/// it, else the typing line itself), in the order they are seen on the screen (top to bottom, then left to right).
/// Owner 2026-12-14: the box guide lights up one box at a time and needs where each box is.
List<(AskodoxFillField, Element)> askodoxFindScreenBoxElements(Element? root) {
  if (root == null) return const [];
  final out = <(AskodoxFillField, Element)>[];
  void visit(Element element) {
    final widget = element.widget;
    if (widget is EditableText) {
      final field = _boxOf(element, widget);
      if (field != null) {
        Element whole = element;
        var depth = 0;
        element.visitAncestorElements((above) {
          if (above.widget is InputDecorator) {
            whole = above;
            return false;
          }
          return ++depth < 16 && above.widget is! Scrollable;
        });
        out.add((field, whole));
      }
      return;
    }
    element.visitChildren(visit);
  }

  root.visitChildren(visit);
  Offset at(Element e) {
    final box = e.renderObject;
    if (box is RenderBox && box.attached && box.hasSize) return box.localToGlobal(Offset.zero);
    return const Offset(1e9, 1e9);
  }

  out.sort((a, b) {
    final pa = at(a.$2), pb = at(b.$2);
    final dy = pa.dy - pb.dy;
    if (dy.abs() > 12) return dy < 0 ? -1 : 1;
    return pa.dx.compareTo(pb.dx);
  });
  return out;
}

AskodoxFillField? _boxOf(Element element, EditableText box) {
  if (box.obscureText || box.readOnly) return null;
  var hidden = false; // another tab of the app, or a page kept behind: never filled
  element.visitAncestorElements((above) {
    final w = above.widget;
    if (w is Offstage && w.offstage) hidden = true;
    return !hidden;
  });
  if (hidden) return null;
  final route = ModalRoute.of(element);
  // A box outside every page (the bottom bar's own ask box, a test card) is never a page box (owner 2026-12-07).
  if (route == null || !route.isCurrent) return null;
  final decoration = element.findAncestorWidgetOfExactType<InputDecorator>()?.decoration;
  final label = _labelOf(decoration);
  if (label.isEmpty) return null;
  final type = box.keyboardType.index;
  // A search box (search icon / search key) is the person's own question: never filled (owner 2026-12-09 phone:
  // a shop-finder box got "చికెన్ మరియు మటన్ షాప్" put in it).
  final icon = decoration?.prefixIcon ?? decoration?.suffixIcon;
  final isSearch = box.textInputAction == TextInputAction.search ||
      (icon is Icon && (icon.icon == Icons.search || icon.icon == Icons.search_rounded));
  final kind = isSearch
      ? 'search'
      : type == TextInputType.phone.index
      ? 'phone'
      : type == TextInputType.number.index
          ? 'number'
          : 'text';
  final controller = box.controller;
  final changed = box.onChanged;
  return AskodoxFillField(label, label, kind: kind, controller: controller, apply: (value) {
    controller.text = value;
    changed?.call(value); // pages that keep the value from onChanged see it too
  });
}

String _labelOf(InputDecoration? decoration) {
  if (decoration == null) return '';
  String clean(String? text) => (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final label = decoration.label;
  final fromWidget = label is Text ? clean(label.data) : '';
  for (final text in [clean(decoration.labelText), fromWidget, clean(decoration.hintText), clean(decoration.helperText)]) {
    if (text.isNotEmpty) return text.length > 60 ? text.substring(0, 60) : text;
  }
  return '';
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
