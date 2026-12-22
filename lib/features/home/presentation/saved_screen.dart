import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../../shared/widgets/askodox_app_bar.dart';
import '../../../shared/widgets/back_arrow.dart';
import '../application/saved_options.dart';

/// `/me/saved` (one setup, owner 2026-12-22): the things a person saved from answers. Old chats are in the ☰ menu, so
/// they are not listed here a second time.
class AskodoxSavedScreen extends ConsumerWidget {
  const AskodoxSavedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final saved = ref.watch(askodoxSavedOptionsProvider);
    return Scaffold(
      key: const Key('askodoxSavedPage'),
      backgroundColor: AskodoxLook.bgTop,
      appBar: AskodoxAppBar(leading: const AskodoxBackArrow(), title: Text(askodoxWords(te, 'దాచినవి', 'Saved'))),
      body: saved.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Text(askodoxWords(te, 'ఇంకా ఏమీ దాచలేదు.', 'Nothing saved yet.'),
                  style: TextStyle(fontSize: 15, color: AskodoxLook.muted)))
          : ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 24), children: [
              for (final m in saved)
                ListTile(
                  title: Text(m.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text([
                    if (m.price != null) '₹${m.price!.toStringAsFixed(0)}',
                    if (m.locationLabel?.trim().isNotEmpty == true) m.locationLabel!,
                    if (m.sourceName?.trim().isNotEmpty == true) m.sourceName!,
                  ].join(' · ')),
                  onTap: () {
                    final uri = Uri.tryParse(m.destinationUrl ?? '') ?? askodoxDirectionsUri(m);
                    if (uri != null) askodoxOpenOutside(context, uri, source: AskodoxOutSource.resultCard);
                  },
                  trailing: IconButton(
                    tooltip: askodoxWords(te, 'తీసెయ్యి', 'Remove'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => ref.read(askodoxSavedOptionsProvider.notifier).toggle(m),
                  ),
                ),
            ]),
    );
  }
}
