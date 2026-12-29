import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/maps/place_row.dart';
import '../pos/data/pos_repository.dart';
import '../shops/domain/shop_pin.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';

/// Way 8 (owner 2026-11-30): seats / tickets for cinema screens, buses and event halls -- ONE engine
/// (`backend/app/services/pos_seats.py`). Owner: `/biz/:id/seats` (screens / buses, shows / trips, counter sale on the
/// seat map). Customer: `/shops/:id/shows` (pick seats, book) and `/me/tickets`.

String _rupees(Object? paise) => '₹${((paise as num?) ?? 0) ~/ 100}';

/// The seat map: one small box per seat, row by row. Taken = grey; chosen = saffron.
class AskodoxSeatMap extends StatelessWidget {
  const AskodoxSeatMap({super.key, required this.map, required this.chosen, required this.onTap});

  final List<List<Map>> map;
  final Set<String> chosen;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      key: const Key('askodoxSeatMap'),
      scrollDirection: Axis.horizontal,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          height: 6,
          width: (map.isEmpty ? 0 : map.first.length) * 34.0,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(color: AskodoxLook.line, borderRadius: BorderRadius.circular(3)),
        ),
        for (final row in map)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              for (final seat in row)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: InkWell(
                    key: ValueKey('askodoxSeat-${seat['seat']}'),
                    onTap: seat['taken'] == true ? null : () => onTap('${seat['seat']}'),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: seat['taken'] == true
                            ? AskodoxLook.line
                            : chosen.contains(seat['seat'])
                                ? AskodoxLook.accent
                                : AskodoxLook.sheet,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: scheme.primary.withValues(alpha: .4)),
                      ),
                      child: Text('${seat['seat']}', style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}

int _priceOf(Map show, List<List<Map>> map, Set<String> chosen) {
  final prices = (show['prices'] as Map?) ?? const {};
  var total = 0;
  for (final row in map) {
    for (final seat in row) {
      if (chosen.contains(seat['seat'])) total += ((prices[seat['class']] ?? prices['all'] ?? 0) as num).toInt();
    }
  }
  return total;
}

List<List<Map>> _mapOf(Map show) => [
      for (final row in (show['map'] as List? ?? const [])) [for (final seat in (row as List)) seat as Map],
    ];

// ------------------------------------------------------------------ owner --
class AskodoxSeatsOwnerScreen extends ConsumerStatefulWidget {
  const AskodoxSeatsOwnerScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxSeatsOwnerScreen> createState() => _OwnerState();
}

