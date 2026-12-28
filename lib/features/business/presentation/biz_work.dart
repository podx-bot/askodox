import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxPaise;
import '../../pos/presentation/pos_common.dart';
import '../../steps/presentation/step_kit.dart' show AskodoxStepEmpty;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Business Kit ways of working 3-5 (owner 2026-11-24, "do all of it"), the CUSTOMER's side: book at a shop
/// (`/shops/:id/book`) and my own bookings / job cards / monthly plans. The shop's side (bookings, job cards, monthly
/// members) is the 3-step pages in `steps/presentation/work_steps_screens.dart` (old pages removed 2026-12-11,
/// tester advice 25). ASKODOX never holds money: the customer pays the shop.

String _two(int n) => n.toString().padLeft(2, '0');
String _isoDay(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String _clock(String iso) {
  final at = DateTime.tryParse(iso)?.toLocal();
  if (at == null) return '';
  final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
  return '$h:${_two(at.minute)} ${at.hour < 12 ? 'AM' : 'PM'}';
}

String _dayLabel(String iso) {
  final at = DateTime.tryParse(iso)?.toLocal();
  return at == null ? '' : '${_two(at.day)}/${_two(at.month)}';
}

/// Day chips: today and the next six days (side by side, swipe sideways).
class _DayChips extends StatelessWidget {
  const _DayChips({required this.day, required this.onDay, required this.prefix});
  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final today = DateTime.now();
    final base = DateTime(today.year, today.month, today.day);
    return SizedBox(
      height: 44,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (var i = 0; i < 7; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: Key('$prefix-$i'),
              selected: _isoDay(day) == _isoDay(base.add(Duration(days: i))),
              label: Text(i == 0
                  ? (askodoxWords(te, 'ఈ రోజు', 'Today'))
                  : i == 1
                      ? (askodoxWords(te, 'రేపు', 'Tomorrow'))
                      : _dayLabel(base.add(Duration(days: i)).toIso8601String())),
              onSelected: (_) => onDay(base.add(Duration(days: i))),
            ),
          ),
      ]),
    );
  }
}

Widget _box(TextEditingController c, String label, {Key? key, TextInputType? keyboard, int lines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        key: key,
        controller: c,
        keyboardType: keyboard,
        minLines: 1,
        maxLines: lines,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ),
    );

// ================================================================== the customer's side

/// `/shops/:id/book` -- a customer books: the day, the time (or nights), how many -> what is free -> book.
class AskodoxShopBookScreen extends ConsumerStatefulWidget {
  const AskodoxShopBookScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopBookScreen> createState() => _AskodoxShopBookScreenState();
}

