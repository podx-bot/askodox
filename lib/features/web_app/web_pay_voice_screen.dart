import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/net/while_in_front.dart';
import '../../services/push_registration.dart';
import '../../services/reply_speech_service.dart';
import '../pos/data/pos_repository.dart';
import 'web_bridge.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/page_loading.dart';
import 'web_pay_voice_logic.dart';

/// Payment voice on an iPhone (owner 2026-12-14, "సరే ఇది కూడా అటాచ్ చేయండి చూద్దాం ఎంతవరకు వర్కౌట్ అయిద్దో").
///
/// An iPhone cannot read other apps' SMS or notifications, so the money it hears about comes from the server: the
/// shop's own QR / payment link payments and the payments the shop's other phones reported. This page asks the
/// server every few seconds while it is open and speaks each new payment in ASKODOX's own voice. iPhone plays sound
/// only after a tap, so it starts with one "Voice on" tap, and it keeps the screen on while it listens.
class AskodoxWebPayVoiceScreen extends ConsumerStatefulWidget {
  const AskodoxWebPayVoiceScreen({super.key, this.shop});

  /// The shop to listen to (`?shop=`), else the first of the person's shops.
  final String? shop;

  @override
  ConsumerState<AskodoxWebPayVoiceScreen> createState() => _WebPayVoiceState();
}

class _WebPayVoiceState extends ConsumerState<AskodoxWebPayVoiceScreen> with WidgetsBindingObserver {
  static const _every = Duration(seconds: 6);

  final _tracker = AskodoxWebPayVoiceTracker();
  final _speech = const ReplySpeechService();
  List<AskodoxJson> _shops = const [];
  String? _shopId;
  String? _loadError;
  bool _loading = true;
  bool _on = false;
  bool _screenOn = false;
  bool _speaking = false;
  bool _busy = false;
  late final _again = AskodoxWhileInFront(_every, _poll, page: this);
  String _lastText = '';
  String _lastAmount = '';
  String _voiceProblem = '';
  String _pushLine = '';

