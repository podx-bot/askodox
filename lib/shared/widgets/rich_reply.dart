import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/net/outbound_clicks.dart';
import '../../features/home/domain/answer_card.dart';
import 'lesson_story.dart';
import 'video_viewer.dart';

/// Assistant replies with light structure (APK 1312: raw "**" showed in
/// Telugu answers). One dependency-free renderer for every reply in any
/// language: headings, paragraphs, bullet / numbered points, **bold**,
/// simple | tables | and [links](https://...). A reply without any markup
/// stays ONE plain Text (unchanged look, unchanged tests).

final _inlineMarkup = RegExp(r'\*\*|__|\[[^\]]+\]\(https?://[^)\s]+\)|^\s{0,3}#{1,6}\s|^\s*([-*•]|\d{1,2}[.)])\s|^\s*\||^\s*(>>|%%|@@)\s',
    multiLine: true);

/// What a line MEANS, as marked by the assistant -- never guessed from
/// keywords: [ok] good / recommended, [caution] needs attention, [risk]
/// danger / do not. Untagged lines are neutral.
enum AskodoxSeverity { neutral, ok, caution, risk }

final _severityTag = RegExp(
    r'^\s*(?:\[(ok|good|caution|warning|risk|danger)\]|(✅|✔️|✔|⚠️|⚠|❌|🚫|⛔))\s*',
    caseSensitive: false);

/// The severity of [line] and the line without its tag.
(AskodoxSeverity, String) askodoxSeverityOf(String line) {
  final m = _severityTag.firstMatch(line);
  if (m == null) return (AskodoxSeverity.neutral, line);
  final tag = (m.group(1) ?? m.group(2) ?? '').toLowerCase();
  final severity = switch (tag) {
    'ok' || 'good' || '✅' || '✔️' || '✔' => AskodoxSeverity.ok,
    'caution' || 'warning' || '⚠️' || '⚠' => AskodoxSeverity.caution,
    _ => AskodoxSeverity.risk,
  };
  // "[caution] • Don't ..." -> the box already marks the point; no second bullet inside it.
  return (severity, line.substring(m.end).replaceFirst(RegExp(r'^[-*•][ \t]+'), ''));
}

/// The model sometimes runs several tagged points on one line ("... - [ok] ... [caution] ..."). Each tag that is not
/// at the start of a line starts a new bullet, so no "[ok]" / "[caution]" is ever shown as text (phone 2026-11-14).
/// A tag right after the line's own bullet ("- [caution] ...") is already at the start of its point: it stays as it
/// is (owner 2026-11-24: that case printed a stray "-" line between the coloured boxes).
String askodoxSplitInlineTags(String text) => text.replaceAllMapped(
    RegExp(r'(\S)[ \t]+(?:[-*•][ \t]+)?(\[(?:ok|good|caution|warning|risk|danger)\])', caseSensitive: false), (m) {
  final lineStart = text.lastIndexOf('\n', m.start) + 1;
  final before = text.substring(lineStart, m.start + 1);
  if (RegExp(r'^\s*(?:[-*•]|\d{1,2}[.)])$').hasMatch(before)) return m.group(0)!;
  return '${m.group(1)}\n- ${m.group(2)}';
});

bool _hasSeverity(String text) => text.split('\n').any((l) => _severityTag.hasMatch(l.replaceFirst(
    RegExp(r'^\s*([-*•]|\d{1,2}[.)])\s+'), '')));

/// Telugu (and other tall scripts) need more line height to stay readable.
bool askodoxNeedsTallLines(String text) => RegExp(r'[\u0C00-\u0C7F\u0900-\u097F\u0B00-\u0B7F]').hasMatch(text);

/// Colours for a severity that pass contrast in light and dark themes.
({Color fg, Color bg, IconData icon, String label}) askodoxSeverityStyle(AskodoxSeverity severity, Brightness b) {
  final dark = b == Brightness.dark;
  return switch (severity) {
    AskodoxSeverity.ok => (
        fg: dark ? const Color(0xFF7EE2A8) : const Color(0xFF1B6E3C),
        bg: dark ? const Color(0xFF12301F) : const Color(0xFFE8F5EC),
        icon: Icons.check_circle_outline_rounded,
        label: 'Good'),
    AskodoxSeverity.caution => (
        fg: dark ? const Color(0xFFFFC27A) : const Color(0xFF9A4A00),
        bg: dark ? const Color(0xFF3A2A12) : const Color(0xFFFFF4E5),
        icon: Icons.warning_amber_rounded,
        label: 'Caution'),
    AskodoxSeverity.risk => (
        fg: dark ? const Color(0xFFFF9B94) : const Color(0xFFB42318),
        bg: dark ? const Color(0xFF3B1714) : const Color(0xFFFDECEC),
        icon: Icons.error_outline_rounded,
        label: 'Risk'),
    AskodoxSeverity.neutral => (
        fg: dark ? const Color(0xFFE6EAF2) : const Color(0xFF10204A),
        bg: const Color(0x00000000),
        icon: Icons.circle_outlined,
        label: ''),
  };
}

