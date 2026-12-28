import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/app_settings_provider.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../location/application/location_controller.dart';
import '../pos/data/pos_payment_alerts.dart';
import '../pos/data/pos_repository.dart' show AskodoxJson;
import '../pos/domain/voice_language.dart';
import 'pay_voice_first_logic.dart';
import 'pay_voice_memory.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// PAYMENT VOICE FIRST (owner 2026-12-13): the guided payment voice setup that opens right after sign-in, before the
/// introduction. ONE step on the screen, spoken; the taps numbered with the exact button words; three answers only
/// (owner 2026-12-20: no ఆపు): అవును (do it), సరిచెయ్యి (the step's other way: pick the apps by hand, the grey-switch
/// way, App info, the volume first, or "this one later"), కాదు (stop -- nothing lost, asked again tomorrow). Steps the
/// phone can check move on BY THEMSELVES when the person comes back from Android's settings page.
class AskodoxPayVoiceFirstScreen extends ConsumerStatefulWidget {
  const AskodoxPayVoiceFirstScreen({super.key, this.next = '/', this.reason = 'first'});

  /// Where to go when the setup ends or the person says కాదు (the introduction for a new person, else Home).
  final String next;

  /// `first` | `broken` (Home found a finished setup whose voice stopped).
  final String reason;

  @override
  ConsumerState<AskodoxPayVoiceFirstScreen> createState() => _PayVoiceFirstState();
}

