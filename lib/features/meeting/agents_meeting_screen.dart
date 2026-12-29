import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/async/within.dart';
import '../../core/ui/askodox_breakpoints.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../home/presentation/question_mic.dart';
import '../money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import 'meeting_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Agents Meeting (owner 2026-12-04, reference: a voice "team update meeting"; design canvas XihJBk8qG1vv3md6rwWirN).
/// The person's OWN agents report what happened and each asks ONE yes / no. Nothing to set up: the agents come from
/// what the person already does. "Yes" opens the page where that step is ready; "No" hides it for today. The mic hands
/// any new work to the Home chat. `/meeting` = my side; `/pos/:id/meeting` = that shop. Phone = one column, tablet /
/// iPad = 2-3 columns.
class AskodoxAgentsMeetingScreen extends ConsumerStatefulWidget {
  const AskodoxAgentsMeetingScreen({super.key, this.businessId});
  final String? businessId;

  @override
  ConsumerState<AskodoxAgentsMeetingScreen> createState() => _MeetingState();
}

class _MeetingState extends ConsumerState<AskodoxAgentsMeetingScreen> {
  Map<String, Object?>? _data;
  Object? _error;
  String? _shop;
  Set<String> _no = {};
  bool _spoken = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _scope => _shop == null ? 'me' : 'shop-$_shop';

