import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../home/presentation/chat_confirm_row.dart';
import '../application/location_controller.dart';

/// The question in the app's language: [here] = where the phone is (empty = not named), [picked] = the place in use.
String askodoxAwayPlaceWords(String lang, {required String here, required String picked}) => switch (lang) {
      'te' => here.isEmpty
          ? 'మీరు ఇప్పుడు వేరే చోట ఉన్నారు. యాప్‌లో ఇంకా $picked ఉంది. ఇప్పుడున్న చోటికి మార్చాలా?'
          : 'మీరు ఇప్పుడు $here లో ఉన్నారు. యాప్‌లో ఇంకా $picked ఉంది. $here కి మార్చాలా?',
      'hi' => here.isEmpty
          ? 'आप अभी दूसरी जगह पर हैं। ऐप में अभी भी $picked है। अभी की जगह कर दें?'
          : 'आप अभी $here में हैं। ऐप में अभी भी $picked है। $here कर दें?',
      _ => here.isEmpty
          ? 'You are somewhere else now. The app still uses $picked. Change to where you are?'
          : 'You are in $here now. The app still uses $picked. Change to $here?',
    };

/// Above the chat only while the place picked by hand is far from the phone (owner 2026-12-16: shops of an old town
/// kept coming). Yes = use and follow the phone, No = keep the picked place, Stop = never ask again.
class AskodoxAwayPlaceCard extends ConsumerWidget {
  const AskodoxAwayPlaceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final away = ref.watch(locationControllerProvider.select((s) => s.away));
    if (away == null) return const SizedBox.shrink();
    final picked = ref.watch(locationControllerProvider.select((s) => s.headerLocation)) ?? '';
    final lang = Localizations.localeOf(context).languageCode;
    final control = ref.read(locationControllerProvider.notifier);
    return Container(
      key: const Key('askodoxAwayPlace'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(askodoxAwayPlaceWords(lang, here: away.address.split(',').first.trim(), picked: picked),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        AskodoxChatConfirmRow(
          kind: 'place',
          lang: lang,
          onAnswer: (answer) => unawaited(switch (answer) {
            AskodoxConfirmAnswer.yes => control.acceptAway(),
            AskodoxConfirmAnswer.no => control.declineAway(),
            AskodoxConfirmAnswer.stop => control.declineAway(stop: true),
          }),
        ),
      ]),
    );
  }
}
