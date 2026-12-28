import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/delivery_jobs_screens.dart' show askodoxRupee;
import '../../pos/presentation/pos_common.dart';
import 'step_kit.dart';
import '../../guide/box_kinds.dart' show askodoxTimeChoices;
import '../../../shared/maps/place_row.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// How far, never exact: it is about where somebody lives.
String askodoxAboutKm(Object? km, bool te) {
  final n = num.tryParse('$km');
  if (n == null) return '';
  return n < 1 ? askodoxWords(te, '1 km లోపే', 'Within 1 km') : '${askodoxWords(te, 'సుమారు', 'About')} ${n.round()} km';
}

/// Owner 2026-11-25 (3-step design, batch 26): a customer hires a worker `/hire`.
/// Home = ONE list of my bookings + ONE big button "I need a worker". The job in 3 steps: 1 what work (tiles) ->
/// 2 where + when -> 3 through whom (a business or an independent worker; tap = book, asks once). A booking row opens
/// who is coming, their number / UPI once given, stars (done, once) and a complaint. The old page was removed 2026-12-11.
class AskodoxHireStepsScreen extends ConsumerStatefulWidget {
  const AskodoxHireStepsScreen({super.key});

  @override
  ConsumerState<AskodoxHireStepsScreen> createState() => _HireStepsState();
}

class _HireStepsState extends ConsumerState<AskodoxHireStepsScreen> {
  List<AskodoxJson> _types = const [];
  List<AskodoxJson> _orders = const [];
  List<AskodoxJson>? _options;
  bool _loaded = false;
  Object? _error;
  int _step = 0;
  String? _type;
  bool _booking = false;
  final _place = TextEditingController();
  final _drop = TextEditingController();
  final _when = TextEditingController();
  final _complaint = TextEditingController();

