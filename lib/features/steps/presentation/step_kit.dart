import '../../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';

import '../../../core/ui/ui_switches.dart';
import '../../home/presentation/question_mic.dart';
import '../domain/step_logic.dart';
import '../../page_feedback/page_feedback.dart';
import '../../../core/i18n/app_words.dart';

// The 3-step page kit (owner 2026-11-22, design artifact RGYB6de8vhoNeDwY3DBG9z "3 స్టెప్స్"): every second page has
// only three pieces -- (1) one big question or one big number on top, (2) big tiles or one list in the middle,
// (3) one big button + a mic at the bottom -- and every job is done in three steps (1·2·3 bar on top, a big ✓ at the
// end). Phone-app models: dialer keypad, camera, contacts, incoming call, call log, settings.

Color get askodoxStepInk => AskodoxLook.adapt(const Color(0xFF2B1A0B));
Color get askodoxStepMuted => AskodoxLook.adapt(const Color(0xFF4F3D2B));
Color get askodoxStepLine => AskodoxLook.adapt(const Color(0xFFEBD9BF));
Color get askodoxStepGreen => AskodoxLook.adapt(const Color(0xFF2A8450));
Color get askodoxStepGreenDark => AskodoxLook.adapt(const Color(0xFF2B824F));
Color get askodoxStepGreenSoft => AskodoxLook.adapt(const Color(0xFFE2EFE8));
Color get askodoxStepGreenTint => AskodoxLook.adapt(const Color(0xFFDEEEE6));
Color get askodoxStepDone => AskodoxLook.adapt(const Color(0xFF2B8244));
Color get askodoxStepWarn => AskodoxLook.adapt(const Color(0xFFBC5415));
Color get askodoxStepBad => AskodoxLook.adapt(const Color(0xFFCF2F17));
Color get askodoxStepInfo => AskodoxLook.adapt(const Color(0xFF0F5E63));

/// One choice in the header's "⋮" (the full old page, help ...): everything that is not the one job lives here.
class AskodoxStepMore {
  const AskodoxStepMore(this.key, this.label, this.icon, this.onTap);
  final String key;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
}

/// The page: back (one step back, or out on step 1) · title · ⋮, the 1·2·3 bar, the big question, the middle, the
/// bottom bar. [step] 0 = a page with no steps (a glance page or a finished job).
class AskodoxStepScaffold extends StatelessWidget {
  const AskodoxStepScaffold({
    super.key,
    required this.title,
    this.sub = '',
    this.step = 0,
    this.total = 3,
    this.question,
    this.hint,
    required this.body,
    this.bottom,
    this.onBack,
    this.more = const [],
    Color? color,
    Color? background,
  })  : _color = color,
        _background = background;

  final String title;
  final String sub;
  final int step;
  final int total;
  final String? question;
  final String? hint;
  final Widget body;
  final Widget? bottom;

  /// Called for back on steps 2 and 3 (go one step back). Null -> back leaves the page.
  final VoidCallback? onBack;
  final List<AskodoxStepMore> more;
  final Color? _color;
  final Color? _background;
  Color get color => _color ?? AskodoxLook.accent;
  Color get background => _background ?? AskodoxLook.bg;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return PopScope(
      canPop: onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack?.call();
      },
      child: Scaffold(
        backgroundColor: background,
        body: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 56,
              child: Row(children: [
                IconButton(
                  key: const Key('askodoxStepBack'),
                  tooltip: askodoxWords(te, 'వెనక్కి', 'Back'),
                  icon: Icon(Icons.arrow_back_rounded, color: askodoxStepInk, size: 26),
                  onPressed: () => onBack != null ? onBack!() : Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: askodoxStepInk)),
                    if (sub.isNotEmpty)
                      Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
                  ]),
                ),
                const SizedBox(width: 8),
              ]),
            ),
            if (more.isNotEmpty) AskodoxStepMoreRow(more: more),
            if (step > 0) AskodoxStepBar(step: step, total: total, color: color),
            if (question != null) AskodoxStepQuestion(question!, hint: hint),
            Expanded(child: body),
            if (bottom != null) bottom!,
          ]),
        ),
      ),
    );
  }
}

/// Everything that used to hide behind the header's "⋮" (owner 2026-12-18: no page or action stays inside a menu):
/// buttons under the title, always in view (a second line when there are many).
class AskodoxStepMoreRow extends StatelessWidget {
  const AskodoxStepMoreRow({super.key, required this.more});
  final List<AskodoxStepMore> more;

