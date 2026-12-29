import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/early_access.dart' show askodoxEarlyAccessSoon;
import '../../core/i18n/app_words.dart';
import '../../core/navigation/said_words.dart';
import '../../shared/widgets/teach_card.dart';
import '../business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import '../camera_eyes/eyes_clips.dart';
import '../camera_eyes/eyes_recordings.dart';
import '../camera_eyes/eyes_store.dart';
import '../camera_eyes/eyes_widgets.dart';
import '../camera_live/live_look.dart' show askodoxLiveAiPrefs;
import '../camera_live/live_moments.dart';
import '../camera_live/live_panel.dart' show AskodoxLiveMomentRow, askodoxLiveConsentLine;
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../pos/data/pos_repository.dart';
import '../yield/clip_story.dart';
import '../yield/clip_watch.dart';
import 'camera_one_logic.dart';
import 'camera_stays.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// "అవసరం లేదు" on step 1: folded on this phone.
const askodoxCameraNoLookPrefs = 'askodox.camera.nolook.v1';

/// ONE CAMERA PAGE (owner 2026-12-25: "why so many options? step 1 look and report, step 2 this camera must do this,
/// then the moments"): the only camera button of the shop side. Owner 2026-12-28 ("I understood nothing; the camera is on: tell
/// me what you see, I say yes or no, then I tell you what to watch"): ONE card on top = this phone's live camera, his words on
/// the bar go to it, what it caught stands under it. The camera that stays in the shop (step 1 = the trial, step 2 = its work,
/// CCTV, an old phone) is folded below. Design: docs/designs/one-camera-page, docs/designs/live-camera/one_screen.md.
class AskodoxCameraOneScreen extends ConsumerStatefulWidget {
  const AskodoxCameraOneScreen({super.key, required this.businessId, this.clipDir, this.want = ''});
  final String businessId;

  /// A job already picked (from the video he just recorded): step 2 asks "is this it?" at once.
  final String want;

  /// For tests; the phone's own clip folder otherwise.
  final Directory? clipDir;

  @override
  ConsumerState<AskodoxCameraOneScreen> createState() => _CameraOneState();
}

class _CameraOneState extends ConsumerState<AskodoxCameraOneScreen> {
  static const _pattern = '/pos/:id/camera';
  static const _few = 6, _page = 9;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _id => widget.businessId;
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  bool _loading = true, _boss = false, _noNet = false, _noLook = false, _all = false, _busy = false;
  Map<String, Object?> _plan = const {}, _trial = const {};
  AskodoxEyesPhone _phone = const AskodoxEyesPhone();
  bool _paired = false;
  Directory? _dir;
  List<AskodoxEyesClip> _clips = const [];
  List<AskodoxClipRecord> _videos = const [];
  int _shown = _page;

  /// Moments: only the work he asked for, or every movement.
  bool _every = false;
  bool _wanted = false;

  /// The camera that stays in the shop: open when he came for its work or its report waits.
  bool _fold = false, _folded = false;
  String _consent = '';
  List<AskodoxLiveMoment> _caught = const [];
  int _shownCaught = _few;

