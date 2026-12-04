import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/askodox_hub_icons.dart';
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../../smart_tools/data/phone_meters.dart';
import '../../smart_tools/presentation/sensor_tools_screen.dart' show askodoxMotionSensorsProvider;
import '../data/work_audio.dart';
import '../data/work_mode_store.dart';
import '../data/work_team_repository.dart';
import '../domain/work_mode_plan.dart';
import 'work_scene.dart';
import 'work_team_widgets.dart';
import 'work_test_stage.dart';
import '../../../shared/widgets/icon_tips.dart';

const _ink = Color(0xFF2B1A0B);
const _green = Color(0xFF2B8254);
const _soft = Color(0xFFFFF6E8); // inner-page grey (redesign 2026-11-13)

bool _te(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

String _n(int v) {
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

IconData _jobIcon(String id) => switch (id) {
      'paddy' => Icons.grass_rounded,
      'chilli' => Icons.local_florist_rounded,
      'vegetables' => Icons.eco_rounded,
      'paper' => Icons.newspaper_rounded,
      'delivery' => Icons.local_shipping_rounded,
      'digging' => Icons.construction_rounded,
      'house' => Icons.home_work_rounded,
      'welding' => Icons.local_fire_department_rounded,
      'chicken_shop' => Icons.storefront_rounded,
      'hotel' => Icons.room_service_rounded,
      'milk' => Icons.water_drop_rounded,
      'veg_cart' => Icons.shopping_basket_rounded,
      'cattle' => Icons.pets_rounded,
      'fishing' => Icons.set_meal_rounded,
      _ => Icons.work_rounded,
    };

/// Work Mode: walk, and the chosen job gets done step by step.
/// Opened from the game button beside ASKODOX in the header (`/work`).
class AskodoxWorkModeScreen extends ConsumerWidget {
  const AskodoxWorkModeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxWorkControllerProvider);
    final Widget body;
    if (!state.loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else if (!state.introSeen) {
      body = _Intro(te: te, onStart: () => ref.read(askodoxWorkControllerProvider.notifier).seeIntro());
    } else if (state.job == null) {
      body = _JobPicker(
          te: te, onPick: (id, size) => ref.read(askodoxWorkControllerProvider.notifier).chooseJob(id, size: size));
    } else {
      body = _Today(te: te);
    }
    return Scaffold(
      key: const Key('askodoxWorkModeScreen'),
      backgroundColor: _soft,
      appBar: AppBar(
        backgroundColor: _soft,
        scrolledUnderElevation: 0,
        foregroundColor: _ink,
        elevation: 0,
        title: Text(te ? 'వర్క్ మోడ్' : 'Work Mode', style: const TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(
            key: const Key('askodoxWorkWorkout'),
            tooltip: te ? 'వర్కౌట్' : 'Workout',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.fitness_center_rounded),
            onPressed: () => context.push('/work/workout'),
          ),
          if (state.loaded && state.introSeen)
            IconButton(
              key: const Key('askodoxWorkHowToPlay'),
              tooltip: te ? 'ఎలా ఆడాలి' : 'How to play',
              icon: const Icon(Icons.help_outline_rounded),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (sheet) => SafeArea(
                  child: _Intro(te: te, onStart: () => Navigator.of(sheet).pop()),
                ),
              ),
            ),
          if (state.job != null)
            IconButton(
              key: const Key('askodoxWorkChangeJob'),
              tooltip: te ? 'పని మార్చు' : 'Change job',
              icon: const Icon(Icons.swap_horiz_rounded),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (sheet) => SafeArea(
                  child: SizedBox(
                    height: MediaQuery.of(sheet).size.height * 0.85,
                    child: _JobPicker(
                      te: te,
                      changing: true,
                      onPick: (id, size) {
                        Navigator.of(sheet).pop();
                        ref.read(askodoxWorkControllerProvider.notifier).chooseJob(id, size: size);
                      },
                    ),
                  ),
                ),
              ),
            ),
          const AskodoxHubIcons(current: 'work'),
        ],
      ),
      body: body,
    );
  }
}

// ------------------------------------------------------------------ intro

