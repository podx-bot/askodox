import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/askodox_logo.dart';
import '../auth/presentation/opening_look.dart';

/// How the payment voice setup is DRAWN (owner 2027-01-02, docs/designs/opening-pages, part 2). What a step does is known by
/// pay_voice_first_screen.dart; the words are in pay_voice_first_logic.dart.

/// The taps of a step: a number in a circle, then the words the phone shows.
class AskodoxPayVoiceTap extends StatelessWidget {
  const AskodoxPayVoiceTap(this.number, this.text, {super.key});
  final int number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AskodoxLook.dock, shape: BoxShape.circle),
            child: Text('$number',
                textScaler: TextScaler.noScaling,
                style: askodoxOpeningText(AskodoxLook.dockInk, 17).copyWith(height: 1.2, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(text, style: askodoxOpeningText(AskodoxLook.text).copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
        ]),
      );
}

/// What the phone's own page will look like: the line to touch is lit and a hand points at it, for everybody who does not read
/// English. The words are the phone's own, so they stay in English. Null = this step opens no page of the phone.
Widget? askodoxPayVoicePhonePicture(String step, {bool direct = false}) => switch (step) {
      'access' => _PhonePicture(head: direct ? 'ASKODOX' : 'Notification access', line: direct ? 'Allow notification access' : 'ASKODOX', logo: !direct),
      'autostart' => const _PhonePicture(head: 'Autostart', line: 'ASKODOX'),
      'battery' => const _PhonePicture(head: 'Battery', line: 'ASKODOX', allow: true),
      'grey' => const _PhonePicture(head: 'App info', line: 'Allow restricted settings', menu: true),
      _ => null,
    };

class _PhonePicture extends StatelessWidget {
  const _PhonePicture({required this.head, required this.line, this.allow = false, this.menu = false, this.logo = true});
  final String head;
  final String line;

  /// ASKODOX's sign stands before its name in the phone's lists, not before the name of a switch.
  final bool logo;

  /// A small box with "Allow" instead of a switch.
  final bool allow;

  /// The ⋮ menu of the page, open.
  final bool menu;

  Widget _hand() => Icon(Icons.touch_app_rounded, size: 34, color: AskodoxLook.accentText);

  Widget _switch() => Container(
        width: 54,
        height: 32,
        padding: const EdgeInsets.all(3),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(16)),
        child: Container(width: 26, height: 26, decoration: const BoxDecoration(color: AskodoxLook.paperWhite, shape: BoxShape.circle)),
      );

  Widget _word(String text, {bool strong = false, Color? color, int lines = 1}) => Text(text,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: askodoxOpeningText(color ?? AskodoxLook.text, strong ? 16 : 14).copyWith(fontWeight: strong ? FontWeight.w700 : FontWeight.w500));

  @override
  Widget build(BuildContext context) {
    final lit = BoxDecoration(
        color: AskodoxLook.saidTint, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.accentText, width: 2));
    final sign = ClipRRect(borderRadius: BorderRadius.circular(10), child: const SizedBox(width: 38, height: 38, child: AskodoxLogo(size: 38)));
    return ExcludeSemantics(
      child: MediaQuery.withNoTextScaling(
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          decoration: BoxDecoration(
              color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(22), border: Border.all(color: AskodoxLook.line, width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: _word(head, color: AskodoxLook.muted)),
              if (menu) Icon(Icons.more_vert, color: AskodoxLook.accentText),
            ]),
            const SizedBox(height: 8),
            if (menu)
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                  decoration: lit,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: _word(line, strong: true)), const SizedBox(width: 8), _hand()]),
                ),
              )
            else if (allow)
              Row(children: [
                sign,
                const SizedBox(width: 12),
                Expanded(child: _word(line, strong: true)),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                  decoration: lit,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [_word('Allow', strong: true), const SizedBox(width: 6), _hand()]),
                ),
              ])
            else
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                decoration: lit,
                child: Row(children: [
                  if (logo) ...[sign, const SizedBox(width: 12)] else const SizedBox(width: 4),
                  Expanded(child: _word(line, strong: true, lines: 2)),
                  const SizedBox(width: 8),
                  _switch(),
                  const SizedBox(width: 2),
                  _hand(),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The page where the phone speaks: all teal, the speaker in the middle, what it said in gold.
class AskodoxPayVoiceSoundPage extends StatelessWidget {
  const AskodoxPayVoiceSoundPage({super.key, required this.top, required this.children, required this.footer, this.onPlay, this.playLabel = ''});
  final Widget top;
  final List<Widget> children;
  final List<Widget> footer;

  /// A tap on the big speaker = play it (again).
  final VoidCallback? onPlay;
  final String playLabel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final pad = MediaQuery.paddingOf(context);
        final size = box.maxHeight < askodoxOpeningPictureFrom ? 150.0 : (box.maxHeight < 760 ? 210.0 : 260.0);
        Widget ring(double share, Color color, Widget inside) => Container(
              width: size * share,
              height: size * share,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: inside,
            );
        return ColoredBox(
          color: AskodoxLook.dock,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: EdgeInsets.fromLTRB(24, pad.top + 14, 24, 0), child: top),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Center(
                        child: ring(
                          1,
                          AskodoxLook.dockRaised.withValues(alpha: .5),
                          ring(
                            .76,
                            AskodoxLook.dockRaised,
                            IconButton(
                              key: const Key('askodoxPayVoiceFirstPlay'),
                              tooltip: playLabel,
                              onPressed: onPlay,
                              style: IconButton.styleFrom(
                                fixedSize: Size.square(size * .5),
                                iconSize: size * .26,
                                backgroundColor: AskodoxLook.accent,
                                foregroundColor: AskodoxLook.onAccent,
                                disabledBackgroundColor: AskodoxLook.accent,
                                disabledForegroundColor: AskodoxLook.onAccent,
                              ),
                              icon: const Icon(Icons.volume_up_rounded),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ...children,
                    ]),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(24, 8, 24, pad.bottom + 20),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.15,
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: footer),
                  ),
                ),
              ]),
            ),
          ),
        );
      });
}

