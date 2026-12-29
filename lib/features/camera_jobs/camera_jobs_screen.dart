import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../config/theme/askodox_look.dart';
import '../camera_eyes/eyes_vision.dart';
import '../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/own_copies.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';
import '../../shared/widgets/teach_card.dart';

/// Camera jobs (boards 16, 17, 21-25, owner 2026-12-18; docs/designs/camera-jobs): the owner / a manager gives each
/// person their camera jobs with one yes; then the cameras' work (people waiting at the counter, goods arrived, an
/// empty rack) comes to those people's phones. Staff see only their own jobs' work. No face, no picture, no name.
/// Every choice is అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు): సరిచెయ్యి changes who gets which job, opens
/// the supplier bills, or opens the camera check's own switches below.
class AskodoxCameraJobsScreen extends ConsumerStatefulWidget {
  const AskodoxCameraJobsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCameraJobsScreen> createState() => _AskodoxCameraJobsScreenState();
}

/// Gate check photo: the phone camera, then faces blurred HERE (null = nothing is sent). Tests swap it.
final askodoxGatePhotoProvider = Provider<Future<List<int>?> Function()>((ref) => () async {
      final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, maxHeight: 1280, imageQuality: 80);
      if (shot == null) return null;
      return askodoxEyesBlurForGuess(await askodoxReadPicked(shot));
    });

/// Role words for a person's chip line.
String askodoxJobsRoleWord(String role, {required bool te}) => switch (role) {
      'manager' => askodoxWords(te, 'మేనేజర్', 'Manager'),
      'cashier' => askodoxWords(te, 'క్యాషియర్', 'Cashier'),
      'accountant' => askodoxWords(te, 'అకౌంటెంట్', 'Accountant'),
      'waiter' => askodoxWords(te, 'వెయిటర్', 'Waiter'),
      'kitchen' => askodoxWords(te, 'వంటగది', 'Kitchen'),
      'attendant' => askodoxWords(te, 'హెల్పర్', 'Helper'),
      'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
      _ => role,
    };

