import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../native_video/native_video.dart';
import 'creator_library.dart';
import '../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/talk_lines.dart';
import '../../core/i18n/app_words.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Puts [clip] in the person's ASKODOX account: first a private draft (only they see it), with [post] it is sent to
/// staff review (a draft already up is submitted, never uploaded twice). Null = done, else the server's reason.
Future<String?> askodoxCreatorUpload(NativeVideoRepository repo, AskodoxCreatorLibrary library, AskodoxCreatorClip clip,
    {bool post = false, void Function(AskodoxCreatorClip clip)? onMarked}) async {
  var current = clip;
  if (!current.file.existsSync()) return 'missing';
  if (!current.uploaded) {
    final List<int> bytes;
    try {
      bytes = await current.file.readAsBytes();
    } catch (_) {
      return 'missing';
    }
    final error = await repo.upload(bytes: bytes, fileName: 'askodox-creator.mp4', title: current.title, submit: post);
    if (error != null) return error;
    current = await library.mark(current, uploaded: true, posted: post);
    onMarked?.call(current);
    return null;
  }
  if (post && !current.posted) {
    final mine = await repo.mine();
    final found = mine.where((v) => v.title == current.title).toList();
    if (found.isEmpty) return 'not_found';
    if (!await repo.act(found.first.id, 'submit')) return 'submit_failed';
    current = await library.mark(current, posted: true);
    onMarked?.call(current);
  }
  return null;
}

/// The person's words for an upload problem.
String askodoxCreatorUploadProblem(String error, String lang) {
  final te = lang == 'te', hi = lang == 'hi';
  final low = error.toLowerCase();
  if (low.contains('up to') || low.contains('413') || low.contains('too large')) {
    return te
        ? 'వీడియో పెద్దది, ASKODOX ఖాతాలోకి వెళ్ళలేదు. ఈ ఫోన్‌లో ASKODOX లోపల ఉంది. చిన్న వీడియోలుగా తీయండి.'
        : (hi
            ? 'वीडियो बड़ा है, ASKODOX खाते में नहीं गया. इस फ़ोन पर ASKODOX के अंदर है. छोटे वीडियो बनाइए.'
            : askodoxWordsFor('The video is too big for your ASKODOX account. It is kept inside ASKODOX on this phone. Record shorter parts.'));
  }
  if (low.contains('switched off')) {
    return te ? 'ASKODOX లో వీడియోలు ఇప్పుడు తీసుకోవట్లేదు. ఈ ఫోన్‌లో ASKODOX లోపల ఉంది.' : askodoxWordsFor('Video upload is off right now. It is kept inside ASKODOX on this phone.');
  }
  return te
      ? askodoxTalk('ASKODOX ఖాతాలోకి ఇప్పుడు వెళ్ళలేదు (నెట్ చూడండి). ఈ ఫోన్ లో ASKODOX లోపల ఉంది, "మళ్ళీ" నొక్కండి.')
      : (hi
          ? 'अभी ASKODOX खाते में नहीं गया (नेट देखिए). इस फ़ोन पर ASKODOX के अंदर है, "फिर से" दबाइए.'
          : askodoxWordsFor('Could not reach your ASKODOX account now (check the internet). It is kept inside ASKODOX on this phone; tap "Try again".'));
}

/// Shares a kept video (the share sheet reads only the app's cache, so a copy goes there first).
Future<void> askodoxShareCreatorVideo(String path, bool te) async {
  try {
    final tmp = await getTemporaryDirectory();
    final copy = await File(path).copy('${tmp.path}/askodox-video-${DateTime.now().millisecondsSinceEpoch}.mp4');
    await _device.invokeMethod<bool>('shareFile', {
      'path': copy.path,
      'mime': 'video/mp4',
      'title': te ? 'వీడియో షేర్' : askodoxWordsFor('Share video'),
    });
  } catch (_) {}
}

/// "My videos": the Creator Camera takes kept inside ASKODOX on this phone, newest first -- play, put in the account /
/// post for review, share, delete from the phone.
Future<void> askodoxOpenCreatorVideos(BuildContext context, {required bool te}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AskodoxLook.camBg,
      builder: (_) => FractionallySizedBox(heightFactor: 0.88, child: _CreatorVideos(te: te)),
    );

class _CreatorVideos extends ConsumerStatefulWidget {
  const _CreatorVideos({required this.te});
  final bool te;

  @override
  ConsumerState<_CreatorVideos> createState() => _CreatorVideosState();
}

class _CreatorVideosState extends ConsumerState<_CreatorVideos> {
  late final _library = AskodoxCreatorLibrary(account: ref.read(authSessionProvider).user?.id);
  List<AskodoxCreatorClip>? _clips;
  final Set<String> _busy = {};
  final Map<String, String> _notes = {};

