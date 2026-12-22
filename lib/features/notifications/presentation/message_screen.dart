import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/askodox_app_bar.dart';
import '../../../shared/widgets/back_arrow.dart';

/// `/message`: the words of a tapped notification that has no page of its own (owner 2026-12-22).
class AskodoxMessageScreen extends StatelessWidget {
  const AskodoxMessageScreen({super.key, this.title = '', this.body = ''});

  final String title, body;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Scaffold(
      key: const Key('askodoxMessagePage'),
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
          leading: const AskodoxBackArrow(), title: Text(askodoxWords(te, 'నోటిఫికేషన్', 'Notification'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title.isNotEmpty)
                Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
              if (title.isNotEmpty && body.isNotEmpty) const SizedBox(height: 8),
              if (body.isNotEmpty) Text(body, style: TextStyle(fontSize: 16, height: 1.45, color: AskodoxLook.text)),
            ]),
          ),
        ),
      ]),
    );
  }
}
