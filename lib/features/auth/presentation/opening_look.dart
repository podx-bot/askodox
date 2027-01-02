import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../config/theme/askodox_fonts.dart' show askodoxFontFallback;
import '../../../config/theme/askodox_look.dart';
import '../../../core/app_files/app_picture.dart';
import '../../../shared/widgets/askodox_brand.dart';
import '../../../shared/widgets/askodox_logo.dart';
import '../domain/opening_words.dart';

/// How the opening pages and the sign-in are DRAWN (owner 2027-01-02, docs/designs/opening-pages). Nothing here knows how a person
/// signs in: onboarding_screen.dart does, and uses these pieces.

/// The pictures of these pages (served by backend app_files.OPENING_FILES, kept on the phone).
const askodoxOpeningPictures = (
  welcome: 'opening-welcome-v2.webp',
  buy: 'opening-buy-v1.webp',
  sell: 'opening-sell-v1.webp',
  join: 'opening-join-v1.webp',
  code: 'opening-code-v1.webp',
  bag: 'opening-bag-v2.webp',
  owner: 'opening-owner-v1.webp',
  voice: 'opening-voice-v1.webp',
);

const _sheetRound = 34.0;

/// Under this height a phone has no room for a picture over the sheet.
const askodoxOpeningPictureFrom = 620.0;

Widget askodoxAsItIs(Widget button) => button;

/// Gold, round, big: the one main button of each of these pages.
ThemeData askodoxOpeningTheme(ThemeData base) {
  OutlineInputBorder box(Color color, double width) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: color, width: width));
  const word = TextStyle(
      fontFamily: AskodoxLook.freshFont, fontFamilyFallback: askodoxFontFallback, fontSize: 19, height: 1.3, fontWeight: FontWeight.w700);
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: AskodoxLook.freshFont),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(60),
        backgroundColor: AskodoxLook.accent,
        foregroundColor: AskodoxLook.onAccent,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        textStyle: word,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: AskodoxLook.accentText,
        padding: EdgeInsets.zero,
        textStyle: word.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AskodoxLook.sheet,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: box(AskodoxLook.line, 1.5),
      enabledBorder: box(AskodoxLook.line, 1.5),
      focusedBorder: box(AskodoxLook.accentText, 2),
    ),
  );
}

TextStyle askodoxOpeningTitle(Color color, [double size = 28]) =>
    TextStyle(
        fontFamily: AskodoxLook.freshFont, fontFamilyFallback: askodoxFontFallback, fontSize: size, height: 1.42, fontWeight: FontWeight.w700, color: color);

TextStyle askodoxOpeningText(Color color, [double size = 17]) =>
    TextStyle(
        fontFamily: AskodoxLook.freshFont, fontFamilyFallback: askodoxFontFallback, fontSize: size, height: 1.5, color: color);

/// A page's one big line. It is large already: with the phone's letters set very big it grows only a little, so it never fills the page.
class AskodoxOpeningTitle extends StatelessWidget {
  const AskodoxOpeningTitle(this.text, {super.key, this.color, this.size = 28, this.align});
  final String text;
  final Color? color;
  final double size;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Text(text,
      textAlign: align,
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
      style: askodoxOpeningTitle(color ?? AskodoxLook.text, askodoxNarrowPhone(context) ? size * .86 : size));
}

/// A phone as narrow as the smallest ones sold: long words of Tamil or Malayalam need smaller letters there.
bool askodoxNarrowPhone(BuildContext context) => MediaQuery.sizeOf(context).width < 340;

/// A button's word: on one line always, never broken in the middle of a word.
class AskodoxButtonWord extends StatelessWidget {
  const AskodoxButtonWord(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, textAlign: TextAlign.center));
}

/// The drawn logo on its teal tile; with [name] the whole lockup in one line.
class AskodoxOpeningLogo extends StatelessWidget {
  const AskodoxOpeningLogo({super.key, required this.size, this.name = false});
  final double size;
  final bool name;

