import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// Live camera (owner 2026-11-30): OFF until the person turns it on; one recording of up to 1 minute.
const askodoxLiveCameraPrefsKey = 'askodox.livecamera.on.v1';

/// The ONE attachment control beside the chat input: "+" opens Camera,
/// Photos, Videos and Files. Each choice goes to the existing picker
/// (`_pickAttachment` on Main Chat) -- the same choices the companion offers,
/// so there is never a second attachment pipeline.
class AskodoxAttachButton extends StatelessWidget {
  const AskodoxAttachButton({super.key, required this.lang, required this.onPick, this.enabled = true});

  final String lang;
  final bool enabled;

  /// 'camera' | 'photos' | 'video' | 'files' (the picker's own choice ids).
  final ValueChanged<String> onPick;

  static const choices = ['camera', 'photos', 'video', 'files', 'picture'];

  static String label(String choice, String lang) => switch ((lang, choice)) {
        ('te', 'livecam') => 'లైవ్ కెమెరా',
        ('hi', 'livecam') => 'लाइव कैमरा',
        (_, 'livecam') => 'Live camera',
        ('te', 'camera') => 'కెమెరా',
        ('te', 'photos') => 'ఫోటోలు',
        ('te', 'video') => 'వీడియోలు',
        ('te', 'files') => 'ఫైల్స్',
        ('te', 'picture') => 'చిత్రం',
        ('hi', 'picture') => 'तस्वीर',
        (_, 'picture') => 'Make picture',
        ('hi', 'camera') => 'कैमरा',
        ('hi', 'photos') => 'फ़ोटो',
        ('hi', 'video') => 'वीडियो',
        ('hi', 'files') => 'फ़ाइलें',
        (_, 'camera') => 'Camera',
        (_, 'photos') => 'Photos',
        (_, 'video') => 'Videos',
        _ => 'Files',
      };

  static IconData icon(String choice) => switch (choice) {
        'camera' => Icons.photo_camera_outlined,
        'photos' => Icons.photo_library_outlined,
        'video' => Icons.videocam_outlined,
        'livecam' => Icons.radio_button_checked_rounded,
        'picture' => Icons.auto_awesome_outlined,
        _ => Icons.attach_file_rounded,
      };

  static String liveCostLine(String lang) => switch (lang) {
        'te' => 'ఒక్కసారికి 1 నిమిషం వరకు. ఒక వీడియో = AI Credits నుంచి ఒక వీడియో వాడకం (ఇప్పుడు టెస్టింగ్‌లో ఉచితం).',
        'hi' => 'एक बार में 1 मिनट तक. एक वीडियो = AI Credits से एक वीडियो का इस्तेमाल (अभी टेस्टिंग में मुफ़्त).',
        _ => askodoxSaid('Up to 1 minute each time. One video = one video use of AI Credits (free while testing).'),
      };

  /// The switch, read once in the background (the sheet never waits for storage).
  static bool? _liveCache;

  static Future<void> _loadLive() async {
    try {
      _liveCache ??= (await SharedPreferences.getInstance()).getBool(askodoxLiveCameraPrefsKey) ?? false;
    } catch (_) {}
  }

  Future<void> _open(BuildContext context) async {
    var live = _liveCache ?? false;
    if (_liveCache == null) _loadLive();
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            for (final c in [...choices, if (live) 'livecam'])
              Expanded(
                child: InkWell(
                  key: ValueKey('askodoxAttachChoice-$c'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.pop(sheet, c),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
                        child: Icon(icon(c), color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                      ),
                      const SizedBox(height: 6),
                      Text(label(c, lang), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    ]),
                  ),
                ),
              ),
          ]),
          SwitchListTile(
            key: const Key('askodoxLiveCameraSwitch'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            value: live,
            title: Text(label('livecam', lang), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(liveCostLine(lang), style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            onChanged: (on) {
              setSheet(() => live = on);
              _liveCache = on;
              SharedPreferences.getInstance().then((p) => p.setBool(askodoxLiveCameraPrefsKey, on)).catchError((_) => false);
            },
          ),
          ]),
        ),
      )),
    );
    if (choice != null) onPick(choice);
  }

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('askodoxAttachButton'),
        tooltip: switch (lang) { 'te' => 'జత చేయండి', 'hi' => 'जोड़ें', _ => askodoxSaid('Attach') },
        onPressed: enabled ? () => _open(context) : null,
        // New look: + on the counter, in its own soft circle.
        style: AskodoxLook.fresh
            ? IconButton.styleFrom(backgroundColor: AskodoxLook.dockRaised, fixedSize: const Size(48, 48))
            : null,
        icon: AskodoxLook.fresh
            ? const Icon(Icons.add_rounded, color: AskodoxLook.dockInk, size: 25)
            : Icon(Icons.add_circle_outline_rounded, color: AskodoxLook.adapt(const Color(0xFF0F5E63)), size: 28),
      );
}
