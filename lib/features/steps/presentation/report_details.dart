import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../history/calm_words.dart';
import '../../../core/flags/askodox_release_phase.dart' show askodoxRouteShownNow;
import '../../business/presentation/biz_hub.dart' show askodoxBizRoute;
import '../../pos/data/pos_repository.dart';
import '../domain/step_logic.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

/// The full report inside the 3-step Reports page (owner 2026-12-11, tester advice 25: "పాత పేజీలు రెండు దశల్లో
/// తీసేయండి"; the old report page is gone). Made for a person who may not read: a face for the day, big numbers,
/// colours, bars and a Listen button. Piece 1 = the face card under the big number, piece 2 = problems (why + one thing
/// to do + the page that fixes it), piece 3 = one row per part of the report; a tap opens that part in a sheet.
/// Every line is the server's own number from the shop's rows: nothing is estimated here.

String _rs(Object? p) => askodoxStepRupees(askodoxPosInt(p));
String _hour(int h) => '${h % 12 == 0 ? 12 : h % 12}${h < 12 ? 'AM' : 'PM'}';
String _qty(Object? q) {
  final n = (q as num?) ?? 0;
  return n.toStringAsFixed(n % 1 == 0 ? 0 : 1);
}

(String, String, Color) _mood(String mood, bool te) => switch (mood) {
      'good' => ('😊', askodoxWords(te, 'ఈ రోజు బాగుంది', 'A good day'), askodoxStepDone),
      'bad' => ('😟', askodoxWords(te, 'సమస్యలు ఉన్నాయి', 'Some problems'), askodoxStepBad),
      _ => ('😐', askodoxWords(te, 'పర్వాలేదు', 'Okay'), askodoxStepWarn),
    };

String _category(String key, bool te) => te
    ? const {
          'stock': 'సరుకులు',
          'salary': 'జీతాలు',
          'rent': 'అద్దె',
          'power': 'కరెంట్',
          'gas': 'గ్యాస్',
          'transport': 'రవాణా',
          'repair': 'రిపేర్',
          'other': 'ఇతరాలు',
        }[key] ??
        key
    : key;

/// Piece 1 of a DAY: the face, bills + average, the change against the same day last week, and Listen.
class AskodoxReportFace extends StatelessWidget {
  const AskodoxReportFace({super.key, required this.r, required this.te, required this.onListen});
  final AskodoxJson r;
  final bool te;
  final VoidCallback onListen;

  @override
  Widget build(BuildContext context) {
    final sales = askodoxPosMap(r['sales']);
    final (face, moodText, color) = _mood('${r['mood']}', te);
    final change = sales['change_pct'];
    final up = askodoxPosInt(change) >= 0;
    return Container(
      key: const Key('askodoxReportFace'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.fresh ? AskodoxLook.sheet : color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(18),
          border: AskodoxLook.fresh ? Border.all(color: AskodoxLook.line) : Border.all(color: color.withValues(alpha: .35), width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          // The new look: the word says how the day was, no face beside it.
          if (!AskodoxLook.fresh) ...[Text(face, style: const TextStyle(fontSize: 40)), const SizedBox(width: 10)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(moodText, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: color)),
              Text(
                  te
                      ? '${askodoxHowMany(askodoxPosInt(sales['bills']), 'బిల్లు', 'బిల్లులు')} · సగటు ${_rs(sales['avg_bill_paise'])}'
                      : askodoxFill('{0} bills · avg {1}', [askodoxPosInt(sales['bills']), _rs(sales['avg_bill_paise'])]),
                  style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w600)),
            ]),
          ),
          FilledButton.icon(
            key: const Key('askodoxReportListen'),
            style: AskodoxLook.fresh
                ? FilledButton.styleFrom(
                    backgroundColor: AskodoxLook.saidTint, foregroundColor: AskodoxLook.text, minimumSize: const Size(48, 48))
                : FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color), minimumSize: const Size(48, 48)),
            onPressed: onListen,
            icon: const Icon(Icons.volume_up_rounded),
            label: Text(askodoxWords(te, 'వినండి', 'Listen'), style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ]),
        if (change != null) ...[
          const SizedBox(height: 6),
          Row(key: const Key('askodoxReportsStepsChangePct'), children: [
            Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, color: up ? askodoxStepDone : askodoxStepBad),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                  te
                      ? 'గత వారం ఇదే రోజు కంటే ${askodoxPosInt(change).abs()}% ${up ? 'ఎక్కువ' : 'తక్కువ'} (${_rs(sales['last_week_paise'])})'
                      : askodoxFill(up ? '{0}% more than the same day last week ({1})' : '{0}% less than the same day last week ({1})', [askodoxPosInt(change).abs(), _rs(sales['last_week_paise'])]),
                  style: TextStyle(fontWeight: FontWeight.w800, color: up ? askodoxStepDone : askodoxStepBad)),
            ),
          ]),
        ],
      ]),
    );
  }
}

