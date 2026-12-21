import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import 'phone_os.dart';
import '../../core/i18n/app_words.dart';

/// "Hey Asko" without pressing the mic (owner 2026-12-08, design "ఇప్పుడు / మారిస్తే"): ONLY while the Home chat is
/// on screen and idle. Another page, another app, a locked screen, a voice turn or a spoken reply = not listening.
/// Never in the background. The ear chip shows it is listening; a tap on it turns it off (and on again).
class AskodoxHeyAskoSwitch extends StateNotifier<bool> {
  AskodoxHeyAskoSwitch() : super(true) {
    unawaited(_load());
  }

  static const key = 'askodox.heyasko.on.v1';

  Future<void> _load() async {
    try {
      final on = (await SharedPreferences.getInstance()).getBool(key);
      if (on != null && mounted) state = on;
    } catch (_) {}
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await (await SharedPreferences.getInstance()).setBool(key, on);
    } catch (_) {}
  }
}

final askodoxHeyAskoOnProvider = StateNotifierProvider<AskodoxHeyAskoSwitch, bool>((ref) => AskodoxHeyAskoSwitch());

/// Should the ear listen right now? (pure, so tests can check every case)
bool askodoxEarShouldListen(
        {required bool switchOn, required bool idle, required bool appInFront, required bool pageInFront}) =>
    switchOn && idle && appInFront && pageInFront;

class AskodoxHeyAskoEar extends ConsumerStatefulWidget {
  const AskodoxHeyAskoEar({super.key, required this.idle, required this.lang, required this.onWake});

  /// The chat is not recording, sending or speaking.
  final bool idle;
  final String lang;
  final VoidCallback onWake;

  @override
  ConsumerState<AskodoxHeyAskoEar> createState() => _EarState();
}

class _EarState extends ConsumerState<AskodoxHeyAskoEar> with WidgetsBindingObserver {
  StreamSubscription<String>? _sub;
  bool _appInFront = true;
  bool _pageInFront = true;
  bool _listening = false;
  bool _unavailable = false;
  DateTime _lastWake = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _te => widget.lang == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = askodoxWakeHeard.stream.listen(_heard);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another tab / a page pushed on top = this chat is not in front.
    _pageInFront = TickerMode.valuesOf(context).enabled && (ModalRoute.of(context)?.isCurrent ?? true);
    _update();
  }

  @override
  void didUpdateWidget(covariant AskodoxHeyAskoEar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.idle != widget.idle || oldWidget.lang != widget.lang) _update(restart: oldWidget.lang != widget.lang);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInFront = state == AppLifecycleState.resumed;
    _update(notify: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sub?.cancel());
    if (_listening) unawaited(ref.read(askodoxPhoneOsProvider.notifier).wakeStop());
    super.dispose();
  }

  void _update({bool restart = false, bool notify = false}) {
    final want = askodoxEarShouldListen(
        switchOn: ref.read(askodoxHeyAskoOnProvider),
        idle: widget.idle,
        appInFront: _appInFront,
        pageInFront: _pageInFront);
    final os = ref.read(askodoxPhoneOsProvider.notifier);
    if (want && (!_listening || restart) && !_unavailable) {
      _listening = true;
      unawaited(os.wakeStart(widget.lang).then((ok) {
        if (!mounted) return;
        if (!ok) {
          setState(() {
            _listening = false;
            _unavailable = true; // no recogniser on this phone / mic not allowed: the chip hides
          });
        }
      }));
      if (notify && mounted) setState(() {});
    } else if (!want && _listening) {
      _listening = false;
      unawaited(os.wakeStop());
      if (notify && mounted) setState(() {});
    }
  }

  void _heard(String text) {
    if (!_listening || !askodoxIsWakeWord(text)) return;
    final now = DateTime.now();
    if (now.difference(_lastWake) < const Duration(seconds: 3)) return; // one wake per "Hey Asko"
    _lastWake = now;
    _listening = false;
    unawaited(ref.read(askodoxPhoneOsProvider.notifier).wakeStop().then((_) {
      // The recogniser lets go of the mic first; then the chat's own mic turn starts.
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (mounted) widget.onWake();
      });
    }));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(askodoxHeyAskoOnProvider);
    ref.listen<bool>(askodoxHeyAskoOnProvider, (previous, next) => _update(notify: true));
    if (_unavailable) return const SizedBox.shrink();
    final te = _te;
    final label = !on
        ? (askodoxWords(te, '"Hey Asko" ఆఫ్ · నొక్కితే ఆన్', '"Hey Asko" off · tap to turn on'))
        : _listening
            ? (askodoxWords(te, '"Hey Asko" అనండి', 'Say "Hey Asko"'))
            : (askodoxWords(te, '"Hey Asko" (ఇప్పుడు వినడం లేదు)', '"Hey Asko" (not listening now)'));
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: ActionChip(
          key: const Key('askodoxHeyAskoEar'),
          avatar: Icon(on ? Icons.hearing : Icons.hearing_disabled,
              size: 18, color: on && _listening ? AskodoxLook.accentText : AskodoxLook.muted),
          label: Text(label, style: const TextStyle(fontSize: 12.5)),
          tooltip: askodoxWords(te, 'నొక్కితే "Hey Asko" ఆన్ / ఆఫ్', 'Tap to turn "Hey Asko" on / off'),
          onPressed: () => unawaited(ref.read(askodoxHeyAskoOnProvider.notifier).set(!on)),
        ),
      ),
    );
  }
}
