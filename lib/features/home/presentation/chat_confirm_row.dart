import 'package:flutter/material.dart';

/// Owner 2026-12-11 (design ai-decides-actions §4.1): every step that sends, publishes or changes a setting ends on
/// the person's own answer. ONE row for all of them: an order to a shown option, the open shop cart, a sell
/// listing, an order rule. Text buttons only (a Shorebird patch cannot add an icon).
/// The three answers are అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు): సరిచెయ్యి puts the proposal back for
/// a change (the chat box / "what to change?"), కాదు = no, nothing lost.
/// `stop` is kept only so older callers still compile; the row and the bare-word reader never produce it now
/// (a heard "stop" is a కాదు).
enum AskodoxConfirmAnswer { yes, edit, no, stop }

/// The words of the row in the app's language (other languages: English, like today's chips).
({String yes, String edit, String no}) askodoxConfirmWords(String lang) => switch (lang) {
      'te' => (yes: 'అవును', edit: 'సరిచెయ్యి', no: 'కాదు'),
      'hi' => (yes: 'हाँ', edit: 'बदलें', no: 'नहीं'),
      _ => (yes: 'Yes', edit: 'Change', no: 'No'),
    };

/// A bare yes / change / no typed or said while a confirm row is open (the whole message, nothing else). It answers
/// ASKODOX's OWN open question only, so it may act; anything longer goes to the AI.
AskodoxConfirmAnswer? askodoxBareConfirmAnswer(String message) {
  final text = message.trim().toLowerCase().replaceAll(RegExp(r'[.!?।,]+$'), '').trim();
  if (text.isEmpty || text.split(RegExp(r'\s+')).length > 3) return null;
  if (RegExp(r'^(yes|yeah|yep|ok|okay|sure|send|send it|go ahead|avunu|avnu|sare|haa|ha|అవును|అవునండి|ఔను|ఆ|సరే|సరేనండి|అలాగే|ఓకే|హా|పంపు|పంపండి|'
          r'हाँ|हां|हा|ठीक है|ठीक|भेजो|भेज दो)$')
      .hasMatch(text)) {
    return AskodoxConfirmAnswer.yes;
  }
  if (RegExp(r'^(edit|change|sariceyyi|saricheyyi|సరిచెయ్యి|సరిచేయి|సరిచేయండి|మార్చు|మార్చండి|बदलो|बदलें|बदल दो)$')
      .hasMatch(text)) {
    return AskodoxConfirmAnswer.edit;
  }
  if (RegExp(r'^(no|nope|not now|kaadu|vaddu|ledu|కాదు|కాదండి|వద్దు|వద్దండి|లేదు|नहीं|नही|nahi|nahin)$').hasMatch(text)) {
    return AskodoxConfirmAnswer.no;
  }
  // People may still say "stop": heard as కాదు (no, nothing lost).
  if (RegExp(r'^(stop|cancel|aapu|aapandi|ఆపు|ఆపండి|రద్దు|रुको|बंद करो|रद्द|ruko)$').hasMatch(text)) { // heard-word
    return AskodoxConfirmAnswer.no;
  }
  return null;
}

class AskodoxChatConfirmRow extends StatelessWidget {
  const AskodoxChatConfirmRow({
    super.key,
    required this.kind,
    required this.lang,
    required this.onAnswer,
    this.onEdit,
    this.enabled = true,
    this.yesLabel,
    this.editLabel,
    this.noLabel,
    this.noEdit = false,
  });

  /// A question that is not about approving something says its own answers (owner 2026-12-28).
  final String? yesLabel, editLabel, noLabel;
  final bool noEdit;

  /// cart / option / listing / order_rule (part of each button's key).
  final String kind;
  final String lang;
  final void Function(AskodoxConfirmAnswer answer) onAnswer;

  /// సరిచెయ్యి: when the parent can put the proposal back for a change it handles [AskodoxConfirmAnswer.edit]
  /// itself and passes this (usually `() => onAnswer(AskodoxConfirmAnswer.edit)`). Without it the row answers
  /// కాదు to the parent -- nothing is sent and what is on screen (e.g. the open cart) stays for the change --
  /// because an older parent may treat any non-no answer as a yes.
  final VoidCallback? onEdit;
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
            child: Text(yesLabel ?? words.yes),
          ),
          if (!noEdit)
            OutlinedButton(
            key: ValueKey('askodoxChatConfirm-$kind-edit'),
            onPressed: enabled ? (onEdit ?? () => onAnswer(AskodoxConfirmAnswer.no)) : null,
            child: Text(editLabel ?? words.edit),
          ),
          TextButton(
            key: ValueKey('askodoxChatConfirm-$kind-no'),
            onPressed: enabled ? () => onAnswer(AskodoxConfirmAnswer.no) : null,
            child: Text(noLabel ?? words.no),
          ),
        ],
      ),
    );
  }
}