/// True when [text] carries markup worth rendering.
bool askodoxHasMarkup(String text) => _inlineMarkup.hasMatch(text) || _hasSeverity(text);

/// The reply as plain words for speech / history / search (no markers).
/// The reply without its trailing sources list (backend live_lookup.py
/// appends "**Sources:**" / "**ఆధారాలు (Sources):**" with links): links are
/// for the eye, never read aloud.
String askodoxWithoutSources(String text) => text
    .replaceFirst(RegExp(r'\n\s*\*\*(?:Sources|ఆధారాలు)[^\n]*\*\*[\s\S]*$'), '')
    // Internal evidence numbers ([S1][S2]) mean nothing to the reader (owner 2026-11-19).
    .replaceAll(RegExp(r'\s*(?:\[S\d+\])+'), '')
    .trimRight();

String askodoxPlainReply(String text) => askodoxSplitInlineTags(askodoxWithoutCardMark(text))
    // Lesson pictures (">> a -> b", "%% label: 5") are read as plain words.
    .replaceAllMapped(RegExp(r'^\s*>>\s*(.+)$', multiLine: true),
        (m) => m.group(1)!.replaceAll(RegExp(r'\s*(?:->|→)\s*'), ', '))
    .replaceAll(RegExp(r'^\s*%%\s*', multiLine: true), '')
    // A picture story slide ("@@ 🏭 | title | sentence") is read as its sentence.
    .replaceAllMapped(RegExp(r'^\s*@@\s*(.+)$', multiLine: true), (m) => askodoxStorySlideOf(m.group(0)!)?.caption ?? '')
    .replaceAll(RegExp(r'^(\s*(?:[-*•]|\d{1,2}[.)])?\s*)(?:\[(?:ok|good|caution|warning|risk|danger)\]|✅|✔️|✔|⚠️|⚠|❌|🚫|⛔)\s*',
        multiLine: true, caseSensitive: false), r'$1')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\((https?://[^)\s]+)\)'), (m) => m.group(1)!)
    .replaceAll(RegExp(r'\*\*|__'), '')
    .replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '')
    .replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '• ')
    .replaceAll(RegExp(r'^\s*\|?\s*:?-{3,}.*$', multiLine: true), '')
    .replaceAll(RegExp(r'\s*\|\s*'), ' | ')
    .replaceAll(RegExp(r'^ \| | \| $', multiLine: true), '')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

/// One parsed block of a reply.
sealed class AskodoxReplyBlock {
  const AskodoxReplyBlock();
}

class AskodoxHeading extends AskodoxReplyBlock {
  const AskodoxHeading(this.text);
  final String text;
}

class AskodoxParagraph extends AskodoxReplyBlock {
  const AskodoxParagraph(this.text, {this.severity = AskodoxSeverity.neutral});
  final String text;
  final AskodoxSeverity severity;
}

class AskodoxListItem extends AskodoxReplyBlock {
  const AskodoxListItem(this.text, {this.number, this.severity = AskodoxSeverity.neutral});
  final String text;
  final String? number;
  final AskodoxSeverity severity;
}

class AskodoxTable extends AskodoxReplyBlock {
  const AskodoxTable(this.rows);
  final List<List<String>> rows;
}

/// A lesson picture: steps joined by arrows (">> seed -> sprout -> plant"). Drawn by the app, never an AI image.
class AskodoxFlow extends AskodoxReplyBlock {
  const AskodoxFlow(this.steps);
  final List<String> steps;
}

/// A picture story: slides with a picture sign, a title and one sentence ("@@ 🏭 | Factory | ..." lines).
class AskodoxStory extends AskodoxReplyBlock {
  const AskodoxStory(this.slides);
  final List<AskodoxStorySlide> slides;
}

