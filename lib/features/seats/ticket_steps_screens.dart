import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../location/application/location_controller.dart' show deviceLocationGatewayProvider;
import '../location/domain/geo_models.dart';
import '../pos/data/pos_hardware.dart' show AskodoxScanException;
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_collect_screens.dart' show askodoxQrReaderProvider;
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'domain/ticket_view.dart';
import '../../core/async/within.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-11 ("BookMyShow marichi poyam"): the no-partner ticket pieces on the seats engine.
/// `/biz/:id/seats/gate`   the venue's camera reads a ticket QR -> who / seats / when -> let in / read the QR again /
///                         do not let in.
/// `/biz/:id/seats/repeat` "11, 2, 6, 9 for 7 days" in one go.
/// `/shows/near`           open shows with free seats near the person, soonest first.

// ------------------------------------------------------------------------------------------- gate check --
class AskodoxGateCheckStepsScreen extends ConsumerStatefulWidget {
  const AskodoxGateCheckStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxGateCheckStepsScreen> createState() => _GateState();
}

class _GateState extends ConsumerState<AskodoxGateCheckStepsScreen> {
  final _typed = TextEditingController();
  String _code = '';
  AskodoxJson? _preview;
  AskodoxJson? _result;
  String _error = '';
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  String _refusal(AskodoxPosException e) {
    final te = e.extra['te'];
    return _te && te is String && te.isNotEmpty ? te : e.message(_te);
  }

