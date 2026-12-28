import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../camera_one/camera_one_logic.dart' show AskodoxCameraJob;

// WHAT HAPPENED IN THIS VIDEO (owner 2026-12-25: his minute at a chicken and mutton stall got "work going on (kitchen,
// repair, farm…)", because no picture of the video was ever looked at). While the own phone records, small stills are
// kept in memory; at the stop, faces are blurred on the phone and the stills go once to the AI, which says what the
// place is, what happened and when, and which works this spot could watch. The video itself never leaves the phone.

/// The most stills of one video the AI sees (the server refuses more).
const askodoxClipStillsMost = 24;

/// '' = never asked, 'yes' = every recorded video is looked at. One answer for this phone.
const askodoxClipAiPrefs = 'askodox.clip.ai.v1';

/// Stills of the video being recorded: one every [gap] seconds; when [most] are kept, every other one goes and the gap
/// doubles, so a long video costs the same memory and is still covered from start to end.
class AskodoxClipStills {
  AskodoxClipStills({this.gap = 1.25, this.most = 48});
  double gap;
  final int most;
  final List<(int, List<int>)> kept = [];
  double _next = 0;

  bool due(double sec) => sec >= _next;

  /// The picture of [sec] is being made: the next one waits for the gap.
  void asked(double sec) => _next = sec + gap;

  void add(double sec, List<int> jpeg) {
    kept.add((sec.floor(), jpeg));
    if (kept.length < most) return;
    final half = [for (var i = 0; i < kept.length; i += 2) kept[i]];
    kept
      ..clear()
      ..addAll(half);
    gap *= 2;
  }

  /// At most [n], spread evenly, always with the first and the last one.
  List<(int, List<int>)> pick([int n = askodoxClipStillsMost]) {
    if (kept.length <= n) return [...kept];
    return [for (var i = 0; i < n; i++) kept[(i * (kept.length - 1) / (n - 1)).round()]];
  }
}

/// One thing that happened, [at] seconds into the video.
class AskodoxClipMoment {
  const AskodoxClipMoment(this.at, this.te, this.en);
  final int at;
  final String te, en;

  static AskodoxClipMoment? from(Object? raw) {
    if (raw is! Map || raw['at'] is! int) return null;
    return AskodoxClipMoment(raw['at'] as int, '${raw['te'] ?? ''}', '${raw['en'] ?? ''}');
  }
}

/// What the AI said about one video.
class AskodoxClipStory {
  const AskodoxClipStory(
      {this.place = ('', ''),
      this.story = ('', ''),
      this.unclear = ('', ''),
      this.moments = const [],
      this.jobs = const [],
      this.kind = ''});

  /// (Telugu, English)
  final (String, String) place, story, unclear;
  final List<AskodoxClipMoment> moments;
  final List<AskodoxCameraJob> jobs;
  final String kind;

  static String _of((String, String) p, bool te) {
    final (a, b) = te ? p : (p.$2, p.$1);
    return a.isNotEmpty ? a : b;
  }

  String placeOf(bool te) => _of(place, te);
  String storyOf(bool te) => _of(story, te);
  String unclearOf(bool te) => _of(unclear, te);
  static String momentOf(AskodoxClipMoment m, bool te) => _of((m.te, m.en), te);

  /// Null when the AI said nothing (or an old record has no story).
  static AskodoxClipStory? from(Object? raw) {
    if (raw is! Map || raw['read'] == false) return null;
    (String, String) pair(Object? p) => p is Map ? ('${p['te'] ?? ''}'.trim(), '${p['en'] ?? ''}'.trim()) : ('', '');
    final out = AskodoxClipStory(
        place: pair(raw['place']),
        story: pair(raw['story']),
        unclear: pair(raw['unclear']),
        moments: [
          if (raw['moments'] is List)
            for (final m in raw['moments'] as List)
              if (AskodoxClipMoment.from(m) case final x?) x
        ],
        jobs: AskodoxCameraJob.list(raw['jobs']),
        kind: '${raw['kind'] ?? ''}');
    return out.storyOf(true).isEmpty && out.moments.isEmpty ? null : out;
  }

  Map<String, Object?> toJson() {
    Map<String, String> pair((String, String) p) => {'te': p.$1, 'en': p.$2};
    return {
      'place': pair(place),
      'story': pair(story),
      'unclear': pair(unclear),
      'moments': [for (final m in moments) {'at': m.at, 'te': m.te, 'en': m.en}],
      'jobs': [for (final j in jobs) {'key': j.key, 'te': j.te, 'en': j.en, 'runs': j.runs, 'rings': j.rings}],
      'kind': kind,
    };
  }

