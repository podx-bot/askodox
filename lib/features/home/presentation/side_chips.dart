import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../config/theme/askodox_fonts.dart';
import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// THE CHIPS AT THE SIDE OF THE CHAT (owner 2026-12-30, docs/designs/side-chips/): the talk stays empty; what one can say
/// next stands at a gold tab on the right edge. An answer's own choices open by themselves, once; a tap says one.
class AskodoxSideChip {
  const AskodoxSideChip(this.label, this.onTap, {this.key, this.strong = false});
  final String label;
  final VoidCallback? onTap;
  final Key? key;

  /// The yes of a yes / change / no.
  final bool strong;
}

class AskodoxSideChips extends StatefulWidget {
  const AskodoxSideChips({
    super.key,
    required this.chips,
    required this.token,
    required this.te,
    required this.opens,
    required this.away,
    required this.foot,
    this.dot = false,
    this.more = const [],
    this.slim = false,
    this.onMic,
  });

  final List<AskodoxSideChip> chips;

  /// Names what the chips belong to (the answer's place in the talk). A new one = a new set.
  final String token;
  final bool te;

  /// These are an answer's own choices: they open by themselves. False = what one can always ask; only a tap opens it.
  final bool opens;

  /// The person is reading older words: the chips step aside until they are back at the end.
  final ValueNotifier<bool> away;

  /// The empty room the list keeps at its end, so that the last words never stand under the chips.
  final ValueNotifier<double> foot;

  /// Something runs or waits behind the tab.
  final bool dot;

  /// Small pills of other parts (drawn under the chips).
  final List<Widget> more;

  /// Over a full page (owner 2026-12-30: "the same chips inside the big pages"): the tab stays in the page's margin.
  final bool slim;

  /// A small mic in the same tab (owner 2026-12-31): on a page whose bottom belongs to its own button.
  final VoidCallback? onMic;

  static const double tabHeight = 72, micHeight = 56, _gap = 10;

  @override
  State<AskodoxSideChips> createState() => _AskodoxSideChipsState();
}

class _AskodoxSideChipsState extends State<AskodoxSideChips> {
  final _box = GlobalKey();
  late bool _open = widget.opens;

  @override
  void didUpdateWidget(AskodoxSideChips old) {
    super.didUpdateWidget(old);
    if (old.token != widget.token) _open = widget.opens;
  }

  void _tab() {
    if (_open && widget.away.value) {
      widget.away.value = false; // they had stepped aside: a tap brings them back
      return;
    }
    if (!_open) widget.away.value = false;
    setState(() => _open = !_open);
  }

  void _measure() {
    if (!mounted || (_open && widget.away.value)) return; // stepped aside: the room stays, or the page would jump
    final tall = _open ? (_box.currentContext?.size?.height ?? 0) : 0.0;
    final foot = math.max(tall, AskodoxSideChips.tabHeight) + AskodoxSideChips._gap * 2;
    if ((foot - widget.foot.value).abs() > 1) widget.foot.value = foot;
  }