/// A lesson picture: amounts as bars ("%% Rice: 40" lines).
class AskodoxBars extends AskodoxReplyBlock {
  const AskodoxBars(this.rows);
  final List<(String, double)> rows;
}

final _flowLine = RegExp(r'^\s*>>\s*(.+)$');
final _barLine = RegExp(r'^\s*%%\s*(.+?)\s*[:=]\s*(-?\d+(?:\.\d+)?)');

/// Splits a reply into blocks. Separator rows of a table are dropped.
/// Points the model glued into one line ("...done. - **Next**: ...",
/// "... • **X**", "... 2. **Y**") become their own lines, so every point
/// renders as its own point (APK 1318: three points shown as one paragraph).
String askodoxSplitGluedPoints(String text) => text
    .replaceAllMapped(RegExp(r'(?<=\S)[ \t]+([-•*])[ \t]+(?=\*\*)'), (m) => '\n${m.group(1)} ')
    .replaceAllMapped(RegExp(r'(?<=[.!?:।)])[ \t]+(\d{1,2}[.)])[ \t]+(?=\*\*)'), (m) => '\n${m.group(1)} ');

/// Two story slides the model glued onto one line ("... sentence. @@ 💨 | title | ...") become two lines.
String askodoxSplitGluedSlides(String text) =>
    text.replaceAllMapped(RegExp(r'(?<=\S)[ \t]+@@[ \t]+(?=\S)'), (m) => '\n@@ ');

List<AskodoxReplyBlock> askodoxParseReply(String text) {
  text = askodoxSplitGluedSlides(askodoxSplitGluedPoints(text));
  final blocks = <AskodoxReplyBlock>[];
  final paragraph = <String>[];
  final table = <List<String>>[];
  final bars = <(String, double)>[];
  // ONE story per reply (owner 2026-12-04: "side by side ivvamani cheppanu" -- slides with text between them came
  // as several stacked stories). Every slide joins the story placed where the first slide was; swipe sideways.
  final story = <AskodoxStorySlide>[];
  void flush() {
    if (bars.isNotEmpty) {
      blocks.add(AskodoxBars(List.of(bars)));
      bars.clear();
    }
    if (paragraph.isNotEmpty) {
      final (severity, first) = askodoxSeverityOf(paragraph.first);
      blocks.add(AskodoxParagraph([first, ...paragraph.skip(1)].join('\n'), severity: severity));
      paragraph.clear();
    }
    if (table.isNotEmpty) {
      blocks.add(AskodoxTable(List.of(table)));
      table.clear();
    }
  }

  for (final raw in askodoxSplitInlineTags(text).split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    // A bullet with nothing after it ("-" alone on a line) is never drawn.
    if (RegExp(r'^\s*[-*•]\s*$').hasMatch(line)) {
      flush();
      continue;
    }
    final slide = askodoxStorySlideOf(line);
    if (slide != null) {
      if (paragraph.isNotEmpty || table.isNotEmpty || bars.isNotEmpty) flush();
      if (story.isEmpty) blocks.add(AskodoxStory(story));
      if (story.length < 8) story.add(slide);
      continue;
    }
    final flow = _flowLine.firstMatch(line);
    if (flow != null) {
      final steps = flow.group(1)!.split(RegExp(r'\s*(?:->|→)\s*')).map((e) => e.trim()).where((e) => e.isNotEmpty);
      flush();
      blocks.add(AskodoxFlow(steps.take(8).toList()));
      continue;
    }
    final bar = _barLine.firstMatch(line);
    if (bar != null) {
      if (paragraph.isNotEmpty || table.isNotEmpty) flush();
      bars.add((bar.group(1)!, double.parse(bar.group(2)!)));
      continue;
    }
    if (bars.isNotEmpty) flush();
    final trimmed = line.trim();
    if (trimmed.startsWith('|')) {
      if (paragraph.isNotEmpty) {
        blocks.add(AskodoxParagraph(paragraph.join('\n')));
        paragraph.clear();
      }
      if (RegExp(r'^\|?\s*:?-{3,}').hasMatch(trimmed)) continue;
      table.add([for (final cell in trimmed.replaceAll(RegExp(r'^\||\|$'), '').split('|')) cell.trim()]);
      continue;
    }
    if (table.isNotEmpty) flush();
    final heading = RegExp(r'^\s{0,3}#{1,6}\s+(.+)$').firstMatch(line);
    final bullet = RegExp(r'^\s*[-*•]\s+(.+)$').firstMatch(line);
    final numbered = RegExp(r'^\s*(\d{1,2})[.)]\s+(.+)$').firstMatch(line);
    if (heading != null) {
      flush();
      blocks.add(AskodoxHeading(heading.group(1)!.replaceAll(RegExp(r'\*\*|__'), '').trim()));
    } else if (bullet != null) {
      flush();
      final (severity, rest) = askodoxSeverityOf(bullet.group(1)!);
      blocks.add(AskodoxListItem(rest, severity: severity));
    } else if (numbered != null) {
      flush();
      final (severity, rest) = askodoxSeverityOf(numbered.group(2)!);
      blocks.add(AskodoxListItem(rest, number: numbered.group(1), severity: severity));
    } else if (_severityTag.hasMatch(line)) {
      flush(); // a tagged line is its own block
      paragraph.add(line);
      flush();
    } else {
      paragraph.add(line);
    }
  }
  flush();
  return blocks;
}