class _PayVoiceFirstState extends ConsumerState<AskodoxPayVoiceFirstScreen> with WidgetsBindingObserver {
  late final AskodoxPaymentAlertsBridge _bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
  AskodoxJson _status = const {};
  Set<String> _confirmed = {};
  final Set<String> _putOff = {};
  final Map<String, int> _tries = {};
  bool _loading = true;
  bool _busy = false;
  bool _left = false;
  bool _askHeard = false;
  bool _notHeard = false;
  bool _grey = false;
  String _lastSaid = '';
  String _donePrefix = ''; // "అయింది ✓" said together with the next step (a new line would cut it off)
  String? _openedFor; // the step whose Android page is open: coming back re-checks it

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return const ['te', 'hi', 'en'].contains(code) ? code : 'en';
  }

  String get _maker => '${_status['maker'] ?? ''}';
  bool get _direct => _status['listenerPageDirect'] == true;

  List<AskodoxPayVoiceStep> get _steps => askodoxPayVoiceSteps(_status, confirmed: _confirmed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_recheck());
  }

  Future<void> _load() async {
    final status = await _bridge.status();
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    if (askodoxPayVoiceUnavailable(status)) {
      _leave(); // web / iPhone / a test: nothing to set up, go straight on
      return;
    }
    setState(() {
      _status = status;
      _confirmed = (prefs.getStringList(askodoxPayVoiceConfirmedKey) ?? const []).toSet();
      _loading = false;
    });
    final mem = askodoxPayVoiceRemembered(prefs);
    final today = askodoxPayVoiceDay(DateTime.now());
    if (mem.askedDay != today) await askodoxPayVoiceKeep(prefs, mem..askedDay = today); // opened straight from sign-up too
    if (mounted) await _afterChange();
  }

  /// An Android page is about to open for [step]. A small phone may close ASKODOX behind it: the next start goes on here.
  Future<void> _leavesFor(String step) async {
    _openedFor = step;
    final mem = await _memory();
    await _saveMemory(mem..awayAt = DateTime.now().millisecondsSinceEpoch);
  }

  /// Back from an Android page (or after a step): read the phone again and say the next thing.
  Future<void> _recheck() async {
    if (_loading || _left) return;
    final before = _openedFor;
    final status = await _bridge.status();
    if (!mounted || status['unavailable'] == true) return;
    setState(() => _status = status);
    if (before != null) {
      _openedFor = null;
      final mem = await _memory();
      if (mem.awayAt > 0) await _saveMemory(mem..awayAt = 0);
      if (!mounted) return;
      final step = _steps.where((s) => s.id == before).firstOrNull;
      if (step != null && step.done) {
        _donePrefix = askodoxWords(_te, 'అయింది ✓. ', 'Done ✓. ');
      } else if (before == 'access' && (_tries['access'] ?? 0) >= 2) {
        setState(() => _grey = true); // the switch may be grey (Android 13+ restricted settings)
      }
    }
    await _afterChange();
  }

  /// Keeps the memory and the spoken line in step with what is on screen.
  Future<void> _afterChange() async {
    final steps = _steps;
    if (steps.isNotEmpty && askodoxPayVoiceMainDone(steps)) {
      final mem = await _memory();
      if (mem.doneAt == 0 || mem.stops != 0) {
        mem
          ..doneAt = mem.doneAt == 0 ? DateTime.now().millisecondsSinceEpoch : mem.doneAt
          ..stops = 0;
        await _saveMemory(mem);
      }
    }
    final next = askodoxPayVoiceNext(steps, _putOff);
    final prefix = _donePrefix;
    _donePrefix = '';
    if (next == null) {
      _speak('$prefix${_doneLine()}');
    } else if (_grey && next.id == 'access') {
      _speak('$prefix${askodoxPayVoiceSpoken('grey', maker: _maker, te: _te)}');
    } else if (!_askHeard) {
      _speak('$prefix${askodoxPayVoiceSpoken(next.id, maker: _maker, te: _te, reason: widget.reason, direct: _direct)}');
    }
  }

  void _speak(String line, {bool force = false}) {
    if (!askodoxPayVoiceFirstSpeaks || line.isEmpty || (!force && line == _lastSaid)) return;
    _lastSaid = line;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _lang).catchError((_) {}));
  }

  Future<AskodoxPayVoiceMemory> _memory() async => askodoxPayVoiceRemembered(await SharedPreferences.getInstance());

  Future<void> _saveMemory(AskodoxPayVoiceMemory m) async => askodoxPayVoiceKeep(await SharedPreferences.getInstance(), m);

  Future<void> _confirm(String id) async {
    _confirmed = {..._confirmed, id};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(askodoxPayVoiceConfirmedKey, _confirmed.toList());
  }

  /// The voice language to start with: the app's language, else the region's (location), else the phone's.
  String _voiceLanguage() {
    String? place;
    String? chosen;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      if (container.exists(locationControllerProvider)) place = container.read(locationControllerProvider).displayLocation;
      chosen = container.read(appSettingsProvider).locale?.languageCode;
    } catch (_) {}
    return askodoxSuggestedVoiceLanguage(
        chosen: chosen ?? _lang, place: place, device: WidgetsBinding.instance.platformDispatcher.locale.languageCode);
  }

  /// అవును on a step: do it (or open the exact Android page for it).
  Future<void> _yes(AskodoxPayVoiceStep step) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _tries[step.id] = (_tries[step.id] ?? 0) + 1;
      switch (step.id) {
        case 'on':
          var base = '';
          var token = '';
          try {
            base = ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '';
            final session = ref.read(authSessionProvider);
            token = session.user == null ? '' : (session.tokenPlaceholder ?? '');
          } catch (_) {}
          await askodoxSwitchOnMyPhoneVoice(_bridge, language: _voiceLanguage(), baseUrl: base, token: token);
          _openedFor = 'on';
          await _recheck();
        case 'access':
          await _leavesFor('access');
          await (_grey ? _bridge.openAppDetails() : _bridge.openListenerSettings());
        case 'battery':
          await _leavesFor('battery');
          await _bridge.openBatterySettings();
        case 'autostart':
          // The phone cannot check this page: opening it counts as done (owner 2026-12-09: no "done" button to press).
          await _confirm('autostart');
          await _leavesFor('autostart');
          await _bridge.openAutostartSettings();
        default:
          await _bridge.speakTest(100, personal: true);
          if (mounted) {
            setState(() {
              _askHeard = true;
              _notHeard = false;
            });
          }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "This step later; the next one now" (సరిచెయ్యి on a step the phone cannot check). It is asked again next time
  /// (and stays on the My phone list).
  Future<void> _later(AskodoxPayVoiceStep step) async {
    setState(() {
      _putOff.add(step.id);
      _grey = false;
    });
    await _afterChange();
  }

  /// సరిచెయ్యి on a step: the step's other way (see [askodoxPayVoiceEditLabel]).
  Future<void> _edit(AskodoxPayVoiceStep step) async {
    if (_busy) return;
    switch (step.id) {
      case 'on':
        // Pick the money apps by hand on the My phone page; coming back re-reads the phone.
        final router = GoRouter.maybeOf(context);
        if (router == null) return _later(step);
        _openedFor = 'on';
        await router.push('/me/payments/phone');
        await _recheck();
      case 'access':
        // The grey switch (Android 13+ restricted settings) way, or back to the usual page.
        setState(() => _grey = !_grey);
        await _afterChange();
      case 'battery':
        await _leavesFor('battery');
        await _bridge.openAppDetails();
      case 'sound':
        // Raise the volume first: the volume panel + what to check, then అవును plays the test again.
        setState(() {
          _askHeard = false;
          _notHeard = true;
        });
        unawaited(_bridge.showVolume());
        _speak(askodoxPayVoiceNotHeardTaps(te: _te).join('. '));
      default:
        await _later(step);
    }
  }

  /// The test voice: heard -> done; not heard -> the volume panel + what to check, then అవును again.
  Future<void> _heard(bool heard) async {
    if (heard) {
      await _confirm('sound');
      if (mounted) setState(() => _askHeard = false);
      _donePrefix = askodoxWords(_te, 'అయింది ✓. ', 'Done ✓. ');
      await _afterChange();
      return;
    }
    setState(() {
      _askHeard = false;
      _notHeard = true;
    });
    unawaited(_bridge.showVolume());
    _speak(askodoxPayVoiceNotHeardTaps(te: _te).join('. '));
  }

  /// కాదు: stop now, nothing lost. Home asks again tomorrow (once a week after three కాదు in a row).
  Future<void> _stop() async {
    askodoxHushGuide();
    await askodoxPayVoiceSaidNo(await SharedPreferences.getInstance(), DateTime.now()); // the strip on Home keeps quiet too
    _leave();
  }

  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    final router = GoRouter.maybeOf(context);
    if (router == null) {
      Navigator.of(context).maybePop();
      return;
    }
    router.go(widget.next.isEmpty ? '/' : widget.next);
  }

  String _doneLine() {
    final left = _steps.where((s) => !s.done).length;
    if (left == 0) {
      return askodoxWords(_te, 'అయిపోయింది ✓ ఇక ప్రతి పేమెంట్ ఈ ఫోన్ గట్టిగా చెబుతుంది. ఏ బ్యాంక్, ఏ UPI యాప్ అయినా సరే.', 'All set ✓ This phone now says every payment aloud. Any bank, any UPI app.');
    }
    return askodoxWords(_te, 'ఇప్పటికి సరిపోతుంది ✓ మిగతాది సెట్టింగ్స్‌లో "పేమెంట్ వాయిస్" పేజీలో ఎప్పుడైనా చేసుకోవచ్చు.', 'Good for now ✓ The rest can be done any time in Settings, on the "Payment voice" page.');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_stop()); // the phone's Back = కాదు (nothing lost)
      },
      child: Scaffold(
        key: const Key('askodoxPayVoiceFirst'),
        backgroundColor: AskodoxLook.bg,
        body: SafeArea(
          child: _loading
              ? const AskodoxPageLoading()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                  child: _body(te),
                ),
        ),
      ),
    );
  }

  Widget _body(bool te) {
    final steps = _steps;
    final next = askodoxPayVoiceNext(steps, _putOff);
    final done = steps.where((s) => s.done).length;
    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(askodoxWords(te, 'పేమెంట్ వాయిస్', 'Payment voice'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
      const SizedBox(height: 6),
      LinearProgressIndicator(
          key: const Key('askodoxPayVoiceFirstProgress'),
          value: steps.isEmpty ? 1 : done / steps.length,
          minHeight: 6,
          borderRadius: BorderRadius.circular(6)),
      const SizedBox(height: 4),
      Text(te ? '$done / ${steps.length} అయ్యాయి' : askodoxFill('{0} of {1} done', [done, steps.length]),
          style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
    ]);
    if (next == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        const Spacer(),
        Text(_doneLine(),
            key: const Key('askodoxPayVoiceFirstDone'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
        const Spacer(),
        _big(askodoxWords(te, 'అవును, ముందుకు', 'Yes, go on'), const Key('askodoxPayVoiceFirstContinue'), _leave),
      ]);
    }
    final grey = _grey && next.id == 'access';
    final shown = grey ? 'grey' : next.id;
    final taps = _askHeard
        ? <String>[]
        : (_notHeard && next.id == 'sound')
            ? askodoxPayVoiceNotHeardTaps(te: te)
            : askodoxPayVoiceTaps(shown, maker: _maker, te: te, direct: _direct);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      const SizedBox(height: 18),
      Expanded(
        child: ListView(children: [
          Text(_askHeard ? (askodoxWords(te, '"100 రూపాయలు అందాయి" వినిపించిందా?', 'Did you hear "100 rupees received"?'))
                  : askodoxPayVoiceTitle(shown, te: te, reason: widget.reason),
              key: const Key('askodoxPayVoiceFirstTitle'),
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
          const SizedBox(height: 8),
          if (!_askHeard)
            Text(askodoxPayVoiceWhy(shown, te: te), style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          const SizedBox(height: 14),
          for (var i = 0; i < taps.length; i++)
            Container(
              key: ValueKey('askodoxPayVoiceFirstTap-$i'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                  color: AskodoxLook.cardA,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AskodoxLook.line)),
              child: Text('${askodoxWords(te, 'స్టెప్', 'Step')} ${i + 1}:  ${taps[i]}',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
            ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('askodoxPayVoiceFirstSayAgain'),
              onPressed: () => _speak(
                  _askHeard ? (askodoxWords(te, 'వినిపించిందా?', 'Did you hear it?'))
                      : askodoxPayVoiceSpoken(shown, maker: _maker, te: te, reason: widget.reason, direct: _direct),
                  force: true),
              child: Text(askodoxWords(te, '🔊 మళ్లీ చెప్పు', '🔊 Say it again')),
            ),
          ),
        ]),
      ),
      if (_askHeard) ...[
        _big(askodoxWords(te, 'అవును, వినిపించింది', 'Yes, I heard it'), const Key('askodoxPayVoiceFirstHeardYes'), () => _heard(true)),
        const SizedBox(height: 10),
        // not heard = fix the volume (the old "No, I did not")
        _plain(askodoxWords(te, 'వినిపించలేదు', 'I did not hear it'), const Key('askodoxPayVoiceFirstHeardNo'),
            () => _heard(false)),
      ] else ...[
        _big(askodoxWords(te, 'అవును', 'Yes'), const Key('askodoxPayVoiceFirstYes'), _busy ? null : () => _yes(next)),
        const SizedBox(height: 10),
        // the step's other way; 'askodoxPayVoiceFirstNo' kept on it (it carries the old "this step later" job too)
        KeyedSubtree(
          key: const Key('askodoxPayVoiceFirstEdit'),
          child: _plain(askodoxPayVoiceEditLabel(next.id, te: te, grey: grey), const Key('askodoxPayVoiceFirstNo'),
              () => unawaited(_edit(next))),
        ),
      ],
      const SizedBox(height: 6),
      TextButton(
        key: const Key('askodoxPayVoiceFirstStop'),
        onPressed: _stop,
        child: Text(_askHeard ? (askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now')) : (askodoxWords(te, 'కాదు', 'No')),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      ),
    ]);
  }

  Widget _big(String label, Key key, VoidCallback? onTap) => FilledButton(
        key: key,
        style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(58), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      );

  Widget _plain(String label, Key key, VoidCallback onTap) => OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      );
}