/// Piece 1 of 7 / 30 days: per day and the best day.
class AskodoxReportRangeLine extends StatelessWidget {
  const AskodoxReportRangeLine({super.key, required this.r, required this.te});
  final AskodoxJson r;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final best = askodoxPosMap(r['best_day']);
    final bestDate = '${best['date'] ?? ''}';
    return Container(
      key: const Key('askodoxReportsStepsBest'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(te ? 'రోజుకు సగటు ${_rs(r['avg_day_paise'])}' : askodoxFill('Per day {0}', [_rs(r['avg_day_paise'])]),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        if (best.isNotEmpty && bestDate.isNotEmpty)
          Text(
              AskodoxLook.fresh
                  ? '${askodoxWords(te, 'ఎక్కువ అమ్మిన రోజు', 'Best day')}: ${askodoxCalmWords(bestDate, te)}, ${_rs(best['paise'])}'
                  : te
                      ? '🏆 ఎక్కువ అమ్మిన రోజు $bestDate — ${_rs(best['paise'])}'
                      : askodoxFill('🏆 Best day {0} — {1}', [bestDate, _rs(best['paise'])]),
              style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepDone)),
      ]),
    );
  }
}

/// Piece 2: one problem -- what, why, one thing to do, and the page where it is fixed.
class AskodoxReportProblem extends StatelessWidget {
  const AskodoxReportProblem({super.key, required this.businessId, required this.p, required this.te});
  final String businessId;
  final AskodoxJson p;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final high = p['level'] == 'high';
    final color = switch ('${p['level']}') { 'high' => askodoxStepBad, 'mid' => askodoxStepWarn, _ => askodoxStepMuted };
    final why = '${(te ? p['why_te'] : askodoxInWords(p['why_en'])) ?? ''}';
    final page = '${p['page'] ?? ''}';
    final route = page.isEmpty ? '' : askodoxBizRoute(businessId, page);
    return Container(
      key: Key('askodoxReportsStepsProblem-${p['key']}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(AskodoxLook.fresh ? 18 : 14),
          border: AskodoxLook.fresh ? Border.all(color: AskodoxLook.line) : Border(left: BorderSide(color: color, width: 6))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(high ? Icons.error_rounded : Icons.warning_amber_rounded, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text('${te ? p['text_te'] : askodoxInWords(p['text_en'])}', style: TextStyle(fontWeight: FontWeight.w900, color: color))),
        ]),
        if (why.isNotEmpty && why != 'null') ...[
          const SizedBox(height: 4),
          Text('${askodoxWords(te, 'కారణం', 'Why')}: $why', style: TextStyle(color: askodoxStepMuted)),
        ],
        const SizedBox(height: 4),
        Text('${AskodoxLook.fresh ? '' : '💡 '}${te ? p['do_te'] : askodoxInWords(p['do_en'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (route.isNotEmpty && askodoxRouteShownNow(route))
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: Key('askodoxReportsStepsGo-${p['key']}'),
              onPressed: () => context.push(route),
              child: Text(askodoxWords(te, 'అక్కడికి వెళ్ళు ›', 'Go there ›')),
            ),
          ),
      ]),
    );
  }
}

