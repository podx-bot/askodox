import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'fast_bill_desk.dart' show askodoxFastHold;

/// "Done -- 5 seconds to take it back" for any job done by voice (owner 2026-12-16, `.claude/rules/voice-speed-everywhere.md`).
/// [onDone] runs once: when the time is over or when the page is left. Change / Cancel = it never runs.
class AskodoxHeldCard extends StatefulWidget {
  const AskodoxHeldCard({super.key, required this.title, required this.lines, required this.te, required this.onDone, required this.onCancel, this.onChange});
  final String title;
  final List<String> lines;
  final bool te;
  final VoidCallback onDone;
  final VoidCallback onCancel;
  final VoidCallback? onChange;

  @override
  State<AskodoxHeldCard> createState() => _AskodoxHeldCardState();
}

class _AskodoxHeldCardState extends State<AskodoxHeldCard> {
  Timer? _timer;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(askodoxFastHold, _done);
  }

  void _done() {
    if (_over) return;
    _over = true;
    widget.onDone();
  }

  void _stop(VoidCallback then) {
    if (_over) return;
    _over = true;
    _timer?.cancel();
    then();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _done(); // left the page: it was already said to be done
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final white = TextStyle(color: AskodoxLook.sheet);
    final style = TextButton.styleFrom(foregroundColor: AskodoxLook.sheet, minimumSize: const Size(64, 48));
    return Container(
      key: const Key('askodoxHeldCard'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 6),
      decoration: BoxDecoration(color: AskodoxLook.good, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(widget.title, style: white.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
        for (final l in widget.lines.take(5)) Text(l, style: white.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
        if (widget.lines.length > 5) Text('+ ${widget.lines.length - 5}', style: white),
        const SizedBox(height: 6),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 1, end: 0),
          duration: askodoxFastHold,
          builder: (_, left, __) => LinearProgressIndicator(value: left, minHeight: 5, color: AskodoxLook.sheet, backgroundColor: AskodoxLook.sheet54),
        ),
        Row(children: [
          if (widget.onChange != null)
            TextButton(
                key: const Key('askodoxHeldChange'),
                style: style,
                onPressed: () => _stop(widget.onChange!),
                child: Text(widget.te ? 'మార్చు' : 'Change', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          TextButton(
              key: const Key('askodoxHeldCancel'),
              style: style,
              onPressed: () => _stop(widget.onCancel),
              child: Text(widget.te ? 'రద్దు' : 'Cancel', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        ]),
      ]),
    );
  }
}