/// Inline **bold** and [label](url) spans; everything else is plain text.
List<InlineSpan> askodoxInlineSpans(String text, TextStyle base, {Color? linkColor, BuildContext? context}) {
  final spans = <InlineSpan>[];
  final pattern = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|\[([^\]]+)\]\((https?://[^)\s]+)\)');
  var at = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > at) spans.add(TextSpan(text: text.substring(at, match.start)));
    final bold = match.group(1) ?? match.group(2);
    if (bold != null) {
      spans.add(TextSpan(text: bold, style: base.copyWith(fontWeight: FontWeight.w800)));
    } else {
      final url = Uri.tryParse(match.group(4)!);
      spans.add(TextSpan(
        text: match.group(3),
        style: base.copyWith(color: linkColor ?? Colors.blue.shade700, decoration: TextDecoration.underline),
        recognizer: url == null
            ? null
            : (TapGestureRecognizer()
              ..onTap = () {
                // A picture-story video plays inside the app (owner 2026-12-04); other links open outside.
                if (context != null && context.mounted && askodoxIsStoryVideo(url)) {
                  askodoxOpenVideo(context, url, title: match.group(3)!.replaceAll(RegExp(r'^[▶\s]+'), ''));
                  return;
                }
                askodoxOpenOutside(context != null && context.mounted ? context : null, url,
                    source: AskodoxOutSource.chatLink);
              }),
      ));
    }
    at = match.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}

String _withoutEvidenceNumbers(String value) => value.replaceAll(RegExp(r'\s*(?:\[S\d+\])+'), '');