  static Widget word(double fontSize) => Text.rich(
        const TextSpan(children: [
          TextSpan(text: 'ASKO'),
          TextSpan(text: 'DOX', style: TextStyle(color: AskodoxBrand.brandLight)),
        ]),
        maxLines: 1,
        semanticsLabel: 'ASKODOX',
        textScaler: TextScaler.noScaling,
        style: AskodoxBrand.wordStyle(fontSize, onDark: true),
      );

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: AskodoxLook.dockRaised, borderRadius: BorderRadius.circular(size * .26)),
      child: CustomPaint(size: Size.square(size), painter: const AskodoxLogoPainter(boxed: false)),
    );
    if (!name) return mark;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(mainAxisSize: MainAxisSize.min, children: [mark, const SizedBox(width: 12), word(size * .62)]),
    );
  }
}

/// Where the person is, as short bars ("step 2 of 5" for a screen reader).
class AskodoxOpeningSteps extends StatelessWidget {
  const AskodoxOpeningSteps({super.key, required this.step, required this.of});
  final int step;
  final int of;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$step / $of',
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 1; i <= of; i++)
              Container(
                width: i <= step ? 30 : 20,
                height: 7,
                margin: const EdgeInsetsDirectional.only(end: 6),
                decoration:
                    BoxDecoration(color: i <= step ? AskodoxLook.accent : AskodoxLook.line, borderRadius: BorderRadius.circular(4)),
              ),
          ]),
        ),
      );
}

/// Hear this page's line again.
class AskodoxOpeningHear extends StatelessWidget {
  const AskodoxOpeningHear({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
            fixedSize: const Size(48, 48), backgroundColor: AskodoxLook.dock, foregroundColor: AskodoxLook.dockInk),
        icon: const Icon(Icons.volume_up_rounded),
      );
}

/// What stands where a picture will be: the teal page with one sign of what it is about.
class _NoPicture extends StatelessWidget {
  const _NoPicture(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: AskodoxLook.dock,
        child: Center(
          child: FittedBox(
            child: Container(
              width: 150,
              height: 150,
              margin: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AskodoxLook.dockRaised, shape: BoxShape.circle),
              child: Icon(icon, size: 66, color: AskodoxLook.logoArrow),
            ),
          ),
        ),
      );
}

/// A sign-in page: the picture on top, a light sheet over its lower edge, the main button always in view. The picture leaves
/// while the keyboard is open and on a very small phone; on a wide screen it stands beside the sheet.
class AskodoxOpeningFrame extends StatelessWidget {
  const AskodoxOpeningFrame({
    super.key,
    this.picture,
    this.pictureIcon = Icons.check_rounded,
    this.keyboard = false,
    this.scroll,
    this.scrollKey,
    required this.children,
    this.footer = const [],
  });

  final String? picture;
  final IconData pictureIcon;
  final bool keyboard;
  final ScrollController? scroll;
  final Key? scrollKey;
  final List<Widget> children;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final pad = MediaQuery.paddingOf(context);
        final wide = picture != null && box.maxWidth >= 840;
        final above = picture != null && !wide && !keyboard && box.maxHeight >= askodoxOpeningPictureFrom ? box.maxHeight * (box.maxHeight < 720 ? .32 : .40) : 0.0;
        final sheet = KeyedSubtree(
          key: const ValueKey('askodoxOpeningSheet'),
          child: Material(
            color: AskodoxLook.bgTop,
            clipBehavior: Clip.antiAlias,
            borderRadius: above > 0 ? const BorderRadius.vertical(top: Radius.circular(_sheetRound)) : BorderRadius.zero,
            child: Padding(
              padding: EdgeInsets.only(top: above > 0 ? 0 : pad.top, bottom: keyboard ? 0 : pad.bottom),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(
                      child: SingleChildScrollView(
                        key: scrollKey,
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                      ),
                    ),
                    if (footer.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.fromLTRB(24, 8, 24, keyboard ? 10 : 20),
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.15,
                          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: footer),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        );
        if (wide) {
          return Row(children: [
            Expanded(child: AskodoxAppPicture(picture!, fallback: _NoPicture(pictureIcon))),
            SizedBox(width: math.max(460.0, box.maxWidth * .44), child: sheet),
          ]);
        }
        return Stack(children: [
          if (above > 0)
            Positioned(
              key: const ValueKey('askodoxOpeningPicture'),
              left: 0,
              right: 0,
              top: 0,
              height: above,
              child: AskodoxAppPicture(picture!, fallback: _NoPicture(pictureIcon)),
            ),
          Positioned.fill(key: const ValueKey('askodoxOpeningBody'), top: math.max(0, above - _sheetRound), child: sheet),
        ]);
      });
}

