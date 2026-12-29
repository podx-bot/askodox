import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../companion/companion_floating.dart' show AskodoxBubbleState, askodoxBubbleProvider;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../phone_health/phone_health.dart' show askodoxPhoneFamily, askodoxPhoneFixSteps;
import '../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider;
import 'phone_os.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Screen 4 (owner 2026-12-08): ONE time setup. ASKODOX asks for each permission and SAYS what it is for; the brand's
/// own battery / autostart words come from `phone_health`. The person only presses Allow on the phone's own pages and
/// answers అవును / ఇది తర్వాత (this one later, the next one now) / ఇప్పుడు వద్దు (not now). Every
/// switch can be turned off later in Settings.
class AskodoxPhoneOsSetupScreen extends ConsumerStatefulWidget {
  const AskodoxPhoneOsSetupScreen({super.key});

  @override
  ConsumerState<AskodoxPhoneOsSetupScreen> createState() => _SetupState();
}

class _SetupState extends ConsumerState<AskodoxPhoneOsSetupScreen> with WidgetsBindingObserver {
  Map<String, Object?> _alerts = const {};
  int _step = 0; // index into askodoxPhoneOsSteps
  bool _stopped = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_refresh(sayFirst: true)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh()); // back from the phone's settings page
  }

  Future<void> _refresh({bool sayFirst = false}) async {
    // The page can close while these run (demo world test 2026-12-19: "ref after the widget was disposed";
    // 2026-12-20: a closing page is still `mounted` but already deactivated, so `ref` / `context` must not be used
    // after an await). Read everything first.
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    final os = ref.read(askodoxPhoneOsProvider.notifier);
    final bubble = ref.read(askodoxBubbleProvider.notifier);
    final speak = ref.read(askodoxGuideSpeakerProvider);
    final te = _te;
    await os.refresh();
    if (!mounted) return;
    await bubble.sync();
    if (!mounted) return;
    try {
      final s = await bridge.status();
      if (mounted) setState(() => _alerts = s);
    } catch (_) {}
    if (sayFirst && mounted) {
      unawaited(Future(() async {
        try {
          await speak(askodoxWords(te, 'ఒక్కసారే సెటప్. ఒక్కొక్కటి చెప్తూ చూపిస్తాను.', 'One-time setup. I will tell and show each one.'),
              te ? 'te' : 'en');
        } catch (_) {}
      }));
    }
  }

  Future<void> _say(String text) async {
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
  }

  bool _done(String id, AskodoxPhoneOsState os) => switch (id) {
        'assistant' => os.assistant,
        'notifications' => _alerts['listenerAllowed'] == true,
        'battery' => _alerts['batteryUnrestricted'] == true,
        'mic' => os.micCamera,
        'bubble' => ref.read(askodoxBubbleProvider) == AskodoxBubbleState.enabled,
        'launcher' => os.launcher,
        _ => false,
      };

  String get _family => askodoxPhoneFamily(ref.read(askodoxPhoneOsProvider).maker);

  Future<void> _yes(String id) async {
    final os = ref.read(askodoxPhoneOsProvider.notifier);
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    unawaited(_say(askodoxPhoneOsSay(id, _family, te: _te)));
    switch (id) {
      case 'assistant':
        await os.openAssistantSettings();
      case 'notifications':
        await bridge.openListenerSettings();
      case 'battery':
        await bridge.openBatterySettings();
        if (_alerts['autostartPage'] == true) await bridge.openAutostartSettings();
      case 'mic':
        await os.askMicCamera();
      case 'bubble':
        await ref.read(askodoxBubbleProvider.notifier).enable();
      case 'launcher':
        await os.setLauncher(true);
    }
    _next();
  }

  void _next() {
    if (!mounted) return;
    setState(() => _step = (_step + 1).clamp(0, askodoxPhoneOsSteps.length));
  }

  @override
  Widget build(BuildContext context) {
    final os = ref.watch(askodoxPhoneOsProvider);
    ref.watch(askodoxBubbleProvider);
    final te = _te;
    final steps = askodoxPhoneOsSteps;
    final current = _step < steps.length ? steps[_step] : null;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'మొదటిసారి సెటప్', 'First-time setup'))),
      body: SafeArea(
        child: ListView(key: const Key('askodoxPhoneOsSetup'), padding: const EdgeInsets.all(16), children: [
          Text(askodoxWords(te, 'ఒక్కసారే · ASKODOX మాట్లాడుతూ చూపిస్తుంది', 'Once only · ASKODOX tells and shows'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
              askodoxWords(te, 'ASKODOX ని మీ ఫోన్‌కి ముఖ్య సహాయకుడిగా పెట్టాలా? ఇలా పెడితే ఏ యాప్‌లో ఉన్నా ఫోన్ అసిస్టెంట్ జెస్చర్‌తో ASKODOX వస్తుంది. ఫోన్ మార్చక్కర్లేదు.', 'Make ASKODOX your phone\'s main helper? Then the phone\'s assistant gesture opens ASKODOX from any app. No new phone needed.'),
              style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++)
            Card(
              key: ValueKey('askodoxPhoneOsStep-${steps[i].id}'),
              color: i == _step ? AskodoxLook.tealTint : null,
              child: ListTile(
                leading: Icon(_done(steps[i].id, os) ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: _done(steps[i].id, os) ? AskodoxLook.good : null),
                title: Text(te ? steps[i].te : askodoxWordsFor(steps[i].en), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([
                  te ? steps[i].whyTe : askodoxWordsFor(steps[i].whyEn),
                  if (i == _step && steps[i].id == 'battery') askodoxPhoneFixSteps('battery', os.maker, te: te),
                  if (i == _step && steps[i].id == 'assistant') askodoxPhoneOsSay('assistant', _family, te: te),
                ].join('\n')),
                onTap: () => setState(() => _step = i),
              ),
            ),
          const SizedBox(height: 8),
          Text(
              askodoxWords(te, 'ఎప్పుడైనా సెట్టింగ్స్‌లో ఆఫ్ చేయవచ్చు. మీ డేటా మీ అనుమతి లేకుండా ఎవరికీ వెళ్ళదు.', 'You can turn any of these off in Settings. Your data goes nowhere without your yes.'),
              style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 12),
          if (_stopped)
            Text(askodoxWords(te, 'సరే, ఇప్పటికి వదిలేశాను.', 'OK, stopped.'), key: const Key('askodoxPhoneOsStopped'))
          else if (current != null) ...[
            Text(
                current.id == 'launcher'
                    ? (askodoxWords(te, 'హోమ్ స్క్రీన్‌నే ASKODOX చేయాలా? (మీ ఇష్టం)', 'Make ASKODOX your home screen? (your choice)'))
                    : (te ? '${current.te} ఇప్పుడు సెట్ చేద్దామా?' : askodoxFill('Set up {0} now?', [current.en])),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: FilledButton(
                      key: const Key('askodoxPhoneOsYes'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: () => _yes(current.id),
                      child: Text(askodoxWords(te, 'అవును', 'Yes')))),
              const SizedBox(width: 8),
              // This one later, the next one now (the old "No" job, so its key stays on it)
              Expanded(
                  child: KeyedSubtree(
                      key: const Key('askodoxPhoneOsEdit'),
                      child: OutlinedButton(
                          key: const Key('askodoxPhoneOsNo'),
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size.fromHeight(56)),
                          onPressed: _next,
                          child: Text(askodoxWords(te, 'ఇది తర్వాత', 'This one later'), textAlign: TextAlign.center)))),
              const SizedBox(width: 8),
              // Not now, nothing lost (the old "Stop" job, so its key stays on it)
              Expanded(
                  child: OutlinedButton(
                      key: const Key('askodoxPhoneOsStop'),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size.fromHeight(56)),
                      onPressed: () {
                        askodoxHushGuide();
                        setState(() => _stopped = true);
                      },
                      child: Text(askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'), textAlign: TextAlign.center))),
            ]),
          ] else
            Text(askodoxWords(te, 'అయిపోయింది ✓', 'All done ✓'), key: const Key('askodoxPhoneOsDone')),
          if (os.launcher)
            TextButton(
                key: const Key('askodoxPhoneOsLauncherOff'),
                onPressed: () => ref.read(askodoxPhoneOsProvider.notifier).setLauncher(false),
                child: Text(askodoxWords(te, 'ASKODOX హోమ్ స్క్రీన్ ఆఫ్ చేయి', 'Turn off the ASKODOX home screen'))),
        ]),
      ),
    );
  }
}

