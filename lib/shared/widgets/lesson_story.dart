import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../features/guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'picture_viewer.dart';

/// One slide of a picture story: a big picture sign, a short title, one sentence.
class AskodoxStorySlide {
  const AskodoxStorySlide({required this.picture, required this.title, required this.caption});
  final String picture;
  final String title;
  final String caption;
}

/// '@@ 🏭 | Factory & packing | Rice, spices and medicines are packed in factories.' -> a slide; null otherwise.
AskodoxStorySlide? askodoxStorySlideOf(String line) {
  final m = RegExp(r'^\s*@@\s*(.+)$').firstMatch(line);
  if (m == null) return null;
  final parts = m.group(1)!.split('|').map((e) => e.trim()).toList();
  if (parts.length < 2) return null;
  final picture = parts.length >= 3 ? parts[0] : '';
  final title = parts.length >= 3 ? parts[1] : parts[0];
  final caption = parts.length >= 3 ? parts.sublist(2).join(' ') : parts[1];
  if (caption.isEmpty) return null;
  return AskodoxStorySlide(picture: picture.characters.take(4).toString(), title: title, caption: caption);
}

/// Explainer engine (owner 2026-12-03): the server draws a picture per story slide (the scene with its part lit,
/// or the step on the person's own photo) and sends them as `story_pictures` [{caption, url}]. They are kept here by
/// caption, so any story on screen finds its pictures without the chat passing them around. Bounded.
final Map<String, String> _storyPictures = {};

/// Keeps the server's slide pictures (only https / http links).
void askodoxRememberStoryPictures(Object? raw) {
  if (raw is! List) return;
  for (final item in raw) {
    if (item is! Map) continue;
    final caption = '${item['caption'] ?? ''}'.trim();
    final url = '${item['url'] ?? ''}'.trim();
    if (caption.isEmpty || !(url.startsWith('https://') || url.startsWith('http://'))) continue;
    _storyPictures.remove(caption);
    _storyPictures[caption] = url;
  }
  while (_storyPictures.length > 200) {
    _storyPictures.remove(_storyPictures.keys.first);
  }
}

/// The picture the server drew for this slide's caption, if any.
String? askodoxStoryPictureFor(String caption) => _storyPictures[caption.trim()];

/// The language code for the voice from the letters of [text] (owner 2026-12-01: one story, any language).
String askodoxStoryVoiceLanguage(String text) {
  const scripts = <String, (int, int)>{
    'te': (0x0C00, 0x0C7F), 'hi': (0x0900, 0x097F), 'ta': (0x0B80, 0x0BFF), 'kn': (0x0C80, 0x0CFF),
    'ml': (0x0D00, 0x0D7F), 'bn': (0x0980, 0x09FF), 'gu': (0x0A80, 0x0AFF), 'pa': (0x0A00, 0x0A7F),
    'or': (0x0B00, 0x0B7F),
  };
  for (final rune in text.runes) {
    for (final e in scripts.entries) {
      if (rune >= e.value.$1 && rune <= e.value.$2) return e.key;
    }
  }
  return 'en';
}

/// How long one slide stays while its sentence is spoken.
Duration askodoxStorySlideTime(String caption) => Duration(milliseconds: 1400 + caption.length * 75);

// Slide backgrounds: the look's own tints (teal, saffron, green over cream), one per slide in turn.
List<Color> get _tints => [
  AskodoxLook.accentText.withValues(alpha: .12),
  AskodoxLook.accent.withValues(alpha: .16),
  AskodoxLook.good.withValues(alpha: .12),
  AskodoxLook.raised,
];

/// A picture story drawn by the app (owner 2026-12-01, like an explainer video but as pictures + voice -- no video
/// cost): slides with a big picture sign, a title tag and a caption; Play speaks each caption and moves on by itself.
class AskodoxLessonStory extends ConsumerStatefulWidget {
  const AskodoxLessonStory(this.slides, {super.key, required this.style});
  final List<AskodoxStorySlide> slides;
  final TextStyle style;