/// PAGE 1: the bazaar, the logo, one line, one button.
class AskodoxOpeningWelcome extends StatelessWidget {
  const AskodoxOpeningWelcome({super.key, required this.language, required this.onBegin, this.show = askodoxAsItIs});
  final String language;
  final VoidCallback onBegin;

  /// What points at the main button while its line is said.
  final Widget Function(Widget button) show;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 840;
        final small = box.maxHeight < askodoxOpeningPictureFrom;
        final name = Column(mainAxisSize: MainAxisSize.min, children: [
          // The name is what one sees first, the bag stays small in the picture (owner 2027-01-02).
          AskodoxOpeningLogo(size: small ? 68 : 104),
          SizedBox(height: small ? 8 : 12),
          FittedBox(fit: BoxFit.scaleDown, child: AskodoxOpeningLogo.word(small ? 38 : 50)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(askodoxOpeningWord('welcomeLine', language),
                maxLines: 1, style: askodoxOpeningTitle(AskodoxLook.dockInk, small ? 19 : 22)),
          ),
        ]);
        final button = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 472),
          child: show(FilledButton(
            key: const Key('askodoxOpeningBegin'),
            onPressed: onBegin,
            child: AskodoxButtonWord(askodoxOpeningWord('begin', language)),
          )),
        );
        final picture = AskodoxAppPicture(askodoxOpeningPictures.welcome,
            settle: true, align: const Alignment(0, .8), fallback: ColoredBox(color: AskodoxLook.dock));
        if (wide) {
          return Row(children: [
            Expanded(child: picture),
            SizedBox(
              width: math.max(460, box.maxWidth * .44),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [name, const SizedBox(height: 36), button]),
                ),
              ),
            ),
          ]);
        }
        return Stack(fit: StackFit.expand, children: [
          picture,
          // The name is read over the sky, whatever part of the picture a phone's shape shows there.
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: math.min(300, box.maxHeight * .42),
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
                  AskodoxLook.dock.withValues(alpha: .9),
                  AskodoxLook.dock.withValues(alpha: small ? .82 : .6),
                  AskodoxLook.dock.withValues(alpha: 0),
                ], stops: [0, small ? .76 : .66, 1]),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [name, button]),
            ),
          ),
        ]);
      });
}

/// PAGE 2: the language, each in its own letters. A tap on one goes on in it; the gold button = the phone's own language.
class AskodoxOpeningLanguages extends StatelessWidget {
  const AskodoxOpeningLanguages({
    super.key,
    required this.title,
    required this.languages,
    required this.chosen,
    required this.onPick,
    required this.button,
    required this.corner,
  });

  final String title;

  /// (code, its own name, its English name), the most likely first.
  final List<(String, String, String)> languages;
  final String chosen;
  final ValueChanged<String> onPick;
  final Widget button;