/// The quieter buttons beside the gold one. [onTeal] = on the teal page.
class AskodoxQuietButton extends StatelessWidget {
  const AskodoxQuietButton(this.label, {super.key, required this.onTap, this.onTeal = false});
  final String label;
  final VoidCallback? onTap;
  final bool onTeal;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor: onTeal ? AskodoxLook.dockRaised : AskodoxLook.sheet,
          foregroundColor: onTeal ? AskodoxLook.dockInk : AskodoxLook.text,
          side: BorderSide(color: onTeal ? AskodoxLook.dockSoft.withValues(alpha: .4) : AskodoxLook.line, width: 1.5),
          shape: const StadiumBorder(),
          textStyle: askodoxOpeningText(AskodoxLook.text, 16).copyWith(height: 1.25, fontWeight: FontWeight.w700),
        ),
        child: AskodoxButtonWord(label),
      );
}

/// Two quiet buttons: side by side when both are read well there, else the long one over the whole width with the short one under
/// it. A word is never cut and never shrunk until nobody can read it (Tamil, Malayalam, big letters).
class AskodoxQuietPair extends StatelessWidget {
  const AskodoxQuietPair(
      {super.key,
      this.aroundLong,
      required this.long, required this.longKey,
      required this.onLong,
      required this.short,
      required this.shortKey,
      required this.onShort});

  /// A second key for the long one (tests and the guide know it by both names).
  final Key? aroundLong;
  final String long;
  final Key longKey;
  final VoidCallback? onLong;
  final String short;
  final Key shortKey;
  final VoidCallback? onShort;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final room = (box.maxWidth - 10) * .6 - 28;
        final words = TextPainter(
          text: TextSpan(text: long, style: askodoxOpeningText(AskodoxLook.text, 16).copyWith(fontWeight: FontWeight.w700)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final beside = words.width <= room * 1.08;
        words.dispose();
        final first = KeyedSubtree(key: aroundLong, child: AskodoxQuietButton(long, key: longKey, onTap: onLong));
        if (beside) {
          return Row(children: [
            Expanded(flex: 3, child: first),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: AskodoxQuietButton(short, key: shortKey, onTap: onShort)),
          ]);
        }
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          first,
          TextButton(key: shortKey, onPressed: onShort, child: AskodoxButtonWord(short)),
        ]);
      });
}