/// Screen 2 (owner 2026-12-08): the OPTIONAL ASKODOX home screen. Greeting, ask box, the person's usual apps.
/// Back never leaves it (it is the home screen); "All apps" opens any app.
class AskodoxLauncherScreen extends ConsumerStatefulWidget {
  const AskodoxLauncherScreen({super.key});

  @override
  ConsumerState<AskodoxLauncherScreen> createState() => _LauncherState();
}

class _LauncherState extends ConsumerState<AskodoxLauncherScreen> {
  List<Map<String, String>> _apps = const [];
  bool _all = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final apps = await ref.read(askodoxPhoneOsProvider.notifier).apps();
      if (mounted) setState(() => _apps = apps);
    });
  }

  /// Phone, Camera and Messages first when the phone has them (by name, any maker).
  List<Map<String, String>> get _usual {
    const want = ['phone', 'dialer', 'camera', 'messages', 'whatsapp', 'phonepe', 'google pay', 'paytm'];
    final out = <Map<String, String>>[];
    for (final w in want) {
      final hit = _apps.where((a) => (a['label'] ?? '').toLowerCase().contains(w) && !out.contains(a));
      if (hit.isNotEmpty) out.add(hit.first);
      if (out.length >= 6) break;
    }
    return out;
  }

  void _ask() {
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.voice();
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _all ? _apps : _usual;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: ListView(key: const Key('askodoxLauncher'), padding: const EdgeInsets.all(16), children: [
            Text('ASKODOX phone', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            Text(askodoxWords(te, 'నమస్కారం', 'Hello'), style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                key: const Key('askodoxLauncherToday'),
                leading: const Icon(Icons.wb_sunny_outlined),
                title: Text(askodoxWords(te, 'ఈరోజు ఏం చేయాలి?', 'What is on today?')),
                subtitle: Text(askodoxWords(te, 'పేమెంట్లు, కాల్స్, బిల్లులు ఒకే చోట', 'Payments, calls, bills: one place')),
                onTap: () => context.go('/brief'),
              ),
            ),
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'మామూలు యాప్‌లు కూడా ఇక్కడే', 'Your usual apps are here too'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final a in list)
                ActionChip(
                    key: ValueKey('askodoxLauncherApp-${a['package']}'),
                    label: Text(a['label'] ?? ''),
                    onPressed: () => ref.read(askodoxPhoneOsProvider.notifier).openApp(a['package'] ?? '')),
              ActionChip(
                  key: const Key('askodoxLauncherPayments'),
                  label: Text(te ? 'Payments' : 'Payments'),
                  onPressed: () => context.go('/money')),
              ActionChip(
                  key: const Key('askodoxLauncherAllApps'),
                  label: Text(_all ? (askodoxWords(te, 'తక్కువ', 'Fewer')) : (askodoxWords(te, 'అన్ని యాప్‌లు', 'All apps'))),
                  onPressed: () => setState(() => _all = !_all)),
            ]),
            const SizedBox(height: 20),
            FilledButton.icon(
                key: const Key('askodoxLauncherAsk'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _ask,
                icon: const Icon(Icons.mic),
                label: Text(askodoxWords(te, 'ASKODOX ని అడగండి', 'Ask ASKODOX'))),
            TextButton(
                key: const Key('askodoxLauncherSettings'),
                onPressed: () => context.push('/phone-os'),
                child: Text(te ? 'ASKODOX home screen settings' : 'ASKODOX home screen settings')),
          ]),
        ),
      ),
    );
  }
}