  @override
  Widget build(BuildContext context) => Padding(
        key: const Key('askodoxStepMore'),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Wrap(spacing: 8, runSpacing: 6, children: [
          for (final m in more)
            ActionChip(
              key: Key(m.key),
              avatar: Icon(m.icon, size: 18, color: askodoxStepInk),
              label: Text(m.label, style: TextStyle(fontWeight: FontWeight.w700, color: askodoxStepInk)),
              backgroundColor: AskodoxLook.raised,
              side: BorderSide(color: askodoxStepLine),
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onPressed: m.onTap,
            ),
        ]),
      );
}

/// The 1·2·3 bar: where am I in this job.
class AskodoxStepBar extends StatelessWidget {
  const AskodoxStepBar({super.key, required this.step, this.total = 3, Color? color}) : _color = color;
  final int step;
  final int total;
  final Color? _color;
  Color get color => _color ?? AskodoxLook.accent;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Semantics(
        label: te ? 'స్టెప్ $step / $total' : 'Step $step of $total',
        child: Row(key: const Key('askodoxStepBar'), children: [
          for (var i = 1; i <= total; i++) ...[
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                height: 5,
                decoration: BoxDecoration(
                    color: i <= step ? color : AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(3)),
              ),
            ),
            if (i < total) const SizedBox(width: 6),
          ],
          const SizedBox(width: 8),
          Text('$step/$total', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: askodoxStepMuted)),
        ]),
      ),
    );
  }
}

/// The one big question of a step ("How was it paid?").
class AskodoxStepQuestion extends StatelessWidget {
  const AskodoxStepQuestion(this.text, {super.key, this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text,
              key: const Key('askodoxStepQuestion'),
              style: TextStyle(fontSize: 26, height: 1.3, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          if (hint != null && hint!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(hint!, style: TextStyle(fontSize: 13, height: 1.4, color: askodoxStepMuted)),
            ),
        ]),
      );
}

/// The bottom bar: the mic (when the step listens) + ONE big button.
class AskodoxStepBottom extends StatelessWidget {
  const AskodoxStepBottom({
    super.key,
    this.label,
    this.icon,
    this.onPressed,
    this.buttonKey,
    this.outline = false,
    this.onSpoken,
    Color? color,
    this.busy = false,
  }) : _color = color;

  final String? label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final bool outline;

  /// The mic's words; null = no mic on this step.
  final ValueChanged<String>? onSpoken;
  final Color? _color;
  Color get color => _color ?? AskodoxLook.accent;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final text = Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: Text(label ?? '',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      ),
      if (icon != null) ...[const SizedBox(width: 8), Icon(icon, size: 22)],
    ]);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    final onColor = color == AskodoxLook.accent ? AskodoxLook.onAccent : null;
    final child = busy ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: onColor ?? AskodoxLook.sheet)) : text;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.adapt(const Color(0xFFFFF6E8))))),
      child: Row(children: [
        if (onSpoken != null && askodoxPageMicsOn) ...[
          Container(
            key: const Key('askodoxStepMic'),
            width: 58,
            height: 58,
            decoration: BoxDecoration(color: askodoxStepGreenTint, borderRadius: BorderRadius.circular(29)),
            alignment: Alignment.center,
            child: IconTheme.merge(
              data: IconThemeData(size: 28, color: askodoxStepGreenDark),
              child: AskodoxQuestionMic(lang: te ? 'te' : 'en', followCentre: false, onText: onSpoken!),
            ),
          ),
          if (label != null) const SizedBox(width: 10),
        ],
        if (label != null)
          Expanded(
            child: SizedBox(
              height: 56,
              child: outline
                  ? OutlinedButton(
                      key: buttonKey,
                      style: OutlinedButton.styleFrom(
                          foregroundColor: onColor == null ? color : AskodoxLook.accentText,
                          side: BorderSide(color: onColor == null ? color : AskodoxLook.accentText, width: 2),
                          shape: shape),
                      onPressed: busy ? null : onPressed,
                      child: busy ? CircularProgressIndicator(strokeWidth: 2.4, color: color) : text,
                    )
                  : FilledButton(
                      key: buttonKey,
                      style: FilledButton.styleFrom(
                          backgroundColor: color,
                          foregroundColor: onColor,
                          disabledBackgroundColor: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
                          shape: shape),
                      onPressed: busy ? null : onPressed,
                      child: child,
                    ),
            ),
          ),
        if (label == null && onSpoken != null)
          Expanded(
            child: Text(askodoxWords(te, 'నొక్కి చెప్పండి', 'Tap and speak'),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
          ),
      ]),
    );
  }
}