class _AskodoxShopBookScreenState extends ConsumerState<AskodoxShopBookScreen> {
  DateTime _day = DateTime.now();
  TimeOfDay _time = TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours: 1)));
  int _nights = 1;
  int _people = 1;
  AskodoxJson? _slots;
  AskodoxJson? _days;
  bool _busy = false;
  String? _done;

  Future<void> _find() async {
    setState(() => _busy = true);
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final slots = await repo.freeToBook(widget.businessId, {
        'mode': 'slot',
        'at': '${_isoDay(_day)}T${_two(_time.hour)}:${_two(_time.minute)}:00',
        'people': _people,
      });
      final days = await repo.freeToBook(widget.businessId, {
        'mode': 'day',
        'from_date': _isoDay(_day),
        'to_date': _isoDay(_day.add(Duration(days: _nights))),
        'people': _people,
      });
      if (mounted) {
        setState(() {
          _slots = slots;
          _days = days;
        });
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _book(AskodoxJson item) async {
    final te = askodoxPosTe(context);
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${item['name']}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(item['mode'] == 'day'
              ? '${_dayLabel('${item['start']}')} → ${_dayLabel('${item['end']}')} · $_people ${te ? 'మంది' : askodoxWordsFor('people')}'
              : '${_dayLabel('${item['start']}')} ${_clock('${item['start']}')} · $_people ${te ? 'మంది' : askodoxWordsFor('people')}'),
          if (askodoxPosInt(item['price_paise']) > 0)
            Text('${askodoxPaise(askodoxPosInt(item['price_paise']))}${item['mode'] == 'day' ? (askodoxWords(te, ' / రోజు', ' / day')) : ''}'
                ' · ${askodoxWords(te, 'షాప్‌కే నేరుగా కట్టండి', 'pay the shop directly')}'),
          const SizedBox(height: 10),
          _box(name, askodoxWords(te, 'మీ పేరు', 'Your name'), key: const Key('askodoxShopBookName')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxShopBookConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'బుక్ చేయి', 'Book'))),
        ],
      ),
    );
    final body = <String, Object?>{
      'item_id': item['id'],
      'name': name.text.trim(),
      'people': _people,
      if (item['mode'] == 'day') ...{
        'from_date': _isoDay(_day),
        'to_date': _isoDay(_day.add(Duration(days: _nights))),
      } else
        'at': '${_isoDay(_day)}T${_two(_time.hour)}:${_two(_time.minute)}:00',
    };
    name.dispose();
    if (ok != true) return;
    try {
      await ref.read(askodoxPosRepositoryProvider).book(widget.businessId, body);
      if (mounted) {
        setState(() => _done = askodoxWords(te, 'బుక్ అయింది ✓ షాప్‌కి తెలియజేశాం. "నా బుకింగ్స్" లో చూడండి.', 'Booked ✓ The shop has been told. See "My bookings".'));
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final free = [...askodoxPosList(_days?['free']), ...askodoxPosList(_slots?['free'])];
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'బుక్ చేయండి', 'Book'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        _DayChips(day: _day, onDay: (d) => setState(() => _day = d), prefix: 'askodoxShopBookDay'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            key: const Key('askodoxShopBookTime'),
            onPressed: () async {
              final picked = await showTimePicker(context: context, initialTime: _time);
              if (picked != null && mounted) setState(() => _time = picked);
            },
            icon: const Icon(Icons.schedule),
            label: Text(_time.format(context)),
          ),
          InputChip(
            label: Text(te ? 'రాత్రులు $_nights' : askodoxFill('Nights {0}', [_nights])),
            onPressed: () => setState(() => _nights = _nights >= 14 ? 1 : _nights + 1),
          ),
          InputChip(
            label: Text(te ? '$_people మంది' : askodoxFill('{0} people', [_people])),
            onPressed: () => setState(() => _people = _people >= 20 ? 1 : _people + 1),
          ),
        ]),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('askodoxShopBookFind'),
          onPressed: _busy ? null : _find,
          child: Text(askodoxWords(te, 'ఖాళీ ఉన్నవి చూపించు', 'Show what is available')),
        ),
        if (_done != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_done!, key: const Key('askodoxShopBookDone'))),
        if ((_slots != null || _days != null) && free.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(askodoxWords(te, 'ఆ సమయానికి ఖాళీ లేదు. వేరే సమయం / రోజు చూడండి.', 'Nothing free then. Try another time or day.')),
          ),
        for (final f in free)
          Card(
            child: ListTile(
              key: Key('askodoxShopBookFree-${f['id']}'),
              title: Text('${f['name']}'),
              subtitle: Text([
                f['mode'] == 'day'
                    ? (te ? '$_nights రాత్రులు' : askodoxFill('{0} nights', [_nights]))
                    : '${_clock('${f['start']}')} · ${f['slot_minutes']} ${te ? 'నిమి' : askodoxWordsFor('min')}',
                if (askodoxPosInt(f['price_paise']) > 0) askodoxPaise(askodoxPosInt(f['price_paise'])),
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _book(f),
            ),
          ),
      ]),
    );
  }
}

/// `/me/bookings`, `/me/jobs`, `/me/monthly` -- the customer's own: bookings (cancel before it starts), job cards
/// (where my phone / blouse / cake is) and monthly plans (what is left to pay this month).
class AskodoxMyWorkScreen extends ConsumerStatefulWidget {
  const AskodoxMyWorkScreen({super.key, required this.kind});
  final String kind;

  @override
  ConsumerState<AskodoxMyWorkScreen> createState() => _AskodoxMyWorkScreenState();
}