  /// The two places on the map; the worker who takes the work sees them, everybody else only the words.
  LatLng? _from, _to;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _place.dispose();
    _drop.dispose();
    _when.dispose();
    _complaint.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final types = askodoxPosList((await _repo.hireTypes())['work_types']);
      final orders = askodoxPosList((await _repo.hireOrders())['orders']);
      if (!mounted) return;
      setState(() {
        _types = types;
        _orders = orders;
        _loaded = true;
        _error = null;
        if (orders.isEmpty && _step == 0) _step = 1;
      });
    } catch (e) {
      if (mounted && !_loaded) setState(() => _error = e);
    }
  }

  Future<void> _do(Future<Object?> Function() call, {String? done}) async {
    try {
      await call();
      if (done != null && mounted) askodoxPosSnack(context, done);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  String _work(AskodoxJson t) => _te && '${t['te'] ?? ''}'.isNotEmpty ? '${t['te']}' : '${t['en'] ?? t['key'] ?? ''}';

  Future<void> _toWho() async {
    final type = _type;
    if (type == null) return;
    setState(() {
      _step = 3;
      _options = null;
    });
    try {
      final options = askodoxPosList((await _repo.hireOptions(type, lat: _from?.latitude, lng: _from?.longitude))['options']);
      if (mounted) setState(() => _options = options);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() => _options = const []);
      askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  String _optionId(AskodoxJson o) => '${o['business_id'] ?? o['worker'] ?? ''}';

  Future<void> _book(AskodoxJson o) async {
    final te = _te;
    if (_booking) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(te ? '${o['name']} ద్వారా బుక్ చేయాలా?' : askodoxFill('Book through {0}?', [o['name']])),
        content: Text([_placeText, _when.text.trim()].where((x) => x.isNotEmpty).join(' · ')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
          FilledButton(
              key: const Key('askodoxHireStepsBookYes'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(askodoxWords(te, 'బుక్', 'Book'))),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _booking = true);
    final from = _from, to = _moves ? _to : null;
    // The server takes 120 letters of an address and refuses a longer one.
    String words(TextEditingController c) => c.text.trim().length > 120 ? c.text.trim().substring(0, 120) : c.text.trim();
    try {
      await _repo.hirePlace({
        'work_type': _type,
        if (o['kind'] == 'independent') 'worker': o['worker'] else 'business_id': o['business_id'],
        'place': words(_place),
        if (_moves) 'drop': words(_drop),
        if (from != null) ...{'lat': from.latitude, 'lng': from.longitude},
        if (to != null) ...{'drop_lat': to.latitude, 'drop_lng': to.longitude},
        'at': _when.text.trim(),
      });
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, '✓ బుక్ అయింది – పేరు, నంబర్ వస్తాయి', '✓ Booked – name and number will come'));
      setState(() {
        _step = 0;
        _type = null;
        _options = null;
        _from = _to = null;
      });
      _place.clear();
      _drop.clear();
      _when.clear();
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    } finally {
      if (mounted) setState(() => _booking = false);
    }
  }

  String _status(String s, bool te) => switch (s) {
        'open' => askodoxWords(te, 'ఇంకా ఎవరూ ఒప్పుకోలేదు', 'Nobody has said yes yet'),
        'taken' || 'assigned' => askodoxWords(te, 'వస్తున్నారు', 'Coming'),
        'done' => askodoxWords(te, 'అయింది', 'Done'),
        'cancelled' => askodoxWords(te, 'రద్దు అయింది', 'Cancelled'),
        _ => s,
      };

  Future<void> _order(AskodoxJson o) async {
    final te = _te;
    final id = '${o['id']}';
    final canRate = '${o['status']}' == 'done' && o['rated'] != true;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${o['label'] ?? ''} ${te ? o['work_te'] ?? '' : o['work_en'] ?? ''}'.trim(),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text('${o['authority'] ?? ''} · ${_status('${o['status'] ?? ''}', te)}', style: TextStyle(color: askodoxStepMuted)),
            if ('${o['worker_name'] ?? ''}'.isNotEmpty)
              Text('${askodoxWords(te, 'వచ్చేది', 'Coming')}: ${o['worker_name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            if ('${o['worker_phone'] ?? ''}'.isNotEmpty) SelectableText('${o['worker_phone']}', style: const TextStyle(fontSize: 17)),
            if ('${o['pay_upi'] ?? ''}'.isNotEmpty) SelectableText('UPI ${o['pay_upi']}'),
            if (canRate) ...[
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'ఎలా చేశారు?', 'How was the work?'), style: const TextStyle(fontWeight: FontWeight.w800)),
              Wrap(spacing: 4, children: [
                for (var s = 1; s <= 5; s++)
                  IconButton(tooltip: askodoxIconTip(Icons.star_rounded), 
                    key: ValueKey('askodoxHireStepsRate-$id-$s'),
                    iconSize: 36,
                    onPressed: () => Navigator.pop(ctx, 'rate$s'),
                    icon: Icon(Icons.star_rounded, color: AskodoxLook.adapt(const Color(0xFF9C6811))),
                  ),
              ]),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              key: ValueKey('askodoxHireStepsComplain-$id'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: () => Navigator.pop(ctx, 'complain'),
              child: Text(askodoxWords(te, 'ఫిర్యాదు', 'Complaint')),
            ),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    if (v.startsWith('rate')) {
      await _do(() => _repo.hireRate(id, int.parse(v.substring(4))), done: askodoxWords(te, 'ధన్యవాదాలు ✓', 'Thank you ✓'));
      return;
    }
    _complaint.clear();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'ఏం జరిగింది?', 'What went wrong?')),
        content: TextField(key: const Key('askodoxHireStepsComplaintText'), controller: _complaint, maxLines: 3),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxHireStepsComplaintSend'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(askodoxWords(te, 'పంపు', 'Send'))),
        ],
      ),
    );
    final text = _complaint.text.trim();
    if (ok == true && text.isNotEmpty && mounted) {
      await _do(() => _repo.hireComplain(id, text), done: askodoxWords(te, 'ఫిర్యాదు పంపాం ✓', 'Complaint sent ✓'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'పని వాళ్ళు కావాలి', 'Hire a worker');
    const more = <AskodoxStepMore>[];
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    if (!_loaded) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    return switch (_step) {
      1 => _whatWork(title, more),
      2 => _whereWhen(title, more),
      3 => _whoBy(title, more),
      _ => _home(title, more),
    };
  }

  Widget _home(String title, List<AskodoxStepMore> more) {
    final te = _te;
    final open = [for (final o in _orders) if (!const {'done', 'cancelled'}.contains('${o['status']}')) o];
    return AskodoxStepScaffold(
      key: const Key('askodoxHireSteps'),
      title: title,
      more: more,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepBigNumber('${open.length}', label: askodoxWords(te, 'నడుస్తున్న బుకింగ్స్', 'Bookings running'), color: askodoxStepGreen),
          const SizedBox(height: 8),
          for (final o in _orders)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxHireStepsOrder-${o['id']}'),
              name: '${o['label'] ?? ''} ${te ? o['work_te'] ?? '' : o['work_en'] ?? ''}'.trim(),
              sub: ['${o['authority'] ?? ''}', '${o['worker_name'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
              amount: '${o['status']}' == 'done' ? (o['rated'] == true ? '✓' : '⭐') : ('${o['status']}' == 'cancelled' ? '✗' : '…'),
              amountColor: '${o['status']}' == 'done' ? askodoxStepDone : askodoxStepWarn,
              onTap: () => _order(o),
            ),
        ]),
      ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxHireStepsNew'),
        label: askodoxWords(te, 'పని వాళ్ళు కావాలి', 'I need a worker'),
        icon: Icons.person_search_rounded,
        onPressed: () => setState(() => _step = 1),
      ),
    );
  }

  Widget _whatWork(String title, List<AskodoxStepMore> more) {
    final te = _te;
    return AskodoxStepScaffold(
      key: const Key('askodoxHireSteps'),
      title: title,
      step: 1,
      question: askodoxWords(te, 'ఏ పని కావాలి?', 'What work do you need?'),
      onBack: _orders.isEmpty ? null : () => setState(() => _step = 0),
      more: more,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        if (_types.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(askodoxWords(te, 'ఇంకా ఏ పనులూ లేవు', 'No work types yet'))),
        for (final t in _types)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AskodoxStepChoice(
              key: ValueKey('askodoxHireStepsType-${t['key']}'),
              icon: Icons.work_outline_rounded,
              color: askodoxStepGreen,
              title: _work(t),
              sub: '',
              selected: _type == '${t['key']}',
              onTap: () => setState(() {
                _type = '${t['key']}';
                _step = 2;
              }),
            ),
          ),
      ]),
    );
  }

  /// Moving work (delivery, parcel, drivers) goes from one place to another: it asks pickup + drop.
  bool get _moves {
    for (final t in _types) {
      if ('${t['key']}' == _type) return t['moves'] == true;
    }
    return false;
  }

  String get _placeText {
    final from = _place.text.trim();
    final to = _drop.text.trim();
    return _moves && to.isNotEmpty ? '$from → $to' : from;
  }

  /// Owner phone 2026-12-09 / 12-10 ("pin ఏది, drop ఏది, destination ఏది"): a place is shown on the map (search and
  /// "where I am now" are on it), never only typed.
  Widget _placeBox(TextEditingController c, String keyName, String label, String example, LatLng? point, ValueChanged<LatLng?> onPoint, {LatLng? centre, bool own = true}) =>
      AskodoxPlaceRow(
        controller: c,
        boxKey: Key('askodoxHireSteps$keyName'),
        mapKey: Key('askodoxHireSteps${keyName}Map'),
        label: label,
        hint: example,
        point: point,
        onPoint: (p) => setState(() => onPoint(p)),
        onWords: (_) => setState(() {}),
        centre: centre,
        own: own,
        showMap: !_moves, // two places share ONE map, under the boxes
        te: _te,
      );

  Widget _whereWhen(String title, List<AskodoxStepMore> more) {
    final te = _te;
    final moves = _moves;
    final whenChoices = askodoxTimeChoices(DateTime.now(), te);
    final ready = _place.text.trim().isNotEmpty && (!moves || _drop.text.trim().isNotEmpty);
    return AskodoxStepScaffold(
      key: const Key('askodoxHireSteps'),
      title: title,
      step: 2,
      question: moves
          ? (askodoxWords(te, 'ఎక్కడ నుంచి, ఎక్కడికి, ఎప్పుడు?', 'From where, to where, when?'))
          : (askodoxWords(te, 'ఎక్కడ, ఎప్పుడు?', 'Where and when?')),
      hint: askodoxWords(te, 'మ్యాప్‌లో చూపిస్తే పని వాళ్ళు సరిగ్గా అక్కడికే వస్తారు', 'Show it on the map, so the worker comes to the right door'),
      onBack: () => setState(() => _step = 1),
      more: more,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        if (moves) ...[
          _placeBox(_place, 'Place', askodoxWords(te, 'ఎక్కడ నుంచి (pickup)', 'From (pickup)'),
              askodoxWords(te, 'ఉదా: 4-12, గుడి వీధి, బస్ స్టాండ్ దగ్గర', 'e.g. 4-12, Temple Street, near the bus stand'), _from, (p) => _from = p),
          const SizedBox(height: 12),
          _placeBox(_drop, 'Drop', askodoxWords(te, 'ఎక్కడికి (drop)', 'To (drop)'),
              askodoxWords(te, 'ఉదా: మెయిన్ రోడ్, మార్కెట్ ఎదురుగా', 'e.g. Main Road, opposite the market'), _to, (p) => _to = p,
              centre: _from, own: false),
          if (_from != null || _to != null) ...[
            const SizedBox(height: 8),
            AskodoxStillMap(
                key: const Key('askodoxHireStepsMap'),
                at: _to ?? _from,
                other: _to == null ? null : _from,
                semantics: askodoxWords(te, 'మ్యాప్‌లో రెండు చోట్లు', 'Both places on the map')),
          ],
        ] else
          _placeBox(_place, 'Place', askodoxWords(te, 'పని ఎక్కడ', 'Where is the work?'),
              askodoxWords(te, 'ఉదా: 4-12, గుడి వీధి, బస్ స్టాండ్ దగ్గర', 'e.g. 4-12, Temple Street, near the bus stand'), _from, (p) => _from = p),
        const SizedBox(height: 12),
        Text(askodoxWords(te, 'ఎప్పుడు', 'When'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < whenChoices.length; i++)
            ChoiceChip(
              key: ValueKey('askodoxHireStepsWhen-$i'),
              label: Text(whenChoices[i]),
              selected: _when.text == whenChoices[i],
              onSelected: (_) => setState(() => _when.text = whenChoices[i]),
            ),
        ]),
        const SizedBox(height: 10),
        TextField(
            key: const Key('askodoxHireStepsWhen'),
            controller: _when,
            style: const TextStyle(fontSize: 20),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'వేరే సమయం', 'Another time'),
                hintText: askodoxWords(te, 'ఉదా: ఆదివారం ఉదయం 10', 'e.g. Sunday 10 am'),
                border: const OutlineInputBorder())),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxHireStepsNext'),
        label: askodoxWords(te, 'ఎవరి ద్వారా? చూపించు', 'Show who can come'),
        icon: Icons.arrow_forward_rounded,
        onPressed: ready ? _toWho : null,
      ),
    );
  }

  Widget _whoBy(String title, List<AskodoxStepMore> more) {
    final te = _te;
    final options = _options;
    return AskodoxStepScaffold(
      key: const Key('askodoxHireSteps'),
      title: title,
      step: 3,
      question: askodoxWords(te, 'ఎవరి ద్వారా?', 'Through whom?'),
      hint: askodoxWords(te, 'నొక్కితే బుక్ అవుతుంది', 'Tap to book'),
      onBack: () => setState(() => _step = 2),
      more: more,
      body: options == null || _booking
          ? const AskodoxPageLoading()
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
              if (options.isEmpty)
                Padding(padding: const EdgeInsets.all(24), child: Text(askodoxWords(te, 'మీ దగ్గర ఇంకా ఎవరూ లేరు', 'No one near you yet'))),
              for (final o in options)
                AskodoxStepPersonRow(
                  key: ValueKey('askodoxHireStepsOption-${_optionId(o)}'),
                  name: '${o['name'] ?? ''}',
                  sub: [
                    if (o['kind'] == 'independent') '${o['label'] ?? ''}' else '${o['address'] ?? ''}',
                    if (o['kind'] != 'independent' && o['team'] != null) '${o['team']} ${te ? 'మంది' : askodoxWordsFor('people')}',
                    if (o['km_away'] != null) askodoxAboutKm(o['km_away'], te),
                  ].where((x) => x.isNotEmpty).join(' · '),
                  amount: o['price_paise'] != null ? askodoxRupee(o['price_paise']) : (askodoxWords(te, 'బుక్', 'Book')),
                  amountColor: askodoxStepGreen,
                  onTap: () => _book(o),
                ),
            ]),
    );
  }
}