  /// Said aloud when the look is done; ends with the one question.
  String say(bool te) => [
        for (final s in [placeOf(te), storyOf(te), unclearOf(te)])
          if (s.isNotEmpty) s.endsWith('.') ? s : '$s.',
        askodoxClipAskWords(te, rings: rings),
      ].join(' ');

  bool get rings => jobs.any((j) => j.rings);
}

/// Owner 2026-12-27: after a video ask what he wants, which alert -- only when one of the works really rings his phone.
String askodoxClipAskWords(bool te, {bool rings = false}) => rings
    ? askodoxWords(te, 'ఇక్కడి నుంచి మీకు ఏం కావాలి? ఏ అలర్ట్ కావాలి?', 'What do you want from here? Which alert?')
    : askodoxWords(te, 'ఇక్కడ కెమెరా ఏం గమనించాలి?', 'What should the camera watch here?');

/// The pictures of the moments, on this phone only (the clear ones; the AI got blurred copies).
class AskodoxClipPictures {
  /// Tests put a folder of their own here.
  static Future<Directory> Function() base =
      () async => Directory('${(await getApplicationSupportDirectory()).path}/askodox_clip_moments');

  static Future<File> _file(String clip, int at) async =>
      File('${(await base()).path}/${clip.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}/$at.jpg');

  static Future<void> keep(String clip, Iterable<(int, List<int>)> pictures) async {
    try {
      for (final (at, jpeg) in pictures) {
        final f = await _file(clip, at);
        await f.parent.create(recursive: true);
        await f.writeAsBytes(jpeg);
      }
      // the newest 40 videos keep their pictures
      final all = (await base()).listSync().whereType<Directory>().toList()..sort((a, b) => b.path.compareTo(a.path));
      for (final old in all.skip(40)) {
        await old.delete(recursive: true);
      }
    } catch (_) {}
  }

  static Future<File?> of(String clip, int at) async {
    try {
      final f = await _file(clip, at);
      return await f.exists() ? f : null;
    } catch (_) {
      return null;
    }
  }
}

/// The place, what happened, and the moments as a box of small squares with their times. A tap shows one big.
class AskodoxClipStoryView extends StatefulWidget {
  const AskodoxClipStoryView({super.key, required this.clip, required this.story, required this.te});
  final String clip;
  final AskodoxClipStory story;
  final bool te;

  @override
  State<AskodoxClipStoryView> createState() => _AskodoxClipStoryViewState();
}

class _AskodoxClipStoryViewState extends State<AskodoxClipStoryView> {
  final _pictures = <int, Future<File?>>{};

  Future<File?> _picture(int at) => _pictures.putIfAbsent(at, () => AskodoxClipPictures.of(widget.clip, at));

  static String _clock(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  Widget _image(int at, {int? width}) => FutureBuilder<File?>(
        future: _picture(at),
        builder: (_, s) => s.data == null
            ? Icon(Icons.videocam_rounded, color: AskodoxLook.muted)
            : Image.file(s.data!, fit: BoxFit.cover, cacheWidth: width,
                errorBuilder: (_, __, ___) => Icon(Icons.videocam_rounded, color: AskodoxLook.muted)),
      );

  void _open(AskodoxClipMoment m) => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _image(m.at),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text('${_clock(m.at)}  ${AskodoxClipStory.momentOf(m, widget.te)}',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
              ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final te = widget.te, s = widget.story;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (s.placeOf(te).isNotEmpty)
        Text(s.placeOf(te), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
      if (s.storyOf(te).isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(s.storyOf(te), style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text))),
      if (s.moments.isNotEmpty) ...[
        const SizedBox(height: 10),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 5 : 3,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: .56,
          children: [
            for (final m in s.moments)
              InkWell(
                key: ValueKey('askodoxClipMoment-${m.at}'),
                onTap: () => _open(m),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: ColoredBox(color: AskodoxLook.raised, child: _image(m.at, width: 240)),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(_clock(m.at),
                      maxLines: 1, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                  Expanded(
                    child: Text(AskodoxClipStory.momentOf(m, te),
                        maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.text)),
                  ),
                ]),
              ),
          ],
        ),
      ],
      if (s.unclearOf(te).isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(s.unclearOf(te), style: TextStyle(fontSize: 14, height: 1.4, color: AskodoxLook.warnText))),
    ]);
  }
}
