import 'package:flutter/material.dart';

/// Owner phone 2026-12-16: "my cursor is in the box, I spoke on the bar's mic, the words must come where the cursor is."
/// The typing box of the page in front that holds the cursor. The bottom bar's own box (outside every page), read-only
/// boxes and password / PIN boxes are never it.
class AskodoxFocusedPageBox {
  AskodoxFocusedPageBox._(this._box);
  final EditableTextState _box;

  static AskodoxFocusedPageBox? now() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return null;
    final box = context.findAncestorStateOfType<EditableTextState>();
    if (box == null || !_usable(box)) return null;
    return AskodoxFocusedPageBox._(box);
  }

  static bool _usable(EditableTextState box) {
    if (!box.mounted || box.widget.readOnly || box.widget.obscureText) return false;
    return ModalRoute.of(box.context)?.isCurrent ?? false;
  }

  /// Puts the spoken [words] in at the cursor. False = nothing was put in (the box is gone, or a number box heard no
  /// single number), so the bar does with the words what it always did.
  bool put(String words) {
    if (!_usable(_box)) return false;
    final box = _box.widget;
    final type = box.keyboardType.index;
    final phone = type == TextInputType.phone.index;
    final number = phone || type == TextInputType.number.index;
    final old = box.controller.value;
    final TextEditingValue next;
    if (number) {
      final value = askodoxSpokenNumber(words, phone: phone);
      if (value.isEmpty) return false;
      next = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
    } else {
      next = askodoxWordsAtCursor(old, words);
    }
    var value = next;
    for (final f in box.inputFormatters ?? const []) {
      value = f.formatEditUpdate(old, value);
    }
    if (value.text == old.text) return number && value.text == next.text;
    box.controller.value = value;
    box.onChanged?.call(value.text);
    return true;
  }
}

/// The one number in the spoken words ("10 rupees" -> "10", "1,250" -> "1250"); "" when there is none or more than one.
/// A phone number said in groups is one number.
String askodoxSpokenNumber(String words, {bool phone = false}) {
  if (phone) return words.replaceAll(RegExp('[^0-9]'), '');
  final found = RegExp(r'\d[\d,]*(\.\d+)?').allMatches(words).toList();
  return found.length == 1 ? found.single.group(0)!.replaceAll(',', '') : '';
}

/// [words] put in at the cursor (a selection is replaced), with one space where they would touch another word.
TextEditingValue askodoxWordsAtCursor(TextEditingValue old, String words) {
  final said = words.trim();
  final at = old.selection.isValid ? old.selection : TextSelection.collapsed(offset: old.text.length);
  final before = at.textBefore(old.text);
  final after = at.textAfter(old.text);
  final space = RegExp(r'\s');
  final left = before.isEmpty || space.hasMatch(before[before.length - 1]) ? '' : ' ';
  final right = after.isEmpty || space.hasMatch(after[0]) ? '' : ' ';
  final head = '$before$left$said';
  return TextEditingValue(text: '$head$right$after', selection: TextSelection.collapsed(offset: head.length));
}
