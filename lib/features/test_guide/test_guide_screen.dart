import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../auth/presentation/opening_preview.dart';
import '../../core/api/api_models.dart';
import '../../core/diagnostics/test_mode.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/startup/after_start.dart';
import 'test_guide_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// `/test-guide` (owner 2026-12-05): start a voice test run, see its results, and -- for staff -- add tester numbers
/// (people of every education level the owner appoints). The run itself happens on the real screens with the
/// floating card ([AskodoxTestGuideBar]).
class AskodoxTestGuideScreen extends ConsumerStatefulWidget {
  const AskodoxTestGuideScreen({super.key});

  @override
  ConsumerState<AskodoxTestGuideScreen> createState() => _AskodoxTestGuideScreenState();
}

class _AskodoxTestGuideScreenState extends ConsumerState<AskodoxTestGuideScreen> {
  static const _device = MethodChannel('com.askodox.app/device');
  bool _loading = true;
  AskodoxTesterInfo _who = const AskodoxTesterInfo();
  List<AskodoxTestBatch> _batches = const [];
  String _batch = '';
  String _network = '';
  final _name = TextEditingController();
  final _model = TextEditingController();
  final _android = TextEditingController();
  final _testerPhone = TextEditingController();
  final _testerName = TextEditingController();
  String _level = 'medium';
  List<Map<String, Object?>> _testers = const [];
  String? _message;

  bool get _te => Localizations.maybeLocaleOf(context)?.languageCode == 'te';

  @override
  void initState() {
    super.initState();
    AskodoxAfterStart.now(); // the Test Mode switch is looked for here
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in [_name, _model, _android, _testerPhone, _testerName]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final controller = ref.read(askodoxTestGuideProvider.notifier);
    final who = await controller.testerInfo();
    final batches = await controller.loadBatches();
    try {
      final info = await _device.invokeMapMethod<String, Object?>('deviceHealth');
      if (_model.text.isEmpty) _model.text = '${info?['model'] ?? ''}'.trim();
      if (_android.text.isEmpty) _android.text = askodoxAndroidName((info?['sdk'] as num?)?.toInt());
    } catch (_) {}
    if (who.staff) await _loadTesters();
    if (!mounted) return;
    setState(() {
      _who = who;
      _batches = batches;
      if (_batch.isEmpty && batches.isNotEmpty) _batch = batches.first.id;
      _loading = false;
    });
  }

  Future<void> _loadTesters() async {
    try {
      final result = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/testers');
      if (result is ApiSuccess<Map<String, Object?>> && mounted) {
        final items = result.data['items'];
        setState(() => _testers = [
              for (final i in (items is List ? items : const []))
                if (i is Map) i.cast<String, Object?>()
            ]);
      }
    } catch (_) {}
  }

