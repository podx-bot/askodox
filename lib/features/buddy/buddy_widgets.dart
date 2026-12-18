import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'buddy_logic.dart';
import 'buddy_store.dart';

/// The friend's picture in one pose; the emoji shows while the picture is still coming (or with no net).
class AskodoxBuddyFace extends StatefulWidget {
  const AskodoxBuddyFace({super.key, required this.animal, this.pose = 'idle'});
  final String animal;
  final String pose;

  @override
  State<AskodoxBuddyFace> createState() => _AskodoxBuddyFaceState();
}

class _AskodoxBuddyFaceState extends State<AskodoxBuddyFace> {
  Uint8List? _bytes;
  String _name = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AskodoxBuddyFace old) {
    super.didUpdateWidget(old);
    if (old.animal != widget.animal || old.pose != widget.pose) _load();
  }

  void _load() {
    final name = askodoxBuddyPicture(widget.animal, widget.pose);
    _name = name;
    final now = AskodoxBuddyPictures.instance.now(name);
    if (now != null) {
      _bytes = now;
      return;
    }
    AskodoxBuddyPictures.instance.get(name).then((bytes) {
      if (!mounted || _name != name || bytes == null) return;
      setState(() => _bytes = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      child: bytes != null
          ? Image.memory(bytes,
              key: ValueKey(_name),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _emoji())
          : _emoji(),
    );
  }

  Widget _emoji() => FittedBox(
        key: ValueKey('emoji-${widget.animal}'),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Text(askodoxBuddyEmoji[widget.animal] ?? '🐥', style: const TextStyle(fontSize: 64)),
        ),
      );
}

/// What the friend says, written (always shown, voice or not).
class AskodoxBuddyBubble extends StatelessWidget {
  const AskodoxBuddyBubble({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AskodoxLook.line),
        ),
        constraints: const BoxConstraints(maxHeight: 116),
        child: SingleChildScrollView(
          child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AskodoxLook.text, height: 1.3)),
        ),
      );
}
