import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/companion/companion_hub.dart' show AskodoxHubAction;
import '../../features/home/application/conversation_archive.dart'
    show AskodoxChatRequest, askodoxChatRequestProvider;
import '../../features/home/presentation/askodox_primary_home_screen.dart'
    show askodoxVoiceTranscriptionServiceProvider;
import '../../features/home/presentation/question_mic.dart'
    show askodoxMicClock, askodoxQuestionMicTargetsProvider, askodoxQuestionMicTriggerProvider;
import '../../features/phone_os/phone_os.dart';
import '../../services/voice_endpointing.dart' show askodoxMergeVoiceDraft, askodoxPageMicMax;
import 'askodox_chat_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/talk_lines.dart';

/// The Talk button on a page box (owner 2026-12-12): the same hands-free voice conversation as Home -- Home opens and
/// its talk mode starts (the centre Ask does the same).
void askodoxOpenTalkMode(BuildContext context, WidgetRef ref) {
  final router = GoRouter.maybeOf(context);
  // A sheet / dialog the box sits in closes first.
  if (ModalRoute.of(context) is PopupRoute) Navigator.of(context).pop();
  router?.go('/');
  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(AskodoxHubAction.voice);
}

/// Where the page box's mic is.
enum AskodoxBarMicPhase { idle, listening, reading }

/// A chat box for any page (owner 2026-12-12: every chat box looks and works like Home's Claude-style bar). It owns
/// its mic: the phone's own recogniser shows the words live in the reading box above the bar (the old recording +
/// server read when the phone cannot), X throws the words away, Stop puts them in the box, Send sends at once.
class AskodoxPageChatBar extends ConsumerStatefulWidget {
  const AskodoxPageChatBar({
    super.key,
    required this.onSend,
    this.lang = 'en',
    this.hint = '',
    this.keyPrefix = 'askodoxPageBar',
    this.fieldKey,
    this.micKey,
    this.sendKey,
    this.barKey,
    this.plusKey,
    this.eyeKey,
    this.alsoKeys = const {},
    this.controller,
    this.focusNode,
    this.enabled = true,
    this.leading,
    this.onPlus,
    this.eyeOn = true,
    this.onEye,
    this.onEyeLong,
    this.onCamera,
    this.onTalk,
    this.talk = true,
    this.multiline = false,
    this.maxLines = 4,
    this.clearOnSend = true,
    this.readingAbove = true,
    this.onPhase,
    this.onMic,
    this.onHeard,
    this.onWords,
    this.onLive,
    this.onChanged,
    this.maxLength,
    this.followCentre = false,
  });

  /// The words to send (never empty).
  final ValueChanged<String> onSend;
  final String lang;
  final String hint;
  final String keyPrefix;
  final Key? fieldKey;
  final Key? micKey;
  final Key? sendKey;
  final Key? barKey;
  final Key? plusKey;
  final Key? eyeKey;
  final Map<String, Key> alsoKeys;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool enabled;
  final Widget? leading;
  final VoidCallback? onPlus;
  final bool eyeOn;
  final ValueChanged<bool>? onEye;
  final VoidCallback? onEyeLong;
  final VoidCallback? onCamera;

  /// The page's own voice conversation; null = Home's hands-free talk ([askodoxOpenTalkMode]).
  final VoidCallback? onTalk;

  /// False = no Talk button (the round button is always Send).
  final bool talk;
  final bool multiline;
  final int maxLines;
  final bool clearOnSend;

  /// Show the reading box right above the bar (false = the page shows [AskodoxPageChatBarState.readingBox] itself).
  final bool readingAbove;

  /// Told when the mic starts / stops listening (a page can make room for the reading box).
  final ValueChanged<AskodoxBarMicPhase>? onPhase;

  /// The bar's microphone is open now: a page that speaks by itself stays silent, else it hears its own words.
  static final ValueNotifier<bool> listening = ValueNotifier(false);

  /// The page's own mic (e.g. the video page hands the voice back to Home's chat); null = the bar's own mic.
  final VoidCallback? onMic;

  /// Words that came from the mic (Stop or Send), before they are sent.
  final ValueChanged<String>? onHeard;

  /// Words from the mic, asked first: true = they were put somewhere else (the page box that holds the cursor), so
  /// they go neither into this bar's box nor out as a question.
  final bool Function(String words)? onWords;

  /// The words heard so far, while the person is still speaking (only when the phone can show them live).
  final ValueChanged<String>? onLive;

  /// Typed changes (not words put in by the mic).
  final ValueChanged<String>? onChanged;
  final int? maxLength;

  /// The centre Ask button records into THIS box while it shows (the video Q&A page), as the old question mic did.
  final bool followCentre;

