import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_agent_screens.dart' show askodoxAgentIcon;
import '../../pos/presentation/pos_common.dart';
import 'agent_team_screens.dart' show askodoxAgentReason;
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../shared/widgets/guess_chips.dart';
import '../../../config/theme/askodox_look.dart';

/// Owner 2026-11-28 (agent team): the list is the team map (pending count, history, owner settings); OK inbox / History / Settings
/// are in `agent_team_screens.dart`.
/// Owner 2026-11-24 (3-step design, batch 24): the shop's AI agents `/pos/:id/agents` and one agent `/pos/:id/agents/:agent`.
/// List: top = how many proposals wait for approval, middle = ONE list of the agents my role may use, bottom = ONE big button
/// (review the approvals; owner / manager only). One agent: top = the question, middle = the answer + what it can do,
/// bottom = Ask (mic fills it). Answers come from the shop's own records; sensitive actions still wait for an owner /
/// manager. The old pages were removed 2026-12-11.
class AskodoxAgentsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxAgentsStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxAgentsStepsScreen> createState() => _AgentsStepsState();
}

class _AgentsStepsState extends ConsumerState<AskodoxAgentsStepsScreen> {
  AskodoxJson? _team;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final team = await _repo.agentTeam(widget.businessId);
      if (mounted) {
        setState(() {
          _team = team;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _team == null) setState(() => _error = e);
    }
  }

  Future<void> _open(String path) async {
    await context.push('/pos/${widget.businessId}/agents/$path');
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'నా టీమ్', 'My team');
    final team = _team;
    final settings = askodoxPosMap(team?['settings']);
    final owner = settings['is_owner'] == true;
    final more = [
      AskodoxStepMore('askodoxAgentsStepsLog', askodoxWords(te, 'చరిత్ర', 'History'), Icons.history_rounded, () => _open('log')),
      if (owner) AskodoxStepMore('askodoxAgentsStepsSettings', askodoxWords(te, 'టీమ్ సెట్టింగ్స్', 'Team settings'), Icons.tune_rounded, () => _open('settings')),
    ];
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    if (team == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final agents = askodoxPosList(team['agents']);
    final pending = (team['pending'] as num?)?.toInt() ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxAgentsSteps'),
      title: title,
      sub: askodoxWords(te, 'ప్రతి పనికి ఒక ఏజెంట్. పెద్ద నిర్ణయం మీదే.', 'One agent for each job. The big decision is yours.'),
      more: more,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepBigNumber('$pending',
              label: pending == 0 ? (askodoxWords(te, 'మీ OK కోసం ఏదీ ఆగలేదు ✓', 'Nothing is waiting for your OK ✓')) : (askodoxWords(te, 'మీ OK కోసం ఆగినవి', 'Waiting for your OK')),
              color: pending == 0 ? askodoxStepDone : askodoxStepWarn,
              size: 44),
          const SizedBox(height: 10),
          if (agents.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(askodoxWords(te, 'మీ పాత్రకి ఏజెంట్లు లేవు.', 'No agents for your role.'), textAlign: TextAlign.center)),
          for (final a in agents)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxAgentsStepsAgent-${a['id']}'),
              name: '${te ? a['name_te'] : askodoxInWords(a['name_en'])}',
              sub: a['enabled'] == false ? (askodoxWords(te, 'ఆఫ్‌లో ఉంది', 'Switched off')) : '${te ? a['about_te'] : askodoxInWords(a['about_en'])}',
              amount: '›',
              amountColor: askodoxStepMuted,
              onTap: () => a['enabled'] == false ? _open('settings') : _open('${a['id']}'),
            ),
          const SizedBox(height: 10),
          Text(
              askodoxWords(te, 'ఏజెంట్లు ఎప్పుడూ: డబ్బు కదపవు · కస్టమర్‌కి మెసేజ్ పంపవు · ఏదీ డిలీట్ చేయవు.', 'Agents never move money, message customers or delete anything.'),
              key: const Key('askodoxAgentsStepsRule'),
              style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
        ]),
      ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxAgentsStepsReview'),
        label: pending == 0 ? (askodoxWords(te, 'OK ఇన్‌బాక్స్', 'OK inbox')) : (te ? 'OK ఇన్‌బాక్స్ ($pending)' : askodoxFill('OK inbox ({0})', [pending])),
        icon: Icons.check_circle_outline,
        onPressed: () => _open('inbox'),
      ),
    );
  }
}

class AskodoxAgentStepsScreen extends ConsumerStatefulWidget {
  const AskodoxAgentStepsScreen({super.key, required this.businessId, required this.agent});
  final String businessId;
  final String agent;

  @override
  ConsumerState<AskodoxAgentStepsScreen> createState() => _AgentStepsState();
}