  Future<void> _addTester() async {
    final te = _te;
    final digits = _testerPhone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) {
      setState(() => _message = askodoxWords(te, '10 అంకెల నంబర్ రాయండి.', 'Write a 10-digit number.'));
      return;
    }
    final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/testers',
        body: {'phone': digits, 'name': _testerName.text.trim(), 'level': _level});
    if (!mounted) return;
    if (result is ApiSuccess<Map<String, Object?>>) {
      _testerPhone.clear();
      _testerName.clear();
      setState(() => _message = askodoxWords(te, 'టెస్టర్ చేరారు ✓ వాళ్ళ ఫోన్‌లో ఈ పేజీ తెరిస్తే మొదలు పెట్టొచ్చు.', 'Tester added ✓'));
      await _loadTesters();
    } else {
      setState(() => _message = askodoxWords(te, 'చేర్చలేకపోయాం, మళ్ళీ ప్రయత్నించండి.', 'Could not add, try again.'));
    }
  }

  Future<void> _removeTester(String last4) async {
    await ref.read(askodoxSignedApiProvider).delete<Map<String, Object?>>('/api/me/testers/$last4');
    await _loadTesters();
  }

  Future<void> _start() async {
    final te = _te;
    final batch = _batches.where((b) => b.id == _batch).firstOrNull;
    if (batch == null) return;
    if (_name.text.trim().isEmpty || _network.isEmpty) {
      setState(() => _message = askodoxWords(te, 'మీ పేరు రాసి, ఇంటర్నెట్ ఎంచుకోండి.', 'Write your name and choose your internet.'));
      return;
    }
    ref.read(askodoxTestGuideProvider.notifier).start(batch,
        testerName: _name.text.trim(), phoneModel: _model.text.trim(), android: _android.text.trim(), network: _network);
    // Test Mode records screens, replies, voice and errors of this phone for the same run.
    unawaited(ref.read(askodoxTestModeProvider.notifier).setEnabled(true));
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final run = ref.watch(askodoxTestGuideProvider);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'వాయిస్ టెస్ట్ గైడ్', 'Voice test guide'))),
      body: _loading
          ? const AskodoxPageLoading()
          : ListView(key: const Key('askodoxTestGuidePage'), padding: const EdgeInsets.all(16), children: [
              Text(
                  askodoxWords(te, 'యాప్ ప్రతి టెస్ట్ స్టెప్‌ని చదివి చెబుతుంది, నొక్కాల్సిన బటన్ చుట్టూ నారింజ గీత వస్తుంది. చేశాక "అయింది", తప్పు వస్తే "ఇలా కాదు" నొక్కి మాట్లాడండి. టైమ్, పేజీ అన్నీ వాటంతట అవే నోట్ అవుతాయి.', 'The app reads each test step aloud and rings the button to press. Tap "Done", or "Not like this" and speak. Time and page are noted by themselves.'),
                  style: TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.text)),
              const SizedBox(height: 12),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(_message!,
                      key: const Key('askodoxTestGuideMessage'),
                      style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
                ),
              if (!_who.allowed)
                Card(
                  key: const Key('askodoxTestGuideNotAllowed'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        askodoxWords(te, 'ఈ నంబర్ ఇంకా టెస్టర్ కాదు. ఓనర్‌కి మీ నంబర్ చెప్పండి, వాళ్ళు ఈ పేజీలో చేర్చగానే మళ్ళీ తెరవండి. (సైన్ ఇన్ అయి ఉండాలి)', 'This number is not a tester yet. Ask the owner to add it here, then open this page again (signed in).'),
                        style: const TextStyle(fontSize: 15, height: 1.4)),
                  ),
                )
              else if (run != null)
                _runCard(run)
              else
                _startCard(),
              // Moved here from the account page (owner 2026-12-22): staff tools live in one place.
              if (ref.watch(askodoxTestModeProvider).allowed)
                SwitchListTile(
                  key: const Key('askodoxTestModeOnTestPage'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(askodoxWords(te, 'టెస్ట్ మోడ్', 'Test Mode')),
                  subtitle: Text(askodoxWords(te, 'పేజీలు, జవాబులు, తప్పులు టీమ్ కోసం రికార్డ్ అవుతాయి. 7 రోజుల్లో తనే ఆఫ్ అవుతుంది.',
                      'Pages, replies and errors are recorded for the team. Turns off by itself in 7 days.')),
                  value: ref.watch(askodoxTestModeProvider).enabled,
                  onChanged: (on) => ref.read(askodoxTestModeProvider.notifier).setEnabled(on),
                ),
              if (_who.allowed) ...[
                const SizedBox(height: 12),
                // A person meets the first pages once, before the sign-in: here they are looked at again.
                FilledButton(
                  key: const Key('askodoxSeeOpening'),
                  onPressed: () => AskodoxOpeningPreview.show(context, language: Localizations.localeOf(context).languageCode),
                  child: Text(askodoxWords(te, 'యాప్ మొదటి పేజీలు చూడు', 'See the first pages of the app')),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxOpenShopkeeperTalk'),
                  onPressed: () => context.push('/shopkeeper-talk'),
                  child: Text(askodoxWords(te, 'డెమో షాప్: Claude సెల్లర్, మీరు బయ్యర్', 'Demo shop: Claude sells, you buy')),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxOpenShopByTalk'),
                  onPressed: () => context.push('/shopkeeper-talk?mode=open'),
                  child: Text(askodoxWords(te, 'నిజంగా షాపు తెరవండి: మాటలతో', 'Open a real shop: by talking')),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxOpenJoinTalk'),
                  onPressed: () => context.push('/shopkeeper-talk?mode=join'),
                  child: Text(askodoxWords(te, 'రిజిస్ట్రేషన్ డెమో: మీ బిజినెస్ చేర్చండి', 'Registration demo: join with your business')),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxOpenCareTalk'),
                  onPressed: () => context.push('/shopkeeper-talk?mode=care'),
                  child: Text(askodoxWords(te, 'హాస్పిటల్ డెమో: పేషెంట్‌కి తగ్గేదాకా', 'Hospital demo: one patient until well')),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxOpenDemandTalk'),
                  onPressed: () => context.push('/shopkeeper-talk?mode=demand'),
                  child: Text(askodoxWords(te, 'రైడ్, డెలివరీ, రిపేర్ డెమో', 'Ride, delivery and repair demo')),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('askodoxTesterInterview'),
                  onPressed: () => context.push('/guide-session?tester=1'),
                  icon: const Icon(Icons.record_voice_over_outlined),
                  label: Text(askodoxWords(te, 'మీ పని గురించి చెప్పండి (ASKODOX నేర్చుకుంటుంది)', 'Tell us about your work (ASKODOX learns it)')),
                ),
              ],
              if (_who.staff) ...[const SizedBox(height: 20), _testersCard()],
            ]),
    );
  }

  Widget _runCard(AskodoxTestRun run) {
    final te = _te;
    final controller = ref.read(askodoxTestGuideProvider.notifier);
    return Card(
      key: const Key('askodoxTestGuideRunCard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(run.batch.title(te), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          Text(te
              ? '${run.testerName} · ${run.results.length} / ${run.batch.tests.length} అయ్యాయి · ${run.passed} పాస్ · ${run.failed} ఫెయిల్'
              : askodoxFill('{0} · {1} / {2} done · {3} pass · {4} fail', [run.testerName, run.results.length, run.batch.tests.length, run.passed, run.failed])),
          const SizedBox(height: 8),
          for (final r in run.results)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Text(r.result == 'pass' ? '✅' : (r.result == 'fail' ? '❌' : '⏭'), style: const TextStyle(fontSize: 18)),
              title: Text(run.batch.tests.where((t) => t.no == r.no).firstOrNull?.title(te) ?? '${r.no}'),
              subtitle: Text(
                  '${r.seconds ~/ 60}:${(r.seconds % 60).toString().padLeft(2, '0')} · ${r.sent ? (askodoxWords(te, 'పంపాం ✓', 'sent ✓')) : (askodoxWords(te, 'ఇంకా పంపలేదు', 'not sent yet'))}'
                  '${r.notes.isEmpty ? '' : '\n${r.notes.map((n) => n.text).join(' / ')}'}'),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('askodoxTestGuideContinue'),
            onPressed: () {
              controller.collapse(false);
              context.go('/');
            },
            child: Text(run.finished ? (askodoxWords(te, 'ఫలితం చూడు', 'See the result')) : (askodoxWords(te, 'కొనసాగించు', 'Continue'))),
          ),
          TextButton(
            key: const Key('askodoxTestGuideSendNow'),
            onPressed: () async {
              final ok = await controller.sendPending();
              if (mounted) setState(() => _message = ok ? (askodoxWords(te, 'పంపాం ✓', 'Sent ✓')) : (askodoxWords(te, 'ఇప్పుడు పంపలేకపోయాం', 'Could not send now')));
            },
            child: Text(askodoxWords(te, 'ఫలితాలు ఇప్పుడే పంపు', 'Send results now')),
          ),
          TextButton(
            key: const Key('askodoxTestGuideStop'),
            onPressed: () => unawaited(controller.stop()),
            child: Text(askodoxWords(te, 'ఈ టెస్ట్ రన్ ముగించు', 'Stop this test run')),
          ),
        ]),
      ),
    );
  }

  Widget _startCard() {
    final te = _te;
    const networks = ['Wi-Fi', 'Jio', 'Airtel', 'Vi', 'BSNL'];
    return Card(
      key: const Key('askodoxTestGuideStartCard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_batches.isEmpty)
            Text(askodoxWords(te, 'టెస్టులు రాలేదు. ఇంటర్నెట్ చూసి మళ్ళీ తెరవండి.', 'The tests could not be loaded. Check the internet and open again.'))
          else
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final b in _batches)
                ChoiceChip(
                  key: ValueKey('askodoxTestGuideBatch-${b.id}'),
                  label: Text(b.title(te)),
                  selected: _batch == b.id,
                  onSelected: (_) => setState(() => _batch = b.id),
                ),
            ]),
          TextField(
              key: const Key('askodoxTestGuideName'),
              controller: _name,
              decoration: InputDecoration(labelText: askodoxWords(te, 'టెస్ట్ చేస్తున్న వారి పేరు', 'Tester name'))),
          TextField(
              key: const Key('askodoxTestGuideModel'),
              controller: _model,
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ కంపెనీ + మోడల్', 'Phone maker + model'))),
          TextField(
              key: const Key('askodoxTestGuideAndroid'),
              controller: _android,
              decoration: InputDecoration(labelText: askodoxWords(te, 'Android వెర్షన్', 'Android version'))),
          const SizedBox(height: 10),
          Text(askodoxWords(te, 'ఇంటర్నెట్', 'Internet'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, children: [
            for (final n in networks)
              ChoiceChip(
                key: ValueKey('askodoxTestGuideNet-$n'),
                label: Text(n),
                selected: _network == n,
                onSelected: (_) => setState(() => _network = n),
              ),
          ]),
          const SizedBox(height: 14),
          SizedBox(
            height: 56,
            child: FilledButton(
              key: const Key('askodoxTestGuideBegin'),
              onPressed: _batches.isEmpty ? null : _start,
              child: Text(askodoxWords(te, 'టెస్టులు మొదలు పెట్టు', 'Start the tests'), style: const TextStyle(fontSize: 17)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _testersCard() {
    final te = _te;
    final levels = [
      ('high', askodoxWords(te, 'చదువు ఎక్కువ', 'More schooling')),
      ('medium', askodoxWords(te, 'మధ్యస్థం', 'Medium')),
      ('low', askodoxWords(te, 'చదువు తక్కువ', 'Less schooling')),
    ];
    return Card(
      key: const Key('askodoxTestGuideTesters'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'టెస్టర్లను చేర్చండి (స్టాఫ్ మాత్రమే)', 'Add testers (staff only)'),
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          TextField(
              key: const Key('askodoxTestGuideTesterPhone'),
              controller: _testerPhone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: askodoxWords(te, 'టెస్టర్ ఫోన్ నంబర్', 'Tester phone number'))),
          TextField(
              key: const Key('askodoxTestGuideTesterName'),
              controller: _testerName,
              decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final l in levels)
              ChoiceChip(
                key: ValueKey('askodoxTestGuideLevel-${l.$1}'),
                label: Text(l.$2),
                selected: _level == l.$1,
                onSelected: (_) => setState(() => _level = l.$1),
              ),
          ]),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('askodoxTestGuideAddTester'),
              onPressed: _addTester,
              child: Text(askodoxWords(te, 'టెస్టర్‌ని చేర్చు', 'Add tester'))),
          for (final t in _testers)
            ListTile(
              key: ValueKey('askodoxTestGuideTester-${t['last4']}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${t['name'] ?? ''} · ••${t['last4'] ?? ''}'),
              subtitle: Text(levels.where((l) => l.$1 == t['level']).firstOrNull?.$2 ?? ''),
              trailing: IconButton(
                tooltip: askodoxWords(te, 'తీసేయ్', 'Remove'),
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () => unawaited(_removeTester('${t['last4'] ?? ''}')),
              ),
            ),
        ]),
      ),
    );
  }
}
