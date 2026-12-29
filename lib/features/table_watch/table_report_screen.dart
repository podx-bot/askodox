import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/async/within.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import 'table_watch_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/more_note.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-12-09 ("123 do", after an AI restaurant camera reel): the day's table report -- how many times the tables
/// filled, how long people sat, how fast tables were cleaned, the busiest hour, each table, the waiting list.
/// Counts only of what the app saw (billed table orders, "they left", the waiting list); no money.
class AskodoxTableReportScreen extends ConsumerStatefulWidget {
  const AskodoxTableReportScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxTableReportScreen> createState() => _AskodoxTableReportScreenState();
}

class _AskodoxTableReportScreenState extends ConsumerState<AskodoxTableReportScreen> {
  int _days = 1;
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).tableReport(widget.businessId, _days);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = out;
        _error = null;
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn)) setState(() => _error = e);
    }
  }

  void _pick(int days) {
    if (days == _days) return;
    setState(() {
      _days = days;
      _data = _error = null;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    return Scaffold(
      key: const Key('askodoxTableReportPage'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'టేబుల్ రిపోర్ట్', 'Table report'))),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Wrap(spacing: 8, children: [
            ChoiceChip(
              key: const Key('askodoxTableReportToday'),
              label: Text(askodoxWords(te, 'ఈ రోజు', 'Today')),
              selected: _days == 1,
              onSelected: (_) => _pick(1),
            ),
            ChoiceChip(
              key: const Key('askodoxTableReportWeek'),
              label: Text(askodoxWords(te, '7 రోజులు', '7 days')),
              selected: _days == 7,
              onSelected: (_) => _pick(7),
            ),
          ]),
          const SizedBox(height: 12),
          if (_error != null && data == null)
            AskodoxPosError(error: _error!, onRetry: _load)
          else if (data == null)
            const Padding(padding: EdgeInsets.all(32), child: AskodoxPageLoading())
          else
            ..._body(data, te),
        ]),
      ),
    );
  }

  List<Widget> _body(AskodoxJson d, bool te) {
    final tables = askodoxPosList(d['tables']);
    final hours = [for (final h in askodoxPosList(d['hours'])) if (askodoxPosInt(h['turns']) > 0) h];
    final top = hours.fold<int>(1, (m, h) => askodoxPosInt(h['turns']) > m ? askodoxPosInt(h['turns']) : m);
    final busy = d['busiest_hour'];
    final wait = askodoxPosMap(d['waitlist']);
    Widget number(String key, String value, String label) => Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value,
                    key: Key(key),
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures)),
                Text(label, style: TextStyle(color: AskodoxLook.muted, fontSize: 12.5)),
              ]),
            ),
          ),
        );
    return [
      Row(children: [
        number('askodoxTableReportTurns', '${askodoxPosInt(d['turns'])}', askodoxWords(te, 'సార్లు నిండాయి', 'Times filled')),
        number('askodoxTableReportSit', '${askodoxPosInt(d['avg_sit_minutes'])}m', askodoxWords(te, 'సగటు కూర్చున్నది', 'Avg. sitting time')),
        number('askodoxTableReportClean', '${askodoxPosInt(d['avg_clean_minutes'])}m', askodoxWords(te, 'శుభ్రానికి సగటు', 'Avg. cleaning time')),
      ]),
      const SizedBox(height: 12),
      Text(
          busy == null
              ? (askodoxWords(te, 'టేబుల్ బిల్లులు వచ్చాక ఇక్కడ కనిపిస్తాయి.', 'Billed tables show here.'))
              : (te
                  ? 'ఎక్కువ రద్దీ: ${askodoxTableHour(askodoxPosInt(busy))} గంట'
                  : askodoxFill('Busiest hour: {0}', [askodoxTableHour(askodoxPosInt(busy))])),
          key: const Key('askodoxTableReportBusy'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      if (hours.isNotEmpty)
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final h in hours)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text('${askodoxPosInt(h['turns'])}', style: const TextStyle(fontSize: 12)),
                    Container(
                      height: 80 * askodoxPosInt(h['turns']) / top,
                      decoration: BoxDecoration(
                        color: askodoxPosInt(h['hour']) == askodoxPosInt(busy) ? AskodoxLook.accent : AskodoxLook.accentText,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    Text('${askodoxPosInt(h['hour'])}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                  ]),
                ),
              ),
          ]),
        ),
      const SizedBox(height: 12),
      Text(askodoxWords(te, 'ప్రతి టేబుల్', 'Each table'), style: const TextStyle(fontWeight: FontWeight.w800)),
      for (final t in tables)
        ListTile(
          key: ValueKey('askodoxTableReportRow-${t['table_id']}'),
          contentPadding: EdgeInsets.zero,
          title: Text('${t['name']}'),
          trailing: Text(te
              ? '${askodoxPosInt(t['turns'])} సార్లు · సగటు ${askodoxPosInt(t['avg_minutes'])}m'
              : askodoxFill('{0} times · avg {1} min', [askodoxPosInt(t['turns']), askodoxPosInt(t['avg_minutes'])])),
        ),
      const SizedBox(height: 8),
      Text(
          te
              ? 'వేచి ఉన్నవారు: ${askodoxPosInt(wait['added'])} · కూర్చున్నారు ${askodoxPosInt(wait['seated'])} · '
                  'వెళ్ళిపోయారు ${askodoxPosInt(wait['left'])} · సగటు వేచి ఉన్నది ${askodoxPosInt(wait['avg_wait_minutes'])}m'
              : askodoxFill('Waiting list: {0} · sat {1} · left {2} · avg wait {3} min', [askodoxPosInt(wait['added']), askodoxPosInt(wait['seated']), askodoxPosInt(wait['left']), askodoxPosInt(wait['avg_wait_minutes'])]),
          key: const Key('askodoxTableReportWait')),
      Text(
          te
              ? 'ఆర్డర్ లేకుండా వెళ్ళినవాళ్ళు: ${askodoxPosInt(d['left_without_order'])}'
              : askodoxFill('People who left without ordering: {0}', [askodoxPosInt(d['left_without_order'])]),
          key: const Key('askodoxTableReportLeft')),
      const SizedBox(height: 12),
      AskodoxMoreNote(key: const Key('askodoxTableReportNote'), te: te, title: askodoxWords(te, 'ఇందులో ఏవి లెక్కించాం', 'What is counted here'), lines: [
            askodoxWords(te, 'యాప్ చూసినవి మాత్రమే లెక్కలో ఉంటాయి: టేబుల్ మీద బిల్లు అయిన ఆర్డర్లు, "వెళ్ళిపోయారు", వెయిటింగ్ లిస్ట్. '
                'టేబుల్ లేకుండా కౌంటర్‌లో బిల్లు వేసినవి ఇందులో రావు.', 'Only what the app saw is counted: orders billed on a table, "they left", the waiting list. '
                'Counter bills made without the table are not in it.'),
          ]),
    ];
  }
}