/// One big number with its label above ("23 people owe" / "₹18,450").
class AskodoxStepBigNumber extends StatelessWidget {
  const AskodoxStepBigNumber(this.value, {super.key, this.label, Color? color, this.size = 44}) : _color = color;
  final String value;
  final String? label;
  final Color? _color;
  Color get color => _color ?? askodoxStepInk;
  final double size;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        if (label != null && label!.isNotEmpty)
          Text(label!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value,
              key: const Key('askodoxStepBigNumber'),
              style: TextStyle(fontSize: size, height: 1.2, fontWeight: FontWeight.w900, color: color, letterSpacing: -0.5)),
        ),
      ]);
}

/// The dialer-style number pad (1-9, 00, 0, ⌫). [onKey] gets "0"-"9", "00" or "del".
class AskodoxStepKeypad extends StatelessWidget {
  const AskodoxStepKeypad({super.key, required this.onKey, this.keyHeight = 56});
  final ValueChanged<String> onKey;
  final double keyHeight;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['00', '0', 'del'],
    ];
    Widget cell(String k) => Expanded(
          child: SizedBox(
            height: keyHeight,
            child: Material(
              color: AskodoxLook.adapt(const Color(0xFFFFF6E8)),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                key: Key('askodoxStepKey-$k'),
                borderRadius: BorderRadius.circular(18),
                onTap: () => onKey(k),
                child: Center(
                  child: k == 'del'
                      ? Semantics(
                          label: askodoxWords(te, 'తీసేయి', 'Delete'),
                          child: Icon(Icons.backspace_outlined, size: 26, color: askodoxStepInk))
                      : Text(k, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: askodoxStepInk)),
                ),
              ),
            ),
          ),
        );
    return Column(key: const Key('askodoxStepKeypad'), mainAxisSize: MainAxisSize.min, children: [
      for (var r = 0; r < rows.length; r++) ...[
        Row(children: [
          for (var i = 0; i < rows[r].length; i++) ...[
            cell(rows[r][i]),
            if (i < rows[r].length - 1) const SizedBox(width: 8),
          ],
        ]),
        if (r < rows.length - 1) const SizedBox(height: 8),
      ],
    ]);
  }
}

/// A keypad amount box: the big typed rupees + quick amounts + the pad. [value] is whole rupees as typed.
class AskodoxStepAmountPad extends StatelessWidget {
  const AskodoxStepAmountPad({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.quick = const [],
    Color? color,
  }) : _color = color;

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;

  /// (chip text, rupees as typed) -- the first one is drawn as the suggestion.
  final List<(String, String)> quick;
  final Color? _color;
  Color get color => _color ?? askodoxStepInk;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        AskodoxStepBigNumber(askodoxStepRupees(askodoxKeypadPaise(value)), label: label, color: color, size: 50),
        if (quick.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < quick.length; i++)
              ChoiceChip(
                key: Key('askodoxStepQuick-${quick[i].$2}'),
                label: Text(quick[i].$1, style: const TextStyle(fontWeight: FontWeight.w800)),
                selected: value == quick[i].$2,
                onSelected: (_) => onChanged(quick[i].$2),
              ),
          ]),
        ],
        const SizedBox(height: 10),
        AskodoxStepKeypad(onKey: (k) => onChanged(askodoxKeypadPress(value, k))),
      ]);
}

/// A big choice card ("Cash / Online / Due"): icon square, a big word, one line under it.
class AskodoxStepChoice extends StatelessWidget {
  const AskodoxStepChoice({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.sub,
    required this.onTap,
    this.selected = false,
    this.badge,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String sub;
  final VoidCallback? onTap;
  final bool selected;

  /// A small tag on the card ("you said this").
  final String? badge;

  @override
  Widget build(BuildContext context) => Material(
        color: AskodoxLook.sheet,
        borderRadius: BorderRadius.circular(22),
        elevation: selected ? 2 : 0.5,
        shadowColor: const Color(0x22000000),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 88),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: selected ? color : askodoxStepLine, width: selected ? 2.5 : 1.5),
            ),
            child: Row(children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(18)),
                child: Icon(icon, color: AskodoxLook.sheet, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(title,
                          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: askodoxStepGreenSoft, borderRadius: BorderRadius.circular(10)),
                        child: Text(badge!,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: askodoxStepGreenDark)),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: askodoxStepMuted),
            ]),
          ),
        ),
      );
}