class _Intro extends StatelessWidget {
  const _Intro({required this.te, required this.onStart});
  final bool te;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final steps = te
        ? const [
            ('పని ఎంచుకోండి', 'పొలం, పేపర్ బాయ్, డెలివరీ, ఇల్లు కట్టడం... మీకు నచ్చిన పని. మీరు ఆడే ఆట చెబితే సరిపడే పని సూచిస్తాం.'),
            ('రోజంతా కదలండి', 'నడక, ఇంటి పని, ఆట, షాపింగ్ — ఫోన్ చేతిలో లేదా జేబులో ఉంటే చాలు. ఫోన్ లెక్కించే ప్రతి అడుగుతో ఆ పని కొంచెం జరుగుతుంది; యాప్ మూసి ఉన్నా లెక్క ఆగదు. 7,000 అడుగులు = ఒక రోజు పూర్తి పని.'),
            ('కలిసి ఆడండి', 'ఇంట్లోవాళ్ళు, స్నేహితులను code తో టీమ్‌లోకి పిలవండి. ఎవరి అడుగులు వాళ్ళ పనివాడిని నడుపుతాయి; సాయంత్రం ఎవరు ఎంత చేశారో ఫలితం కార్డ్‌లో.'),
            ('పని ముందుకు', 'పని అసలు క్రమంలోనే జరుగుతుంది (నారు → నాట్లు → కోత). నిజ జీవితంలో కంటే సగం సమయంలో పూర్తవుతుంది.'),
            ('పంచుకోండి', 'ఈ రోజు ఫలితం కార్డ్‌ని బొమ్మగా మీకు నచ్చిన చోట షేర్ చేయండి. ప్రతి సంఖ్య మీ నిజమైన అడుగుల నుంచే.'),
          ]
        : const [
            ('Pick a job', 'Paddy field, paper boy, delivery, house building... Tell us what you play and we suggest a fitting job.'),
            ('Move through the day', 'Walking, housework, play, shopping — just keep the phone in your hand or pocket. Every step it counts does a little of the job, even while the app is closed. 7,000 steps = one full work day.'),
            ('Play together', 'Invite family or friends to your team with a code. Each person\'s steps move their own worker; the evening result card shows who did how much.'),
            ('Watch it grow', 'The work follows the real order (nursery → transplant → harvest), in half the real time.'),
            ('Share', 'Share today\'s result card as a picture wherever you like. Every number comes from your real steps.'),
          ];
    return ListView(
      key: const Key('askodoxWorkIntro'),
      shrinkWrap: true,
      padding: const EdgeInsets.all(18),
      children: [
        AskodoxWorkSceneView(job: askodoxWorkJobs.first, stageIndex: 2, stageFraction: 0.55, height: 190, te: te),
        const SizedBox(height: 14),
        Text(te ? 'ఎలా ఆడాలి?' : 'How to play',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: _ink)),
        const SizedBox(height: 6),
        Text(
          te
              ? 'ఇక్కడ పాయింట్లు, బహుమతులు, డబ్బు ఏమీ లేవు. మీ నడకే పని — ప్రతి రోజు ఒక లక్ష్యం.'
              : 'There are no points, prizes or money here. Your walk is the work — one goal a day.',
          style: const TextStyle(fontSize: 14, color: Color(0xFF58432F)),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < steps.length; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(16)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: const Color(0xFFDFF3E9),
                child: Text('${i + 1}', style: const TextStyle(color: _green, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(steps[i].$1, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: _ink)),
                  const SizedBox(height: 2),
                  Text(steps[i].$2, style: const TextStyle(fontSize: 13, color: Color(0xFF58432F))),
                ]),
              ),
            ]),
          ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFF9F1DB), borderRadius: BorderRadius.circular(14)),
          child: Text(
            te
                ? 'నడుస్తున్నప్పుడు ఫోన్ జేబులో ఉంచండి; ఆగినప్పుడు మాత్రమే స్క్రీన్ చూడండి. ఆదివారం విశ్రాంతి రోజు. నొప్పి ఉంటే ఆపండి; ఆరోగ్య సమస్యలు ఉంటే డాక్టర్‌ని అడగండి.'
                : 'Keep the phone in your pocket while walking; look at the screen only when you stop. Sunday is a rest day. Stop if anything hurts; ask a doctor if you have a health condition.',
            style: const TextStyle(fontSize: 13, color: Color(0xFF986A1F)),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('askodoxWorkIntroStart'),
          style: FilledButton.styleFrom(
              backgroundColor: _ink, minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
          onPressed: onStart,
          child: Text(te ? 'మొదలు పెడదాం' : 'Let’s start', style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------- job picker

class _JobPicker extends StatefulWidget {
  const _JobPicker({required this.te, required this.onPick, this.changing = false});
  final bool te;
  final void Function(String job, String size) onPick;
  final bool changing;

  @override
  State<_JobPicker> createState() => _JobPickerState();
}

class _JobPickerState extends State<_JobPicker> {
  String? _sport;

  /// After a job: how big a task (10 / 50 / 100 acres = 4,000 / 7,000 / 10,000 steps a day).
  Future<void> _pickSize(AskodoxWorkJob job) async {
    final te = widget.te;
    final size = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(18), children: [
          Text(te ? 'ఎంత పెద్ద పని?' : 'How big a task?',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 4),
          Text(
            te ? 'పెద్ద పని అంటే రోజుకు ఎక్కువ అడుగులు. రోజులు అవే (${job.gameDays}).'
                : 'A bigger task means more steps a day. Same ${job.gameDays} days.',
            style: const TextStyle(fontSize: 13, color: Color(0xFF58432F)),
          ),
          const SizedBox(height: 10),
          for (final z in askodoxWorkSizes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: z.id == 'medium' ? const Color(0xFFDFF3E9) : const Color(0xFFFFF6E8),
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  key: ValueKey('askodoxWorkSize-${z.id}'),
                  title: Text('${_n(job.units(z))} ${job.unit(te)}', style: const TextStyle(fontWeight: FontWeight.w900)),
                  subtitle: Text(te ? '${z.name(te)} · రోజుకు ${_n(z.stepsPerDay)} అడుగులు'
                      : '${z.name(te)} · ${_n(z.stepsPerDay)} steps a day'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(sheet).pop(z.id),
                ),
              ),
            ),
        ]),
      ),
    );
    if (size != null) widget.onPick(job.id, size);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final sport = askodoxSportMatches.where((s) => s.id == _sport).firstOrNull;
    final suggested = sport?.jobs.toSet() ?? const <String>{};
    return ListView(
      key: const Key('askodoxWorkJobPicker'),
      padding: const EdgeInsets.all(18),
      children: [
        Text(te ? 'ఏ పని చేద్దాం?' : 'Which job today?',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: _ink)),
        if (widget.changing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              te ? 'పని మార్చితే కొత్త పని మొదటి నుంచి మొదలవుతుంది.' : 'A new job starts from the beginning.',
              style: const TextStyle(fontSize: 13, color: Color(0xFFA2681A)),
            ),
          ),
        const SizedBox(height: 12),
        Text(te ? 'మీరు ఏ ఆట / వ్యాయామం చేస్తారు?' : 'What do you already play or do?',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF58432F))),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in askodoxSportMatches)
            ChoiceChip(
              key: ValueKey('askodoxWorkSport-${s.id}'),
              label: Text(s.name(te)),
              selected: _sport == s.id,
              onSelected: (on) => setState(() => _sport = on ? s.id : null),
            ),
        ]),
        if (sport != null)
          Container(
            key: const Key('askodoxWorkSportHint'),
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFDFF3E9), borderRadius: BorderRadius.circular(14)),
            child: Text(sport.how(te), style: const TextStyle(fontSize: 13, color: Color(0xFF2B824F))),
          ),
        const SizedBox(height: 16),
        for (final job in askodoxWorkJobs)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                key: ValueKey('askodoxWorkJob-${job.id}'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => _pickSize(job),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: suggested.contains(job.id) ? _green : const Color(0xFFEBD9BF), width: 2),
                  ),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: const Color(0xFFFFF6E8),
                      child: Icon(_jobIcon(job.id), color: _ink),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Flexible(
                            child: Text(job.name(te),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _ink)),
                          ),
                          if (suggested.contains(job.id))
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                  color: const Color(0xFFDFF3E9), borderRadius: BorderRadius.circular(99)),
                              child: Text(te ? 'మీకు సరిపోతుంది' : 'Fits you',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _green)),
                            ),
                        ]),
                        const SizedBox(height: 2),
                        Text(job.walk(te), style: const TextStyle(fontSize: 12, color: Color(0xFF58432F))),
                        const SizedBox(height: 2),
                        Text(
                          te
                              ? 'నిజంగా ${job.realDays} రోజులు → ఇక్కడ ${job.gameDays} రోజులు'
                              : '${job.realDays} days in real life → ${job.gameDays} days here',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _green),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          te
              ? 'ఇక్కడి సమయం ఆట కోసం మాత్రమే — నిజ పనికి పట్టే కాలం వేరు.'
              : 'Times here are for the game — real work takes longer.',
          style: const TextStyle(fontSize: 12, color: Color(0xFF624C35)),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------- today