  /// What stands at the end of the top line (hear it again).
  final Widget corner;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final pad = MediaQuery.paddingOf(context);
        final picture = box.maxHeight >= askodoxOpeningPictureFrom && !askodoxNarrowPhone(context);
        final columns = box.maxWidth >= 700 ? 4 : (box.maxWidth >= 520 ? 3 : 2);
        return ColoredBox(
          color: AskodoxLook.bgTop,
          child: Column(children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: EdgeInsets.fromLTRB(24, pad.top + 14, 16, 22),
                    decoration: BoxDecoration(
                        color: AskodoxLook.dock, borderRadius: const BorderRadius.vertical(bottom: Radius.circular(_sheetRound))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        const Expanded(
                            child: Align(alignment: AlignmentDirectional.centerStart, child: AskodoxOpeningLogo(size: 50, name: true))),
                        corner,
                      ]),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(child: AskodoxOpeningTitle(title, color: AskodoxLook.dockInk)),
                        if (picture) ...[
                          const SizedBox(width: 14),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: SizedBox(
                                width: 88,
                                height: 102,
                                child: AskodoxAppPicture(askodoxOpeningPictures.bag, fallback: const _NoPicture(Icons.shopping_bag_rounded))),
                          ),
                        ],
                      ]),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
                    child: LayoutBuilder(builder: (context, inner) {
                      final wide = (inner.maxWidth - 12 * (columns - 1)) / columns;
                      return Wrap(spacing: 12, runSpacing: 12, children: [
                        for (final (code, own, english) in languages)
                          SizedBox(width: wide, child: _languageBox(code, own, english)),
                      ]);
                    }),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, pad.bottom + 20),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 472), child: button),
            ),
          ]),
        );
      });

  Widget _languageBox(String code, String own, String english) {
    final on = code == chosen;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? AskodoxLook.saidTint : AskodoxLook.sheet,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: on ? AskodoxLook.accentText : AskodoxLook.line, width: on ? 2.5 : 1.5)),
        child: InkWell(
          key: ValueKey('askodoxLanguageBox-$code'),
          onTap: () => onPick(code),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(own, textAlign: TextAlign.center, style: askodoxOpeningTitle(AskodoxLook.text, 20).copyWith(height: 1.3)),
                // Not everybody knows a neighbour's letters.
                if (own != english)
                  Text(english, textAlign: TextAlign.center, style: askodoxOpeningText(AskodoxLook.muted, 12.5).copyWith(height: 1.3)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// PAGES 3 to 5: what ASKODOX is for, three pictures: swipe, Next or Skip.
class AskodoxOpeningSlides extends StatefulWidget {
  const AskodoxOpeningSlides({super.key, required this.language, required this.onDone, this.page = 0, this.onPage, this.onHear, this.show = askodoxAsItIs});
  final String language;
  final VoidCallback onDone;

  /// The picture to stand on (Back goes one picture back).
  final int page;
  final ValueChanged<int>? onPage;
  final VoidCallback? onHear;
  final Widget Function(Widget button) show;

  static const pages = <(String, String, IconData)>[
    ('buy', 'opening-buy-v1.webp', Icons.mic_rounded),
    ('sell', 'opening-sell-v1.webp', Icons.storefront_rounded),
    ('join', 'opening-join-v1.webp', Icons.handshake_rounded),
  ];

  @override
  State<AskodoxOpeningSlides> createState() => _AskodoxOpeningSlidesState();
}

class _AskodoxOpeningSlidesState extends State<AskodoxOpeningSlides> {
  late final _pages = PageController(initialPage: widget.page);
  late int _at = widget.page;

  @override
  void initState() {
    super.initState();
    AskodoxAppPictures.instance.warm([for (final p in AskodoxOpeningSlides.pages) p.$2]);
  }

  @override
  void didUpdateWidget(covariant AskodoxOpeningSlides old) {
    super.didUpdateWidget(old);
    if (widget.page == old.page || widget.page == _at) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients && widget.page != _at) _pages.jumpToPage(widget.page);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_at >= AskodoxOpeningSlides.pages.length - 1) {
      widget.onDone();
    } else if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pages.jumpToPage(_at + 1);
    } else {
      unawaited(_pages.animateToPage(_at + 1, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic));
    }
  }

  String _w(String key) => askodoxOpeningWord(key, widget.language);

  Widget _page((String, String, IconData) p) => LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 840;
        final words = Column(mainAxisSize: MainAxisSize.min, children: [
          AskodoxOpeningTitle(_w('${p.$1}Title'), align: TextAlign.center, color: AskodoxLook.dockInk, size: box.maxHeight < 480 ? 25 : 30),
          const SizedBox(height: 8),
          Text(_w('${p.$1}Sub'), textAlign: TextAlign.center, style: askodoxOpeningText(AskodoxLook.dockSoft, 18)),
        ]);
        final picture = AskodoxAppPicture(p.$2, settle: true, fallback: _NoPicture(p.$3));
        if (wide) {
          return Row(children: [
            Expanded(child: picture),
            Expanded(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(40), child: words))),
          ]);
        }
        // The words get the room they need (long languages, big letters); the picture takes the rest, at most two thirds.
        return Column(children: [
          Expanded(
            child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
              picture,
              // The picture's lower edge goes over into the page (and a little past it: no line where it ends).
              Positioned(
                left: 0,
                right: 0,
                bottom: -2,
                height: box.maxHeight * .17,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [AskodoxLook.dock.withValues(alpha: 0), AskodoxLook.dock, AskodoxLook.dock],
                        stops: const [0, .93, 1]),
                  ),
                ),
              ),
            ]),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight * .32, maxHeight: box.maxHeight * .78, minWidth: double.infinity),
            child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 6, 24, 12), child: words),
          ),
        ]);
      });

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final last = _at == AskodoxOpeningSlides.pages.length - 1;
    return Stack(children: [
      Column(children: [
        Expanded(
          child: PageView(
            key: const Key('askodoxOpeningSlides'),
            controller: _pages,
            onPageChanged: (i) {
              setState(() => _at = i);
              widget.onPage?.call(i);
            },
            children: [for (final p in AskodoxOpeningSlides.pages) _page(p)],
          ),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < AskodoxOpeningSlides.pages.length; i++)
            Container(
              width: i == _at ? 26 : 9,
              height: 9,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                  color: i == _at ? AskodoxLook.logoArrow : AskodoxLook.dockSoft.withValues(alpha: .45), borderRadius: BorderRadius.circular(5)),
            ),
        ]),
        Padding(
          padding: EdgeInsets.fromLTRB(24, 18, 24, pad.bottom + 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 472),
            child: widget.show(FilledButton(
              key: const Key('askodoxOpeningNext'),
              onPressed: _next,
              child: AskodoxButtonWord(_w(last ? 'begin' : 'next')),
            )),
          ),
        ),
      ]),
      PositionedDirectional(
        start: 14,
        top: pad.top + 10,
        child: TextButton(
          key: const Key('askodoxOpeningSkip'),
          onPressed: widget.onDone,
          style: TextButton.styleFrom(
              backgroundColor: AskodoxLook.dock,
              foregroundColor: AskodoxLook.dockInk,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              shape: const StadiumBorder()),
          child: Text(_w('skip')),
        ),
      ),
      if (widget.onHear != null)
        PositionedDirectional(
          end: 14,
          top: pad.top + 10,
          child: AskodoxOpeningHear(key: const Key('askodoxIntroHear'), label: _w('hear'), onTap: widget.onHear!),
        ),
    ]);
  }
}

