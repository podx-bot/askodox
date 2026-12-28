import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../pos/data/pos_repository.dart';
import 'trip_card.dart';

/// Owner 2026-12-22: the red SOS button on a passenger ride (customer and driver). A 3 second count with కాదు, then the
/// phone dialer opens with 112 (one tap to call), ASKODOX staff are told, and the share sheet opens so family can follow
/// the ride. It never tells the other person on the ride.
Widget askodoxSosButton(BuildContext context, AskodoxPosRepository repo, String jobId, bool te) => SizedBox(
      height: 48,
      child: FilledButton.icon(
        key: ValueKey('askodoxRideSos-$jobId'),
        style: FilledButton.styleFrom(backgroundColor: AskodoxLook.bad, foregroundColor: AskodoxLook.inkOn(AskodoxLook.bad)),
        icon: const Icon(Icons.warning_amber_rounded),
        label: const Text('SOS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        onPressed: () => askodoxStartSos(context, repo, jobId, te),
      ),
    );

Future<void> askodoxStartSos(BuildContext context, AskodoxPosRepository repo, String jobId, bool te) async {
  final go = await showModalBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder: (ctx) => _SosCount(te: te),
  );
  if (go != true) return;
  unawaited(launchUrl(Uri.parse('tel:112')));
  Map<String, Object?> out = const {};
  try {
    out = await repo.dispatchSos(jobId);
  } catch (_) {}
  final text = '${(te ? out['share_te'] : askodoxInWords(out['share_en'])) ?? ''}';
  if (text.isNotEmpty) await askodoxShareText(text);
  if (!context.mounted) return;
  final note = '${(te ? out['note_te'] : askodoxInWords(out['note_en'])) ?? ''}';
  if (note.isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(note)));
  }
}

class _SosCount extends StatefulWidget {
  const _SosCount({required this.te});
  final bool te;

  @override
  State<_SosCount> createState() => _SosCountState();
}

class _SosCountState extends State<_SosCount> {
  int _left = 3;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_left <= 1) {
        t.cancel();
        Navigator.pop(context, true);
      } else {
        setState(() => _left -= 1);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(te ? '$_left సెకన్లలో 112 కి కాల్' : askodoxFill('Calling 112 in {0} s', [_left]),
              key: const Key('askodoxRideSosCount'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: AskodoxLook.bad)),
          const SizedBox(height: 8),
          Text(
              askodoxWords(te, 'ఇంట్లో వాళ్ళకి మీ రైడ్ లింక్ పంపుతాం, ASKODOX స్టాఫ్‌కి కూడా తెలుస్తుంది.',
                  'We will send your ride link to family, and ASKODOX staff are told too.'),
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: OutlinedButton(
              key: const Key('askodoxRideSosNo'),
              onPressed: () {
                _timer?.cancel();
                Navigator.pop(context, false);
              },
              child: Text(askodoxWords(te, 'కాదు (కాల్ వద్దు)', 'No (do not call)')),
            ),
          ),
        ]),
      ),
    );
  }
}