  AskodoxCameraJob? _job;
  bool _where = false;
  List<AskodoxCameraJob> _near = const [];
  String _note = '';

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.takeAsks(_pattern, _said);
    unawaited(_load());
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseAsks(_pattern, _said);
    super.dispose();
  }

  Future<void> _load() async {
    var boss = false, noNet = false;
    try {
      _plan = await _repo.eyesPlan(_id);
      boss = true;
    } on AskodoxPosException catch (e) {
      noNet = e.kind != 'permission' && e.code != 'permission'; // a person without the right = the staff view
    } catch (_) {
      noNet = true;
    }
    if (boss) {
      try {
        _trial = await _repo.cameraTrial(_id);
      } catch (_) {
        _trial = const {};
      }
    }
    _phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, _id));
    _paired = '${(await askodoxEyesRead(askodoxEyesKeyPrefs, _id))['key'] ?? ''}'.isNotEmpty;
    try {
      final prefs = await SharedPreferences.getInstance();
      _noLook = (prefs.getStringList(askodoxCameraNoLookPrefs) ?? const []).contains(_id);
      _videos = askodoxClipList(prefs.getString(askodoxClipPrefs(_id)));
      _consent = prefs.getString(askodoxLiveAiPrefs) ?? '';
    } catch (_) {}
    _caught = await ref.read(askodoxLiveMomentStoreProvider).load(_id, DateTime.now());
    if (mounted) {
      setState(() {
        _boss = boss;
        _noNet = noNet;
        _loading = false;
        if (boss && !_wanted && widget.want.isNotEmpty) {
          _wanted = true;
          _job = askodoxCameraJobs(_plan).where((j) => j.key == widget.want).firstOrNull;
          _fold = _job != null;
        }
        if (!_folded && boss) {
          _folded = true; // once; then as he leaves it
          _fold = _fold || !_liveHere || const {AskodoxCameraLook.watching, AskodoxCameraLook.report}.contains(askodoxCameraLook(_trial['state']));
        }
      });
    }
    // the pictures of another shop's camera phone are never on this page
    if (boss && (_phone.registered || widget.clipDir != null)) await _loadClips();
  }

  Future<void> _loadClips() async {
    try {
      final dir = widget.clipDir ?? await askodoxEyesClipDir();
      final clips = await AskodoxEyesClipStore.list(dir, limit: 200);
      if (mounted) {
        setState(() {
          _dir = dir;
          _clips = clips;
        });
      }
    } catch (_) {}
  }

  Future<void> _open(String route) async {
    await context.push(route);
    if (!mounted) return;
    setState(() {
      _job = null; // back from the setup: the page starts clean
      _where = false;
      _near = const [];
      _all = false;
      _note = '';
    });
    await _load();
  }

  Future<void> _setNoLook(bool off) async {
    setState(() => _noLook = off);
    try {
      final prefs = await SharedPreferences.getInstance();
      final had = (prefs.getStringList(askodoxCameraNoLookPrefs) ?? const []).toSet();
      off ? had.add(_id) : had.remove(_id);
      await prefs.setStringList(askodoxCameraNoLookPrefs, had.toList());
    } catch (_) {}
  }

  // ------------------------------------------------------------------------------------------------ step 2: his words

  /// The bar's words: the live camera takes them and answers there. With the shop's own cameras open they are about those (null = not
  /// a wish for a camera, the page help answers).
  Future<String?> _said(String words) async {
    if (!_boss || _busy) return null;
    if (!_fold && _liveHere) {
      unawaited(_openLive(say: words));
      return '';
    }
    setState(() => _busy = true);
    Map<String, Object?> out;
    try {
      out = await _repo.eyesSay(_id, words);
    } on AskodoxPosException catch (e) {
      out = {'read': false, 'cap': e.code == 'daily_cap'};
    } catch (_) {
      out = const {'read': false};
    }
    if (!mounted) return '';
    if (out['question'] == true) {
      setState(() => _busy = false);
      return null;
    }
    final job = AskodoxCameraJob.from(out['task']);
    setState(() {
      _busy = false;
      _job = job;
      _where = false;
      _near = AskodoxCameraJob.list(out['near']);
      _all = job == null && _near.isEmpty;
      _note = job != null
          ? ''
          : out['read'] == true
              ? askodoxWords(_te, 'ఆ పని కెమెరాతో ఇంకా చేయలేను. దగ్గరగా ఉన్నవి ఇవి:', 'I cannot do that with a camera yet. These come close:')
              : askodoxWords(_te, 'ఇప్పుడు అర్థం చేసుకోలేకపోయాను. కింద ఒకటి నొక్కండి.', 'I could not work that out just now. Tap one below.');
    });
    return job == null ? _note : '${job.name(_te)}. ${askodoxWords(_te, 'ఇదేనా?', 'Is this it?')}';
  }

  void _pick(AskodoxCameraJob j) => setState(() {
        _job = j;
        _where = false;
        _note = '';
      });

  void _yes() {
    final j = _job!;
    if (j.runs == 'eyes') {
      setState(() => _where = true);
    } else {
      unawaited(_open(askodoxCameraJobRoute(_id, j)));
    }
  }

  // ------------------------------------------------------------------------------------------------ what is drawn

  Widget _card({Key? key, required List<Widget> children}) => Card(
        key: key,
        color: AskodoxLook.cardA,
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
            padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      );

  Widget _head(String n, String title) => Row(children: [
        CircleAvatar(
            radius: 16,
            backgroundColor: AskodoxLook.accent,
            child: Text(n, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: AskodoxLook.onAccent))),
        const SizedBox(width: 10),
        Expanded(child: Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text))),
      ]);

  Widget _words(String s) => Padding(
      padding: const EdgeInsets.only(top: 8), child: Text(s, style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text)));

  /// The page's explaining lines share one id; the card on top asks "అర్థమైందా?", without it step 2.
  Widget _teach(Widget child, {bool ask = false}) => AskodoxTeach(id: 'camera-one', te: _te, ask: ask, child: child);

  bool get _liveHere => !askodoxEarlyAccessSoon('/pos/$_id/unload-live');

  Future<void> _openLive({String say = '', String consent = ''}) async {
    if (consent.isNotEmpty) {
      // the sentence stands under the button he taps: his tap is the yes
      try {
        await (await SharedPreferences.getInstance()).setString(askodoxLiveAiPrefs, consent);
      } catch (_) {}
      if (!mounted) return;
    }
    await _open(askodoxSaidRoute('/pos/$_id/unload-live?look=1${say.isEmpty ? '' : '&say=${Uri.encodeQueryComponent(say)}'}'));
  }

  /// This phone's camera, the page's first and biggest thing; under it what it caught.
  Widget _live() => _card(key: const ValueKey('askodoxCameraLive'), children: [
        Text(askodoxWords(_te, 'కెమెరాని షాప్ వైపు పెట్టండి', 'Point the camera at your shop'),
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        _teach(
            _words(askodoxWords(_te, 'ఏం కనిపిస్తుందో నేను చెప్తాను. తర్వాత మీరు చెప్పింది చూస్తాను.',
                'I tell you what I see. Then I watch what you tell me.')),
            ask: true),
        _button('askodoxCameraLookVideo', askodoxWords(_te, 'కెమెరా ఆన్ చెయ్యి', 'Turn the camera on'), () => unawaited(_openLive(consent: 'yes'))),
        if (_consent != 'yes') ...[
          _words(askodoxLiveConsentLine(_te)),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
                key: const ValueKey('askodoxCameraNoAi'),
                onPressed: () => unawaited(_openLive(consent: 'no')),
                child: Text(askodoxWords(_te, 'ఫోటోలు పంపకుండా, కెమెరా మాత్రమే', 'Send no pictures, only the camera'))),
          ),
        ],
        if (_caught.isNotEmpty) ...[
          const Divider(height: 28),
          Text(askodoxWords(_te, 'పట్టుకున్నవి', 'What it caught'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          for (final (i, m) in _caught.take(_shownCaught).indexed)
            AskodoxLiveMomentRow(
                key: ValueKey('askodoxCameraCaught-$i'),
                moment: m,
                te: _te,
                day: !DateUtils.isSameDay(m.at, DateTime.now()),
                picture: ref.read(askodoxLiveMomentStoreProvider).picture),
          if (_caught.length > _shownCaught)
            TextButton(
                key: const ValueKey('askodoxCameraCaughtMore'),
                onPressed: () => setState(() => _shownCaught += 20),
                child: Text(askodoxWords(_te, 'పాతవి చూపించు', 'Show older ones'))),
        ],
      ]);

  /// Everything about a camera that stays in the shop: one row until he wants it.
  Widget _foldRow() => Card(
        color: AskodoxLook.cardA,
        margin: const EdgeInsets.only(bottom: 14),
        child: ListTile(
          key: const ValueKey('askodoxCameraFold'),
          leading: Icon(Icons.camera_outdoor_rounded, color: AskodoxLook.accentText),
          title: Text(askodoxWords(_te, 'CCTV, పాత ఫోన్, రిపోర్ట్', 'CCTV, an old phone, the report'),
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          subtitle: Text(askodoxWords(_te, 'షాప్‌లోనే ఉండి రోజంతా చూసే కెమెరా', 'A camera that stays in the shop and watches all day'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          trailing: Icon(_fold ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, color: AskodoxLook.muted),
          onTap: () => setState(() => _fold = !_fold),
        ),
      );

  Widget _button(String key, String label, VoidCallback tap) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: FilledButton(
            key: ValueKey(key),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent, minimumSize: const Size.fromHeight(52)),
            onPressed: tap,
            child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
      );

  Widget _stepOne() {
    final look = askodoxCameraLook(_trial['state']);
    void trial() => unawaited(_open('/pos/$_id/camera-trial'));
    if (look == AskodoxCameraLook.start && _noLook) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
            key: const ValueKey('askodoxCameraLookAgain'),
            onPressed: () => unawaited(_setNoLook(false)),
            child: Text(askodoxWords(_te, '1. ముందు చూసి రిపోర్ట్ ఇవ్వమను', '1. Look first and give a report'))),
      );
    }
    final day = '${_trial['day_n'] ?? 0}', days = '${_trial['days'] ?? 3}';
    return _card(key: const ValueKey('askodoxCameraStep1'), children: [
      _head('1', askodoxWords(_te, 'కొన్ని రోజులు చూసి రిపోర్ట్', 'Looks for a few days, then gives a report')),
      ...switch (look) {
        AskodoxCameraLook.start => [
            _words(askodoxWords(_te, 'మీ షాప్‌లో ఏం జరుగుతుందో కొన్ని రోజులు చూసి, ఏ కెమెరా ఏ పని చేయగలదో ఒక రిపోర్ట్ ఇస్తాను.',
                'I watch what happens in your shop for a few days and give one report: which camera can do which work.')),
            _button('askodoxCameraLookStart', askodoxWords(_te, 'మొదలుపెట్టు', 'Start'), trial),
            TextButton(
                key: const ValueKey('askodoxCameraLookNo'),
                onPressed: () => unawaited(_setNoLook(true)),
                child: Text(askodoxWords(_te, 'అవసరం లేదు, పని నేనే చెప్తాను', 'Not needed, I will tell you the work'))),
          ],
        AskodoxCameraLook.watching => [
            _words(_te ? 'చూస్తున్నాను: రోజు $day / $days' : askodoxFill('Watching: day {0} of {1}', [day, days])),
            _button('askodoxCameraLookOpen', askodoxWords(_te, 'ఇప్పటి వరకు చూసింది', 'What I saw so far'), trial),
          ],
        AskodoxCameraLook.report => [
            _words(askodoxWords(_te, 'చూడటం అయింది. మీ రిపోర్ట్ సిద్ధం.', 'I have looked. Your report is ready.')),
            _button('askodoxCameraLookOpen', askodoxWords(_te, 'రిపోర్ట్ చూడండి', 'See the report'), trial),
          ],
        AskodoxCameraLook.done => [
            TextButton(
                key: const ValueKey('askodoxCameraLookOpen'),
                onPressed: trial,
                child: Text(askodoxWords(_te, 'చూడటం అయింది ✓ రిపోర్ట్ మళ్ళీ చూడండి', 'Done ✓ See the report again'))),
          ],
      },
    ]);
  }

  Widget _chips(List<AskodoxCameraJob> jobs) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final j in jobs)
          ActionChip(
              key: ValueKey('askodoxCameraJob-${j.key}'),
              label: Text(j.name(_te), style: const TextStyle(fontSize: 15)),
              onPressed: () => _pick(j)),
      ]);

  Widget _fromTile(AskodoxCameraFrom f, IconData icon, String title, String line) => Card(
        margin: const EdgeInsets.only(top: 10),
        color: AskodoxLook.raised,
        child: ListTile(
          key: ValueKey('askodoxCameraFrom-${f.name}'),
          leading: Icon(icon, size: 30, color: AskodoxLook.accentText),
          title: Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          subtitle: Text(line, style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          onTap: () => unawaited(_open(askodoxCameraJobRoute(_id, _job!, f))),
        ),
      );

  Widget _stepTwo() {
    final jobs = askodoxCameraJobs(_plan);
    final j = _job;
    return _card(key: const ValueKey('askodoxCameraStep2'), children: [
      _head('2', askodoxWords(_te, 'కెమెరా ఏ పని చూడాలి?', 'What should the camera watch?')),
      if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
      if (j == null) ...[
        if (_note.isNotEmpty)
          _words(_note)
        else
          _teach(_words(askodoxWords(_te, 'కింద మైక్‌లో మీ మాటల్లో చెప్పండి, లేదా ఒకటి నొక్కండి.', 'Say it in your own words on the mic below, or tap one.')),
              ask: !_liveHere),
        const SizedBox(height: 10),
        _chips(_near.isNotEmpty && !_all ? _near : (_all ? jobs : jobs.take(_few).toList())),
        if (!_all && jobs.length > (_near.isEmpty ? _few : 0))
          TextButton(
              key: const ValueKey('askodoxCameraJobsAll'),
              onPressed: () => setState(() => _all = true),
              child: Text(askodoxWords(_te, 'ఇంకా చూపించు', 'Show more'))),
      ] else if (!_where)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AskodoxEyesAsk(
            key: const ValueKey('askodoxCameraJobAsk'),
            te: _te,
            title: j.name(_te),
            line: switch (j.runs) {
              'hand' => askodoxWords(_te, 'దీనికి కెమెరా పెట్టక్కర్లేదు, మీ ఫోన్‌తో ఫోటో తీస్తే చాలు. ఇదేనా?', 'No fixed camera is needed, a photo from your phone is enough. Is this it?'),
              _ => askodoxWords(_te, 'కెమెరా ఈ పని చూస్తుంది. ఇదేనా?', 'The camera watches this. Is this it?'),
            },
            yes: _yes,
            edit: () => setState(() {
              _job = null;
              _note = askodoxWords(_te, 'ఎలా కావాలో మైక్‌లో చెప్పండి, లేదా ఇంకొకటి నొక్కండి.', 'Say on the mic how you want it, or tap another.');
              _all = _near.isEmpty;
            }),
            no: () => setState(() {
              _job = null;
              _near = const [];
              _all = false;
              _note = '';
            }),
          ),
        )
      else ...[
        _words(_te ? '"${j.te}": ఏ కెమెరాతో చూడాలి?' : askodoxFill('"{0}": which camera?', [j.en])),
        if (_phone.cams.any((c) => c.no == 0 && c.on))
          _words(askodoxWords(_te, 'ఈ ఫోన్ ఇప్పుడు చూసే పనికి బదులు కొత్తది చూస్తుంది; ముందు మీకు చూపించి అడుగుతాను.',
              'This phone will watch the new work instead of what it watches now; I will show you and ask first.')),
        _fromTile(AskodoxCameraFrom.phone, Icons.phone_android_rounded, askodoxWords(_te, 'ఈ ఫోన్', 'This phone'),
            askodoxWords(_te, 'ఈ ఫోన్‌ని అక్కడ ఉంచుతాను', 'I will keep this phone there')),
        _fromTile(AskodoxCameraFrom.oldPhone, Icons.videocam_rounded, askodoxWords(_te, 'పాత ఫోన్', 'An old phone'),
            askodoxWords(_te, 'అదే Wi-Fi లో ఉన్న ఇంకో ఫోన్', 'Another phone on the same Wi-Fi')),
        _fromTile(AskodoxCameraFrom.dvr, Icons.camera_outdoor_rounded, 'CCTV / DVR',
            askodoxWords(_te, 'షాప్‌లో ఉన్న కెమెరాలు', 'The cameras already in the shop')),
        TextButton(
            key: const ValueKey('askodoxCameraIsOld'),
            onPressed: () => unawaited(_open('/pos/$_id/camera-eyes?on=helper')),
            child: Text(askodoxWords(_te, 'నా చేతిలోది ఆ పాత ఫోనే', 'This is that old phone'))),
      ],
    ]);
  }

  Widget _moments() {
    final names = {for (final c in _phone.cams) c.no: c.label(_te)};
    final asked = askodoxMomentsAsked(_clips);
    final show = asked.isEmpty || _every ? _clips : asked;
    Widget pick(String key, bool every, String label) => ChoiceChip(
          key: ValueKey(key),
          showCheckmark: false, // no new icon in a phone patch
          label: Text(label),
          selected: _every == every,
          onSelected: (_) => setState(() {
            _every = every;
            _shown = _page;
          }),
        );
    final elsewhere = !_phone.registered && (_plan['device'] != null || _paired);
    final soon = _words(askodoxWords(_te, 'కెమెరా పని మొదలుపెట్టాక, అక్కడ జరిగినవి చిన్న బొమ్మలుగా ఇక్కడ వస్తాయి.',
        'Once a camera is watching, what happens there comes here as small pictures.'));
    final onlyTells = _clips.isEmpty && !elsewhere && _videos.isEmpty; // nothing in the card but that line
    final card = _card(key: const ValueKey('askodoxCameraMoments'), children: [
      Text(askodoxWords(_te, 'మూమెంట్స్', 'Moments'),
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
      if (_clips.isEmpty)
        elsewhere
            ? _words(askodoxWords(_te, 'మూమెంట్స్ షాప్‌లో చూస్తున్న ఫోన్‌లో ఉంటాయి. ఆ ఫోన్‌లో ఇదే పేజీ తెరవండి.',
                'The moments are on the phone that watches at the shop. Open this same page there.'))
            : onlyTells
                ? soon
                : _teach(soon)
      else ...[
        if (asked.isNotEmpty)
          Wrap(spacing: 8, children: [
            pick('askodoxCameraMomentsAsked', false,
                '${askodoxWords(_te, 'మీరు చెప్పిన పని', 'The work you gave')} (${asked.length})'),
            pick('askodoxCameraMomentsAll', true, askodoxWords(_te, 'అన్ని కదలికలు', 'Every movement')),
          ])
        else if (_phone.cams.any((c) => c.on && c.task.isNotEmpty))
          _words(askodoxWords(_te, 'మీరు చెప్పిన పని ఇంకా కనిపించలేదు. ఇవి కెమెరా చూసిన కదలికలు.',
              'The work you gave has not been seen yet. These are the movements the camera saw.')),
        const SizedBox(height: 10),
        AskodoxMomentGrid(
          clips: show.take(_shown).toList(),
          names: names,
          te: _te,
          picture: (c) async => askodoxMomentPicture(await AskodoxEyesClipStore.frames(_dir!, c), c),
          onOpen: (c) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => AskodoxEyesRecordingsScreen(names: names, clipDir: widget.clipDir, open: c)))),
        ),
        if (show.length > _shown)
          TextButton(
              key: const ValueKey('askodoxCameraMomentsMore'),
              onPressed: () => setState(() => _shown += _page),
              child: Text(askodoxWords(_te, 'పాతవి చూపించు', 'Show older ones'))),
      ],
      ..._videosTaken(),
    ]);
    return onlyTells ? _teach(card) : card;
  }

  /// The videos he recorded himself, with what happened in them.
  Widget _taken() => _card(key: const ValueKey('askodoxCameraVideos'), children: _videosTaken());

  List<Widget> _videosTaken() => [
      for (final v in _videos.take(3))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${askodoxMomentTime(v.at, DateTime.now())} · ${v.story == null ? v.lines(_te).join(' ') : askodoxWords(_te, 'మీరు తీసిన వీడియో', 'Your video')}',
                style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
            if (v.story != null) AskodoxClipStoryView(clip: v.clip, story: v.story!, te: _te),
          ]),
        ),
      ];

  Widget _watching() => Card(
        color: AskodoxLook.tealTint,
        margin: const EdgeInsets.only(bottom: 14),
        child: ListTile(
          key: const ValueKey('askodoxCameraRunning'),
          leading: Icon(Icons.videocam_rounded, color: AskodoxLook.accentText),
          title: Text(
              _phone.registered
                  ? askodoxWords(_te, 'ఈ ఫోన్ షాప్ కెమెరా', 'This phone is the shop camera')
                  : askodoxWords(_te, 'కెమెరా ఈ రోజు చూసింది', 'What the camera saw today'),
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          trailing: Icon(Icons.chevron_right_rounded, color: AskodoxLook.muted),
          onTap: () => unawaited(_open(_phone.registered ? '/pos/$_id/camera-eyes' : '/pos/$_id/camera-eyes?on=owner')),
        ),
      );

  /// A worker: their camera work and the photo page, only what the owner ticked.
  List<Widget> _staff() {
    final tools = ref.watch(askodoxBizHubProvider(_id)).valueOrNull?.$1['tools'];
    bool has(String t) => tools is! List || tools.contains(t);
    return [
      if (has('camerajobs')) _button('askodoxCameraMyJobs', askodoxWords(_te, 'నా కెమెరా పనులు', 'My camera work'), () => unawaited(_open('/pos/$_id/camera-jobs'))),
      if (has('camerawork')) _button('askodoxCameraPhoto', askodoxWords(_te, 'ఫోటో తీసి పని చేయించు', 'Take a photo, it does the work'), () => unawaited(_open('/pos/$_id/camera-work'))),
      if (has('cameraai')) _button('askodoxCameraCount', askodoxWords(_te, 'కెమెరాతో లెక్క పెట్టు', 'Count with the camera'), () => unawaited(_open('/pos/$_id/camera-ai'))),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AskodoxAppBar(title: Text(askodoxWords(_te, 'కెమెరా', 'Camera'))),
        body: _loading
            ? const AskodoxPageLoading()
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(key: const ValueKey('askodoxCameraOne'), padding: const EdgeInsets.all(16), children: [
                  if (_noNet) ...[
                    _words(askodoxWords(_te, 'ఇప్పుడు తెరవలేకపోయాను. నెట్ చూసి మళ్ళీ నొక్కండి.', 'Could not open it just now. Check the internet and try again.')),
                    _button('askodoxCameraRetry', askodoxWords(_te, 'మళ్లీ ప్రయత్నించండి', 'Try again'), () => unawaited(_load())),
                  ] else if (!_boss)
                    ..._staff()
                  else ...[
                    if (_liveHere) _live(),
                    if (_liveHere) _foldRow(),
                    if (_fold) ...[
                      if (_phone.registered || _paired || _plan['device'] != null) _watching(),
                      if (_wanted && _job != null) ...[_stepTwo(), _stepOne()] else ...[_stepOne(), _stepTwo()],
                      _moments(),
                      TextButton(
                          key: const ValueKey('askodoxCameraStays'),
                          onPressed: () => unawaited(showModalBottomSheet<void>(
                              context: context,
                              showDragHandle: true,
                              isScrollControlled: true,
                              builder: (_) => SafeArea(
                                  child: SingleChildScrollView(
                                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), child: AskodoxCameraStays(te: _te))))),
                          child: Text(askodoxWords(_te, 'కెమెరా ఎలా పెట్టాలి?', 'How should the camera be put?'))),
                      TextButton(
                          key: const ValueKey('askodoxCameraWho'),
                          onPressed: () => unawaited(_open('/pos/$_id/camera-jobs')),
                          child: Text(askodoxWords(_te, 'కెమెరా చెప్పిన పనులు ఎవరికి వెళ్ళాలి?', 'Who gets the work the camera finds?'))),
                    ] else if (_videos.isNotEmpty)
                      _taken(),
                  ],
                ]),
              ),
      );
}

