import 'dart:async';

import 'package:flutter/material.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../guide/in_app_guide.dart' show askodoxHushGuide;
import '../../phone_os/phone_os.dart' show askodoxFreeMicForRecording;
import '../../../core/ui/ui_switches.dart';
import '../../../services/voice_endpointing.dart' show AskodoxVoiceEndpointer, VoiceEndpointDecision, askodoxPageMicMax;
import 'askodox_primary_home_screen.dart' show askodoxVoiceTranscriptionServiceProvider;
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';

/// The recording red, kept in ONE place (stop icon + the running clock).
Color get _stopRed => AskodoxLook.adapt(const Color(0xFFCF1D17));

/// How many screens with their own question mic are showing (the video Q&A
/// page). While one is, the centre ASKODOX mic records INTO that question
/// instead of closing the page and going back to Main Chat (phone finding).
final askodoxQuestionMicTargetsProvider = StateProvider<int>((ref) => 0);

/// Each increment toggles the visible question mic (start / stop).
final askodoxQuestionMicTriggerProvider = StateProvider<int>((ref) => 0);

/// The time shown under the stop button while recording ("0:42").
String askodoxMicClock(Duration elapsed) {
  final s = elapsed.inSeconds < 0 ? 0 : elapsed.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Records a spoken question in-app (the same native recorder + Sarvam-first
/// transcription as Main Chat) and hands the words to [onText]. Tap to
/// start, tap again to stop; stops by itself only after [maxDuration]. While it records, the time spoken so far
/// shows under the stop button, so the person sees it is still listening.
class AskodoxQuestionMic extends ConsumerStatefulWidget {
  const AskodoxQuestionMic({super.key, required this.onText, this.lang = 'en',
      this.maxDuration = askodoxPageMicMax, this.followCentre = true, this.always = false, this.autoStart = false, this.onPhase, this.recordingInk, this.big = false, this.stopWhenQuiet, this.onTrouble});

  /// A short answer (a name): stops by itself after this much quiet once something was said. Null = the person's own tap ends it.
  final Duration? stopWhenQuiet;

  /// What went wrong, told to the page (which can say it aloud) instead of a passing line at the bottom.
  final ValueChanged<String>? onTrouble;

  /// The one big mic of a page (the name at sign-in): its signs are drawn larger; the button's own size comes from its theme.
  final bool big;

  /// The stop icon and the clock on a dark box, where the red cannot be read; null = the recording red.
  final Color? recordingInk;

  final ValueChanged<String> onText;
  final String lang;
  final Duration maxDuration;

  /// False for a mic beside one form box (several on a page): the centre Ask button never starts it.
  final bool followCentre;

  /// True for a mic that is part of a CHAT or the Ask sheet: it stays when the mics inside pages are switched off
  /// (`askodoxPageMicsOn`, owner 2026-11-26).
  final bool always;

  /// Start listening as soon as it is shown (the bubble's write page opens already listening).
  final bool autoStart;

  /// Told 'recording' / 'reading' / 'idle' so a sheet can show plainly that it is listening.
  final ValueChanged<String>? onPhase;

  @override
  ConsumerState<AskodoxQuestionMic> createState() => _AskodoxQuestionMicState();
}

enum _MicPhase { idle, recording, transcribing }

class _AskodoxQuestionMicState extends ConsumerState<AskodoxQuestionMic> {
  static const _device = MethodChannel('com.askodox.app/device');
  _MicPhase _phase = _MicPhase.idle;
  Timer? _limit;
  Timer? _tick;
  Timer? _listen;
  final _clock = Stopwatch();
  late final StateController<int> _targets;
  bool _shown = true;

  bool get _te => widget.lang == 'te';

  @override
  void initState() {
    super.initState();
    _targets = ref.read(askodoxQuestionMicTargetsProvider.notifier);
    _shown = widget.always || askodoxPageMicsOn;
    if (widget.autoStart && _shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _phase == _MicPhase.idle) unawaited(_start());
      });
    }
    if (!widget.followCentre || !_shown) return;
    Future.microtask(() => _targets.state++);
    ref.listenManual<int>(askodoxQuestionMicTriggerProvider, (previous, next) {
      if (previous != null && next != previous && mounted) unawaited(_toggle());
    });
  }

  @override
  void dispose() {
    _limit?.cancel();
    _tick?.cancel();
    _listen?.cancel();
    if (_phase == _MicPhase.recording) {
      _device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null);
    }
    final targets = _targets;
    if (!widget.followCentre || !_shown) {
      super.dispose();
      return;
    }
    Future.microtask(() {
      try {
        targets.state = targets.state > 0 ? targets.state - 1 : 0;
      } catch (_) {
        // The whole app scope is gone (shutdown): nothing to give back.
      }
    });
    super.dispose();
  }

  void _say(String en, String te) {
    final page = widget.onTrouble;
    if (page != null) return page(_te ? te : askodoxInWords(en));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(_te ? te : askodoxInWords(en))));
  }

  Future<void> _toggle() async {
    switch (_phase) {
      case _MicPhase.transcribing:
        return;
      case _MicPhase.recording:
        await _stop();
      case _MicPhase.idle:
        await _start();
    }
  }

  void _tell(_MicPhase phase) => widget.onPhase?.call(switch (phase) {
        _MicPhase.recording => 'recording',
        _MicPhase.transcribing => 'reading',
        _MicPhase.idle => 'idle',
      });

  Future<void> _start() async {
    askodoxHushGuide(); // a line still being said, or its next part, never talks into the person's own words
    setState(() => _phase = _MicPhase.recording);
    _tell(_MicPhase.recording);
    var silent = false; // permission (own message) or no mic bridge at all (tests, web)
    bool? started;
    try {
      await askodoxFreeMicForRecording();
      started = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': askodoxMicLanguage(widget.lang)});
    } on PlatformException catch (error) {
      started = false;
      if (error.code == 'mic_denied') {
        silent = true;
        _say('Microphone permission is off. Allow it in Settings and try again.',
            askodoxTalk('మైక్రోఫోన్ అనుమతి లేదు. Settings లో అనుమతించి మళ్లీ ప్రయత్నించండి.'));
      }
    } catch (_) {
      started = false;
      silent = true;
    }
    if (!mounted) return;
    if (started != true) {
      setState(() => _phase = _MicPhase.idle);
      _tell(_MicPhase.idle);
      if (!silent) {
        _say('The microphone could not start. Close other apps using it and tap the mic again.',
            'మైక్ మొదలవలేదు. మైక్ వాడుతున్న వేరే యాప్ మూసి, మైక్ మళ్లీ నొక్కండి.');
      }
      return;
    }
    _limit = Timer(widget.maxDuration, () => unawaited(_stop()));
    _clock
      ..reset()
      ..start();
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _phase == _MicPhase.recording) setState(() {});
    });
    final quiet = widget.stopWhenQuiet;
    if (quiet == null) return;
    final ear = AskodoxVoiceEndpointer(
      calibration: const Duration(milliseconds: 300),
      silenceAfterSpeech: quiet,
      noSpeechTimeout: const Duration(seconds: 7),
      maxDuration: widget.maxDuration,
      minimumSpeech: const Duration(milliseconds: 250),
    );
    _listen?.cancel();
    _listen = Timer.periodic(const Duration(milliseconds: 150), (timer) async {
      int? level;
      try {
        level = await _device.invokeMethod<int>('voiceRecordingLevel');
      } catch (_) {
        level = null;
      }
      if (level == null) return timer.cancel(); // no levels on this phone: a tap ends it
      if (!mounted || !timer.isActive || _phase != _MicPhase.recording) return;
      if (ear.add(level, _clock.elapsed) != VoiceEndpointDecision.keepRecording) unawaited(_stop());
    });
  }

  Future<void> _stop() async {
    _limit?.cancel();
    _tick?.cancel();
    _listen?.cancel();
    _clock.stop();
    if (_phase != _MicPhase.recording) return;
    setState(() => _phase = _MicPhase.transcribing);
    _tell(_MicPhase.transcribing);
    String? path;
    try {
      path = await _device.invokeMethod<String>('stopVoiceRecording');
    } catch (_) {
      path = null;
    }
    String? text;
    if (path != null && path.isNotEmpty) {
      text = await ref.read(askodoxVoiceTranscriptionServiceProvider).transcribeFile(path, locale: askodoxMicLanguage(widget.lang));
    }
    if (!mounted) return;
    setState(() => _phase = _MicPhase.idle);
    _tell(_MicPhase.idle);
    if (text == null || text.trim().isEmpty) {
      _say('I did not catch that. Please try again or type.', askodoxTalk('మీ మాట అర్థం కాలేదు. మళ్లీ ప్రయత్నించండి లేదా టైప్ చేయండి.'));
      return;
    }
    widget.onText(text.trim());
  }

  @override
  Widget build(BuildContext context) => !_shown
      ? const SizedBox.shrink()
      : IconButton(
        key: const Key('askodoxQuestionMic'),
        // Always a full finger-size button (Screen Auditor 2026-12-05: 40 px in the Profile search bar).
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        tooltip: _phase == _MicPhase.recording ? (askodoxWords(_te, 'ముగించు', 'Stop')) : (askodoxWords(_te, 'మాట్లాడండి', 'Speak')),
        onPressed: _phase == _MicPhase.transcribing ? null : _toggle,
        icon: switch (_phase) {
          _MicPhase.transcribing =>
            SizedBox.square(dimension: widget.big ? 36 : 18, child: const CircularProgressIndicator(strokeWidth: 2)),
          _MicPhase.recording => Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.stop_circle_rounded, color: widget.recordingInk ?? _stopRed, size: widget.big ? 42 : 20),
              Text(askodoxMicClock(_clock.elapsed),
                  key: const Key('askodoxQuestionMicClock'),
                  style: TextStyle(fontSize: widget.big ? 15 : 12, height: 1.1, fontWeight: FontWeight.w700, color: widget.recordingInk ?? _stopRed)),
            ]),
          _MicPhase.idle => const Icon(Icons.mic_rounded),
        },
      );
}