  Widget _chip(AskodoxSideChip c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Material(
          color: c.strong ? AskodoxLook.accent : AskodoxLook.sheet,
          elevation: 1.5,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: c.strong ? AskodoxLook.accent : AskodoxLook.line, width: 1.2)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: c.key,
            onTap: c.onTap == null
                ? null
                : () {
                    setState(() => _open = false);
                    c.onTap!();
                  },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(c.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontFamily: AskodoxLook.letters,
                          fontFamilyFallback: askodoxFontFallback,
                          fontSize: 17,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                          color: c.strong ? AskodoxLook.onAccent : AskodoxLook.text)),
                ]),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return ValueListenableBuilder<bool>(
        valueListenable: widget.away, builder: (context, away, _) => _draw(context, te, _open && !away));
  }

  Widget _draw(BuildContext context, bool te, bool shown) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return LayoutBuilder(builder: (context, room) {
      // No room for two chips (a small phone with a tall card above the box): only the tab, a tap still opens them.
      final most = math.max(120.0, room.maxHeight * .7);
      return Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.only(bottom: AskodoxSideChips._gap),
          child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (shown)
              ConstrainedBox(
                key: const Key('askodoxSideChips'),
                constraints: BoxConstraints(
                    maxHeight: math.min(most, room.maxHeight), maxWidth: math.min(340, room.maxWidth * .78)),
                child: SingleChildScrollView(
                  key: _box,
                  primary: false,
                  padding: const EdgeInsets.only(left: 12, right: 10),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (final c in widget.chips) _chip(c),
                    ...widget.more,
                  ]),
                ),
              ),
            Semantics(
              button: widget.onMic == null,
              excludeSemantics: widget.onMic == null,
              label: widget.onMic != null ? null : shown
                  ? askodoxWords(te, 'చిప్స్ దాచు', 'Hide the choices')
                  : askodoxWords(te, 'ఏం అడగొచ్చో చూపించు', 'Show what I can ask'),
              // The slim tab is easier to hit than it looks: a finger's width before it counts too.
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.slim && !shown && widget.onMic == null ? _tab : null,
                child: Padding(
                  padding: EdgeInsets.only(left: widget.slim && !shown && widget.onMic == null ? 14 : 0),
                  child: Material(
                color: AskodoxLook.accent,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                clipBehavior: Clip.antiAlias,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (widget.onMic == null || widget.chips.isNotEmpty) InkWell(
                  key: const Key('askodoxSideTab'),
                  onTap: _tab,
                  child: SizedBox(
                    // At rest on a page it stays inside the page's own edge: at 34 it lay over the last word of every line (owner's phone 2027-01-01).
                    width: widget.onMic != null ? 48 : (widget.slim && !shown ? 22 : widget.slim ? 34 : 48),
                    height: AskodoxSideChips.tabHeight,
                    child: Stack(alignment: Alignment.center, children: [
                      // One arrow, turned: a patch cannot bring a new icon.
                      RotatedBox(
                          quarterTurns: shown ? 0 : 2,
                          child: const Icon(Icons.chevron_right_rounded, size: 30, color: AskodoxLook.onAccent)),
                      if (widget.dot && !shown)
                        Positioned(
                          key: const Key('askodoxSideDot'),
                          top: 9,
                          right: 11,
                          child: Container(
                              width: 11,
                              height: 11,
                              decoration: const BoxDecoration(color: AskodoxLook.brandInk, shape: BoxShape.circle)),
                        ),
                    ]),
                  ),
                  ),
                  if (widget.onMic != null)
                    Semantics(
                      button: true,
                      label: askodoxWords(te, 'మైక్: అడగండి లేదా చెప్పండి', 'Mic: ask or say it'),
                      excludeSemantics: true,
                      child: InkWell(
                        key: const Key('askodoxSideMic'),
                        onTap: widget.onMic,
                        child: const SizedBox(
                            width: 48,
                            height: AskodoxSideChips.micHeight,
                            child: Icon(Icons.mic_rounded, size: 26, color: AskodoxLook.onAccent)),
                      ),
                    ),
                ]),
              ),
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

/// "ఇక్కడి నుంచి నా బిజినెస్": the talk moved to the other side by itself.
class AskodoxSideLine extends StatelessWidget {
  const AskodoxSideLine({super.key, required this.seller, required this.te});
  final bool seller, te;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          key: ValueKey('askodoxSideLine-${seller ? 'seller' : 'buyer'}'),
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(16)),
          child: Text(
              seller
                  ? askodoxWords(te, 'ఇక్కడి నుంచి నా బిజినెస్', 'From here: My Business')
                  : askodoxWords(te, 'ఇక్కడి నుంచి నేను', 'From here: Me'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.accentInk)),
        ),
      );
}
