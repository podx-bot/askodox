import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'buddy_logic.dart';
import 'buddy_store.dart';
import 'buddy_widgets.dart';
import 'pet_videos.dart';

/// Which loop Brownie plays in a pose; every other pose is the quiet one.
String askodoxBrownieLoop(String pose) => switch (pose) {
      'talk' => 'talk',
      'laugh' || 'cheer' || 'eat' => 'laugh',
      _ => 'idle',
    };

String askodoxBrownieFile(String loop) => 'pet-brownie-$loop-v1.mp4';

/// What she does by herself when left alone: asleep at night, asking for food on an empty tummy, else happy.
String askodoxBrownieMood(int hour, int belly, int turn) {
  if (hour >= 22 || hour < 6) return 'sleep';
  if (belly <= 30) return 'hungry';
  return turn.isEven ? 'tail' : 'joy';
}

/// A better talking loop goes on the server under this name and phones take it with no patch (not there = the first one).
const askodoxBrownieBetterTalk = 'pet-brownie-talk-v2.mp4';

/// Clips that were made again (owner 2026-12-18: the food could not be seen, the tickle was not his Brownie's laugh): the
/// new one is asked first, the old one plays when it is not there.
const askodoxBrownieBetter = {'chicken', 'biscuit', 'tickle'};

List<String> askodoxBrownieFiles(String clip) =>
    [if (askodoxBrownieBetter.contains(clip)) 'pet-brownie-$clip-v2.mp4', askodoxBrownieFile(clip)];

/// Brownie, the owner's real dog, as a talking friend (owner 2026-12-17, docs/designs/brownie-talks): quiet while he
/// listens, his mouth moves while he talks, he laughs when touched and really eats ([clip], played once with its sound).
/// Until a loop is here (or with no net) his photo in that pose shows.
class AskodoxBrownieFace extends StatefulWidget {
  const AskodoxBrownieFace({
    super.key,
    this.pose = 'idle',
    this.clip = '',
    this.clipVolume = 1,
    this.clipRepeats = false,
    this.clipMoves = true,
    this.level = 0,
    this.onClipDone,
    this.loops = const ['idle', 'talk', 'laugh'],
  });
  final String pose;
  final String clip;

  /// The clip's own sound: low while she talks over it, so two sounds never fight.
  final double clipVolume;

  /// The clip goes on again and again (singing, a speech, dancing) until the page takes it away.
  final bool clipRepeats;

  /// false = she stands still in the clip (the person's music stopped for a moment).
  final bool clipMoves;

  /// How loud her voice is now (0..1): it opens her mouth.
  final double level;
  final VoidCallback? onClipDone;

  /// The loops this place needs (the picker's small box only needs the quiet one).
  final List<String> loops;

  @override
  State<AskodoxBrownieFace> createState() => _AskodoxBrownieFaceState();
}

