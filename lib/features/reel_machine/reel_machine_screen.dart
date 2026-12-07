import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'reel_logic.dart';

const _device = MethodChannel('com.askodox.app/device');
const _base = String.fromEnvironment(
  'ASKODOX_API_BASE_URL',
  defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app',
);

/// Reel Machine (owner 2026-12-07): a short animated reel made by itself each morning for a shop (`/pos/:id/reels`,
/// the OWNER only) or for a person without a shop (`/me/reels`). Tell (the page speaks), show (the reel plays), do (the
/// person says అవును / కాదు / ఆపు). ASKODOX never posts anywhere: on yes the video is saved to the gallery and the person
/// shares it to WhatsApp Status / Instagram / YouTube themselves.
class AskodoxReelMachineScreen extends ConsumerStatefulWidget {
  const AskodoxReelMachineScreen({super.key, this.businessId});
  final String? businessId;

  @override
  ConsumerState<AskodoxReelMachineScreen> createState() => _ReelState();
}

class _ReelState extends ConsumerState<AskodoxReelMachineScreen> {
  Map<String, Object?>? _overview;
  Object? _error;
  String _note = '';
  bool _busy = false;
  bool _spokeFirst = false;
  Timer? _poll;
  final Map<String, File> _files = {};
  final Map<String, VideoPlayerController> _players = {};
  final Set<String> _downloading = {};

  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return const {'te', 'en', 'hi', 'ta', 'kn', 'ml', 'mr', 'bn', 'gu', 'pa', 'or'}.contains(code) ? code : 'en';
  }

  bool get _te => _lang == 'te';
  String get _api => askodoxReelBase(widget.businessId);
  String get _pattern => widget.businessId == null ? '/me/reels' : '/pos/:id/reels';
  String _t(String te, String en) => _te ? te : en;

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.take(_pattern, _onWords);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load(first: true)));
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_pattern, _onWords);
    _poll?.cancel();
    for (final p in _players.values) {
      unawaited(p.dispose());
    }
    super.dispose();
  }

  Map<String, String> get _headers {
    final token = ref.read(askodoxSignedApiProvider).token ?? '';
    return {'Content-Type': 'application/json', if (token.isNotEmpty) 'Authorization': 'Bearer $token'};
  }

  AskodoxReelCard? get _today => AskodoxReelCard.from(_overview?['today']);
  AskodoxReelCard? get _extra => AskodoxReelCard.from(_overview?['extra']);
  AskodoxReelSetup? get _setup => AskodoxReelSetup.from(_overview?['setup'], _lang);

  Future<void> _load({bool first = false}) async {
    try {
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('$_api?lang=$_lang');
      if (!mounted) return;
      if (out is! ApiSuccess<Map<String, Object?>>) {
        final status = out is ApiError<Map<String, Object?>> ? out.failure.statusCode ?? 0 : 0;
        setState(() => _error = askodoxReelProblem(status, '', _te));
        return;
      }
      setState(() {
        _overview = out.data;
        _error = null;
      });
      _watchMaking();
      for (final card in [_today, _extra]) {
        if (card != null && card.hasVideo) unawaited(_fetch(card));
      }
      if (first) await _firstTime();
    } catch (_) {
      if (mounted) setState(() => _error = askodoxReelProblem(0, '', _te));
    }
  }

  /// First open: a sample reel is made at once (no question before a reel is on screen) and the page says, once, what
  /// it is.
  Future<void> _firstTime() async {
    final setup = _setup;
    if (setup != null && _today == null && !setup.needsPhoto) {
      await _post('$_api/preview', {'lang': _lang});
      unawaited(_load());
    }
    if (_spokeFirst || _overview?['first_time'] != true) return;
    _spokeFirst = true;
    final line = setup != null ? askodoxReelPick(setup.say, _lang) : askodoxReelPick(_today?.say, _lang);
    unawaited(_say(line));
    unawaited(_post('$_api/seen', const {}));
  }

  void _watchMaking() {
    final making = [_today, _extra].any((c) => c != null && c.state == 'making');
    _poll?.cancel();
    if (making) _poll = Timer(const Duration(seconds: 5), () => unawaited(_load()));
  }

  Future<void> _say(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _lang);
    } catch (_) {}
  }

  Future<Map<String, Object?>?> _post(String path, Map<String, Object?> body) async {
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(path, body: body);
    if (out is ApiSuccess<Map<String, Object?>>) return out.data;
    if (out is ApiError<Map<String, Object?>> && mounted) {
      setState(() => _note = askodoxReelProblem(out.failure.statusCode ?? 0, out.failure.message ?? '', _te));
      unawaited(_say(_note));
    }
    return null;
  }

  /// The reel is downloaded ONCE into the app's cache; the same file plays, is saved and is shared.
  Future<File?> _fetch(AskodoxReelCard card) async {
    final have = _files[card.id];
    if (have != null && have.existsSync()) return have;
    if (_downloading.contains(card.id)) return null;
    _downloading.add(card.id);
    try {
      final r = await http.get(Uri.parse('$_base$_api/${card.id}/video'), headers: _headers).timeout(const Duration(minutes: 2));
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) return null;
      final tmp = await getTemporaryDirectory();
      final file = await File('${tmp.path}/askodox-reel-${card.id}.mp4').writeAsBytes(r.bodyBytes, flush: true);
      _files[card.id] = file;
      final player = VideoPlayerController.file(file);
      _players[card.id] = player;
      try {
        await player.initialize();
        await player.setLooping(true);
      } catch (_) {}
      if (mounted) setState(() {});
      return file;
    } catch (_) {
      return null;
    } finally {
      _downloading.remove(card.id);
    }
  }

  // ------------------------------------------------------------ answers --
  void _onWords(String text) {
    final choice = askodoxReelChoiceOf(text);
    final card = _today?.state == 'ready' ? _today : (_extra?.state == 'ready' ? _extra : null);
    final setup = _setup;
    if (setup != null && _overview?['schedule'] == null) {
      if (choice == 'yes') {
        unawaited(_saveSchedule(setup));
      } else if (choice == 'stop') {
        if (context.canPop()) context.pop();
      } else {
        unawaited(_changeSetup(setup, choice == 'no' ? '' : text));
      }
      return;
    }
    if (card == null) return;
    if (choice == 'yes') {
      unawaited(_yes(card));
    } else if (choice == 'stop') {
      unawaited(_stop(card));
    } else {
      unawaited(_redo(card, choice == 'no' ? '' : text));
    }
  }

  Future<void> _saveSchedule(AskodoxReelSetup setup) async {
    setState(() => _busy = true);
    final out = await _post('$_api/schedule', {'setup': setup.body(), 'lang': _lang});
    if (!mounted) return;
    setState(() => _busy = false);
    if (out != null) {
      unawaited(_say(_t('సరే, రోజూ రెడీ చేస్తాను. రెడీ అయినప్పుడు చెప్తాను.', 'Done. I will have it ready and tell you.')));
      unawaited(_load());
    }
  }

  Future<void> _changeSetup(AskodoxReelSetup setup, String words) async {
    final said = words.trim().isNotEmpty ? words : await _askChange(setup.chips, _t('ఏం మార్చాలి?', 'What should I change?'));
    if (said == null || said.trim().isEmpty) return;
    setState(() => _busy = true);
    final out = await _post('$_api/setup/change', {'setup': setup.body(), 'words': said, 'lang': _lang});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (out != null) _overview = {...?_overview, 'setup': out};
    });
    if (out != null) unawaited(_say(askodoxReelPick(out['say'], _lang)));
  }

  Future<void> _yes(AskodoxReelCard card) async {
    setState(() => _busy = true);
    final out = await _post('$_api/${card.id}/choice', {'choice': 'yes'});
    if (!mounted) return;
    setState(() => _busy = false);
    if (out == null) return;
    final file = await _fetch(card);
    if (file != null) {
      final saved = await _saveToGallery(file, card.id);
      if (mounted) {
        setState(() => _note = saved
            ? _t('గ్యాలరీలో సేవ్ అయింది (Movies/ASKODOX). ఇప్పుడు ఎక్కడ పెట్టాలో నొక్కండి.', 'Saved to the gallery (Movies/ASKODOX). Now tap where to post it.')
            : _t('ఈ ఫోన్ గ్యాలరీలో పెట్టలేకపోయాం. కింద బటన్‌తో నేరుగా షేర్ చేయండి.', 'Could not save to this phone\'s gallery. Share it directly below.'));
      }
    }
    unawaited(_say(askodoxReelPick(out['say'], _lang)));
    await _load();
  }

  Future<bool> _saveToGallery(File file, String id) async {
    try {
      final tmp = await getTemporaryDirectory();
      final copy = await file.copy('${tmp.path}/askodox-reel-save-$id.mp4');
      return await _device.invokeMethod<bool>('saveImageToGallery', {
            'path': copy.path,
            'mime': 'video/mp4',
            'name': 'askodox-reel-${DateTime.now().millisecondsSinceEpoch}.mp4',
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the chosen app (the person posts it themselves); the caption is copied for pasting.
  Future<void> _share(AskodoxReelCard card, List<String> packages, String target) async {
    final file = await _fetch(card);
    if (file == null) {
      setState(() => _note = _t('వీడియో రాలేదు, మళ్ళీ నొక్కండి.', 'The video did not come, tap again.'));
      return;
    }
    if (card.caption.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: card.caption));
    }
    try {
      final tmp = await getTemporaryDirectory();
      final copy = await file.copy('${tmp.path}/askodox-reel-share-${card.id}.mp4');
      await _device.invokeMethod<bool>('shareFile', {
        'path': copy.path,
        'mime': 'video/mp4',
        'title': _t('రీల్ షేర్', 'Share reel'),
        if (card.caption.isNotEmpty) 'text': card.caption,
        if (packages.isNotEmpty) 'packages': packages,
      });
      unawaited(_post('$_api/${card.id}/shared', {'target': target}));
      if (mounted && card.caption.isNotEmpty) {
        setState(() => _note = _t('షాప్ పేరు, link కాపీ అయ్యాయి -- paste చేయండి.', 'Shop name and link copied -- paste them.'));
      }
    } catch (_) {}
  }

  Future<void> _redo(AskodoxReelCard card, String words) async {
    var said = words;
    if (said.trim().isEmpty) {
      unawaited(_say(askodoxReelPick(card.changeAsk, _lang)));
      final picked = await _askChange(card.chips, askodoxReelPick(card.changeAsk, _lang));
      if (picked == null) return;
      said = picked;
    }
    setState(() => _busy = true);
    final out = await _post('$_api/${card.id}/choice', {'choice': 'no', 'change': said});
    if (!mounted) return;
    setState(() => _busy = false);
    if (out != null) {
      unawaited(_say(_t('సరే, మారుస్తున్నాను. కొద్ది నిమిషాల్లో కొత్తది.', 'OK, changing it. A new one in a few minutes.')));
      unawaited(_load());
    }
  }

  Future<void> _stop(AskodoxReelCard card) async {
    final question = askodoxReelPick(card.stopAsk, _lang);
    unawaited(_say(question));
    final mode = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AskodoxLook.sheet,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(question, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
            const SizedBox(height: 14),
            _bigButton(const Key('askodoxReelStopToday'), Icons.today_rounded, _t('ఈరోజుది వద్దు', 'Not this one'),
                () => Navigator.pop(context, 'today')),
            const SizedBox(height: 10),
            _bigButton(
                Key(card.extra ? 'askodoxReelStopExtra' : 'askodoxReelStopDaily'),
                Icons.pause_circle_rounded,
                card.extra ? _t('ఇలాంటి extra రీల్స్ వద్దు', 'No more extra reels') : _t('రోజూ రీల్స్ ఆపు', 'Stop daily reels'),
                () => Navigator.pop(context, card.extra ? 'extra' : 'daily'),
                outlined: true),
          ]),
        ),
      ),
    );
    if (mode == null) return;
    await _post('$_api/${card.id}/choice', {'choice': 'stop', 'stop': mode});
    if (mounted) unawaited(_load());
  }

  Future<void> _retry(AskodoxReelCard card) async {
    await _post('$_api/${card.id}/choice', {'choice': 'retry'});
    if (mounted) unawaited(_load());
  }

  Future<void> _pauseResume(bool paused) async {
    await _post('$_api/schedule/${paused ? 'resume' : 'pause'}', const {});
    if (mounted) unawaited(_load());
  }

  Future<void> _photo() async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty) return;
    setState(() => _busy = true);
    final out = await _post('$_api/photo', {'data': base64Encode(picked.first.bytes), 'mime': 'image/jpeg'});
    if (!mounted) return;
    setState(() => _busy = false);
    if (out != null) {
      await _load();
      if (_setup != null && _today == null) await _firstTime();
    }
  }

  /// ONE short question: chips to tap, or words (typed here, or said on the bottom bar).
  Future<String?> _askChange(List<String> chips, String question) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AskodoxLook.sheet,
        builder: (context) {
          final box = TextEditingController();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(question, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final (i, chip) in chips.indexed)
                      ActionChip(
                        key: Key('askodoxReelChange-$i'),
                        label: Text(chip, style: const TextStyle(fontSize: 17)),
                        onPressed: () => Navigator.pop(context, chip),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('askodoxReelChangeBox'),
                    controller: box,
                    style: const TextStyle(fontSize: 18),
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(hintText: _t('లేదా ఇక్కడ రాయండి…', 'Or write it here…')),
                    onSubmitted: (v) => Navigator.pop(context, v),
                  ),
                  const SizedBox(height: 10),
                  _bigButton(const Key('askodoxReelChangeSend'), Icons.check_rounded, _t('ఇలా మార్చు', 'Change it'),
                      () => Navigator.pop(context, box.text)),
                  TextButton(
                    onPressed: () => Navigator.pop(context, ''),
                    child: Text(_t('ఏదైనా కొత్తది చూపించు', 'Just show me something else'), style: const TextStyle(fontSize: 16)),
                  ),
                ]),
              ),
            ),
          );
        },
      );

  // ---------------------------------------------------------------- UI --
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AppBar(
        title: Text(widget.businessId == null ? _t('నా రీల్స్', 'My reels') : _t('రోజూ రీల్స్', 'Daily reels')),
        actions: [
          IconButton(
            key: const Key('askodoxReelHear'),
            tooltip: _t('మళ్ళీ వినిపించు', 'Hear it again'),
            onPressed: () {
              final card = _today;
              final line = _setup != null ? askodoxReelPick(_setup!.say, _lang) : askodoxReelPick(card?.say, _lang);
              unawaited(_say(line));
            },
            icon: const Icon(Icons.volume_up_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _body()),
        ),
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$_error', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => unawaited(_load()), child: Text(_t('మళ్ళీ', 'Try again'))),
          ]),
        ),
      );
    }
    final overview = _overview;
    if (overview == null) return const Center(child: CircularProgressIndicator());
    final setup = _setup;
    final schedule = overview['schedule'];
    final history = (overview['history'] as List?)?.whereType<Map>().toList() ?? const [];
    final today = _today, extra = _extra;
    return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 24), children: [
      Text(
        _t('ప్రతి ఉదయం ASKODOX మీ కోసం ఒక చిన్న రీల్ తానే చేస్తుంది. మీరు చూసి అవును / కాదు / ఆపు చెప్తే చాలు. పోస్ట్ మీరే చేస్తారు -- ASKODOX ఎక్కడా పోస్ట్ చేయదు.',
            'Every morning ASKODOX makes a short reel for you by itself. You only watch and say yes / no / stop. You post it yourself -- ASKODOX never posts anywhere.'),
        style: const TextStyle(fontSize: 18, height: 1.45, color: AskodoxLook.muted),
      ),
      const SizedBox(height: 12),
      if (_note.isNotEmpty)
        Container(
          key: const Key('askodoxReelNote'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(16)),
          child: Text(_note, style: const TextStyle(fontSize: 18, color: AskodoxLook.warnText, height: 1.4)),
        ),
      if (overview['needs_photo'] == true) _photoCard(),
      if (today != null) _cardView(today, main: true),
      if (setup != null && schedule == null) _setupCard(setup),
      if (schedule is Map) _scheduleRow(schedule),
      if (extra != null) _cardView(extra, main: false),
      if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      if (history.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text(_t('ముందు రీల్స్', 'Earlier reels'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        for (final row in history.take(20)) _historyRow(row),
      ],
    ]);
  }

  Widget _photoCard() => _box(
        key: const Key('askodoxReelNeedsPhoto'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxReelPick((_overview?['say'] as Map?)?['needs_photo'], _lang),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.4)),
          const SizedBox(height: 12),
          _bigButton(const Key('askodoxReelPhoto'), Icons.photo_camera_rounded, _t('ఫోటో తీయి', 'Take a photo'),
              () => unawaited(_photo())),
        ]),
      );

  Widget _setupCard(AskodoxReelSetup setup) => _box(
        key: const Key('askodoxReelSetup'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxReelPick(setup.say, _lang),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, height: 1.4, color: AskodoxLook.text)),
          const SizedBox(height: 10),
          Row(children: [
            const Icon(Icons.schedule_rounded, color: AskodoxLook.accentText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(askodoxReelScheduleLine(setup.often, setup.hour, setup.language, setup.voice, _te),
                  key: const Key('askodoxReelSetupLine'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ]),
          if (setup.topics.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_t('రీల్స్ వీటి గురించి:', 'Reels about:'), style: const TextStyle(fontSize: 17, color: AskodoxLook.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in setup.topics)
                Chip(label: Text(t, style: const TextStyle(fontSize: 16)), backgroundColor: AskodoxLook.raised),
            ]),
          ],
          if (setup.cost.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.account_balance_wallet_rounded, color: AskodoxLook.accentText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(setup.cost,
                    key: const Key('askodoxReelCost'), style: const TextStyle(fontSize: 17, height: 1.4, color: AskodoxLook.text)),
              ),
            ]),
          ],
          const SizedBox(height: 14),
          _threeButtons(
            yes: () => unawaited(_saveSchedule(setup)),
            no: () => unawaited(_changeSetup(setup, '')),
            stop: () => context.canPop() ? context.pop() : context.go('/'),
            keys: const ('askodoxReelSetupYes', 'askodoxReelSetupNo', 'askodoxReelSetupStop'),
          ),
        ]),
      );

  Widget _scheduleRow(Map schedule) {
    final paused = '${schedule['state']}' == 'paused';
    final line = askodoxReelScheduleLine('${schedule['often']}', (schedule['hour'] as num?)?.toInt() ?? 7,
        '${schedule['language']}', schedule['voice'] != false, _te);
    return _box(
      key: const Key('askodoxReelSchedule'),
      child: Row(children: [
        Icon(paused ? Icons.pause_circle_rounded : Icons.event_repeat_rounded,
            color: paused ? AskodoxLook.warnStrong : AskodoxLook.accentText, size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Text(paused ? _t('రీల్స్ ఆగి ఉన్నాయి', 'Reels are paused') : line,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          key: Key(paused ? 'askodoxReelResume' : 'askodoxReelPause'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(96, 52)),
          onPressed: () => unawaited(_pauseResume(paused)),
          child: Text(paused ? _t('మొదలు', 'Start') : _t('ఆపు', 'Pause'), style: const TextStyle(fontSize: 17)),
        ),
      ]),
    );
  }

  Widget _cardView(AskodoxReelCard card, {required bool main}) {
    final title = card.preview
        ? _t('మీ కోసం ఒక నమూనా రీల్', 'A sample reel for you')
        : (main ? _t('ఈరోజు రీల్', 'Today\'s reel') : _t('పండగ / ఆఫర్ రీల్ కూడా', 'One more reel'));
    final player = _players[card.id];
    final buttons = askodoxReelButtons(card);
    return _box(
      key: Key(main ? 'askodoxReelToday' : 'askodoxReelExtra'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        if (card.topic.isNotEmpty)
          Text(card.topic, style: const TextStyle(fontSize: 17, color: AskodoxLook.muted)),
        const SizedBox(height: 10),
        if (card.state == 'making')
          Row(children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 12),
            Expanded(child: Text(askodoxReelPick(card.say, _lang), style: const TextStyle(fontSize: 18))),
          ])
        else if (card.hasVideo)
          _video(card, player)
        else if (card.state == 'failed')
          Text(askodoxReelPick(card.say, _lang), style: const TextStyle(fontSize: 18)),
        if (card.priceChanged) ...[
          const SizedBox(height: 8),
          Text(_t('ఈ రీల్ తర్వాత ధర / ఆఫర్ మారింది. కొత్తది చేయించండి.', 'The price / offer changed after this reel. Ask for a new one.'),
              style: const TextStyle(fontSize: 16, color: AskodoxLook.warnStrong)),
        ],
        if (buttons.isNotEmpty) const SizedBox(height: 12),
        if (buttons.contains('yes'))
          _threeButtons(
            yes: () => unawaited(_yes(card)),
            no: buttons.contains('no') ? () => unawaited(_redo(card, '')) : null,
            stop: () => unawaited(_stop(card)),
            yesLabel: askodoxReelPick(card.yesLabel, _lang),
            keys: main
                ? const ('askodoxReelYes', 'askodoxReelNo', 'askodoxReelStop')
                : const ('askodoxReelExtraYes', 'askodoxReelExtraNo', 'askodoxReelExtraStop'),
          ),
        if (buttons.contains('share')) _shareButtons(card),
        if (buttons.contains('retry'))
          _threeButtons(
            yes: () => unawaited(_retry(card)),
            no: null,
            stop: () => unawaited(_stop(card)),
            yesLabel: _t('మళ్ళీ చేయి', 'Try again'),
            keys: const ('askodoxReelRetry', 'askodoxReelRetryNo', 'askodoxReelRetryStop'),
          ),
      ]),
    );
  }

  Widget _video(AskodoxReelCard card, VideoPlayerController? player) {
    final height = MediaQuery.of(context).size.height * 0.55;
    if (player == null || !player.value.isInitialized) {
      return SizedBox(
        height: 120,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 8),
            Text(_t('రీల్ వస్తోంది…', 'Getting the reel…'), style: const TextStyle(fontSize: 16)),
          ]),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: GestureDetector(
            key: Key('askodoxReelPlay-${card.id}'),
            onTap: () {
              if (player.value.isPlaying) {
                unawaited(player.pause());
              } else {
                unawaited(player.play());
              }
              setState(() {});
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Stack(fit: StackFit.expand, children: [
                VideoPlayer(player),
                if (!player.value.isPlaying)
                  const Center(child: Icon(Icons.play_circle_fill_rounded, size: 76, color: AskodoxLook.camText)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shareButtons(AskodoxReelCard card) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_t('ఎక్కడ పెట్టాలి? (మీరే పోస్ట్ చేస్తారు)', 'Where to post? (you post it yourself)'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final (id, en, te, packages) in askodoxReelShareTargets) ...[
          _bigButton(Key('askodoxReelShare-$id'), Icons.send_rounded, _te ? te : en,
              () => unawaited(_share(card, packages, id))),
          const SizedBox(height: 8),
        ],
        TextButton(
          key: const Key('askodoxReelShare-other'),
          onPressed: () => unawaited(_share(card, const [], 'other')),
          child: Text(_t('వేరే యాప్', 'Another app'), style: const TextStyle(fontSize: 17)),
        ),
      ]);

  Widget _historyRow(Map row) {
    final card = AskodoxReelCard.from({...row, 'has_video': row['file_present'] == true});
    final state = '${row['state']}';
    final label = switch (state) {
      'approved' => _t('మీరు ఓకే చేశారు', 'You said yes'),
      'skipped' => _t('వద్దన్నారు / చూడలేదు', 'Skipped'),
      'failed' => _t('రాలేదు', 'Did not come out'),
      _ => _t('రెడీ', 'Ready'),
    };
    final shared = (row['shared_count'] as num?)?.toInt() ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${row['day'] ?? ''} · ${row['topic'] ?? ''}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(shared > 0 ? '$label · ${_t('$shared సార్లు షేర్', 'shared $shared times')}' : label,
                style: const TextStyle(fontSize: 16, color: AskodoxLook.muted)),
          ]),
        ),
        if (card != null && state == 'approved' && row['file_present'] == true)
          IconButton(
            key: Key('askodoxReelReshare-${card.id}'),
            tooltip: _t('మళ్ళీ షేర్', 'Share again'),
            iconSize: 30,
            onPressed: row['price_changed'] == true
                ? () => setState(() => _note = _t('ఈ రీల్ తర్వాత ధర / ఆఫర్ మారింది. పాతది షేర్ చేయకండి, కొత్తది కోసం రేపటి రీల్ చూడండి.',
                    'The price / offer changed after this reel. Do not share the old one; the next reel has the new one.'))
                : () => unawaited(_share(card, const [], 'reshare')),
            icon: const Icon(Icons.share_rounded, color: AskodoxLook.accentText),
          ),
      ]),
    );
  }

  // ------------------------------------------------------------ pieces --
  Widget _box({required Key key, required Widget child}) => Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.line)),
        child: child,
      );

  Widget _bigButton(Key key, IconData icon, String label, VoidCallback onTap, {bool outlined = false}) {
    final text = Text(label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800), textAlign: TextAlign.center);
    return outlined
        ? OutlinedButton.icon(
            key: key,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: onTap,
            icon: Icon(icon),
            label: text)
        : FilledButton.icon(
            key: key,
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent, minimumSize: const Size(0, 56)),
            onPressed: onTap,
            icon: Icon(icon),
            label: text);
  }

  /// అవును / కాదు / ఆపు: one big yes on top, then no + stop side by side (fits a 320 dp phone with big letters).
  Widget _threeButtons({
    required VoidCallback yes,
    required VoidCallback? no,
    required VoidCallback stop,
    required (String, String, String) keys,
    String? yesLabel,
  }) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _bigButton(Key(keys.$1), Icons.check_circle_rounded,
            (yesLabel == null || yesLabel.isEmpty) ? _t('అవును', 'Yes') : yesLabel, yes),
        const SizedBox(height: 8),
        Row(children: [
          if (no != null) ...[
            Expanded(
              child: OutlinedButton.icon(
                key: Key(keys.$2),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: no,
                icon: const Icon(Icons.edit_rounded),
                label: Text(_t('కాదు', 'No'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: OutlinedButton.icon(
              key: Key(keys.$3),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: stop,
              icon: const Icon(Icons.stop_circle_rounded),
              label: Text(_t('ఆపు', 'Stop'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ]);
}
