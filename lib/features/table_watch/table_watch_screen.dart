import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import 'table_watch_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../shared/widgets/teach_card.dart';

/// How often the open page reads the tables again.
const askodoxTableWatchRefresh = Duration(seconds: 30);

/// Table watch (owner 2026-11-27, design canvas "టేబుల్ వాచ్"): every table with who is sitting and for how long;
/// a table nobody has gone to is on top. The table's own QR is the signal -- no camera. Tap a table to act.
class AskodoxTableWatchScreen extends ConsumerStatefulWidget {
  const AskodoxTableWatchScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxTableWatchScreen> createState() => _AskodoxTableWatchScreenState();
}

class _AskodoxTableWatchScreenState extends ConsumerState<AskodoxTableWatchScreen> {
  AskodoxJson? _data;
  Object? _error;
  AskodoxWhileInFront? _timer;

  /// Waiting parties the staff said "no" to for now (this page visit), and "stop" = no suggestions this visit.
  final Set<String> _skipped = {};
  bool _stopNext = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = AskodoxWhileInFront(askodoxTableWatchRefresh, _load, page: this)..start();
  }

  @override
  void dispose() {
    _timer?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.tableWatch(widget.businessId);
      if (mounted) {
        setState(() {
          _data = out;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _act(Future<AskodoxJson> Function() call) async {
    try {
      await call();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
    if (mounted) await _load();
  }

  void _openOrder(AskodoxJson t) {
    final pos = '${t['pos_order_id'] ?? ''}';
    context.push(pos.isNotEmpty ? '/pos/${widget.businessId}/order/$pos' : '/desk/${widget.businessId}');
  }

  Future<void> _tap(AskodoxJson t) async {
    final te = _te;
    final state = '${t['state']}';
    final id = '${t['id']}';
    if (state == 'empty') {
      askodoxPosSnack(context, askodoxWords(te, 'ఈ టేబుల్ ఖాళీగా ఉంది.', 'This table is free.'));
      return;
    }
    if (state == 'dirty') {
      await _clean(id);
      return;
    }
    if (state == 'waiting' || state == 'eating') {
      _openOrder(t);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${askodoxWords(te, 'టేబుల్', 'Table')} ${t['name']} · ${askodoxTableWatchTime(state, askodoxPosInt(t['minutes']))}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            if (t['dirty'] == true) ...[
              OutlinedButton(
                key: const Key('askodoxTableWatchCleanSeated'),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  unawaited(_clean(id));
                },
                child: Text(askodoxWords(te, 'టేబుల్ శుభ్రం చేశాం', 'Table is cleaned')),
              ),
              const SizedBox(height: 8),
            ],
            if (t['seen'] != true)
              FilledButton(
                key: const Key('askodoxTableWatchSeen'),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  unawaited(_act(() => _repo.tableWatchSeen(widget.businessId, id)));
                },
                child: Text(askodoxWords(te, 'నేను వెళ్తున్నా', 'I am going')),
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('askodoxTableWatchTakeOrder'),
              onPressed: () {
                Navigator.of(sheet).pop();
                context.push('/pos/${widget.businessId}/tables');
              },
              child: Text(askodoxWords(te, 'ఆర్డర్ తీసుకో', 'Take the order')),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('askodoxTableWatchFree'),
              onPressed: () {
                Navigator.of(sheet).pop();
                unawaited(_act(() => _repo.tableWatchFree(widget.businessId, id)));
              },
              child: Text(askodoxWords(te, 'వెళ్ళిపోయారు · టేబుల్ ఖాళీ', 'They left · table is free')),
            ),
          ]),
        ),
      ),
    );
  }

  /// "Cleaned": one tap. When people are waiting and fit this table, the next card asks at once.
  Future<void> _clean(String table) async {
    try {
      final out = await _repo.tableWatchClean(widget.businessId, table);
      if (mounted) askodoxPosSnack(context, askodoxWords(_te, 'శుభ్రం అయ్యింది. టేబుల్ ఖాళీ.', 'Cleaned. The table is free.'));
      if (askodoxPosList(out['next']).isNotEmpty) _stopNext = false;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
    if (mounted) await _load();
  }

  Future<void> _callNext(AskodoxJson n) async {
    final te = _te;
    try {
      final out = await _repo.tableWaitCall(widget.businessId, '${n['wait_id']}', '${n['table_id']}');
      final link = askodoxTableWaitWhatsApp('${out['whatsapp_to'] ?? ''}', '${out['whatsapp_text'] ?? ''}');
      if (link != null) {
        await launchUrl(link, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        askodoxPosSnack(context,
            te ? '${n['name']} గారిని టేబుల్ ${n['table_name']} కి పిలవండి.' : askodoxFill('Call {0} to table {1}.', [n['name'], n['table_name']]));
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
    if (mounted) await _load();
  }

  Future<void> _waitSheet(AskodoxJson w) async {
    final te = _te;
    final id = '${w['id']}';
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxTableWaitLine('${w['name']}', askodoxPosInt(w['people']), askodoxPosInt(w['waited'])),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if ('${w['state']}' == 'called')
              Text(te ? 'టేబుల్ ${w['table_name']} కి పిలిచాం' : askodoxFill('Called to table {0}', [w['table_name']]),
                  style: TextStyle(color: AskodoxLook.muted)),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('askodoxTableWaitSeat'),
              onPressed: () {
                Navigator.of(sheet).pop();
                unawaited(_act(() => _repo.tableWaitSeat(widget.businessId, id)));
              },
              child: Text(askodoxWords(te, 'కూర్చున్నారు', 'They sat down')),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('askodoxTableWaitLeft'),
              onPressed: () {
                Navigator.of(sheet).pop();
                unawaited(_act(() => _repo.tableWaitLeft(widget.businessId, id)));
              },
              child: Text(askodoxWords(te, 'వెళ్ళిపోయారు', 'They left')),
            ),
          ]),
        ),
      ),
    );
  }

  /// Add people to the waiting list: how many (one tap), name and number only if they like (the eye bar can fill them).
  Future<void> _addWait() async {
    final te = _te;
    final name = TextEditingController();
    final phone = TextEditingController();
    var people = 2;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'ఎంత మంది?', 'How many people?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var n = 1; n <= 10; n++)
                ChoiceChip(
                  key: ValueKey('askodoxTableWaitPeople-$n'),
                  label: Text('$n'),
                  selected: people == n,
                  onSelected: (_) => setSheet(() => people = n),
                ),
            ]),
            const SizedBox(height: 12),
            AskodoxPosField(
              key: const Key('askodoxTableWaitName'),
              controller: name,
              label: askodoxWords(te, 'పేరు (ఉంటే)', 'Name (if they say)'),
              maxLength: 40,
            ),
            AskodoxPosField(
              key: const Key('askodoxTableWaitPhone'),
              controller: phone,
              label: askodoxWords(te, 'ఫోన్ (టేబుల్ రెడీ అయ్యాక WhatsApp కి)', 'Phone (WhatsApp when the table is ready)'),
              number: true,
              decimal: false,
              maxLength: 13,
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('askodoxTableWaitSave'),
              onPressed: () => Navigator.of(sheet).pop(true),
              child: Text(askodoxWords(te, 'లిస్ట్‌లో చేర్చు', 'Add to the list')),
            ),
          ]),
        ),
      ),
    );
    if (saved == true) {
      await _act(() => _repo.tableWaitAdd(widget.businessId, name: name.text.trim(), people: people, phone: phone.text.trim()));
    }
    name.dispose();
    phone.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    return Scaffold(
      key: const Key('askodoxTableWatch'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'టేబుల్ వాచ్', 'Table watch')), actions: [
        IconButton(
          key: const Key('askodoxTableReport'),
          tooltip: askodoxWords(te, 'టేబుల్ రిపోర్ట్', 'Table report'),
          icon: const Icon(Icons.bar_chart_rounded),
          onPressed: () => context.push('/pos/${widget.businessId}/tables/report'),
        ),
      ]),
      body: SafeArea(
        child: _error != null && data == null
            ? AskodoxPosError(error: _error!, onRetry: _load)
            : data == null
                ? const AskodoxPageLoading()
                : RefreshIndicator(onRefresh: _load, child: _body(data, te)),
      ),
    );
  }

  Widget _body(AskodoxJson data, bool te) {
    final tables = askodoxTableWatchOrder(askodoxPosList(data['tables']));
    final alerts = askodoxPosList(data['alerts']);
    final counts = askodoxPosMap(data['counts']);
    final sitting = askodoxPosInt(counts['seated']) + askodoxPosInt(counts['unseen']) + askodoxPosInt(counts['waiting']) +
        askodoxPosInt(counts['eating']);
    final waitlist = askodoxPosList(data['waitlist']);
    final next = _stopNext
        ? const <AskodoxJson>[]
        : [for (final n in askodoxPosList(data['next'])) if (!_skipped.contains('${n['wait_id']}')) n];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
      Text(askodoxWords(te, 'ఎవరు కూర్చున్నారు, ఎంతసేపైంది', 'Who is sitting, and for how long'),
          style: TextStyle(color: AskodoxLook.muted)),
      const SizedBox(height: 8),
      Text('$sitting / ${tables.length}',
          key: const Key('askodoxTableWatchBusy'),
          style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures)),
      Text(askodoxWords(te, 'నిండిన టేబుల్స్', 'Busy tables'), style: TextStyle(color: AskodoxLook.muted)),
      const SizedBox(height: 12),
      if (next.isNotEmpty) _nextCard(next.first, te),
      Row(children: [
        Expanded(
          child: Text('${askodoxWords(te, 'వేచి ఉన్నవారు', 'Waiting')} (${waitlist.length})',
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        TextButton.icon(
          key: const Key('askodoxTableWaitAdd'),
          onPressed: () => unawaited(_addWait()),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(askodoxWords(te, 'చేర్చు', 'Add')),
        ),
      ]),
      if (waitlist.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final w in waitlist)
            ActionChip(
              key: ValueKey('askodoxTableWait-${w['id']}'),
              avatar: Icon('${w['state']}' == 'called' ? Icons.campaign_rounded : Icons.hourglass_top_rounded, size: 18),
              label: Text(askodoxTableWaitLine('${w['name']}', askodoxPosInt(w['people']), askodoxPosInt(w['waited']))),
              onPressed: () => unawaited(_waitSheet(w)),
            ),
        ]),
      const SizedBox(height: 12),
      for (final a in alerts)
        Card(
          key: ValueKey('askodoxTableWatchAlert-${a['table_id']}'),
          color: AskodoxLook.accent,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              const Icon(Icons.notifications_active_rounded, color: AskodoxLook.onAccent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(askodoxTableWatchAlert('${a['table_name']}', askodoxPosInt(a['minutes']), te),
                    style: const TextStyle(color: AskodoxLook.onAccent, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      if (tables.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(askodoxWords(te, 'ముందు "టేబుల్స్" పేజీలో టేబుల్స్ చేర్చండి.', 'Add your tables on the Tables page first.'),
              key: const Key('askodoxTableWatchNone'), textAlign: TextAlign.center),
        ),
      const SizedBox(height: 4),
      Wrap(spacing: 12, runSpacing: 12, children: [for (final t in tables) _tile(t, te)]),
      const SizedBox(height: 16),
      AskodoxTeach(
        id: 'table-watch',
        te: te,
        child: Text(
            te
                ? 'టేబుల్ మీది QR స్కాన్ చేసిన క్షణం నుంచి సమయం లెక్కిస్తుంది. కెమెరా పెట్టాల్సిన పని ఉండదు. '
                    '${askodoxPosInt(data['unseen_minutes'])} నిమిషాలు దాటితే సిబ్బందికి నోటిఫికేషన్ వెళ్తుంది. '
                    'బిల్లు అయిన టేబుల్ "శుభ్రం చేయాలి" అని చూపిస్తుంది; ${askodoxPosInt(data['clean_alert_minutes'])} నిమిషాల్లో '
                    'శుభ్రం చేయకపోతే వెయిటర్‌కి గుర్తు చేస్తుంది.'
                : askodoxFill('The time counts from the moment the table’s QR is scanned. No camera is needed. After {0} minutes the staff get a notification. A billed table shows "Clean it"; if it is not cleaned in {1} minutes the waiter is reminded.', [askodoxPosInt(data['unseen_minutes']), askodoxPosInt(data['clean_alert_minutes'])]),
            key: const Key('askodoxTableWatchNote'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      ),
    ]);
  }

  /// ONE suggestion at a time: the oldest waiting party and the free table that fits them. Call / the next waiting
  /// party instead / not now (no suggestions until the list changes).
  Widget _nextCard(AskodoxJson n, bool te, {EdgeInsets pad = const EdgeInsets.symmetric(horizontal: 8, vertical: 4)}) => Card(
        key: const Key('askodoxTableNext'),
        color: AskodoxLook.tealTint,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxTableNextAsk('${n['name']}', askodoxPosInt(n['people']), '${n['table_name']}', te),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxTableWaitYes'),
                  style: FilledButton.styleFrom(padding: pad),
                  onPressed: () => unawaited(_callNext(n)),
                  child: Text(askodoxWords(te, 'పిలువు', 'Call'), textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                // registry key 'askodoxTableWaitNo' kept here: its job (the next waiting party) is this button's
                child: KeyedSubtree(
                  key: const Key('askodoxTableWaitNo'),
                  child: OutlinedButton(
                    key: const Key('askodoxTableWaitEdit'),
                    style: OutlinedButton.styleFrom(padding: pad),
                    onPressed: () => setState(() => _skipped.add('${n['wait_id']}')),
                    child: Text(askodoxWords(te, 'తర్వాతి వాళ్ళు', 'Next party'), textAlign: TextAlign.center),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextButton(
                  key: const Key('askodoxTableWaitStop'),
                  style: TextButton.styleFrom(padding: pad),
                  onPressed: () => setState(() => _stopNext = true),
                  child: Text(askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'), textAlign: TextAlign.center),
                ),
              ),
            ]),
          ]),
        ),
      );

  Widget _tile(AskodoxJson t, bool te) {
    final state = '${t['state']}';
    final unseen = state == 'unseen';
    final dirty = state == 'dirty';
    final border = switch (state) {
      'unseen' => AskodoxLook.accent,
      'dirty' => AskodoxLook.warnStrong,
      'seated' || 'waiting' => AskodoxLook.accentText,
      'eating' => AskodoxLook.good,
      _ => AskodoxLook.line,
    };
    final ink = unseen ? AskodoxLook.onAccent : (dirty ? AskodoxLook.warnText : AskodoxLook.text);
    final time = askodoxTableWatchTime(state, askodoxPosInt(t['minutes']));
    return SizedBox(
      width: 150,
      height: 104,
      child: InkWell(
        key: ValueKey('askodoxTableWatchTable-${t['id']}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => unawaited(_tap(t)),
        child: Ink(
          decoration: BoxDecoration(
            color: unseen ? AskodoxLook.accent : (dirty ? AskodoxLook.warnBg : AskodoxLook.cardA),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border, width: state == 'empty' ? 1 : 2),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Row(children: [
              Expanded(
                child: Text('${t['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink)),
              ),
              if (time.isNotEmpty)
                Text(time,
                    key: ValueKey('askodoxTableWatchTime-${t['id']}'),
                    style: TextStyle(fontWeight: FontWeight.w800, color: ink, fontFeatures: AskodoxLook.figures)),
            ]),
            const SizedBox(height: 4),
            Text(
                t['dirty'] == true && !dirty
                    ? '${askodoxTableWatchText(state, te)} · ${askodoxWords(te, 'ముందు శుభ్రం', 'clean first')}'
                    : askodoxTableWatchText(state, te),
                key: ValueKey('askodoxTableWatchState-${t['id']}'),
                maxLines: 2,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: state == 'empty' ? AskodoxLook.muted : ink)),
          ]),
        ),
      ),
    );
  }
}