extension AskodoxCameraJobName on AskodoxCameraJob {
  String name(bool te) => te ? this.te : askodoxInWords(en);
}

/// The box of small squares: what happened, newest first. A tap plays that moment.
class AskodoxMomentGrid extends StatefulWidget {
  const AskodoxMomentGrid(
      {super.key, required this.clips, required this.names, required this.te, required this.picture, required this.onOpen});
  final List<AskodoxEyesClip> clips;
  final Map<int, String> names;
  final bool te;
  final Future<File?> Function(AskodoxEyesClip) picture;
  final ValueChanged<AskodoxEyesClip> onOpen;

  @override
  State<AskodoxMomentGrid> createState() => _AskodoxMomentGridState();
}

class _AskodoxMomentGridState extends State<AskodoxMomentGrid> {
  final _pictures = <String, Future<File?>>{};

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 5 : 3,
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      childAspectRatio: .8,
      children: [
        for (final c in widget.clips)
          InkWell(
            key: ValueKey('askodoxMoment-${c.cam}-${c.day}-${c.id}'),
            onTap: () => widget.onOpen(c),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ColoredBox(
                    color: AskodoxLook.raised,
                    child: FutureBuilder<File?>(
                      future: _pictures.putIfAbsent('${c.cam}-${c.day}-${c.id}', () => widget.picture(c)),
                      builder: (_, s) => s.data == null
                          ? Icon(Icons.videocam_rounded, color: AskodoxLook.muted)
                          : Image.file(s.data!, fit: BoxFit.cover, cacheWidth: 240,
                              errorBuilder: (_, __, ___) => Icon(Icons.videocam_rounded, color: AskodoxLook.muted)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(askodoxMomentTime(c.start, now),
                  maxLines: 1, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
              Text(askodoxEyesClipLabel(c, widget.te),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            ]),
          ),
      ],
    );
  }
}