class _Today extends ConsumerStatefulWidget {
  const _Today({required this.te});
  final bool te;

  @override
  ConsumerState<_Today> createState() => _TodayState();
}

class _TodayState extends ConsumerState<_Today> with WidgetsBindingObserver {
  String? _problem;
  Timer? _poll;
  DateTime? _lastGain;
  int _gain = 0;
  int _gainId = 0;
  bool _reading = false;
  bool _live = false;
  StreamSubscription<Object?>? _sensor;
  AskodoxStepDetector? _detector;
  int _livePending = 0;
  Timer? _flush;
  late final AskodoxWorkController _work;
  late final AskodoxWorkAudioDirector _audio;
  int _ticks = 0;

  String get _today => askodoxWorkDayKey(ref.read(askodoxWorkClockProvider)());

  /// Sends today's total to the team (when in one) and keeps the others fresh.
  void _syncTeam({bool refresh = false}) {
    final team = ref.read(askodoxWorkTeamProvider.notifier);
    if (!team.signedIn) return;
    final day = _today;
    final steps = ref.read(askodoxWorkControllerProvider).stepsOn(day);
    if (refresh || ref.read(askodoxWorkTeamProvider).team == null) {
      unawaited(team.refresh(day).then((_) => team.report(day, steps)));
    } else {
      unawaited(team.report(day, steps));
    }
  }