/// The big ✓ of a finished job. Showing it tells the page-feedback card the page's job is done (owner 2026-12-09):
/// every 3-step page asks "ఈ పేజీ మీకు అర్థమైందా?" without page code.
class AskodoxStepDoneMark extends StatefulWidget {
  const AskodoxStepDoneMark({super.key, this.size = 120, Color? color}) : _color = color;
  final double size;
  final Color? _color;
  Color get color => _color ?? askodoxStepDone;

  @override
  State<AskodoxStepDoneMark> createState() => _AskodoxStepDoneMarkState();
}

class _AskodoxStepDoneMarkState extends State<AskodoxStepDoneMark> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AskodoxPageFeedback.instance.jobDone();
    });
  }

  double get size => widget.size;
  Color get color => widget.color;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('askodoxStepDone'),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: 0.14), spreadRadius: 14),
            BoxShadow(color: color.withValues(alpha: 0.07), spreadRadius: 28),
          ],
        ),
        child: Icon(Icons.check_rounded, color: AskodoxLook.sheet, size: size * 0.55),
      );
}

/// A round action under a finished job (WhatsApp / Print / QR).
class AskodoxStepRoundAction extends StatelessWidget {
  const AskodoxStepRoundAction({super.key, required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Icon(icon, color: AskodoxLook.sheet, size: 28),
            ),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
          ]),
        ),
      );
}

/// A small coloured note ("At the shop ✓ (40 m)").
class AskodoxStepPill extends StatelessWidget {
  const AskodoxStepPill(this.text, {super.key, this.kind = 'good'});
  final String text;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (kind) {
      'warn' => (askodoxStepWarn, AskodoxLook.adapt(const Color(0xFFF8ECDA))),
      'bad' => (askodoxStepBad, AskodoxLook.adapt(const Color(0xFFEEE2E0))),
      'info' => (askodoxStepInfo, AskodoxLook.adapt(const Color(0xFFEBD9BF))),
      'grey' => (AskodoxLook.adapt(const Color(0xFF473626)), AskodoxLook.adapt(const Color(0xFFFFF6E8))),
      _ => (AskodoxLook.adapt(const Color(0xFF2B8248)), AskodoxLook.adapt(const Color(0xFFDEF4E9))),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

/// Three coloured blocks side by side (cash / online / due).
class AskodoxStepBlocks extends StatelessWidget {
  const AskodoxStepBlocks(this.blocks, {super.key});

  /// (label, value, colour)
  final List<(String, String, Color)> blocks;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < blocks.length; i++) ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(color: blocks[i].$3.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Text(blocks[i].$1, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: blocks[i].$3)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(blocks[i].$2, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: blocks[i].$3)),
                ),
              ]),
            ),
          ),
          if (i < blocks.length - 1) const SizedBox(width: 8),
        ],
      ]);
}

/// A contacts-style row: letter circle, name + one line, the amount on the right.
class AskodoxStepPersonRow extends StatelessWidget {
  const AskodoxStepPersonRow({
    super.key,
    required this.name,
    required this.sub,
    required this.amount,
    required this.onTap,
    Color? amountColor,
    this.photoUrl = '',
    this.action,
  }) : _amountColor = amountColor;

  final String name;
  final String sub;
  final String amount;
  final VoidCallback onTap;
  final Color? _amountColor;
  Color get amountColor => _amountColor ?? askodoxStepWarn;

  /// The item's own photo in place of the letter circle (owner 2026-11-26: photos first); the letter stays if it fails.
  final String photoUrl;

  /// A small button before the amount (e.g. "Try it").
  final Widget? action;

