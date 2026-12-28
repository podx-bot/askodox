import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../application/location_controller.dart';

/// The line and its two buttons in the app's language. [here] = the new place (empty = not named yet).
({String line, String ok, String back}) askodoxPlaceMovedWords(String lang, {required String here, required String old}) =>
    switch (lang) {
      'te' => (
          line: here.isEmpty ? 'మీరు ఇప్పుడున్న చోటికి లొకేషన్ మార్చాను.' : 'మీ లొకేషన్ $here కి మార్చాను.',
          ok: 'సరే',
          back: '$old నే ఉంచు',
        ),
      'hi' => (
          line: here.isEmpty ? 'लोकेशन वहाँ कर दी, जहाँ आप अभी हैं।' : 'आपकी लोकेशन $here कर दी।',
          ok: 'ठीक है',
          back: '$old ही रखें',
        ),
      _ => (
          line: here.isEmpty ? 'Location changed to where you are now.' : 'Your location is now $here.',
          ok: 'OK',
          back: 'Keep $old',
        ),
    };

/// Above the chat, only right after the app left a hand-picked place by itself (owner 2026-12-16: "it must change
/// automatically"). Nothing to do; one tap goes back to the old place.
class AskodoxPlaceMovedCard extends ConsumerWidget {
  const AskodoxPlaceMovedCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final old = ref.watch(locationControllerProvider.select((s) => s.movedFrom));
    if (old == null) return const SizedBox.shrink();
    final now = ref.watch(locationControllerProvider.select((s) => s.defaultLocation));
    final control = ref.read(locationControllerProvider.notifier);
    final words = askodoxPlaceMovedWords(Localizations.localeOf(context).languageCode,
        here: (now?.address ?? '').split(',').first.trim(),
        old: (old.address.trim().isEmpty ? old.name : old.address).split(',').first.trim());
    return Container(
      key: const Key('askodoxPlaceMoved'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(words.line, style: const TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, children: [
          FilledButton(
              key: const Key('askodoxPlaceMovedOk'), onPressed: control.dismissMoved, child: Text(words.ok)),
          TextButton(
              key: const Key('askodoxPlaceMovedBack'),
              onPressed: () => unawaited(control.keepOldPlace()),
              child: Text(words.back)),
        ]),
      ]),
    );
  }
}
