import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../steps/presentation/step_kit.dart';
import '../data/pos_repository.dart';
import 'pos_common.dart';
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import '../../../shared/widgets/guess_chips.dart';

/// Delivery jobs for the shop's own people (owner plan 2026-11-24, design 5wns7Bm9FEEnr4ug3E9PQv, step 1).
/// Owner: ONE line -> job card -> who goes (free first) -> answers -> give. Person: colour, offers, the job, money.
/// Calls = the phone's own dialer; directions = the phone's Google Maps; online money = the OWNER's own UPI QR.

String askodoxRupee(Object? paise) {
  final p = paise is num ? paise.toInt() : int.tryParse('$paise') ?? 0;
  return p % 100 == 0 ? '₹${p ~/ 100}' : '₹${(p / 100).toStringAsFixed(2)}';
}

const askodoxWorkColours = <String, (Color, String, String)>{
  'free': (Color(0xFF2B823E), 'Free', 'ఖాళీ'),
  'busy': (Color(0xFFCA4816), 'On a job', 'పనిలో'),
  'off': (Color(0xFFCF2A17), 'Busy / off', 'బిజీ / ఆఫ్'),
  'unknown': (Color(0xFFFBEAD2), 'Not set', 'తెలియదు'),
};

Future<void> _dial(String phone) async {
  if (phone.isEmpty) return;
  try {
    await launchUrl(Uri(scheme: 'tel', path: phone), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

String _answerWords(String a, bool te) => switch (a) {
      'now' => askodoxWords(te, 'వెంటనే', 'Now'),
      'no' => askodoxWords(te, 'కుదరదు', "Can't"),
      'waiting' => askodoxWords(te, 'జవాబు రాలేదు', 'No answer yet'),
      _ => te ? '$a ని.' : askodoxFill('{0} min', [a]),
    };

/// Owner / cashier: "Send delivery" in 3 steps.
class AskodoxDeliveryJobsScreen extends ConsumerStatefulWidget {
  const AskodoxDeliveryJobsScreen({super.key, required this.businessId});

  final String businessId;

  @override
  ConsumerState<AskodoxDeliveryJobsScreen> createState() => _DeliveryJobsState();
}

class _DeliveryJobsState extends ConsumerState<AskodoxDeliveryJobsScreen> {
  final _line = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _item = TextEditingController();
  final _fee = TextEditingController();
  final _collect = TextEditingController();
  int _step = 1;
  bool _busy = false;
  bool _autoFirst = false;
  bool _byHand = false;
  bool get _allEmpty => [_from, _to, _item, _fee, _collect].every((c) => c.text.trim().isEmpty);
  double? _km;
  int? _minutes;
  List<AskodoxJson> _people = const [];
  final Set<String> _chosen = {};
  AskodoxJson? _job;
  List<AskodoxJson> _today = const [];
  AskodoxWhileInFront? _poll;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_loadToday());
  }

  @override
  void dispose() {
    _poll?.stop();
    for (final c in [_line, _from, _to, _item, _fee, _collect]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadToday() async {
    try {
      final jobs = await _repo.deliveryJobs(widget.businessId);
      if (mounted) setState(() => _today = jobs);
    } catch (_) {}
  }

  /// The last three different places this shop sent things to.
  List<String> get _lastPlaces =>
      {for (final j in _today) '${j['to'] ?? ''}'.trim()}.where((t) => t.isNotEmpty && t.length < 30).take(3).toList();

  int _paise(TextEditingController c) => ((double.tryParse(c.text.trim()) ?? 0) * 100).round();

  Future<void> _read(String text) async {
    if (text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final d = await _repo.deliveryDraft(widget.businessId, text.trim());
      _from.text = '${d['from'] ?? ''}';
      _to.text = '${d['to'] ?? ''}';
      _item.text = '${d['item'] ?? ''}';
      final fee = (d['fee_paise'] as num?)?.toInt() ?? 0;
      final collect = (d['collect_paise'] as num?)?.toInt() ?? 0;
      _fee.text = fee == 0 ? '' : '${fee / 100}'.replaceAll(RegExp(r'\.0$'), '');
      _collect.text = collect == 0 ? '' : '${collect / 100}'.replaceAll(RegExp(r'\.0$'), '');
      _km = (d['km'] as num?)?.toDouble();
      _minutes = (d['minutes'] as num?)?.toInt();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toPeople() async {
    // New look: a typed line that was not read yet is read first, so "Next" never asks for what was already said.
    if (AskodoxLook.fresh && _to.text.trim().isEmpty && _line.text.trim().isNotEmpty) await _read(_line.text);
    if (!mounted) return;
    if (_to.text.trim().isEmpty) {
      askodoxPosSnack(context, askodoxPosT(context, 'Say where it should go', 'ఎక్కడికి వెళ్ళాలో చెప్పండి'));
      return;
    }
    setState(() => _busy = true);
    try {
      final people = await _repo.deliveryPeople(widget.businessId);
      if (!mounted) return;
      setState(() {
        _people = people.where((p) => p['role'] != 'owner').toList();
        _chosen
          ..clear()
          ..addAll(_people.where((p) => p['colour'] == 'free').map((p) => '${p['id']}'));
        _step = 2;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_chosen.isEmpty) {
      askodoxPosSnack(context, askodoxPosT(context, 'Choose who to ask', 'ఎవరిని అడగాలో ఎంచుకోండి'));
      return;
    }
    setState(() => _busy = true);
    try {
      final job = await _repo.deliveryCreate(widget.businessId, {
        'from': _from.text.trim(),
        'to': _to.text.trim(),
        'item': _item.text.trim(),
        'fee_paise': _paise(_fee),
        'collect_paise': _paise(_collect),
        if (_km != null) 'km': _km,
        if (_minutes != null) 'minutes': _minutes,
        // Owner 2026-12-01: everyone free chosen (the default) = the AI dispatcher asks them ONE at a time (20 s each,
        // then three at once); a hand-picked list is asked together as before.
        'ask': _chosen.length == _people.where((p) => p['colour'] == 'free').length &&
                _chosen.containsAll(_people.where((p) => p['colour'] == 'free').map((p) => '${p['id']}'))
            ? 'auto'
            : _chosen.toList(),
        'auto_first': _autoFirst,
      });
      if (!mounted) return;
      setState(() {
        _job = job;
        _step = 3;
      });
      _poll?.stop();
      _poll = AskodoxWhileInFront(const Duration(seconds: 5), _refreshJob, page: this)..start();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshJob() async {
    final id = _job?['id'];
    if (id == null) return;
    try {
      final jobs = await _repo.deliveryJobs(widget.businessId, only: '$id');
      final job = jobs.where((j) => j['id'] == id).firstOrNull;
      if (!mounted) return;
      final here = {for (final j in jobs) j['id']: j};
      setState(() {
        // Today's list below keeps its other rows: only the one that came is a newer one.
        _today = [
          for (final j in jobs) if (!_today.any((t) => t['id'] == j['id'])) j,
          for (final t in _today) here[t['id']] ?? t,
        ];
        if (job != null) _job = job;
      });
      if (job != null && job['status'] != 'asking') _poll?.stop();
    } catch (_) {}
  }

  Future<void> _give(String person) async {
    final id = '${_job?['id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      final job = await _repo.deliveryGive(widget.businessId, id, person);
      if (mounted) setState(() => _job = job);
      _poll?.stop();
      unawaited(_loadToday());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  void _restart() {
    _poll?.stop();
    for (final c in [_line, _from, _to, _item, _fee, _collect]) {
      c.clear();
    }
    setState(() {
      _step = 1;
      _job = null;
      _km = null;
      _minutes = null;
    });
    unawaited(_loadToday());
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return AskodoxStepScaffold(
      key: const Key('askodoxDeliveryJobs'),
      title: askodoxWords(te, 'డెలివరీ పంపు', 'Send delivery'),
      step: _step,
      question: switch (_step) {
        1 => askodoxWords(te, 'ఏం, ఎక్కడికి పంపాలి?', 'What goes where?'),
        2 => askodoxWords(te, 'ఎవరికి పంపాలి?', 'Who should go?'),
        _ => askodoxWords(te, 'ఎవరు వస్తారు?', 'Who is coming?'),
      },
      hint: _step == 1 ? (askodoxWords(te, 'ఉదా: ఉయ్యూరు నుంచి పారంకి కేక్ డెలివరీ, 250 రూపాయలు', 'e.g. Uyyuru to Param, one cake, collect 250')) : null,
      onBack: _step == 1 ? null : () => setState(() => _step = _step == 3 ? 1 : _step - 1),
      body: switch (_step) {
        1 => _card(te),
        2 => _who(te),
        _ => _answers(te),
      },
      bottom: switch (_step) {
        1 => AskodoxStepBottom(
            buttonKey: const Key('askodoxDeliveryNext'),
            label: askodoxWords(te, 'ఎవరికి పంపాలి', 'Who goes'),
            icon: Icons.arrow_forward_rounded,
            busy: _busy,
            onPressed: _toPeople,
            onSpoken: (said) {
              _line.text = said;
              unawaited(_read(said));
            },
          ),
        2 => AskodoxStepBottom(
            buttonKey: const Key('askodoxDeliverySend'),
            label: te ? 'అడుగు (${_chosen.length})' : askodoxFill('Ask ({0})', [_chosen.length]),
            icon: Icons.send_rounded,
            busy: _busy,
            onPressed: _send,
          ),
        _ => AskodoxStepBottom(
            buttonKey: const Key('askodoxDeliveryNew'),
            label: askodoxWords(te, 'ఇంకో డెలివరీ', 'Another delivery'),
            icon: Icons.add_rounded,
            outline: true,
            onPressed: _restart,
          ),
      },
    );
  }

  Widget _card(bool te) {
    // Canvas "Jobs" (owner 2026-11-29): the new job is ONE white card -- each filled box gets a teal ✓.
    Widget box(TextEditingController c, String label, Key key, {bool money = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: c,
            builder: (context, v, _) => TextField(
              key: key,
              controller: c,
              keyboardType: money ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
              decoration: InputDecoration(
                labelText: label,
                prefixText: money ? '₹ ' : null,
                suffixIcon: v.text.trim().isEmpty
                    ? null
                    : Icon(Icons.check_rounded, color: AskodoxLook.accentText, size: 20),
              ),
            ),
          ),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      TextField(
        key: const Key('askodoxDeliveryLine'),
        controller: _line,
        minLines: 1,
        maxLines: 3,
        textInputAction: TextInputAction.done,
        onSubmitted: _read,
        decoration: InputDecoration(
          hintText: askodoxWords(te, 'ఒక్క లైన్‌లో చెప్పండి / టైప్ చేయండి', 'Say or type it in one line'),
          suffixIcon: IconButton(tooltip: askodoxIconTip(Icons.auto_fix_high_rounded), 
              key: const Key('askodoxDeliveryRead'),
              icon: const Icon(Icons.auto_fix_high_rounded),
              onPressed: () => _read(_line.text)),
        ),
      ),
      // New look: the shop's last places, one tap each (the line is read like a spoken one).
      AskodoxGuessChips(box: _line, te: te, onPick: _read, guesses: [
        for (final to in _lastPlaces) ('షాప్ నుంచి $to కి డెలివరీ', 'Delivery from the shop to $to'),
      ]),
      const SizedBox(height: 12),
      // New look: the six boxes wait until the line is read (or the person wants to fill them by hand).
      if (AskodoxLook.fresh && !_byHand && _allEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('askodoxDeliveryByHand'),
            onPressed: () => setState(() => _byHand = true),
            icon: const Icon(Icons.edit_outlined),
            label: Text(askodoxWords(te, 'చేతితో నింపుతాను', 'I will fill it by hand')),
          ),
        )
      else
      Container(
        key: const Key('askodoxDeliveryJobCard'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'కొత్త పని', 'New job'),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AskodoxLook.accentText)),
          const SizedBox(height: 10),
          box(_item, askodoxWords(te, 'పని / ఏమిటి', 'Work / what'), const Key('askodoxDeliveryItem')),
          Row(children: [
            Expanded(child: box(_from, askodoxWords(te, 'ఎక్కడి నుంచి (ఖాళీ = షాప్)', 'From (empty = shop)'), const Key('askodoxDeliveryFrom'))),
            const SizedBox(width: 8),
            Expanded(child: box(_to, askodoxWords(te, 'ఎక్కడికి', 'To'), const Key('askodoxDeliveryTo'))),
          ]),
          Row(children: [
            Expanded(child: box(_fee, askodoxWords(te, 'వెళ్ళేవాళ్ళకి', 'Fee for the rider'), const Key('askodoxDeliveryFee'), money: true)),
            const SizedBox(width: 8),
            Expanded(child: box(_collect, askodoxWords(te, 'కస్టమర్ కట్టాల్సింది', 'Collect'), const Key('askodoxDeliveryCollect'), money: true)),
          ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(
            askodoxWords(te, 'కస్టమర్ డబ్బు UPI తో నేరుగా మీ ఖాతాకే వస్తుంది. ASKODOX డబ్బు పట్టుకోదు.', 'The customer\'s money comes by UPI straight to your account. ASKODOX never holds it.'),
            key: const Key('askodoxDeliveryMoneyNote'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      ),
      if (_km != null)
        Container(
          key: const Key('askodoxDeliveryRoute'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(Icons.route_rounded, color: AskodoxLook.accentText),
            const SizedBox(width: 8),
            Flexible(
              child: Text('≈ ${_km!.toStringAsFixed(1)} km${_minutes == null ? '' : ' · $_minutes ${te ? 'ని.' : askodoxWordsFor('min')}'}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
          ]),
        ),
      if (_today.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text(askodoxWords(te, 'ఈ రోజు', 'Today'), style: const TextStyle(fontWeight: FontWeight.w800)),
        for (final j in _today.take(8))
          ListTile(
            key: ValueKey('askodoxDeliveryToday-${j['id']}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Text('${j['label']}', style: const TextStyle(fontWeight: FontWeight.w900)),
            title: Text('${j['from']} → ${j['to']}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text([
              '${j['assignee_label'] ?? ''}',
              _statusWords('${j['status']}', te),
              if (j['money_mode'] == 'cash') '${askodoxRupee(j['collect_paise'])} ${te ? 'క్యాష్' : askodoxWordsFor('cash')}',
            ].where((x) => x.isNotEmpty).join(' · ')),
          ),
      ],
    ]);
  }

  Widget _who(bool te) {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      Row(children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxDeliveryAskFree'),
            onPressed: () => setState(() {
              _chosen
                ..clear()
                ..addAll(_people.where((p) => p['colour'] == 'free').map((p) => '${p['id']}'));
            }),
            child: Text(askodoxWords(te, 'ఖాళీగా ఉన్న అందరూ', 'Everyone free')),
          ),
        ),
      ]),
      SwitchListTile(
        key: const Key('askodoxDeliveryAutoFirst'),
        contentPadding: EdgeInsets.zero,
        value: _autoFirst,
        onChanged: (v) => setState(() => _autoFirst = v),
        title: Text(askodoxWords(te, '"వెంటనే వస్తా" అన్న మొదటివాళ్ళకి దానంతట అదే ఇవ్వు', "Give it by itself to the first person who says 'now'")),
      ),
      if (_people.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(askodoxWords(te, 'ఇంకా సిబ్బంది లేరు. స్టాఫ్ పేజీలో డెలివరీ వాళ్ళను చేర్చండి.', 'No staff yet. Add delivery people on the Staff page.')),
        ),
      for (final p in _people)
        Card(
          child: CheckboxListTile(
            key: ValueKey('askodoxDeliveryPerson-${p['id']}'),
            value: _chosen.contains('${p['id']}'),
            onChanged: (v) => setState(() => v == true ? _chosen.add('${p['id']}') : _chosen.remove('${p['id']}')),
            secondary: CircleAvatar(backgroundColor: (askodoxWorkColours['${p['colour']}'] ?? askodoxWorkColours['unknown']!).$1, radius: 10),
            title: Text('${p['label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(te
                ? (askodoxWorkColours['${p['colour']}'] ?? askodoxWorkColours['unknown']!).$3
                : (askodoxWorkColours['${p['colour']}'] ?? askodoxWorkColours['unknown']!).$2),
          ),
        ),
    ]);
  }

  /// Customer tracking link + 4-digit drop code (owner list 2026-11-30): once sent, the person can finish the job only
  /// with the code the customer tells at the door (or a reason, which the owner sees).
  Future<void> _shareTrack(AskodoxJson job) async {
    await ref.read(askodoxShareTextProvider)('${job['share_text']}', subject: 'ASKODOX ${job['label'] ?? ''}');
    try {
      final updated = await _repo.deliveryShared(widget.businessId, '${job['id']}');
      if (mounted) setState(() => _job = updated);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  Widget _answers(bool te) {
    final job = _job ?? const <String, Object?>{};
    final asks = askodoxPosList(job['asks']);
    final given = job['status'] != 'asking';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: askodoxStepGreenSoft, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${job['label'] ?? ''}  ${job['from'] ?? ''} → ${job['to'] ?? ''}',
              key: const Key('askodoxDeliveryCard'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          if ('${job['item'] ?? ''}'.isNotEmpty) Text('${job['item']}'),
          Text([
            if (((job['collect_paise'] as num?) ?? 0) > 0) '${askodoxWords(te, 'కట్టించుకోవాలి', 'Collect')} ${askodoxRupee(job['collect_paise'])}',
            if (((job['fee_paise'] as num?) ?? 0) > 0) '${askodoxWords(te, 'వెళ్ళేవాళ్ళకి', 'Rider')} ${askodoxRupee(job['fee_paise'])}',
          ].join(' · ')),
          if (given)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('✓ ${job['assignee_label']} ${askodoxWords(te, 'కి ఇచ్చారు', 'is going')}',
                  key: const Key('askodoxDeliveryGiven'), style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepDone)),
            ),
          if ('${job['share_text'] ?? ''}'.isNotEmpty && job['status'] != 'done' && job['status'] != 'cancelled') ...[
            const SizedBox(height: 10),
            Text('${askodoxWords(te, 'డెలివరీ కోడ్', 'Delivery code')}: ${job['drop_code']}',
                key: const Key('askodoxDeliveryDropCode'), style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const Key('askodoxDeliveryShareTrack'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.share_rounded),
              label: Text(job['code_needed'] == true
                  ? (askodoxWords(te, 'మళ్ళీ కస్టమర్‌కు పంపు', 'Send to the customer again'))
                  : (askodoxWords(te, 'కస్టమర్‌కు ట్రాకింగ్ లింక్ + కోడ్ పంపు', 'Send tracking link + code to the customer'))),
              onPressed: () => _shareTrack(job),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      for (final a in asks)
        Card(
          child: ListTile(
            key: ValueKey('askodoxDeliveryAnswer-${a['user']}'),
            title: Text('${a['label']} – ${_answerWords('${a['answer']}', te)}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            leading: '${a['phone'] ?? ''}'.isEmpty
                ? null
                : IconButton(
                    tooltip: askodoxWords(te, 'కాల్', 'Call'),
                    icon: const Icon(Icons.call_rounded),
                    onPressed: () => _dial('${a['phone']}')),
            trailing: !given && a['answer'] != 'no'
                ? FilledButton(
                    key: ValueKey('askodoxDeliveryGive-${a['user']}'),
                    onPressed: () => _give('${a['user']}'),
                    child: Text(askodoxWords(te, 'ఇవ్వు', 'Give')),
                  )
                : null,
          ),
        ),
    ]);
  }
}

String _statusWords(String status, bool te) => switch (status) {
      'asking' => te ? 'అడుగుతున్నాం' : 'asking',
      'given' => te ? 'ఇచ్చారు' : 'given',
      'picked' => askodoxWords(te, 'తీసుకెళ్తున్నారు', 'on the way'),
      'done' => te ? 'అయింది' : 'done',
      'cancelled' => te ? 'రద్దు' : 'cancelled',
      _ => status,
    };

