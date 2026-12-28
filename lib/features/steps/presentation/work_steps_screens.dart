import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/widgets/icon_tips.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxPaise, askodoxParsePaise;
import '../../pos/domain/shop_forms.dart';
import '../../pos/presentation/collect_qr_sheet.dart';
import '../../pos/presentation/pos_common.dart';
import '../domain/step_logic.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 ("3-step design for the remaining pages"): the Business Kit work pages in 3 pieces -- ONE set of
/// pages for every business that works that way: bookings (rooms, chairs, doctor's OP, hall, rentals), job cards
/// (repair, tailoring, cake, Mee Seva) and monthly members (milk, tuition, gym, PG). ASKODOX never holds money: advances
/// and payments here are records of what the shop received.
/// Owner 2026-12-11 (tester advice 25, no old pages): everything the old pages did lives here.
/// Job cards `/biz/:id/jobs`: open / delivered / cancelled chips + the list; a new job in 3 steps (what came in, what to
/// do, ready by -> estimate + advance -> ✓ token); tap a job = its details, advance + balance, the next step, UPI QR.
/// Monthly `/biz/:id/monthly`: who paid -> how much -> ✓; "Add a member" = which plan (or a new plan) -> who -> ✓; a
/// member's sheet lets a month go, pauses, starts again or stops (each after a yes / no / stop).
/// Bookings `/biz/:id/bookings`: the day's list (day chips); tap = arrived / done / no show / cancelled / UPI QR;
/// "Add a booking" = what + when -> who -> ✓; ⋮ = what can be booked (rooms by day, chairs / OP by time).

String _statusName(String s, bool te) => switch (s) {
      'asked' => askodoxWords(te, 'అడిగారు — ధర చెప్పండి', 'Asked -- give a price'),
      'quoted' => askodoxWords(te, 'ధర పంపాం', 'Price sent'),
      'pickup' => askodoxWords(te, 'అవును అన్నారు — తీసుకోవాలి', 'Said yes -- collect it'),
      'drop' => askodoxWords(te, 'తీసుకెళ్తున్నాం', 'On the way'),
      'declined' => askodoxWords(te, 'వద్దన్నారు', 'Said no'),
      'received' => askodoxWords(te, 'తీసుకున్నాం', 'Received'),
      'working' => askodoxWords(te, 'పని జరుగుతోంది', 'Working'),
      'ready' => askodoxWords(te, 'రెడీ', 'Ready'),
      'delivered' => askodoxWords(te, 'ఇచ్చేశాం', 'Delivered'),
      'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
      'booked' => askodoxWords(te, 'బుక్ అయింది', 'Booked'),
      'arrived' => askodoxWords(te, 'వచ్చారు', 'Arrived'),
      'done' => askodoxWords(te, 'అయిపోయింది', 'Done'),
      'no_show' => askodoxWords(te, 'రాలేదు', 'Did not come'),
      _ => s,
    };

String _two(int n) => n.toString().padLeft(2, '0');
String _isoDay(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
DateTime _today() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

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

/// "Today" / "Tomorrow" / "14/12".
String _dayWords(DateTime d, bool te) {
  final diff = DateTime(d.year, d.month, d.day).difference(_today()).inDays;
  if (diff == 0) return askodoxWords(te, 'ఈ రోజు', 'Today');
  if (diff == 1) return askodoxWords(te, 'రేపు', 'Tomorrow');
  return _dayLabel(d.toIso8601String());
}

/// One sheet: a title, a line and big buttons (value, label, widget key, main); returns the chosen value or null.
Future<String?> _askSheet(BuildContext context, String title, String line, List<(String, String, String, bool)> buttons,
        {String stopKey = ''}) =>
    showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            if (line.isNotEmpty) Text(line, style: TextStyle(fontSize: 15, color: askodoxStepMuted)),
            const SizedBox(height: 12),
            for (final (value, label, key, main) in buttons) ...[
              // అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు): the కాదు button ('no') also carries [stopKey], the
              // old ...Stop key, whose job (change nothing) it does now.
              if (value == 'no' && stopKey.isNotEmpty)
                KeyedSubtree(
                  key: Key(stopKey),
                  child: OutlinedButton(
                      key: Key(key),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                )
              else
              main
                  ? FilledButton(
                      key: Key(key),
                      style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))
                  : OutlinedButton(
                      key: Key(key),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );

/// A box on a sheet that owns no controller (a controller freed while the sheet is still closing breaks).
Widget _sheetBox(String label, String initial, ValueChanged<String> onChanged,
        {Key? key, TextInputType? keyboard, int lines = 1}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        key: key,
        initialValue: initial,
        keyboardType: keyboard,
        minLines: 1,
        maxLines: lines,
        onChanged: onChanged,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ),
    );

/// "Pays by day 5" / "Nights: 2" with − and + beside it.
Widget _stepper(String text, VoidCallback? less, VoidCallback? more, {String keyBase = ''}) => Row(children: [
      Expanded(child: Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk))),
      IconButton(
          key: keyBase.isEmpty ? null : Key('$keyBase-less'),
          tooltip: askodoxIconTip(Icons.remove),
          onPressed: less,
          icon: const Icon(Icons.remove)),
      IconButton(
          key: keyBase.isEmpty ? null : Key('$keyBase-more'),
          tooltip: askodoxIconTip(Icons.add),
          onPressed: more,
          icon: const Icon(Icons.add)),
    ]);

/// Day chips: today and the next six days (side by side, swipe sideways).
class _DayChips extends StatelessWidget {
  const _DayChips({required this.day, required this.onDay, required this.prefix});
  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final base = _today();
    return SizedBox(
      height: 44,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (var i = 0; i < 7; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: Key('$prefix-$i'),
              selected: _isoDay(day) == _isoDay(base.add(Duration(days: i))),
              label: Text(_dayWords(base.add(Duration(days: i)), te)),
              onSelected: (_) => onDay(base.add(Duration(days: i))),
            ),
          ),
      ]),
    );
  }
}

// ============================================================================ job cards
class AskodoxJobStepsScreen extends ConsumerStatefulWidget {
  const AskodoxJobStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxJobStepsScreen> createState() => _JobStepsState();
}