  Future<void> _check(String code) async {
    final text = code.trim();
    if (!askodoxIsTicketQr(text)) {
      setState(() {
        _preview = null;
        _result = null;
        _error = askodoxWords(_te, 'ఇది ASKODOX టికెట్ QR కాదు. కస్టమర్ ఫోన్‌లోని టికెట్ QR చూపమనండి.', 'Not an ASKODOX ticket QR.');
      });
      return;
    }
    setState(() {
      _busy = true;
      _code = text;
      _error = '';
      _result = null;
    });
    try {
      final p = await _repo.gatePreview(widget.businessId, text);
      if (mounted) setState(() => _preview = p);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _preview = null;
          _error = _refusal(e);
        });
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _answer(String answer) async {
    setState(() => _busy = true);
    try {
      final r = await _repo.gateConfirm(widget.businessId, _code, answer);
      if (mounted) {
        setState(() {
          _result = r;
          _preview = null;
        });
      }
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _preview = null;
          _error = _refusal(e);
        });
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _scan(String source) async {
    final te = _te;
    try {
      final text = await ref.read(askodoxQrReaderProvider).read(source);
      if (text == null || !mounted) return;
      await _check(text);
    } on AskodoxScanException {
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'QR కనబడలేదు. దగ్గరగా, వెలుతురులో మళ్ళీ తీయండి.', 'No QR found. Try closer, in good light.'));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'ఫోటో తెరవలేకపోయాను.', 'Could not open the photo.'));
    }
  }

  Future<void> _typeCode() async {
    final te = _te;
    _typed.clear();
    final code = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'టికెట్ కోడ్', 'Ticket code')),
        content: TextField(
          key: const Key('askodoxGateCode'),
          controller: _typed,
          decoration: InputDecoration(border: const OutlineInputBorder(), helperText: 'ASKODOX-TICKET:…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxGateCodeGo'), onPressed: () => Navigator.pop(d, _typed.text.trim()),
              child: Text(askodoxWords(te, 'చూడు', 'Check'))),
        ],
      ),
    );
    if (code != null && code.isNotEmpty && mounted) await _check(code);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final p = _preview, r = _result;
    return AskodoxStepScaffold(
      key: const Key('askodoxGateCheck'),
      title: askodoxWords(te, 'గేట్ దగ్గర టికెట్ చెక్', 'Ticket check at the gate'),
      question: askodoxWords(te, 'టికెట్ QR ఫోటో తీయండి', 'Photograph the ticket QR'),
      hint: askodoxWords(te, 'కస్టమర్ ఫోన్‌లోని టికెట్ QR', 'The QR on the customer\'s phone'),
      more: [
        AskodoxStepMore('askodoxGateGallery', askodoxWords(te, 'గ్యాలరీ నుంచి QR', 'QR from the gallery'), Icons.photo_library_outlined,
            () => _scan('photos')),
        AskodoxStepMore('askodoxGateType', askodoxWords(te, 'కోడ్ టైప్ చేయి', 'Type the code'), Icons.keyboard_rounded, _typeCode),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        if (_error.isNotEmpty) ...[
          AskodoxStepPill(askodoxWords(te, 'లోపలికి పంపవద్దు', 'Do not let in'), kind: 'bad'),
          const SizedBox(height: 8),
          Text(_error, key: const Key('askodoxGateError'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ],
        if (p != null) ...[
          Text('${p['title']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text('${p['unit']} · ${p['when']}', style: TextStyle(fontSize: 16, color: askodoxStepMuted)),
          const SizedBox(height: 8),
          AskodoxStepBigNumber((p['seats'] as List? ?? const []).join(', '), label: askodoxWords(te, 'సీట్లు', 'Seats'), size: 34),
          if ('${p['warn'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 8),
            AskodoxStepPill('${p['warn']}', kind: 'warn'),
          ],
          const SizedBox(height: 12),
          Text(askodoxWords(te, 'లోపలికి పంపనా?', 'Let them in?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxGate',
            yesLabel: askodoxWords(te, 'పంపు', 'Let in'),
            editLabel: askodoxWords(te, 'QR మళ్ళీ తీయి', 'Scan again'),
            noLabel: askodoxWords(te, 'పంపవద్దు', 'Do not'),
            busy: _busy,
            onYes: () => _answer('yes'),
            // The wrong QR was read -> photograph it again (the ticket stays as it is).
            onEdit: () => _scan('camera'),
            onNo: () => _answer('no'),
          ),
        ],
        if (r != null) ...[
          if (r['let_in'] == true) const Center(child: AskodoxStepDoneMark(size: 96)),
          const SizedBox(height: 8),
          Text('${r['reply'] ?? ''}', key: const Key('askodoxGateResult'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ],
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxGateScan'),
        label: p == null ? (askodoxWords(te, 'QR ఫోటో తీయి', 'Photograph the QR')) : (askodoxWords(te, 'ఇంకో టికెట్', 'Next ticket')),
        icon: Icons.qr_code_scanner_rounded,
        busy: _busy && p == null,
        onPressed: _busy ? null : () => _scan('camera'),
      ),
    );
  }
}

// ----------------------------------------------------------------------------------------- repeat shows --
class AskodoxRepeatShowsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxRepeatShowsStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxRepeatShowsStepsScreen> createState() => _RepeatState();
}

class _RepeatState extends ConsumerState<AskodoxRepeatShowsStepsScreen> {
  final _title = TextEditingController();
  final _times = TextEditingController(text: '11, 2, 6, 9');
  final _price = TextEditingController();
  List<AskodoxJson> _units = const [];
  AskodoxJson? _unit;
  String _days = '7';
  String _start = 'today';
  int _step = 1;
  bool _busy = false;
  String _error = '';
  String _done = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _title.dispose();
    _times.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final units = await _repo.seatUnits(widget.businessId);
      if (mounted) setState(() => _units = units);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
  }

  List<String>? get _parsedTimes => askodoxParseShowTimes(_times.text);
  int get _rupees => int.tryParse(_price.text.trim()) ?? 0;

  String _date() {
    final d = DateTime.now().add(Duration(days: _start == 'tomorrow' ? 1 : 0));
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  void _toSummary() {
    final te = _te;
    if (_title.text.trim().isEmpty || _parsedTimes == null || _rupees <= 0) {
      setState(() => _error = askodoxWords(te, 'పేరు, సమయాలు (ఉదా: 11, 2, 6, 9), టికెట్ ధర ఇవ్వండి.', 'Give the name, the times (e.g. 11, 2, 6, 9) and the ticket price.'));
      return;
    }
    setState(() {
      _error = '';
      _step = 3;
    });
  }

  Future<void> _make() async {
    final unit = _unit;
    final times = _parsedTimes;
    if (unit == null || times == null) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.repeatShows(widget.businessId, {
        'unit_id': '${unit['id']}',
        'title': _title.text.trim(),
        'times': times,
        'start_date': _date(),
        'days': int.parse(_days),
        'prices': {'all': _rupees * 100},
      });
      if (mounted) setState(() => _done = '${out['reply'] ?? ''}');
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final back = _step > 1 && _done.isEmpty ? () => setState(() => _step -= 1) : null;
    Widget body;
    Widget? bottom;
    String question;
    if (_done.isNotEmpty) {
      question = askodoxWords(te, 'అయిపోయింది', 'Done');
      body = ListView(padding: const EdgeInsets.all(16), children: [
        const Center(child: AskodoxStepDoneMark(size: 96)),
        const SizedBox(height: 8),
        Text(_done, key: const Key('askodoxRepeatDone'), textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      ]);
      bottom = AskodoxStepBottom(
          buttonKey: const Key('askodoxRepeatBack'), label: askodoxWords(te, 'షోలు చూడు', 'See the shows'), onPressed: () => context.pop());
    } else if (_step == 1) {
      question = askodoxWords(te, 'ఏ స్క్రీన్ / బస్ / హాల్?', 'Which screen / bus / hall?');
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        if (_units.isEmpty) Text(askodoxWords(te, 'ముందు ఒక స్క్రీన్ / బస్ కలపండి.', 'Add a cinema screen / bus first.')),
        for (final u in _units)
          AskodoxStepChoice(
            key: ValueKey('askodoxRepeatUnit-${u['id']}'),
            icon: Icons.event_seat_rounded,
            color: askodoxStepGreen,
            title: '${u['name']}',
            sub: '${u['seats']} ${te ? 'సీట్లు' : askodoxWordsFor('seats')}',
            selected: _unit?['id'] == u['id'],
            onTap: () => setState(() {
              _unit = u;
              _step = 2;
            }),
          ),
      ]);
    } else if (_step == 2) {
      question = askodoxWords(te, 'ఏ షో, ఏ సమయాలు?', 'Which show, what times?');
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        TextField(key: const Key('askodoxRepeatTitle'), controller: _title,
            decoration: InputDecoration(labelText: askodoxWords(te, 'సినిమా / రూట్ / ఈవెంట్', 'Movie / route / event'))),
        TextField(key: const Key('askodoxRepeatTimes'), controller: _times, onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'రోజూ సమయాలు', 'Times each day'),
                helperText: (_parsedTimes ?? const <String>[]).join(', '))),
        TextField(key: const Key('askodoxRepeatPrice'), controller: _price, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: askodoxWords(te, 'టికెట్ ధర ₹', 'Ticket price ₹'))),
        const SizedBox(height: 12),
        Text(askodoxWords(te, 'ఎన్ని రోజులు?', 'How many days?'), style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        AskodoxStepToggle(
            options: const [('1', '1'), ('3', '3'), ('7', '7'), ('14', '14')],
            value: _days,
            onChanged: (v) => setState(() => _days = v)),
        const SizedBox(height: 12),
        AskodoxStepToggle(
            options: [('today', askodoxWords(te, 'ఈ రోజు నుంచి', 'From today')), ('tomorrow', askodoxWords(te, 'రేపటి నుంచి', 'From tomorrow'))],
            value: _start,
            onChanged: (v) => setState(() => _start = v)),
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error)),
      ]);
      bottom = AskodoxStepBottom(buttonKey: const Key('askodoxRepeatNext'), label: askodoxWords(te, 'తర్వాత', 'Next'), onPressed: _toSummary);
    } else {
      question = askodoxWords(te, 'పెట్టనా?', 'Make them?');
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        Text(
            askodoxRepeatSummary(
                title: _title.text.trim(), times: _parsedTimes ?? const [], days: int.parse(_days), rupees: _rupees, te: te),
            key: const Key('askodoxRepeatSummary'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxRepeat',
          busy: _busy,
          onYes: _make,
          // సరిచెయ్యి: back to the times / price / days to change them; కాదు: leave, nothing made.
          onEdit: () => setState(() => _step = 2),
          onNo: () => context.pop(),
        ),
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error)),
      ]);
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxRepeatShows'),
      title: askodoxWords(te, 'రోజూ షోలు ఒకేసారి', 'Daily shows in one go'),
      step: _done.isEmpty ? _step : 3,
      question: question,
      onBack: back,
      body: body,
      bottom: bottom,
    );
  }
}