/// Six boxes drawn over the ONE real text field (`otp-input`): typing, pasting and the phone's own fill keep working as in any
/// field, and a screen reader meets one field, not six. The place where the next digit goes is always the lit box: a tap on
/// another one never puts digits in the middle, and a digit typed after a full (wrong) code starts a new one.
class AskodoxCodeBoxes extends StatefulWidget {
  const AskodoxCodeBoxes({
    super.key,
    required this.controller,
    required this.focus,
    required this.enabled,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool enabled;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<AskodoxCodeBoxes> createState() => _AskodoxCodeBoxesState();
}

/// Six digits stand there and more come: the new ones are the new code.
class _NewCodeFormatter extends TextInputFormatter {
  const _NewCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (oldValue.text.length != 6 || newValue.text.length <= 6 || !newValue.text.startsWith(oldValue.text)) return newValue;
    final fresh = newValue.text.substring(6);
    return TextEditingValue(text: fresh, selection: TextSelection.collapsed(offset: fresh.length));
  }
}

class _AskodoxCodeBoxesState extends State<AskodoxCodeBoxes> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_toTheEnd);
  }

  @override
  void didUpdateWidget(covariant AskodoxCodeBoxes old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.removeListener(_toTheEnd);
    widget.controller.addListener(_toTheEnd);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_toTheEnd);
    super.dispose();
  }

  void _toTheEnd() {
    final value = widget.controller.value;
    final at = value.selection;
    if (at.isValid && at.isCollapsed && at.baseOffset != value.text.length) {
      widget.controller.selection = TextSelection.collapsed(offset: value.text.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unseen = AskodoxLook.text.withValues(alpha: 0);
    const none = OutlineInputBorder(borderSide: BorderSide.none);
    return Directionality(
      textDirection: TextDirection.ltr, // a code is read left to right in every language
      child: SizedBox(
        height: 64,
        child: Stack(children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: AnimatedBuilder(
                animation: Listenable.merge([widget.controller, widget.focus]),
                builder: (context, _) {
                  final code = widget.controller.text;
                  return Row(children: [
                    for (var i = 0; i < 6; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          key: Key('askodoxCodeBox-$i'),
                          height: 64,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i < code.length ? AskodoxLook.saidTint : AskodoxLook.sheet,
                            borderRadius: BorderRadius.circular(17),
                            border: Border.all(
                              color: i < code.length || (widget.focus.hasFocus && i == code.length) ? AskodoxLook.accentText : AskodoxLook.line,
                              width: widget.focus.hasFocus && i == code.length ? 2.5 : 1.5,
                            ),
                          ),
                          child: Text(i < code.length ? code[i] : '',
                              textScaler: TextScaler.noScaling,
                              style: askodoxOpeningTitle(AskodoxLook.text, 28).copyWith(height: 1.2)),
                        ),
                      ),
                    ],
                  ]);
                },
              ),
            ),
          ),
          Positioned.fill(
            child: TextSelectionTheme(
              data: TextSelectionThemeData(cursorColor: unseen, selectionColor: unseen, selectionHandleColor: unseen),
              child: Semantics(
                label: widget.label,
                child: TextField(
                  key: const ValueKey('otp-input'),
                  controller: widget.controller,
                  focusNode: widget.focus,
                  enabled: widget.enabled,
                  keyboardType: TextInputType.number,
                  // No autofillHints.oneTimeCode: that hint makes Google's own SMS-code autofill start its own SMS request (a popup over
                  // the app) -- the same inactive / resumed jump that broke Firebase's session. The code comes from Firebase
                  // auto-retrieval or is typed (6 digits verify at once).
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, const _NewCodeFormatter()],
                  maxLength: 6,
                  onChanged: widget.onChanged,
                  showCursor: false,
                  style: TextStyle(color: unseen, fontSize: 24, height: 1.2),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    counterText: '',
                    filled: false,
                    border: none,
                    enabledBorder: none,
                    focusedBorder: none,
                    disabledBorder: none,
                    contentPadding: EdgeInsets.symmetric(vertical: 18),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The big gold mic in its rings; [child] = the mic itself.
class AskodoxOpeningMic extends StatelessWidget {
  const AskodoxOpeningMic({super.key, required this.child, this.small = false});
  final Widget child;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final size = small ? 148.0 : 206.0;
    Widget ring(double share, double alpha, [Widget? inside]) => Container(
          width: size * share,
          height: size * share,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AskodoxLook.accent.withValues(alpha: alpha), shape: BoxShape.circle),
          child: inside,
        );
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          fixedSize: Size.square(size * .5),
          iconSize: size * .23,
          backgroundColor: AskodoxLook.accent,
          foregroundColor: AskodoxLook.onAccent,
          disabledBackgroundColor: AskodoxLook.accent,
          disabledForegroundColor: AskodoxLook.onAccent,
        ),
      ),
      child: Center(child: ring(1, .28, ring(.75, .45, child))),
    );
  }
}