  @override
  void initState() {
    super.initState();
    _shop = widget.businessId;
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final no = prefs.getStringList(askodoxMeetingNoKey(_scope, DateTime.now())) ?? const [];
      final data = _shop == null ? await _repo.myMeeting() : await _repo.shopMeeting(_shop!);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = data;
        _no = no.toSet();
      });
      if (!_spoken) {
        _spoken = true;
        unawaited(_say(askodoxMeetingSpeech(data, te: _te)));
      }
    } catch (e) {
      if (mounted && _latest.isNow(turn)) setState(() => _error = e);
    }
  }

  Future<void> _say(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await ref.read(askodoxAnswerSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
  }

  Future<void> _sayNo(AskodoxMeetingAgent a) async {
    setState(() => _no = {..._no, a.id});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(askodoxMeetingNoKey(_scope, DateTime.now()), _no.toList());
  }

  /// New work for any agent = the same words go to the Home chat, which does the work and asks a short confirmation.
  void _tell(String text) {
    final said = text.trim();
    if (said.isEmpty) return;
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(said);
    context.go('/');
  }

  /// సరిచెయ్యి: the agent's words go into the Home chat's box, ready to be changed; nothing is sent until the person sends.
  void _edit(AskodoxMeetingAgent a) {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.edit(a.ask);
    context.go('/');
  }

  void _switch(String? shop) {
    if (shop == _shop) return;
    setState(() {
      _shop = shop;
      _spoken = false;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final shops = ref.watch(askodoxMyShopsProvider).valueOrNull ?? const <AskodoxJson>[];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'ఈ రోజు మీటింగ్', 'Today\'s meeting')),
        actions: [
          IconButton(
            key: const Key('askodoxMeetingReplay'),
            tooltip: askodoxWords(te, 'మళ్ళీ వినిపించు', 'Hear it again'),
            onPressed: _data == null ? null : () => unawaited(_say(askodoxMeetingSpeech(_data!, te: te))),
            icon: const Icon(Icons.volume_up_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (shops.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: const Key('askodoxMeetingSide-me'),
                      label: Text(askodoxWords(te, 'నేను', 'Me')),
                      selected: _shop == null,
                      onSelected: (_) => _switch(null),
                    ),
                  ),
                  for (final s in shops)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: Key('askodoxMeetingSide-${s['id']}'),
                        label: Text('${s['name'] ?? ''}'),
                        selected: _shop == '${s['id']}',
                        onSelected: (_) => _switch('${s['id']}'),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(child: _body(te)),
          _micBar(te),
        ]),
      ),
    );
  }

  Widget _body(bool te) {
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(askodoxWords(te, 'Meeting తెరవలేకపోయాం.', 'Could not open the meeting.')),
          const SizedBox(height: 10),
          FilledButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );
    }
    final data = _data;
    if (data == null) return const AskodoxPageLoading();
    final agents = askodoxMeetingAgents(data, te: te, said: _no);
    if (agents.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(askodoxWords(te, 'ఈ రోజు అంతా బాగుంది. ఎదురుచూస్తున్న పని లేదు.', 'All good today. Nothing waiting.'),
              key: const Key('askodoxMeetingAllGood'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final cols = askodoxGridColumns(box.maxWidth, minTile: 340, min: 1, max: 3);
      final width = (box.maxWidth - 24 - (cols - 1) * 12) / cols;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Wrap(spacing: 12, runSpacing: 12, children: [
          for (final a in agents) SizedBox(width: width, child: _card(a, te)),
        ]),
      );
    });
  }

  Widget _card(AskodoxMeetingAgent a, bool te) => Container(
        key: Key('askodoxMeetingAgent-${a.id}'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: a.asks ? AskodoxLook.accentText : AskodoxLook.line, width: a.asks ? 2 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: a.asks ? AskodoxLook.accent : AskodoxLook.accentText, shape: BoxShape.circle),
              child: Icon(_icon(a.id), color: AskodoxLook.sheet, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(a.name, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
            ),
            IconButton(
              tooltip: askodoxWords(te, 'వినిపించు', 'Hear it'),
              onPressed: () => unawaited(_say('${a.report} ${a.ask}')),
              icon: Icon(Icons.play_circle_outline_rounded, color: AskodoxLook.muted),
            ),
          ]),
          const SizedBox(height: 8),
          Text(a.report, style: TextStyle(fontSize: 15, height: 1.45, color: AskodoxLook.text)),
          if (a.asks) ...[
            const SizedBox(height: 10),
            Text(a.ask, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: Key('askodoxMeetingYes-${a.id}'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accentText,
                      foregroundColor: AskodoxLook.sheet,
                      padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: () => context.push(a.yesRoute),
                  child: _word(askodoxWords(te, 'అవును', 'Yes'), bold: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: Key('askodoxMeetingEdit-${a.id}'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: () => _edit(a),
                  child: _word(askodoxWords(te, 'సరిచెయ్యి', 'Change')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: Key('askodoxMeetingNo-${a.id}'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: () => unawaited(_sayNo(a)),
                  child: _word(askodoxWords(te, 'కాదు', 'No')),
                ),
              ),
            ]),
          ] else if (a.route.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: Key('askodoxMeetingOpen-${a.id}'),
                onPressed: () => context.push(a.route),
                child: Text(askodoxWords(te, 'చూడు', 'Open')),
              ),
            ),
        ]),
      );

  /// One line on a small phone, whatever the language.
  Widget _word(String text, {bool bold = false}) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, softWrap: false, style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null));

  IconData _icon(String id) => switch (id) {
        'accounts' || 'cfo' => Icons.account_balance_wallet_rounded,
        'stock' => Icons.inventory_2_rounded,
        'marketing' => Icons.campaign_rounded,
        'orders' || 'my_orders' || 'habit' => Icons.receipt_long_rounded,
        'staff' || 'my_work' => Icons.groups_rounded,
        'cameras' => Icons.videocam_rounded,
        'advice' => Icons.lightbulb_rounded,
        'my_bills' => Icons.request_quote_rounded,
        'family' => Icons.family_restroom_rounded,
        _ => Icons.smart_toy_rounded,
      };

  Widget _micBar(bool te) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
        decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(22), border: Border.all(color: AskodoxLook.line)),
        child: Row(children: [
          Container(
            decoration: BoxDecoration(color: AskodoxLook.accent, shape: BoxShape.circle),
            child: IconTheme(
              data: const IconThemeData(color: AskodoxLook.onAccent),
              child: AskodoxQuestionMic(
                  key: const Key('askodoxMeetingMic'), onText: _tell, lang: te ? 'te' : 'en', followCentre: false, always: true),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              askodoxWords(te, 'ఏ ఏజెంట్‌కైనా పని చెప్పండి… “బాకీ వాళ్ళకి రిమైండర్ పంపు”', 'Tell any agent a job… “send the baaki reminders”'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted),
            ),
          ),
        ]),
      );
}