class _AskodoxBrownieFaceState extends State<AskodoxBrownieFace> with WidgetsBindingObserver {
  final _loops = <String, VideoPlayerController>{};
  VideoPlayerController? _once;
  Timer? _limit;
  int _turn = 0; // the newest clip wins
  bool _away = false;
  List<Uint8List>? _mouth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadLoops());
    if (widget.clip.isNotEmpty) unawaited(_playOnce());
  }

  @override
  void didUpdateWidget(AskodoxBrownieFace old) {
    super.didUpdateWidget(old);
    if (old.clip != widget.clip) {
      if (widget.clip.isEmpty) {
        _dropOnce();
      } else {
        unawaited(_playOnce());
      }
    }
    if (old.pose != widget.pose || old.clip != widget.clip || old.clipMoves != widget.clipMoves) _runShown();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _away = state != AppLifecycleState.resumed;
    _runShown();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _turn++;
    _limit?.cancel();
    unawaited(_once?.dispose());
    for (final player in _loops.values) {
      unawaited(player.dispose());
    }
    super.dispose();
  }

  Future<VideoPlayerController?> _open(String name, {required bool loop, bool soon = false}) async {
    VideoPlayerController? next;
    try {
      final file = await (soon ? askodoxPetVideoFileSoon(name) : askodoxPetVideoFile(name));
      if (file == null) return null;
      // mixWithOthers: his picture never takes the sound away from his own voice.
      next = VideoPlayerController.file(file, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
      await next.initialize();
      await next.setLooping(loop);
      if (loop) await next.setVolume(0);
      return next;
    } catch (_) {
      await next?.dispose();
      return null;
    }
  }

  Future<void> _loadLoops() async {
    final mouths = widget.loops.contains('talk') ? askodoxBrownieMouths() : null;
    final wanted = [
      for (final loop in widget.loops)
        if (loop != 'talk') (loop, askodoxBrownieFile(loop)),
      if (mouths != null) ...[('talk', askodoxBrownieFile('talk')), ('talk', askodoxBrownieBetterTalk)],
    ];
    for (final (loop, name) in wanted) {
      if (loop == 'talk' && _mouth == null) {
        final mouth = await mouths;
        if (!mounted) return;
        if (mouth != null) setState(() => _mouth = mouth);
      }
      if (loop == 'talk' && _mouth != null) return; // her mouth follows the voice: no loop of random talking
      final player = await _open(name, loop: true);
      if (!mounted) {
        await player?.dispose();
        return;
      }
      if (player == null) continue;
      final old = _loops[loop];
      setState(() => _loops[loop] = player);
      unawaited(old?.dispose());
      _runShown();
    }
  }

  /// Plays the clip once. The page is always told when it is over, also when it never came.
  Future<void> _playOnce() async {
    final turn = ++_turn;
    _limit?.cancel();
    final repeats = widget.clipRepeats;
    _limit = Timer(const Duration(seconds: 12), () => _finished(turn));
    VideoPlayerController? player;
    final names = askodoxBrownieFiles(widget.clip);
    for (final name in names) {
      player = await _open(name, loop: repeats, soon: name != names.last);
      if (player != null || !mounted || turn != _turn) break;
    }
    if (!mounted || turn != _turn) {
      await player?.dispose();
      return;
    }
    if (player == null) {
      _finished(turn);
      return;
    }
    await player.setVolume(repeats ? 0 : widget.clipVolume);
    if (!mounted || turn != _turn) {
      await player.dispose();
      return;
    }
    final old = _once;
    setState(() => _once = player);
    unawaited(old?.dispose());
    final playing = player;
    if (repeats) _limit?.cancel(); // the page ends it
    player.addListener(() {
      final value = playing.value;
      if (value.hasError || (!repeats && value.duration > Duration.zero && value.position >= value.duration)) _finished(turn);
    });
    _runShown();
  }

  void _finished(int turn) {
    if (!mounted || turn != _turn) return;
    _turn++;
    _limit?.cancel();
    widget.onClipDone?.call();
  }

  void _dropOnce() {
    _turn++;
    _limit?.cancel();
    final old = _once;
    _once = null;
    unawaited(old?.dispose());
  }

  /// Only the one on screen runs (small phones).
  void _runShown() {
    final shown = _shown();
    for (final player in [..._loops.values, if (_once != null) _once!]) {
      final moves = widget.clipMoves || !identical(player, _once);
      unawaited(!_away && moves && identical(player, shown) ? player.play() : player.pause());
    }
  }

  VideoPlayerController? _shown() =>
      widget.clip.isNotEmpty && _once != null ? _once : _loops[askodoxBrownieLoop(widget.pose)];

  @override
  Widget build(BuildContext context) {
    final shown = _shown();
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(fit: StackFit.expand, children: [
          AskodoxBuddyFace(animal: askodoxBrownie, pose: widget.pose),
          for (final player in [..._loops.values, if (_once != null) _once!])
            Opacity(
              key: ObjectKey(player),
              opacity: identical(player, shown) && !player.value.hasError ? 1 : 0,
              child: VideoPlayer(player),
            ),
          if (_mouth != null && widget.pose == 'talk' && (widget.clip.isEmpty || _once == null))
            AskodoxBrownieTalking(pictures: _mouth!, level: widget.level),
        ]),
      ),
    );
  }
}

/// Her five mouth pictures and her closed eyes (backend app_files.BROWNIE_FACE); null = not all of them came.
Future<List<Uint8List>?> askodoxBrownieMouths() async {
  final all = await Future.wait([
    for (var step = 0; step < 5; step++) AskodoxBuddyPictures.instance.get('brownie-mouth-$step-v1.webp'),
    AskodoxBuddyPictures.instance.get('brownie-blink-v1.webp'),
  ]);
  if (all.any((one) => one == null)) return null;
  return [for (final one in all) one!];
}

/// Her face while she talks (owner 2026-12-18: "it does not match, the face looks swollen"): one steady face, and the mouth
/// opens as far as the voice is loud. She blinks and breathes a little, so she is never a still photo.
class AskodoxBrownieTalking extends StatefulWidget {
  const AskodoxBrownieTalking({super.key, required this.pictures, required this.level});

  /// 5 mouths (closed .. wide), then the closed eyes.
  final List<Uint8List> pictures;
  final double level;

  @override
  State<AskodoxBrownieTalking> createState() => _AskodoxBrownieTalkingState();
}

class _AskodoxBrownieTalkingState extends State<AskodoxBrownieTalking> with SingleTickerProviderStateMixin {
  late final AnimationController _breath;
  int _mouth = 0;

  @override
  void initState() {
    super.initState();
    _breath = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
    _mouth = askodoxBrownieMouth(widget.level, 0);
  }

  @override
  void didUpdateWidget(AskodoxBrownieTalking old) {
    super.didUpdateWidget(old);
    _mouth = askodoxBrownieMouth(widget.level, _mouth);
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _breath,
        builder: (context, _) {
          final at = _breath.value * 6; // seconds
          final blink = (at > 1.6 && at < 1.75) || (at > 4.4 && at < 4.55);
          return Transform.rotate(
            angle: 0.012 * math.sin(at * math.pi * 2 / 3),
            child: Transform.scale(
              scale: 1.03 + 0.006 * math.sin(at * math.pi * 2 / 2),
              child: Stack(fit: StackFit.expand, children: [
                // All five stay decoded, so a mouth never blinks in late.
                for (var step = 0; step < 5; step++)
                  Opacity(opacity: step == _mouth ? 1 : 0, child: Image.memory(widget.pictures[step], fit: BoxFit.cover, gaplessPlayback: true)),
                Opacity(opacity: blink ? 1 : 0, child: Image.memory(widget.pictures[5], fit: BoxFit.cover, gaplessPlayback: true)),
                SizedBox.shrink(key: Key('askodoxBrownieMouth-$_mouth')),
              ]),
            ),
          );
        },
      );
}