// ---------------------------------------------------------------------------------------- shows near me --
class AskodoxShowsNearStepsScreen extends ConsumerStatefulWidget {
  const AskodoxShowsNearStepsScreen({super.key});

  @override
  ConsumerState<AskodoxShowsNearStepsScreen> createState() => _NearState();
}

class _NearState extends ConsumerState<AskodoxShowsNearStepsScreen> {
  final _q = TextEditingController();
  GeoPoint? _at;
  String _day = 'week';
  List<AskodoxJson> _shows = const [];
  String _note = '';
  bool _busy = true;
  Timer? _debounce;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_locate()));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    GeoPoint? at;
    try {
      final gate = ref.read(deviceLocationGatewayProvider);
      if (await gate.ensurePermission() == LocationPermissionStatus.granted) at = await gate.getCurrentPosition();
    } catch (_) {}
    if (!mounted) return;
    if (at == null) {
      setState(() {
        _busy = false;
        _note = askodoxWords(_te, 'లొకేషన్ దొరకలేదు — ఫోన్ లొకేషన్ ఆన్ చేసి మళ్ళీ తెరవండి.', 'No location — turn on the phone\'s location and open again.');
      });
      return;
    }
    _at = at;
    await _load();
  }

  String _date() {
    if (_day == 'week') return '';
    final d = DateTime.now().add(Duration(days: _day == 'tomorrow' ? 1 : 0));
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _load() async {
    final at = _at;
    if (at == null) return;
    final turn = _latest.next(); // another day tapped meanwhile: only the last question's answer is shown
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).showsNear(at.latitude, at.longitude, q: _q.text.trim(), date: _date());
      if (mounted && _latest.isNow(turn)) {
        setState(() {
          _shows = askodoxPosList(out['shows']);
          _note = '${out['reply'] ?? ''}';
        });
      }
    } on AskodoxPosException catch (e) {
      if (mounted && _latest.isNow(turn)) setState(() => _note = e.message(_te));
    }
    if (mounted && _latest.isNow(turn)) setState(() => _busy = false);
  }

  final _latest = AskodoxLatest();

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return AskodoxStepScaffold(
      key: const Key('askodoxShowsNear'),
      title: askodoxWords(te, 'దగ్గర షోలు', 'Shows near me'),
      question: askodoxWords(te, 'ఏ సినిమా / ఈవెంట్ / బస్?', 'Which movie / event / bus?'),
      hint: askodoxWords(te, 'ఖాళీ సీట్లు ఉన్నవి మాత్రమే, ముందు వచ్చేవి ముందు', 'Only ones with free seats, soonest first'),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        AskodoxStepSearch(
          fieldKey: const Key('askodoxShowsNearSearch'),
          controller: _q,
          hint: askodoxWords(te, 'పేరు (కావాలంటే)', 'Name (optional)'),
          onChanged: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 450), () => unawaited(_load()));
          },
        ),
        const SizedBox(height: 8),
        AskodoxStepToggle(
          options: [('today', askodoxWords(te, 'ఈ రోజు', 'Today')), ('tomorrow', askodoxWords(te, 'రేపు', 'Tomorrow')), ('week', askodoxWords(te, 'ఈ వారం', 'This week'))],
          value: _day,
          onChanged: (v) {
            setState(() => _day = v);
            unawaited(_load());
          },
        ),
        const SizedBox(height: 8),
        if (_busy) const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
        if (!_busy && _note.isNotEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(_note, key: const Key('askodoxShowsNearNote'))),
        for (final s in _shows)
          AskodoxStepPersonRow(
            key: ValueKey('askodoxShowsNear-${s['id']}'),
            name: '${s['partner'] == true ? 'TEST · ' : ''}${s['title']}',
            sub: askodoxNearShowLine(s, te),
            amount: '›',
            amountColor: s['partner'] == true ? askodoxStepMuted : askodoxStepGreen,
            onTap: () {
              if (s['partner'] == true || '${s['business_id'] ?? ''}'.isEmpty) {
                askodoxPosSnack(context, askodoxWords(te, 'ఇది టెస్ట్ పార్ట్‌నర్ షో; బుక్ చేయలేరు.', 'A TEST show from a partner; it cannot be booked.'));
                return;
              }
              context.push('/shops/${s['business_id']}/shows/${s['id']}');
            },
          ),
      ]),
    );
  }
}
