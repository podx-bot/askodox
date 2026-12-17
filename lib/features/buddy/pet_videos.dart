import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import 'buddy_store.dart';
import 'own_pet.dart';

/// Brownie's real-looking videos (owner 2026-12-17): the owner's own dog eating, walking, at a party, at the vet.
/// Samples for everyone, free. The files come once from `/api/app-files` (backend app_files.PET_VIDEO_FILES) and stay
/// in the app's own folder, so a Shorebird patch carries the feature.
class AskodoxPetVideo {
  const AskodoxPetVideo(this.id, this.emoji, this.te, this.en, this.hi);
  final String id, emoji, te, en, hi;
  String say(String lang) => lang == 'te' ? te : (lang == 'hi' ? hi : en);
  String get file => 'pet-brownie-$id-v1.mp4';
}

const askodoxPetVideos = <AskodoxPetVideo>[
  AskodoxPetVideo('biscuit', '🍪', 'బిస్కెట్', 'Biscuit', 'बिस्कुट'),
  AskodoxPetVideo('milk', '🥛', 'పాలు', 'Milk', 'दूध'),
  AskodoxPetVideo('chicken', '🍗', 'చికెన్', 'Chicken', 'चिकन'),
  AskodoxPetVideo('rice', '🍚', 'అన్నం', 'Rice', 'चावल'),
  AskodoxPetVideo('walk', '🦮', 'వాకింగ్', 'Walk', 'सैर'),
  AskodoxPetVideo('party', '🎂', 'పార్టీ', 'Party', 'पार्टी'),
  AskodoxPetVideo('hospital', '🩺', 'చెకప్', 'Check-up', 'चेकअप'),
  AskodoxPetVideo('vaccine', '💉', 'వ్యాక్సిన్', 'Vaccine', 'टीका'),
];

String _t(String lang, String en, String te, String hi) => lang == 'te' ? te : (lang == 'hi' ? hi : en);

/// The video's file on this phone (fetched once); null = it did not come.
Future<File?> _petVideoFile(AskodoxPetVideo video) async {
  final bytes = await AskodoxBuddyPictures.instance.get(video.file);
  if (bytes == null) return null;
  final kept = File('${(await getApplicationSupportDirectory()).path}/askodox_buddy/${video.file}');
  if (!await kept.exists()) {
    await kept.parent.create(recursive: true);
    await kept.writeAsBytes(bytes, flush: true);
  }
  return kept;
}

/// Brownie in the puppy's place among the friends (owner 2026-12-17: "why separately?"): he moves in the box itself, with no
/// sound; a tap opens all his videos. Until the clip is here the puppy emoji shows.
class AskodoxPetVideosTile extends StatefulWidget {
  const AskodoxPetVideosTile({super.key, required this.lang, this.own = true});
  final String lang;
  final bool own;

  @override
  State<AskodoxPetVideosTile> createState() => _AskodoxPetVideosTileState();
}

class _AskodoxPetVideosTileState extends State<AskodoxPetVideosTile> {
  VideoPlayerController? _player;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    VideoPlayerController? next;
    try {
      final file = await _petVideoFile(askodoxPetVideos.first);
      if (file == null || !mounted) return;
      next = VideoPlayerController.file(file, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
      await next.initialize();
      await next.setVolume(0);
      await next.setLooping(true);
    } catch (_) {
      await next?.dispose();
      return;
    }
    if (!mounted) {
      await next.dispose();
      return;
    }
    setState(() => _player = next);
    await next.play();
  }

  Future<void> _open() async {
    await _player?.pause();
    if (!mounted) return;
    await askodoxShowPetVideos(context, widget.lang, own: widget.own);
    if (mounted) await _player?.play();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return InkWell(
      key: const Key('askodoxPetVideosOpen'),
      borderRadius: BorderRadius.circular(20),
      onTap: () => unawaited(_open()),
      child: Container(
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line, width: 2),
        ),
        padding: const EdgeInsets.all(8),
        child: Column(children: [
          Expanded(
            child: Center(
              child: player == null
                  ? const FittedBox(child: Text('🐶', style: TextStyle(fontSize: 80)))
                  : AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: VideoPlayer(player, key: const Key('askodoxPetVideosTilePlaying')),
                      ),
                    ),
            ),
          ),
          Text(_t(widget.lang, '▶ Brownie', '▶ బ్రౌనీ', '▶ ब्राउनी'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        ]),
      ),
    );
  }
}

/// The strip that opens Brownie's videos, on the page of someone who picked the puppy before Brownie took its place.
class AskodoxPetVideosStrip extends StatelessWidget {
  const AskodoxPetVideosStrip({super.key, required this.lang, this.onOpen, this.own = true});
  final String lang;

