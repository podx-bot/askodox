import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'eyes_clips.dart';
import 'eyes_recorder.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../shared/widgets/teach_card.dart';

/// Plays back the main phone's own recording, like a DVR. Two views: EVENTS (owner 2026-12-22: each change saved as a
/// short clip, 10 s before + 10 s after, with what happened) and HOURS (pick a camera and an hour, play 1x / 4x / 16x
/// or drag to a moment). Everything is read from this phone; nothing is fetched from anywhere.
class AskodoxEyesRecordingsScreen extends StatefulWidget {
  const AskodoxEyesRecordingsScreen({super.key, required this.names, this.dir, this.clipDir, this.open});

  /// Camera number -> name to show.
  final Map<int, String> names;

  /// For tests; the phone's recording / clip folders otherwise.
  final Directory? dir, clipDir;

  /// The moment tapped on the camera page: it is shown first.
  final AskodoxEyesClip? open;

  @override
  State<AskodoxEyesRecordingsScreen> createState() => _AskodoxEyesRecordingsScreenState();
}

/// When each recorded picture was taken: hour pictures are named HHMMSS inside their day folder.
DateTime askodoxEyesRecFileTime(String day, File f) {
  final name = f.uri.pathSegments.last.replaceAll('.jpg', '');
  final d = DateTime.tryParse(day) ?? DateTime(2000);
  if (name.length != 6) return d;
  return DateTime(d.year, d.month, d.day, int.tryParse(name.substring(0, 2)) ?? 0, int.tryParse(name.substring(2, 4)) ?? 0,
      int.tryParse(name.substring(4, 6)) ?? 0);
}

/// How long to show a picture before the next one at [speed]x: their real gap (1 s while moving, 2 s quiet), kept
/// between 60 ms and 2 s so a long quiet gap does not stall the playback.
Duration askodoxEyesPlayGap(DateTime a, DateTime b, int speed) {
  final ms = (b.difference(a).inMilliseconds / speed).round();
  return Duration(milliseconds: ms.clamp(60, 2000));
}

