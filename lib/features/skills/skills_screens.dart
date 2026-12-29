import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/widgets/open_actions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../home/presentation/question_mic.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import 'skills_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../shared/widgets/teach_card.dart';

/// Skill Engine (owner 2026-12-04; design canvas DwHvLtuB5V6t163ML8yo5G board 1-4): ONE preview of a skill ASKODOX
/// made. A draft ends with three buttons only: అవును (on now) / సరిచెయ్యి (mic ready: say the change, or the next
/// guess) / కాదు (paused, nothing lost) (owner 2026-12-20: no ఆపు). An ON skill gets a విరామం (pause) in one tap; a
/// "when you ask" skill runs here.
class AskodoxSkillScreen extends ConsumerStatefulWidget {
  const AskodoxSkillScreen({super.key, required this.skillId});
  final String skillId;

  @override
  ConsumerState<AskodoxSkillScreen> createState() => _SkillState();
}

class _SkillState extends ConsumerState<AskodoxSkillScreen> {
  AskodoxSkill? _skill;
  Object? _error;
  bool _busy = false;
  String _ran = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    // After initState: the language is read from the screen, which is not ready inside initState itself.
    unawaited(Future<void>.microtask(_load));
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final j = await _repo.skill(widget.skillId, te: _te);
      if (mounted) setState(() => _skill = AskodoxSkill.fromJson(j));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _tell(Object error) {
    if (!mounted) return;
    final text = error is AskodoxPosException ? askodoxSkillReason(error.message(_te)) : (askodoxWords(_te, 'కాలేదు. మళ్ళీ.', 'Did not work. Try again.'));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _act(String act, {String said = ''}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final j = await _repo.skillAct(widget.skillId, act, te: _te, said: said);
      if (!mounted) return;
      if (act == 'remove') {
        context.go('/skills');
        return;
      }
      if (act == 'run') {
        setState(() => _ran = '${j['message'] ?? ''}'.trim().isEmpty
            ? (askodoxWords(_te, 'నడిపాను. చెప్పాల్సింది ఏమీ లేదు.', 'Ran it. Nothing to tell this time.'))
            : '${j['message']}');
        await _load();
        return;
      }
      setState(() => _skill = AskodoxSkill.fromJson(j));
    } catch (e) {
      _tell(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _time(String at) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final j = await _repo.skillTime(widget.skillId, at, te: _te);
      if (mounted) setState(() => _skill = AskodoxSkill.fromJson(j));
    } catch (e) {
      _tell(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// కాదు: the mic is ready at once -- say what to change; or simply take ASKODOX's next guess.
  Future<void> _no() async {
    final te = _te;
    final said = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AskodoxLook.sheet,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(askodoxWords(te, 'ఏం మార్చాలో చెప్పండి', 'Say what to change'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(color: AskodoxLook.accent, shape: BoxShape.circle),
              child: IconTheme(
                data: const IconThemeData(color: AskodoxLook.onAccent, size: 34),
                child: AskodoxQuestionMic(
                  key: const Key('askodoxSkillNoMic'),
                  onText: (t) => Navigator.of(sheet).pop(t),
                  lang: te ? 'te' : 'en',
                  followCentre: false,
                  always: true,
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                key: const Key('askodoxSkillNextGuess'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => Navigator.of(sheet).pop(''),
                child: Text(askodoxWords(te, 'తర్వాతి అంచనా చూపించు', 'Show the next guess')),
              ),
            ),
          ]),
        ),
      ),
    );
    if (said == null) return;
    await _act('no', said: said);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final skill = _skill;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(_te, 'ఆటో పని', 'Auto job')),
        actions: [
          if (skill != null)
            TextButton(
              key: const Key('askodoxSkillMenu'),
              onPressed: _busy
                  ? null
                  : () async {
                      if (await askodoxAskYes(context, askodoxWords(te, 'ఈ ఆటో పని తీసేయాలా?', 'Remove this auto job?'), te: te)) {
                        unawaited(_act('remove'));
                      }
                    },
              child: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
            ),
        ],
      ),
      body: SafeArea(child: _body(te, skill)),
    );
  }

  Widget _body(bool te, AskodoxSkill? skill) {
    if (_error != null) {
      final text = _error is AskodoxPosException ? (_error as AskodoxPosException).message(te) : (askodoxWords(te, 'తెరవలేకపోయాం.', 'Could not open it.'));
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text, textAlign: TextAlign.center),
          const SizedBox(height: 10),
          FilledButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );
    }
    if (skill == null) return const AskodoxPageLoading();
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _card(te, skill),
            ),
          ),
        ),
      ),
      _buttons(te, skill),
    ]);
  }

  Widget _card(bool te, AskodoxSkill s) => Container(
        key: const Key('askodoxSkillCard'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            s.isDraft
                ? (s.isKit
                    ? (askodoxWords(te, 'కొత్త కిట్ రెడీ · మీ అవును కోసం', 'New kit ready · waiting for your yes'))
                    : (askodoxWords(te, 'కొత్త ఆటో పని సిద్ధం చేశాను', 'I made a new auto job')))
                : askodoxSkillStatusText(s.status, te: te),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText),
          ),
          const SizedBox(height: 6),
          Text(s.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.3)),
          const SizedBox(height: 4),
          Text(askodoxSkillKindText(s.kind, te: te), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
          const SizedBox(height: 12),
          for (var i = 0; i < s.lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 22,
                  child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
                ),
                Expanded(child: Text(s.lines[i], style: const TextStyle(fontSize: 15, height: 1.45))),
              ]),
            ),
          if (s.chips.isNotEmpty && !s.isPaused) ...[
            const SizedBox(height: 6),
            Text(askodoxWords(te, 'సమయం మార్చాలంటే నొక్కండి', 'Tap to change the time'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in s.chips)
                ChoiceChip(
                  key: Key('askodoxSkillTime-$c'),
                  label: Text(c),
                  selected: c == s.at,
                  onSelected: _busy || c == s.at ? null : (_) => unawaited(_time(c)),
                ),
            ]),
          ],
          if (s.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(10)),
              child: Text(s.notes.join(' · '), style: TextStyle(fontSize: 12, height: 1.5, color: AskodoxLook.muted)),
            ),
          ],
          if (_ran.isNotEmpty || s.lastMessage.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'చివరిసారి', 'Last time'), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            const SizedBox(height: 4),
            Text(_ran.isNotEmpty ? _ran : s.lastMessage, key: const Key('askodoxSkillLast'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ],
          for (final d in s.drafts) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(border: Border.all(color: AskodoxLook.line), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(child: Text(d, style: const TextStyle(fontSize: 14, height: 1.45))),
                IconButton(
                  tooltip: 'Copy',
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: d));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(askodoxWords(te, 'కాపీ అయింది. మీరే పంపండి.', 'Copied. Send it yourself.'))));
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                ),
              ]),
            ),
          ],
        ]),
      );

  Widget _buttons(bool te, AskodoxSkill s) {
    final yesStyle = FilledButton.styleFrom(
      backgroundColor: AskodoxLook.accentText,
      foregroundColor: AskodoxLook.sheet,
      minimumSize: const Size.fromHeight(52),
    );
    final outline = OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52));
    final List<Widget> row;
    if (s.isDraft) {
      row = [
        Expanded(
          flex: 7,
          child: FilledButton(
            key: const Key('askodoxSkillYes'),
            style: yesStyle,
            onPressed: _busy ? null : () => unawaited(_act('yes')),
            child: Text(askodoxWords(te, 'అవును', 'Yes'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 5,
          child: OutlinedButton(
            key: const Key('askodoxSkillNo'), // సరిచెయ్యి: registry key kept (its job: say the change)
            style: outline,
            onPressed: _busy || !s.canRedo ? null : () => unawaited(_no()),
            child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 5,
          child: OutlinedButton(
            key: const Key('askodoxSkillStop'), // కాదు: paused, nothing lost (the server keeps 'stop')
            style: outline,
            onPressed: _busy ? null : () => unawaited(_act('stop')),
            child: Text(askodoxWords(te, 'కాదు', 'No')),
          ),
        ),
      ];
    } else if (s.isOn && s.isKit) {
      row = [
        Expanded(
          child: FilledButton(
            key: const Key('askodoxSkillKitSetup'),
            style: yesStyle,
            onPressed: () => context.push(s.nextRoute.isEmpty ? '/me/auto-setup' : s.nextRoute),
            child: Text(askodoxWords(te, 'ఇప్పుడు షాప్ సెటప్', 'Set up the shop now')),
          ),
        ),
      ];
    } else if (s.isOn) {
      row = [
        if (s.runsOnAsk) ...[
          Expanded(
            flex: 7,
            child: FilledButton(
              key: const Key('askodoxSkillRun'),
              style: yesStyle,
              onPressed: _busy ? null : () => unawaited(_act('run')),
              child: Text(askodoxWords(te, 'ఇప్పుడే నడుపు', 'Run it now')),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          flex: 5,
          child: OutlinedButton(
            key: const Key('askodoxSkillStop'),
            style: outline,
            onPressed: _busy ? null : () => unawaited(_act('stop')),
            child: Text(askodoxWords(te, 'విరామం', 'Pause')),
          ),
        ),
      ];
    } else {
      row = [
        Expanded(
          child: FilledButton(
            key: const Key('askodoxSkillResume'),
            style: yesStyle,
            onPressed: _busy ? null : () => unawaited(_act('resume')),
            child: Text(askodoxWords(te, 'మళ్ళీ మొదలుపెట్టు', 'Start again')),
          ),
        ),
      ];
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      // The new look: no white strip, the mic stands on the page itself.
        decoration: AskodoxLook.fresh ? null : BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.line))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        const SizedBox(height: 6),
        Row(children: row),
      ]),
    );
  }
}