  /// The own-pet button is shown (never in Kids mode: it takes photos and may take credits).
  final bool own;

  /// Runs before the sheet opens (the friend stops talking: two voices never play at once).
  final Future<void> Function()? onOpen;

  @override
  Widget build(BuildContext context) => Material(
        color: AskodoxLook.tealTint,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const Key('askodoxPetVideosOpen'),
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
            await onOpen?.call();
            if (context.mounted) await askodoxShowPetVideos(context, lang, own: own);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Text(
              _t(lang, '🐶 Watch Brownie\'s videos', '🐶 బ్రౌనీ వీడియోలు చూడు', '🐶 ब्राउनी के वीडियो देखो'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text),
            ),
          ),
        ),
      );
}

Future<void> askodoxShowPetVideos(BuildContext context, String lang, {bool own = true}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AskodoxLook.bg,
      builder: (_) => AskodoxPetVideosSheet(lang: lang, own: own),
    );

class AskodoxPetVideosSheet extends StatefulWidget {
  const AskodoxPetVideosSheet({super.key, required this.lang, this.own = true});
  final String lang;
  final bool own;

  @override
  State<AskodoxPetVideosSheet> createState() => _AskodoxPetVideosSheetState();
}

class _AskodoxPetVideosSheetState extends State<AskodoxPetVideosSheet> {
  VideoPlayerController? _player;
  AskodoxPetVideo? _picked;
  bool _failed = false;
  int _turn = 0; // the newest tap wins: a slow earlier video never replaces it

  @override
  void initState() {
    super.initState();
    unawaited(_play(askodoxPetVideos.first)); // something moves at once, nothing to find first
  }

  @override
  void dispose() {
    _turn++;
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _play(AskodoxPetVideo video) async {
    final turn = ++_turn;
    final old = _player;
    setState(() {
      _player = null;
      _picked = video;
      _failed = false;
    });
    await old?.dispose();
    VideoPlayerController? next;
    try {
      final file = await _petVideoFile(video);
      if (file != null) {
        next = VideoPlayerController.file(file);
        await next.initialize();
        await next.setLooping(true);
      }
    } catch (_) {
      await next?.dispose();
      next = null;
    }
    if (!mounted || turn != _turn) {
      await next?.dispose();
      return;
    }
    setState(() {
      _player = next;
      _failed = next == null;
    });
    await next?.play();
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.lang;
    final player = _player;
    final String hint = _failed
        ? _t(lang, 'The video did not come. Check the net and tap again.', 'వీడియో రాలేదు. నెట్ చూసి మళ్ళీ నొక్కండి.',
            'वीडियो नहीं आया। नेट देखकर फिर दबाइए।')
        : _t(lang, 'Tap one below', 'కింద ఒకటి నొక్కండి', 'नीचे एक दबाइए');
    return SingleChildScrollView(
      key: const Key('askodoxPetVideosSheet'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_t(lang, 'Brownie', 'బ్రౌనీ', 'ब्राउनी'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: ColoredBox(
                color: AskodoxLook.cardA,
                child: player != null
                    ? VideoPlayer(player, key: const Key('askodoxPetVideoPlaying'))
                    : Center(
                        child: _picked != null && !_failed
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(hint,
                                    key: const Key('askodoxPetVideosHint'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 17, color: AskodoxLook.text)),
                              ),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
          for (final video in askodoxPetVideos)
            ActionChip(
              key: Key('askodoxPetVideo-${video.id}'),
              backgroundColor: _picked == video ? AskodoxLook.tealTint : AskodoxLook.cardA,
              label: Text('${video.emoji} ${video.say(lang)}', style: const TextStyle(fontSize: 16)),
              onPressed: () => unawaited(_play(video)),
            ),
        ]),
        const SizedBox(height: 12),
        Text(
          _t(lang, 'Videos made by AI from Brownie\'s photo.', 'బ్రౌనీ ఫోటోతో AI చేసిన వీడియోలు.', 'ब्राउनी की फोटो से AI ने बनाए वीडियो।'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AskodoxLook.muted),
        ),
        if (widget.own) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 56,
            width: double.infinity,
            child: FilledButton(
              key: const Key('askodoxPetVideosOwn'),
              onPressed: () async {
                await _player?.pause();
                if (context.mounted) await askodoxShowOwnPet(context, lang);
              },
              child: Text(_t(lang, 'Make it with my own pet', 'నా పెట్ ఫోటోతో చేయి', 'मेरे पेट की फोटो से बनाओ'), textAlign: TextAlign.center),
            ),
          ),
        ],
      ]),
    );
  }
}