class _OwnerState extends ConsumerState<AskodoxSeatsOwnerScreen> {
  List<Map> _units = const [], _shows = const [];
  String _error = '';
  bool _loading = true;
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final units = await _repo.seatUnits(widget.businessId);
      final shows = await _repo.seatShows(widget.businessId);
      if (mounted) {
        setState(() {
          _units = units;
          _shows = shows;
          _error = '';
        });
        unawaited(_loadRules());
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _addUnit() async {
    final name = TextEditingController(), rows = TextEditingController(), per = TextEditingController();
    final classes = TextEditingController();
    final te = _te;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'స్క్రీన్ / బస్ / హాల్', 'Screen / bus / hall')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(key: const Key('askodoxSeatUnitName'), controller: name,
                decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు (Screen 1, బస్ AP16...)', 'Name (Screen 1, bus AP16...)'))),
            TextField(key: const Key('askodoxSeatUnitRows'), controller: rows, keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: askodoxWords(te, 'వరుసలు (A, B, C...)', 'Rows (A, B, C...)'))),
            TextField(key: const Key('askodoxSeatUnitPer'), controller: per, keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: askodoxWords(te, 'ఒక్కో వరుసలో సీట్లు', 'Seats per row'))),
            TextField(controller: classes,
                decoration: InputDecoration(
                    labelText: askodoxWords(te, 'తరగతులు (కావాలంటే): A-C Gold, D-J Silver', 'Classes (optional): A-C Gold, D-J Silver'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxSeatUnitSave'), onPressed: () => Navigator.pop(d, true),
              child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.saveSeatUnit(widget.businessId, {
        'name': name.text.trim(),
        'rows': int.tryParse(rows.text.trim()) ?? 0,
        'per_row': int.tryParse(per.text.trim()) ?? 0,
        'classes': classes.text.trim(),
      });
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
  }

  Future<void> _addShow() async {
    if (_units.isEmpty) return;
    final te = _te;
    var unit = '${_units.first['id']}';
    final title = TextEditingController(), price = TextEditingController();
    var when = DateTime.now().add(const Duration(hours: 3));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(askodoxWords(te, 'కొత్త షో / ట్రిప్', 'New show / trip')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButton<String>(
                value: unit,
                isExpanded: true,
                items: [for (final u in _units) DropdownMenuItem(value: '${u['id']}', child: Text('${u['name']}'))],
                onChanged: (v) => set(() => unit = v ?? unit),
              ),
              TextField(key: const Key('askodoxSeatShowTitle'), controller: title,
                  decoration: InputDecoration(labelText: askodoxWords(te, 'సినిమా / రూట్ / ఈవెంట్', 'Movie / route / event'))),
              TextField(key: const Key('askodoxSeatShowPrice'), controller: price, keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: askodoxWords(te, 'టికెట్ ధర ₹', 'Ticket price ₹'))),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final day = await showDatePicker(context: d, initialDate: when, firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 120)));
                  if (day == null || !d.mounted) return;
                  final time = await showTimePicker(context: d, initialTime: TimeOfDay.fromDateTime(when));
                  if (time == null) return;
                  set(() => when = DateTime(day.year, day.month, day.day, time.hour, time.minute));
                },
                child: Text('${when.day}/${when.month} ${time12(when)}'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
            FilledButton(key: const Key('askodoxSeatShowSave'), onPressed: () => Navigator.pop(d, true),
                child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final rupees = int.tryParse(price.text.trim()) ?? 0;
    final unitRow = _units.firstWhere((u) => '${u['id']}' == unit);
    try {
      await _repo.addSeatShow(widget.businessId, {
        'unit_id': unit,
        'title': title.text.trim(),
        'starts_at': when.toIso8601String().substring(0, 16),
        'prices': {
          'all': rupees * 100,
          for (final c in (unitRow['classes'] as List? ?? const [])) '$c': rupees * 100,
        },
      });
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
  }

  int _cancelHoursValue = 1;

  Future<void> _loadRules() async {
    try {
      final r = await ref.read(askodoxPosRepositoryProvider).seatRules(widget.businessId);
      if (mounted) setState(() => _cancelHoursValue = (r['cancel_hours'] as num?)?.toInt() ?? 1);
    } catch (_) {}
  }

  /// Owner 2026-12-11: the venue's own cancel rule (0 = customers cannot cancel in the app; up to 72 hours).
  Future<void> _cancelHours() async {
    final te = _te;
    final ctrl = TextEditingController(text: '$_cancelHoursValue');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'షోకి ఎన్ని గంటల ముందు వరకు రద్దు?', 'Cancel up to how many hours before?')),
        content: TextField(
          key: const Key('askodoxSeatCancelHoursField'),
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(helperText: askodoxWords(te, '0 నుంచి 72 (0 = యాప్‌లో రద్దు లేదు)', '0 to 72 (0 = cannot cancel in the app)')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxSeatCancelHoursSave'), onPressed: () => Navigator.pop(d, true),
              child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    final hours = int.tryParse(ctrl.text.trim());
    ctrl.dispose();
    if (ok != true || hours == null || !mounted) return;
    try {
      final r = await ref.read(askodoxPosRepositoryProvider).saveSeatRules(widget.businessId, hours);
      if (!mounted) return;
      setState(() => _cancelHoursValue = (r['cancel_hours'] as num?)?.toInt() ?? hours);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['reply'] ?? ''}')));
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'సీట్లు & టికెట్లు', 'Seats & tickets'))),
      body: SafeArea(
        child: _loading
            ? const AskodoxPageLoading()
            : ListView(key: const Key('askodoxSeatsOwner'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                if (_error.isNotEmpty) Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                Text(askodoxWords(te, 'స్క్రీన్లు / బస్సులు / హాళ్లు', 'Screens / buses / halls'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                for (final u in _units)
                  ListTile(title: Text('${u['name']}'), subtitle: Text('${u['seats']} ${te ? 'సీట్లు' : askodoxWordsFor('seats')}')),
                OutlinedButton.icon(
                    key: const Key('askodoxSeatUnitAdd'),
                    onPressed: _addUnit,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(askodoxWords(te, 'స్క్రీన్ / బస్ కలుపు', 'Add a cinema screen / bus'))),
                const SizedBox(height: 18),
                Text(askodoxWords(te, 'షోలు / ట్రిప్పులు', 'Shows / trips'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                for (final s in _shows)
                  Card(
                    child: ListTile(
                      key: ValueKey('askodoxSeatShow-${s['id']}'),
                      title: Text('${s['title']} · ${s['unit']}'),
                      subtitle: Text('${s['when']} · ${s['free']}/${s['seats']} ${te ? 'ఖాళీ' : askodoxWordsFor('free')}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await context.push('/biz/${widget.businessId}/seats/${s['id']}');
                        _load();
                      },
                    ),
                  ),
                if (_units.isNotEmpty)
                  FilledButton.icon(
                      key: const Key('askodoxSeatShowAdd'),
                      onPressed: _addShow,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(askodoxWords(te, 'కొత్త షో / ట్రిప్', 'New show / trip'))),
                if (_units.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                      key: const Key('askodoxSeatRepeat'),
                      onPressed: () async {
                        await context.push('/biz/${widget.businessId}/seats/repeat');
                        _load();
                      },
                      icon: const Icon(Icons.schedule_rounded),
                      label: Text(askodoxWords(te, 'రోజూ షోలు ఒకేసారి (వారం మొత్తం)', 'Daily shows in one go (a whole week)'))),
                ],
                const SizedBox(height: 18),
                Text(askodoxWords(te, 'గేట్ & రద్దు', 'Gate & cancelling'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 6),
                FilledButton.icon(
                    key: const Key('askodoxSeatGate'),
                    onPressed: () => context.push('/biz/${widget.businessId}/seats/gate'),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: Text(askodoxWords(te, 'గేట్ దగ్గర టికెట్ QR చెక్', 'Check ticket QR at the gate'))),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                    key: const Key('askodoxSeatCancelHours'),
                    onPressed: _cancelHours,
                    icon: const Icon(Icons.timer_outlined),
                    label: Text(te
                        ? 'కస్టమర్ రద్దు: షోకి ${askodoxHowMany(_cancelHoursValue, 'గంట ముందు', 'గంటల ముందు')} వరకు'
                        : askodoxFill('Customers can cancel up to {0} hour(s) before the show', [_cancelHoursValue]))),
              ]),
      ),
    );
  }
}

String time12(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// One show's seat map: the owner sells at the counter, a customer books ([customer] true).
class AskodoxSeatShowScreen extends ConsumerStatefulWidget {
  const AskodoxSeatShowScreen({super.key, required this.businessId, required this.showId, this.customer = false});
  final String businessId, showId;
  final bool customer;

  @override
  ConsumerState<AskodoxSeatShowScreen> createState() => _ShowState();
}

class _ShowState extends ConsumerState<AskodoxSeatShowScreen> {
  Map _show = const {};
  final _chosen = <String>{};
  final _name = TextEditingController(), _phone = TextEditingController();
  String _error = '', _done = '';
  bool _busy = false;
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final show = await _repo.seatShow(widget.businessId, widget.showId);
      if (mounted) setState(() => _show = show);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final seats = _chosen.toList()..sort();
      final ticket = widget.customer
          ? await _repo.bookSeats(widget.businessId, widget.showId, seats)
          : await _repo.sellSeats(widget.businessId, widget.showId, seats, name: _name.text.trim(), phone: _phone.text.trim());
      _chosen.clear();
      _done = '${(ticket['seats'] as List? ?? seats).join(', ')} · ${_rupees(ticket['amount_paise'])}';
      await _load();
    } on AskodoxPosException catch (e) {
      _error = e.message(_te);
      await _load();
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final map = _mapOf(_show);
    final total = _priceOf(_show, map, _chosen);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text('${_show['title'] ?? (askodoxWords(te, 'సీట్లు', 'Seats'))}')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          if (_show.isNotEmpty) Text('${_show['unit']} · ${_show['when']}', style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 12),
          if (map.isEmpty && _error.isEmpty) const AskodoxPageLoading(),
          if (map.isNotEmpty)
            AskodoxSeatMap(
                map: map,
                chosen: _chosen,
                onTap: (seat) => setState(() {
                      if (!_chosen.remove(seat) && _chosen.length < 10) _chosen.add(seat);
                    })),
          const SizedBox(height: 12),
          if (_error.isNotEmpty) Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_done.isNotEmpty)
            Text('${askodoxWords(te, 'టికెట్ రెడీ ✓', 'Ticket ready ✓')} $_done',
                key: const Key('askodoxSeatTicketDone'), style: const TextStyle(fontWeight: FontWeight.w800)),
          if (!widget.customer) ...[
            TextField(controller: _name, decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు (కావాలంటే)', 'Name (optional)'))),
            TextField(controller: _phone, keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ (కావాలంటే)', 'Phone (optional)'))),
          ],
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('askodoxSeatGo'),
            onPressed: _chosen.isEmpty || _busy ? null : _go,
            child: Text(_chosen.isEmpty
                ? (askodoxWords(te, 'సీట్లు ఎంచుకోండి', 'Pick seats'))
                : '${widget.customer ? (askodoxWords(te, 'బుక్ చేయి', 'Book')) : (askodoxWords(te, 'అమ్ము', 'Sell'))} ${_chosen.length} · ${_rupees(total)}'),
          ),
          if (widget.customer)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(askodoxWords(te, 'డబ్బు నేరుగా షాప్‌కే కడతారు; ASKODOX డబ్బు పట్టుకోదు.', 'You pay the business directly; ASKODOX never holds the money.'),
                  style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ),
        ]),
      ),
    );
  }
}