/// నా ఆటో పనులు (design board 4; was "నా skills", renamed after a tester did not understand it): every skill ASKODOX made for me with its on / off, plus ready skills the judge agent
/// gave to everyone (one tap -> my own preview). Nothing here is typed: a new skill is asked in the Home chat.
class AskodoxMySkillsScreen extends ConsumerStatefulWidget {
  const AskodoxMySkillsScreen({super.key});

  @override
  ConsumerState<AskodoxMySkillsScreen> createState() => _MySkillsState();
}

class _MySkillsState extends ConsumerState<AskodoxMySkillsScreen> {
  List<AskodoxSkill>? _skills;
  List<AskodoxJson> _ready = const [];
  Object? _error;
  String _busyId = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    // After initState: the language is read from the screen, which is not ready inside initState itself.
    unawaited(Future<void>.microtask(_load));
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final j = await _repo.mySkills(te: _te);
      if (!mounted) return;
      setState(() {
        _skills = [
          for (final s in (j['skills'] as List? ?? const []))
            if (s is Map) AskodoxSkill.fromJson(s.cast<String, Object?>())
        ];
        _ready = [for (final r in (j['ready'] as List? ?? const [])) if (r is Map) r.cast<String, Object?>()];
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _switch(AskodoxSkill s, bool on) async {
    setState(() => _busyId = s.id);
    try {
      await _repo.skillAct(s.id, on ? 'resume' : 'stop', te: _te);
      await _load();
    } catch (e) {
      if (mounted && e is AskodoxPosException) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(_te))));
      }
    } finally {
      if (mounted) setState(() => _busyId = '');
    }
  }

  Future<void> _useReady(String templateId) async {
    setState(() => _busyId = templateId);
    try {
      final j = await _repo.skillFromReady(templateId, te: _te);
      if (mounted) context.push('/skills/${j['id']}');
    } catch (e) {
      if (mounted && e is AskodoxPosException) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(_te))));
      }
    } finally {
      if (mounted) setState(() => _busyId = '');
    }
  }

  void _ask(String text) {
    final said = text.trim();
    if (said.isEmpty) return;
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(said);
    context.go('/');
  }

  /// An example chip: ASKODOX makes that auto job as a draft and opens it (yes / no / stop there).
  Future<void> _tryExample(String words) async {
    if (_busyId.isNotEmpty) return;
    setState(() => _busyId = 'example:$words');
    try {
      final j = await _repo.skillDraft(words, te: _te);
      if (!mounted) return;
      await context.push('/skills/${j['id']}');
      if (mounted) unawaited(_load());
    } catch (e) {
      if (!mounted) return;
      final text = e is AskodoxPosException
          ? askodoxSkillReason(e.message(_te))
          : (askodoxWords(_te, 'ఇప్పుడు కాలేదు. మళ్ళీ నొక్కండి.', 'Could not make it now. Tap again.'));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } finally {
      if (mounted) setState(() => _busyId = '');
    }
  }

  /// What this page is for, in one plain card, with examples to start from (tester 2026-12-11).
  Widget _intro(bool te) => Container(
        key: const Key('askodoxAutoJobsIntro'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AskodoxTeach(
            id: 'auto-jobs',
            te: te,
            child: Text(
              askodoxWords(te, 'ఒక్కసారి చెప్పండి, ASKODOX రోజూ తనే చేస్తుంది: గుర్తు చేయడం, ధరలు చెప్పడం, లిస్టులు. మీరు "అవును" అంటేనే మొదలవుతుంది.', 'Say a job once and ASKODOX does it by itself every day: reminders, prices, lists. It starts only after your "yes".'),
              style: const TextStyle(fontSize: 15, height: 1.45, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 10),
          Text(askodoxWords(te, 'ఉదాహరణ నొక్కి చూడండి:', 'Tap an example to see it:'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, ex) in askodoxAutoJobExamples.indexed)
              ActionChip(
                key: Key('askodoxAutoJobExample-$i'),
                label: _busyId == 'example:${te ? ex.$1 : askodoxInWords(ex.$2)}'
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(te ? ex.$1 : askodoxInWords(ex.$2)),
                onPressed: _busyId.isEmpty ? () => unawaited(_tryExample(te ? ex.$1 : askodoxInWords(ex.$2))) : null,
              ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా ఆటో పనులు', 'My auto jobs'))),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: _body(te)),
          _micBar(te),
        ]),
      ),
    );
  }

  Widget _body(bool te) {
    if (_error != null) {
      final text = _error is AskodoxPosException ? (_error as AskodoxPosException).message(te) : (askodoxWords(te, 'తెరవలేకపోయాం.', 'Could not open.'));
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text, textAlign: TextAlign.center),
          const SizedBox(height: 10),
          FilledButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );
    }
    final skills = _skills;
    if (skills == null) return const AskodoxPageLoading();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          _intro(te),
          const SizedBox(height: 16),
          Text(askodoxWords(te, 'మీ ఆటో పనులు', 'Your automatic jobs'),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.muted)),
          const SizedBox(height: 8),
          if (skills.isEmpty)
            Padding(
              key: const Key('askodoxMySkillsEmpty'),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                askodoxWords(te, 'ఇంకా ఏదీ లేదు. పైన ఒక ఉదాహరణ నొక్కండి, లేదా కింద మైక్‌లో మీ పని చెప్పండి.', 'Nothing yet. Tap an example above, or say your own job on the mic below.'),
                style: const TextStyle(fontSize: 15, height: 1.5),
              ),
            ),
          for (final s in skills) _row(te, s),
          if (_ready.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(askodoxWords(te, 'అందరికీ రెడీ ఉన్నవి', 'Ready for everyone'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.muted)),
            const SizedBox(height: 8),
            for (final r in _ready)
              Card(
                key: Key('askodoxReadySkill-${r['id']}'),
                color: AskodoxLook.cardA,
                child: ListTile(
                  title: Text('${r['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: '${r['about'] ?? ''}'.isEmpty ? null : Text('${r['about']}'),
                  trailing: _busyId == '${r['id']}'
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                      : FilledButton(
                          onPressed: () => unawaited(_useReady('${r['id']}')),
                          child: Text(askodoxWords(te, 'చూడు', 'See it')),
                        ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _row(bool te, AskodoxSkill s) => Card(
        key: Key('askodoxMySkill-${s.id}'),
        color: AskodoxLook.cardA,
        child: ListTile(
          onTap: () async {
            await context.push('/skills/${s.id}');
            if (mounted) unawaited(_load());
          },
          title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${askodoxSkillStatusText(s.status, te: te)} · ${askodoxSkillKindText(s.kind, te: te)}'),
          trailing: s.isDraft
              ? const Icon(Icons.chevron_right_rounded)
              : _busyId == s.id
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Switch(
                      key: Key('askodoxMySkillSwitch-${s.id}'),
                      value: s.isOn,
                      onChanged: (v) => unawaited(_switch(s, v)),
                    ),
        ),
      );

  Widget _micBar(bool te) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
        decoration: BoxDecoration(
            color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(22), border: Border.all(color: AskodoxLook.line)),
        child: Row(children: [
          Container(
            decoration: BoxDecoration(color: AskodoxLook.accent, shape: BoxShape.circle),
            child: IconTheme(
              data: const IconThemeData(color: AskodoxLook.onAccent),
              child: AskodoxQuestionMic(
                  key: const Key('askodoxMySkillsMic'), onText: _ask, lang: te ? 'te' : 'en', followCentre: false, always: true),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              askodoxWords(te, 'ఏ పని కావాలో చెప్పండి… “టమాటా ధర తగ్గితే ఉదయం చెప్పు”', 'Say the job… “tell me when tomatoes get cheap”'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted),
            ),
          ),
        ]),
      );
}
