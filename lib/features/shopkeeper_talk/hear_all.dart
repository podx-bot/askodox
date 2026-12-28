import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;

/// Longer answers are said in their main sentences (server `aloud.py`, WHOLE); the words on the screen are always all of them.
const askodoxSaidWhole = 110;

/// What the voice says of an answer: the server's shorter words, else all of it (older server).
String askodoxAloud(Map<String, Object?> data, String reply) {
  final said = '${data['aloud'] ?? ''}'.trim();
  return said.isEmpty || reply.isEmpty ? reply : said;
}

/// Under a long answer: hear every word of it. Nothing for a short one.
class AskodoxHearAll extends ConsumerWidget {
  const AskodoxHearAll({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (text.length <= askodoxSaidWhole) return const SizedBox.shrink();
    final lang = Localizations.localeOf(context).languageCode;
    return TextButton(
      key: const Key('askodoxTalkHearAll'),
      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48), alignment: AlignmentDirectional.centerStart),
      onPressed: () => unawaited(ref.read(askodoxAnswerSpeakerProvider)(text, lang).catchError((Object _) {})),
      child: Text(askodoxWords(lang == 'te', 'మొత్తం వినిపించు', 'Hear it all'), style: TextStyle(color: AskodoxLook.accentText)),
    );
  }
}