class _JobStepsState extends ConsumerState<AskodoxJobStepsScreen> {
  int _step = 0; // 0 = the list, 1..3 = a new job
  String _tab = 'open'; // open / delivered / cancelled
  AskodoxJson? _data;
  Object? _error;
  final _item = TextEditingController();
  final _details = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String _typed = '';
  int _advance = 0;
  DateTime _ready = _today().add(const Duration(days: 1));
  bool _busy = false;
  String _txn = askodoxNewTxnId();
  AskodoxJson? _made;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _item.dispose();
    _details.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final tab = _tab;
    try {
      final d = await _repo.shopJobs(widget.businessId, status: tab);
      if (mounted && tab == _tab) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _start() => setState(() {
        _item.clear();
        _details.clear();
        _name.clear();
        _phone.clear();
        _typed = '';
        _advance = 0;
        _ready = _today().add(const Duration(days: 1));
        _txn = askodoxNewTxnId();
        _made = null;
        _step = 1;
      });

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final made = await _repo.addJob(widget.businessId, {
        'item': _item.text.trim(),
        'details': _details.text.trim(),
        'name': _name.text.trim(),
        'phone': askodoxTenDigits(_phone.text),
        'estimate_paise': askodoxKeypadPaise(_typed),
        'advance_paise': _advance,
        'ready_by': _isoDay(_ready),
        'client_txn_id': _txn,
      });
      if (!mounted) return;
      setState(() {
        _made = made;
        _step = 3;
        _tab = 'open';
      });
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickReady() async {
    final now = _today();
    final picked = await showDatePicker(
        context: context,
        initialDate: _ready.isBefore(now) ? now : _ready,
        firstDate: now,
        lastDate: now.add(const Duration(days: 365)));
    if (picked != null && mounted) setState(() => _ready = picked);
  }

  Future<void> _askAdvance() async {
    final te = _te;
    final paise = await askodoxAskAmount(context,
        title: askodoxWords(te, 'అడ్వాన్స్ ఎంత తీసుకున్నారు?', 'How much advance was taken?'), initialPaise: _advance);
    if (paise != null && mounted) setState(() => _advance = paise);
  }

  void _pickTab(String t) {
    if (t == _tab) return;
    setState(() {
      _tab = t;
      _data = null;
    });
    unawaited(_load());
  }

  /// "Estimate ₹800 · Advance ₹200 · Balance ₹600" (only the parts that are there).
  String _money(AskodoxJson j, bool te) => [
        if (askodoxPosInt(j['estimate_paise']) > 0) '${askodoxWords(te, 'అంచనా', 'Estimate')} ${askodoxStepRupees(askodoxPosInt(j['estimate_paise']))}',
        if (askodoxPosInt(j['advance_paise']) > 0) '${askodoxWords(te, 'అడ్వాన్స్', 'Advance')} ${askodoxStepRupees(askodoxPosInt(j['advance_paise']))}',
      ].join(' · ');

  Future<void> _tapJob(AskodoxJson j) async {
    final te = _te;
    if ('${j['kind'] ?? ''}'.isNotEmpty) {
      // Wave 2: an app service order (quote, pickup, before / after photos, count) has its own page.
      await context.push('/biz/${widget.businessId}/jobs/${j['id']}');
      if (mounted) await _load();
      return;
    }
    const next = {
      'received': ['working', 'ready'],
      'working': ['ready'],
      'ready': ['delivered'],
    };
    final moves = next['${j['status']}'] ?? const <String>[];
    final balance = askodoxPosInt(j['balance_paise']);
    final who = [
      if ('${j['customer_name'] ?? ''}'.isNotEmpty) '${j['customer_name']}',
      if ('${j['customer_phone'] ?? ''}'.isNotEmpty) '${j['customer_phone']}',
      if ('${j['ready_by'] ?? ''}'.isNotEmpty) '${askodoxWords(te, 'రెడీ', 'Ready by')} ${_dayLabel('${j['ready_by']}')}',
    ].join(' · ');
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('#${j['token']} · ${j['item']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: AskodoxStepPill(_statusName('${j['status']}', te), kind: 'info'),
            ),
            if ('${j['details'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('${j['details']}',
                    key: const Key('askodoxJobStepsDetails'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
              ),
            if (who.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(who, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
              ),
            if (_money(j, te).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_money(j, te),
                    key: const Key('askodoxJobStepsMoney'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
            if (balance > 0)
              Text('${askodoxWords(te, 'మిగతా', 'Balance')} ${askodoxStepRupees(balance)}',
                  style: TextStyle(fontSize: 16, color: askodoxStepWarn, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              for (final s in moves)
                FilledButton(
                  key: Key('askodoxJobStepsMove-${j['id']}-$s'),
                  style: FilledButton.styleFrom(minimumSize: const Size(140, 54)),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    try {
                      final out = await _repo.updateJob(widget.businessId, '${j['id']}', {'status': s});
                      final wa = '${out['whatsapp_url'] ?? ''}';
                      if (!mounted) return;
                      if (s == 'ready' && j['in_app'] == true) {
                        askodoxPosSnack(context, askodoxWords(te, 'కస్టమర్‌కి ASKODOX లో చెప్పాను.', 'The customer was told in ASKODOX.'));
                      } else if (s == 'ready' && wa.isNotEmpty) {
                        unawaited(launchUrl(Uri.parse(wa), mode: LaunchMode.externalApplication));
                      }
                    } on AskodoxPosException catch (e) {
                      if (mounted) askodoxPosSnack(context, e.message(te));
                    }
                    await _load();
                  },
                  child: Text(_statusName(s, te), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              if (balance > 0)
                OutlinedButton.icon(
                  key: Key('askodoxJobStepsQr-${j['id']}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(140, 54)),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: const Text('UPI QR'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(askodoxShowCollectQr(context, ref, businessId: widget.businessId, kind: 'job', refId: '${j['id']}')
                        .then((_) => _load()));
                  },
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  List<AskodoxStepMore> _more([AskodoxShopForms? forms]) => [
        if (forms?.charts.isNotEmpty ?? true)
          AskodoxStepMore('askodoxJobStepsSizes', askodoxWords(_te, 'సైజు చార్ట్‌లు', 'Size charts'), Icons.straighten_rounded,
            () => context.push('/biz/${widget.businessId}/size-charts')),
        if (forms?.exchange ?? true)
          AskodoxStepMore('askodoxJobStepsExchange', askodoxWords(_te, 'పాత వస్తువు మార్పిడి', 'Old item exchange'), Icons.smartphone_rounded,
            () => context.push('/biz/${widget.businessId}/exchange')),
      ];

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'జాబ్ కార్డ్స్', 'Job cards');
    final forms = AskodoxShopForms.of(ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxJobSteps1'),
          title: title,
          more: _more(forms),
          step: 1,
          question: askodoxWords(te, 'ఏం వచ్చింది?', 'What came in?'),
          onBack: () => setState(() => _step = 0),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            TextField(
              key: const Key('askodoxJobStepsItem'),
              controller: _item,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(hintText: askodoxWords(te, 'ఫోన్, జాకెట్, కేక్…', 'Phone, blouse, cake…'), border: const OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('askodoxJobDetails'),
              controller: _details,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                  labelText: askodoxWords(te, 'ఏం చేయాలి (సమస్య, కొలతలు, మెసేజ్)', 'What to do (problem, measurements, message)'),
                  border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: askodoxWords(te, 'కస్టమర్ పేరు (కావాలంటే)', 'Customer name (optional)'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ నంబర్ (రెడీ అయితే చెప్పడానికి)', 'Phone (to tell when ready)'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('askodoxJobReady'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _pickReady,
              icon: const Icon(Icons.event),
              label: Text(te ? 'రెడీ: ${_dayWords(_ready, te)}' : askodoxFill('Ready by {0}', [_dayWords(_ready, te)])),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxJobStepsNext1'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward_rounded,
            onPressed: _item.text.trim().isEmpty ? null : () => setState(() => _step = 2),
            onSpoken: (w) => setState(() => _item.text = w.trim()),
          ),
        );
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxJobSteps2'),
          title: title,
          step: 2,
          question: askodoxWords(te, 'అంచనా ఎంత?', 'Estimate?'),
          onBack: () => setState(() => _step = 1),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
            AskodoxStepAmountPad(value: _typed, onChanged: (v) => setState(() => _typed = v)),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('askodoxJobAdvance'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _askAdvance,
              child: Text(_advance > 0
                  ? (te ? 'అడ్వాన్స్ ${askodoxStepRupees(_advance)} తీసుకున్నాం · మార్చు' : askodoxFill('Advance {0} taken · change', [askodoxStepRupees(_advance)]))
                  : (askodoxWords(te, 'అడ్వాన్స్ తీసుకున్నారా? ఎంతో రాయండి', 'Took an advance? Type how much'))),
            ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxJobStepsSave'),
            label: askodoxWords(te, 'జాబ్ కార్డ్ చేయి', 'Make job card'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: _save,
            onSpoken: (w) {
              final p = askodoxSpokenRupees(w);
              if (p != null) setState(() => _typed = '${p ~/ 100}');
            },
          ),
        );
      case 3:
        final made = _made ?? const <String, Object?>{};
        final balance = askodoxPosInt(made['balance_paise']);
        return AskodoxStepScaffold(
          key: const Key('askodoxJobSteps3'),
          title: title,
          step: 3,
          onBack: () => setState(() => _step = 0),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            const Center(child: AskodoxStepDoneMark()),
            const SizedBox(height: 22),
            AskodoxStepBigNumber('${askodoxWords(te, 'టోకెన్', 'Token')} ${made['token'] ?? ''}', label: '${made['item'] ?? ''}', size: 36),
            const SizedBox(height: 10),
            if ('${made['ready_by'] ?? ''}'.isNotEmpty)
              Center(child: Text('${askodoxWords(te, 'రెడీ', 'Ready by')} ${_dayLabel('${made['ready_by']}')}', style: const TextStyle(fontSize: 15))),
            if (_money(made, te).isNotEmpty)
              Center(child: Text(_money(made, te), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
            const SizedBox(height: 10),
            if (balance > 0)
              Center(
                child: AskodoxStepPill(
                    te
                        ? 'మిగతా ${askodoxStepRupees(balance)} — జాబ్ మీద నొక్కి UPI QR.'
                        : askodoxFill('Balance {0} — tap the job for UPI QR.', [askodoxStepRupees(balance)]),
                    kind: 'warn'),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxJobStepsDone'),
            label: askodoxWords(te, 'ఇంకొకటి', 'Another'),
            icon: Icons.add_rounded,
            onPressed: _start,
          ),
        );
    }
    final jobs = askodoxPosList(_data?['jobs']);
    final counts = askodoxPosMap(_data?['counts']);
    final open = askodoxPosInt(counts['received']) + askodoxPosInt(counts['working']) + askodoxPosInt(counts['ready']);
    String tabName(String t) => switch (t) {
          'open' => te ? 'జరుగుతున్నవి ($open)' : askodoxFill('In progress ({0})', [open]),
          'delivered' => te ? 'ఇచ్చేశాం (${askodoxPosInt(counts['delivered'])})' : askodoxFill('Delivered ({0})', [askodoxPosInt(counts['delivered'])]),
          _ => te ? 'రద్దు (${askodoxPosInt(counts['cancelled'])})' : askodoxFill('Cancelled ({0})', [askodoxPosInt(counts['cancelled'])]),
        };
    return AskodoxStepScaffold(
      key: const Key('askodoxJobSteps0'),
      title: title,
      body: _error != null && _data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in const ['open', 'delivered', 'cancelled'])
                    ChoiceChip(
                      key: Key('askodoxJobsTab-$t'),
                      selected: _tab == t,
                      label: Text(tabName(t)),
                      onSelected: (_) => _pickTab(t),
                    ),
                ]),
                const SizedBox(height: 8),
                if (_data == null)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                else ...[
                  AskodoxStepBigNumber('${jobs.length}',
                      label: switch (_tab) {
                        'open' => askodoxWords(te, 'జరుగుతున్న పనులు', 'Open jobs'),
                        'delivered' => askodoxWords(te, 'ఇచ్చేసినవి', 'Delivered'),
                        _ => askodoxWords(te, 'రద్దు అయినవి', 'Cancelled'),
                      },
                      size: 44),
                  const SizedBox(height: 10),
                  if (jobs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                          _tab == 'open'
                              ? (askodoxWords(te, 'ఏ పనీ లేదు. కింద "కొత్త జాబ్" నొక్కండి.', 'No jobs. Tap "New job" below.'))
                              : (askodoxWords(te, 'ఇక్కడ జాబ్స్ లేవు.', 'No jobs here.')),
                          key: const Key('askodoxJobStepsNone'),
                          textAlign: TextAlign.center),
                    ),
                  for (final j in jobs)
                    AskodoxStepPersonRow(
                      key: Key('askodoxJobStepsRow-${j['id']}'),
                      name: '#${j['token']} ${j['item']}',
                      sub: [
                        _statusName('${j['status']}', te),
                        if ('${j['customer_name'] ?? ''}'.isNotEmpty) '${j['customer_name']}',
                        if (_tab == 'open' && '${j['ready_by'] ?? ''}'.isNotEmpty)
                          '${askodoxWords(te, 'రెడీ', 'Ready by')} ${_dayLabel('${j['ready_by']}')}',
                        if (askodoxPosInt(j['advance_paise']) > 0)
                          '${askodoxWords(te, 'అడ్వాన్స్', 'Adv.')} ${askodoxStepRupees(askodoxPosInt(j['advance_paise']))}',
                      ].join(' · '),
                      amount: askodoxPosInt(j['balance_paise']) > 0 ? askodoxStepRupees(askodoxPosInt(j['balance_paise'])) : '✓',
                      amountColor: askodoxPosInt(j['balance_paise']) > 0 ? askodoxStepWarn : askodoxStepDone,
                      onTap: () => unawaited(_tapJob(j)),
                    ),
                ],
              ]),
            ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxJobStepsNew'),
        label: askodoxWords(te, 'కొత్త జాబ్', 'New job'),
        icon: Icons.add_rounded,
        onPressed: _start,
      ),
    );
  }
}

// ============================================================================ monthly
class AskodoxMonthlyStepsScreen extends ConsumerStatefulWidget {
  const AskodoxMonthlyStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxMonthlyStepsScreen> createState() => _MonthlyStepsState();
}

class _MonthlyStepsState extends ConsumerState<AskodoxMonthlyStepsScreen> {
  int _step = 1;
  AskodoxJson? _data;
  Object? _error;
  AskodoxJson? _member;
  String _typed = '';
  bool _busy = false;
  int _left = 0;

  /// Adding a member: 0 = not adding, 1 = which plan, 2 = who, 3 = ✓.
  int _add = 0;
  List<AskodoxJson> _plans = const [];
  AskodoxJson? _plan;
  final _newName = TextEditingController();
  final _newPhone = TextEditingController();
  int _dueDay = 5;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _month => '${_data?['month'] ?? ''}';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadPlans());
  }

  @override
  void dispose() {
    _newName.dispose();
    _newPhone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.monthly(widget.businessId);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadPlans() async {
    try {
      final plans = await _repo.monthlyPlans(widget.businessId);
      if (mounted) setState(() => _plans = plans);
    } catch (_) {}
  }

  void _open(AskodoxJson m) => setState(() {
        _member = m;
        _typed = '${askodoxPosInt(m['left_paise']) ~/ 100}';
        _step = 2;
      });

  Future<void> _pay() async {
    final m = _member;
    if (m == null || _busy) return;
    final paise = askodoxKeypadPaise(_typed);
    setState(() => _busy = true);
    try {
      await _repo.payMonthly(widget.businessId, '${m['id']}', {'amount_paise': paise, 'month': _month});
      if (!mounted) return;
      setState(() {
        _left = (askodoxPosInt(m['left_paise']) - paise).clamp(0, 1 << 40);
        _step = 3;
      });
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- a member's sheet: let this month go, pause, start again, stop (each after a yes / no / stop).
  Future<void> _memberSheet(AskodoxJson m) async {
    final te = _te;
    final id = '${m['id']}';
    final status = '${m['status']}';
    final left = askodoxPosInt(m['left_paise']);
    final name = '${m['name']}';
    final now = switch (status) {
      'paused' => askodoxWords(te, 'విరామంలో', 'Paused'),
      'stopped' => askodoxWords(te, 'ముగిసింది', 'Stopped'),
      _ => left > 0
          ? '${askodoxWords(te, 'ఈ నెల రావాలి', 'Due this month')} ${askodoxStepRupees(left)}'
          : (askodoxWords(te, 'ఈ నెల కట్టారు ✓', 'Paid this month ✓')),
    };
    while (mounted) {
      final pick = await _askSheet(context, '$name · ${m['plan']}', now, [
        if (status == 'active' && left > 0) ('waive', askodoxWords(te, 'ఈ నెల వదిలేయి', "Let this month's fee go"), 'askodoxMemberWaive', false),
        if (status == 'active') ('paused', askodoxWords(te, 'కొన్నాళ్లు విరామం', 'Pause for a while'), 'askodoxMemberPause', false),
        if (status != 'active') ('active', askodoxWords(te, 'మళ్ళీ మొదలు', 'Start again'), 'askodoxMemberStart', false),
        if (status != 'stopped') ('stopped', askodoxWords(te, 'పూర్తిగా ముగించు', 'Stop for good'), 'askodoxMemberStop', false),
      ]);
      if (pick == null || !mounted) return;
      final (question, line, yes) = switch (pick) {
        'waive' => (
            te ? '$name ఈ నెల ($_month) వదిలేయాలా?' : askodoxFill("Let {0}'s fee for this month ({1}) go?", [name, _month]),
            te ? 'ఈ నెల ${askodoxStepRupees(left)} అడగము.' : askodoxFill('We will not ask for {0} this month.', [askodoxStepRupees(left)]),
            askodoxWords(te, 'అవును, వదిలేయి', 'Yes, do not collect it'),
          ),
        'paused' => (
            te ? '$name కి కొన్నాళ్లు విరామం ఇవ్వాలా?' : askodoxFill('Pause {0}?', [name]),
            askodoxWords(te, 'విరామంలో ఉన్నంత కాలం కొత్త నెల బాకీ రాదు. ఎప్పుడైనా మళ్ళీ మొదలు పెట్టొచ్చు.', 'No new monthly fee is asked for while paused. Start again any time.'),
            askodoxWords(te, 'అవును, విరామం', 'Yes, pause'),
          ),
        'stopped' => (
            te ? '$name ని పూర్తిగా ముగించాలా?' : askodoxFill('Stop {0} for good?', [name]),
            askodoxWords(te, 'ఇక ఏ నెలా అడగము. కావాలంటే మళ్ళీ మొదలు పెట్టొచ్చు.', 'The monthly fee will not be asked for any more. You can start again later.'),
            askodoxWords(te, 'అవును, ముగించు', 'Yes, stop'),
          ),
        _ => (
            te ? '$name ని మళ్ళీ మొదలు పెట్టాలా?' : askodoxFill('Start {0} again?', [name]),
            askodoxWords(te, 'ఈ నెల నుంచి మళ్ళీ బాకీ వస్తుంది.', 'The monthly fee will be asked for again from this month.'),
            askodoxWords(te, 'అవును, మొదలు', 'Yes, start'),
          ),
      };
      final said = await _askSheet(context, question, line, [
        ('yes', yes, 'askodoxMonthlyAskYes', true),
        ('edit', askodoxWords(te, 'సరిచెయ్యి, వేరేది', 'Change, something else'), 'askodoxMonthlyAskEdit', false),
        ('no', askodoxWords(te, 'కాదు, ఏమీ మార్చకు', 'No, change nothing'), 'askodoxMonthlyAskNo', false),
      ], stopKey: 'askodoxMonthlyAskStop');
      if (!mounted) return;
      if (said == 'edit') continue;
      if (said != 'yes') return;
      try {
        final out = pick == 'waive'
            ? await _repo.payMonthly(widget.businessId, id, {'waive': true, 'month': _month})
            : await _repo.monthlyMemberStatus(widget.businessId, id, pick);
        if (!mounted) return;
        setState(() {
          if (out['members'] is List) _data = out;
          if ('${_member?['id']}' == id) {
            _member = null;
            _step = 1;
          }
        });
        askodoxPosSnack(context, askodoxWords(te, 'అయింది ✓', 'Done ✓'));
        unawaited(_load());
      } on AskodoxPosException catch (e) {
        if (mounted) askodoxPosSnack(context, e.message(te));
      }
      return;
    }
  }

  // ---- adding a member: which plan (or a new plan) -> who -> ✓.
  void _startAdd() {
    setState(() {
      _add = 1;
      _plan = null;
      _newName.clear();
      _newPhone.clear();
      _dueDay = 5;
    });
    unawaited(_loadPlans());
  }

  Future<void> _newPlan() async {
    final te = _te;
    var name = '';
    var amount = '';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'కొత్త నెల ప్లాన్', 'New monthly plan'),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 10),
            _sheetBox(askodoxWords(te, 'పేరు (రోజూ 1 లీటర్ పాలు, 10వ తరగతి ట్యూషన్…)', 'Name (1 L milk daily, Class 10 tuition…)'), '',
                (v) => name = v,
                key: const Key('askodoxPlanName')),
            _sheetBox(askodoxWords(te, 'నెలకి ₹', '₹ a month'), '', (v) => amount = v,
                key: const Key('askodoxPlanAmount'), keyboard: const TextInputType.numberWithOptions(decimal: true)),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxPlanSave'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () => Navigator.pop(sheet, true),
                child: Text(askodoxWords(te, 'ప్లాన్ సేవ్', 'Save plan'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    );
    final paise = askodoxParsePaise(amount.trim()) ?? 0;
    if (ok != true || !mounted || name.trim().isEmpty) return;
    if (paise <= 0) {
      askodoxPosSnack(context, askodoxWords(te, 'ప్లాన్‌కి నెల ధర రాయండి.', 'Give the plan its monthly price.'));
      return;
    }
    try {
      final plan = await _repo.saveMonthlyPlan(widget.businessId, {'name': name.trim(), 'amount_paise': paise});
      if (!mounted) return;
      setState(() {
        _plans = [..._plans.where((p) => '${p['id']}' != '${plan['id']}'), plan];
        _plan = plan;
        _add = 2;
      });
      unawaited(_loadPlans());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _saveMember() async {
    final plan = _plan;
    if (plan == null || _busy || _newName.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.addMonthlyMember(widget.businessId, {
        'plan_id': '${plan['id']}',
        'name': _newName.text.trim(),
        'phone': _newPhone.text.trim(),
        'due_day': _dueDay,
      });
      if (!mounted) return;
      setState(() {
        if (out['members'] is List) _data = out;
        _add = 3;
      });
      unawaited(_load());
      unawaited(_loadPlans());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _planLine(AskodoxJson p, bool te) =>
      '${askodoxStepRupees(askodoxPosInt(p['amount_paise']))}${askodoxWords(te, ' నెలకి', ' a month')}'
      ' · ${askodoxPosInt(p['members'])} ${te ? 'మంది' : askodoxWordsFor('members')}';

  Widget _adding(String title) {
    final te = _te;
    final plan = _plan;
    if (_add == 3 && plan != null) {
      return AskodoxStepScaffold(
        key: const Key('askodoxMemberSteps3'),
        title: title,
        step: 3,
        onBack: () => setState(() => _add = 0),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 22),
          AskodoxStepBigNumber(_newName.text.trim(), label: askodoxWords(te, 'చేర్చాం', 'Added'), size: 32),
          const SizedBox(height: 10),
          Center(
            child: AskodoxStepPill(
                te
                    ? '${plan['name']} · ${askodoxStepRupees(askodoxPosInt(plan['amount_paise']))} నెలకి · ప్రతి నెల $_dueDay వ తేదీకి'
                    : askodoxFill('{0} · {1} a month · pays by date {2}', [plan['name'], askodoxStepRupees(askodoxPosInt(plan['amount_paise'])), _dueDay]),
                kind: 'info'),
          ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxMemberStepsAnother'),
          label: askodoxWords(te, 'ఇంకొకరు', 'Another member'),
          icon: Icons.person_add_alt_1,
          onPressed: _startAdd,
        ),
      );
    }
    if (_add == 2 && plan != null) {
      return AskodoxStepScaffold(
        key: const Key('askodoxMemberSteps2'),
        title: title,
        step: 2,
        question: askodoxWords(te, 'ఎవరు?', 'Who?'),
        onBack: () => setState(() => _add = 1),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          Center(
              child: AskodoxStepPill('${plan['name']} · ${askodoxStepRupees(askodoxPosInt(plan['amount_paise']))}', kind: 'info')),
          const SizedBox(height: 12),
          TextField(
            key: const Key('askodoxMemberName'),
            controller: _newName,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'), border: const OutlineInputBorder()),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('askodoxMemberPhone'),
            controller: _newPhone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'ఫోన్ నంబర్ (గుర్తు చేయడానికి)', 'Phone (for reminders)'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          _stepper(te ? 'ప్రతి నెల $_dueDay వ తేదీకి కట్టాలి' : askodoxFill('Pays by date {0} of each month', [_dueDay]),
              _dueDay > 1 ? () => setState(() => _dueDay--) : null, _dueDay < 28 ? () => setState(() => _dueDay++) : null,
              keyBase: 'askodoxMemberDueDay'),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxMemberSave'),
          label: askodoxWords(te, 'సభ్యుడిని చేర్చు', 'Add member'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: _newName.text.trim().isEmpty ? null : _saveMember,
          onSpoken: (w) => setState(() => _newName.text = w.trim()),
        ),
      );
    }
    final plans = [for (final p in _plans) if (p['active'] != false) p];
    return AskodoxStepScaffold(
      key: const Key('askodoxMemberSteps1'),
      title: title,
      step: 1,
      question: askodoxWords(te, 'ఏ ప్లాన్?', 'Which plan?'),
      onBack: () => setState(() => _add = 0),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        if (plans.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
            child: Text(
                askodoxWords(te, 'ముందు ఒక ప్లాన్ చేయండి: ప్రతి నెల ఏం ఇస్తారు, ఎంత (రోజూ 1 లీటర్ పాలు ₹1,500).', 'First make a plan: what you give each month and its price (1 L milk daily ₹1,500).'),
                key: const Key('askodoxMemberStepsNoPlan'),
                textAlign: TextAlign.center),
          ),
        for (final p in plans) ...[
          AskodoxStepChoice(
            key: Key('askodoxMemberPlan-${p['id']}'),
            icon: Icons.event_repeat_rounded,
            color: askodoxStepInfo,
            title: '${p['name']}',
            sub: _planLine(p, te),
            onTap: () => setState(() {
              _plan = p;
              _add = 2;
            }),
          ),
          const SizedBox(height: 10),
        ],
        OutlinedButton.icon(
          key: const Key('askodoxPlanAdd'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _newPlan,
          icon: const Icon(Icons.add),
          label: Text(askodoxWords(te, 'కొత్త ప్లాన్', 'New plan')),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'నెలవారీ', 'Monthly');
    if (_add > 0) return _adding(title);
    final m = _member;
    if (_step == 2 && m != null) {
      final wa = '${m['whatsapp_url'] ?? ''}';
      return AskodoxStepScaffold(
        key: const Key('askodoxMonthlySteps2'),
        title: title,
        step: 2,
        question: askodoxWords(te, 'ఎంత కట్టారు?', 'How much did they pay?'),
        onBack: () => setState(() => _step = 1),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
          Center(child: Text('${m['name']} · ${m['plan']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          const SizedBox(height: 6),
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(
              key: const Key('askodoxMonthlyStepsQr'),
              icon: const Icon(Icons.qr_code_2_rounded),
              label: const Text('UPI QR'),
              onPressed: () => unawaited(askodoxShowCollectQr(context, ref,
                      businessId: widget.businessId, kind: 'member', refId: '${m['id']}', month: _month)
                  .then((_) => _load())),
            ),
            if (wa.isNotEmpty)
              OutlinedButton.icon(
                key: Key('askodoxMemberRemind-${m['id']}'),
                icon: const Icon(Icons.chat_outlined),
                label: Text(askodoxWords(te, 'WhatsApp లో గుర్తు చేయి', 'Remind on WhatsApp')),
                onPressed: () => unawaited(launchUrl(Uri.parse(wa), mode: LaunchMode.externalApplication)),
              ),
            TextButton(
              key: const Key('askodoxMonthlyStepsMember'),
              onPressed: () => unawaited(_memberSheet(m)),
              child: Text(askodoxWords(te, 'ఈ నెల వదిలేయి / విరామం', 'Let this month go / pause')),
            ),
          ]),
          const SizedBox(height: 8),
          AskodoxStepAmountPad(
            value: _typed,
            onChanged: (v) => setState(() => _typed = v),
            quick: [(te ? 'మొత్తం ${askodoxStepRupees(askodoxPosInt(m['left_paise']))}' : askodoxFill('All {0}', [askodoxStepRupees(askodoxPosInt(m['left_paise']))]), '${askodoxPosInt(m['left_paise']) ~/ 100}')],
          ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxMonthlyStepsGot'),
          label: askodoxWords(te, 'వచ్చింది', 'Received'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: askodoxKeypadPaise(_typed) > 0 ? _pay : null,
          onSpoken: (w) {
            final p = askodoxSpokenRupees(w);
            if (p != null) setState(() => _typed = '${p ~/ 100}');
          },
        ),
      );
    }
    if (_step == 3 && m != null) {
      return AskodoxStepScaffold(
        key: const Key('askodoxMonthlySteps3'),
        title: title,
        step: 3,
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 22),
          AskodoxStepBigNumber(te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} వచ్చింది' : askodoxFill('{0} received', [askodoxStepRupees(askodoxKeypadPaise(_typed))]),
              label: '${m['name']}', size: 32),
          const SizedBox(height: 10),
          Center(
              child: AskodoxStepPill(_left > 0 ? (te ? 'ఇంకా ${askodoxStepRupees(_left)}' : askodoxFill('{0} still to pay', [askodoxStepRupees(_left)])) : (askodoxWords(te, 'ఈ నెల పూర్తి ✓', 'This month done ✓')),
                  kind: _left > 0 ? 'warn' : 'good')),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxMonthlyStepsNext'),
          label: askodoxWords(te, 'ఇంకొకరు', 'Someone else'),
          icon: Icons.arrow_forward_rounded,
          onPressed: () => setState(() {
            _member = null;
            _step = 1;
          }),
        ),
      );
    }
    final members = askodoxPosList(_data?['members']);
    final collected = askodoxPosInt(_data?['collected_paise']);
    return AskodoxStepScaffold(
      key: const Key('askodoxMonthlySteps1'),
      title: title,
      sub: _month,
      step: 1,
      question: askodoxWords(te, 'ఎవరు కట్టారు?', 'Who paid?'),
      body: _error != null && _data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : _data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(_data?['owed_paise'])),
                        label: askodoxWords(te, 'ఈ నెల రావాల్సింది', 'Still to come this month'), color: askodoxStepWarn, size: 40),
                    if (collected > 0) ...[
                      const SizedBox(height: 6),
                      Center(
                        child: AskodoxStepPill(
                            te ? 'ఈ నెల వచ్చింది ${askodoxStepRupees(collected)}' : askodoxFill('Received this month {0}', [askodoxStepRupees(collected)]),
                            key: const Key('askodoxMonthlyStepsCollected'),
                            kind: 'good'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (members.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'సభ్యులు లేరు. కింద "సభ్యుడిని చేర్చు" నొక్కండి.', 'No members yet. Tap "Add a member" below.'),
                            key: const Key('askodoxMonthlyStepsNone'), textAlign: TextAlign.center),
                      ),
                    for (final x in members)
                      if (x['status'] == 'active')
                        AskodoxStepPersonRow(
                          key: Key('askodoxMonthlyStepsRow-${x['id']}'),
                          name: '${x['name']}',
                          sub: '${x['plan']}${x['late'] == true ? (askodoxWords(te, ' · ఆలస్యం', ' · late')) : ''}',
                          amount: askodoxPosInt(x['left_paise']) > 0 ? askodoxStepRupees(askodoxPosInt(x['left_paise'])) : '✓',
                          amountColor: askodoxPosInt(x['left_paise']) > 0 ? askodoxStepWarn : askodoxStepDone,
                          onTap: askodoxPosInt(x['left_paise']) > 0 ? () => _open(x) : () => unawaited(_memberSheet(x)),
                        )
                      else
                        AskodoxStepPersonRow(
                          key: Key('askodoxMonthlyStepsRow-${x['id']}'),
                          name: '${x['name']}',
                          sub: '${x['plan']} · ${x['status'] == 'paused' ? (askodoxWords(te, 'విరామంలో', 'Paused')) : (askodoxWords(te, 'ముగిసింది', 'Stopped'))}',
                          amount: '—',
                          amountColor: askodoxStepMuted,
                          onTap: () => unawaited(_memberSheet(x)),
                        ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxMemberAdd'),
        label: askodoxWords(te, 'సభ్యుడిని చేర్చు', 'Add a member'),
        icon: Icons.person_add_alt_1,
        onPressed: _data == null ? null : _startAdd,
      ),
    );
  }
}

// ============================================================================ bookings
class AskodoxBookingStepsScreen extends ConsumerStatefulWidget {
  const AskodoxBookingStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBookingStepsScreen> createState() => _BookingStepsState();
}

class _BookingStepsState extends ConsumerState<AskodoxBookingStepsScreen> {
  int _step = 0; // 0 = the day's list, 1..3 = a new booking
  DateTime _day = _today();
  AskodoxJson? _data;
  List<AskodoxJson> _items = const [];
  Object? _error;
  AskodoxJson? _item;
  TimeOfDay _time = const TimeOfDay(hour: 10, minute: 0);
  int _nights = 1;
  int _people = 1;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _busy = false;
  AskodoxJson? _made;
  // Hotels, lodges, homestays and day rentals: their kit says "book by day" (rooms by date), so a new bookable
  // thing starts as "by day" for them (marketplace wave 2, owner 2026-12-11).
  String _newMode = 'slot';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_kitMode());
  }

  Future<void> _kitMode() async {
    try {
      final biz = await _repo.business(widget.businessId);
      final kit = biz['kit'];
      final mode = kit is Map ? '${kit['book_mode'] ?? ''}' : '';
      if (mounted && (mode == 'day' || mode == 'slot')) setState(() => _newMode = mode);
    } catch (_) {}
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final day = _isoDay(_day);
    try {
      final items = await _repo.bookItems(widget.businessId);
      final d = await _repo.shopBookings(widget.businessId, day: day);
      if (mounted && day == _isoDay(_day)) {
        setState(() {
          _items = items;
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _pickDay(DateTime d) {
    setState(() {
      _day = d;
      if (_step == 0) _data = null;
    });
    if (_step == 0) unawaited(_load());
  }

  void _toList() {
    setState(() => _step = 0);
    unawaited(_load());
  }

  // ---- what can be booked (rooms by day, chairs / OP / slots by time)
  Future<void> _editItem([AskodoxJson? item]) async {
    final te = _te;
    var name = '${item?['name'] ?? ''}';
    var minutes = '${item?['slot_minutes'] ?? 30}';
    var capacity = '${item?['capacity'] ?? 1}';
    var price = askodoxPosInt(item?['price_paise']) > 0 ? askodoxPaise(askodoxPosInt(item?['price_paise']), symbol: false) : '';
    var mode = '${item?['mode'] ?? _newMode}';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, set) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(askodoxWords(te, 'బుక్ చేసేది', 'What can be booked'),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 10),
              _sheetBox(askodoxWords(te, 'పేరు (రూమ్ 101, కుర్చీ 1, డా. రావు OP, హాల్)', 'Name (Room 101, Chair 1, Dr Rao OP, Hall)'), name,
                  (v) => name = v,
                  key: const Key('askodoxBookItemName')),
              AskodoxStepToggle(
                key: const Key('askodoxBookItemMode'),
                options: [('slot', askodoxWords(te, 'సమయం ప్రకారం', 'By time')), ('day', askodoxWords(te, 'రోజుల ప్రకారం', 'By day'))],
                value: mode,
                onChanged: (v) => set(() => mode = v),
              ),
              const SizedBox(height: 10),
              if (mode == 'slot')
                _sheetBox(askodoxWords(te, 'ఒక్కసారికి ఎన్ని నిమిషాలు', 'Minutes each time'), minutes, (v) => minutes = v,
                    key: const Key('askodoxBookItemMinutes'), keyboard: TextInputType.number),
              _sheetBox(askodoxWords(te, 'ఎంత మంది పడతారు', 'How many people it takes'), capacity, (v) => capacity = v,
                  keyboard: TextInputType.number),
              _sheetBox(mode == 'day' ? (askodoxWords(te, 'ఒక రోజు ధర (₹)', 'Price a day (₹)')) : (askodoxWords(te, 'ధర (₹)', 'Price (₹)')), price,
                  (v) => price = v,
                  keyboard: const TextInputType.numberWithOptions(decimal: true)),
              SizedBox(
                height: 54,
                child: FilledButton(
                  key: const Key('askodoxBookItemSave'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: () => Navigator.pop(sheet, true),
                  child: Text(askodoxWords(te, 'సేవ్', 'Save'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok != true || !mounted || name.trim().isEmpty) return;
    try {
      await _repo.saveBookItem(widget.businessId, {
        if (item != null) 'id': item['id'],
        'name': name.trim(),
        'mode': mode,
        'slot_minutes': int.tryParse(minutes.trim()) ?? 30,
        'capacity': int.tryParse(capacity.trim()) ?? 1,
        'price_paise': askodoxParsePaise(price) ?? 0,
      });
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Future<void> _itemsSheet() async {
    final te = _te;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(12), children: [
          Text(askodoxWords(te, 'బుక్ చేసేవి', 'What can be booked'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(askodoxWords(te, 'రూమ్‌లు, కుర్చీలు, డాక్టర్ OP, హాల్, ట్రాక్టర్…', 'Rooms, chairs, a doctor\'s OP, a hall, a tractor…')),
            ),
          for (final it in _items)
            ListTile(
              key: Key('askodoxBookItem-${it['id']}'),
              title: Text('${it['name']}'),
              subtitle: Text(_itemLine(it, te)),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(_editItem(it));
              },
            ),
          FilledButton.icon(
            key: const Key('askodoxBookItemAdd'),
            onPressed: () {
              Navigator.pop(sheet);
              unawaited(_editItem());
            },
            icon: const Icon(Icons.add),
            label: Text(askodoxWords(te, 'కొత్తది చేర్చు', 'Add one')),
          ),
        ]),
      ),
    );
  }

  String _itemLine(AskodoxJson it, bool te) => [
        it['mode'] == 'day'
            ? (askodoxWords(te, 'రోజుల ప్రకారం', 'By day'))
            : (te ? '${it['slot_minutes']} నిమి' : askodoxFill('{0} min', [it['slot_minutes']])),
        te ? '${it['capacity']} మంది' : askodoxFill('{0} people', [it['capacity']]),
        if (askodoxPosInt(it['price_paise']) > 0)
          '${askodoxStepRupees(askodoxPosInt(it['price_paise']))}${it['mode'] == 'day' ? (askodoxWords(te, ' / రోజు', ' / day')) : ''}',
      ].join(' · ');

  // ---- a new booking: what + when -> who -> ✓
  void _start() {
    if (_items.isEmpty) {
      unawaited(_editItem());
      return;
    }
    setState(() {
      _item = _items.length == 1 ? _items.first : null;
      _time = const TimeOfDay(hour: 10, minute: 0);
      _nights = 1;
      _people = 1;
      _name.clear();
      _phone.clear();
      _made = null;
      _step = 1;
    });
  }

  Future<void> _book() async {
    final item = _item;
    if (item == null || _busy) return;
    setState(() => _busy = true);
    try {
      final made = await _repo.addBooking(widget.businessId, {
        'item_id': item['id'],
        'name': _name.text.trim(),
        'phone': _phone.text.trim(),
        'people': _people,
        if (item['mode'] == 'day') ...{
          'from_date': _isoDay(_day),
          'to_date': _isoDay(_day.add(Duration(days: _nights))),
        } else
          'at': '${_isoDay(_day)}T${_two(_time.hour)}:${_two(_time.minute)}:00',
      });
      if (!mounted) return;
      setState(() {
        _made = made;
        _step = 3;
      });
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _when(AskodoxJson b) => b['mode'] == 'day'
      ? '${_dayLabel('${b['start']}')} → ${_dayLabel('${b['end']}')}'
      : '${_dayLabel('${b['start']}')} ${_clock('${b['start']}')}';

  Future<void> _tap(AskodoxJson b) async {
    final te = _te;
    const next = {
      'booked': ['arrived', 'done', 'no_show', 'cancelled'],
      'arrived': ['done', 'cancelled'],
    };
    final moves = next['${b['status']}'] ?? const <String>[];
    final line = [
      _when(b),
      if ('${b['customer_phone'] ?? ''}'.isNotEmpty) '${b['customer_phone']}',
      te ? '${b['people']} మంది' : askodoxFill('{0} people', [b['people']]),
      if (b['from_app'] == true) 'ASKODOX',
    ].join(' · ');
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${b['item']} · ${b['customer_name']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(line, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: askodoxStepMuted)),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              for (final s in moves)
                FilledButton(
                  key: Key('askodoxBookingStepsMove-${b['id']}-$s'),
                  style: FilledButton.styleFrom(minimumSize: const Size(130, 54)),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    try {
                      await _repo.bookingStatus(widget.businessId, '${b['id']}', s);
                    } on AskodoxPosException catch (e) {
                      if (mounted) askodoxPosSnack(context, e.message(te));
                    }
                    await _load();
                  },
                  child: Text(_statusName(s, te), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              OutlinedButton.icon(
                key: Key('askodoxBookingStepsQr-${b['id']}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(130, 54)),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('UPI QR'),
                onPressed: () {
                  Navigator.pop(ctx);
                  unawaited(askodoxShowCollectQr(context, ref, businessId: widget.businessId, kind: 'booking', refId: '${b['id']}'));
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'బుకింగ్స్', 'Bookings');
    final more = [
      AskodoxStepMore('askodoxBookItems', askodoxWords(te, 'బుక్ చేసేవి (రూమ్‌లు, కుర్చీలు, OP…)', 'What can be booked (rooms, chairs, OP…)'),
          Icons.tune, _itemsSheet),
    ];
    switch (_step) {
      case 1:
        final item = _item;
        return AskodoxStepScaffold(
          key: const Key('askodoxBookingSteps1'),
          title: title,
          step: 1,
          question: askodoxWords(te, 'ఏది, ఎప్పుడు?', 'What, and when?'),
          onBack: _toList,
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            _DayChips(day: _day, onDay: _pickDay, prefix: 'askodoxBookingDay'),
            const SizedBox(height: 10),
            for (final it in _items) ...[
              AskodoxStepChoice(
                key: Key('askodoxBookingItem-${it['id']}'),
                icon: it['mode'] == 'day' ? Icons.event : Icons.schedule,
                color: askodoxStepInfo,
                title: '${it['name']}',
                sub: _itemLine(it, te),
                selected: '${item?['id']}' == '${it['id']}',
                onTap: () => setState(() => _item = it),
              ),
              const SizedBox(height: 10),
            ],
            if (item != null && item['mode'] == 'day')
              _stepper(te ? 'రాత్రులు: $_nights' : askodoxFill('Nights: {0}', [_nights]), _nights > 1 ? () => setState(() => _nights--) : null,
                  _nights < 60 ? () => setState(() => _nights++) : null,
                  keyBase: 'askodoxBookingNights')
            else if (item != null)
              OutlinedButton.icon(
                key: const Key('askodoxBookingTime'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () async {
                  final picked = await showTimePicker(context: context, initialTime: _time);
                  if (picked != null && mounted) setState(() => _time = picked);
                },
                icon: const Icon(Icons.schedule),
                label: Text('${_dayWords(_day, te)} · ${_time.format(context)}'),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxBookingStepsNext1'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward_rounded,
            onPressed: item == null ? null : () => setState(() => _step = 2),
          ),
        );
      case 2:
        final item = _item ?? const <String, Object?>{};
        return AskodoxStepScaffold(
          key: const Key('askodoxBookingSteps2'),
          title: title,
          step: 2,
          question: askodoxWords(te, 'ఎవరికి?', 'Who is it for?'),
          onBack: () => setState(() => _step = 1),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            Center(
              child: AskodoxStepPill(
                  item['mode'] == 'day'
                      ? '${item['name']} · ${_dayLabel(_day.toIso8601String())} → ${_dayLabel(_day.add(Duration(days: _nights)).toIso8601String())}'
                      : '${item['name']} · ${_dayWords(_day, te)} ${_time.format(context)}',
                  kind: 'info'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('askodoxBookingName'),
              controller: _name,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('askodoxBookingPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ నంబర్', 'Phone number'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            _stepper(te ? '$_people మంది' : askodoxFill('{0} people', [_people]), _people > 1 ? () => setState(() => _people--) : null,
                _people < 5000 ? () => setState(() => _people++) : null,
                keyBase: 'askodoxBookingPeople'),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxBookingSave'),
            label: askodoxWords(te, 'బుక్ చేయి', 'Book'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: _book,
            onSpoken: (w) => setState(() => _name.text = w.trim()),
          ),
        );
      case 3:
        final made = _made ?? const <String, Object?>{};
        return AskodoxStepScaffold(
          key: const Key('askodoxBookingSteps3'),
          title: title,
          step: 3,
          onBack: _toList,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            const Center(child: AskodoxStepDoneMark()),
            const SizedBox(height: 22),
            AskodoxStepBigNumber('${made['item'] ?? _item?['name'] ?? ''}', label: askodoxWords(te, 'బుక్ అయింది', 'Booked'), size: 32),
            const SizedBox(height: 10),
            Center(child: AskodoxStepPill(_when(made), kind: 'info')),
            const SizedBox(height: 14),
            if ('${made['id'] ?? ''}'.isNotEmpty)
              Center(
                child: OutlinedButton.icon(
                  key: const Key('askodoxBookingStepsDoneQr'),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(askodoxWords(te, 'అడ్వాన్స్ కోసం UPI QR', 'UPI QR for an advance')),
                  onPressed: () => unawaited(
                      askodoxShowCollectQr(context, ref, businessId: widget.businessId, kind: 'booking', refId: '${made['id']}')),
                ),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxBookingStepsAnother'),
            label: askodoxWords(te, 'ఇంకో బుకింగ్', 'Another booking'),
            icon: Icons.add_rounded,
            onPressed: _start,
          ),
        );
    }
    final list = askodoxPosList(_data?['bookings']);
    final upcoming = askodoxPosInt(_data?['upcoming']);
    return AskodoxStepScaffold(
      key: const Key('askodoxBookingSteps0'),
      title: title,
      sub: _dayWords(_day, te),
      more: more,
      body: _error != null && _data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                _DayChips(day: _day, onDay: _pickDay, prefix: 'askodoxBookDay'),
                const SizedBox(height: 8),
                if (_data == null)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                else ...[
                  AskodoxStepBigNumber('${list.length}',
                      label: te ? '${_dayWords(_day, te)} బుకింగ్స్' : askodoxFill('Bookings · {0}', [_dayWords(_day, te)]), size: 44),
                  const SizedBox(height: 10),
                  if (_items.isEmpty)
                    AskodoxStepChoice(
                      key: const Key('askodoxBookStart'),
                      icon: Icons.add_home_work_outlined,
                      color: askodoxStepInfo,
                      title: askodoxWords(te, 'ముందు బుక్ చేసేవి చేర్చండి', 'First add what can be booked'),
                      sub: askodoxWords(te, 'రూమ్‌లు, కుర్చీలు, డాక్టర్ OP, హాల్, ట్రాక్టర్…', 'Rooms, chairs, a doctor\'s OP, a hall, a tractor…'),
                      onTap: () => unawaited(_editItem()),
                    )
                  else if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(askodoxWords(te, 'ఆ రోజు బుకింగ్స్ లేవు.', 'No bookings this day.'),
                          key: const Key('askodoxBookingStepsNone'), textAlign: TextAlign.center),
                    ),
                  if (_items.isEmpty) const SizedBox(height: 10),
                  for (final b in list)
                    AskodoxStepPersonRow(
                      key: Key('askodoxBookingStepsRow-${b['id']}'),
                      name: '${b['item']}',
                      sub: [
                        if (b['mode'] == 'day')
                          '${_dayLabel('${b['start']}')} → ${_dayLabel('${b['end']}')}'
                        else
                          _clock('${b['start']}'),
                        if ('${b['customer_name'] ?? ''}'.isNotEmpty) '${b['customer_name']}',
                        _statusName('${b['status']}', te),
                        if (b['from_app'] == true) 'ASKODOX',
                      ].where((s) => s.isNotEmpty).join(' · '),
                      amount: '${b['people']}',
                      amountColor: askodoxStepInfo,
                      onTap: () => unawaited(_tap(b)),
                    ),
                  if (upcoming > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                          te ? 'తర్వాతి రోజుల్లో ఇంకా ${askodoxHowMany(upcoming, 'బుకింగ్ ఉంది', 'బుకింగ్స్ ఉన్నాయి')}.' : askodoxFill('{0} more bookings on later days.', [upcoming]),
                          key: const Key('askodoxBookingStepsUpcoming'),
                          textAlign: TextAlign.center),
                    ),
                ],
              ]),
            ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxBookAdd'),
        label: askodoxWords(te, 'బుకింగ్ చేయి', 'Add a booking'),
        icon: Icons.add_rounded,
        onPressed: _data == null ? null : _start,
      ),
    );
  }
}