class _AskodoxMyWorkScreenState extends ConsumerState<AskodoxMyWorkScreen> {
  List<AskodoxJson>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final rows = switch (widget.kind) {
        'jobs' => await repo.myJobs(),
        'monthly' => await repo.myMonthly(),
        _ => await repo.myBookings(),
      };
      if (mounted) {
        setState(() {
          _rows = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final title = switch (widget.kind) {
      'jobs' => askodoxWords(te, 'నా జాబ్స్ (రిపేర్ / ఆర్డర్)', 'My jobs (repairs / orders)'),
      'monthly' => askodoxWords(te, 'నా నెలవారీ', 'My monthly plans'),
      _ => askodoxWords(te, 'నా బుకింగ్స్', 'My bookings'),
    };
    final rows = _rows ?? const <AskodoxJson>[];
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(title)),
      body: _error != null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : _rows == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.all(12), children: [
                    if (rows.isEmpty)
                      AskodoxLook.fresh
                          ? AskodoxStepEmpty(
                              title: askodoxWords(te, 'ఇంకా ఏమీ లేవు', 'Nothing yet'),
                              why: switch (widget.kind) {
                                'jobs' => askodoxWords(te, 'షాపుకి రిపేర్ లేదా ఆర్డర్ ఇస్తే ఇక్కడ కనిపిస్తుంది.', 'A repair or an order you give a shop shows here.'),
                                'monthly' => askodoxWords(te, 'పాలు, పేపర్ లాంటి నెలవారీ ప్లాన్ పెడితే ఇక్కడ కనిపిస్తుంది.', 'A monthly plan, like milk or the paper, shows here.'),
                                _ => askodoxWords(te, 'మీరు బుక్ చేసినవి ఇక్కడ కనిపిస్తాయి.', 'What you book shows here.'),
                              })
                          : Padding(padding: const EdgeInsets.all(24), child: Text(askodoxWords(te, 'ఏమీ లేవు.', 'Nothing yet.'))),
                    for (final r in rows)
                      Card(
                        child: ListTile(
                          key: Key('askodoxMyWork-${widget.kind}-${r['id'] ?? r['plan']}'),
                          title: Text(switch (widget.kind) {
                            'jobs' => '${r['shop']} · #${r['token']} ${r['item']}',
                            'monthly' => '${r['shop']} · ${r['plan']}',
                            _ => '${r['shop']} · ${r['item']}',
                          }),
                          subtitle: Text(switch (widget.kind) {
                            'jobs' => [
                                '${r['status']}' == 'ready' ? (askodoxWords(te, 'రెడీ — వెళ్లి తీసుకోండి', 'Ready — go and collect')) : '${r['status']}',
                                if (askodoxPosInt(r['balance_paise']) > 0)
                                  '${askodoxWords(te, 'మిగతా', 'Balance')} ${askodoxPaise(askodoxPosInt(r['balance_paise']))}',
                              ].join(' · '),
                            'monthly' => askodoxPosInt(r['left_paise']) == 0
                                ? (te ? '${r['month']} కట్టారు ✓' : askodoxFill('{0} paid ✓', [r['month']]))
                                : '${r['month']} ${te ? 'కట్టాలి' : askodoxWordsFor('due')} ${askodoxPaise(askodoxPosInt(r['left_paise']))}',
                            _ => '${_dayLabel('${r['start']}')} ${r['mode'] == 'day' ? '→ ${_dayLabel('${r['end']}')}' : _clock('${r['start']}')} · ${r['status']}',
                          }),
                          trailing: widget.kind == 'bookings' && r['status'] == 'booked'
                              ? TextButton(
                                  key: Key('askodoxMyBookingCancel-${r['id']}'),
                                  onPressed: () async {
                                    try {
                                      await ref.read(askodoxPosRepositoryProvider).cancelMyBooking('${r['id']}');
                                      await _load();
                                    } on AskodoxPosException catch (e) {
                                      if (context.mounted) askodoxPosSnack(context, e.message(te));
                                    }
                                  },
                                  child: Text(askodoxWords(te, 'రద్దు', 'Cancel')))
                              : null,
                        ),
                      ),
                  ]),
                ),
    );
  }
}
