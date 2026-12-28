import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../config/theme/askodox_new_look.dart';
import '../../config/theme/askodox_theme_choice.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/header_menu.dart';
import '../../core/i18n/app_words.dart';

/// Theme page (owner 2026-12-19): light / dark / same as phone. The chat opens it with the choice in the path
/// (`/me/theme/dark`): the person asked for it in their own words, so it is set at once and the same three
/// choices stay on the page to change it back.
class AskodoxThemeScreen extends StatefulWidget {
  const AskodoxThemeScreen({super.key, this.set = ''});

  /// 'light' / 'dark' / 'phone' from the chat; empty = only show the choices.
  final String set;

  @override
  State<AskodoxThemeScreen> createState() => _AskodoxThemeScreenState();
}

class _AskodoxThemeScreenState extends State<AskodoxThemeScreen> {
  AskodoxThemeChoice? _setNow;

  @override
  void initState() {
    super.initState();
    _setNow = askodoxThemeChoiceFrom(widget.set);
    final choice = _setNow;
    // After the first frame: the look change redraws every page, which must not happen inside a build.
    if (choice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(askodoxSetThemeChoice(choice)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final done = _setNow;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'థీమ్', 'Theme'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (done != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              te
                  ? '${askodoxThemeChoiceName(done, te: true)} థీమ్ పెట్టాను. మార్చాలంటే కింద నొక్కండి.'
                  : askodoxFill('{0} theme is on. Tap below to change it.', [askodoxThemeChoiceName(done, te: false)]),
              key: const Key('askodoxThemeSetNote'),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text),
            ),
          ),
        AskodoxThemeRow(te: te, color: AskodoxLook.accentText),
        const SizedBox(height: 12),
        Text(
          askodoxWords(te, 'ఫోన్ లాగా = మీ ఫోన్ సెట్టింగ్‌లో డార్క్ మోడ్ ఆన్ అయితే ASKODOX కూడా డార్క్, ఆఫ్ అయితే వైట్.', 'Same as phone = dark when your phone is in dark mode, light when it is not.'),
          style: TextStyle(fontSize: 13, color: AskodoxLook.muted),
        ),
        // The new look (owner 2026-12-27): only for an account the server named; he can go back and forth here.
        ValueListenableBuilder<bool>(
          valueListenable: askodoxNewLookMay,
          builder: (context, may, _) => !may
              ? const SizedBox.shrink()
              : Padding(
                  key: const Key('askodoxNewLookChoice'),
                  padding: const EdgeInsets.only(top: 20),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final fresh in const [true, false])
                      ChoiceChip(
                        key: ValueKey('askodoxNewLook-${fresh ? 'new' : 'old'}'),
                        selected: AskodoxLook.fresh == fresh,
                        showCheckmark: false,
                        label: Text(askodoxNewLookName(fresh, te: te)),
                        labelStyle: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AskodoxLook.fresh == fresh ? AskodoxLook.onAccent : AskodoxLook.accentText),
                        selectedColor: AskodoxLook.accent,
                        backgroundColor: AskodoxLook.bg,
                        onSelected: (_) => unawaited(askodoxChooseNewLook(fresh)),
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}
