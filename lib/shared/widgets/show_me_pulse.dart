import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// Owner 2026-12-07: "for people who cannot read, the app must SAY and SHOW". While [active], the wrapped button gets
/// a soft pulsing saffron ring and a pointing hand, so the person sees WHERE to tap while the voice says WHAT to do.
/// Never animates when [active] is false (tests and the eye-closed case stay still).
class AskodoxShowMe extends StatefulWidget {
  const AskodoxShowMe({super.key, required this.active, required this.child, this.radius = 18});
  final bool active;

  /// The button's own round corners, so the light follows its edge.
  final double radius;
  final Widget child;

  @override
  State<AskodoxShowMe> createState() => _AskodoxShowMeState();
}

class _AskodoxShowMeState extends State<AskodoxShowMe> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.active) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant AskodoxShowMe old) {
    super.didUpdateWidget(old);
    if (widget.active && !_pulse.isAnimating) _pulse.repeat(reverse: true);
    if (!widget.active && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    return AnimatedBuilder(
      animation: _pulse,
      child: widget.child,
      builder: (context, child) {
        final t = _pulse.value;
        return Stack(clipBehavior: Clip.none, children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              boxShadow: [
                BoxShadow(color: AskodoxLook.accent.withValues(alpha: 0.25 + 0.35 * t), blurRadius: 6 + 10 * t, spreadRadius: 1 + 3 * t),
              ],
            ),
            child: child,
          ),
          Positioned(
            right: 12,
            bottom: -26 - 6 * t,
            child: const IgnorePointer(child: Text('👆', style: TextStyle(fontSize: 28))),
          ),
        ]);
      },
    );
  }
}