/// Yes / change / no, in one row that never cuts a word.
class AskodoxOpeningAnswers extends StatelessWidget {
  const AskodoxOpeningAnswers(
      {super.key,
      required this.yes,
      required this.change,
      required this.no,
      this.onYes,
      this.onChange,
      this.onNo,
      this.yesKey = const Key('askodoxNameYes'),
      this.changeKey = const Key('askodoxNameEdit'),
      this.noKey = const Key('askodoxNameNo')});
  final Key yesKey;
  final Key changeKey;
  final Key noKey;
  final String yes;
  final String change;
  final String no;
  final VoidCallback? onYes;
  final VoidCallback? onChange;
  final VoidCallback? onNo;

  @override
  Widget build(BuildContext context) {
    final light = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(60),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      backgroundColor: AskodoxLook.sheet,
      foregroundColor: AskodoxLook.text,
      side: BorderSide(color: AskodoxLook.line, width: 1.5),
      shape: const StadiumBorder(),
      textStyle: askodoxOpeningText(AskodoxLook.text, 18).copyWith(fontWeight: FontWeight.w700),
    );
    return Row(children: [
      Expanded(flex: 5, child: FilledButton(key: yesKey, onPressed: onYes, child: AskodoxButtonWord(yes))),
      const SizedBox(width: 8),
      Expanded(flex: 4, child: OutlinedButton(key: changeKey, style: light, onPressed: onChange, child: AskodoxButtonWord(change))),
      const SizedBox(width: 8),
      Expanded(flex: 4, child: OutlinedButton(key: noKey, style: light, onPressed: onNo, child: AskodoxButtonWord(no))),
    ]);
  }
}

