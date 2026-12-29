import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// One big picture button (owner 2026-12-29: "inner pages must be easy"): a picture and two or three words, the whole
/// tile is the button. [wide] = the first choice, across the page in the counter colour.
class AskodoxBigTile extends StatelessWidget {
  const AskodoxBigTile({super.key, required this.icon, required this.label, required this.onTap, this.wide = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final picture = Icon(icon, size: wide ? 56 : 44, color: wide ? AskodoxLook.accent : AskodoxLook.accentText);
    final words = Text(label,
        textAlign: wide ? TextAlign.start : TextAlign.center,
        style: TextStyle(
            fontSize: wide ? 22 : 18, height: 1.35, fontWeight: FontWeight.w700, color: wide ? AskodoxLook.headerInk : AskodoxLook.text));
    return Semantics(
      button: true,
      child: Material(
        color: wide ? AskodoxLook.headerBar : AskodoxLook.sheet,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: wide ? BorderSide.none : BorderSide(color: AskodoxLook.line, width: 1.2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 124),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 8, vertical: 14),
              child: wide
                  ? Row(children: [picture, const SizedBox(width: 20), Expanded(child: words)])
                  : Column(mainAxisAlignment: MainAxisAlignment.center, children: [picture, const SizedBox(height: 8), words]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tiles two in a row, equal heights; a wide one, or the last of an odd number, takes the whole row.
class AskodoxBigTiles extends StatelessWidget {
  const AskodoxBigTiles({super.key, required this.tiles});
  final List<AskodoxBigTile> tiles;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      final a = tiles[i];
      if (a.wide || i + 1 >= tiles.length || tiles[i + 1].wide) {
        rows.add(a);
      } else {
        rows.add(IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: tiles[++i]),
          ]),
        ));
      }
      rows.add(const SizedBox(height: 12));
    }
    if (rows.isNotEmpty) rows.removeLast();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}