class _AgentStepsState extends ConsumerState<AskodoxAgentStepsScreen> {
  final _question = TextEditingController();
  final _note = TextEditingController();
  AskodoxJson? _answer;
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _question.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (!mounted) return;
    final te = _te;
    setState(() => _busy = true);
    try {
      final out = await _repo.agentAsk(widget.businessId, widget.agent, _question.text.trim(), te ? 'te' : 'en');
      if (mounted) setState(() => _answer = out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _propose(String action, AskodoxJson params) async {
    final te = _te;
    try {
      final out = await _repo.agentPropose(widget.businessId, widget.agent, action, params);
      if (!mounted) return;
      askodoxPosSnack(
          context,
          switch ('${out['status']}') {
            'DONE' => askodoxWords(te, 'అయింది.', 'Done.'),
            'PENDING_APPROVAL' => askodoxWords(te, 'ఓనర్ / మేనేజర్ ఒప్పుకోవడానికి పంపాం.', 'Sent for owner / manager approval.'),
            _ => '${askodoxWords(te, 'కాలేదు', 'Failed')}: ${askodoxAgentReason(out, te)}',
          });
      await _ask();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  static const _names = {
    'owner': 'ఓనర్ ఏజెంట్', 'sales': 'సేల్స్ ఏజెంట్', 'support': 'సపోర్ట్ ఏజెంట్', 'finance': 'డబ్బు లెక్కల ఏజెంట్',
    'inventory': 'స్టాక్ ఏజెంట్', 'hr': 'సిబ్బంది ఏజెంట్', 'tax': 'GST / టాక్స్ ఏజెంట్',
  };

  /// Ready questions for each agent (new look), so nobody has to think what to ask.
  static const _asks = <String, List<(String, String)>>{
    'owner': [('ఈ రోజు ఎలా ఉంది?', 'How is today going?'), ('ఎవరు బాకీ ఉన్నారు?', 'Who owes me?')],
    'sales': [('ఈ రోజు ఎవరికి కాల్ చేయాలి?', 'Who should I call today?'), ('కొత్త ఎంక్వైరీలు ఏవి?', 'Which enquiries are new?')],
    'support': [('ఏ ఫిర్యాదులు మిగిలాయి?', 'Which complaints are open?')],
    'finance': [('ఎవరు బాకీ ఉన్నారు?', 'Who owes me?'), ('ఈ రోజు వచ్చింది ఎంత?', 'How much came in today?')],
    'inventory': [('ఏ సరుకు తక్కువగా ఉంది?', 'What is running low?')],
    'hr': [('ఈ రోజు ఎవరు రాలేదు?', 'Who is absent today?')],
    'tax': [('ఈ నెల GST ఎంత?', 'How much GST this month?')],
  };

  Future<void> _writeNote(AskodoxJson params) async {
    final te = _te;
    _note.clear();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'నోట్ రాయండి', 'Write a note')),
        content: TextField(key: const Key('askodoxAgentStepsNote'), controller: _note, maxLength: 500, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్ చేయండి', 'Save'))),
        ],
      ),
    );
    if (ok != true || _note.text.trim().isEmpty || !mounted) return;
    await _propose('complaint_note', {...params, 'text': _note.text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final name = te && AskodoxLook.fresh && _names.containsKey(widget.agent)
        ? _names[widget.agent]!
        : '${widget.agent[0].toUpperCase()}${widget.agent.substring(1)} agent';
    final answer = _answer;
    return AskodoxStepScaffold(
      key: const Key('askodoxAgentSteps'),
      title: name,
      question: askodoxWords(te, 'ఏం అడగాలి?', 'What do you want to ask?'),
      hint: askodoxWords(te, 'ఉదా: ఈరోజు ఎవరికి కాల్ చేయాలి?', 'e.g. who should I call today?'),
      more: const [],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        TextField(
          key: const Key('askodoxAgentStepsQuestion'),
          controller: _question,
          onSubmitted: (_) => _ask(),
          decoration: InputDecoration(border: const OutlineInputBorder(), hintText: askodoxWords(te, 'ఇక్కడ రాయండి లేదా మైక్ నొక్కండి', 'Type here or tap the mic')),
        ),
        AskodoxGuessChips(box: _question, te: te, guesses: _asks[widget.agent] ?? _asks['owner']!, onPick: (_) => unawaited(_ask())),
        const SizedBox(height: 12),
        if (_busy) const LinearProgressIndicator(),
        if (answer != null) ...[
          Container(
            key: const Key('askodoxAgentStepsAnswer'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: askodoxStepGreenSoft, borderRadius: BorderRadius.circular(16)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${answer['answer'] ?? askodoxWords(te, 'ఈ ప్రశ్నకి షాప్ రికార్డుల్లో ఏమీ దొరకలేదు. ఇంకోలా అడగండి.', 'Nothing in the shop records for that. Ask it another way.')}', style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 6),
              Text(
                  answer['answer_source'] == 'ai'
                      ? (askodoxWords(te, 'షాప్ రికార్డులను AI మాటల్లో చెప్పింది.', 'AI re-worded your shop records.'))
                      : (askodoxWords(te, 'నేరుగా షాప్ రికార్డుల నుండి.', 'Straight from your shop records.')),
                  style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
              // The facts the AI re-worded (moved from the old agent page, tester advice 25).
              if (answer['answer_source'] == 'ai')
                for (final line in (answer['facts_text'] as List? ?? const []))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('· $line', style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
                  ),
            ]),
          ),
          const SizedBox(height: 10),
          for (final (i, s) in askodoxPosList(answer['suggestions']).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton.icon(
                key: ValueKey('askodoxAgentStepsSuggest-$i'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => s['action'] == 'complaint_note' ? _writeNote(askodoxPosMap(s['params'])) : _propose('${s['action']}', askodoxPosMap(s['params'])),
                icon: Icon(askodoxAgentIcon(widget.agent), size: 18),
                label: Text('${te ? s['label_te'] : askodoxInWords(s['label_en'])}'),
              ),
            ),
        ],
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxAgentStepsAsk'),
        label: askodoxWords(te, 'అడుగు', 'Ask'),
        icon: Icons.send_rounded,
        busy: _busy,
        onPressed: _ask,
        onSpoken: (said) {
          _question.text = said;
          unawaited(_ask());
        },
      ),
    );
  }
}
