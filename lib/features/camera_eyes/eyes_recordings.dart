import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'eyes_recorder.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// Plays back the main phone's own recording, like a DVR: pick a camera and an hour, then play (1x / 4x / 16x) or
/// drag to a moment. Everything is read from this phone; nothing is fetched from anywhere.
class AskodoxEyesRecordingsScreen extends StatefulWidget {
  const AskodoxEyesRecordingsScreen({super.key, required this.names, this.dir});

  /// Camera number -> name to show.
  final Map<int, String> names;

  /// For tests; the phone's recording folder otherwise.
  final Directory? dir;

  @override
  State<AskodoxEyesRecordingsScreen> createState() => _AskodoxEyesRecordingsScreenState();
}

class _AskodoxEyesRecordingsScreenState extends State<AskodoxEyesRecordingsScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  Directory? _dir;
  List<AskodoxEyesRecHour> _hours = const [];
  int? _cam;
  AskodoxEyesRecHour? _hour;
  List<File> _frames = const [];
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
    final hours = await AskodoxEyesRecorder.hours(dir);
    if (!mounted) return;
    setState(() {
      _hours = hours;
      _cam = hours.isEmpty ? null : hours.first.cam;
      _loading = false;
    });
    if (hours.isNotEmpty) await _open(hours.first);
  }

  Future<void> _open(AskodoxEyesRecHour h) async {
    _pause();
    final frames = await AskodoxEyesRecorder.frames(_dir!, h);
    if (!mounted) return;
    setState(() {
      _hour = h;
      _cam = h.cam;
      _frames = frames;
      _at = 0;
    });
  }

  void _play() {
    _timer?.cancel();
    // one recorded picture is about a second apart while something moves
    _timer = Timer.periodic(Duration(milliseconds: (1000 / _speed).round()), (_) {
      if (!mounted) return;
      if (_at + 1 >= _frames.length) {
        _pause();
        return;
      }
      setState(() => _at++);
    });
    setState(() => _playing = true);
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
    if (mounted) setState(() => _playing = false);
  }

  String _name(int cam) => widget.names[cam] ?? (_te ? 'కెమెరా $cam' : 'Camera $cam');

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final cams = {for (final h in _hours) h.cam}.toList()..sort();
    final hours = [for (final h in _hours) if (h.cam == _cam) h];
    final frame = _frames.isEmpty ? null : _frames[_at.clamp(0, _frames.length - 1)];
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'Recording' : 'Recording')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _hours.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      key: const ValueKey('askodoxEyesRecEmpty'),
                      te
                          ? 'ఇంకా recording లేదు. కెమెరా కళ్ళు నడుస్తున్నప్పుడు ఈ ఫోన్ లో save అవుతుంది.'
                          : 'No recording yet. It is saved on this phone while camera eyes runs.'),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [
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
                            selected: identical(h, _hour) ||
                                (h.cam == _hour?.cam && h.day == _hour?.day && h.hour == _hour?.hour),
                            onSelected: (_) => _open(h),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  if (frame != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(frame, key: const ValueKey('askodoxEyesRecFrame'), gaplessPlayback: true),
                    ),
                  if (frame != null)
                    Text('${_hour?.day ?? ''}  ${askodoxEyesRecTime(frame)}',
                        style: TextStyle(color: AskodoxLook.muted)),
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
                      tooltip: _playing ? (te ? 'పాజ్' : 'Pause') : (te ? 'Play' : 'Play'), // owner 2026-12-20: no ఆపు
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
                  const SizedBox(height: 8),
                  Text(
                      te
                          ? 'కదలిక ఉన్నప్పుడు సెకనుకి ఒక బొమ్మ, లేనప్పుడు నిమిషానికి ఒకటి. ఈ ఫోన్ లో మాత్రమే ఉంటుంది; పాతది తానే తీసేస్తుంది.'
                          : 'One picture a second while something moves, one a minute otherwise. Only on this phone; the oldest is removed by itself.',
                      style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
                ]),
    );
  }
}
