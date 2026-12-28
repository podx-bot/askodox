import '../../../core/i18n/app_words.dart';
/// Owner 2026-12-05: "Wrong answer" fixes the answer AT ONCE. The report goes to staff / the night agent as before,
/// and this message goes into the chat so the brain answers the same question again, correctly (its
/// COMPLAINT_FIX_RULES own the mistake in one line and never repeat the wrong part).
String askodoxComplaintAsk(String question, String what, String note, {required bool te}) {
  var q = question.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (q.length > 200) q = '${q.substring(0, 200)}…';
  final n = note.trim();
  final asked = q.isEmpty ? '' : (te ? ' నేను అడిగింది: "$q".' : askodoxFill(' I asked: "{0}".', [q]));
  final told = n.isEmpty ? '' : (te ? ' సరైనది: $n.' : askodoxFill(' The right one: {0}.', [n]));
  return te
      ? 'మీ జవాబు సరిగ్గా లేదు ($what).$asked$told సరైన జవాబు చెప్పండి.'
      : askodoxFill('Your answer was not right ({0}).{1}{2} Please answer it correctly.', [what, asked, told]);
}