  @override
  void initState() {
    super.initState();
    _work = ref.read(askodoxWorkControllerProvider.notifier);
    _audio = AskodoxWorkAudioDirector(ref.read(askodoxGameAudioOutProvider));
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readCounter();
      _syncTeam(refresh: true);
    });
    _startPolling();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _stopLive();
    unawaited(_audio.close());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_audio.resume());
      _startPolling();
      // Never re-ask a permission by itself: after "Allow" the person taps again.
      if (_problem == null) _readCounter(quiet: true);
    } else if (state == AppLifecycleState.paused) {
      unawaited(_audio.pause());
      _poll?.cancel();
      _poll = null;
    }
  }

  /// While the screen is open the phone's counter is read every few seconds,
  /// so the work moves as the person walks.
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      if (_problem == null && !_live) {
        _readCounter(quiet: true);
      } else {
        setState(() {});
      }
      // Every minute: send this phone's total, see the team's.
      if (++_ticks % 10 == 0) _syncTeam(refresh: true);
      // Nobody walking for a while: the waiting customer calls out (Telugu voice, owner 2026-11-10).
      final done = ref.read(askodoxWorkControllerProvider).progress?.done ?? false;
      unawaited(_audio.tick(walking: _walkingNow, telugu: widget.te, done: done));
    });
  }

  void _gained(int steps) {
    if (steps <= 0) return;
    unawaited(_audio.steps(telugu: widget.te));
    _lastGain = DateTime.now();
    _gain = steps;
    _gainId++;
  }

  bool get _walkingNow {
    final last = _lastGain;
    return last != null && DateTime.now().difference(last) < const Duration(seconds: 15);
  }

  Future<void> _readCounter({bool quiet = false}) async {
    if (_reading) return;
    if (!quiet) setState(() => _reading = true);
    _reading = true;
    try {
      final reading = await ref.read(askodoxStepSourceProvider).counter();
      final added = await _work.applyCounter(reading);
      if (mounted) {
        setState(() {
          _problem = null;
          _gained(added);
        });
        if (added > 0) _syncTeam();
      }
    } on AskodoxMeterException catch (e) {
      if (mounted) setState(() => _problem = e.code);
    } catch (_) {
      if (mounted) setState(() => _problem = 'no_reading');
    } finally {
      _reading = false;
      if (mounted) setState(() {});
    }
  }

  void _startLive() {
    _detector = AskodoxStepDetector();
    _sensor = ref.read(askodoxMotionSensorsProvider).accelerometer().listen((v) {
      if (_detector?.add(v.length, DateTime.now()) ?? false) _livePending++;
    });
    _flush = Timer.periodic(const Duration(seconds: 3), (_) => _flushLive());
    setState(() => _live = true);
  }

  void _flushLive() {
    final n = _livePending;
    _livePending = 0;
    if (n > 0) unawaited(_work.addLiveSteps(n));
    if (mounted) setState(() => _gained(n));
  }

  void _stopLive() {
    _sensor?.cancel();
    _sensor = null;
    _flush?.cancel();
    _flush = null;
    final n = _livePending;
    _livePending = 0;
    if (n > 0) unawaited(_work.addLiveSteps(n));
  }

  Future<void> _typeSteps() async {
    final te = widget.te;
    final controller = TextEditingController();
    final steps = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(te ? 'చేతితో అడుగులు నమోదు' : 'Add steps by hand'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            te
                ? 'ట్రెడ్‌మిల్ లాంటి వాటికి. ఇవి "చేతితో నమోదు" అని విడిగా చూపిస్తాం.'
                : 'For a treadmill and similar. They are shown separately as typed by hand.',
            style: const TextStyle(fontSize: 13),
          ),
          TextField(
            key: const Key('askodoxWorkManualField'),
            controller: controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(hintText: te ? 'ఉదా. 3000' : 'e.g. 3000'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(te ? 'వద్దు' : 'Cancel')),
          FilledButton(
            key: const Key('askodoxWorkManualSave'),
            onPressed: () => Navigator.of(context).pop(int.tryParse(controller.text.trim())),
            child: Text(te ? 'జోడించు' : 'Add'),
          ),
        ],
      ),
    );
    if (steps != null && steps > 0) {
      await ref.read(askodoxWorkControllerProvider.notifier).addManualSteps(steps);
    }
  }

  String _problemText(String code, bool te) => switch (code) {
        'permission_requested' => te
            ? 'అడుగులు లెక్కించడానికి "శారీరక కార్యకలాపం" అనుమతి అడిగాం. అనుమతించి మళ్ళీ నొక్కండి.'
            : 'We asked for the "Physical activity" permission. Allow it, then tap again.',
        'no_sensor' => te
            ? 'ఈ ఫోన్‌లో స్టెప్ కౌంటర్ లేదు. స్క్రీన్ తెరిచి ఉంచి "లైవ్ లెక్క" వాడండి, లేదా చేతితో నమోదు చేయండి.'
            : 'This phone has no step counter. Use "Live count" with the screen open, or add steps by hand.',
        'unsupported' => te
            ? 'ఈ యాప్ వెర్షన్ అడుగులు చదవలేదు — యాప్ అప్‌డేట్ చేయండి. అప్పటివరకు "లైవ్ లెక్క" వాడండి.'
            : 'This app version cannot read steps — please update. Until then use "Live count".',
        _ => te ? 'అడుగులు ఇప్పుడు చదవలేకపోయాం. మళ్ళీ ప్రయత్నించండి.' : 'Could not read steps now. Please try again.',
      };

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final state = ref.watch(askodoxWorkControllerProvider);
    final job = state.job!;
    // Sound (owner 2026-11-10): the job's music, work sounds and calls; one switch turns it all off.
    final soundOn = ref.watch(askodoxWorkSoundOnProvider);
    ref.listen<bool>(askodoxWorkSoundOnProvider, (_, on) => unawaited(_audio.setSound(on)));
    unawaited(_audio.open(job.id, soundOn: soundOn));
    final now = ref.watch(askodoxWorkClockProvider)();
    final today = askodoxWorkDayKey(now);
    final size = state.size;
    final progress = state.progress!;
    final started = DateTime.tryParse(state.startedOn ?? '') ?? now;
    final goal = askodoxWorkDailyGoal(started, now, size: size);
    final todaySteps = state.stepsOn(today);
    final manualToday = state.manual[today] ?? 0;
    final week = askodoxWorkWeek(state, now);
    final maxDay = week.fold<int>(size.stepsPerDay, (m, d) => d.$2 > m ? d.$2 : m);
    // Schedule: the plan's goals of the earlier days against the work done before today.
    final lag = askodoxWorkPlannedBefore(started, now, size: size) - (state.jobSteps - todaySteps);
    final lagDays = (lag.abs() / size.stepsPerDay).round();
    final unit = job.unit(te);
    final title = askodoxWorkLevel(state.finished, te);
    final crew = askodoxWorkCrewOf(ref.watch(askodoxWorkTeamProvider).team, meWalking: _walkingNow && !progress.done);
    final perUnit = progress.stepsPerUnit <= 0 ? 1.0 : progress.stepsPerUnit;

    return ListView(
      key: const Key('askodoxWorkToday'),
      padding: const EdgeInsets.all(16),
      children: [
        ValueListenableBuilder<int?>(
          valueListenable: askodoxWorkTestStage,
          builder: (context, forced, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AskodoxWorkSceneView(
                job: job,
                stageIndex: forced ?? progress.stageIndex,
                stageFraction: forced != null ? 0.5 : (progress.done ? 1.0 : progress.stageFraction),
                active: _walkingNow && !progress.done,
                gain: _gain,
                gainId: _gainId,
                te: te,
                crew: crew,
              ),
              if (askodoxWorkTestPickerVisible) AskodoxWorkTestStagePicker(stages: [for (final s in job.stages) s.en]),
            ],
          ),
        ),
        if (!progress.done)
          Padding(
            key: const Key('askodoxWorkLiveStatus'),
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Icon(_walkingNow ? Icons.circle : Icons.pause_circle_outline_rounded,
                  size: 12, color: _walkingNow ? _green : const Color(0xFF675038)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _walkingNow
                      ? (te ? 'పని జరుగుతోంది — మీరు నడుస్తున్నారు' : 'Work is going on — you are walking')
                      : (te
                          ? 'మీరు కదిలితేనే పని జరుగుతుంది — నడక, ఇంటి పని, ఏదైనా. ఫోన్ చేతిలో లేదా జేబులో ఉంచండి.'
                          : 'Work happens when you move — walking, housework, anything. Keep the phone in your hand or pocket.'),
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _walkingNow ? _green : const Color(0xFF58432F)),
                ),
              ),
              IconButton(
                key: const Key('askodoxWorkSoundToggle'),
                visualDensity: VisualDensity.compact,
                tooltip: soundOn ? (te ? 'శబ్దం ఆపు' : 'Sound off') : (te ? 'శబ్దం పెట్టు' : 'Sound on'),
                onPressed: () => ref.read(askodoxWorkSoundOnProvider.notifier).toggle(),
                icon: Icon(soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                    size: 20, color: soundOn ? _green : const Color(0xFF675038)),
              ),
            ]),
          ),
        if (todaySteps == 0 && !_walkingNow && !progress.done)
          Container(
            key: const Key('askodoxWorkWaiting'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFF9F1DB), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              const Icon(Icons.hourglass_bottom_rounded, color: Color(0xFFC15315)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(job.waiting(te),
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFF986A1F))),
              ),
            ]),
          ),
        const SizedBox(height: 12),
        Row(children: [
          Icon(_jobIcon(job.id), color: _ink),
          const SizedBox(width: 8),
          Expanded(
            child: Text('${job.name(te)} · ${_n(progress.unitsTotal)} $unit',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: const Color(0xFFDFF3E9), borderRadius: BorderRadius.circular(99)),
            child: Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _green)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          key: const Key('askodoxWorkStage'),
          te
              ? 'దశ ${progress.stageIndex + 1}/${job.stages.length}: ${progress.stage.te} · రోజు ${progress.gameDay}/${job.gameDays}'
              : 'Stage ${progress.stageIndex + 1}/${job.stages.length}: ${progress.stage.en} · day ${progress.gameDay}/${job.gameDays}',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF58432F)),
        ),
        const SizedBox(height: 12),
        if (progress.done)
          _Card(
            key: const Key('askodoxWorkDone'),
            color: const Color(0xFFDFF3E9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(te ? 'పని పూర్తయింది!' : 'Job finished!',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _green)),
              const SizedBox(height: 4),
              Text(
                te
                    ? '${job.te} మొత్తం ${job.gameDays} రోజుల పని మీ నడకతో పూర్తి చేశారు.'
                    : 'You walked all ${job.gameDays} days of the ${job.en} job.',
              ),
              const SizedBox(height: 10),
              FilledButton(
                key: const Key('askodoxWorkStartAgain'),
                style: FilledButton.styleFrom(backgroundColor: _green),
                onPressed: () => ref.read(askodoxWorkControllerProvider.notifier).startAgain(),
                child: Text(te ? 'మళ్ళీ మొదలు (కొత్త స్థాయి)' : 'Start again (next title)'),
              ),
            ]),
          ),
        _Card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(te ? 'ఈ రోజు' : 'Today',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF58432F))),
              ),
              if (now.weekday == DateTime.sunday)
                ActionChip(
                  key: const Key('askodoxWorkRestDay'),
                  avatar: const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFA2681A)),
                  label: Text(te ? 'విశ్రాంతి రోజు' : 'Rest day',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFFA2681A))),
                  backgroundColor: const Color(0xFFF9F1DB),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (sheet) => SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(te ? 'ఆదివారం = విశ్రాంతి రోజు' : 'Sunday = rest day',
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _ink)),
                          const SizedBox(height: 8),
                          Text(
                            te
                                ? 'ఈ రోజు లక్ష్యం 3,000 అడుగులు మాత్రమే, శరీరానికి విశ్రాంతి కోసం. పని ఆగదు — మీరు నడిచిన ప్రతి అడుగుతో పని కొనసాగుతుంది. సోమవారం నుంచి మళ్ళీ సాధారణ లక్ష్యం.'
                                : 'Today\u2019s goal is only 3,000 steps, to rest the body. The work does not stop — every step you walk still moves it. From Monday the normal goal is back.',
                            style: const TextStyle(fontSize: 14, height: 1.4),
                          ),
                          const SizedBox(height: 14),
                          FilledButton(
                            onPressed: () => Navigator.of(sheet).pop(),
                            child: Text(te ? 'సరే' : 'OK'),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 2),
            Text(
              key: const Key('askodoxWorkTodaySteps'),
              te ? '${_n(todaySteps)} / ${_n(goal)} అడుగులు' : '${_n(todaySteps)} / ${_n(goal)} steps',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _ink),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: goal == 0 ? 0.0 : (todaySteps / goal).clamp(0.0, 1.0),
                minHeight: 10,
                backgroundColor: const Color(0xFFEBD9BF),
                color: _green,
              ),
            ),
            if (now.weekday == DateTime.sunday)
              Padding(
                key: const Key('askodoxWorkRestNote'),
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  te
                      ? 'ఈ రోజు విశ్రాంతి: లక్ష్యం 3,000 మాత్రమే. పని ఆగదు — నడిస్తే కొనసాగుతుంది.'
                      : 'Rest day: the goal is only 3,000. The work does not stop — walk and it goes on.',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFFA2681A)),
                ),
              ),
            if (todaySteps >= goal)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(te ? 'ఈ రోజు లక్ష్యం పూర్తి!' : 'Today’s goal done!',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: _green)),
              ),
            if (manualToday > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(te ? 'చేతితో నమోదు: ${_n(manualToday)}' : 'Typed by hand: ${_n(manualToday)}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF624C35))),
              ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(key: const Key('askodoxWorkStepProblem'), _problemText(_problem!, te),
                    style: const TextStyle(fontSize: 13, color: Color(0xFFA2681A))),
              ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                key: const Key('askodoxWorkRefresh'),
                onPressed: _reading ? null : _readCounter,
                icon: const Icon(Icons.directions_walk_rounded, size: 18),
                label: Text(te ? 'అడుగులు లెక్కించు' : 'Count my steps'),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxWorkLive'),
                onPressed: () {
                  if (_live) {
                    _stopLive();
                    setState(() => _live = false);
                  } else {
                    _startLive();
                  }
                },
                icon: Icon(_live ? Icons.stop_circle_outlined : Icons.sensors_rounded, size: 18),
                label: Text(_live ? (te ? 'లైవ్ ఆపు' : 'Stop live') : (te ? 'లైవ్ లెక్క' : 'Live count')),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxWorkManual'),
                onPressed: _typeSteps,
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: Text(te ? 'చేతితో నమోదు' : 'Add by hand'),
              ),
            ]),
          ]),
        ),
        _Card(
          key: const Key('askodoxWorkUnits'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(te ? 'పని ఎంత జరిగింది' : 'Work done',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF58432F))),
            const SizedBox(height: 4),
            Text(
              key: const Key('askodoxWorkUnitsDone'),
              '${progress.stage.name(te)}: ${_n(progress.unitsDone)} / ${_n(progress.unitsTotal)} $unit',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: _ink),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress.unitsTotal == 0 ? 0.0 : progress.unitsDone / progress.unitsTotal,
                minHeight: 10,
                backgroundColor: const Color(0xFFEBD9BF),
                color: const Color(0xFF976B11),
              ),
            ),
            const SizedBox(height: 6),
            if (!progress.done) ...[
              Text(
                key: const Key('askodoxWorkNextUnit'),
                te
                    ? 'ఇంకా ${_n(progress.stepsToNextUnit)} అడుగులు నడిస్తే ఇంకో 1 $unit పూర్తి'
                    : '${_n(progress.stepsToNextUnit)} more steps → 1 more done ($unit)',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _green),
              ),
              Text(
                te
                    ? 'ఈ దశ పూర్తికి (${_n(progress.unitsTotal - progress.unitsDone)} $unit) ఇంకా ${_n(progress.stepsLeftInStage)} అడుగులు'
                    : '${_n(progress.stepsLeftInStage)} steps to finish this stage (${_n(progress.unitsTotal - progress.unitsDone)} $unit left)',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _ink),
              ),
            ],
            const SizedBox(height: 10),
            Row(children: [
              for (var i = 0; i < job.stages.length; i++)
                Expanded(
                  child: Container(
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: i < progress.stageIndex || progress.done
                          ? _green
                          : i == progress.stageIndex
                              ? const Color(0xFF976B11)
                              : const Color(0xFFEBD9BF),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
            ]),
            if (!progress.done) ...[
              const SizedBox(height: 10),
              Text(
                key: const Key('askodoxWorkSchedule'),
                lag > size.stepsPerDay / 2
                    ? (te
                        ? 'షెడ్యూల్ కంటే సుమారు $lagDays రోజులు వెనుక ఉన్నారు — ఈ రోజు ఎక్కువ నడిస్తే అందుకోవచ్చు, లేకపోతే పని ఆలస్యం అవుతుంది.'
                        : 'About $lagDays days behind schedule — walk more today to catch up, or the work gets late.')
                    : lag < -size.stepsPerDay / 2
                        ? (te ? 'షెడ్యూల్ కంటే $lagDays రోజులు ముందున్నారు!' : '$lagDays days ahead of schedule!')
                        : (te ? 'షెడ్యూల్ ప్రకారం సాగుతోంది.' : 'On schedule.'),
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: lag > size.stepsPerDay / 2 ? const Color(0xFFC15315) : _green),
              ),
              Text(
                te
                    ? 'పని పూర్తికి ఇంకా ${progress.daysLeft} రోజుల నడక (రోజుకు ${_n(size.stepsPerDay)} అడుగులు చొప్పున)'
                    : '${progress.daysLeft} more days of walking to finish (${_n(size.stepsPerDay)} steps a day)',
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF58432F)),
              ),
            ],
            if (todaySteps > 0) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('askodoxWorkReplay'),
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (sheet) => _ReplaySheet(
                    te: te,
                    job: job,
                    size: size,
                    from: state.jobSteps - todaySteps,
                    to: state.jobSteps,
                    times: state.walkTimes[today],
                  ),
                ),
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text(te ? 'ఈ రోజు పని రీప్లే' : 'Replay today\u2019s work'),
              ),
            ],
          ]),
        ),
        AskodoxWorkResultCard(
          te: te,
          job: job,
          stageIndex: progress.stageIndex,
          stageFraction: progress.done ? 1.0 : progress.stageFraction,
          todaySteps: todaySteps,
          stepsPerUnit: perUnit,
          now: now,
          crew: crew,
        ),
        AskodoxWorkTeamCard(
          te: te,
          job: job,
          sizeId: size.id,
          stepsPerUnit: perUnit,
          onTeamJob: (jobId, sizeId) => _work.chooseJob(jobId, size: sizeId),
        ),
        _Card(
          key: const Key('askodoxWorkTip'),
          color: _ink,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(te ? 'మెలకువ · ${progress.stage.te}' : 'Tip · ${progress.stage.en}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF936D10))),
            const SizedBox(height: 4),
            Text(progress.stage.tip(te),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.sheet, height: 1.35)),
            const SizedBox(height: 6),
            Text(
              te ? 'ఇవి సాధారణ సూచనలు మాత్రమే.' : 'General tips only.',
              style: const TextStyle(fontSize: 11, color: Color(0xFF7E6144)),
            ),
          ]),
        ),
        _Card(
          key: const Key('askodoxWorkWeek'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(te ? 'ఈ వారం' : 'This week',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF58432F))),
            const SizedBox(height: 10),
            SizedBox(
              height: 90,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final d in week)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Container(
                          height: 70 * (d.$2 / maxDay).clamp(0.03, 1.0),
                          decoration: BoxDecoration(
                            color: d.$2 >= size.stepsPerDay ? _green : const Color(0xFF7E6144),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(d.$1.substring(8), style: const TextStyle(fontSize: 10, color: Color(0xFF624C35))),
                      ]),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('askodoxWorkShare'),
              onPressed: () => ref.read(askodoxShareTextProvider)(askodoxWorkShareText(state, now, te),
                  subject: te ? 'నా వర్క్ మోడ్ వారం' : 'My Work Mode week'),
              icon: const Icon(Icons.share_rounded, size: 18),
              label: Text(te ? 'షేర్ చేయండి' : 'Share'),
            ),
          ]),
        ),
        Material(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            key: const Key('askodoxWorkSevaEntry'),
            leading: const Icon(Icons.self_improvement_rounded, color: _ink),
            title: Text(te ? 'సేవ / ధ్యానం (ఐచ్ఛికం)' : 'Seva / meditation (optional)',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(te ? 'నడక విరామంలో 15 / 30 / 60 నిమిషాలు' : '15 / 30 / 60 minutes in a walking break'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/work/seva'),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// Today's work replayed fast (owner 2026-11-09): nobody can watch the screen
/// while walking, so afterwards the day's work plays like a short film.
class _ReplaySheet extends StatefulWidget {
  const _ReplaySheet({required this.te, required this.job, required this.size, required this.from, required this.to,
      this.times});
  final bool te;
  final AskodoxWorkJob job;
  final AskodoxWorkSize size;
  final int from;
  final int to;

  /// First and last time steps were counted today (epoch seconds).
  final List<int>? times;

  @override
  State<_ReplaySheet> createState() => _ReplaySheetState();
}

class _ReplaySheetState extends State<_ReplaySheet> with SingleTickerProviderStateMixin {
  static const _base = Duration(seconds: 16);
  late final AnimationController _play = AnimationController(vsync: this, duration: _base);
  int _speed = 1;

  @override
  void initState() {
    super.initState();
    _play.addStatusListener((_) {
      if (mounted) setState(() {});
    });
    _play.forward();
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  void _setSpeed(int speed) {
    setState(() => _speed = speed);
    _play.duration = Duration(milliseconds: _base.inMilliseconds ~/ speed);
    if (_play.isAnimating) _play.forward();
  }

  String _clock(double t) {
    final times = widget.times;
    if (times == null) return '';
    final at = DateTime.fromMillisecondsSinceEpoch(((times[0] + (times[1] - times[0]) * t) * 1000).round());
    return '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final unit = widget.job.unit(te);
    final start = askodoxWorkProgress(widget.job, widget.from, size: widget.size);
    return SafeArea(
      child: Padding(
        key: const Key('askodoxWorkReplaySheet'),
        padding: const EdgeInsets.all(16),
        child: AnimatedBuilder(
          animation: _play,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(_play.value);
            final steps = (widget.from + (widget.to - widget.from) * t).round();
            final p = askodoxWorkProgress(widget.job, steps, size: widget.size);
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(te ? 'ఈ రోజు పని రీప్లే' : 'Today\u2019s work, replayed',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _ink)),
                ),
                if (widget.times != null)
                  Text(_clock(t), style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF58432F))),
              ]),
              const SizedBox(height: 10),
              AskodoxWorkSceneView(
                job: widget.job,
                stageIndex: p.stageIndex,
                stageFraction: p.done ? 1.0 : p.stageFraction,
                active: _play.isAnimating,
                height: 220,
                te: te,
              ),
              const SizedBox(height: 10),
              Text(
                '${p.stage.name(te)}: ${_n(p.unitsDone)} / ${_n(p.unitsTotal)} $unit',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink),
              ),
              Text(
                te
                    ? '+${_n(steps - widget.from)} అడుగులు · మొదలు: ${start.stage.name(te)} ${_n(start.unitsDone)} $unit'
                    : '+${_n(steps - widget.from)} steps · started at: ${start.stage.name(te)} ${_n(start.unitsDone)} $unit',
                style: const TextStyle(color: Color(0xFF58432F)),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: _play.value, minHeight: 6, color: _green),
              ),
              const SizedBox(height: 10),
              Row(children: [
                IconButton.filled(tooltip: askodoxIconTip(Icons.pause_rounded), 
                  key: const Key('askodoxWorkReplayPlay'),
                  style: IconButton.styleFrom(backgroundColor: _ink),
                  onPressed: () {
                    if (_play.isAnimating) {
                      _play.stop();
                    } else if (_play.value >= 1) {
                      _play.forward(from: 0);
                    } else {
                      _play.forward();
                    }
                    setState(() {});
                  },
                  icon: Icon(_play.isAnimating ? Icons.pause_rounded : (_play.value >= 1 ? Icons.replay_rounded : Icons.play_arrow_rounded)),
                ),
                const SizedBox(width: 8),
                for (final x in const [1, 2, 4])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('askodoxWorkReplaySpeed-$x'),
                      label: Text('${x}x'),
                      selected: _speed == x,
                      onSelected: (_) => _setSpeed(x),
                    ),
                  ),
              ]),
            ]);
          },
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.color = AskodoxLook.sheet, super.key});
  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

