import 'package:flutter/widgets.dart';

/// What a form field is for, so the guide can explain it when the person gets
/// stuck there (no "?" icon on the field itself). Wrap any field with it.
class AskodoxFieldGuideInfo extends StatelessWidget {
  const AskodoxFieldGuideInfo({
    super.key,
    required this.titleEn,
    required this.titleTe,
    required this.en,
    required this.te,
    this.exampleEn,
    this.exampleTe,
    required this.child,
  });

  final String titleEn;
  final String titleTe;
  final String en;
  final String te;
  final String? exampleEn;
  final String? exampleTe;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// One reason for the guide to offer help on its own.
class AskodoxGuideNudge {
  const AskodoxGuideNudge(
      {required this.kind, this.messageEn = '', this.messageTe = '', this.field, this.fieldHint = ''});

  /// idle_field (stuck on an empty box) | error (something was refused)
  final String kind;
  final String messageEn;
  final String messageTe;

  /// The field the person is on (for idle_field), when it carries guide info.
  final AskodoxFieldGuideInfo? field;

  /// What the box already shows inside it (its grey hint), so the guide never
  /// repeats an example that is already on the screen.
  final String fieldHint;
}

/// True when [example] is already visible in the box's own hint ("e.g. 1006").
bool askodoxExampleAlreadyShown(String? example, String hint) {
  String norm(String v) => v
      .toLowerCase()
      .replaceAll(RegExp(r'^\s*(e\.g\.|eg:|example:|ఉదా:|ఉదాహరణ:)\s*'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final e = norm(example ?? '');
  final h = norm(hint);
  return e.isNotEmpty && h.isNotEmpty && (h.contains(e) || e.contains(h));
}

/// Anything in the app can report a problem; the guide on the left offers help.
class AskodoxGuideNudges extends ChangeNotifier {
  AskodoxGuideNudges._();
  static final AskodoxGuideNudges instance = AskodoxGuideNudges._();

  AskodoxGuideNudge? _current;
  AskodoxGuideNudge? get current => _current;

  /// The last refused actions (newest last, at most 5), kept in memory only.
  final List<String> recentErrors = [];

  /// Something the person did was refused (validation / server). Shown as
  /// "That did not go through — want help?" with the reason in plain words.
  void reportError(String messageEn, [String? messageTe]) {
    // The last few refusals go with the "Claude కి చూపించు" test button (owner 2026-12-09).
    recentErrors.add(messageEn.length > 200 ? messageEn.substring(0, 200) : messageEn);
    if (recentErrors.length > 5) recentErrors.removeAt(0);
    _current = AskodoxGuideNudge(kind: 'error', messageEn: messageEn, messageTe: messageTe ?? messageEn);
    notifyListeners();
  }

  void offer(AskodoxGuideNudge nudge) {
    _current = nudge;
    notifyListeners();
  }

  void clear() {
    if (_current == null) return;
    _current = null;
    notifyListeners();
  }
}

/// How long an empty, focused box waits before the guide offers help.
const askodoxGuideIdleDelay = Duration(seconds: 5);