  @override
  ConsumerState<AskodoxPageChatBar> createState() => AskodoxPageChatBarState();
}

class AskodoxPageChatBarState extends ConsumerState<AskodoxPageChatBar> {
  static const _device = MethodChannel('com.askodox.app/device');
  static const _sample = Duration(milliseconds: 200);

  TextEditingController? _ownController;
  TextEditingController get _box => widget.controller ?? (_ownController ??= TextEditingController());

  AskodoxBarMicPhase _phase = AskodoxBarMicPhase.idle;
  AskodoxBarMicPhase get phase => _phase;

  final List<double> _levels = [];
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);
  Timer? _timer;
  int _ticks = 0;
  bool _ending = false;

  // Live words (the phone's recogniser), as on Home.
  AskodoxLiveWords? _live;
  StreamSubscription<AskodoxLiveHeard>? _liveSub;
  double _liveLevel = 0;
  int _liveErrors = 0;
  Completer<void>? _liveFinal;
  bool _switching = false;

  bool get _te => widget.lang == 'te';
  StateController<int>? _targets;

  @override
  void initState() {
    super.initState();
    if (!widget.followCentre) return;
    final targets = ref.read(askodoxQuestionMicTargetsProvider.notifier);
    _targets = targets;
    Future.microtask(() => targets.state++);
    ref.listenManual<int>(askodoxQuestionMicTriggerProvider, (previous, next) {
      if (previous == null || next == previous || !mounted) return;
      if (_phase == AskodoxBarMicPhase.idle) {
        unawaited(start());
      } else if (_phase == AskodoxBarMicPhase.listening) {
        unawaited(finish(send: true));
      }
    });
  }

  @override
  void dispose() {
    final targets = _targets;
    if (targets != null) {
      Future.microtask(() {
        try {
          targets.state = targets.state > 0 ? targets.state - 1 : 0;
        } catch (_) {
          // The whole app scope is gone (shutdown).
        }
      });
    }
    _timer?.cancel();
    if (_phase == AskodoxBarMicPhase.listening) {
      AskodoxPageChatBar.listening.value = false;
      unawaited(_endLive());
      _device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null);
    }
    _tick.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  void _setPhase(AskodoxBarMicPhase p) {
    AskodoxPageChatBar.listening.value = p == AskodoxBarMicPhase.listening;
    if (!mounted) return;
    setState(() => _phase = p);
    widget.onPhase?.call(p);
  }

  void _say(String en, String te) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(_te ? te : askodoxInWords(en))));
  }

  void _send() {
    final text = _box.text.trim();
    if (text.isEmpty) {
      widget.focusNode?.requestFocus();
      return;
    }
    if (widget.clearOnSend) _box.clear();
    widget.focusNode?.unfocus();
    widget.onSend(text);
  }

  /// The mic: live words when the phone can, else the old recording.
  Future<void> start() async {
    if (_phase != AskodoxBarMicPhase.idle || !widget.enabled) return;
    _levels.clear();
    _ticks = 0;
    _ending = false;
    _setPhase(AskodoxBarMicPhase.listening);
    var live = false;
    try {
      await askodoxFreeMicForRecording();
      if (!mounted || _phase != AskodoxBarMicPhase.listening) return;
      live = await _startLive();
      if (!mounted || _phase != AskodoxBarMicPhase.listening) return;
      if (!live) {
        final ok = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': widget.lang}) ?? false;
        if (!ok) throw StateError('not started');
      }
    } on PlatformException catch (error) {
      await _endLive();
      _setPhase(AskodoxBarMicPhase.idle);
      if (error.code == 'mic_denied') {
        _say('Microphone permission is off. Allow it in Settings and try again.',
            askodoxTalk('మైక్రోఫోన్ అనుమతి లేదు. Settings లో అనుమతించి మళ్లీ ప్రయత్నించండి.'));
      } else {
        _say('The microphone could not start. Close other apps using it and tap the mic again.',
            'మైక్ మొదలవలేదు. మైక్ వాడుతున్న వేరే యాప్ మూసి, మైక్ మళ్లీ నొక్కండి.');
      }
      return;
    } catch (error) {
      await _endLive();
      _setPhase(AskodoxBarMicPhase.idle);
      // No mic bridge at all (tests, web) stays quiet, as the old page mic did.
      if (error is StateError) {
        _say('The microphone could not start. Close other apps using it and tap the mic again.',
            'మైక్ మొదలవలేదు. మైక్ వాడుతున్న వేరే యాప్ మూసి, మైక్ మళ్లీ నొక్కండి.');
      }
      return;
    }
    _timer?.cancel();
    _timer = Timer.periodic(_sample, (_) => unawaited(_sampleNow()));
  }

  Future<bool> _startLive() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    if (!askodoxLiveMicReady) {
      unawaited(askodoxCheckLiveMic());
      return false;
    }
    final os = ref.read(askodoxPhoneOsProvider.notifier);
    _live = AskodoxLiveWords();
    _liveLevel = 0;
    _liveErrors = 0;
    _liveSub = askodoxLiveHeard.stream.listen(_heard);
    final ok = await os.liveStart(widget.lang);
    if (!ok) {
      askodoxLiveMicBroken = true;
      await _endLive();
      return false;
    }
    return true;
  }

  Future<void> _endLive() async {
    final had = _live != null;
    _live = null;
    final sub = _liveSub;
    _liveSub = null;
    unawaited(sub?.cancel());
    if (had) {
      try {
        await ref.read(askodoxPhoneOsProvider.notifier).liveStop();
      } catch (_) {}
    }
  }

  void _heard(AskodoxLiveHeard e) {
    final words = _live;
    if (words == null || !mounted) return;
    final settling = _liveFinal;
    if (settling != null) {
      if (e.level != null) return;
      if (e.error == null) words.add(e.text, isFinal: e.isFinal);
      if ((e.error != null || e.isFinal) && !settling.isCompleted) settling.complete();
      return;
    }
    if (_ending || _phase != AskodoxBarMicPhase.listening) return;
    if (e.level != null) {
      _liveLevel = askodoxLiveLevel(e.level!);
      return;
    }
    if (e.error != null) {
      _liveErrors++;
      if (!words.heardAny && (askodoxLiveMicErrorIsFinal(e.error!) || _liveErrors >= 3)) {
        unawaited(_liveToRecording());
      }
      return;
    }
    words.add(e.text, isFinal: e.isFinal);
    _liveLevel = math.max(_liveLevel, 0.5);
    _tick.value++;
    widget.onLive?.call(words.text);
  }

  /// The phone's recogniser failed before any word: the same turn records the old way.
  Future<void> _liveToRecording() async {
    if (_live == null || _switching) return;
    askodoxLiveMicBroken = true;
    _switching = true;
    var started = false;
    try {
      await _endLive();
      if (!mounted || _ending || _phase != AskodoxBarMicPhase.listening) return;
      await askodoxFreeMicForRecording();
      started = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': widget.lang}) ?? false;
    } catch (_) {
      started = false;
    } finally {
      _switching = false;
    }
    if (!mounted || _ending || _phase != AskodoxBarMicPhase.listening) {
      if (started) _device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null);
      return;
    }
    if (!started) {
      _timer?.cancel();
      _setPhase(AskodoxBarMicPhase.idle);
      _say('The microphone could not start. Please try again.', askodoxTalk('మైక్ మొదలవలేదు. మళ్లీ ప్రయత్నించండి.'));
    }
  }

  Future<void> _sampleNow() async {
    if (_ending || _switching || _phase != AskodoxBarMicPhase.listening) return;
    double level;
    if (_live != null) {
      level = _liveLevel;
      _liveLevel *= 0.7;
    } else {
      int? raw;
      try {
        raw = await _device.invokeMethod<int>('voiceRecordingLevel');
      } catch (_) {
        raw = 0;
      }
      if (!mounted || _ending) return;
      if (raw == null) {
        // The phone stopped the recording itself (the app left the screen).
        _timer?.cancel();
        _setPhase(AskodoxBarMicPhase.idle);
        return;
      }
      final n = (raw / 12000).clamp(0.0, 1.0);
      level = n <= 0 ? 0 : math.sqrt(n);
    }
    _ticks++;
    _levels.add(level);
    if (_levels.length > askodoxChatBarWaveBars) _levels.removeAt(0);
    _tick.value++;
    if (_sample * _ticks >= askodoxPageMicMax) await finish(send: true);
  }

  double _barLevel(int i) {
    final index = i - (askodoxChatBarWaveBars - _levels.length);
    return index < 0 ? 0 : _levels[index];
  }

  /// X: nothing heard is kept.
  Future<void> cancel() async {
    if (_phase != AskodoxBarMicPhase.listening) return;
    _ending = true;
    _timer?.cancel();
    await _endLive();
    try {
      await _device.invokeMethod<Object?>('cancelVoiceRecording');
    } catch (_) {}
    _setPhase(AskodoxBarMicPhase.idle);
  }

  /// Stop ([send] false: the words go into the box to fix) or Send ([send] true: stop and send at once).
  Future<void> finish({required bool send}) async {
    if (_phase != AskodoxBarMicPhase.listening || _ending) return;
    _ending = true;
    _timer?.cancel();
    String? heard;
    final live = _live;
    if (live != null) {
      await _settle(live);
      await _endLive();
      heard = live.text;
      if (heard.isEmpty) {
        try {
          await _device.invokeMethod<Object?>('cancelVoiceRecording');
        } catch (_) {}
      }
    } else {
      String? path;
      try {
        path = await _device.invokeMethod<String>('stopVoiceRecording');
      } catch (_) {
        path = null;
      }
      if (!mounted) return;
      if (path != null && path.isNotEmpty) {
        _setPhase(AskodoxBarMicPhase.reading);
        heard = await ref.read(askodoxVoiceTranscriptionServiceProvider).transcribeFile(path, locale: widget.lang);
      }
    }
    if (!mounted) return;
    _setPhase(AskodoxBarMicPhase.idle);
    final words = (heard ?? '').trim();
    if (words.isEmpty) {
      _say('I did not catch that. Please try again or type.', askodoxTalk('మీ మాట అర్థం కాలేదు. మళ్లీ ప్రయత్నించండి లేదా టైప్ చేయండి.'));
      return;
    }
    if (widget.onWords?.call(words) ?? false) return;
    _box.text = askodoxMergeVoiceDraft(_box.text, words);
    _box.selection = TextSelection.collapsed(offset: _box.text.length);
    widget.onHeard?.call(words);
    if (send) {
      _send();
    } else {
      widget.focusNode?.requestFocus();
    }
  }

  Future<void> _settle(AskodoxLiveWords words) async {
    if (!words.pending) return;
    final done = Completer<void>();
    _liveFinal = done;
    try {
      final ok = await ref.read(askodoxPhoneOsProvider.notifier).liveFinish();
      if (ok && !done.isCompleted) {
        await Future.any([done.future, Future<void>.delayed(const Duration(milliseconds: 800))]);
      }
    } catch (_) {
    } finally {
      _liveFinal = null;
    }
  }

  /// The reading box (words heard so far), for a page that places it itself. No words yet = nothing (owner
  /// 2026-12-15): the bar's own wave / spinner already says it is listening / reading.
  Widget readingBox() => ValueListenableBuilder<int>(
        valueListenable: _tick,
        builder: (_, __, ___) => (_live?.text ?? '').trim().isEmpty
            ? const SizedBox.shrink()
            : AskodoxChatBarReading(
          key: Key('${widget.keyPrefix}Reading'),
          status: _phase == AskodoxBarMicPhase.reading
              ? (askodoxWords(_te, 'చదువుతున్నాను…', 'Reading…'))
              : (askodoxWords(_te, 'వింటున్నాను…', 'Listening…')),
          words: _live?.text ?? '',
          elapsed: _phase == AskodoxBarMicPhase.listening ? askodoxMicClock(_sample * _ticks) : '',
          wordsKey: Key('${widget.keyPrefix}ReadingWords'),
          elapsedKey: Key('${widget.keyPrefix}ReadingClock'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final bar = AskodoxChatBar(
      controller: _box,
      focusNode: widget.focusNode,
      te: _te,
      hint: widget.hint,
      keyPrefix: widget.keyPrefix,
      fieldKey: widget.fieldKey,
      micKey: widget.micKey,
      sendKey: widget.sendKey,
      barKey: widget.barKey,
      plusKey: widget.plusKey,
      eyeKey: widget.eyeKey,
      alsoKeys: widget.alsoKeys,
      enabled: widget.enabled,
      leading: widget.leading,
      onPlus: widget.onPlus,
      eyeOn: widget.eyeOn,
      onEye: widget.onEye,
      onEyeLong: widget.onEyeLong,
      onCamera: widget.onCamera,
      onMic: widget.onMic ?? () => unawaited(start()),
      onTalk: !widget.talk ? null : (widget.onTalk ?? () => askodoxOpenTalkMode(context, ref)),
      onSend: _send,
      multiline: widget.multiline,
      maxLines: widget.maxLines,
      onSubmitted: (_) => _send(),
      onChanged: widget.onChanged,
      maxLength: widget.maxLength,
      recording: _phase == AskodoxBarMicPhase.listening,
      reading: _phase == AskodoxBarMicPhase.reading,
      waveTick: _tick,
      waveLevel: _barLevel,
      onCancel: () => unawaited(cancel()),
      onStop: () => unawaited(finish(send: false)),
      onSendNow: () => unawaited(finish(send: true)),
    );
    // One Column always (the bar keeps its place in the tree when the reading box comes and goes).
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.readingAbove && _phase != AskodoxBarMicPhase.idle) readingBox(),
      bar,
    ]);
  }
}