  bool get _te => Localizations.localeOf(context).languageCode != 'en';
  String get _lang => Localizations.localeOf(context).languageCode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadShops();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _again.stop();
    askodoxWebLetScreenSleep();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The browser lets go of the screen lock when the page is hidden: take it again when the page is back.
    if (state == AppLifecycleState.resumed && _on) {
      askodoxWebKeepScreenOn().then((ok) {
        if (mounted) setState(() => _screenOn = ok);
      });
      _poll();
    }
  }

  Future<void> _loadShops() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final shops = await ref.read(askodoxPosRepositoryProvider).businesses();
      if (!mounted) return;
      final wanted = widget.shop;
      setState(() {
        _shops = shops;
        _shopId = shops.any((s) => s['id'] == wanted) ? wanted : (shops.isEmpty ? null : '${shops.first['id']}');
        _loading = false;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = e.message(_te);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = _te ? 'షాపుల లిస్ట్ రాలేదు. మళ్ళీ నొక్కండి.' : 'Could not load your shops. Tap again.';
        });
      }
    }
  }

  /// "అవును": the tap iPhone needs before any sound, the screen lock, then listening.
  Future<void> _turnOn() async {
    final sound = await askodoxWebUnlockSound();
    final screen = await askodoxWebKeepScreenOn();
    if (!mounted) return;
    _tracker.reset();
    setState(() {
      _on = true;
      _screenOn = screen;
      _voiceProblem = (kIsWeb && !sound)
          ? (_te
              ? 'ఈ బ్రౌజర్ సౌండ్‌కి అనుమతి ఇవ్వలేదు. ఫోన్ పక్కన ఉన్న సైలెంట్ స్విచ్ ఆఫ్ చేసి, మళ్ళీ "వాయిస్ ఆన్" నొక్కండి.'
              : 'The browser did not allow sound. Turn off the silent switch and tap "Voice on" again.')
          : '';
    });
    _again.stop();
    _again.start(now: true);
  }

  /// "ముగించు" (end the running listening, three-answers rule): stops listening and lets the screen sleep.
  Future<void> _turnOff() async {
    _again.stop();
    await askodoxWebLetScreenSleep();
    if (mounted) {
      setState(() {
        _on = false;
        _screenOn = false;
      });
    }
  }

  Future<void> _poll() async {
    final id = _shopId;
    if (!_on || id == null || _busy) return;
    _busy = true;
    try {
      final data = await ref.read(askodoxPosRepositoryProvider).paymentEvents(id, limit: 20);
      final fresh = _tracker.fresh(askodoxPosList(data['events']));
      for (final e in fresh) {
        if (!mounted || !_on) break;
        await _say(askodoxWebPayVoiceText(e, _lang), amount: askodoxWebPayVoiceAmount(e));
      }
    } catch (_) {
      // A missed look is fine: the next one in a few seconds sees the same payments (nothing is marked as heard).
    } finally {
      _busy = false;
    }
  }

  Future<void> _say(String text, {String amount = ''}) async {
    if (text.isEmpty) return;
    setState(() {
      _lastText = text;
      _lastAmount = amount;
      _speaking = true;
    });
    // Only ASKODOX's own server voice (owner: one voice everywhere). If it does not come, the words stay on screen.
    final audio = await _speech.sarvamAudio(text, locale: _lang, engine: 'elevenlabs', timeout: const Duration(seconds: 20));
    final played = audio != null && await askodoxWebPlay(audio);
    if (!mounted) return;
    setState(() {
      _speaking = false;
      _voiceProblem = played
          ? ''
          : (_te
              ? 'వాయిస్ రాలేదు, పైన రాసి చూపించాను. ఇంటర్నెట్ చూడండి, లేదా "వాయిస్ ఆన్" మళ్ళీ నొక్కండి.'
              : 'The voice did not come, so it is written above. Check the internet or tap "Voice on" again.');
    });
  }

  Future<void> _testVoice() async {
    if (!_on) await askodoxWebUnlockSound();
    await _say(_te ? 'ASKODOX పేమెంట్ వాయిస్ ఈ ఫోన్‌లో పని చేస్తోంది.' : 'ASKODOX payment voice is working on this phone.');
  }

  Future<void> _notifications() async {
    final state = await ref.read(askodoxPushRegistrationProvider).sync();
    if (!mounted) return;
    setState(() => _pushLine = switch (state) {
          AskodoxPushState.registered => _te
              ? 'నోటిఫికేషన్లు ఆన్ అయ్యాయి. పేజీ మూసినా డబ్బు వచ్చినప్పుడు రాసిన నోటిఫికేషన్ వస్తుంది (వాయిస్ కాదు).'
              : 'Notifications are on. With this page closed, a written notification comes (no voice).',
          AskodoxPushState.permissionDenied => _te
              ? 'నోటిఫికేషన్ అనుమతి ఇవ్వలేదు. iPhone Settings > ASKODOX > Notifications లో ఆన్ చేయొచ్చు.'
              : 'Permission was not given. You can turn it on in iPhone Settings > ASKODOX > Notifications.',
          AskodoxPushState.signedOut => _te ? 'ముందు సైన్ ఇన్ అవ్వండి.' : 'Sign in first.',
          AskodoxPushState.notConfigured => _te
              ? 'iPhone నోటిఫికేషన్లు ఇంకా సెటప్ కాలేదు (మా వైపు పని). అప్పటి వరకు ఈ పేజీ తెరిచి ఉంచితేనే వాయిస్.'
              : 'iPhone notifications are not set up yet (our side). Until then, keep this page open.',
          AskodoxPushState.failed => _te ? 'నోటిఫికేషన్ సెటప్ కాలేదు. తర్వాత మళ్ళీ నొక్కండి.' : 'Could not set up. Try later.',
        });
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final theme = Theme.of(context);
    final iphone = askodoxWebIsIos();
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'iPhone పేమెంట్ వాయిస్' : 'iPhone payment voice')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!kIsWeb)
              _Note(te
                  ? 'ఈ పేజీ iPhone వెబ్ యాప్ కోసం. ఈ ఫోన్‌లో "పేమెంట్ వాయిస్" పేజీ వాడండి.'
                  : 'This page is for the iPhone web app. On this phone use the "Payment voice" page.'),
            if (iphone && !askodoxWebIsStandalone())
              _Note(
                te
                    ? 'ముందు ASKODOX ని Home Screen కి పెట్టండి. అప్పుడే నోటిఫికేషన్లు వస్తాయి.'
                    : 'Add ASKODOX to the Home Screen first. Only then can notifications come.',
                action: TextButton(
                  onPressed: () => context.push('/payment-voice/iphone-setup'),
                  child: Text(te ? 'ఎలా?' : 'How?'),
                ),
              ),
            if (_loading) const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading()),
            if (_loadError != null)
              _Note(_loadError!, action: TextButton(onPressed: _loadShops, child: Text(te ? 'మళ్ళీ' : 'Again'))),
            if (!_loading && _loadError == null && _shops.isEmpty)
              _Note(te
                  ? 'మీకు ఇంకా షాప్ లేదు. ముందు షాప్ తెరవండి, అప్పుడు దాని పేమెంట్లు ఇక్కడ వినిపిస్తాయి.'
                  : 'You have no shop yet. Open a shop first; its payments will be spoken here.'),
            if (_shops.length > 1)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in _shops)
                    ChoiceChip(
                      label: Text('${s['name'] ?? s['id']}'),
                      selected: _shopId == s['id'],
                      onSelected: (_) {
                        setState(() => _shopId = '${s['id']}');
                        _tracker.reset();
                      },
                    ),
                ],
              ),
            if (_shopId != null) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _on
                            ? (te ? 'వింటోంది. డబ్బు వస్తే వెంటనే చెబుతాను.' : 'Listening. I will say it when money comes.')
                            : (te ? 'ఈ iPhone లో పేమెంట్ వాయిస్ ఆన్ చేయాలా?' : 'Turn on payment voice on this iPhone?'),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        if (!_on)
                          FilledButton.icon(
                            key: const Key('web-pay-voice-on'),
                            onPressed: _turnOn,
                            icon: const Icon(Icons.volume_up),
                            label: Text(te ? 'అవును, వాయిస్ ఆన్' : 'Yes, voice on'),
                          ),
                        if (!_on)
                          OutlinedButton(
                            onPressed: () => context.canPop() ? context.pop() : context.go('/'),
                            child: Text(te ? 'కాదు' : 'No'),
                          ),
                        OutlinedButton.icon(
                          key: const Key('web-pay-voice-stop'),
                          onPressed: _on ? _turnOff : null,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: Text(te ? 'ముగించు' : 'End'),
                        ),
                        TextButton(onPressed: _speaking ? null : _testVoice, child: Text(te ? 'వాయిస్ టెస్ట్' : 'Test voice')),
                      ]),
                      if (_lastText.isNotEmpty) ...[
                        const Divider(height: 24),
                        if (_lastAmount.isNotEmpty) Text(_lastAmount, style: theme.textTheme.headlineMedium),
                        Text(_lastText),
                      ],
                      if (_voiceProblem.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_voiceProblem, style: TextStyle(color: theme.colorScheme.error)),
                      ],
                    ],
                  ),
                ),
              ),
              if (_on)
                _Note(_screenOn
                    ? (te
                        ? 'స్క్రీన్ ఆన్‌లోనే ఉంటుంది. ఫోన్‌ని ఛార్జింగ్‌లో పెట్టి స్టాండ్ మీద ఉంచండి.'
                        : 'The screen stays on. Keep the phone charging on a stand.')
                    : (te
                        ? 'ఈ iPhone స్క్రీన్ ఆన్ పెట్టలేకపోయాను. Settings > Display & Brightness > Auto-Lock > Never పెట్టి, ఛార్జింగ్‌లో స్టాండ్ మీద ఉంచండి.'
                        : 'Could not keep this screen on. Set Settings > Display & Brightness > Auto-Lock > Never and keep it charging on a stand.')),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _notifications,
                icon: const Icon(Icons.notifications_active_outlined),
                label: Text(te ? 'పేజీ మూసినప్పుడు నోటిఫికేషన్ కావాలా?' : 'Notification when this page is closed?'),
              ),
              if (_pushLine.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_pushLine)),
            ],
            const SizedBox(height: 16),
            Text(te ? 'iPhone లో కుదరనివి' : 'What an iPhone cannot do', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final line in askodoxWebIphoneLimits(te)) Text('• $line'),
          ],
        ),
      ),
    );
  }
}