/// One part of the report: a row on the page; the tap opens [sheet] in a bottom sheet.
class AskodoxReportPart {
  const AskodoxReportPart(this.id, this.title, this.sub, this.amount, this.sheet, {Color? amountColor}) : _amountColor = amountColor;
  final String id;
  final String title;
  final String sub;
  final String amount;
  final Color? _amountColor;
  Color get amountColor => _amountColor ?? askodoxStepInfo;
  final List<Widget> Function() sheet;
}

/// Piece 3: the parts of the report, one row each.
class AskodoxReportParts extends StatelessWidget {
  const AskodoxReportParts({super.key, required this.parts, required this.te});
  final List<AskodoxReportPart> parts;
  final bool te;

  @override
  Widget build(BuildContext context) {
    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(key: const Key('askodoxReportsStepsParts'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 6),
        child: Row(children: [
          Icon(Icons.insights_outlined, size: 18, color: askodoxStepMuted),
          const SizedBox(width: 6),
          Text(askodoxWords(te, 'పూర్తి రిపోర్ట్', 'Full report'),
              style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
        ]),
      ),
      for (final part in parts)
        AskodoxStepPersonRow(
          key: Key('askodoxReportsStepsPart-${part.id}'),
          name: part.title,
          sub: part.sub,
          amount: part.amount,
          amountColor: part.amountColor,
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (ctx) => SafeArea(
              child: SingleChildScrollView(
                key: Key('askodoxReportsStepsSheet-${part.id}'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(part.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 10),
                  ...part.sheet(),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// The parts of ONE day's report (`/reports/day`).
List<AskodoxReportPart> askodoxReportDayParts(AskodoxJson r, bool te) {
  final money = askodoxPosMap(r['money']);
  final items = askodoxPosMap(r['items']);
  final orders = askodoxPosMap(r['orders']);
  final staff = askodoxPosMap(r['staff']);
  final customers = askodoxPosMap(r['customers']);
  final hours = askodoxPosList(r['hours']);
  final peak = r['peak_hour'] == null ? null : askodoxPosInt(r['peak_hour']);
  final busy = hours.where((h) => askodoxPosInt(h['bills']) > 0).toList();
  final top = askodoxPosList(items['top']);
  final slow = askodoxPosList(items['not_selling']);
  final left = askodoxPosInt(money['left_paise']);
  final byPerson = askodoxPosList(staff['by_person']);
  return [
    AskodoxReportPart(
      'money',
      askodoxWords(te, 'డబ్బు — వచ్చింది, వెళ్ళింది', 'Money in and out'),
      te
          ? 'క్యాష్ ${_rs(money['cash_paise'])} · ఆన్‌లైన్ ${_rs(money['online_paise'])} · ఖర్చు ${_rs(money['expense_paise'])}'
          : askodoxFill('Cash {0} · online {1} · spent {2}', [_rs(money['cash_paise']), _rs(money['online_paise']), _rs(money['expense_paise'])]),
      _rs(left),
      amountColor: left >= 0 ? askodoxStepDone : askodoxStepBad,
      () => [
        AskodoxReportBars(rows: [
          (askodoxWords(te, '💵 క్యాష్', '💵 Cash'), askodoxPosInt(money['cash_paise']), askodoxStepDone),
          (askodoxWords(te, '📱 ఆన్‌లైన్', '📱 Online'), askodoxPosInt(money['online_paise']), askodoxStepInfo),
          if (askodoxPosInt(money['other_in_paise']) > 0)
            (askodoxWords(te, '➕ ఇతర ఆదాయం', '➕ Other money in'), askodoxPosInt(money['other_in_paise']), askodoxStepDone),
          (askodoxWords(te, '🧾 ఖర్చు', '🧾 Spent'), askodoxPosInt(money['expense_paise']), askodoxStepBad),
          if (askodoxPosInt(money['new_dues_paise']) > 0)
            (askodoxWords(te, '📕 కొత్త బాకీ', '📕 New dues'), askodoxPosInt(money['new_dues_paise']), askodoxStepWarn),
        ]),
        _bigLine(askodoxWords(te, 'చేతిలో మిగిలింది', 'Left in hand'), _rs(left), left >= 0 ? askodoxStepDone : askodoxStepBad),
      ],
    ),
    if (busy.isNotEmpty)
      AskodoxReportPart(
        'hours',
        askodoxWords(te, 'రద్దీ టైం', 'Busy hours'),
        te ? 'ఎక్కువ రద్దీ ${_hour(peak ?? askodoxReportBusiest(busy))}' : askodoxFill('Busiest {0}', [_hour(peak ?? askodoxReportBusiest(busy))]),
        '',
        () => [AskodoxReportHours(hours: hours, peak: peak, te: te)],
      ),
    AskodoxReportPart(
      'items',
      askodoxWords(te, 'ఎక్కువ అమ్ముడైనవి', 'Top items'),
      top.isEmpty
          ? (askodoxWords(te, 'ఇంకా అమ్మకాలు లేవు', 'No sales yet'))
          : '${top.first['name']} × ${_qty(top.first['qty'])}${slow.isEmpty ? '' : (te ? ' · ${slow.length} అమ్ముడు కానివి' : askodoxFill(' · {0} not sold', [slow.length]))}',
      top.isEmpty ? '' : _rs(top.first['paise']),
      () => [
        if (top.isEmpty) Text(askodoxWords(te, 'ఇంకా అమ్మకాలు లేవు.', 'No sales yet.')),
        AskodoxReportBars(rows: [
          for (final (i, it) in top.indexed)
            ('${i == 0 ? '🥇 ' : i == 1 ? '🥈 ' : i == 2 ? '🥉 ' : ''}${it['name']} × ${_qty(it['qty'])}', askodoxPosInt(it['paise']),
                askodoxStepInfo),
        ]),
        if (slow.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(askodoxWords(te, '🐢 ఈ వారం అమ్ముడు కానివి', '🐢 Not sold this week'), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final it in slow) Chip(label: Text('${it['name']}'), visualDensity: VisualDensity.compact),
          ]),
        ],
      ],
    ),
    if (askodoxPosInt(orders['count']) > 0 || askodoxPosInt(orders['calls']) > 0)
      AskodoxReportPart(
        'orders',
        askodoxWords(te, 'ఆర్డర్లు & టేబుల్స్', 'Orders & tables'),
        te ? 'పిలుపులు ${askodoxPosInt(orders['calls'])}' : askodoxFill('Calls {0}', [askodoxPosInt(orders['calls'])]),
        '${askodoxPosInt(orders['count'])}',
        () => [
          Row(children: [
            _stat(askodoxWords(te, 'ఆర్డర్లు', 'Orders'), '${askodoxPosInt(orders['count'])}', askodoxStepInfo),
            _stat(askodoxWords(te, 'ఒప్పుకోడానికి', 'Time to accept'),
                orders['avg_accept_min'] == null ? '—' : '${orders['avg_accept_min']} ${te ? 'ని.' : askodoxWordsFor('min')}', askodoxStepWarn),
            _stat(askodoxWords(te, 'రెడీ అవడానికి', 'Time to get ready'),
                orders['avg_ready_min'] == null ? '—' : '${orders['avg_ready_min']} ${te ? 'ని.' : askodoxWordsFor('min')}', askodoxStepInfo),
            _stat(askodoxWords(te, 'పిలుపులు', 'Calls'), '${askodoxPosInt(orders['calls'])}', askodoxStepBad),
          ]),
        ],
      ),
    AskodoxReportPart(
      'customers',
      askodoxWords(te, 'కస్టమర్లు', 'Customers'),
      te
          ? 'కొత్తవారు ${askodoxPosInt(customers['new'])} · మళ్ళీ వచ్చినవారు ${askodoxPosInt(customers['returning'])} · పేరు లేనివారు ${askodoxPosInt(customers['walk_in'])}'
          : askodoxFill('New {0} · came back {1} · walk-in {2}', [askodoxPosInt(customers['new']), askodoxPosInt(customers['returning']), askodoxPosInt(customers['walk_in'])]),
      '',
      () => [
        Row(children: [
          _stat(askodoxWords(te, 'కొత్తవారు', 'New'), '${askodoxPosInt(customers['new'])}', askodoxStepDone),
          _stat(askodoxWords(te, 'మళ్ళీ వచ్చినవారు', 'Came back'), '${askodoxPosInt(customers['returning'])}', askodoxStepInfo),
          _stat(askodoxWords(te, 'పేరు లేనివారు', 'Walk-in'), '${askodoxPosInt(customers['walk_in'])}', askodoxStepMuted),
        ]),
        const SizedBox(height: 6),
        for (final c in askodoxPosList(customers['top']))
          _line('${c['new'] == true ? '🆕' : '🔁'} ${c['name']}', _rs(c['paise'])),
      ],
    ),
    if (askodoxPosList(staff['people']).isNotEmpty || byPerson.isNotEmpty)
      AskodoxReportPart(
        'staff',
        askodoxWords(te, 'సిబ్బంది & పని', 'Staff & work'),
        te
            ? 'వచ్చారు ${askodoxPosInt(staff['present'])} · ఆలస్యం ${askodoxPosInt(staff['late'])} · రాలేదు ${askodoxPosInt(staff['absent'])}'
            : askodoxFill('Present {0} · late {1} · absent {2}', [askodoxPosInt(staff['present']), askodoxPosInt(staff['late']), askodoxPosInt(staff['absent'])]),
        '${askodoxPosInt(staff['tasks_done'])}/${askodoxPosInt(staff['tasks'])}',
        () => [
          Row(children: [
            _stat(askodoxWords(te, 'వచ్చారు', 'Present'), '${askodoxPosInt(staff['present'])}', askodoxStepDone),
            _stat(askodoxWords(te, 'ఆలస్యం', 'Late'), '${askodoxPosInt(staff['late'])}', askodoxStepWarn),
            _stat(askodoxWords(te, 'రాలేదు', 'Absent'), '${askodoxPosInt(staff['absent'])}', askodoxStepBad),
            _stat(askodoxWords(te, 'పనులు', 'Tasks'), '${askodoxPosInt(staff['tasks_done'])}/${askodoxPosInt(staff['tasks'])}', askodoxStepInfo),
          ]),
          if (byPerson.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'ఎవరు ఎన్ని బిల్లులు చేశారు', 'Bills made by each person'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            AskodoxReportBars(rows: [
              for (final p in byPerson)
                ('${p['name'] == 'Owner' ? (askodoxWords(te, 'ఓనర్', 'Owner')) : p['name']} · ${askodoxPosInt(p['bills'])}', askodoxPosInt(p['paise']),
                    askodoxStepInfo),
            ]),
          ],
        ],
      ),
  ];
}

/// The parts of a 7 / 30 day report (`/reports/range`).
List<AskodoxReportPart> askodoxReportRangeParts(AskodoxJson r, bool te) {
  const wd = ['సోమ', 'మంగళ', 'బుధ', 'గురు', 'శుక్ర', 'శని', 'ఆది'];
  const wdEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final series = askodoxPosList(r['series']);
  final weekdays = askodoxPosList(r['weekdays']);
  final hours = askodoxPosList(r['hours']);
  final busy = hours.where((h) => askodoxPosInt(h['bills']) > 0).toList();
  final low = askodoxPosList(r['items_low']);
  final spent = askodoxPosMap(r['expense_by_category']);
  final staff = askodoxPosList(r['staff']);
  final topCustomers = askodoxPosList(r['customers_top']);
  final bestWeekday = weekdays.isEmpty
      ? null
      : weekdays.reduce((a, b) => askodoxPosInt(a['avg_paise']) >= askodoxPosInt(b['avg_paise']) ? a : b);
  return [
    if (series.isNotEmpty)
      AskodoxReportPart(
        'days',
        askodoxWords(te, 'రోజూ అమ్మకం', 'Sales each day'),
        bestWeekday == null
            ? ''
            : (te
                ? 'ఎక్కువ అమ్మే రోజు ${wd[askodoxPosInt(bestWeekday['weekday']).clamp(0, 6)]}'
                : askodoxFill('Best weekday {0}', [wdEn[askodoxPosInt(bestWeekday['weekday']).clamp(0, 6)]])),
        '',
        () => [
          AskodoxReportDays(series: series),
          if (weekdays.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'ఏ రోజు ఎక్కువ అమ్ముతుంది (సగటు)', 'Which weekday sells most (average)'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            AskodoxReportBars(rows: [
              for (final w in weekdays)
                ((te ? wd : wdEn)[askodoxPosInt(w['weekday']).clamp(0, 6)], askodoxPosInt(w['avg_paise']), askodoxStepInfo),
            ]),
          ],
        ],
      ),
    if (busy.isNotEmpty)
      AskodoxReportPart(
        'hours',
        askodoxWords(te, 'రద్దీ టైం', 'Busy hours'),
        te ? 'ఎక్కువ రద్దీ ${_hour(askodoxReportBusiest(busy))}' : askodoxFill('Busiest {0}', [_hour(askodoxReportBusiest(busy))]),
        '',
        () => [AskodoxReportHours(hours: hours, te: te)],
      ),
    if (low.isNotEmpty)
      AskodoxReportPart(
        'slow',
        askodoxWords(te, 'తక్కువ అమ్ముడైనవి', 'Slow items'),
        '${low.first['name']}${low.length > 1 ? ' +${low.length - 1}' : ''}',
        '',
        () => [
          AskodoxReportBars(rows: [for (final it in low) ('${it['name']}', askodoxPosInt(it['paise']), askodoxStepWarn)]),
        ],
      ),
    if (spent.isNotEmpty)
      AskodoxReportPart(
        'spent',
        askodoxWords(te, 'ఖర్చులు', 'Spending'),
        spent.keys.map((k) => _category(k, te)).take(3).join(' · '),
        _rs(r['expense_paise']),
        amountColor: askodoxStepBad,
        () => [
          AskodoxReportBars(rows: [for (final e in spent.entries) (_category(e.key, te), askodoxPosInt(e.value), askodoxStepBad)]),
        ],
      ),
    if (staff.isNotEmpty)
      AskodoxReportPart(
        'staff',
        askodoxWords(te, 'సిబ్బంది హాజరు', 'Staff attendance'),
        te ? '${staff.length} మంది' : askodoxFill('{0} people', [staff.length]),
        '',
        () => [
          for (final p in staff)
            _line('${p['name']}', '✅ ${askodoxPosInt(p['present'])}  ⏰ ${askodoxPosInt(p['late'])}  🌴 ${askodoxPosInt(p['leave'])}'),
          const SizedBox(height: 6),
          Text(askodoxWords(te, '✅ వచ్చిన రోజులు  ⏰ ఆలస్యం  🌴 సెలవు', '✅ days present  ⏰ late  🌴 leave'),
              style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
        ],
      ),
    if (topCustomers.isNotEmpty)
      AskodoxReportPart(
        'customers',
        askodoxWords(te, 'ఎక్కువ కొన్న కస్టమర్లు', 'Top customers'),
        te ? 'మొత్తం ${askodoxPosInt(r['customers_count'])} మంది' : askodoxFill('{0} customers in all', [askodoxPosInt(r['customers_count'])]),
        '',
        () => [
          AskodoxReportBars(rows: [
            for (final c in topCustomers) ('${c['name']} · ${askodoxPosInt(c['bills'])}', askodoxPosInt(c['paise']), askodoxStepDone),
          ]),
        ],
      ),
  ];
}

/// The hour with the most bills among [hours] (rows with `hour` + `bills`).
int askodoxReportBusiest(List<AskodoxJson> hours) =>
    askodoxPosInt(hours.reduce((a, b) => askodoxPosInt(a['bills']) >= askodoxPosInt(b['bills']) ? a : b)['hour']);

Widget _stat(String label, String value, Color color) => Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
        child: Column(children: [
          FittedBox(child: Text(value, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: color))),
          Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
        ]),
      ),
    );

Widget _bigLine(String label, String value, Color color) => Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800))),
        Text(value, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: color)),
      ]),
    );