/// Renders an assistant reply. Plain text -> one Text, as before.
class AskodoxRichReply extends StatelessWidget {
  const AskodoxRichReply(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  /// A tagged block: coloured bar + tint + icon + a screen-reader label, so
  /// the meaning never depends on colour alone.
  Widget _marked(BuildContext context, AskodoxSeverity severity, Widget child) {
    if (severity == AskodoxSeverity.neutral) return child;
    final look = askodoxSeverityStyle(severity, Theme.of(context).brightness);
    return Semantics(
      label: look.label,
      container: true,
      child: Container(
        key: ValueKey('askodoxSeverity-${severity.name}'),
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        decoration: BoxDecoration(
          color: look.bg,
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: look.fg, width: 3)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 1, right: 6),
            child: Icon(look.icon, size: 16, color: look.fg),
          ),
          Expanded(child: child),
        ]),
      ),
    );
  }

  Widget _flow(BuildContext context, List<String> steps) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      key: const Key('askodoxLessonFlow'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 6,
      children: [
        for (final (i, step) in steps.indexed) ...[
          if (i > 0) Icon(Icons.arrow_forward_rounded, size: 18, color: scheme.primary),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.primary.withValues(alpha: .5)),
            ),
            child: Text(step, style: style.copyWith(fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
          ),
        ],
      ],
    );
  }

  Widget _bars(BuildContext context, List<(String, double)> rows) {
    final scheme = Theme.of(context).colorScheme;
    final top = rows.map((r) => r.$2.abs()).fold<double>(0, (a, b) => a > b ? a : b);
    String number(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    return Column(
      key: const Key('askodoxLessonBars'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              SizedBox(width: 92, child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: style)),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: 16,
                      width: top <= 0 ? 0 : (box.maxWidth - 44) * (value.abs() / top),
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(6)),
                    ),
                  ),
                ),
              ),
              SizedBox(width: 44, child: Text(number(value), textAlign: TextAlign.right, style: style)),
            ]),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = askodoxWithoutCardMark(_withoutEvidenceNumbers(this.text));
    final tall = askodoxNeedsTallLines(text);
    final style = tall && (this.style.height ?? 1.0) < 1.5 ? this.style.copyWith(height: 1.5) : this.style;
    if (!askodoxHasMarkup(text)) return Text(text, style: style);
    final parsed = askodoxParseReply(text);
    // Owner 2026-12-04: a picture story IS the answer -- the slides come first and the rest of the text waits
    // behind one "full explanation" button, shown only when the person wants it.
    final story = parsed.whereType<AskodoxStory>().firstOrNull;
    bool videoLink(AskodoxReplyBlock b) => b is AskodoxParagraph && b.text.contains('/api/in-app/explain/');
    final rest = story == null
        ? const <AskodoxReplyBlock>[]
        : parsed.where((b) => b is! AskodoxStory && !videoLink(b)).toList();
    final links = parsed.where(videoLink).toList(); // a video the person asked for stays in sight
    Widget inline(String value, [TextStyle? s]) =>
        Text.rich(TextSpan(style: s ?? style, children: askodoxInlineSpans(value, s ?? style, context: context)));
    Widget column(List<AskodoxReplyBlock> blocks, {Key? key}) => Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, block) in blocks.indexed)
          Padding(
            // A clear gap between points and between paragraphs (owner
            // request: point-to-point and paragraph-to-paragraph spacing).
            padding: EdgeInsets.only(top: i == 0 ? 0 : (block is AskodoxListItem ? 10 : 14)),
            child: switch (block) {
              AskodoxHeading(:final text) =>
                inline(text, style.copyWith(fontWeight: FontWeight.w800, fontSize: (style.fontSize ?? 14) + 1)),
              AskodoxParagraph(:final text, :final severity) => _marked(context, severity, inline(text)),
              AskodoxListItem(:final text, :final number, :final severity) => _marked(
                  context,
                  severity,
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: number == null ? 16 : 22,
                        child:
                            Text(number == null ? '•' : '$number.', style: style.copyWith(fontWeight: FontWeight.w700)),
                      ),
                      Expanded(child: inline(text)),
                    ],
                  ),
                ),
              AskodoxFlow(:final steps) => _flow(context, steps),
              AskodoxBars(:final rows) => _bars(context, rows),
              AskodoxStory(:final slides) => AskodoxLessonStory(slides, style: style),
              AskodoxTable(:final rows) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Table(
                    defaultColumnWidth: const IntrinsicColumnWidth(),
                    border: TableBorder.all(color: const Color(0xFFDDE5F0)),
                    children: [
                      for (final (r, row) in rows.indexed)
                        TableRow(children: [
                          for (var c = 0; c < rows.map((x) => x.length).reduce((a, b) => a > b ? a : b); c++)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: inline(c < row.length ? row[c] : '',
                                  r == 0 ? style.copyWith(fontWeight: FontWeight.w800) : null),
                            ),
                        ]),
                    ],
                  ),
                ),
            },
          ),
      ],
    );
    if (story == null) return column(parsed, key: const Key('askodoxRichReply'));
    if (rest.isEmpty) return column([story, ...links], key: const Key('askodoxRichReply'));
    return Column(
      key: const Key('askodoxRichReply'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        column([story, ...links]),
        AskodoxFoldedText(telugu: askodoxStoryVoiceLanguage(text) == 'te', child: column(rest)),
      ],
    );
  }
}

/// The rest of a story answer behind one button (key `askodoxStoryFullText`).
class AskodoxFoldedText extends StatefulWidget {
  const AskodoxFoldedText({super.key, required this.child, this.telugu = false});
  final Widget child;
  final bool telugu;

  @override
  State<AskodoxFoldedText> createState() => _AskodoxFoldedTextState();
}

class _AskodoxFoldedTextState extends State<AskodoxFoldedText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.telugu
        ? (_open ? 'వివరణ మూసేయి' : 'పూర్తి వివరణ')
        : (_open ? 'Hide explanation' : 'Full explanation');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 6),
      OutlinedButton.icon(
        key: const Key('askodoxStoryFullText'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), visualDensity: VisualDensity.compact),
        onPressed: () => setState(() => _open = !_open),
        icon: Icon(_open ? Icons.expand_less_rounded : Icons.description_outlined, size: 18),
        label: Text(label),
      ),
      if (_open) Padding(padding: const EdgeInsets.only(top: 8), child: widget.child),
    ]);
  }
}
