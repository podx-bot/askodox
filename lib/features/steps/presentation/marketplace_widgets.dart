import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../pos/data/pos_repository.dart';
import 'said_answers.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/share/own_copies.dart';

/// Owner 2026-12-11: every marketplace flow ends with only three answers -- now
/// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు; కాదు already means "no, stop, nothing lost").
/// సరిచెయ్యి is never a dead button: every caller gives it a real change (edit box, cart, photos, count, ...).
/// Keys: `<prefix>Yes`, `<prefix>Edit`, `<prefix>No`; the old `<prefix>Stop` key stays on the కాదు button
/// (its job moved there) so older look-ups keep finding it.
class AskodoxYesNoStop extends StatelessWidget {
  const AskodoxYesNoStop({
    super.key,
    required this.keyPrefix,
    required this.onYes,
    required this.onEdit,
    required this.onNo,
    this.busy = false,
    this.editing = false,
  });
  final String keyPrefix;
  final VoidCallback? onYes;
  final VoidCallback? onEdit;
  final VoidCallback? onNo;
  final bool busy;

  /// The edit is open already: a SAID change keeps it open (the tap closes it).
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final off = busy;
    // One language, one line: "సరిచెయ్యి (Change)" broke into three lines on a phone (demo test 2026-12-23).
    final te = Localizations.localeOf(context).languageCode == 'te';
    Widget word(String t, String e) =>
        FittedBox(fit: BoxFit.scaleDown, child: Text(askodoxWords(te, t, e), maxLines: 1, softWrap: false));
    // In a chat card the same three answers may be said (owner 2026-12-24).
    return AskodoxSaidLink(yes: onYes, edit: onEdit, no: onNo, busy: busy, editing: editing, child: Row(children: [
      Expanded(
        child: FilledButton(
          key: Key('${keyPrefix}Yes'),
          style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(52)),
          onPressed: off ? null : onYes,
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : word('అవును', 'Yes'),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: OutlinedButton(
          key: Key('${keyPrefix}Edit'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: off ? null : onEdit,
          child: word('సరిచెయ్యి', 'Change'),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: KeyedSubtree(
          key: Key('${keyPrefix}Stop'),
          child: TextButton(
            key: Key('${keyPrefix}No'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: askodoxStepBad),
            onPressed: off ? null : onNo,
            child: word('కాదు', 'No'),
          ),
        ),
      ),
    ]));
  }
}

/// A sheet with the server's own `reply` text and అవును / సరిచెయ్యి / కాదు.
/// Returns 'yes' | 'edit' | 'no' (null = closed). Every caller must do a real change on 'edit'.
Future<String?> askodoxAskYesNoStop(BuildContext context,
    {required String keyPrefix, required String text, String title = '', bool test = false}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (test)
            Container(
              key: Key('${keyPrefix}TestBadge'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: askodoxStepWarn.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
              child: Text('TEST — డబ్బు కదలదు (no real money)',
                  style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepWarn)),
            ),
          if (title.isNotEmpty)
            Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          if (title.isNotEmpty) const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
            child: SingleChildScrollView(
              child: Text(text, key: Key('${keyPrefix}Reply'), style: const TextStyle(fontSize: 15, height: 1.4)),
            ),
          ),
          const SizedBox(height: 14),
          AskodoxYesNoStop(
            keyPrefix: keyPrefix,
            onYes: () => Navigator.pop(ctx, 'yes'),
            onEdit: () => Navigator.pop(ctx, 'edit'),
            onNo: () => Navigator.pop(ctx, 'no'),
          ),
        ]),
      ),
    ),
  );
}

/// Photos for the server to read ({data base64, mime}), camera or gallery, shrunk to what the server takes.
Future<List<AskodoxJson>> askodoxPickPhotos({int max = 2, bool camera = false}) async {
  final picker = ImagePicker();
  final files = <XFile>[];
  if (camera) {
    final f = await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 70);
    if (f != null) files.add(f);
  } else {
    files.addAll(await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 70, limit: max));
  }
  return [
    for (final f in files.take(max)) {'data': base64Encode(await askodoxReadPicked(f)), 'mime': 'image/jpeg'},
  ];
}