/// The plain list of what Apple does not allow a web app on iPhone (shown here and on the setup page).
List<String> askodoxWebIphoneLimits(bool te) => te
    ? const [
        'వేరే యాప్‌ల SMS, నోటిఫికేషన్లు (PhonePe, GPay, బ్యాంక్) iPhone చదవనివ్వదు. అందుకే వాయిస్ సర్వర్ నుండి వస్తుంది: మీ QR / పేమెంట్ లింక్, మీ షాప్‌లోని Android ఫోన్లు విన్న పేమెంట్లు.',
        'ఈ పేజీ తెరిచి ఉంటేనే వాయిస్. పేజీ మూస్తే రాసిన నోటిఫికేషన్ మాత్రమే.',
        'కాల్స్‌కి జవాబు ఇవ్వడం, కాల్‌లో వాయిస్ వినిపించడం కుదరదు.',
        'కెమెరా AI, కెమెరా కళ్ళు బ్యాక్‌గ్రౌండ్‌లో నడవవు.',
      ]
    : const [
        'An iPhone does not let any app read other apps\' SMS or notifications (PhonePe, GPay, bank), so the voice comes from the server: your QR / payment link and the payments your shop\'s Android phones heard.',
        'The voice speaks only while this page is open. With it closed, only a written notification.',
        'It cannot answer calls or speak during a call.',
        'Camera AI and camera eyes do not run in the background.',
      ];

class _Note extends StatelessWidget {
  const _Note(this.text, {this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [Expanded(child: Text(text)), if (action != null) action!]),
        ),
      );
}