class _AskodoxEyesRecordingsScreenState extends State<AskodoxEyesRecordingsScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  Directory? _dir, _clipDir;
  List<AskodoxEyesRecHour> _hours = const [];
  List<AskodoxEyesClip> _clips = const [];
  bool _events = true;
  int? _cam;
  AskodoxEyesRecHour? _hour;
  AskodoxEyesClip? _clip;
  // the pictures being shown (an hour or a clip) with their times
  List<(DateTime, File)> _frames = const [];
  int _at = 0, _speed = 4;
  bool _loading = true, _playing = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final dir = _dir = widget.dir ?? await askodoxEyesRecordDir();
    Directory? clipDir;
    try {
      clipDir = _clipDir = widget.clipDir ?? await askodoxEyesClipDir();
    } catch (_) {}
    final hours = await AskodoxEyesRecorder.hours(dir);
    final clips = clipDir == null ? const <AskodoxEyesClip>[] : await AskodoxEyesClipStore.list(clipDir);
    if (!mounted) return;
    setState(() {
      _hours = hours;
      _clips = clips;
      _events = clips.isNotEmpty;
      _cam = hours.isEmpty ? null : hours.first.cam;
      _loading = false;
    });
    if (_events) {
      final want = widget.open;
      await _openClip(clips.firstWhere((c) => want != null && c.cam == want.cam && c.day == want.day && c.id == want.id,
          orElse: () => clips.first));
    } else if (hours.isNotEmpty) {
      await _open(hours.first);
    }
  }

  Future<void> _open(AskodoxEyesRecHour h, {DateTime? at}) async {
    _pause();
    final files = await AskodoxEyesRecorder.frames(_dir!, h);
    if (!mounted) return;
    final frames = [for (final f in files) (askodoxEyesRecFileTime(h.day, f), f)];
    var i = 0;
    if (at != null) {
      i = frames.indexWhere((f) => !f.$1.isBefore(at));
      if (i < 0) i = frames.isEmpty ? 0 : frames.length - 1;
    }
    setState(() {
      _events = false;
      _hour = h;
      _clip = null;
      _cam = h.cam;
      _frames = frames;
      _at = i;
    });
  }

  Future<void> _openClip(AskodoxEyesClip c) async {
    _pause();
    final dir = _clipDir;
    final frames = dir == null ? const <(DateTime, File)>[] : await AskodoxEyesClipStore.frames(dir, c);
    if (!mounted) return;
    setState(() {
      _events = true;
      _clip = c;
      _hour = null;
      _frames = frames;
      _at = 0;
    });
  }

  /// From a clip: the hour recording of that camera, at 10 s before the clip's first movement.
  Future<void> _around(AskodoxEyesClip c) async {
    final at = c.start.subtract(askodoxEyesClipBefore);
    final day = askodoxEyesRecDay(at), hour = at.hour.toString().padLeft(2, '0');
    final h = _hours.where((x) => x.cam == c.cam && x.day == day && x.hour == hour).firstOrNull ??
        _hours.where((x) => x.cam == c.cam).firstOrNull;
    if (h != null) await _open(h, at: at);
  }

  void _step() {
    if (!mounted || !_playing) return;
    if (_at + 1 >= _frames.length) {
      _pause();
      return;
    }
    final gap = askodoxEyesPlayGap(_frames[_at].$1, _frames[_at + 1].$1, _speed);
    _timer = Timer(gap, () {
      if (!mounted) return;
      setState(() => _at++);
      _step();
    });
  }

  void _play() {
    _timer?.cancel();
    if (_at + 1 >= _frames.length) _at = 0;
    setState(() => _playing = true);
    _step();
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
    if (mounted) setState(() => _playing = false);
  }

  String _name(int cam) => widget.names[cam] ?? (_te ? 'కెమెరా $cam' : askodoxFill('Camera {0}', [cam]));

  String _clock(DateTime t, {bool seconds = true}) {
    String two(int n) => n.toString().padLeft(2, '0');
    return seconds ? '${two(t.hour)}:${two(t.minute)}:${two(t.second)}' : '${two(t.hour)}:${two(t.minute)}';
  }

  Widget _player(bool te) {
    final frame = _frames.isEmpty ? null : _frames[_at.clamp(0, _frames.length - 1)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (frame != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.file(frame.$2, key: const ValueKey('askodoxEyesRecFrame'), gaplessPlayback: true),
        ),
      if (frame != null)
        Text('${askodoxEyesRecDay(frame.$1)}  ${_clock(frame.$1)}', style: TextStyle(color: AskodoxLook.muted)),
      if (_frames.length > 1)
        Slider(
          key: const ValueKey('askodoxEyesRecSlider'),
          value: _at.toDouble().clamp(0, (_frames.length - 1).toDouble()),
          max: (_frames.length - 1).toDouble(),
          onChanged: (v) {
            _pause();
            setState(() => _at = v.round());
          },
        ),
      Row(children: [
        IconButton.filled(
          key: const ValueKey('askodoxEyesRecPlay'),
          tooltip: _playing ? (askodoxWords(te, 'పాజ్', 'Pause')) : (te ? 'Play' : 'Play'), // owner 2026-12-20: no ఆపు
          onPressed: _frames.length < 2 ? null : (_playing ? _pause : _play),
          icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
        ),
        const SizedBox(width: 8),
        for (final sp in const [1, 4, 16])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: ValueKey('askodoxEyesRecSpeed-$sp'),
              label: Text('${sp}x'),
              selected: _speed == sp,
              onSelected: (_) {
                setState(() => _speed = sp);
                if (_playing) _play();
              },
            ),
          ),
      ]),
    ]);
  }

  List<Widget> _eventsView(bool te) {
    final c = _clip;
    final today = askodoxEyesRecDay(DateTime.now());
    return [
      if (c != null) ...[
        Text(
            key: const ValueKey('askodoxEyesClipTitle'),
            '${_name(c.cam)} · ${_clock(c.start, seconds: false)} · ${askodoxEyesClipLabel(c, te)}',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        _player(te),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const ValueKey('askodoxEyesClipAround'),
            onPressed: _hours.any((h) => h.cam == c.cam) ? () => _around(c) : null,
            child: Text(askodoxWords(te, 'ముందు వెనుక చూడు (గంట రికార్డింగ్)', 'See before and after (hourly recording)')),
          ),
        ),
        const Divider(),
      ],
      for (final e in _clips)
        ListTile(
          key: ValueKey('askodoxEyesClip-${e.cam}-${e.day}-${e.id}'),
          dense: true,
          selected: identical(e, c),
          contentPadding: EdgeInsets.zero,
          title: Text('${_clock(e.start, seconds: false)}  ${_name(e.cam)}'),
          subtitle: Text('${askodoxEyesClipLabel(e, te)} · ${e.length.inSeconds} ${askodoxWords(te, 'సె', 's')}'
              '${e.day == today ? '' : ' · ${e.day.substring(5)}'}'),
          onTap: () => _openClip(e),
        ),
      const SizedBox(height: 8),
      Text(askodoxWords(te, 'ఈ ఫోన్‌లో మాత్రమే ఉంటుంది; పాతవి తానే తీసేస్తుంది.', 'Only on this phone; the oldest go by themselves.'),
          style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
      AskodoxTeach(
        id: 'camera-recordings',
        te: te,
        child: Text(
            askodoxWords(te, 'ఏదైనా మారితే ముందు 10 సెకన్లు, తర్వాత 10 సెకన్లు ఇక్కడ సేవ్ అవుతుంది.', 'When something changes, 10 seconds before and after are saved here.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
      ),
    ];
  }

  List<Widget> _hoursView(bool te) {
    final cams = {for (final h in _hours) h.cam}.toList()..sort();
    final hours = [for (final h in _hours) if (h.cam == _cam) h];
    return [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final c in cams)
          ChoiceChip(
            key: ValueKey('askodoxEyesRecCam-$c'),
            label: Text(_name(c)),
            selected: c == _cam,
            onSelected: (_) => _open(_hours.firstWhere((h) => h.cam == c)),
          ),
      ]),
      const SizedBox(height: 8),
      SizedBox(
        height: 40,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final h in hours)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('askodoxEyesRecHour-${h.day}-${h.hour}'),
                label: Text('${h.day.substring(5)} ${h.hour}:00'),
                selected: h.cam == _hour?.cam && h.day == _hour?.day && h.hour == _hour?.hour,
                onSelected: (_) => _open(h),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      _player(te),
      const SizedBox(height: 8),
      Text(askodoxWords(te, 'ఈ ఫోన్‌లో మాత్రమే ఉంటుంది; పాతవి తానే తీసేస్తుంది.', 'Only on this phone; the oldest go by themselves.'),
          style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
      AskodoxTeach(
        id: 'camera-recordings',
        te: te,
        child: Text(
            askodoxWords(te, 'కదలిక ఉన్నప్పుడు సెకనుకి ఒక బొమ్మ, లేనప్పుడు 2 సెకన్లకి ఒక చిన్న బొమ్మ.', 'One picture a second while something moves, a small one every 2 seconds otherwise.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final empty = _hours.isEmpty && _clips.isEmpty;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'రికార్డింగ్', 'Recording'))),
      body: _loading
          ? const AskodoxPageLoading()
          : empty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      key: const ValueKey('askodoxEyesRecEmpty'),
                      askodoxWords(te, 'ఇంకా రికార్డింగ్ లేదు. కెమెరా చూస్తున్నప్పుడు ఈ ఫోన్‌లో సేవ్ అవుతుంది.', 'No recording yet. It is saved on this phone while the camera watches.')),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [
                  Wrap(spacing: 6, children: [
                    ChoiceChip(
                      key: const ValueKey('askodoxEyesRecTabEvents'),
                      label: Text(te ? 'ఈవెంట్లు (${_clips.length})' : askodoxFill('Events ({0})', [_clips.length])),
                      selected: _events,
                      onSelected: (_) {
                        if (_clips.isNotEmpty) unawaited(_openClip(_clip ?? _clips.first));
                        setState(() => _events = true);
                      },
                    ),
                    ChoiceChip(
                      key: const ValueKey('askodoxEyesRecTabHours'),
                      label: Text(askodoxWords(te, 'గంటల వారీగా', 'By the hour')),
                      selected: !_events,
                      onSelected: (_) {
                        if (_hours.isNotEmpty) {
                          unawaited(_open(_hour ?? _hours.firstWhere((h) => h.cam == _cam, orElse: () => _hours.first)));
                        } else {
                          setState(() => _events = false);
                        }
                      },
                    ),
                  ]),
                  const SizedBox(height: 10),
                  if (_events)
                    ..._eventsView(te)
                  else if (_hours.isEmpty)
                    Text(askodoxWords(te, 'ఇంకా గంట రికార్డింగ్ లేదు.', 'No hourly recording yet.'))
                  else
                    ..._hoursView(te),
                ]),
    );
  }
}
