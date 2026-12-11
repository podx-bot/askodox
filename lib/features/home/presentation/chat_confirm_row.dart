import 'package:flutter/material.dart';

/// Owner 2026-12-11 (design ai-decides-actions §4.1): every step that sends, publishes or changes a setting ends on
/// the person's own yes / no / stop. ONE row for all of them: an order to a shown option, the open shop cart, a sell
/// listing, an order rule. Text buttons only (a Shorebird patch cannot add an icon).
enum AskodoxConfirmAnswer { yes, no, stop }

/// The words of the row in the app's language (other languages: English, like today's chips).
({String yes, String no, String stop}) askodoxConfirmWords(String lang) => switch (lang) {
      'te' => (yes: 'అవును', no: 'కాదు', stop: 'ఆపు'),
      'hi' => (yes: 'हाँ', no: 'नहीं', stop: 'रुको'),
      _ => (yes: 'Yes', no: 'No', stop: 'Stop'),
    };

/// A bare yes / no / stop typed or said while a confirm row is open (the whole message, nothing else). It answers
/// ASKODOX's OWN open question only, so it may act; anything longer goes to the AI.
AskodoxConfirmAnswer? askodoxBareConfirmAnswer(String message) {
  final text = message.trim().toLowerCase().replaceAll(RegExp(r'[.!?।,]+$'), '').trim();
  if (text.isEmpty || text.split(RegExp(r'\s+')).length > 3) return null;
  if (RegExp(r'^(yes|yeah|yep|ok|okay|sure|send|send it|go ahead|avunu|avnu|sare|haa|ha|అవును|సరే|ఓకే|హా|పంపు|పంపండి|'
          r'हाँ|हां|हा|ठीक है|ठीक|भेजो|भेज दो)$')
      .hasMatch(text)) {
    return AskodoxConfirmAnswer.yes;
  }
  if (RegExp(r'^(no|nope|not now|kaadu|vaddu|కాదు|వద్దు|नहीं|नही|nahi|nahin)$').hasMatch(text)) {
    return AskodoxConfirmAnswer.no;
  }
  if (RegExp(r'^(stop|cancel|aapu|aapandi|ఆపు|ఆపండి|రద్దు|रुको|बंद करो|रद्द|ruko)$').hasMatch(text)) {
    return AskodoxConfirmAnswer.stop;
  }
  return null;
}

class AskodoxChatConfirmRow extends StatelessWidget {
  const AskodoxChatConfirmRow({
    super.key,
    required this.kind,
    required this.lang,
    required this.onAnswer,
    this.enabled = true,
  });

  /// cart / option / listing / order_rule (part of each button's key).
  final String kind;
  final String lang;
  final void Function(AskodoxConfirmAnswer answer) onAnswer;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final words = askodoxConfirmWords(lang);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          FilledButton(
            key: ValueKey('askodoxChatConfirm-$kind-yes'),
            onPressed: enabled ? () => onAnswer(AskodoxConfirmAnswer.yes) : null,
            child: Text(words.yes),
          ),
          OutlinedButton(
            key: ValueKey('askodoxChatConfirm-$kind-no'),
            onPressed: enabled ? () => onAnswer(AskodoxConfirmAnswer.no) : null,
            child: Text(words.no),
          ),
          TextButton(
            key: ValueKey('askodoxChatConfirm-$kind-stop'),
            onPressed: enabled ? () => onAnswer(AskodoxConfirmAnswer.stop) : null,
            child: Text(words.stop),
          ),
        ],
      ),
    );
  }
}