  static List<(Color, Color)> get _palette => [
    (AskodoxLook.adapt(const Color(0xFFEBD9BF)), AskodoxLook.adapt(const Color(0xFF0F5E63))),
    (AskodoxLook.adapt(const Color(0xFFDEF4E9)), AskodoxLook.adapt(const Color(0xFF2B8248))),
    (AskodoxLook.adapt(const Color(0xFFEEE2E0)), AskodoxLook.adapt(const Color(0xFFCF2F17))),
    (AskodoxLook.adapt(const Color(0xFFF8ECDA)), AskodoxLook.adapt(const Color(0xFFBC5415))),
    (AskodoxLook.adapt(const Color(0xFFEBD9BF)), AskodoxLook.adapt(const Color(0xFF0F5E63))),
  ];

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    final (bg, fg) = _palette[name.hashCode.abs() % _palette.length];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AskodoxLook.sheet,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            child: Row(children: [
          if (photoUrl.isEmpty)
            CircleAvatar(
              radius: 25,
              backgroundColor: bg,
              child: Text(letter, style: TextStyle(color: fg, fontSize: 19, fontWeight: FontWeight.w800)),
            )
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(photoUrl,
                  key: const Key('askodoxStepRowPhoto'),
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => CircleAvatar(
                        radius: 25,
                        backgroundColor: bg,
                        child: Text(letter, style: TextStyle(color: fg, fontSize: 19, fontWeight: FontWeight.w800)),
                      )),
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: askodoxStepInk)),
              if (sub.isNotEmpty)
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
            ]),
          ),
          const SizedBox(width: 8),
          if (action != null) ...[action!, const SizedBox(width: 4)],
          Text(amount, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: amountColor)),
        ]),
          ),
        ),
      ),
    );
  }
}

/// A rounded search box ("say / type a name").
class AskodoxStepSearch extends StatelessWidget {
  const AskodoxStepSearch({super.key, required this.controller, required this.hint, required this.onChanged, this.fieldKey});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) => TextField(
        key: fieldKey,
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: AskodoxLook.adapt(const Color(0xFFFFF6E8)),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
        ),
      );
}

/// A two-way switch drawn as one pill ("Cash | Online").
class AskodoxStepToggle extends StatelessWidget {
  const AskodoxStepToggle({super.key, required this.options, required this.value, required this.onChanged});

  /// (value, label)
  final List<(String, String)> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFFFF6E8)), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          for (final (v, label) in options)
            Expanded(
              child: GestureDetector(
                key: Key('askodoxStepToggle-$v'),
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == value ? AskodoxLook.sheet : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: v == value ? const [BoxShadow(color: Color(0x26000000), blurRadius: 3, offset: Offset(0, 1))] : null,
                  ),
                  child: Text(label,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: v == value ? askodoxStepInk : askodoxStepMuted)),
                ),
              ),
            ),
        ]),
      );
}

/// Reads a whole-rupee amount on a sheet with the big pad; null when closed without "OK".
Future<int?> askodoxAskAmount(BuildContext context, {required String title, int initialPaise = 0, String? okLabel}) {
  final te = Localizations.localeOf(context).languageCode == 'te';
  var typed = initialPaise > 0 ? '${initialPaise ~/ 100}' : '';
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setInner) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 8),
            AskodoxStepAmountPad(value: typed, onChanged: (v) => setInner(() => typed = v)),
            const SizedBox(height: 12),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxStepAmountOk'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () => Navigator.of(sheet).pop(askodoxKeypadPaise(typed)),
                child: Text(okLabel ?? (askodoxWords(te, 'సరే', 'OK')), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

/// An empty list never shows only a line (design rule 2026-12-22, owner's design videos): what is empty, WHY, and
/// one next step. `titleKey` stays on the first line so older tests find it. The next step is an outlined button,
/// because the page's own gold button (if any) stays the one main button.
class AskodoxStepEmpty extends StatelessWidget {
  const AskodoxStepEmpty({
    super.key,
    required this.title,
    required this.why,
    this.titleKey,
    this.icon = Icons.auto_awesome_rounded,
    this.actionLabel,
    this.actionKey,
    this.onAction,
  });
  final String title;
  final String why;
  final Key? titleKey;
  final IconData icon;
  final String? actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: AskodoxLook.raised, shape: BoxShape.circle),
          child: Icon(icon, size: 30, color: AskodoxLook.accentInk),
        ),
        const SizedBox(height: 12),
        Text(title, key: titleKey, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: askodoxStepInk)),
        const SizedBox(height: 6),
        Text(why, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.4, color: askodoxStepMuted)),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: actionKey,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: onAction,
              child: Text(actionLabel!, textAlign: TextAlign.center),
            ),
          ),
        ],
      ]),
    );
  }
}
