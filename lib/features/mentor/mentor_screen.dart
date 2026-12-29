import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import 'mentor_logic.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/more_note.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// ASKODOX Mentor (owner 2026-12-07, after the Founder OS plugin): a mentor for a shop owner, someone starting a
/// business, a job seeker / giver, and anyone's own money. The server reads the person's REAL facts (the shop's week,
/// its agents, what they told ASKODOX, the page they came from), answers in a few lines and picks ONE ready setup;
/// the person only says అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). Words said on the bottom bar (the eye
/// bar) come to this page while it is in front. `/mentor` = everyone; `/pos/:id/mentor` = that shop's side first.
class AskodoxMentorScreen extends ConsumerStatefulWidget {
  const AskodoxMentorScreen({super.key, this.businessId, this.say = '', this.topic = '', this.from = ''});
  final String? businessId;
  final String say;
  final String topic;

  /// The page the person was on (the eye bar's page), so the mentor knows what they were looking at.
  final String from;

  @override
  ConsumerState<AskodoxMentorScreen> createState() => _MentorState();
}

class _MentorState extends ConsumerState<AskodoxMentorScreen> {
  Map<String, Object?>? _overview;
  Object? _error;
  String _side = 'start';
  String? _shop;
  AskodoxMentorAnswer? _answer;
  List<AskodoxMentorSetup> _others = const [];
  bool _asking = false;
  String _note = '';
  final _box = TextEditingController();

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang => Localizations.localeOf(context).languageCode;
  String get _pattern => widget.businessId == null ? '/mentor' : '/pos/:id/mentor';