Widget _line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700))),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w900)),
      ]),
    );

/// Horizontal bars: a label, a coloured bar as long as its share, the amount.
class AskodoxReportBars extends StatelessWidget {
  const AskodoxReportBars({super.key, required this.rows});
  final List<(String, int, Color)> rows;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold<int>(0, (m, r) => r.$2 > m ? r.$2 : m);
    return Column(children: [
      for (final r in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(
                width: 118,
                child: Text(r.$1,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
            Expanded(
              child: Container(
                height: 22,
                decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(8)),
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: top == 0 ? 0 : (r.$2 / top).clamp(0.02, 1.0),
                  child: Container(decoration: BoxDecoration(color: r.$3, borderRadius: BorderRadius.circular(8))),
                ),
              ),
            ),
            SizedBox(
                width: 76,
                child: Text(askodoxStepRupees(r.$2),
                    textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5))),
          ]),
        ),
    ]);
  }
}

/// Bills per hour as standing bars; the busiest hour is coloured.
class AskodoxReportHours extends StatelessWidget {
  const AskodoxReportHours({super.key, required this.hours, required this.te, this.peak});
  final List<AskodoxJson> hours;
  final bool te;
  final int? peak;

  @override
  Widget build(BuildContext context) {
    final open = hours.where((h) => askodoxPosInt(h['bills']) > 0).map((h) => askodoxPosInt(h['hour'])).toList();
    if (open.isEmpty) return Text(askodoxWords(te, 'ఇంకా బిల్లులు లేవు.', 'No bills yet.'));
    final from = open.reduce((a, b) => a < b ? a : b), to = open.reduce((a, b) => a > b ? a : b);
    final shown = [for (final h in hours) if (askodoxPosInt(h['hour']) >= from && askodoxPosInt(h['hour']) <= to) h];
    final top = shown.fold<int>(1, (m, h) => askodoxPosInt(h['bills']) > m ? askodoxPosInt(h['bills']) : m);
    final busiest = peak ?? askodoxReportBusiest(shown);
    return Container(
      key: const Key('askodoxReportsStepsHours'),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
      decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(14)),
      child: Column(children: [
        SizedBox(
          height: 110,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final h in shown)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (askodoxPosInt(h['bills']) > 0)
                      Text('${askodoxPosInt(h['bills'])}', style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)),
                    Container(
                      height: 86 * askodoxPosInt(h['bills']) / top,
                      decoration: BoxDecoration(
                          color: askodoxPosInt(h['hour']) == busiest ? askodoxStepBad : askodoxStepLine,
                          borderRadius: BorderRadius.circular(4)),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
        Row(children: [
          for (final h in shown)
            Expanded(
                child: Text(askodoxPosInt(h['hour']) % 2 == from % 2 ? _hour(askodoxPosInt(h['hour'])) : '',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 8.5, color: askodoxStepMuted))),
        ]),
        const SizedBox(height: 4),
        Text(
            te ? '🔴 ఎక్కువ రద్దీ ${_hour(busiest)} — అప్పుడు ఎక్కువ మంది ఉండాలి' : askodoxFill('🔴 Busiest {0} — keep more people then', [_hour(busiest)]),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
      ]),
    );
  }
}

/// Sales per day as standing bars (7 or 30); the best day is green.
class AskodoxReportDays extends StatelessWidget {
  const AskodoxReportDays({super.key, required this.series});
  final List<AskodoxJson> series;

  static String _md(Object? d) {
    final s = '${d ?? ''}';
    return s.length > 5 ? s.substring(5) : s;
  }

  @override
  Widget build(BuildContext context) {
    if (series.isEmpty) return const SizedBox.shrink();
    final top = series.fold<int>(1, (m, d) => askodoxPosInt(d['paise']) > m ? askodoxPosInt(d['paise']) : m);
    return Container(
      key: const Key('askodoxReportsStepsDays'),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
      decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(14)),
      child: Column(children: [
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in series)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.2),
                  child: Container(
                    height: 116 * askodoxPosInt(d['paise']) / top,
                    decoration: BoxDecoration(
                        color: askodoxPosInt(d['paise']) == top ? askodoxStepDone : askodoxStepGreenSoft,
                        borderRadius: BorderRadius.circular(3)),
                  ),
                ),
              ),
          ]),
        ),
        Row(children: [
          Text(_md(series.first['date']), style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
          const Spacer(),
          Text(_md(series.last['date']), style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
        ]),
      ]),
    );
  }
}