  @override
  ConsumerState<AskodoxLessonStory> createState() => _AskodoxLessonStoryState();
}

class _AskodoxLessonStoryState extends ConsumerState<AskodoxLessonStory> {
  final _pages = PageController();
  int _at = 0;
  bool _playing = false;
  int _run = 0;

  @override
  void dispose() {
    _run++;
    _pages.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    if (_playing) {
      setState(() => _playing = false);
      _run++;
      return;
    }
    final run = ++_run;
    setState(() => _playing = true);
    for (var i = _at == widget.slides.length - 1 ? 0 : _at; i < widget.slides.length; i++) {
      if (!mounted || run != _run) return;
      if (i != _at) {
        await _pages.animateToPage(i, duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
      }
      final caption = widget.slides[i].caption;
      unawaited(ref.read(askodoxGuideSpeakerProvider)(caption, askodoxStoryVoiceLanguage(caption)).catchError((_) {}));
      await Future<void>.delayed(askodoxStorySlideTime(caption));
    }
    if (mounted && run == _run) setState(() => _playing = false);
  }

  @override
  Widget build(BuildContext context) {
    final slides = widget.slides;
    return Column(key: const Key('askodoxLessonStory'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Owner 2026-12-04: a BIG picture with the story sentence under it (taller slide than the old 4:3).
      AspectRatio(
        aspectRatio: 4 / 5,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: PageView.builder(
            controller: _pages,
            itemCount: slides.length,
            onPageChanged: (i) => setState(() => _at = i),
            itemBuilder: (context, i) => _slide(slides[i], i),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        FilledButton.icon(
          key: const Key('askodoxLessonStoryPlay'),
          style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accentText, foregroundColor: AskodoxLook.inkOn(AskodoxLook.accentText), minimumSize: const Size(0, 40)),
          onPressed: _play,
          icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          label: Text('${_at + 1} / ${slides.length}'),
        ),
        const Spacer(),
        for (var i = 0; i < slides.length; i++)
          Container(
            width: i == _at ? 16 : 7,
            height: 7,
            margin: const EdgeInsets.only(left: 4),
            decoration: BoxDecoration(
              color: i == _at ? AskodoxLook.accentText : AskodoxLook.line,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ]),
    ]);
  }

  Widget _slide(AskodoxStorySlide s, int i) => Container(
        color: _tints[i % _tints.length],
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(8)),
            child: Text(s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: widget.style.copyWith(color: AskodoxLook.sheet, fontWeight: FontWeight.w800, fontSize: 13)),
          ),
          Expanded(
            child: switch (askodoxStoryPictureFor(s.caption)) {
              // Owner 2026-12-04: the picture fills the slide's width and a tap opens it full screen to zoom.
              final url? => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: GestureDetector(
                    key: ValueKey('askodoxStoryPictureTap-$i'),
                    onTap: () => askodoxOpenPicture(context, url, title: s.title),
                    child: SizedBox(
                      width: double.infinity,
                      child: Stack(fit: StackFit.expand, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.network(url,
                              key: ValueKey('askodoxStoryPicture-$i'),
                              fit: BoxFit.contain,
                              semanticLabel: s.title,
                              errorBuilder: (context, error, stack) => Center(
                                    child: FittedBox(
                                      child: Text(s.picture.isEmpty ? '${i + 1}' : s.picture,
                                          style: const TextStyle(fontSize: 72)),
                                    ),
                                  )),
                        ),
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: CircleAvatar(
                            radius: 15,
                            backgroundColor: AskodoxLook.sheet70,
                            child: Icon(Icons.zoom_in_rounded, size: 18, color: AskodoxLook.accentText),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              _ => Center(
                  child: FittedBox(
                    child: Text(s.picture.isEmpty ? '${i + 1}' : s.picture, style: const TextStyle(fontSize: 72)),
                  ),
                ),
            },
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(12)),
            child: Text(s.caption,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: widget.style.copyWith(fontWeight: FontWeight.w700, fontSize: 17, height: 1.45)),
          ),
        ]),
      );
}
