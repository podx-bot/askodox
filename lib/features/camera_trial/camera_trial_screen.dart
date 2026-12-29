import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../camera_eyes/eyes_fill.dart';
import '../camera_eyes/eyes_store.dart';
import '../camera_eyes/eyes_sync.dart';
import '../pos/data/pos_repository.dart';
import 'camera_trial_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';

/// Camera trial page (boards 32-37, owner 2026-12-18): ask the shop's yes first, watch 2-3 days with the cameras the
/// shop already has (this phone's camera is enough), then one report with graphs, findings and an estimate; the owner
/// says yes to a plan (setup plan follows), no (everything seen in the trial is deleted) or stop. No face is ever
/// matched to a person. Owner or manager only.
class AskodoxCameraTrialScreen extends ConsumerStatefulWidget {
  const AskodoxCameraTrialScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCameraTrialScreen> createState() => _AskodoxCameraTrialScreenState();
}

class _AskodoxCameraTrialScreenState extends ConsumerState<AskodoxCameraTrialScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Map<String, Object?> _view = const {};
  Map<String, Object?>? _report;
  Map<String, Map<String, Object?>> _eyesDays = const {};
  Map<String, (String, String)> _names = const {};
  bool _loading = true, _busy = false;
  final Map<int, Future<Uint8List?>> _pics = {};
  String _note = '';

  String get _state => '${_view['state'] ?? 'none'}';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      _view = await _repo.cameraTrial(widget.businessId);
      _note = '';
    } catch (_) {
      _view = const {};
      if (mounted) {
        _note = askodoxWords(_te, 'ట్రయల్ తెరవలేకపోయాను (ఓనర్ / మేనేజర్ మాత్రమే). నెట్ చూడండి.', 'Could not open the trial (owner / manager only). Check the internet.');
      }
    }
    _report = null;
    if (_view.isNotEmpty && _state != 'none') {
      try {
        _report = await _repo.cameraTrialReport(widget.businessId);
      } catch (_) {
        // the progress card still shows
      }
    }
    await _eyes();
    if (mounted) setState(() => _loading = false);
  }

  /// The phone camera's day boxes for the trial days (only on a phone that holds the camera eyes key).
  Future<void> _eyes() async {
    final days = [
      for (final d in (_report?['numbers'] is List ? _report!['numbers'] as List : const []))
        if (d is Map) '${d['day']}'
    ];
    if (days.isEmpty) return;
    try {
      final key = '${(await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId))['key'] ?? ''}';
      if (key.isEmpty) return;
      await AskodoxEyesBookStore.sync(_repo, widget.businessId, key);
      final book = await AskodoxEyesBookStore.load(widget.businessId);
      _eyesDays = {for (final d in days) if (book.reports[d] != null) d: book.reports[d]!};
      final plan = await _repo.eyesPlan(widget.businessId);
      _names = {
        for (final p in (plan['places'] is List ? plan['places'] as List : const []))
          if (p is Map) '${p['key']}': ('${p['te'] ?? p['key']}', '${p['en'] ?? p['key']}')
      };
    } catch (_) {
      // the server numbers still show
    }
  }

  Future<void> _act(Future<Map<String, Object?>> Function() call, {bool forgetCheck = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = '';
    });
    try {
      final out = await call();
      if (forgetCheck && out['forget_eyes'] == true) {
        // the trial's camera phone was deleted on the server: this phone's key and book go too
        await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, null);
        await askodoxEyesWrite(askodoxEyesBookPrefs, widget.businessId, null);
        AskodoxEyesBookStore.drop(widget.businessId);
      }
      await _load();
    } catch (_) {
      if (mounted) setState(() => _note = askodoxWords(_te, 'చేయలేకపోయాను. నెట్ చూడండి.', 'Could not do it. Check the internet.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<bool> _sure(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(askodoxWords(_te, 'వద్దు', 'Cancel'))),
            FilledButton(
                key: const Key('askodoxTrialSure'),
                onPressed: () => Navigator.pop(c, true),
                child: Text(askodoxWords(_te, 'ముగించి తీసేయి', 'End and delete'))),
          ],
        ),
      ) ==
      true;

  Future<void> _consent() =>
      _act(() => _repo.cameraTrialConsent(widget.businessId, '${_view['consent_version'] ?? ''}', pictures: true));

  Future<void> _answer(String answer, {int plan = 0}) async {
    if (answer != 'yes') {
      final ok = await _sure(askodoxWords(_te, 'ట్రయల్‌లో కెమెరాలు చూసినవి, ట్రయల్ కోసం చేర్చిన కెమెరాలు తొలగిస్తాం. చిన్న సంఖ్యల సారాంశం మాత్రమే మీకు ఉంటుంది.', 'What the cameras saw in the trial, and cameras added for it, will be deleted. Only a small numbers summary stays with you.'));
      if (!ok) return;
    }
    await _act(() => _repo.cameraTrialAnswer(widget.businessId, answer, plan: plan), forgetCheck: true);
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

  Widget _line(String t, {IconData icon = Icons.check_circle_outline, Color? color}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color ?? AskodoxLook.good),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: TextStyle(color: AskodoxLook.text))),
        ]),
      );

  Widget _muted(String t) =>
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: TextStyle(color: AskodoxLook.muted)));

  Map<String, Object?> get _kit => _view['kit'] is Map ? Map<String, Object?>.from(_view['kit'] as Map) : const {};

  List<Map<String, Object?>> _list(Object? v) =>
      [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, Object?>.from(x)];

  String _txt(Map<String, Object?> m) => '${_te ? (m['te'] ?? m['en']) : (m['en'] ?? m['te'])}';

  Widget _plans({required bool pick}) {
    final plans = _list(_report?['estimate'] ?? _view['estimate']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final p in plans)
        Container(
          key: ValueKey('askodoxTrialPlan-${p['n']}'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: AskodoxLook.cardB,
              border: Border.all(color: AskodoxLook.line),
              borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${askodoxTrialPlanName('${p['key']}', te: _te)}: ${p['cameras']} ${_te ? 'కెమెరాలు' : askodoxWordsFor('cameras')}'
                '${(int.tryParse('${p['buy']}') ?? 0) > 0 ? (_te ? ' (${p['buy']} కొత్తవి)' : askodoxFill(' ({0} new)', [p['buy']])) : ''}',
                style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
            _muted(askodoxTrialMoney(p, te: _te)),
            _muted(_te ? 'సెటప్: సుమారు ${askodoxHowMany(p['setup_days'], 'రోజు', 'రోజులు')}' : askodoxFill('Setup: about {0} days', [p['setup_days']])),
            if (pick)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: ValueKey('askodoxTrialYes-${p['n']}'),
                  onPressed: _busy ? null : () => _answer('yes', plan: int.tryParse('${p['n']}') ?? 1),
                  child: Text(askodoxWords(_te, 'ఇది కావాలి', 'I want this')),
                ),
              ),
          ]),
        ),
    ]);
  }

  Widget _consentCard() {
    final kit = _kit;
    final days = kit['days'] ?? 3;
    return _card(key: const Key('askodoxTrialConsent'), [
      _title(_te ? '$days రోజుల కెమెరా చూపు (ఉచితం)' : askodoxFill('{0}-day camera trial (free)', [days])),
      _muted(_te
          ? 'మీ దగ్గర ఉన్న కెమెరాలు / ఈ ఫోన్ కెమెరాతో ${askodoxHowMany(days, 'రోజు', 'రోజులు')} చూసి, బొమ్మలు, గ్రాఫ్‌లతో ఒక రిపోర్ట్ ఇస్తాం. చూసేది: ${kit['focus_te'] ?? ''}'
          : askodoxFill("For {0} days we watch with your cameras / this phone's camera and give one report with graphs. We look at: {1}", [days, kit['focus_en'] ?? ''])),
      _line(askodoxWords(_te, 'ఎవరి ముఖమూ గుర్తు పట్టం. మనుషులను లెక్కపెడతాం, పేర్లు కాదు.', 'No face is ever recognised. We count people, never names.')),
      _line(askodoxWords(_te, 'DVR / CCTV ని చదువుతాం మాత్రమే. ఏ సెట్టింగ్ మార్చం.', 'We only read your DVR / CCTV. No setting is changed.')),
      _line(askodoxWords(_te, 'రద్దీ / ఖాళీ ర్యాక్ సమయాల చిన్న ఫోటోలు 8 వరకు మాత్రమే ఉంచుతాం. ముఖాలు, రాతలు ముందే ఈ ఫోన్‌లో మసకబారుస్తాం (అరుదుగా ఒకటి తప్పిపోవచ్చు). మీరు, మేనేజర్లు మాత్రమే చూస్తారు. 30 రోజులకు తొలగిస్తాం.', 'Only up to 8 small pictures of busy or empty-rack moments are kept. Faces and writing are blurred on the phone first (it can rarely miss one). Only you and managers see them. Deleted after 30 days.')),
      _line(askodoxWords(_te, 'ట్రయల్ సమయంలో అలర్ట్‌లు రావు. చివర్లో ఒకే రిపోర్ట్.', 'No alerts during the trial. One report at the end.')),
      _line(askodoxWords(_te, 'మీ స్టాఫ్‌కు "కెమెరా చూస్తోంది" అని చెప్పండి.', 'Tell your staff that the camera is watching.'),
          icon: Icons.campaign_outlined, color: AskodoxLook.warnStrong),
      if (_view['private_rooms'] == true)
        _line(askodoxWords(_te, 'ట్రయల్ / బట్టలు మార్చే గదిలో కెమెరా పెట్టవద్దు.', 'Never point a camera into a trial / changing room.'),
            icon: Icons.block, color: AskodoxLook.warnStrong),
      _line(askodoxWords(_te, 'వద్దంటే ట్రయల్‌లో చూసినవన్నీ తొలగిస్తాం.', 'If you do not want it, everything seen in the trial is deleted.')),
      const SizedBox(height: 10),
      Text(askodoxWords(_te, 'ఖర్చు అంచనా (ముందుగానే)', 'Cost estimate (up front)'),
          style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
      _plans(pick: false),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(
            key: const Key('askodoxTrialConsentYes'),
            onPressed: _busy ? null : _consent,
            child: Text(askodoxWords(_te, 'అనుమతి ఇస్తున్నా', 'I give permission'))),
        OutlinedButton(
            key: const Key('askodoxTrialNotNow'),
            onPressed: _busy ? null : () => _act(() => _repo.cameraTrialNotNow(widget.businessId)),
            child: Text(askodoxWords(_te, 'ఇప్పుడు కాదు', 'Not now'))),
      ]),
    ]);
  }

  Widget _watchingCard() {
    final joined = _view['joined'] is Map ? _view['joined'] as Map : const {};
    final cams = (int.tryParse('${joined['dvr']}') ?? 0) + (joined['eyes'] == true ? 1 : 0);
    final dayN = int.tryParse('${_view['day_n'] ?? 0}') ?? 0;
    final days = _view['days'] ?? _kit['days'] ?? 3;
    final waiting = '${_view['started_at'] ?? ''}'.isEmpty;
    return _card(key: const Key('askodoxTrialWatching'), [
      _title(askodoxWords(_te, 'కెమెరా చూపు నడుస్తోంది', 'The camera trial is running')),
      _muted(waiting
          ? (askodoxWords(_te, 'మొదటి కెమెరా కలవగానే లెక్క మొదలవుతుంది.', 'The count starts when the first camera joins.'))
          : (_te ? 'రోజు $dayN / $days. కలిసిన కెమెరాలు: $cams' : askodoxFill('Day {0} of {1}. Cameras joined: {2}', [dayN, days, cams]))),
      if (_view['no_camera_yet'] == true)
        _line(askodoxWords(_te, 'ఇంకా ఏ కెమెరా కలవలేదు. ఈ ఫోన్ కెమెరా ఒక్కటి చాలు.', 'No camera has joined yet. This phone\'s camera alone is enough.'),
            icon: Icons.info_outline, color: AskodoxLook.warnStrong),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(
            key: const Key('askodoxTrialEyes'),
            onPressed: () => context.push('/pos/${widget.businessId}/camera-eyes'),
            icon: const Icon(Icons.phone_android),
            label: Text(askodoxWords(_te, 'ఫోన్ కెమెరా', 'Phone camera'))),
        OutlinedButton.icon(
            key: const Key('askodoxTrialDvr'),
            onPressed: () => context.push('/pos/${widget.businessId}/cameras'),
            icon: const Icon(Icons.videocam_outlined),
            label: Text(_te ? 'CCTV / DVR' : 'CCTV / DVR')),
        TextButton(
            key: const Key('askodoxTrialStop'),
            onPressed: _busy ? null : () => _answer('stop'),
            // ends the running trial (owner 2026-12-20: no ఆపు; a running thing ends with ముగించు)
            child: Text(askodoxWords(_te, 'ట్రయల్ ముగించు', 'Stop'))),
      ]),
    ]);
  }

  Widget _bars(List<AskodoxTrialHour> hours) {
    final top = hours.fold<int>(1, (m, h) => [m, h.seen, h.bills].reduce((a, b) => a > b ? a : b));
    Widget bar(int v, Color c) => Row(children: [
          Flexible(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: (v / top).clamp(0.02, 1.0),
              child: Container(height: 8, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4))),
            ),
          ),
          SizedBox(width: 28, child: Text(' $v', style: TextStyle(fontSize: 12, color: AskodoxLook.muted))),
        ]);
    return Column(children: [
      for (final h in hours)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            SizedBox(
                width: 44,
                child: Text(askodoxTrialHourLabel(h.hour), style: TextStyle(fontSize: 12, color: AskodoxLook.text))),
            Expanded(child: Column(children: [bar(h.seen, AskodoxLook.brandViolet), bar(h.bills, AskodoxLook.accent)])),
          ]),
        ),
    ]);
  }

  Widget _reportCards() {
    final r = _report ?? const {};
    final numbers = _list(r['numbers']);
    final finds = _list(r['findings']);
    final finalReport = r['final'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _card(key: const Key('askodoxTrialReport'), [
        _title(finalReport ? (askodoxWords(_te, 'మీ షాప్ రిపోర్ట్', 'Your shop report')) : (askodoxWords(_te, 'ఇప్పటి వరకు', 'So far'))),
        if (finds.isEmpty)
          _muted(askodoxWords(_te, 'ఇంకా చెప్పదగ్గది ఏమీ కనిపించలేదు.', 'Nothing worth telling you has been seen yet.'))
        else
          for (final f in finds) _line(_txt(f), icon: Icons.lightbulb_outline, color: AskodoxLook.warnStrong),
      ]),
      if (r.containsKey('moments_max')) _momentsCard(r),
      for (final d in numbers)
        Builder(builder: (context) {
          final day = '${d['day']}';
          final eyes = _eyesDays[day];
          final hours = askodoxTrialHours(d, eyes);
          final lines = eyes == null ? const <String>[] : askodoxEyesDayLines(eyes, te: _te, names: _names);
          if (hours.isEmpty && lines.isEmpty) return const SizedBox.shrink();
          return _card(key: ValueKey('askodoxTrialDay-$day'), [
            _title(day),
            Row(children: [
              Container(width: 10, height: 10, color: AskodoxLook.brandViolet),
              Text(_te ? ' మనుషులు   ' : ' people   ', style: const TextStyle(fontSize: 12)),
              Container(width: 10, height: 10, color: AskodoxLook.accent),
              Text(_te ? ' బిల్లులు' : ' bills', style: const TextStyle(fontSize: 12)),
            ]),
            _bars(hours),
            for (final l in lines) _muted(l),
          ]);
        }),
      if (finalReport)
        _card(key: const Key('askodoxTrialChoose'), [
          _title(askodoxWords(_te, 'ఏది కావాలి?', 'Which one do you want?')),
          _plans(pick: true),
          const SizedBox(height: 10),
          OutlinedButton(
              key: const Key('askodoxTrialNo'),
              onPressed: _busy ? null : () => _answer('no'),
              child: Text(askodoxWords(_te, 'కాదు, వద్దు', 'No, not now'))),
        ]),
    ]);
  }

  Future<Uint8List?> _pic(int id) => _pics.putIfAbsent(id, () async {
        try {
          final out = await _repo.cameraTrialMomentPicture(widget.businessId, id);
          final bytes = base64Decode('${out['data'] ?? ''}');
          return bytes.isEmpty ? null : bytes;
        } catch (_) {
          return null;
        }
      });

  String _ist(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return '';
    final l = t.toUtc().add(const Duration(hours: 5, minutes: 30));
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final m = l.minute.toString().padLeft(2, '0');
    final ampm = l.hour < 12 ? (askodoxWords(_te, 'ఉదయం', 'AM')) : (askodoxWords(_te, 'సాయంత్రం', 'PM'));
    final day = '${l.day}/${l.month}';
    return _te ? '$day $ampm $h:$m' : '$day $h:$m $ampm';
  }

  /// Slice 1b: the few blurred moment pictures, each with its camera, what was counted and when; tap to enlarge.
  Widget _momentsCard(Map<String, Object?> r) {
    final moments = _list(r['moments']);
    final max = r['moments_max'] ?? 8;
    final none = '${r['moments_none'] ?? ''}';
    final deleteOn = _ist('${r['moments_delete_on'] ?? ''}');
    String why() => switch (none) {
          'kind' => askodoxWords(_te, 'మీ షాప్ రకానికి ఫోటోలు తీయం (ప్రైవసీ కోసం). సంఖ్యలు మాత్రమే.', 'No pictures for this kind of shop (privacy). Numbers only.'),
          'phone_only' => askodoxWords(_te, 'ఈ ఫోన్ కెమెరాతో సంఖ్యలు మాత్రమే. DVR లేదా వేరే ఫోన్ కెమెరా కలిపితే ఫోటోలు వస్తాయి.', 'With this phone\'s camera you get numbers only. Join a DVR or a spare phone camera for pictures.'),
          'counter_only' => askodoxWords(_te, 'కౌంటర్ కెమెరా ఫోటోలు పంపదు.', 'The counter camera never sends pictures.'),
          _ => askodoxWords(_te, 'ఇంకా చూపించదగ్గ సమయం రాలేదు.', 'No moment worth showing yet.'),
        };
    String count(Map<String, Object?> m) {
      final people = m['people'] ?? 0;
      return switch ('${m['reason']}') {
        'rack_empty' => _te ? '${m['rack']} ర్యాక్ ఖాళీ' : askodoxFill('{0} rack empty', [m['rack']]),
        'counter_alone' => _te ? '$people మంది, కౌంటర్ దగ్గర ఎవరూ లేరు' : askodoxFill('{0} people, nobody at the counter', [people]),
        _ => _te ? '$people మంది ఒకేసారి' : askodoxFill('{0} people at once', [people]),
      };
    }

    return _card(key: const Key('askodoxTrialMoments'), [
      _title(_te ? 'ఫోటోలు (${moments.length} / $max)' : askodoxFill('Pictures ({0} of {1})', [moments.length, max])),
      _muted(askodoxWords(_te, 'ముఖాలు, రాతలు మసకబారుస్తాం. మీరు, మేనేజర్లు మాత్రమే చూస్తారు.', 'Faces and writing are blurred. Only you and managers see them.')),
      if (moments.isEmpty) _line(why(), icon: Icons.info_outline, color: AskodoxLook.accentText),
      for (final m in moments)
        Padding(
          key: ValueKey('askodoxTrialMoment-${m['id']}'),
          padding: const EdgeInsets.only(top: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FutureBuilder<Uint8List?>(
              future: _pic((m['id'] as num?)?.toInt() ?? 0),
              builder: (context, snap) {
                final bytes = snap.data;
                final box = SizedBox(
                  width: 96,
                  height: 72,
                  child: bytes == null
                      ? Container(
                          color: AskodoxLook.muted.withValues(alpha: 0.15),
                          child: Icon(snap.connectionState == ConnectionState.done ? Icons.image_not_supported : Icons.image,
                              color: AskodoxLook.muted))
                      : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
                );
                return InkWell(
                  onTap: bytes == null
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => Dialog(
                              child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)))),
                  child: ClipRRect(borderRadius: BorderRadius.circular(8), child: box),
                );
              },
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${m['camera'] ?? ''} · ${count(m)}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text)),
                Text(_txt(m), style: TextStyle(color: AskodoxLook.text)),
                Text(_ist('${m['at'] ?? ''}'), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
              ]),
            ),
          ]),
        ),
      if (moments.isNotEmpty && deleteOn.isNotEmpty)
        _muted(_te ? 'ఈ ఫోటోలు $deleteOn న తొలగిస్తాం. వద్దంటే ఇప్పుడే.' : askodoxFill('These pictures are deleted on {0}, or now if you say no.', [deleteOn])),
    ]);
  }

  Widget _setupCard() {
    final s = _report?['setup'] is Map ? Map<String, Object?>.from(_report!['setup'] as Map) : const <String, Object?>{};
    final steps = _list(s['steps']);
    return _card(key: const Key('askodoxTrialSetup'), color: AskodoxLook.tealTint, [
      _title(_te ? 'మీ సెటప్ ప్లాన్ (సుమారు ${askodoxHowMany(s['days'] ?? '', 'రోజు', 'రోజులు')})' : askodoxFill('Your setup plan (about {0} days)', [s['days'] ?? ''])),
      if (s['have'] is Map) _muted('${askodoxWords(_te, 'ఉన్నవి', 'You have')}: ${_txt(Map<String, Object?>.from(s['have'] as Map))}'),
      if ((int.tryParse('${s['buy'] ?? 0}') ?? 0) > 0)
        _muted(_te ? 'కొనాల్సినవి: ${s['buy']} కెమెరాలు' : askodoxFill('To buy: {0} cameras', [s['buy']])),
      for (final st in steps)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            SizedBox(
                width: 54,
                child: Text('${askodoxWords(_te, 'రోజు', 'Day')} ${st['day']}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: AskodoxLook.text))),
            Expanded(child: Text(_txt(st), style: TextStyle(color: AskodoxLook.text))),
            if (askodoxTrialStepRoute(widget.businessId, '${st['page'] ?? ''}') case final route?)
              IconButton(
                  tooltip: askodoxWords(_te, 'తెరువు', 'Open'),
                  onPressed: () => context.push(route),
                  icon: const Icon(Icons.chevron_right)),
          ]),
        ),
      for (final n in _list(s['notes'])) _line(_txt(n), icon: Icons.info_outline, color: AskodoxLook.accentText),
      if (s['flow'] is Map) _muted(_txt(Map<String, Object?>.from(s['flow'] as Map))),
    ]);
  }

  Widget _endedCard() {
    final s = _report?['summary'] is Map ? Map<String, Object?>.from(_report!['summary'] as Map) : const <String, Object?>{};
    final why = switch (_state) {
      'no' => askodoxWords(_te, 'మీరు "కాదు" అన్నారు. ట్రయల్ డేటా తొలగించాం.', 'You said no. The trial data was deleted.'),
      'stopped' => askodoxWords(_te, 'మీరు ట్రయల్ ముగించారు. ట్రయల్ డేటా తొలగించాం.', 'The trial was stopped. Its data was deleted.'),
      _ => askodoxWords(_te, '30 రోజులు జవాబు రాలేదు, ట్రయల్ ముగిసింది.', 'No answer for 30 days, so the trial ended.'),
    };
    return _card(key: const Key('askodoxTrialEnded'), [
      _title(askodoxWords(_te, 'కెమెరా ట్రయల్ ముగిసింది', 'The camera trial ended')),
      _muted(why),
      if (s.isNotEmpty)
        _muted(_te
            ? 'మొత్తం బిల్లులు: ${s['bills'] ?? 0}, ఒకేసారి ఎక్కువ మంది: ${s['peak_people'] ?? 0}'
            : askodoxFill('Bills in all: {0}, most people at once: {1}', [s['bills'] ?? 0, s['peak_people'] ?? 0])),
      for (final f in _list(s['findings'])) _line(_txt(f), icon: Icons.lightbulb_outline, color: AskodoxLook.warnStrong),
      const SizedBox(height: 10),
      FilledButton(
          key: const Key('askodoxTrialAgain'),
          onPressed: _busy ? null : _consent,
          child: Text(askodoxWords(_te, 'మళ్ళీ మొదలు పెట్టు (కొత్త అనుమతి)', 'Start again (new permission)'))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final body = <Widget>[
      if (_note.isNotEmpty) _card([Text(_note, style: TextStyle(color: AskodoxLook.warnText))], color: AskodoxLook.warnBg),
      if (_view.isNotEmpty)
        ...switch (_state) {
          'watching' => [_watchingCard(), if (_report != null) _reportCards()],
          'report' => [if (_report != null) _reportCards()],
          'yes' => [_setupCard(), if (_report != null) _reportCards()],
          'no' || 'stopped' || 'expired' => [_endedCard()],
          _ => [_consentCard()],
        },
    ];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(_te, 'కెమెరా', 'Camera'))),
      body: _loading
          ? const AskodoxPageLoading()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(14), children: body),
            ),
    );
  }
}
