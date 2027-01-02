import 'package:flutter/material.dart';

import '../../../config/localization/askodox_language_catalog.dart';
import '../../guide/eye_bar.dart' show AskodoxEyeBarAway;
import '../domain/opening_words.dart';
import 'onboarding_screen.dart' show askodoxLanguagesInOrder, askodoxNativeLanguageName;
import 'opening_look.dart';

/// The first pages again, for the staff's testing page: a person meets them only once, before the sign-in. The language tapped
/// here is only for this look; nothing is saved and nobody is signed out.
class AskodoxOpeningPreview extends StatefulWidget {
  const AskodoxOpeningPreview({super.key, required this.language});
  final String language;

  static Future<void> show(BuildContext context, {required String language}) => Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute<void>(builder: (_) => AskodoxOpeningPreview(language: language)));

  @override
  State<AskodoxOpeningPreview> createState() => _AskodoxOpeningPreviewState();
}

class _AskodoxOpeningPreviewState extends State<AskodoxOpeningPreview> {
  int _page = 0;
  late String _language = widget.language;

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarAway.away(this, '/test-guide'); // the real first pages have no bar
  }

  @override
  void dispose() {
    AskodoxEyeBarAway.back(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _page == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _page--);
        },
        child: AskodoxOpeningStage(
          child: switch (_page) {
            0 => AskodoxOpeningWelcome(language: _language, onBegin: () => setState(() => _page = 1)),
            1 => AskodoxOpeningLanguages(
                title: askodoxOpeningWord('languageTitle', _language),
                languages: askodoxLanguagesInOrder(_language),
                chosen: _language,
                onPick: (code) => setState(() {
                  _language = AskodoxLanguageCatalog.normalize(code);
                  _page = 2;
                }),
                corner: const SizedBox(width: 48, height: 48),
                button: FilledButton(
                  onPressed: () => setState(() => _page = 2),
                  child: Text(askodoxGoOnIn(_language, askodoxNativeLanguageName[_language] ?? 'English')),
                ),
              ),
            _ => AskodoxOpeningSlides(language: _language, onDone: () => Navigator.of(context).pop()),
          },
        ),
      );
}
