import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// The wait for a try-on picture (owner 2026-12-25: "people get disappointed"): the person's OWN photo stays in front of
/// them, a soft light moves over it, and the true seconds are counted. No made-up stages.
class AskodoxMakingPicture extends StatefulWidget {
  const AskodoxMakingPicture({super.key, required this.photo});
  final Uint8List photo;

  @override
  State<AskodoxMakingPicture> createState() => _AskodoxMakingPictureState();
}

class _AskodoxMakingPictureState extends State<AskodoxMakingPicture> with SingleTickerProviderStateMixin {
  late final AnimationController _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  final _seconds = ValueNotifier<int>(0);
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _seconds.value++);
  }

  @override
  void dispose() {
    _clock?.cancel();
    _light.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Column(key: const Key('askodoxMakingPicture'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 260,
          child: Stack(fit: StackFit.expand, children: [
            Image.memory(widget.photo, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox()),
            AnimatedBuilder(
              animation: _light,
              builder: (_, __) => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(-3 + 4 * _light.value, -1),
                    end: Alignment(-1 + 4 * _light.value, 1),
                    colors: [AskodoxLook.headerInk.withAlpha(0), AskodoxLook.headerInk.withAlpha(110), AskodoxLook.headerInk.withAlpha(0)],
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      ValueListenableBuilder<int>(
        valueListenable: _seconds,
        builder: (_, s, __) => Text(
          s < 40
              ? '${askodoxWords(te, 'మీ ఫోటోలో వేసి చూస్తున్నాను…', 'Putting it on your photo…')} $s'
              : '${askodoxWords(te, 'ఇంకా కొంచెం సేపు. వస్తోంది…', 'A little longer. It is coming…')} $s',
          style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w600),
        ),
      ),
    ]);
  }
}