/// "What will you do with ASKODOX?": a picture tile (buying, selling) ...
class AskodoxUseTile extends StatelessWidget {
  const AskodoxUseTile({super.key, required this.label, required this.picture, required this.icon, required this.picked, this.onTap});
  final String label;
  final String picture;
  final IconData icon;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        selected: picked,
        child: Material(
          color: picked ? AskodoxLook.saidTint : AskodoxLook.sheet,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: picked ? AskodoxLook.accentText : AskodoxLook.line, width: picked ? 3 : 1.5)),
          child: InkWell(
            onTap: onTap,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 116,
                child: Stack(fit: StackFit.expand, children: [
                  AskodoxAppPicture(picture, align: const Alignment(0, -.5), fallback: _NoPicture(icon)),
                  if (picked) const PositionedDirectional(end: 8, top: 8, child: _Picked()),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
                child: FittedBox(
                    fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, style: askodoxOpeningTitle(AskodoxLook.text, 19))),
              ),
            ]),
          ),
        ),
      );
}

/// ... and a plain row (services, delivery, work).
class AskodoxUseRow extends StatelessWidget {
  const AskodoxUseRow({super.key, required this.label, required this.icon, required this.picked, this.onTap});
  final String label;
  final IconData icon;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: picked,
        child: Material(
          color: picked ? AskodoxLook.saidTint : AskodoxLook.sheet,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: picked ? AskodoxLook.accentText : AskodoxLook.line, width: picked ? 2.5 : 1.5)),
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  Icon(icon, color: AskodoxLook.accentText),
                  const SizedBox(width: 14),
                  Expanded(child: Text(label, style: askodoxOpeningText(AskodoxLook.text, 18).copyWith(fontWeight: FontWeight.w600, height: 1.35))),
                  if (picked) const _Picked(),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _Picked extends StatelessWidget {
  const _Picked();

  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: AskodoxLook.tileTeal, shape: BoxShape.circle),
        child: const Icon(Icons.check_rounded, size: 20, color: AskodoxLook.dockInk),
      );
}

/// The teal ground of the picture pages, with light signs in the phone's own top bar.
class AskodoxOpeningStage extends StatelessWidget {
  const AskodoxOpeningStage({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Theme(
          data: askodoxOpeningTheme(Theme.of(context)),
          child: Scaffold(backgroundColor: AskodoxLook.dock, body: child),
        ),
      );
}