class _AskodoxCameraJobsScreenState extends ConsumerState<AskodoxCameraJobsScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Map<String, Object?> _view = const {};
  final Map<String, Set<String>> _picks = {};
  bool _loading = true, _busy = false;
  String _note = '';
  TimeOfDay _open = const TimeOfDay(hour: 9, minute: 0), _close = const TimeOfDay(hour: 21, minute: 0);
  final _whereBox = TextEditingController();
  Map<String, Object?> _gate = const {};
  bool _gateBusy = false;
  String _gateNote = '';
  Map<String, Object?> _where = const {};
  bool _whereBusy = false;
  /// సరిచెయ్యి on the job card: the job chips open for change (else they only show the suggestion / who holds what).
  bool _editJobs = false;
  /// The camera checks card, so a red alarm's సరిచెయ్యి can bring its switches into view.
  final _checksKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _whereBox.dispose();
    super.dispose();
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
      if (mounted) _note = askodoxWords(_te, 'తెరవలేకపోయాను. నెట్ చూడండి.', 'Could not open. Check the internet.');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _show(Map<String, Object?> view) {
    _view = view;
    _editJobs = false;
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
      _note = askodoxWords(_te, 'చేయలేకపోయాను. నెట్ చూడండి.', 'Could not do it. Check the internet.');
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
      if ('${j['key']}' == key) return '${_te ? j['te'] : askodoxInWords(j['en'])}';
    }
    return key;
  }

  String _jobDo(String key) {
    for (final j in _list(_view['jobs'])) {
      if ('${j['key']}' == key) return '${_te ? j['do_te'] : askodoxInWords(j['do_en'])}';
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
      Text(t, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.text));

  Widget _muted(String t) =>
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: TextStyle(color: AskodoxLook.muted)));

  bool get _teamShown => _view['boss'] == true && _view['team'] is Map;

  /// The page's explaining lines share one id; the first card asks "అర్థమైందా?" (the item search when there is no team card).
  Widget _teach(Widget child, {bool ask = false}) => AskodoxTeach(id: 'camera-jobs', te: _te, ask: ask, child: child);

  int _n(Object? v) => int.tryParse('${v ?? ''}') ?? 0;

  Map<String, Object?> _map(Object? v) => v is Map ? Map<String, Object?>.from(v) : const {};

  /// Boards 18/19 (docs/designs/camera-team): each camera is like a helper; shop totals only, one question at a
  /// time, the boss answers అవును / సరిచెయ్యి / కాదు (later). "ఇక ఈ ప్రశ్నలు అడగొద్దు" is its own quiet switch
  /// (server answer 'stop'), turned back on with మళ్లీ అడుగు. Scale and drawer numbers stay sealed on the counter phone.
  Widget _teamCard() {
    final team = _map(_view['team']);
    final rows = _list(team['rows']);
    final qs = _list(team['questions']);
    final stopped = team['stopped'] == true;
    return _card(key: const Key('askodoxTeamReport'), [
      _title(askodoxWords(_te, 'ఈ రోజు కెమెరా టీమ్', 'Today\'s camera team')),
      _teach(_muted(askodoxWords(_te, 'ప్రతి కెమెరా ఒక సహాయకుడిలా.', 'Each camera is like a helper.')), ask: true),
      _muted(askodoxWords(_te, 'ఇవి షాప్ మొత్తం లెక్కలు మాత్రమే, ఎవరి పేరూ లేదు.', 'Whole-shop numbers only, no one\'s name.')),
      for (final r in rows) _teamRow(r),
      if (qs.isNotEmpty && !stopped) _teamQuestion(qs.first),
      if (stopped)
        Row(children: [
          Expanded(child: _muted(askodoxWords(_te, 'లెక్కల ప్రశ్నలు వద్దన్నారు.', 'Questions are off.'))),
          TextButton(
              key: const Key('askodoxTeamOn'),
              onPressed: _busy ? null : () => _act(() => _repo.cameraJobsTeam(widget.businessId, '', 'on')),
              child: Text(askodoxWords(_te, 'మళ్లీ అడుగు', 'Ask again'))),
        ]),
    ]);
  }

  String _jobLine(Map<String, Object?> j) => _te
      ? 'కెమెరా చూసింది ${_n(j['spotted'])} · కెమెరా చూసి అయింది ${_n(j['camera'])} · చేత్తో ${_n(j['hand'])}'
          '${_n(j['open']) > 0 ? ' · ఇంకా ${_n(j['open'])}' : ''}'
      : askodoxFill('Camera spotted {0} · seen done by the camera {1} · by hand {2}{3}', [_n(j['spotted']), _n(j['camera']), _n(j['hand']), _n(j['open']) > 0 ? askodoxFill(' · {0} open', [_n(j['open'])]) : '']);

  Widget _teamRow(Map<String, Object?> r) {
    final key = '${r['key']}';
    final jobs = _map(r['jobs']);
    final lines = <String>[];
    var route = '${r['route'] ?? ''}';
    switch (key) {
      case 'bill':
        final a = _map(r['asks']);
        lines.add(_te ? 'ఈ రోజు బిల్లులు ${_n(r['bills'])}' : askodoxFill('Bills today {0}', [_n(r['bills'])]));
        if (_n(a['yes']) + _n(a['expired']) + _n(a['by_hand']) > 0) {
          lines.add(_te
              ? 'కెమెరా అడిగితే అవును ${_n(a['yes'])} · కెమెరా అడిగిన ${_n(a['expired'])} కి జవాబు రాలేదు · చేత్తో బిల్లు ${_n(a['by_hand'])}'
              : askodoxFill('Camera asked, yes {0} · no answer came to {1} · billed by hand {2}', [_n(a['yes']), _n(a['expired']), _n(a['by_hand'])]));
        }
        if (_n(jobs['spotted']) > 0) lines.add(_jobLine(jobs));
      case 'eyes':
        lines.add(r['ready'] == true
            ? (askodoxWords(_te, 'కాటా బరువులు / బిల్లులు, డ్రాయర్ తెరిచినవి: కౌంటర్ ఫోన్‌లోనే భద్రంగా ఉంటాయి. చూడటానికి నొక్కండి.', 'Scale weighings vs bills, drawer opens: kept locked on the counter phone. Tap to see.'))
            : '${_te ? r['need_te'] : askodoxInWords(r['need_en'])}');
        if (r['ready'] != true) route = 'camera-eyes';
      case 'goods_in':
        lines.add(_te
            ? 'కెమెరా చూసిన సరుకు ${_n(jobs['spotted'])} సార్లు · ఈ రోజు సప్లయర్ బిల్లులు ${_n(r['supplier_bills'])}'
            : askodoxFill('Goods seen by the camera {0} times · supplier bills today {1}', [_n(jobs['spotted']), _n(r['supplier_bills'])]));
        route = '';
      case 'gate':
        lines.add(_n(r['checked']) == 0
            ? (askodoxWords(_te, 'ఈ రోజు గేటు చెక్ ఇంకా లేదు.', 'No gate check yet today.'))
            : (_te
                ? 'చెక్ చేసినవి ${_n(r['checked'])} · సరిపోయినవి ${_n(r['same'])} · తేడా ${_n(r['different'])}'
                    ' · గార్డ్ "సరిగానే ఉంది" అన్నవి ${_n(r['guard_fine'])}'
                : askodoxFill('Checked {0} · matched {1} · different {2} · guard said fine {3}', [_n(r['checked']), _n(r['same']), _n(r['different']), _n(r['guard_fine'])])));
      case 'goods_age':
        if (r['dates'] == true) {
          lines.add(_te
              ? 'గడువు దాటినవి ${_n(r['expired'])} · ${_n(r['soon_days'])} రోజుల్లో గడువు ${_n(r['soon'])}'
              : askodoxFill('Expired {0} · expiring within {1} days {2}', [_n(r['expired']), _n(r['soon_days']), _n(r['soon'])]));
        } else {
          lines.add(askodoxWords(_te, 'ఏ సరుకుకూ ఎక్స్‌పైరీ తేదీ ఎంటర్ చేయలేదు. సరుకు బిల్లులో తేదీ వేస్తే ఇక్కడ లెక్క వస్తుంది.', 'No expiry dates are entered. Add them on the supplier bill and they are counted here.'));
        }
        lines.add(r['slow'] == null
            ? (askodoxWords(_te, '14 రోజుల బిల్లులు అయ్యాక అమ్ముడుపోని సరుకు లెక్క చెప్తా.', 'After 14 days of bills I count the goods that do not sell.'))
            : (_te
                ? '${_n(r['slow_days'])} రోజుల్లో ఒక్కటీ అమ్మని, స్టాక్ ఉన్న సరుకు ${_n(r['slow'])}'
                : askodoxFill('In stock but not sold once in {0} days: {1}', [_n(r['slow_days']), _n(r['slow'])])));
      case 'stock':
        lines.add(_te
            ? 'ఇప్పుడు ఖాళీ ర్యాక్‌లు ${_n(r['racks_empty'])} / ${_n(r['racks'])}'
            : askodoxFill('Racks empty now {0} of {1}', [_n(r['racks_empty']), _n(r['racks'])]));
        if (_n(jobs['spotted']) > 0) {
          lines.add(_jobLine(jobs));
          if (_n(jobs['time']) > 0) {
            lines.add(_te
                ? '${_n(jobs['time'])} సార్లు కెమెరా మళ్లీ చూడలేదు, సమయం దాటి మూసేశాం'
                : askodoxFill('{0} closed by time (the camera did not see them again)', [_n(jobs['time'])]));
          }
        }
    }
    return Container(
      key: ValueKey('askodoxTeamRow-$key'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: AskodoxLook.cardB, border: Border.all(color: AskodoxLook.line), borderRadius: BorderRadius.circular(10)),
      child: InkWell(
        onTap: route.isEmpty ? null : () => context.push('/pos/${widget.businessId}/$route'),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_te ? r['te'] : askodoxInWords(r['en'])}',
                  style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
              for (final l in lines) _muted(l),
            ]),
          ),
          if (route.isNotEmpty) Icon(Icons.chevron_right, color: AskodoxLook.muted),
        ]),
      ),
    );
  }

  Widget _teamQuestion(Map<String, Object?> q) {
    final id = '${q['q']}';
    return Container(
      key: ValueKey('askodoxTeamQ-$id'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: AskodoxLook.warnBg, border: Border.all(color: AskodoxLook.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_te ? q['te'] : askodoxInWords(q['en'])}', style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.warnText)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(
              key: const Key('askodoxTeamYes'),
              onPressed: _busy
                  ? null
                  : () async {
                      final route = '${q['route'] ?? ''}';
                      await _act(() => _repo.cameraJobsTeam(widget.businessId, id, 'yes'));
                      if (mounted && route.isNotEmpty) unawaited(context.push('/pos/${widget.businessId}/$route'));
                    },
              child: Text(askodoxWords(_te, 'ఎంటర్ చేద్దాం', 'Enter it'))),
          OutlinedButton(
              key: const Key('askodoxTeamEdit'),
              onPressed: _busy
                  ? null
                  : () {
                      // the bill may be entered under another supplier / day: open the supplier bills to fix it
                      final route = id.startsWith('goods:') ? 'suppliers' : '${q['route'] ?? ''}';
                      if (route.isNotEmpty) unawaited(context.push('/pos/${widget.businessId}/$route'));
                    },
              child: Text(askodoxWords(_te, 'సప్లయర్ బిల్లులు చూడు', 'See supplier bills'))),
          OutlinedButton(
              key: const Key('askodoxTeamNo'),
              onPressed: _busy ? null : () => _act(() => _repo.cameraJobsTeam(widget.businessId, id, 'no')),
              child: Text(askodoxWords(_te, 'ఇప్పుడు వద్దు', 'Not now'))),
        ]),
        // The long quiet (server 'stop') stays reachable as its own switch, not a fourth answer.
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
              key: const Key('askodoxTeamStop'),
              onPressed: _busy ? null : () => _act(() => _repo.cameraJobsTeam(widget.businessId, id, 'stop')),
              child: Text(askodoxWords(_te, 'ఇక ఈ ప్రశ్నలు అడగొద్దు', 'Do not ask these any more'))),
        ),
      ]),
    );
  }

  Widget _assignCard() {
    final on = _view['on'] == true;
    final offered = _strs(_view['offered']);
    final people = _list(_view['people']);
    return _card(key: const Key('askodoxJobsAssign'), [
      _title(on
          ? (askodoxWords(_te, 'ఎవరికి ఏ కెమెరా పని', 'Who gets which camera job'))
          : (askodoxWords(_te, 'ఈ పనులు ఇవ్వనా?', 'Shall I give these jobs?'))),
      if (people.isEmpty)
        _muted(askodoxWords(_te, 'ఇంకా స్టాఫ్ లేరు. పనులు మీకే వస్తాయి.', 'No staff yet. The work comes to you.')),
      for (final p in people)
        Padding(
          key: ValueKey('askodoxJobsPerson-${p['id']}'),
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${'${p['label']}'.isEmpty ? askodoxJobsRoleWord('${p['role']}', te: _te) : p['label']}'
                ' · ${askodoxJobsRoleWord('${p['role']}', te: _te)} · ...${p['last4']}',
                style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
            if (p['signed_in'] != true)
              _muted(askodoxWords(_te, 'ఇంకా ASKODOX తెరవలేదు: తెరిచాకే అలర్ట్ వస్తుంది', 'Has not opened ASKODOX yet: alerts start once they do')),
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final j in offered)
                FilterChip(
                  key: ValueKey('askodoxJobsChip-${p['id']}-$j'),
                  label: Text(_jobName(j)),
                  selected: _picks['${p['id']}']?.contains(j) ?? false,
                  onSelected: _editJobs && p['can_change'] == true && !_busy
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
            child: Text(on ? askodoxWords(_te, 'ఇలాగే సేవ్ చేయి', 'Save it like this') : askodoxWords(_te, 'అవును', 'Yes'))),
        OutlinedButton(
            key: const Key('askodoxJobsEdit'),
            onPressed: _busy || people.isEmpty ? null : () => setState(() => _editJobs = !_editJobs),
            child: Text(_editJobs
                ? (askodoxWords(_te, 'మార్చడం అయింది', 'Done changing'))
                : on
                    ? askodoxWords(_te, 'ఎవరు ఏ పని మార్చు', 'Change who does what')
                    : askodoxWords(_te, 'సరిచెయ్యి', 'Change'))),
        if (!on)
          OutlinedButton(
              key: const Key('askodoxJobsNo'),
              onPressed: _busy ? null : () => _assign('no'),
              child: Text(askodoxWords(_te, 'కాదు', 'No'))),
        if (on)
          OutlinedButton(
              key: const Key('askodoxJobsStop'),
              onPressed: _busy ? null : () => _assign('stop'),
              child: Text(askodoxWords(_te, 'ఎవరికీ పంపొద్దు', 'Send it to nobody'))),
      ]),
      ..._passLines(),
    ]);
  }

  /// Section 8.2 / 8.9 of docs/designs/camera-alerts: say plainly when work goes on to the next person.
  List<Widget> _passLines() {
    final waits = _view['waits'] is Map ? _view['waits'] as Map : const {};
    if (waits.isEmpty) return const [];
    final parts = [
      for (final j in _strs(_view['offered']))
        if (waits[j] != null) '${_jobName(j)} ${waits[j]} ${_te ? 'ని.' : askodoxWordsFor('min')}',
    ];
    return [
      _teach(_muted(_te
          ? 'DVR కెమెరా పని ఎవరూ తీసుకోకపోతే, తర్వాతి కెమెరా చూపులో కూడా అలాగే ఉంటే మేనేజర్‌కు, తర్వాత మీకు వెళ్తుంది: ${parts.join(', ')}.'
          : askodoxFill('If nobody takes a DVR camera job and the next camera check still sees the problem, it goes to the manager, then to you: {0}.', [parts.join(', ')]))),
      if (_view['has_staff'] == true)
        _teach(_muted(askodoxWords(_te, 'ఫోన్ కెమెరా పని మేనేజర్‌కు వెళ్ళదు.', 'Phone camera work does not go on to the manager.'))),
    ];
  }

  Widget _nightCard() {
    final on = _view['night_on'] != false;
    return _card(key: const Key('askodoxJobsNight'), [
      _title(askodoxWords(_te, 'రోజు చివర కెమెరా పనుల లెక్క', 'The day\'s camera work summary')),
      on
          ? _teach(_muted(askodoxWords(_te, 'షాప్ మూసిన అరగంటకు మీకు, మేనేజర్‌కు ఒక మెసేజ్: ఎన్ని పనులు, ఎన్ని ముందుకు వెళ్ళాయి, సుమారు ఎంత సమయం.', 'Half an hour after closing, one message to you and the manager: how many, how many went on, about how long.')))
          : _muted(askodoxWords(_te, 'వద్దన్నారు.', 'Off.')),
      const SizedBox(height: 8),
      on
          ? OutlinedButton(
              key: const Key('askodoxJobsNightStop'),
              onPressed: _busy ? null : () => _act(() => _repo.cameraJobsNight(widget.businessId, 'stop')),
              child: Text(askodoxWords(_te, 'ఆఫ్ చేయి', 'Turn off')))
          : FilledButton(
              key: const Key('askodoxJobsNightYes'),
              onPressed: _busy ? null : () => _act(() => _repo.cameraJobsNight(widget.businessId, 'yes')),
              child: Text(askodoxWords(_te, 'ఆన్ చేయి', 'Turn on'))),
    ]);
  }

  Widget _needsCard() {
    final needs = _list(_view['needs']);
    final notYet = _list(_view['not_yet']);
    final coming = _muted('${askodoxWords(_te, 'రాబోతుంది (ఇంకా కట్టలేదు)', 'Coming (not built yet)')}: '
        '${notYet.map((x) => _te ? x['te'] : askodoxInWords(x['en'])).join(', ')}');
    final card = _card(key: const Key('askodoxJobsNeeds'), [
      _title(askodoxWords(_te, 'ఇంకా కావాల్సినవి', 'What else is needed')),
      for (final n in needs)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(Icons.info_outline, color: AskodoxLook.warnStrong),
          title: Text('${_te ? n['te'] : askodoxInWords(n['en'])}', style: TextStyle(color: AskodoxLook.text)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/pos/${widget.businessId}/${n['route']}'),
        ),
      if (notYet.isNotEmpty) needs.isEmpty ? coming : _teach(coming),
    ]);
    return needs.isEmpty && notYet.isNotEmpty ? _teach(card) : card;
  }

  String _time(Object? iso) {
    final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (at == null) return '';
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  }

  Color _levelColor(String level) => switch (level) {
        'red' => AskodoxLook.bad,
        'green' => AskodoxLook.good,
        'grey' => AskodoxLook.muted,
        _ => AskodoxLook.warnStrong,
      };

  String _levelWord(String level) => switch (level) {
        'red' => askodoxWords(_te, 'వెంటనే', 'Now'),
        'green' => askodoxWords(_te, 'అయింది', 'Done'),
        'grey' => askodoxWords(_te, 'మూసేశాం', 'Closed'),
        _ => askodoxWords(_te, 'చేయాలి', 'To do'),
      };

  Widget _item(Map<String, Object?> i) {
    final open = i['status'] == 'open' || i['status'] == 'going';
    final place = '${i['place']}';
    final red = i['red'] == true;
    final where = place.startsWith('cam') || const ['counter', 'unload', 'shop', 'queue'].contains(place) ? '' : ' · $place';
    final how = switch ('${i['done_how']}') {
      'camera' => askodoxWords(_te, 'కెమెరా చూసి అయింది పెట్టింది', 'the camera saw it done'),
      'hand' => _te ? 'అయింది' : 'done',
      'time' => askodoxWords(_te, 'కెమెరా మళ్లీ చూడలేదు, మూసేశాం', 'the camera did not see it again, closed'),
      'gone' => askodoxWords(_te, 'రెండుసార్లు కెమెరాలో లేదు, మూసేశాం', 'not seen in two checks, so closed'),
      'not' => askodoxWords(_te, 'కాదు అన్నారు', 'someone said no'),
      _ => i['status'] == 'going' ? (askodoxWords(_te, 'వెళ్తున్నారు', 'someone is going')) : (askodoxWords(_te, 'చేయాలి', 'to do')),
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
        Row(children: [
          Container(
              key: ValueKey('askodoxJobsLevel-${i['id']}-${i['level'] ?? 'orange'}'),
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(color: _levelColor('${i['level']}'), shape: BoxShape.circle)),
          Text(_levelWord('${i['level']}'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _levelColor('${i['level']}'))),
        ]),
        Text('${_te ? i['te'] : askodoxInWords(i['en'])}$where',
            style: TextStyle(fontWeight: FontWeight.w600, color: open ? AskodoxLook.warnText : AskodoxLook.text)),
        if (open && i['passed'] == true)
          _muted(askodoxWords(_te, 'చివరి కెమెరా చూపులో కూడా అలాగే ఉంది, అందుకే ముందుకు పంపాను.', 'Still like this at the last camera check, so it was passed on.')),
        _muted('${_time(i['opened_at'])} · $how'
            '${_view['boss'] == true && '${_te ? i['to_te'] : askodoxInWords(i['to_en'])}'.isNotEmpty ? ' · ${_te ? i['to_te'] : askodoxInWords(i['to_en'])}' : ''}'
            '${(int.tryParse('${i['cams']}') ?? 0) > 1 ? ' · ${i['cams']} ${_te ? 'కెమెరాలు' : askodoxWordsFor('cameras')}' : ''}'),
        if (open) _muted(_jobDo('${i['job']}')),
        if (open && i['kind'] == 'smoke')
          _muted(askodoxWords(_te, 'నిజమైన మంట అయితే 101 కి కాల్ చేయండి. ఇది ఫైర్ అలారం కాదు.', 'For a real fire call 101. This is not a fire alarm.')),
        if (open && '${i['after_te'] ?? ''}'.isNotEmpty) _muted('${_te ? i['after_te'] : askodoxInWords(i['after_en'])}'),
        if (open && i['camera_clears'] == true && !red)
          _teach(_muted(askodoxWords(_te, 'ఏమీ నొక్కక్కర్లేదు, కెమెరానే చూసి అయింది పెడుతుంది.', 'No need to tap: the camera marks it done.'))),
        if (open)
          Wrap(spacing: 8, children: [
            if (i['status'] == 'open')
              OutlinedButton(
                  key: ValueKey('askodoxJobsGoing-${i['id']}'),
                  onPressed: _busy ? null : () => _act(() => _repo.cameraJobsMark(widget.businessId, '${i['id']}', 'going')),
                  child: Text(askodoxWords(_te, 'వెళ్తున్నా', 'On my way'))),
            FilledButton(
                key: ValueKey('askodoxJobsDone-${i['id']}'),
                onPressed: _busy ? null : () => _act(() => _repo.cameraJobsMark(widget.businessId, '${i['id']}', 'done')),
                child: Text(askodoxWords(_te, 'అయింది', 'Done'))),
            // a boss can change the check: its own switches below (night times, or off until turned on again)
            if (red && _view['boss'] == true && _view['checks'] is Map)
              OutlinedButton(
                  key: ValueKey('askodoxJobsRedEdit-${i['id']}'),
                  onPressed: () {
                    final at = _checksKey.currentContext;
                    if (at != null) unawaited(Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 300)));
                  },
                  child: Text(askodoxWords(_te, 'ఈ చెక్ మార్చు', 'Change this check'))),
            if (red)
              OutlinedButton(
                  key: ValueKey('askodoxJobsRedNo-${i['id']}'),
                  onPressed: _busy ? null : () => _act(() => _repo.cameraJobsRed(widget.businessId, '${i['id']}', 'no')),
                  child: Text(askodoxWords(_te, 'కెమెరా తప్పు చూసింది', 'The camera was wrong'))),
          ]),
        if (open && red)
          _muted(askodoxWords(_te, 'తప్పు అని చెప్తే ఈ చెక్ ఒక గంట ఆగుతుంది.', 'If it was wrong, this check rests for an hour.')),
      ]),
    );
  }

  String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(bool opening) async {
    final got = await showTimePicker(context: context, initialTime: opening ? _open : _close);
    if (got == null || !mounted) return;
    setState(() {
      if (opening) {
        _open = got;
      } else {
        _close = got;
      }
    });
  }

  Future<void> _checks(Map<String, Object?> body) => _act(() => _repo.cameraJobsChecks(widget.businessId, body));

  /// Slice 4 (docs/designs/camera-team-more, section 7): smoke / flame, a person at night, a long line.
  Widget _checksCard() {
    final c = _map(_view['checks']);
    final dvr = _n(c['dvr']) > 0;
    final smokeOn = c['smoke_on'] != false;
    final nightOn = c['night_watch'] == true;
    final queue = _n(c['queue_people']) == 0 ? 4 : _n(c['queue_people']);
    final lineTitle = Text(askodoxWords(_te, 'కౌంటర్ దగ్గర పెద్ద లైన్', 'A long line at the counter'),
        style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text));
    return _card(key: const Key('askodoxJobsChecks'), [
      _title(askodoxWords(_te, 'కెమెరా చెక్‌లు', 'Camera checks')),
      if (!dvr)
        _muted(askodoxWords(_te, 'ఇవి DVR / IP కెమెరాతోనే పనిచేస్తాయి.', 'These need a DVR / IP camera.')),
      if (!dvr)
        _teach(_muted(askodoxWords(_te, 'ఫోన్ కెమెరా కళ్ళు ఇప్పటికే కౌంటర్, సరుకు, టేబుల్స్, రాత్రి చూస్తాయి.', 'Camera eyes on a phone already watch the counter, goods, tables and the night.'))),
      const SizedBox(height: 8),
      Text(askodoxWords(_te, 'పొగ / మంట', 'Smoke / flame'), style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
      if (smokeOn) ...[
        _teach(_muted(askodoxWords(_te, 'ఒక కెమెరా రెండుసార్లు పొగ / మంట చూస్తేనే షాపులో అందరికీ అలారం. పూజ దీపం, అగరబత్తి, పొయ్యి మంట లెక్కలోకి రావు.', 'Everyone gets an alarm only when a camera sees smoke / flame twice. Puja lamps, incense and stove flames do not count.'))),
        _muted(askodoxWords(_te, 'ఇది ఫైర్ అలారం కాదు.', 'This is not a fire alarm.')),
      ] else
        _muted(askodoxWords(_te, 'వద్దన్నారు.', 'Off.')),
      Align(
        alignment: Alignment.centerLeft,
        child: smokeOn
            ? OutlinedButton(
                key: const Key('askodoxChecksSmokeStop'),
                onPressed: _busy ? null : () => _checks({'smoke': 'off'}),
                child: Text(askodoxWords(_te, 'ఆఫ్ చేయి', 'Turn off')))
            : FilledButton(
                key: const Key('askodoxChecksSmokeYes'),
                onPressed: _busy ? null : () => _checks({'smoke': 'on'}),
                child: Text(askodoxWords(_te, 'ఆన్ చేయి', 'Turn on'))),
      ),
      const SizedBox(height: 10),
      Text(askodoxWords(_te, 'రాత్రి షాపులో మనిషి', 'A person at night'),
          style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
      if (nightOn) ...[
        _muted(_te
            ? 'షాపు మూసిన సమయంలో (${c['close']} నుండి ${c['open']} వరకు) గేటు / డోర్ / స్టోర్ రూమ్ కెమెరాలో రెండుసార్లు మనిషి కనిపిస్తే అందరికీ అలారం.'
            : askodoxFill('While the shop is closed ({0} to {1}), a person seen twice on a gate / door / store-room camera rings everyone.', [c['close'], c['open']])),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
              key: const Key('askodoxChecksNightStop'),
              onPressed: _busy ? null : () => _checks({'night': 'off'}),
              child: Text(askodoxWords(_te, 'ఆఫ్ చేయి', 'Turn off'))),
        ),
      ] else ...[
        _muted(askodoxWords(_te, 'షాపు మూసాక లోపల ఎవరూ ఉండరా? ఉండకపోతే టైమ్ చూసి ఆన్ చేయండి. రాత్రి ఎవరైనా ఉంటే (వాచ్‌మెన్) ఇది వద్దు.', 'If nobody stays inside after closing, check the times and turn it on. If someone stays at night (a watchman), leave this off.')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
              key: const Key('askodoxChecksOpen'),
              onPressed: _busy ? null : () => _pick(true),
              child: Text('${askodoxWords(_te, 'తెరిచేది', 'Opens')} ${_hhmm(_open)}')),
          OutlinedButton(
              key: const Key('askodoxChecksClose'),
              onPressed: _busy ? null : () => _pick(false),
              child: Text('${askodoxWords(_te, 'మూసేది', 'Closes')} ${_hhmm(_close)}')),
          FilledButton(
              key: const Key('askodoxChecksNightYes'),
              onPressed: _busy ? null : () => _checks({'night': 'on', 'open': _hhmm(_open), 'close': _hhmm(_close)}),
              child: Text(askodoxWords(_te, 'ఆన్ చేయి', 'Turn on'))),
        ]),
      ],
      if (c['queue_ready'] == true) ...[
        const SizedBox(height: 10),
        lineTitle,
        Row(children: [
          Expanded(
              child: _muted(_te
                  ? 'లైన్‌లో $queue మంది లేదా ఎక్కువ రెండుసార్లు కనిపిస్తే ఇంకో కౌంటర్ తెరవమని బిల్లు పని వాళ్ళకు చెప్తా.'
                  : askodoxFill('When {0} or more people are seen in line twice, I tell the billing people to open another counter.', [queue]))),
          IconButton(
              key: const Key('askodoxChecksQueueLess'),
              tooltip: askodoxWords(_te, 'ఒక్కరు తక్కువ', 'One less'),
              onPressed: _busy || queue <= 2 ? null : () => _checks({'queue_people': queue - 1}),
              icon: const Icon(Icons.remove_circle_outline)),
          IconButton(
              key: const Key('askodoxChecksQueueMore'),
              tooltip: askodoxWords(_te, 'ఒక్కరు ఎక్కువ', 'One more'),
              onPressed: _busy || queue >= 20 ? null : () => _checks({'queue_people': queue + 1}),
              icon: const Icon(Icons.add_circle_outline)),
        ]),
      ] else
        // nothing to switch here: the name and its reason go together
        _teach(Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            lineTitle,
            _muted(askodoxWords(_te, 'రెండు లేదా ఎక్కువ కౌంటర్ కెమెరాలు ఉంటేనే (ఇంకో కౌంటర్ తెరవడానికి).', 'Only with two or more counter cameras (so there is another counter to open).')),
          ]),
        )),
    ]);
  }

  Future<void> _gatePhoto() async {
    if (_gateBusy) return;
    setState(() {
      _gateBusy = true;
      _gateNote = '';
    });
    try {
      final safe = await ref.read(askodoxGatePhotoProvider)();
      if (safe == null) {
        _gateNote = askodoxWords(_te, 'ఫోటో పంపలేదు (ముఖాలు మసకబార్చలేకపోయాను లేదా ఫోటో తీయలేదు).', 'Nothing sent (no photo, or faces could not be blurred).');
      } else {
        _gate = await _repo.cameraJobsGate(widget.businessId, base64Encode(safe));
      }
    } on AskodoxPosException catch (e) {
      _gateNote = e.code == 'AI_CREDITS_LOW'
          ? (askodoxWords(_te, 'AI క్రెడిట్స్ తక్కువ.', 'AI Credits low.'))
          : (askodoxWords(_te, 'చెక్ చేయలేకపోయాను.', 'Could not check.'));
    } catch (_) {
      _gateNote = askodoxWords(_te, 'నెట్ సమస్య', 'Network problem');
    }
    if (mounted) setState(() => _gateBusy = false);
  }

  Future<void> _gateAnswer(String answer) async {
    final token = '${_gate['token'] ?? ''}';
    if (token.isEmpty) return;
    try {
      await _repo.cameraJobsGateAnswer(widget.businessId, token, answer);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _gate = const {};
        _gateNote = askodoxWords(_te, 'సరే, లెక్కలో వేశాను.', 'Noted.');
      });
    }
  }

  /// Slice 5 (boards 21, 29): the guard's gate check. Never "thief", never stops anyone; only day counts are kept.
  Widget _gateCard() {
    final result = '${_gate['result'] ?? ''}';
    return _card(key: const Key('askodoxJobsGate'), [
      _title(askodoxWords(_te, 'గేటు చెక్', 'Gate check')),
      _teach(_muted(askodoxWords(_te, 'బండి, బిల్లు రెండూ కనిపించేలా ఒక ఫోటో.', 'One photo with the cart and the bill.'))),
      _muted(askodoxWords(_te, 'ముఖాలు ఈ ఫోన్‌లోనే మసకబారుతాయి, ఫోటో ఉంచం. ఇది ఎవరినీ అడ్డుకోదు; గేటు దగ్గర "బిల్లు చూపించండి" బోర్డు పెట్టండి.', 'Faces are blurred on this phone and the photo is not kept. It never stops anyone; keep a "please show your bill" notice at the gate.')),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
            key: const Key('askodoxJobsGatePhoto'),
            onPressed: _gateBusy ? null : _gatePhoto,
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(askodoxWords(_te, 'బండి + బిల్లు ఫోటో', 'Cart + bill photo'))),
      ),
      if (_gateNote.isNotEmpty) _muted(_gateNote),
      if (result.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('${_te ? _gate['te'] : askodoxInWords(_gate['en'])}',
              key: ValueKey('askodoxJobsGateResult-$result'),
              style: TextStyle(
                  fontWeight: FontWeight.w700, color: result == 'different' ? AskodoxLook.warnText : AskodoxLook.text)),
        ),
        if (result != 'unclear')
          Wrap(spacing: 8, children: [
            OutlinedButton(
                key: const Key('askodoxJobsGateFine'),
                onPressed: () => _gateAnswer('fine'),
                child: Text(askodoxWords(_te, 'సరే, సరిగానే ఉంది', 'Fine, it is right'))),
            OutlinedButton(
                key: const Key('askodoxJobsGateDiff'),
                onPressed: () => _gateAnswer('different'),
                child: Text(askodoxWords(_te, 'తేడా ఉంది', 'It is different'))),
          ]),
      ],
    ]);
  }

  /// Slice 6 (board 30): "all my shops" for an owner of many shops / an area manager; the shop needing help first.
  Future<void> _openChain() async {
    Map<String, Object?> chain;
    try {
      chain = await _repo.cameraChain();
    } catch (_) {
      if (mounted) setState(() => _note = askodoxWords(_te, 'షాపుల లెక్క తెరవలేకపోయాను.', 'Could not open the shops.'));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AskodoxLook.bg,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (sheet, scroll) => ListView(key: const Key('askodoxJobsChainList'), controller: scroll, padding: const EdgeInsets.all(14), children: [
          _title(askodoxWords(_te, 'నా అన్ని షాపులు, ఈ రోజు', 'All my shops, today')),
          Text('${_te ? chain['help_te'] : askodoxInWords(chain['help_en'])}',
              style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.warnText)),
          for (final part in const ['mine', 'watched'])
            if (_list(chain[part]).isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(part == 'mine' ? (askodoxWords(_te, 'నా షాపులు', 'My shops')) : (askodoxWords(_te, 'నేను చూసే షాపులు', 'Shops I watch')),
                  style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
              for (final r in _list(chain[part]))
                ListTile(
                  key: ValueKey('askodoxJobsChain-${r['id']}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text('${r['name']}', style: TextStyle(color: AskodoxLook.text)),
                  subtitle: _muted(_te
                      ? 'ఎర్ర అలారం ${_n(r['red'])} · తెరిచి ${_n(r['open'])} · కెమెరా చూసి ${_n(r['camera'])}'
                          ' · చేత్తో ${_n(r['hand'])}${r['avg_fix_min'] == null ? '' : ' · సగటు ${_n(r['avg_fix_min'])} ని.'}'
                          ' · బిల్లులు ${_n(r['bills'])}'
                      : askodoxFill('Red alerts {0} · open {1} · seen done {2} · done by hand {3}{4} · bills {5}', [_n(r['red']), _n(r['open']), _n(r['camera']), _n(r['hand']), r['avg_fix_min'] == null ? '' : askodoxFill(' · avg {0} min', [_n(r['avg_fix_min'])]), _n(r['bills'])])),
                  trailing: Icon(Icons.chevron_right, color: AskodoxLook.muted),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    context.push('/pos/${r['id']}/camera-jobs');
                  },
                ),
            ],
        ]),
      ),
    );
  }

  Future<void> _ask() async {
    final q = _whereBox.text.trim();
    if (q.isEmpty || _whereBusy) return;
    setState(() => _whereBusy = true);
    try {
      _where = await _repo.cameraJobsWhere(widget.businessId, q);
    } catch (_) {
      _where = {'error': true};
    }
    if (mounted) setState(() => _whereBusy = false);
  }

  /// Slice 5 (board 29): "where is X?" for anyone in the shop; no AI, stock + the camera racks with that word.
  Widget _whereCard() {
    final found = _list(_where['found']);
    return _card(key: const Key('askodoxJobsWhere'), [
      _title(askodoxWords(_te, 'సరుకు ఎక్కడ?', 'Where is it?')),
      _teach(_muted(askodoxWords(_te, 'సరుకు పేరు రాయండి లేదా కీబోర్డ్ మైక్‌తో చెప్పండి. స్టాక్, ఏ కెమెరా ర్యాక్‌లో ఉందో చెప్తా.', 'Type the item, or say it with the keyboard mic. I will tell you the stock and which camera rack has it.')), ask: !_teamShown),
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('askodoxJobsWhereBox'),
            controller: _whereBox,
            maxLength: 60,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _ask(),
            decoration: InputDecoration(
                counterText: '', isDense: true, hintText: askodoxWords(_te, 'ఉదా: సన్‌ఫ్లవర్ ఆయిల్', 'e.g. sunflower oil')),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
            key: const Key('askodoxJobsWhereAsk'),
            onPressed: _whereBusy ? null : _ask,
            child: Text(askodoxWords(_te, 'అడుగు', 'Ask'))),
      ]),
      if (_where['error'] == true)
        _muted(askodoxWords(_te, 'అడగలేకపోయాను. నెట్ చూడండి.', 'Could not ask. Check the internet.'))
      else if (_where.isNotEmpty && found.isEmpty)
        _muted('${_te ? _where['none_te'] : askodoxInWords(_where['none_en'])}')
      else
        for (final f in found)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${_te ? f['te'] : askodoxInWords(f['en'])}', style: TextStyle(color: AskodoxLook.text)),
          ),
    ]);
  }

  Widget _workCard() {
    final items = _list(_view['items']);
    final t = _view['totals'] is Map ? _view['totals'] as Map : const {};
    final boss = _view['boss'] == true;
    final mine = _strs(_view['my_jobs']);
    return _card(key: const Key('askodoxJobsWork'), [
      _title(boss ? (askodoxWords(_te, 'ఈ రోజు కెమెరా పనులు', 'Today\'s camera work')) : (askodoxWords(_te, 'నా పనులు', 'My work'))),
      if (!boss)
        _muted(mine.isEmpty
            ? (askodoxWords(_te, 'మీకు ఇంకా కెమెరా పని ఇవ్వలేదు.', 'No camera job is given to you yet.'))
            : '${askodoxWords(_te, 'నా పనులు', 'My jobs')}: ${mine.map(_jobName).join(', ')}'),
      _muted(_te
          ? 'షాప్ మొత్తం ఈ రోజు: ${askodoxHowMany(t['made'] ?? 0, 'పని', 'పనులు')}, కెమెరా చూసి ${t['camera'] ?? 0}, చేత్తో ${t['hand'] ?? 0}, ఇంకా ${t['open'] ?? 0}'
          : askodoxFill('Whole shop today: {0} jobs, {1} seen done by the camera, {2} by hand, {3} open', [t['made'] ?? 0, t['camera'] ?? 0, t['hand'] ?? 0, t['open'] ?? 0])),
      if ((int.tryParse('${t['passed']}') ?? 0) > 0 || t['avg_fix_min'] != null)
        _muted([
          if ((int.tryParse('${t['passed']}') ?? 0) > 0)
            _te ? '${askodoxHowMany(t['passed'], 'పని', 'పనులు')} ముందుకు పంపాల్సి వచ్చింది' : askodoxFill('{0} jobs had to be passed on', [t['passed']]),
          if (t['avg_fix_min'] != null)
            _te ? 'పూర్తికి సుమారు ${t['avg_fix_min']} నిమిషాలు' : askodoxFill('about {0} minutes to finish', [t['avg_fix_min']]),
        ].join(' · ')),
      if (items.isEmpty) _muted(askodoxWords(_te, 'ఇప్పుడు ఏ పనీ లేదు.', 'Nothing to do right now.')),
      for (final i in items) _item(i),
      if (boss && _view['on'] != true)
        _muted(askodoxWords(_te, 'పనులు ఇంకా ఎవరికీ పంపడం లేదు.', 'Work is not sent to anyone yet.')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final boss = _view['boss'] == true;
    final body = <Widget>[
      if (_note.isNotEmpty) _card([Text(_note, style: TextStyle(color: AskodoxLook.warnText))], color: AskodoxLook.warnBg),
      if (_view.isNotEmpty) ...[
        if (boss && _view['chain_ok'] == true)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
                key: const Key('askodoxJobsChain'),
                onPressed: _openChain,
                icon: const Icon(Icons.storefront_outlined),
                label: Text(askodoxWords(_te, 'నా అన్ని షాపులు', 'All my shops'))),
          ),
        if (_teamShown) _teamCard(),
        if (boss) _assignCard(),
        _workCard(),
        if (_view['gate_ok'] == true) _gateCard(),
        _whereCard(),
        if (boss && _view['checks'] is Map) KeyedSubtree(key: _checksKey, child: _checksCard()),
        if (boss && _view['on'] == true) _nightCard(),
        if (boss) _needsCard(),
        _muted(askodoxWords(_te, 'కెమెరా ఎవరి ముఖమూ గుర్తు పట్టదు. పనిలో చోటు, పని పేరు మాత్రమే; ఎవరు నొక్కారో దాచం.', 'The camera never recognises a face. Work names a place and a job only; who tapped is not kept.')),
      ],
    ];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(_te, 'కెమెరా పనులు', 'Camera jobs'))),
      body: _loading
          ? const AskodoxPageLoading()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(14), children: body),
            ),
    );
  }
}