// -------------------------------------------------------------------- seva

/// Optional seva / meditation in a walking break. Only the minutes are kept
/// (on the phone); which practice was chosen is never stored or sent.
/// Tradition-specific prayers come only after review by that tradition's
/// scholars -- until then they are listed as coming, never invented here.
class AskodoxSevaScreen extends ConsumerStatefulWidget {
  const AskodoxSevaScreen({super.key});

  @override
  ConsumerState<AskodoxSevaScreen> createState() => _AskodoxSevaScreenState();
}

class _AskodoxSevaScreenState extends ConsumerState<AskodoxSevaScreen> {
  String _practice = 'shanti';
  int _minutes = 15;
  Timer? _timer;
  int _elapsed = 0;
  bool _running = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    if (_running) {
      _timer?.cancel();
      setState(() => _running = false);
      return;
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _elapsed++);
      if (_elapsed >= _minutes * 60) _finish();
    });
    setState(() => _running = true);
  }

  Future<void> _finish() async {
    _timer?.cancel();
    final minutes = _elapsed ~/ 60;
    setState(() {
      _running = false;
      _elapsed = 0;
    });
    if (minutes > 0) await ref.read(askodoxWorkControllerProvider.notifier).addSevaMinutes(minutes);
    if (!mounted) return;
    final te = _te(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(minutes > 0
            ? (te ? '$minutes నిమిషాల సేవ పూర్తి.' : '$minutes minutes done.')
            : (te ? 'ఒక నిమిషం కంటే తక్కువ — నమోదు కాలేదు.' : 'Less than a minute — not recorded.'))));
  }

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    final state = ref.watch(askodoxWorkControllerProvider);
    final today = askodoxWorkDayKey(ref.watch(askodoxWorkClockProvider)());
    final practices = <(String, String, bool)>[
      ('shanti', te ? 'శాంతి ధ్యానం (ఏ నమ్మకం లేకుండా)' : 'Peace meditation (no religion needed)', true),
      ('own', te ? 'నా స్వంత ప్రార్థన' : 'My own prayer', true),
      ('hindu', te ? 'హిందూ సేవ' : 'Hindu seva', false),
      ('christian', te ? 'క్రైస్తవ ప్రార్థన' : 'Christian prayer', false),
      ('islamic', te ? 'ఇస్లామిక్ దువా' : 'Islamic dua', false),
    ];
    final left = _minutes * 60 - _elapsed;
    final mm = (left ~/ 60).toString().padLeft(2, '0');
    final ss = (left % 60).toString().padLeft(2, '0');
    final guide = _practice == 'shanti'
        ? (te
            ? 'నెమ్మదిగా శ్వాస తీసుకోండి... నాలుగు లెక్కపెట్టి వదలండి. మనసు వేరే వైపు వెళ్తే మెల్లగా శ్వాస మీదకు తీసుకురండి.'
            : 'Breathe in slowly... out for a count of four. If the mind wanders, gently come back to the breath.')
        : (te ? 'మీ మాటల్లో, మీ పద్ధతిలో ప్రార్థించండి. సమయం మేము చూసుకుంటాం.' : 'Pray in your own words and way. We keep the time.');
    return Scaffold(
      key: const Key('askodoxSevaScreen'),
      backgroundColor: _soft,
      appBar: AppBar(
        backgroundColor: _soft,
        scrolledUnderElevation: 0,
        foregroundColor: _ink,
        elevation: 0,
        title: Text(te ? 'సేవ / ధ్యానం' : 'Seva / meditation', style: const TextStyle(fontWeight: FontWeight.w900)),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(
          te
              ? 'ఎంపిక మీదే, చేయకపోయినా ఏమీ కాదు. మీరు ఏది ఎంచుకున్నారో ఎక్కడా నిల్వ చేయము — నిమిషాలు మాత్రమే మీ ఫోన్‌లో ఉంటాయి.'
              : 'Entirely your choice; skipping is fine. What you choose is never stored — only the minutes stay on your phone.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF58432F)),
        ),
        const SizedBox(height: 12),
        for (final p in practices)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(14),
              child: ListTile(
                key: ValueKey('askodoxSevaPractice-${p.$1}'),
                enabled: p.$3 && !_running,
                title: Text(p.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: p.$3
                    ? null
                    : Text(te
                        ? 'త్వరలో — ఆ సంప్రదాయ పండితుల సమీక్ష తర్వాత'
                        : 'Coming — after review by scholars of that tradition'),
                trailing: p.$3
                    ? Icon(_practice == p.$1 ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: _practice == p.$1 ? _green : const Color(0xFF7E6144))
                    : const Icon(Icons.lock_clock_rounded, color: Color(0xFF7E6144)),
                onTap: p.$3 ? () => setState(() => _practice = p.$1) : null,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final m in const [15, 30, 60])
            ChoiceChip(
              key: ValueKey('askodoxSevaMinutes-$m'),
              label: Text(te ? '$m నిమిషాలు' : '$m min'),
              selected: _minutes == m,
              onSelected: _running ? null : (_) => setState(() => _minutes = m),
            ),
        ]),
        const SizedBox(height: 16),
        _Card(
          color: _ink,
          child: Column(children: [
            Text(key: const Key('askodoxSevaTimer'), '$mm:$ss',
                style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w900, color: AskodoxLook.sheet)),
            const SizedBox(height: 8),
            Text(guide,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: AskodoxLook.sheet, height: 1.4)),
          ]),
        ),
        Row(children: [
          Expanded(
            child: FilledButton(
              key: const Key('askodoxSevaStart'),
              style: FilledButton.styleFrom(backgroundColor: _green, minimumSize: const Size.fromHeight(50)),
              onPressed: _toggle,
              child: Text(_running ? (te ? 'ఆపు' : 'Pause') : (te ? 'మొదలు' : 'Start')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton(
              key: const Key('askodoxSevaFinish'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _elapsed > 0 ? _finish : null,
              child: Text(te ? 'పూర్తి' : 'Finish'),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        Text(
          te
              ? 'ఈ రోజు సేవ: ${state.sevaMinutes[today] ?? 0} నిమిషాలు'
              : 'Today: ${state.sevaMinutes[today] ?? 0} minutes',
          style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
        ),
      ]),
    );
  }
}