  @override
  void initState() {
    super.initState();
    _shop = widget.businessId;
    if (_shop != null) _side = 'business';
    AskodoxEyeBarWords.take(_pattern, _onWords);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_pattern, _onWords);
    _box.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/mentor');
      if (!mounted) return;
      if (out is! ApiSuccess<Map<String, Object?>>) {
        setState(() => _error = 'load');
        return;
      }
      final data = out.data;
      final sides = askodoxMentorSidesOf(data);
      final shops = (data['shops'] as List?)?.whereType<Map>().toList() ?? const [];
      setState(() {
        _overview = data;
        if (_shop == null && sides.contains('business') && shops.isNotEmpty && widget.topic.isEmpty) {
          _side = 'business';
          _shop = '${shops.first['id']}';
        }
        if (!sides.contains(_side) && sides.isNotEmpty) _side = sides.first;
      });
      if (widget.say.trim().isNotEmpty) {
        unawaited(_ask(text: widget.say));
      } else if (widget.topic.isNotEmpty) {
        unawaited(_ask(topic: widget.topic));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _say(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await ref.read(askodoxAnswerSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
  }

  /// Words from the bottom bar: a yes / change / no answers the advice on screen; anything else is a new question.
  void _onWords(String text) {
    final choice = askodoxMentorChoiceOf(text);
    if (choice.isNotEmpty && _answer != null) {
      unawaited(_choose(choice));
    } else {
      unawaited(_ask(text: text));
    }
  }

  Future<void> _ask({String text = '', String topic = ''}) async {
    if (_asking) return;
    setState(() {
      _asking = true;
      _note = '';
      _others = const [];
    });
    try {
      final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/mentor/ask', body: {
        'text': text.trim(),
        'topic': topic,
        'shop': (_side == 'business' || topic.isEmpty) ? (_shop ?? '') : '',
        'language': _lang,
        'page': widget.from,
      });
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        final answer = AskodoxMentorAnswer.from(out.data, te: _te);
        setState(() => _answer = answer);
        unawaited(_say(askodoxMentorSpeech(answer, te: _te)));
      } else if (out is ApiError<Map<String, Object?>>) {
        final low = out.failure.statusCode == 402;
        setState(() => _note = low
            ? (askodoxWords(_te, 'బిజినెస్ సలహాకి AI Credits అయిపోయాయి. రీఛార్జ్ చేసి మళ్ళీ అడగండి.', 'AI Credits ran out for business advice. Recharge and ask again.'))
            : out.failure.localizedMessage(_lang));
      }
    } catch (_) {
      if (mounted) setState(() => _note = askodoxWords(_te, 'ఇంటర్నెట్ చూసి మళ్ళీ అడగండి.', 'Check the internet and ask again.'));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _choose(String choice) async {
    final answer = _answer;
    if (answer == null) return;
    Map<String, Object?> data = const {};
    try {
      final out = await ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/me/mentor/${answer.id}/choice', body: {'choice': askodoxMentorServerChoice(choice)});
      if (out is ApiSuccess<Map<String, Object?>>) data = out.data;
    } catch (_) {}
    if (!mounted) return;
    switch (choice) {
      case 'yes':
        _open(AskodoxMentorSetup.from(data['setup'], te: _te) ?? answer.setup);
      case 'edit': // సరిచెయ్యి: the other ready ways to pick from
        final others = askodoxMentorSetups(data['others'], te: _te);
        setState(() => _others = others.isEmpty ? answer.others : others);
        unawaited(_say(askodoxWords(_te, 'సరే. వేరే దారి ఎంచుకోండి, లేదా కింద ఏం కావాలో చెప్పండి.', 'OK. Pick another way, or say below what you need.')));
      default:
        setState(() {
          _answer = null;
          _others = const [];
        });
        unawaited(_say(askodoxWords(_te, 'సరే, ఏమీ చేయలేదు. ఏదైనా అడగాలంటే కింద చెప్పండి.', 'OK, nothing done. Ask below any time.')));
    }
  }

  void _open(AskodoxMentorSetup? setup) {
    if (setup == null) return;
    if (setup.opensPage) {
      unawaited(context.push(setup.route));
      return;
    }
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(setup.ask);
    context.go('/');
  }

  Future<void> _followUpAsked(Map follow) async {
    try {
      await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/mentor/${follow['id']}/followed', body: const {});
    } catch (_) {}
    final shop = '${follow['business_id'] ?? ''}';
    if (shop.isNotEmpty) {
      _side = 'business';
      _shop = shop;
    }
    if (mounted) setState(() => _overview = {...?_overview, 'follow_up': null});
    unawaited(_ask(text: '${follow[_te ? 'q_te' : 'q_en'] ?? ''}', topic: '${follow['topic'] ?? ''}'));
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'ASKODOX మెంటార్', 'ASKODOX Mentor')),
        actions: [
          IconButton(
            key: const Key('askodoxMentorHear'),
            tooltip: askodoxWords(te, 'మళ్ళీ వినిపించు', 'Hear it again'),
            onPressed: _answer == null ? null : () => unawaited(_say(askodoxMentorSpeech(_answer!, te: te))),
            icon: const Icon(Icons.volume_up_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: _body(te)),
          if (!askodoxEyeBarOn) _typeBox(te),
        ]),
      ),
    );
  }

  Widget _body(bool te) {
    final overview = _overview;
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(askodoxWords(te, 'మెంటార్ తెరవలేకపోయాం.', 'Could not open the mentor.')),
          const SizedBox(height: 10),
          FilledButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );
    }
    if (overview == null) return const AskodoxPageLoading();
    final sides = askodoxMentorSidesOf(overview);
    final topics = askodoxMentorTopics(overview, te: te).where((t) => t.side == _side).toList();
    final shops = (overview['shops'] as List?)?.whereType<Map>().toList() ?? const [];
    final follow = overview['follow_up'];
    return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 20), children: [
      AskodoxMoreNote(te: te, title: askodoxWords(te, 'మెంటార్ ఎలా సహాయం చేస్తుంది', 'What the mentor does'), lines: [
            askodoxWords(te, 'మీ నిజమైన లెక్కలు చూసి సలహా ఇస్తాను, దానికి సెటప్ కూడా రెడీ చేస్తాను. మీరు అవును / సరిచెయ్యి / కాదు చెప్తే చాలు. కింద బార్‌లో అడగండి లేదా మైక్ నొక్కి చెప్పండి.', 'I read your real numbers, give advice and get its setup ready. You only say yes / change / no. Ask in the bar below or tap the mic.'),
          ]),
      const SizedBox(height: 10),
      if (follow is Map)
        Container(
          key: const Key('askodoxMentorFollowUp'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.accentText, width: 2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxMentorFollowUp(overview, te: te), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('askodoxMentorFollowUpGo'),
              onPressed: () => unawaited(_followUpAsked(follow)),
              child: Text(askodoxWords(te, 'చూద్దాం', 'Let\'s see')),
            ),
          ]),
        ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final side in sides)
          ChoiceChip(
            key: Key('askodoxMentorSide-$side'),
            label: Text(askodoxMentorSideName(side, te: te)),
            selected: _side == side,
            onSelected: (_) => setState(() => _side = side),
          ),
      ]),
      if (_side == 'business' && shops.length > 1) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in shops)
            ChoiceChip(
              key: Key('askodoxMentorShop-${s['id']}'),
              label: Text('${s['name'] ?? ''}'),
              selected: _shop == '${s['id']}',
              onSelected: (_) => setState(() => _shop = '${s['id']}'),
            ),
        ]),
      ],
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final t in topics)
          ActionChip(
            key: Key('askodoxMentorTopic-${t.id}'),
            avatar: Icon(Icons.lightbulb_outline_rounded, size: 18, color: AskodoxLook.accentText),
            label: Text(t.name),
            onPressed: _asking ? null : () => unawaited(_ask(topic: t.id)),
          ),
      ]),
      const SizedBox(height: 14),
      if (_asking) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (_note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(_note, key: const Key('askodoxMentorNote'), style: TextStyle(color: AskodoxLook.text, fontSize: 15)),
        ),
      if (_answer != null && !_asking) _answerCard(_answer!, te),
    ]);
  }

  Widget _answerCard(AskodoxMentorAnswer a, bool te) => Container(
        key: const Key('askodoxMentorAnswer'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (a.question.isNotEmpty)
            Text(a.question, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          const SizedBox(height: 8),
          for (final line in a.lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                    padding: EdgeInsets.only(top: 3), child: Icon(Icons.check_circle_rounded, size: 18, color: AskodoxLook.accentText)),
                const SizedBox(width: 8),
                Expanded(child: Text(line, style: TextStyle(fontSize: 16, height: 1.45, color: AskodoxLook.text))),
              ]),
            ),
          if (a.steps.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(askodoxWords(te, 'ఈ వారం చేయాల్సినవి', 'This week'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            for (var i = 0; i < a.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('${i + 1}. ${a.steps[i]}', style: const TextStyle(fontSize: 15, height: 1.4)),
              ),
          ],
          if (a.askBack.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(a.askBack, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
          ],
          if (a.setup != null) ...[
            const SizedBox(height: 12),
            Text(
              te ? '${a.setup!.label} -- రెడీ చేయనా?' : askodoxFill('{0} -- shall I get it ready?', [a.setup!.label]),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                flex: 2,
                child: FilledButton(
                  key: const Key('askodoxMentorYes'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent, minimumSize: const Size(0, 52)),
                  onPressed: () => unawaited(_choose('yes')),
                  child: Text(askodoxWords(te, 'అవును', 'Yes'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                // సరిచెయ్యి (registry key 'askodoxMentorNo' kept: its job, the other ways, is this button's).
                child: OutlinedButton(
                  key: const Key('askodoxMentorNo'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () => unawaited(_choose('edit')),
                  child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                // కాదు (registry key 'askodoxMentorStop' moved here): closes the advice, nothing done.
                child: TextButton(
                  key: const Key('askodoxMentorStop'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: () => unawaited(_choose('no')),
                  child: Text(askodoxWords(te, 'కాదు', 'No')),
                ),
              ),
            ]),
          ],
          if (_others.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'వేరే దారులు', 'Other ways'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final o in _others)
                ActionChip(key: Key('askodoxMentorOther-${o.id}'), label: Text(o.label), onPressed: () => _open(o)),
            ]),
          ],
        ]),
      );

  /// Only when the bottom eye bar is switched off: the same Claude-style bar as every chat box (owner 2026-12-12).
  Widget _typeBox(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: AskodoxPageChatBar(
          keyPrefix: 'askodoxMentor',
          fieldKey: const Key('askodoxMentorBox'),
          controller: _box,
          lang: te ? 'te' : 'en',
          hint: askodoxWords(te, 'మీ ప్రశ్న రాయండి…', 'Type your question…'),
          onSend: _onWords,
        ),
      );
}