// --------------------------------------------------------------- customer --
class AskodoxPublicShowsScreen extends ConsumerWidget {
  const AskodoxPublicShowsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షోలు / ట్రిప్పులు', 'Shows / trips'))),
      body: FutureBuilder<List<AskodoxJson>>(
        future: ref.read(askodoxPosRepositoryProvider).publicShows(businessId),
        builder: (context, snap) {
          if (!snap.hasData) {
            return snap.hasError ? Center(child: Text(askodoxWords(te, 'ఇప్పుడు చూపలేకపోయాం.', 'Could not show this now.'))) : const AskodoxPageLoading();
          }
          final shows = snap.data!;
          if (shows.isEmpty) return Center(child: Text(askodoxWords(te, 'ఇప్పుడు షోలు లేవు.', 'No shows right now.')));
          return ListView(key: const Key('askodoxPublicShows'), padding: const EdgeInsets.all(16), children: [
            for (final s in shows)
              Card(
                child: ListTile(
                  title: Text('${s['title']}'),
                  subtitle: Text('${s['unit']} · ${s['when']} · ${s['free']} ${te ? 'ఖాళీ' : askodoxWordsFor('free')}'),
                  trailing: const Icon(Icons.event_seat_rounded),
                  onTap: () => context.push('/shops/$businessId/shows/${s['id']}'),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class AskodoxMyTicketsScreen extends ConsumerStatefulWidget {
  const AskodoxMyTicketsScreen({super.key});

  @override
  ConsumerState<AskodoxMyTicketsScreen> createState() => _MyTicketsState();
}

class _MyTicketsState extends ConsumerState<AskodoxMyTicketsScreen> {
  late Future<List<AskodoxJson>> _tickets = ref.read(askodoxPosRepositoryProvider).myTickets();

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా టికెట్లు', 'My tickets')), actions: [
        TextButton(
            key: const Key('askodoxMyTicketsNear'),
            onPressed: () => context.push('/shows/near'),
            child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .36),
                child: Text(askodoxWords(te, 'దగ్గర షోలు', 'Shows near me'), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis))),
      ]),
      body: FutureBuilder<List<AskodoxJson>>(
        future: _tickets,
        builder: (context, snap) {
          if (!snap.hasData) {
            return snap.hasError ? Center(child: Text(askodoxWords(te, 'ఇప్పుడు చూపలేకపోయాం.', 'Could not show this now.'))) : const AskodoxPageLoading();
          }
          final list = snap.data!;
          if (list.isEmpty) return Center(child: Text(askodoxWords(te, 'ఇంకా టికెట్లు లేవు.', 'No tickets yet.')));
          return ListView(key: const Key('askodoxMyTickets'), padding: const EdgeInsets.all(16), children: [
            for (final t in list)
              Card(
                child: ListTile(
                  title: Text('${t['title']} · ${(t['seats'] as List? ?? const []).join(', ')}'),
                  subtitle: Text('${t['when']} · ${_rupees(t['amount_paise'])} · ${t['status']}'),
                  leading: t['status'] == 'booked' && '${t['qr'] ?? ''}'.isNotEmpty
                      ? IconButton(
                          key: ValueKey('askodoxTicketQr-${t['id']}'),
                          tooltip: askodoxWords(te, 'గేట్ QR', 'Gate QR'),
                          icon: const Icon(Icons.qr_code_2_rounded),
                          onPressed: () => _showQr(context, t, te),
                        )
                      : null,
                  onTap: t['status'] == 'booked' && '${t['qr'] ?? ''}'.isNotEmpty ? () => _showQr(context, t, te) : null,
                  trailing: t['status'] == 'booked'
                      ? TextButton(
                          onPressed: () async {
                            try {
                              await ref.read(askodoxPosRepositoryProvider).cancelMyTicket('${t['id']}');
                            } on AskodoxPosException catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
                              }
                            }
                            setState(() => _tickets = ref.read(askodoxPosRepositoryProvider).myTickets());
                          },
                          child: Text(askodoxWords(te, 'రద్దు', 'Cancel')))
                      : null,
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Owner 2026-12-11: the buyer's e-ticket. The venue's gate scans this QR (`/biz/:id/seats/gate`); it lets in once.
void _showQr(BuildContext context, AskodoxJson t, bool te) {
  final code = '${t['qr']}';
  // Where to go (an older server says nothing). No map picture here: the gate needs the QR big and bright.
  final venue = '${t['venue'] ?? ''}'.trim(), address = '${t['address'] ?? ''}'.trim();
  final pin = askodoxPinOf(t['lat'], t['lng']);
  showDialog<void>(
    context: context,
    builder: (d) => AlertDialog(
      key: const Key('askodoxTicketQrDialog'),
      title: Text('${t['title']}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${t['when']} · ${(t['seats'] as List? ?? const []).join(', ')}',
              textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
          if (venue.isNotEmpty)
            Text([venue, if (address.isNotEmpty) address].join(' · '), key: const Key('askodoxTicketVenue'), textAlign: TextAlign.center),
          const SizedBox(height: 10),
          SizedBox(
            width: 220,
            height: 220,
            child: QrImageView(data: code, size: 220, backgroundColor: AskodoxLook.paperWhite, errorCorrectionLevel: QrErrorCorrectLevel.M),
          ),
          const SizedBox(height: 8),
          Text(askodoxWords(te, 'గేట్ దగ్గర ఈ QR చూపండి. ఒక్కసారే లోపలికి.', 'Show this QR at the gate. It lets you in once.'),
              textAlign: TextAlign.center),
          if (pin != null || address.isNotEmpty) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('askodoxTicketWay'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => unawaited(askodoxOpenWay(d, lat: pin?.latitude, lng: pin?.longitude, words: '$venue, $address')),
              icon: const Icon(Icons.directions_outlined),
              label: Text(askodoxWords(te, 'అక్కడికి దారి', 'Way there')),
            ),
          ],
          const SizedBox(height: 4),
          SelectableText(code, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'సరే', 'OK')))],
    ),
  );
}
