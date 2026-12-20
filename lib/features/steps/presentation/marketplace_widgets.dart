import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../pos/data/pos_repository.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';

/// Owner 2026-12-11: every marketplace flow ends with only అవును / కాదు / ఆపు.
/// Owner 2026-12-20: "ఆపు అనే పదం లేదు" -- కాదు already stops. A flow passes [showStop] false to show only
/// అవును / కాదు.
class AskodoxYesNoStop extends StatelessWidget {
  const AskodoxYesNoStop({
    super.key,
    required this.keyPrefix,
    required this.onYes,
    required this.onNo,
    this.onStop,
    this.showStop = true,
    this.busy = false,
  });
  final String keyPrefix;
  final VoidCallback? onYes;
  final VoidCallback? onNo;
  final VoidCallback? onStop;
  final bool showStop;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final off = busy;
    return Row(children: [
      Expanded(
        child: FilledButton(
          key: Key('${keyPrefix}Yes'),
          style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(52)),
          onPressed: off ? null : onYes,
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('అవును (Yes)'),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: OutlinedButton(
          key: Key('${keyPrefix}No'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: off ? null : onNo,
          child: const Text('కాదు (No)'),
        ),
      ),
      if (showStop) ...[
        const SizedBox(width: 8),
        Expanded(
          child: TextButton(
            key: Key('${keyPrefix}Stop'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: askodoxStepBad),
            onPressed: off ? null : onStop,
            child: const Text('ఆపు (Stop)'),
          ),
        ),
      ],
    ]);
  }
}

/// A sheet with the server's own `reply` text and అవును / కాదు / ఆపు. Returns 'yes' | 'no' | 'stop' (null = closed).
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
            onNo: () => Navigator.pop(ctx, 'no'),
            onStop: () => Navigator.pop(ctx, 'stop'),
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
    for (final f in files.take(max)) {'data': base64Encode(await f.readAsBytes()), 'mime': 'image/jpeg'},
  ];
}
