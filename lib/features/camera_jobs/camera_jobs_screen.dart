import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// Camera jobs (boards 16, 17, 21-25, owner 2026-12-18; docs/designs/camera-jobs): the owner / a manager gives each
/// person their camera jobs with one yes; then the cameras' work (people waiting at the counter, goods arrived, an
/// empty rack) comes to those people's phones. Staff see only their own jobs' work. No face, no picture, no name.
class AskodoxCameraJobsScreen extends ConsumerStatefulWidget {
  const AskodoxCameraJobsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCameraJobsScreen> createState() => _AskodoxCameraJobsScreenState();
}

/// Role words for a person's chip line.
String askodoxJobsRoleWord(String role, {required bool te}) => switch (role) {
      'manager' => te ? 'మేనేజర్' : 'Manager',
      'cashier' => te ? 'క్యాషియర్' : 'Cashier',
      'accountant' => te ? 'అకౌంటెంట్' : 'Accountant',
      'waiter' => te ? 'వెయిటర్' : 'Waiter',
      'kitchen' => te ? 'వంటగది' : 'Kitchen',
      'attendant' => te ? 'హెల్పర్' : 'Helper',
      'delivery' => te ? 'డెలివరీ' : 'Delivery',
      _ => role,
    };

class _AskodoxCameraJobsScreenState extends ConsumerState<AskodoxCameraJobsScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Map<String, Object?> _view = const {};
  final Map<String, Set<String>> _picks = {};
  bool _loading = true, _busy = false;
  String _note = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  List<Map<String, Object?>> _list(Object? v) =>
      [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, Object?>.from(x)];

  List<String> _strs(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];

  Future<void> _load() async {
    try {
      _show(await _repo.cameraJobs(widget.businessId));
      _note = '';
    } catch (_) {
      _view = const {};
      if (mounted) _note = _te ? 'తెరవలేకపోయాను. నెట్ చూడండి.' : 'Could not open. Check the net.';
    }
    if (mounted) setState(() => _loading = false);
  }

  void _show(Map<String, Object?> view) {
    _view = view;
    _picks.clear();
    final on = view['on'] == true;
    for (final p in _list(view['people'])) {
      final held = _strs(p['jobs']);
      // first time: the suggestion; after a yes: what each person holds now
      _picks['${p['id']}'] = {...(on || view['decided'] == true ? held : _strs(p['suggest']))};
    }
  }

  Future<void> _act(Future<Map<String, Object?>> Function() call) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = '';
    });
    try {
      _show(await call());
    } catch (_) {
      _note = _te ? 'చేయలేకపోయాను. నెట్ చూడండి.' : 'Could not do it. Check the net.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _assign(String answer) => _act(() => _repo.cameraJobsAssign(widget.businessId, answer, {
        if (answer == 'yes')
          for (final p in _list(_view['people']))
            if (p['can_change'] == true) '${p['id']}': [...?_picks['${p['id']}']],
      }));

  String _jobName(String key) {
    for (final j in _list(_view['jobs'])) {
      if ('${j['key']}' == key) return '${_te ? j['te'] : j['en']}';
    }
    return key;
  }

  String _jobDo(String key) {
    for (final j in _list(_view['jobs'])) {
      if ('${j['key']}' == key) return '${_te ? j['do_te'] : j['do_en']}';
    }
    return '';
  }

  // ------------------------------------------------------------------------------------------------- widgets
  Widget _card(List<Widget> children, {Key? key, Color? color}) => Card(
        key: key,
        color: color ?? AskodoxLook.cardA,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _title(String t) =>
      Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.text));

  Widget _muted(String t) =>
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: const TextStyle(color: AskodoxLook.muted)));

  Widget _assignCard() {
    final on = _view['on'] == true;
    final offered = _strs(_view['offered']);
    final people = _list(_view['people']);
    return _card(key: const Key('askodoxJobsAssign'), [
      _title(on
          ? (_te ? 'ఎవరికి ఏ కెమెరా పని' : 'Who gets which camera job')
          : (_te ? 'ఈ పనులు ఇవ్వనా?' : 'Shall I give these jobs?')),
      _muted(_te
          ? 'అవును అంటే కెమెరా చూసిన పని ఆ పని ఉన్నవారి ఫోన్‌కు వెళ్తుంది. ఎవరూ లేకపోతే మేనేజర్‌కు, లేకపోతే మీకు.'
          : 'Yes sends the work the camera sees to the phones of the people with that job; nobody -> the manager, else you.'),
      if (people.isEmpty)
        _muted(_te ? 'ఇంకా స్టాఫ్ లేరు. పనులు మీకే వస్తాయి.' : 'No staff yet. The work comes to you.'),
      for (final p in people)
        Padding(
          key: ValueKey('askodoxJobsPerson-${p['id']}'),
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${'${p['label']}'.isEmpty ? askodoxJobsRoleWord('${p['role']}', te: _te) : p['label']}'
                ' · ${askodoxJobsRoleWord('${p['role']}', te: _te)} · ...${p['last4']}',
                style: const TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
            if (p['signed_in'] != true)
              _muted(_te ? 'ఇంకా ASKODOX తెరవలేదు: తెరిచాకే అలర్ట్ వస్తుంది' : 'Has not opened ASKODOX yet: alerts start once they do'),
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final j in offered)
                FilterChip(
                  key: ValueKey('askodoxJobsChip-${p['id']}-$j'),
                  label: Text(_jobName(j)),
                  selected: _picks['${p['id']}']?.contains(j) ?? false,
                  onSelected: p['can_change'] == true && !_busy
                      ? (v) => setState(() => v ? _picks['${p['id']}']!.add(j) : _picks['${p['id']}']!.remove(j))
                      : null,
                ),
            ]),
          ]),
        ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(
            key: const Key('askodoxJobsYes'),
            onPressed: _busy ? null : () => _assign('yes'),
            child: Text(_te ? 'అవును' : 'Yes')),
        if (!on)
          OutlinedButton(
              key: const Key('askodoxJobsNo'),
              onPressed: _busy ? null : () => _assign('no'),
              child: Text(_te ? 'కాదు' : 'No')),
        if (on)
          OutlinedButton(
              key: const Key('askodoxJobsStop'),
              onPressed: _busy ? null : () => _assign('stop'),
              child: Text(_te ? 'ఆపు' : 'Stop')),
      ]),
      if (on)
        _muted(_te
            ? 'ఆపు అంటే పనులు ఎవరికీ పంపం; అలర్ట్‌లు మునుపటిలా మీకు, మేనేజర్‌కు మాత్రమే.'
            : 'Stop sends work to nobody; alerts go to you and the manager as before.'),
    ]);
  }

  Widget _needsCard() {
    final needs = _list(_view['needs']);
    final notYet = _list(_view['not_yet']);
    return _card(key: const Key('askodoxJobsNeeds'), [
      _title(_te ? 'ఇంకా కావాల్సినవి' : 'What else is needed'),
      for (final n in needs)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: const Icon(Icons.info_outline, color: AskodoxLook.warnStrong),
          title: Text('${_te ? n['te'] : n['en']}', style: const TextStyle(color: AskodoxLook.text)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/pos/${widget.businessId}/${n['route']}'),
        ),
      if (notYet.isNotEmpty)
        _muted('${_te ? 'రాబోతుంది (ఇంకా కట్టలేదు)' : 'Coming (not built yet)'}: '
            '${notYet.map((x) => _te ? x['te'] : x['en']).join(', ')}'),
    ]);
  }

  String _time(Object? iso) {
    final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (at == null) return '';
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  }

  Widget _item(Map<String, Object?> i) {
    final open = i['status'] == 'open' || i['status'] == 'going';
    final place = '${i['place']}';
    final where = place.startsWith('cam') || place == 'counter' || place == 'unload' ? '' : ' · $place';
    final how = switch ('${i['done_how']}') {
      'camera' => _te ? 'కెమెరా చూసి అయింది పెట్టింది' : 'the camera saw it done',
      'hand' => _te ? 'అయింది' : 'done',
      'time' => _te ? 'సమయం అయిపోయింది' : 'closed by time',
      _ => i['status'] == 'going' ? (_te ? 'వెళ్తున్నారు' : 'someone is going') : (_te ? 'చేయాలి' : 'to do'),
    };
    return Container(
      key: ValueKey('askodoxJobsItem-${i['id']}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: open ? AskodoxLook.warnBg : AskodoxLook.cardB,
          border: Border.all(color: AskodoxLook.line),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_te ? i['te'] : i['en']}$where',
            style: TextStyle(fontWeight: FontWeight.w600, color: open ? AskodoxLook.warnText : AskodoxLook.text)),
        _muted('${_time(i['opened_at'])} · $how'
            '${_view['boss'] == true && '${_te ? i['to_te'] : i['to_en']}'.isNotEmpty ? ' · ${_te ? i['to_te'] : i['to_en']}' : ''}'
            '${(int.tryParse('${i['cams']}') ?? 0) > 1 ? ' · ${i['cams']} ${_te ? 'కెమెరాలు' : 'cameras'}' : ''}'),
        if (open) _muted(_jobDo('${i['job']}')),
        if (open && i['camera_clears'] == true)
          _muted(_te ? 'ఏమీ నొక్కక్కర్లేదు, కెమెరానే చూసి అయింది పెడుతుంది.' : 'No need to tap: the camera marks it done.'),
        if (open)
          Wrap(spacing: 8, children: [
            if (i['status'] == 'open')
              OutlinedButton(
                  key: ValueKey('askodoxJobsGoing-${i['id']}'),
                  onPressed: _busy ? null : () => _act(() => _repo.cameraJobsMark(widget.businessId, '${i['id']}', 'going')),
                  child: Text(_te ? 'వెళ్తున్నా' : 'On my way')),
            FilledButton(
                key: ValueKey('askodoxJobsDone-${i['id']}'),
                onPressed: _busy ? null : () => _act(() => _repo.cameraJobsMark(widget.businessId, '${i['id']}', 'done')),
                child: Text(_te ? 'అయింది' : 'Done')),
          ]),
      ]),
    );
  }

  Widget _workCard() {
    final items = _list(_view['items']);
    final t = _view['totals'] is Map ? _view['totals'] as Map : const {};
    final boss = _view['boss'] == true;
    final mine = _strs(_view['my_jobs']);
    return _card(key: const Key('askodoxJobsWork'), [
      _title(boss ? (_te ? 'ఈ రోజు కెమెరా పనులు' : 'Today\'s camera work') : (_te ? 'నా పనులు' : 'My work')),
      if (!boss)
        _muted(mine.isEmpty
            ? (_te ? 'మీకు ఇంకా కెమెరా పని ఇవ్వలేదు.' : 'No camera job is given to you yet.')
            : '${_te ? 'నా పనులు' : 'My jobs'}: ${mine.map(_jobName).join(', ')}'),
      _muted(_te
          ? 'షాప్ మొత్తం ఈ రోజు: ${t['made'] ?? 0} పనులు, కెమెరా చూసి ${t['camera'] ?? 0}, చేత్తో ${t['hand'] ?? 0}, ఇంకా ${t['open'] ?? 0}'
          : 'Whole shop today: ${t['made'] ?? 0} jobs, ${t['camera'] ?? 0} seen done by the camera, ${t['hand'] ?? 0} by hand, ${t['open'] ?? 0} open'),
      if (items.isEmpty) _muted(_te ? 'ఇప్పుడు ఏ పనీ లేదు.' : 'Nothing to do right now.'),
      for (final i in items) _item(i),
      if (boss && _view['on'] != true)
        _muted(_te ? 'పనులు ఇంకా ఎవరికీ పంపడం లేదు (పైన అవును నొక్కండి).' : 'Work is not sent to anyone yet (say yes above).'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final boss = _view['boss'] == true;
    final body = <Widget>[
      if (_note.isNotEmpty) _card([Text(_note, style: const TextStyle(color: AskodoxLook.warnText))], color: AskodoxLook.warnBg),
      if (_view.isNotEmpty) ...[
        if (boss) _assignCard(),
        _workCard(),
        if (boss) _needsCard(),
        _muted(_te
            ? 'కెమెరా ఎవరి ముఖమూ గుర్తు పట్టదు. పనిలో చోటు, పని పేరు మాత్రమే; ఎవరు నొక్కారో దాచం.'
            : 'The camera never recognises a face. Work names a place and a job only; who tapped is not kept.'),
      ],
    ];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(_te ? 'కెమెరా పనులు' : 'Camera jobs')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(14), children: body),
            ),
    );
  }
}
