import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../pos/data/pos_repository.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// Camera Study (owner 2026-11-30): ASKODOX watches the shop's real work once and proposes the setup.
/// The owner allows it (a request from ASKODOX staff waits here), records with this phone or gives a spare phone the
/// 6-digit code (askodox page `/study`), answers 4-5 questions, and taps OK; each part then opens its setup page.
/// Recordings are deleted right after reading; no faces are recognised.
class AskodoxCameraStudyScreen extends ConsumerStatefulWidget {
  const AskodoxCameraStudyScreen({super.key, required this.businessId});

  final String businessId;

  @override
  ConsumerState<AskodoxCameraStudyScreen> createState() => _CameraStudyState();
}

class _CameraStudyState extends ConsumerState<AskodoxCameraStudyScreen> {
  Map<String, dynamic>? _study;
  bool _loading = true, _busy = false;
  String _error = '';
  final _answers = <int, TextEditingController>{};

  /// His own change to the setup: a box, kept with his OK beside the answers.
  final _changeBox = TextEditingController();
  bool _changing = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in _answers.values) {
      c.dispose();
    }
    _changeBox.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await work();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    await _run(() async {
      final out = await _repo.cameraStudies(widget.businessId);
      final list = (out['studies'] as List? ?? const []).whereType<Map>().toList();
      final live = list.where((s) => s['status'] != 'declined' && s['status'] != 'applied');
      _study = live.isEmpty ? null : Map<String, dynamic>.from(live.first);
    });
    if (mounted) setState(() => _loading = false);
  }

  String get _id => '${_study?['id'] ?? ''}';

  Future<void> _start() => _run(() async {
        _study = Map<String, dynamic>.from(await _repo.cameraStudyStart(widget.businessId));
      });

  Future<void> _decide(bool yes) => _run(() async {
        _study = Map<String, dynamic>.from(await _repo.cameraStudyDecide(widget.businessId, _id, yes));
        if (_study?['status'] == 'declined') _study = null;
      });

  Future<void> _record() async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('video')).where((a) => a.isVideo).toList();
    if (picked.isEmpty) return;
    await _run(() async {
      final out = await _repo.cameraStudyClip(widget.businessId, _id, base64Encode(picked.first.bytes));
      _study = {...?_study, 'clips': out['clips']};
    });
  }

  Future<void> _propose() => _run(() async {
        final out = await _repo.cameraStudyPropose(widget.businessId, _id, _te ? 'te' : 'en');
        _study = {...?_study, 'status': 'proposed', 'proposal': out['proposal']};
      });

  Future<void> _apply() => _run(() async {
        final answers = {
          for (final e in _answers.entries)
            if (e.value.text.trim().isNotEmpty) '${e.key}': e.value.text.trim(),
          if (_changing && _changeBox.text.trim().isNotEmpty) 'edit': _changeBox.text.trim(),
        };
        final done = await _repo.cameraStudyApply(widget.businessId, _id, answers);
        _study = {...?_study, ...Map<String, dynamic>.from(done)};
      });

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కెమెరా సెటప్', 'Camera setup'))),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(key: const Key('askodoxCameraStudy'), padding: const EdgeInsets.fromLTRB(18, 8, 18, 24), children: [
                AskodoxTeach(
                  id: 'camera-study',
                  te: te,
                  child: Text(askodoxWords(te, 'మీ షాప్‌లో పని ఎలా జరుగుతుందో ఒక్కసారి వీడియో చూసి, ASKODOX మీ యాప్‌ని సెటప్ చేసి చూపిస్తుంది.', 'ASKODOX watches how your shop works once and shows you a ready setup.'),
                      style: TextStyle(fontSize: 14.5, height: 1.45, color: AskodoxLook.muted)),
                ),
                Text(
                    askodoxWords(te, 'మీరు సరే అంటేనే ఏదైనా మారుతుంది. వీడియో చదివిన వెంటనే తొలగిస్తాం; ఎవరి ముఖమూ గుర్తించం.', 'Nothing changes until you say OK. Videos are deleted right after reading; no faces are recognised.'),
                    style: TextStyle(fontSize: 14.5, height: 1.45, color: AskodoxLook.muted)),
                const SizedBox(height: 14),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(_error, key: const Key('askodoxCameraStudyError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                ..._stage(te),
                if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
              ]),
      ),
    );
  }

  List<Widget> _stage(bool te) {
    final status = '${_study?['status'] ?? ''}';
    if (_study == null || status == 'applied' && _study?['proposal'] == null) {
      return [
        FilledButton(
            key: const Key('askodoxCameraStudyStart'),
            onPressed: _busy ? null : _start,
            child: Text(askodoxWords(te, 'సెటప్ కోసం వీడియో మొదలుపెట్టు', 'Start a camera setup'))),
      ];
    }
    if (status == 'waiting_owner') {
      return [
        Text(askodoxWords(te, 'ASKODOX టీమ్ మీ షాప్ పని చూసి సెటప్ చేయడానికి అనుమతి అడుగుతోంది.', 'The ASKODOX team asks to watch your shop\'s work once to set it up.'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        FilledButton(
            key: const Key('askodoxCameraStudyAllow'),
            onPressed: _busy ? null : () => _decide(true),
            child: Text(askodoxWords(te, 'అనుమతిస్తున్నా', 'I allow it'))),
        TextButton(
            key: const Key('askodoxCameraStudyRefuse'),
            onPressed: _busy ? null : () => _decide(false),
            child: Text(askodoxWords(te, 'వద్దు', 'No'))),
      ];
    }
    if (status == 'open') {
      final clips = (_study?['clips'] as num?)?.toInt() ?? 0;
      final code = '${_study?['code'] ?? ''}';
      return [
        Text(askodoxWords(te, 'పని జరుగుతున్నప్పుడు 1-3 నిమిషాల వీడియోలు తీయండి (వేర్వేరు సమయాల్లో 2-4).', 'Record 1-3 minute videos while work goes on (2-4, at different times).'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        FilledButton.icon(
            key: const Key('askodoxCameraStudyRecord'),
            onPressed: _busy ? null : _record,
            icon: const Icon(Icons.videocam_rounded),
            label: Text(te ? 'వీడియో తీయి / పంపు ($clips)' : askodoxFill('Record / send a video ({0})', [clips]))),
        if (code.isNotEmpty) ...[
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              key: const Key('askodoxCameraStudyCode'),
              title: Text(te ? 'వేరే ఫోన్ / CCTV క్లిప్: కోడ్ $code' : askodoxFill('Another phone / CCTV clip: code {0}', [code])),
              subtitle: Text(askodoxWords(te, 'ఆ ఫోన్‌లో admin.askodox.com/study తెరిచి ఈ కోడ్ వేసి వీడియో పంపండి. యాప్ అవసరం లేదు.', 'On that phone open admin.askodox.com/study, enter this code and send the video. No app needed.')),
              trailing: const Icon(Icons.copy_rounded),
              onTap: () => Clipboard.setData(ClipboardData(text: code)),
            ),
          ),
        ],
        if (clips > 0) ...[
          const SizedBox(height: 14),
          FilledButton(
              key: const Key('askodoxCameraStudyPropose'),
              onPressed: _busy ? null : _propose,
              child: Text(askodoxWords(te, 'సెటప్ చూపించు', 'Show me the setup'))),
        ],
      ];
    }
    final proposal = _study?['proposal'] is Map ? Map<String, dynamic>.from(_study!['proposal'] as Map) : const <String, dynamic>{};
    final parts = (proposal['parts'] as List? ?? const []).whereType<Map>().toList();
    final questions = (proposal['questions'] as List? ?? const []).map((q) => '$q').toList();
    final applied = status == 'applied';
    return [
      Text('${proposal['summary'] ?? ''}', style: const TextStyle(fontSize: 15, height: 1.45)),
      const SizedBox(height: 12),
      for (final part in parts)
        Card(
          child: ListTile(
            key: ValueKey('askodoxCameraStudyPart-${part['key']}'),
            title: Text('${part['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text([
              '${part['why'] ?? ''}',
              if ((part['items'] as List? ?? const []).isNotEmpty) (part['items'] as List).join(', '),
            ].where((t) => t.isNotEmpty).join('\n')),
            trailing: applied ? const Icon(Icons.chevron_right_rounded) : null,
            onTap: applied ? () => context.push('${part['route']}') : null,
          ),
        ),
      if (!applied && questions.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(askodoxWords(te, 'వీడియోలో కనిపించనివి (చెప్పండి)', 'What the video could not show'), style: const TextStyle(fontWeight: FontWeight.w800)),
        for (var i = 0; i < questions.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              key: ValueKey('askodoxCameraStudyAnswer-$i'),
              controller: _answers.putIfAbsent(i, TextEditingController.new),
              decoration: InputDecoration(labelText: questions[i]),
            ),
          ),
      ],
      if (_changing && (!applied || _changeBox.text.trim().isNotEmpty))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextField(
            key: const Key('askodoxCameraStudyChange'),
            controller: _changeBox,
            autofocus: !applied,
            readOnly: applied,
            maxLength: applied ? null : 300,
            maxLines: null,
            decoration: InputDecoration(labelText: askodoxWords(te, 'ఏం మార్చాలి?', 'What should change?')),
          ),
        ),
      const SizedBox(height: 16),
      if (!applied)
        AskodoxYesNoStop(
          keyPrefix: 'askodoxCameraStudy',
          yesLabel: askodoxWords(te, 'సరే, ఇలా సెటప్ చేయి', 'OK, set it up like this'),
          editLabel: askodoxWords(te, 'మార్పు చెప్తాను', 'I want a change'),
          noLabel: askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'),
          busy: _busy,
          editing: _changing,
          onYes: _apply,
          onEdit: () => setState(() => _changing = !_changing),
          // the setup waits here for another day
          onNo: () => context.canPop() ? context.pop() : context.go('/pos/${widget.businessId}'),
        )
      else
        Text(askodoxWords(te, 'సరే అన్నారు ✓ ఒక్కోటి తాకితే దాని సెటప్ పేజీ తెరుచుకుంటుంది.', 'Approved ✓ Tap each part to finish its setup.'),
            key: const Key('askodoxCameraStudyDone'), style: const TextStyle(fontWeight: FontWeight.w700)),
    ];
  }
}
