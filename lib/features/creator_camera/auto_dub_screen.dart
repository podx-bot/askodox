import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/api/file_upload.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart' show askodoxVideoMost;
import 'creator_library.dart';
import 'creator_upload.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/talk_lines.dart';
import '../../shared/widgets/teach_card.dart';

const _device = MethodChannel('com.askodox.app/device');
const _base = String.fromEnvironment(
  'ASKODOX_API_BASE_URL',
  defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app',
);

final RegExp _blank = RegExp(r'\[[^\[\]]{0,40}\]');

/// A line that still holds a `[..]` blank (a product / price the video does not show): it is not spoken until the
/// person fills it in. Same rule as the server (`auto_dub.blanks_in`).
bool askodoxDubLineBlank(String text) => _blank.hasMatch(text);

/// "0:08" for a second count.
String askodoxDubClock(num seconds) {
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The video goes up from the disk as it is, never the whole of it in memory (audit 2026-12-28, DT-05) -> the draft, or null and
/// what went wrong.
Future<(Map<Object?, Object?>?, String)> askodoxDubDraft(ApiClient api, String videoPath, String lang) async {
  final video = AskodoxUpload.path(videoPath);
  const options = ApiRequestOptions(timeout: Duration(minutes: 4));
  final answer = await askodoxSendFileOr<Object?>(api, '/api/me/auto-dub/draft/file',
      file: video,
      fields: {'mime': video.mime, 'language': lang},
      options: options,
      old: () async => api.post<Object?>('/api/me/auto-dub/draft',
          body: {'data': base64Encode(await video.read()), 'mime': video.mime, 'language': lang}, options: options));
  if (answer is ApiSuccess<Object?>) return answer.data is Map ? (answer.data as Map, '') : (null, 'net');
  final failure = (answer as ApiError<Object?>).failure;
  return (null, failure.statusCode == null ? 'net' : _codeIn('${failure.cause}', failure.statusCode!));
}

String _codeIn(String said, int status) {
  if (status == 413) return 'too_big';
  try {
    final body = jsonDecode(said);
    final d = body is Map ? body['detail'] : null;
    if (d is String) return d;
    if (d is Map && d['code'] is String) return d['code'] as String;
  } catch (_) {}
  return status == 402 ? 'AI_CREDITS_LOW' : '$status';
}

/// Shown after a failed step, in the person's language; unknown codes get the plain network line.
String askodoxDubProblem(String code, bool te) {
  switch (code) {
    case 'AI_CREDITS_LOW':
      return askodoxWords(te, 'AI Credits అయిపోయాయి. రీఛార్జ్ చేసి మళ్ళీ "డబ్ చేయి" నొక్కండి.', 'AI Credits are used up. Recharge and tap Dub again.');
    case 'too_big':
      return askodoxWords(te, 'ఈ వీడియో చాలా పెద్దది. ఇంకా చిన్న వీడియో పంపండి.', 'This video is too big. Send a shorter one.');
    case 'too_long':
      return askodoxWords(te, 'వీడియో 3 నిమిషాల కంటే చిన్నదిగా ఉండాలి.', 'The video must be under 3 minutes.');
    case 'too_short':
      return askodoxWords(te, 'రికార్డింగ్ చాలా చిన్నది. 10 సెకన్లు మాట్లాడండి.', 'That was too short. Speak for 10 seconds.');
    case 'voice_unavailable':
    case 'mix_failed':
      return askodoxWords(te, 'ఇప్పుడు డబ్ చేయలేకపోయాను. క్రెడిట్స్ కట్ కాలేదు. కాసేపు ఆగి మళ్ళీ ప్రయత్నించండి.', 'Could not dub now. Nothing was deducted. Try again in a little while.');
    case 'no_lines':
      return askodoxWords(te, '[ ] ఖాళీలు నింపండి, లేదా ఆ లైన్లు తీసేయండి.', 'Fill the [ ] blanks or remove those lines.');
    case 'EXPIRED':
      return askodoxWords(te, 'వీడియో గడువు అయిపోయింది. మళ్ళీ మొదలుపెట్టండి.', 'That video expired. Start again.');
    default:
      return askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.');
  }
}

class _DubLine {
  _DubLine(this.start, String text) : controller = TextEditingController(text: text);
  final double start;
  final TextEditingController controller;
}

enum _Step { voice, working, lines, making, done }

/// Auto Dub (owner 2026-12-04, design canvas cd4fe714): a shy creator films without speaking; ASKODOX writes what they
/// would say, they check it, and it is spoken in a voice close to their own. The COST is never shown here -- only in
/// the AI Credits history (it is charged when the person taps Dub).
class AskodoxAutoDubScreen extends ConsumerStatefulWidget {
  const AskodoxAutoDubScreen({super.key, required this.videoPath, required this.te});

  final String videoPath;
  final bool te;

  @override
  ConsumerState<AskodoxAutoDubScreen> createState() => _AskodoxAutoDubScreenState();
}

class _AskodoxAutoDubScreenState extends ConsumerState<AskodoxAutoDubScreen> {
  _Step _step = _Step.working;
  bool _consent = false, _recording = false;
  String _voicePath = '', _note = '', _job = '', _title = '';
  final List<_DubLine> _lines = [];
  File? _result;
  VideoPlayerController? _player;
  String _saved = '';

  bool get _te => widget.te;
  String _t(String te, String en) => _te ? te : askodoxInWords(en);

  Map<String, String> get _headers {
    final token = ref.read(askodoxSignedApiProvider).token ?? '';
    return {'Content-Type': 'application/json', if (token.isNotEmpty) 'Authorization': 'Bearer $token'};
  }

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.controller.dispose();
    }
    unawaited(_player?.dispose());
    super.dispose();
  }

  void _back(_Step step, String code) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _note = askodoxDubProblem(code, _te);
    });
  }

  Future<String> _code(http.Response r) async => _codeIn(utf8.decode(r.bodyBytes, allowMalformed: true), r.statusCode);

  Future<void> _start() async {
    if ((ref.read(askodoxSignedApiProvider).token ?? '').isEmpty) {
      setState(() {
        _step = _Step.voice;
        _note = _t('ముందు సైన్ ఇన్ చేయండి.', 'Sign in first.');
      });
      return;
    }
    try {
      final r = await http.get(Uri.parse('$_base/api/me/auto-dub/status'), headers: _headers).timeout(const Duration(seconds: 20));
      final has = r.statusCode == 200 && (jsonDecode(r.body) as Map)['has_voice'] == true;
      if (!mounted) return;
      if (has) {
        await _draft();
      } else {
        setState(() => _step = _Step.voice);
      }
    } catch (_) {
      _back(_Step.voice, 'net');
    }
  }

  Future<void> _toggleRecord() async {
    if (_recording) {
      String? path;
      try {
        path = await _device.invokeMethod<String>('stopVoiceRecording');
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _recording = false;
        _voicePath = path ?? '';
      });
      return;
    }
    bool? started;
    try {
      started = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': _te ? 'te' : 'en'});
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _recording = started == true;
      _note = started == true ? '' : _t(askodoxTalk('మైక్ అనుమతి ఇవ్వండి.'), 'Allow the microphone.');
    });
    if (started == true) {
      unawaited(Future<void>.delayed(const Duration(seconds: 25), () {
        if (mounted && _recording) unawaited(_toggleRecord());
      }));
    }
  }

  Future<void> _saveVoiceThenDraft() async {
    if (!_consent || _voicePath.isEmpty) return;
    setState(() {
      _step = _Step.working;
      _note = '';
    });
    try {
      final bytes = await File(_voicePath).readAsBytes();
      final r = await http
          .post(Uri.parse('$_base/api/me/auto-dub/voice'),
              headers: _headers,
              body: jsonEncode({'data': base64Encode(bytes), 'mime': 'audio/mp4', 'consent': true}))
          .timeout(const Duration(seconds: 90));
      if (r.statusCode != 200) {
        final code = await _code(r);
        _back(_Step.voice, code);
        return;
      }
    } catch (_) {
      _back(_Step.voice, 'net');
      return;
    }
    await _draft();
  }

  Future<void> _draft() async {
    if (mounted) setState(() => _step = _Step.working);
    try {
      final file = File(widget.videoPath);
      if (await file.length() > askodoxVideoMost) return _back(_Step.voice, 'too_big'); // the server would refuse it after minutes of sending
      final (body, code) = await askodoxDubDraft(ref.read(askodoxSignedApiProvider), widget.videoPath, _te ? 'te' : 'en');
      if (body == null) return _back(_Step.voice, code);
      final raw = (body['lines'] as List?) ?? const [];
      if (!mounted) return;
      setState(() {
        _job = '${body['job']}';
        _title = '${body['title'] ?? ''}';
        for (final l in _lines) {
          l.controller.dispose();
        }
        _lines
          ..clear()
          ..addAll([
            for (final m in raw.whereType<Map>()) _DubLine((m['start'] as num).toDouble(), '${m['text']}'),
          ]);
        _step = _Step.lines;
      });
    } catch (_) {
      _back(_Step.voice, 'net');
    }
  }

  Future<void> _make() async {
    final library = AskodoxCreatorLibrary(account: ref.read(authSessionProvider).user?.id);
    setState(() {
      _step = _Step.making;
      _note = '';
    });
    try {
      final body = jsonEncode({
        'lines': [
          for (final l in _lines)
            if (l.controller.text.trim().isNotEmpty) {'start': l.start, 'text': l.controller.text.trim()},
        ],
      });
      final r = await http
          .post(Uri.parse('$_base/api/me/auto-dub/$_job/make'), headers: _headers, body: body)
          .timeout(const Duration(minutes: 5));
      if (r.statusCode != 200) {
        final code = await _code(r);
        _back(_Step.lines, code);
        return;
      }
      final video = await http
          .get(Uri.parse('$_base/api/me/auto-dub/$_job/video'), headers: _headers)
          .timeout(const Duration(minutes: 3));
      if (video.statusCode != 200 || video.bodyBytes.isEmpty) throw StateError('video');
      final tmp = await getTemporaryDirectory();
      final file = await File('${tmp.path}/askodox-dub-${DateTime.now().millisecondsSinceEpoch}.mp4')
          .writeAsBytes(video.bodyBytes, flush: true);
      final kept = await library.keep(file.path); // ASKODOX "నా వీడియోలు" (never the gallery)
      final player = VideoPlayerController.file(kept.file);
      if (!mounted) return;
      setState(() {
        _result = kept.file;
        _player = player;
        _step = _Step.done;
        _saved = _t('ASKODOX "నా వీడియోలు" లో సేవ్ అయింది.', 'Saved in ASKODOX "My videos".');
      });
      try {
        await player.initialize();
        await player.setLooping(true);
        await player.play();
        if (mounted) setState(() {});
      } catch (_) {}
    } catch (_) {
      _back(_Step.lines, 'net');
    }
  }

  // ------------------------------------------------------------------------------------------------ view

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      _Step.voice => _t('నా గొంతు ఒప్పుకోవడం', 'My voice'),
      _Step.lines || _Step.making => _t('మాటలు చూడండి', 'Check the words'),
      _Step.done => _t('డబ్ అయిన వీడియో', 'Dubbed video'),
      _Step.working => _t('ఆటో డబ్', 'Auto dub'),
    };
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(title), backgroundColor: AskodoxLook.bg),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: switch (_step) {
            _Step.voice => _voiceView(),
            _Step.working => _busy(_t('మీ వీడియో చూసి మాటలు రాస్తున్నాను…', 'Watching your video and writing the words…')),
            _Step.making => _busy(_t('మీ గొంతుతో డబ్ చేస్తున్నాను… కొంచెం సమయం పడుతుంది.', 'Dubbing in your voice… this takes a little while.')),
            _Step.lines => _linesView(),
            _Step.done => _doneView(),
          },
        ),
      ),
    );
  }

  Widget _busy(String text) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
        ]),
      );

  Widget _noteLine() => _note.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_note, style: TextStyle(color: AskodoxLook.warnText, fontSize: 14)),
        );

  Widget _voiceView() {
    final ready = _consent && _voicePath.isNotEmpty && !_recording;
    return ListView(children: [
      Text(_t('నా గొంతు సెట్ చేయండి (ఒక్కసారి)', 'Set my voice (one time)'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      AskodoxTeach(
        id: 'auto-dub',
        te: widget.te,
        child: Text(
            _t('10-15 సెకన్లు మామూలుగా మాట్లాడండి. ఉదా: "నమస్కారం, నేను ఈ రోజు మీకు ఒక మంచి వస్తువు చూపిస్తాను."',
                'Speak normally for 10-15 seconds. For example: "Hello, today I will show you something good."'),
            style: const TextStyle(fontSize: 15)),
      ),
      const SizedBox(height: 16),
      SizedBox(
        height: 64,
        child: FilledButton.icon(
          key: const Key('askodoxAutoDubRecord'),
          onPressed: _toggleRecord,
          icon: Icon(_recording ? Icons.stop_rounded : Icons.mic_rounded),
          label: Text(_recording
              ? _t('ముగించు', 'Stop')
              : (_voicePath.isEmpty ? _t('నొక్కి మాట్లాడండి', 'Tap and speak') : _t('మళ్ళీ రికార్డ్', 'Record again'))),
        ),
      ),
      if (_voicePath.isNotEmpty && !_recording)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_t('గొంతు రికార్డ్ అయింది ✓', 'Voice recorded ✓'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      const SizedBox(height: 14),
      CheckboxListTile(
        key: const Key('askodoxAutoDubVoiceConsent'),
        value: _consent,
        onChanged: (v) => setState(() => _consent = v == true),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(
            _t('ఇది నా సొంత గొంతు. ఈ గొంతుకు దగ్గరగా AI గొంతును నా వీడియోల కోసం తయారు చేయడానికి ఒప్పుకుంటున్నాను. ఎప్పుడైనా తీసేయవచ్చు.',
                'This is my own voice. I agree to an AI voice close to it being made for my videos. I can delete it any time.'),
            style: const TextStyle(fontSize: 14)),
      ),
      _noteLine(),
      const SizedBox(height: 12),
      SizedBox(
        height: 56,
        child: FilledButton(
          key: const Key('askodoxAutoDubDraftNext'),
          onPressed: ready ? _saveVoiceThenDraft : null,
          child: Text(_t('తర్వాత: మాటలు చూడండి', 'Next: check the words')),
        ),
      ),
    ]);
  }

  Widget _linesView() {
    final blanks = _lines.any((l) => askodoxDubLineBlank(l.controller.text));
    return Column(children: [
      Expanded(
        child: ListView(children: [
          if (_title.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          Text(_t('ఈ మాటలు మీరు చెప్పినట్టు వస్తాయి. మార్చండి.', 'These will be spoken as if you said them. Edit them.'), style: const TextStyle(fontSize: 14)),
          const SizedBox(height: 10),
          for (final l in _lines)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxDubClock(l.start), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: l.controller,
                    maxLines: null,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration.collapsed(hintText: ''),
                  ),
                ),
                if (askodoxDubLineBlank(l.controller.text)) Icon(Icons.edit_note_rounded, color: AskodoxLook.warnText),
              ]),
            ),
          if (blanks)
            Text(_t('[ ] ఉన్న లైన్లను నింపే వరకు చెప్పను.', 'Lines with a [ ] blank are not spoken until you fill them.'),
                style: TextStyle(color: AskodoxLook.warnText, fontSize: 13)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AskodoxLook.tealTint, borderRadius: BorderRadius.circular(14)),
            child: Text(
                _t('గొంతు: మీ గొంతుకు దగ్గరగా (AI). నోటి కదలికకు సరిపోదు (లిప్-సింక్ లేదు), వీడియో వెనక వినిపిస్తుంది.',
                    'Voice: close to yours (AI). Not synced to your lips; it plays over the video.'),
                style: const TextStyle(fontSize: 13)),
          ),
          _noteLine(),
        ]),
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        height: 56,
        child: FilledButton(key: const Key('askodoxAutoDubMake'), onPressed: _make, child: Text(_t('డబ్ చేయి', 'Dub it'))),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).maybePop(),
        child: Text(_t('ఇప్పుడు వద్దు', 'Not now')),
      ),
    ]);
  }

  Widget _doneView() {
    final p = _player;
    final ready = p != null && p.value.isInitialized;
    return ListView(children: [
      if (ready)
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(aspectRatio: p.value.aspectRatio, child: VideoPlayer(p)),
        ),
      const SizedBox(height: 8),
      Text(_t('AI గొంతు', 'AI voice'), style: const TextStyle(fontWeight: FontWeight.w800)),
      Text(_t('ఈ వీడియోలో AI గొంతు ఉందని చెప్పి షేర్ చేయండి.', 'Say this video has an AI voice when you share it.'),
          style: const TextStyle(fontSize: 13)),
      const SizedBox(height: 6),
      Text(_saved, style: const TextStyle(fontSize: 14)),
      const SizedBox(height: 14),
      SizedBox(
        height: 56,
        child: FilledButton.icon(
          key: const Key('askodoxAutoDubSave'),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.check_rounded),
          label: Text(_t('సరే', 'Done')),
        ),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        key: const Key('askodoxAutoDubShare'),
        onPressed: _result == null ? null : () => unawaited(askodoxShareCreatorVideo(_result!.path, _te)),
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
        icon: const Icon(Icons.share_rounded),
        label: Text(_t('షేర్ చేయి', 'Share')),
      ),
    ]);
  }
}
