import '../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'askodox_companion.dart';
import 'companion_3d.dart';
import '../../core/i18n/app_words.dart';

/// Profile > ASKODOX friend. Human/3D personas are intentionally hidden in
/// this release; expose the lightweight ASKODOX robot and a still fallback.
class AskodoxCompanionPicker extends ConsumerWidget {
  const AskodoxCompanionPicker({super.key, required this.telugu});

  final bool telugu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(askodoxCompanionSettingsProvider);
    final notifier = ref.read(askodoxCompanionSettingsProvider.notifier);
    String t(String en, String te) => telugu ? te : askodoxInWords(en);
    final off3d = !settings.render3d;

    Widget option({
      required String id,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      required Widget preview,
    }) =>
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: InkWell(
            key: ValueKey('askodoxPersona-$id'),
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              width: 84,
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFF4A4260) : AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: selected ? const Color(0xFFADAEFD) : const Color(0xFF4A526B), width: selected ? 2 : 1),
              ),
              child: Column(children: [
                SizedBox.square(dimension: 56, child: preview),
                const SizedBox(height: 4),
                Text(label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, height: 1.15)),
              ]),
            ),
          ),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: Text(t('Your companion', 'మీ సహచరుడు'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      SizedBox(
        height: 104,
        child: ListView(
          key: const Key('askodoxCompanionPicker'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            // APK 1309 owner decision: human/3D companions are hidden for now.
            // Keep the architecture in place for a future feature-flagged return,
            // but expose only the lightweight ASKODOX robot and a still fallback.
            option(
              id: AskodoxCompanionSettings.robotLite,
              label: t('ASKODOX Robot (Lite)', 'ASKODOX రోబోట్ (లైట్)'),
              selected: !off3d && settings.companion == AskodoxCompanionSettings.robotLite,
              onTap: () => notifier.update(companion: AskodoxCompanionSettings.robotLite, render3d: true),
              preview: _RobotPreview(look: settings.look),
            ),
            option(
              id: 'off3d',
              label: t('Still photo', 'స్టిల్ ఫోటో'),
              selected: off3d,
              onTap: () => notifier.update(companion: AskodoxCompanionSettings.automatic, render3d: false),
              preview: const Icon(Icons.photo_rounded, color: Color(0xFFA3ADBF), size: 34),
            ),
          ],
        ),
      ),
      if (!off3d && settings.companion == AskodoxCompanionSettings.robotLite && AskodoxCompanionPerformance.level > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(key: const Key('askodoxCompanionLiteNotice'), children: [
            const Icon(Icons.speed_rounded, size: 18, color: Color(0xFFA3ADBF)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(t('Lighter motion for smoothness on this phone (same companion).',
                  'ఈ ఫోన్‌లో స్మూత్‌గా ఉండేందుకు తేలికపాటి కదలికలు (అదే సహచరుడు).')),
            ),
            TextButton(
              key: const Key('askodoxCompanionRetry3d'),
              onPressed: () => notifier.update(companion: settings.companion),
              child: Text(t('Retry motion', 'కదలికలతో మళ్ళీ చూడండి')),
            ),
          ]),
        ),
      if (!off3d && settings.companion == AskodoxCompanionSettings.robotLite)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(spacing: 8, children: [
            for (final look in AskodoxCompanionLook.values)
              ChoiceChip(
                key: ValueKey('askodoxLook-${look.name}'),
                selected: settings.look == look,
                onSelected: (_) => notifier.update(look: look),
                label: Text(switch (look) {
                  AskodoxCompanionLook.robot => t('Robot', 'రోబోట్'),
                  AskodoxCompanionLook.friendlyFace => t('Friendly face', 'స్నేహ ముఖం'),
                  AskodoxCompanionLook.simpleOrb => t('Simple', 'సింపుల్'),
                }),
              ),
          ]),
        ),
    ]);
  }
}

class _RobotPreview extends StatelessWidget {
  const _RobotPreview({required this.look});
  final AskodoxCompanionLook look;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: AskodoxCompanion3dPainter(
            mesh: AskodoxMesh.forLook(look, const Color(0xFF6C4DFF)),
            mood: AskodoxCompanionMood.idle,
            t: 0,
          ),
        ),
      );
}
