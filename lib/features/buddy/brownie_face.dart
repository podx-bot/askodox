import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'buddy_logic.dart';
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

/// Brownie, the owner's real dog, as a talking friend (owner 2026-12-17, docs/designs/brownie-talks): quiet while he
/// listens, his mouth moves while he talks, he laughs when touched and really eats ([clip], played once with its sound).
/// Until a loop is here (or with no net) his photo in that pose shows.
class AskodoxBrownieFace extends StatefulWidget {
  const AskodoxBrownieFace({super.key, this.pose = 'idle', this.clip = '', this.clipVolume = 1, this.onClipDone, this.loops = const ['idle', 'talk', 'laugh']});
  final String pose;
  final String clip;

  /// The clip's own sound: low while she talks over it, so two sounds never fight.
  final double clipVolume;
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
    if (old.pose != widget.pose || old.clip != widget.clip) _runShown();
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

  Future<VideoPlayerController?> _open(String name, {required bool loop}) async {
    VideoPlayerController? next;
    try {
      final file = await askodoxPetVideoFile(name);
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
    final wanted = [
      for (final loop in widget.loops) (loop, askodoxBrownieFile(loop)),
      if (widget.loops.contains('talk')) ('talk', askodoxBrownieBetterTalk), // last: never holds the others up
    ];
    for (final (loop, name) in wanted) {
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
    _limit = Timer(const Duration(seconds: 12), () => _finished(turn));
    final player = await _open(askodoxBrownieFile(widget.clip), loop: false);
    if (!mounted || turn != _turn) {
      await player?.dispose();
      return;
    }
    if (player == null) {
      _finished(turn);
      return;
    }
    await player.setVolume(widget.clipVolume);
    if (!mounted || turn != _turn) {
      await player.dispose();
      return;
    }
    final old = _once;
    setState(() => _once = player);
    unawaited(old?.dispose());
    player.addListener(() {
      final value = player.value;
      if (value.hasError || (value.duration > Duration.zero && value.position >= value.duration)) _finished(turn);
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
      unawaited(!_away && identical(player, shown) ? player.play() : player.pause());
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
        ]),
      ),
    );
  }
}
