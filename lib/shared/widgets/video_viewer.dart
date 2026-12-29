import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import 'icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// A picture-story video (`/api/in-app/explain/TOKEN/video`) played INSIDE the app (owner 2026-12-04: the link
/// opened a server page in the browser and said "expired"). Other links keep opening outside.
bool askodoxIsStoryVideo(Uri uri) =>
    uri.scheme == 'https' && RegExp(r'/api/in-app/explain/[0-9a-f]{32}/video$').hasMatch(uri.path);

Future<void> askodoxOpenVideo(BuildContext context, Uri uri, {String title = ''}) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
    builder: (context) => AskodoxVideoViewer(uri: uri, title: title),
  ));
}

class AskodoxVideoViewer extends StatefulWidget {
  const AskodoxVideoViewer({super.key, required this.uri, this.title = ''});

  final Uri uri;
  final String title;

  @override
  State<AskodoxVideoViewer> createState() => _AskodoxVideoViewerState();
}

class _AskodoxVideoViewerState extends State<AskodoxVideoViewer> {
  VideoPlayerController? _video;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final video = VideoPlayerController.networkUrl(widget.uri);
    _video = video;
    try {
      await video.initialize().timeout(const Duration(seconds: 90));
      if (!mounted) return;
      video.addListener(_tick);
      await video.play();
      setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _video?.removeListener(_tick);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final video = _video;
    final ready = video != null && video.value.isInitialized;
    return Scaffold(
      key: const Key('askodoxVideoViewer'),
      backgroundColor: AskodoxLook.camBg,
      appBar: AskodoxAppBar(
        backgroundColor: AskodoxLook.camBg,
        foregroundColor: AskodoxLook.camText,
        titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(widget.title.isEmpty ? (askodoxWords(te, 'వీడియో', 'Video')) : widget.title),
        actions: [
          IconButton(
            tooltip: askodoxWords(te, 'సేవ్ / షేర్', 'Save / share'),
            icon: const Icon(Icons.download_rounded),
            onPressed: () => launchUrl(widget.uri, mode: LaunchMode.externalApplication),
          ),
        ],
      ),
      body: Center(
        child: _failed
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  askodoxWords(te, 'వీడియో ఇప్పుడు రాలేదు. కొంచెం సేపు తర్వాత మళ్ళీ నొక్కండి.', 'The video did not come just now. Please tap again in a little while.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AskodoxLook.camText, fontSize: 16),
                ),
              )
            : !ready
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(color: AskodoxLook.camText),
                    const SizedBox(height: 16),
                    Text(askodoxWords(te, 'వీడియో తయారవుతోంది…', 'Making the video…'),
                        style: const TextStyle(color: AskodoxLook.camMuted, fontSize: 15)),
                  ])
                : GestureDetector(
                    onTap: () => video.value.isPlaying ? video.pause() : video.play(),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      AspectRatio(aspectRatio: video.value.aspectRatio, child: VideoPlayer(video)),
                      VideoProgressIndicator(video, allowScrubbing: true),
                      IconButton(tooltip: askodoxIconTip(Icons.pause_circle_rounded), 
                        key: const Key('askodoxVideoViewerPlay'),
                        iconSize: 48,
                        color: AskodoxLook.camText,
                        icon: Icon(video.value.isPlaying ? Icons.pause_circle_rounded : Icons.play_circle_rounded),
                        onPressed: () => video.value.isPlaying ? video.pause() : video.play(),
                      ),
                    ]),
                  ),
      ),
    );
  }
}