  bool get te => widget.te;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<AskodoxCreatorClip> clips;
    try {
      clips = await _library.list();
    } catch (_) {
      clips = const [];
    }
    if (mounted) setState(() => _clips = clips);
  }

  Future<void> _send(AskodoxCreatorClip clip, {required bool post}) async {
    if (ref.read(authSessionProvider).user == null) {
      setState(() => _notes[clip.path] = te ? 'సైన్ ఇన్ చేసాక వెళ్తుంది.' : askodoxWordsFor('Sign in first.'));
      return;
    }
    setState(() => _busy.add(clip.path));
    final error = await askodoxCreatorUpload(ref.read(nativeVideoRepositoryProvider), _library, clip, post: post);
    if (!mounted) return;
    setState(() {
      _busy.remove(clip.path);
      _notes[clip.path] = error == null
          ? (post ? (te ? 'రివ్యూకి పంపాను ✓' : askodoxWordsFor('Sent for review ✓')) : (te ? 'ఖాతాలోకి వెళ్ళింది ✓' : askodoxWordsFor('In your account ✓')))
          : askodoxCreatorUploadProblem(error, te ? 'te' : 'en');
    });
    await _load();
  }

  Future<void> _delete(AskodoxCreatorClip clip) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(te
            ? 'ఈ వీడియో ఈ ఫోన్ నుంచి తీసేయనా?${clip.uploaded ? ' మీ ASKODOX ఖాతాలో ఉన్న కాపీ అలాగే ఉంటుంది.' : ''}'
            : askodoxFill('Remove this video from this phone?{0}', [clip.uploaded ? askodoxWordsFor(' The copy in your ASKODOX account stays.') : ''])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(te ? 'వద్దు' : askodoxWordsFor('No'))),
          FilledButton(style: askodoxDangerStyle(), onPressed: () => Navigator.pop(c, true), child: Text(te ? 'తీసేయి' : askodoxWordsFor('Remove'))),
        ],
      ),
    );
    if (ok != true) return;
    await _library.remove(clip);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final clips = _clips;
    return SafeArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
          child: Row(children: [
            Expanded(
              child: Text(te ? 'నా వీడియోలు (ASKODOX లోపల)' : askodoxWordsFor('My videos (inside ASKODOX)'),
                  style: const TextStyle(color: AskodoxLook.camText, fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            IconButton(tooltip: askodoxIconTip(Icons.close_rounded), 
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded, color: AskodoxLook.camText)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
              te
                  ? 'ఫోన్ గ్యాలరీలో ఉండవు. మీ ASKODOX ఖాతాలో మీకు మాత్రమే కనిపిస్తాయి; "పోస్ట్" చేస్తే స్టాఫ్ చూసాక అందరికీ.'
                  : askodoxWordsFor('Not in the phone gallery. In your ASKODOX account only you see them; "Post" = others see it after staff review.'),
              style: const TextStyle(color: AskodoxLook.camMuted, fontSize: 13)),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: clips == null
              ? const AskodoxPageLoading()
              : clips.isEmpty
                  ? Center(
                      child: Text(te ? 'ఇంకా వీడియోలు లేవు' : askodoxWordsFor('No videos yet'),
                          style: const TextStyle(color: AskodoxLook.camMuted, fontSize: 15)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      itemCount: clips.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, i) => _row(clips[i]),
                    ),
        ),
      ]),
    );
  }

  Widget _row(AskodoxCreatorClip clip) {
    final busy = _busy.contains(clip.path);
    final state = clip.posted
        ? (te ? 'రివ్యూకి పంపారు' : askodoxWordsFor('Sent for review'))
        : (clip.uploaded ? (te ? 'మీ ఖాతాలో ఉంది' : askodoxWordsFor('In your account')) : (te ? 'ఈ ఫోన్‌లో మాత్రమే' : askodoxWordsFor('On this phone only')));
    return Container(
      key: Key('askodoxCreatorVideo-${clip.at.millisecondsSinceEpoch}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AskodoxLook.camGlass, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconButton(tooltip: askodoxIconTip(Icons.play_circle_fill_rounded), 
            onPressed: () => _play(clip),
            iconSize: 34,
            icon: const Icon(Icons.play_circle_fill_rounded, color: AskodoxLook.camText),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(clip.title.replaceFirst('Creator video ', ''),
                  style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800, fontSize: 15)),
              Text('${askodoxMegabytes(clip.bytes)} · $state',
                  style: const TextStyle(color: AskodoxLook.camSoft, fontSize: 13)),
            ]),
          ),
          if (busy) const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (_notes[clip.path] != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 8),
            child: Text(_notes[clip.path]!, style: const TextStyle(color: AskodoxLook.camSoft, fontSize: 13)),
          ),
        Wrap(spacing: 6, children: [
          if (!clip.uploaded)
            TextButton(
                onPressed: busy ? null : () => _send(clip, post: false),
                child: Text(te ? 'ఖాతాలోకి పంపు' : askodoxWordsFor('Put in my account'))),
          if (!clip.posted)
            TextButton(
                onPressed: busy ? null : () => _send(clip, post: true),
                child: Text(te ? 'ASKODOX లో పోస్ట్' : askodoxWordsFor('Post in ASKODOX'))),
          TextButton(
              onPressed: () => askodoxShareCreatorVideo(clip.path, te), child: Text(te ? 'షేర్' : askodoxWordsFor('Share'))),
          TextButton(onPressed: () => _delete(clip), child: Text(te ? 'తీసేయి' : askodoxWordsFor('Remove'))),
        ]),
      ]),
    );
  }

  Future<void> _play(AskodoxCreatorClip clip) => showDialog<void>(
        context: context,
        builder: (_) => Dialog(backgroundColor: AskodoxLook.camBg, child: _Player(path: clip.path)),
      );
}

class _Player extends StatefulWidget {
  const _Player({required this.path});
  final String path;

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  late final VideoPlayerController _c = VideoPlayerController.file(File(widget.path));

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await _c.initialize();
      if (!mounted) return;
      setState(() {});
      await _c.play();
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_c.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: _c.value.isInitialized ? math.max(0.3, _c.value.aspectRatio) : 9 / 16,
        child: _c.value.isInitialized ? VideoPlayer(_c) : const Center(child: CircularProgressIndicator()),
      );
}
