import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/voice_endpointing.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/eye_bar.dart';
import '../money_home/money_home_store.dart' show askodoxMyShopsProvider, askodoxPickShop;
import '../phone_os/phone_os.dart' show askodoxFreeMicForRecording, askodoxMicAsks;
import '../reel_machine/reel_machine_logic.dart' show askodoxReelChoiceOf;
import 'brownie_face.dart';
import 'buddy_api.dart';
import 'buddy_logic.dart';
import 'buddy_store.dart';
import 'buddy_widgets.dart';
import 'own_pet.dart';
import '../../core/i18n/app_words.dart';

/// The friend's own mic: a child's short "hi" counts (0.25 s), it stops 1.2 s after the words end, 8 s at most.
AskodoxVoiceEndpointer askodoxBuddyEndpointer() => AskodoxVoiceEndpointer(
      calibration: const Duration(milliseconds: 300),
      silenceAfterSpeech: const Duration(milliseconds: 1200),
      noSpeechTimeout: const Duration(seconds: 6),
      maxDuration: const Duration(seconds: 8),
      minimumSpeech: const Duration(milliseconds: 250),
    );

/// A question on the page that the person answers with అవును / కాదు, or అవును / మళ్ళీ చేయి / కాదు when [edit]
/// (by tap or on the eye bar; owner 2026-12-20: no ఆపు -- a heard "stop" is a కాదు).
class _Ask {
  const _Ask(this.id, this.question, {this.edit = false, this.value = ''});
  final String id;
  final String question;

  /// Shows మళ్ళీ చేయి (the share question: make the video again).
  final bool edit;
  final String value;
}

enum _Busy { none, listening, thinking, playing, eating, video, music }

/// `/me/buddy` -- the talking friend (owner 2026-12-12, docs/designs/askodox-buddy).
class AskodoxBuddyScreen extends ConsumerStatefulWidget {
  const AskodoxBuddyScreen({super.key, this.start = ''});

  /// `feed` = the morning hello's yes (the food chips are open); `pet` = "your pet's video is ready" was tapped.
  final String start;

  @override
  ConsumerState<AskodoxBuddyScreen> createState() => _AskodoxBuddyScreenState();
}

class _AskodoxBuddyScreenState extends ConsumerState<AskodoxBuddyScreen> with WidgetsBindingObserver {
  static const _device = MethodChannel('com.askodox.app/device');
  static const _pattern = '/me/buddy';

  final _player = AskodoxBuddyPlayer();
  final _tickle = AskodoxBuddyTickle();
  final _clock = Stopwatch();
  final _played = Stopwatch();
  AskodoxVoiceEndpointer _ear = askodoxBuddyEndpointer();
  Timer? _micPoll, _poseTimer, _moodTimer, _actLimit;
  int _moods = 0;
  double _clipVolume = 1;
  bool _clipRepeats = false;
  bool _clipMoves = true;

  String _pose = 'idle';
  double _level = 0;
  String _bubble = '';
  String _note = '';
  _Busy _busy = _Busy.none;
  bool _feeding = false;
  String _eating = ''; // the video of what Brownie is doing now
  Completer<void>? _eaten;
  int _turn = 0; // a new tap, a new recording or leaving the app ends the talk that was going on
  bool _forVideo = false;
  bool _restAsked = false;
  double _strokeAt = 0;
  bool _patting = false;
  _Ask? _ask;
  String _picked = ''; // the animal being looked at in the picker
  File? _clip;
  VideoPlayerController? _clipPlayer;

  String get _lang => askodoxBuddyLang(Localizations.localeOf(context).languageCode);
  String _t(String en, String te, String hi) => _lang == 'te' ? te : (_lang == 'hi' ? hi : en);
  AskodoxBuddyApi get _api => AskodoxBuddyApi(ref.read(askodoxSignedApiProvider));
  AskodoxBuddyState get _me => ref.read(askodoxBuddyProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _feeding = widget.start == 'feed';
    _played.start();
    unawaited(_clearOldClips());
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_opened()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AskodoxEyeBarWords.release(_pattern, _onWords);
    _micPoll?.cancel();
    _poseTimer?.cancel();
    _moodTimer?.cancel();
    _actLimit?.cancel();
    unawaited(_player.stop());
    if (_busy == _Busy.listening || _busy == _Busy.music) {
      _device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null);
    }
    unawaited(_dropClip());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _turn++; // the answer never starts speaking in the background
      unawaited(_player.stop());
      _ate();
      setState(() {
        if (_busy == _Busy.thinking || _busy == _Busy.playing || _busy == _Busy.eating) _busy = _Busy.none;
        _eating = '';
        _pose = 'idle';
        _level = 0;
        if (_bubble == '...') _bubble = '';
      });
      if (_busy == _Busy.listening || _busy == _Busy.music) unawaited(_cancelListening());
    }
  }

  Future<void> _opened() async {
    // The chat's reply voice stops: two voices never talk at once.
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
    final me = _me;
    if (widget.start == 'pet' && me.mode != 'kids') {
      if (mounted) await askodoxShowOwnPet(context, _lang);
      return;
    }
    if (me.picked) {
      unawaited(AskodoxBuddyPictures.instance.warm(me.animal));
      if (!_feeding) await _say('hello', clip: 'tail');
    }
  }

  // --- answers by voice on the eye bar ----------------------------------------------------------------------

  void _setAsk(_Ask? ask) {
    setState(() => _ask = ask);
    if (ask == null) {
      AskodoxEyeBarWords.release(_pattern, _onWords);
    } else {
      AskodoxEyeBarWords.take(_pattern, _onWords);
    }
  }

  /// The bare words of the మళ్ళీ చేయి button (nothing longer: it lets the present video go).
  static const _againSaid = {'మళ్ళీ చేయి', 'మళ్లీ చేయి', 'మళ్ళీ చెయ్యి', 'మళ్లీ చెయ్యి', 'మళ్ళీ', 'మళ్లీ', 'make again', 'again', 'फिर से बनाओ', 'फिर से'};

  void _onWords(String text) {
    final said = text.toLowerCase().replaceAll(RegExp(r'[.,!?।]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final again = (_ask?.edit ?? false) && (_againSaid.contains(said) || said == _againWord.toLowerCase());
    final choice = again ? 'edit' : askodoxReelChoiceOf(text);
    if (choice.isNotEmpty && _ask != null) unawaited(_answer(choice));
  }

  Future<void> _answer(String choice) async {
    final ask = _ask;
    if (ask == null) return;
    _setAsk(null);
    final notifier = ref.read(askodoxBuddyProvider.notifier);
    switch (ask.id) {
      case 'pick':
        if (choice == 'yes') {
          await notifier.pick(ask.value);
          unawaited(AskodoxBuddyPictures.instance.warm(ask.value));
          setState(() => _picked = '');
          await _say('hello');
        } else {
          setState(() => _picked = '');
        }
      case 'video':
        if (choice == 'yes') await _startListening(forVideo: true);
      case 'share':
        if (choice == 'yes') {
          await _share();
        } else if (choice == 'edit') {
          // మళ్ళీ చేయి: this clip goes, and a new 10 second video starts (say the line again).
          await _dropClip();
          if (mounted) await _startListening(forVideo: true);
        } else {
          await _dropClip();
          setState(() => _note = _t(askodoxWordsFor('The video is gone from this phone.'), 'వీడియో ఈ ఫోన్ నుంచి తీసేశాను.',
              'वीडियो इस फ़ोन से हटा दिया।'));
        }
      case 'kids_off':
        if (choice == 'yes') await notifier.setMode(ask.value);
      case 'rest':
        if (choice == 'yes') {
          await _say('bye');
          if (mounted) context.pop();
        }
    }
  }

  // --- talking ------------------------------------------------------------------------------------------------

  /// One of the fixed lines; [clip] = what Brownie does while she says it.
  Future<void> _say(String line, {String clip = ''}) async {
    final me = _me;
    if (!me.picked) return;
    final turn = ++_turn;
    final pose = line.startsWith('giggle') || line == 'enough' || line == 'pat' ? 'laugh' : (line == 'yum' ? 'eat' : 'talk');
    setState(() {
      _bubble = askodoxBuddyLine(line, _lang);
      _pose = pose;
    });
    final audio = await _api.line(me.animal, me.mode, line, _lang);
    if (!mounted || turn != _turn || _busy != _Busy.none) return; // the person went on: never talk over them
    if (clip.isNotEmpty && me.animal == askodoxBrownie && _ask == null) {
      await _perform(clip, audio: audio, words: askodoxBuddyLine(line, _lang), pose: pose);
      if (!mounted || turn != _turn) return;
    } else if (audio != null) {
      setState(() => _busy = _Busy.playing);
      await _player.play(audio, _lang, (level) {
        if (mounted) setState(() => _level = level);
      });
      if (!mounted || turn != _turn) return;
      setState(() => _busy = _Busy.none);
    }
    _settle(audio == null ? 2200 : 400);
  }

  /// Back to the waiting pose after a moment (sleepy when the belly is low).
  void _settle(int afterMs) {
    _poseTimer?.cancel();
    _poseTimer = Timer(Duration(milliseconds: afterMs), () {
      if (!mounted || _busy != _Busy.none) return;
      setState(() {
        _pose = ref.read(askodoxBuddyProvider.notifier).bellyNow() <= 30 ? 'sleepy' : 'idle';
        _level = 0;
      });
      _waitForMood();
    });
  }

  String _micNote() => _t(askodoxWordsFor('The mic did not start. Allow the microphone for ASKODOX and tap again.'),
      'మైక్ మొదలవ్వలేదు. ASKODOX కి మైక్ అనుమతి ఇచ్చి మళ్ళీ నొక్కండి.',
      'माइक शुरू नहीं हुआ। ASKODOX को माइक की अनुमति देकर फिर दबाओ।');

  Future<void> _startListening({bool forVideo = false}) async {
    if (!mounted || _busy != _Busy.none) return;
    _moodTimer?.cancel();
    final turn = ++_turn;
    await _player.stop();
    bool? started;
    try {
      await askodoxFreeMicForRecording();
      started = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': _lang});
    } catch (_) {
      started = false;
    }
    if (!mounted || turn != _turn) {
      // The page was left while the mic was starting: it never stays on.
      if (started == true) unawaited(_device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null));
      return;
    }
    if (started != true) {
      setState(() => _note = _micNote());
      return;
    }
    _ear = askodoxBuddyEndpointer();
    _clock
      ..reset()
      ..start();
    setState(() {
      _forVideo = forVideo;
      _busy = _Busy.listening;
      _note = '';
      _pose = 'idle';
      _bubble = _t(askodoxWordsFor('I am listening... say something!'), 'వింటున్నాను... ఏదైనా చెప్పు!', 'सुन रही हूँ... कुछ बोलो!');
    });
    _micPoll?.cancel();
    _micPoll = Timer.periodic(const Duration(milliseconds: 150), (_) => unawaited(_micTick()));
  }

  Future<void> _micTick() async {
    if (_busy != _Busy.listening) return;
    int amplitude = 0;
    try {
      amplitude = await _device.invokeMethod<int>('voiceRecordingLevel') ?? 0;
    } catch (_) {}
    if (!mounted || _busy != _Busy.listening) return;
    setState(() => _level = (amplitude / 12000).clamp(0.0, 1.0));
    if (_ear.add(amplitude, _clock.elapsed) != VoiceEndpointDecision.keepRecording) unawaited(_stopListening());
  }

  Future<void> _cancelListening() async {
    _micPoll?.cancel();
    try {
      await _device.invokeMethod<Object?>('cancelVoiceRecording');
    } catch (_) {}
    if (mounted) setState(() => _busy = _Busy.none);
  }

  Future<void> _stopListening() async {
    if (_busy != _Busy.listening) return;
    _micPoll?.cancel();
    final turn = _turn;
    setState(() => _busy = _Busy.thinking);
    String? path;
    try {
      path = await _device.invokeMethod<String>('stopVoiceRecording');
    } catch (_) {}
    Uint8List? recording;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      try {
        recording = await file.readAsBytes();
      } catch (_) {}
      try {
        await file.delete(); // the person's voice never stays on the phone either
      } catch (_) {}
    }
    if (!mounted || turn != _turn) return;
    if (recording == null || recording.isEmpty || !_ear.heardSpeech) {
      setState(() {
        _busy = _Busy.none;
        _bubble = _t(askodoxWordsFor('I did not hear you. Tap and say it a little louder!'), 'నాకు వినిపించలేదు. నొక్కి కొంచెం గట్టిగా చెప్పు!',
            'मुझे सुनाई नहीं दिया। दबाकर थोड़ा ज़ोर से बोलो!');
      });
      return;
    }
    if (_forVideo) {
      await _makeVideo(recording);
    } else {
      await _talkBack(recording);
    }
  }

  /// The friend answers, and does what was asked (owner 2026-12-17: no need to say the words back first). Only when no
  /// answer came (today's answers are over, the net or our side failed) it says the words back in its funny voice.
  Future<void> _talkBack(Uint8List recording) async {
    final me = _me;
    final turn = ++_turn;
    setState(() => _bubble = '...');
    final heard = await _api.answer(recording, me.animal, me.mode,
        name: me.nameIn(_lang), lang: Localizations.localeOf(context).languageCode);
    if (!mounted || turn != _turn) return;
    final answer = heard.value;
    if (answer != null) {
      await _reply(answer, turn);
    } else if (heard.miss == AskodoxBuddyMiss.noVoice || heard.miss == AskodoxBuddyMiss.dayDone) {
      setState(() {
        _busy = _Busy.none;
        _bubble = _missWords(heard.miss);
      });
      return;
    } else {
      final out = await _api.voice(recording, me.animal, me.mode);
      if (!mounted || turn != _turn) return;
      if (out.value == null) {
        setState(() {
          _busy = _Busy.none;
          _bubble = _missWords(out.miss);
        });
        return;
      }
      await _speak(out.value!, '');
    }
    if (!mounted || turn != _turn) return;
    setState(() => _busy = _Busy.none);
    _settle(300);
    _maybeRest();
  }

  Future<void> _reply(AskodoxBuddyAnswer answer, int turn) async {
    final brownie = _me.animal == askodoxBrownie;
    var act = answer.act;
    if (brownie && askodoxBuddyFoods[askodoxBrownie]!.any((food) => food.clip == act)) {
      final out = await ref.read(askodoxBuddyProvider.notifier).feed();
      if (!mounted || turn != _turn) return;
      if (!out.ate) act = ''; // the tummy is full: only the words
    }
    if (act == 'my_music') {
      if (answer.audio != null) await _speak(answer.audio!, answer.text);
      if (!mounted || turn != _turn) return;
      await _danceToMusic();
    } else if (act == 'own_pet') {
      if (answer.audio != null) await _speak(answer.audio!, answer.text);
      if (!mounted || turn != _turn) return;
      setState(() => _busy = _Busy.none);
      if (_me.mode != 'kids') await askodoxShowOwnPet(context, _lang);
    } else if (brownie && act.isNotEmpty) {
      await _perform(act, audio: answer.audio, words: answer.text);
    } else if (answer.audio != null) {
      await _speak(answer.audio!, answer.text, pose: answer.serious ? 'idle' : 'talk');
    } else {
      setState(() => _bubble = answer.text);
    }
  }

  Future<void> _speak(AskodoxBuddyAudio audio, String words, {String pose = 'talk'}) async {
    setState(() {
      _busy = _Busy.playing;
      _pose = pose;
      _bubble = words;
    });
    await _player.play(audio, _lang, (level) {
      if (mounted) setState(() => _level = level);
    });
  }

  String _missWords(AskodoxBuddyMiss? miss) {
    switch (miss) {
      case AskodoxBuddyMiss.noVoice:
        return _t(askodoxWordsFor('I did not hear any words. Say it again!'), 'మాటలు వినిపించలేదు. మళ్ళీ చెప్పు!', 'कोई बात सुनाई नहीं दी। फिर से बोलो!');
      case AskodoxBuddyMiss.dayDone:
        return _t(askodoxWordsFor('I am tired for today. Let us play again tomorrow!'), 'ఈ రోజుకి అలసిపోయాను. రేపు మళ్ళీ ఆడదాం!',
            'आज के लिए थक गई। कल फिर खेलेंगे!');
      case AskodoxBuddyMiss.busy:
        return _t(askodoxWordsFor('Many people are talking now. Try again in a minute.'), 'ఇప్పుడు చాలామంది మాట్లాడుతున్నారు. ఒక నిమిషంలో మళ్ళీ నొక్కు.',
            'अभी बहुत लोग बात कर रहे हैं। एक मिनट में फिर दबाओ।');
      case AskodoxBuddyMiss.offline:
      case null:
        return _t(askodoxWordsFor('No internet now. Check the internet and tap again.'), 'ఇప్పుడు నెట్ లేదు. నెట్ చూసి మళ్ళీ నొక్కు.',
            'अभी नेट नहीं है। नेट देखकर फिर दबाओ।');
    }
  }

  /// Kids mode: after 20 minutes the friend asks for a rest (once).
  void _maybeRest() {
    if (_me.mode != 'kids' || _restAsked || _played.elapsed < askodoxBuddyKidsRest) return;
    _restAsked = true;
    unawaited(_say('rest'));
    _setAsk(_Ask('rest', _t(askodoxWordsFor('Shall we finish for now?'), 'ఇప్పటికి ముగిద్దామా?', 'अभी के लिए रुकें?')));
  }

  // --- feed and tickle ----------------------------------------------------------------------------------------

  Future<void> _feed(AskodoxBuddyFood food) async {
    await _stopAct();
    if (!mounted) return;
    if (_busy != _Busy.none) return;
    final turn = ++_turn;
    final out = await ref.read(askodoxBuddyProvider.notifier).feed();
    if (!mounted || turn != _turn) return;
    setState(() => _feeding = false);
    if (out.ate) {
      if (_me.animal == askodoxBrownie && food.clip.isNotEmpty) await _perform(food.clip, pose: 'eat'); // no words over the food
      if (!mounted || turn != _turn) return;
      setState(() => _pose = 'eat');
      await _say(out.full ? 'full' : 'yum', clip: 'tail');
    } else {
      await _say('full');
    }
    _maybeRest();
  }

  /// Brownie does it: her video plays once, with her voice over it when there is one. A video that does not come (no net,
  /// not on the server yet) leaves her talking or laughing as before.
  Future<void> _perform(String clip, {AskodoxBuddyAudio? audio, String words = '', String pose = 'talk', double volume = 1}) async {
    final turn = _turn;
    _setAsk(null);
    await _dropClip(); // a finished video may still stand in her place
    if (audio == null) await _player.stop();
    if (!mounted || turn != _turn) return;
    _moodTimer?.cancel();
    final shown = _eaten = Completer<void>();
    final goesOn = audio != null && askodoxBrownieGoesOn.contains(clip); // as long as the song, the speech or the beat
    setState(() {
      _busy = _Busy.eating;
      _eating = clip;
      _clipVolume = audio == null ? volume : 0.25;
      _clipRepeats = goesOn;
      _clipMoves = true;
      _pose = pose;
      _bubble = words;
    });
    _actLimit?.cancel();
    _actLimit = Timer(Duration(seconds: goesOn ? 45 : 15), () {
      if (!shown.isCompleted) shown.complete(); // the face never told: the page goes on
    });
    final seen = shown.future.then((_) {
      if (_eaten == shown) _actLimit?.cancel();
      if (mounted && _eaten == shown) setState(() => _eating = ''); // her voice may still go on
    });
    await Future.wait([
      seen,
      if (audio != null)
        _player.play(audio, _lang, (level) {
          if (mounted) setState(() => _level = level);
        }).then((_) {
          if (goesOn && !shown.isCompleted) shown.complete();
        }),
    ]);
    if (!mounted || _eaten != shown) return;
    setState(() {
      if (_busy == _Busy.eating) _busy = _Busy.none;
    });
  }

  /// "I make the music, you dance" (owner 2026-12-18): the mic is only a measure of loudness here; she dances while there is
  /// sound and stands still when it stops. The recording is thrown away, never sent.
  Future<void> _danceToMusic() async {
    _setAsk(null);
    await _dropClip();
    if (!mounted) return;
    final turn = ++_turn;
    bool? started;
    try {
      await askodoxFreeMicForRecording();
      started = await _device.invokeMethod<bool>('startVoiceRecording', {'languageCode': _lang});
    } catch (_) {
      started = false;
    }
    if (!mounted || turn != _turn) {
      if (started == true) unawaited(_device.invokeMethod<Object?>('cancelVoiceRecording').catchError((_) => null));
      return;
    }
    if (started != true) {
      setState(() {
        _busy = _Busy.none;
        _note = _micNote();
      });
      _settle(200);
      return;
    }
    final asks = askodoxMicAsks;
    final music = AskodoxBrownieMusic();
    final clock = Stopwatch()..start();
    _moodTimer?.cancel();
    setState(() {
      _busy = _Busy.music;
      _eating = 'dance';
      _clipVolume = 0;
      _clipRepeats = true;
      _clipMoves = false;
      _pose = 'idle';
      _bubble = _t(askodoxWordsFor('Clap, drum or sing: I dance to it!'), 'చప్పట్లు కొట్టు, డప్పు కొట్టు, పాడు: దానికి డ్యాన్స్ వేస్తాను!',
          'ताली बजाओ, ढोल बजाओ या गाओ: मैं उस पर नाचूँगी!');
    });
    _micPoll?.cancel();
    _micPoll = Timer.periodic(const Duration(milliseconds: 120), (timer) async {
      var amplitude = 0;
      try {
        amplitude = await _device.invokeMethod<int>('voiceRecordingLevel') ?? 0;
      } catch (_) {}
      if (!mounted || _busy != _Busy.music) return;
      if (asks != askodoxMicAsks) return _endMusic(mine: false); // another mic was pressed: it has the recorder now
      final dance = music.hear(amplitude, clock.elapsed);
      if (dance == null) {
        unawaited(_endMusic());
      } else if (dance != _clipMoves) {
        setState(() => _clipMoves = dance);
      }
    });
  }

  Future<void> _endMusic({bool mine = true}) async {
    if (_busy != _Busy.music) return;
    _turn++;
    _micPoll?.cancel();
    if (mine) await _cancelListening();
    if (!mounted) return;
    setState(() {
      _busy = _Busy.none;
      _eating = '';
      _clipMoves = true;
      _bubble = '';
    });
    _settle(200);
    _maybeRest();
  }

  /// A tap never waits for a video to end: what she is doing stops and the page is free.
  Future<void> _stopAct() async {
    if (_busy == _Busy.music) return _endMusic();
    if (_busy != _Busy.eating) return;
    _turn++;
    final shown = _eaten;
    _eaten = null;
    if (shown != null && !shown.isCompleted) shown.complete();
    setState(() {
      _busy = _Busy.none;
      _eating = '';
      _bubble = '';
      _level = 0;
    });
    await _player.stop();
  }

  /// Left alone for a while she does something by herself (a few times, quietly; any touch starts the wait again).
  void _waitForMood() {
    _moodTimer?.cancel();
    if (_me.animal != askodoxBrownie || _moods >= 6) return;
    _moodTimer = Timer(const Duration(seconds: 20), () async {
      if (!mounted || _busy != _Busy.none || _ask != null || _feeding || _clipPlayer != null) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
      final clip = askodoxBrownieMood(DateTime.now().hour, ref.read(askodoxBuddyProvider.notifier).bellyNow(), _moods++);
      await _perform(clip, pose: 'idle', volume: 0.3);
      if (mounted && _busy == _Busy.none) _settle(200);
    });
  }

  /// Something else opens over the friend: no voice, and no late answer.
  Future<void> _hush() {
    _turn++;
    if (_bubble == '...') setState(() => _bubble = '');
    return _player.stop();
  }

  void _ate() {
    final eaten = _eaten;
    if (eaten != null && !eaten.isCompleted) eaten.complete();
  }

  /// [pat] = stroked on the head: she closes her eyes and enjoys it, anywhere else tickles.
  Future<void> _tap({bool pat = false}) async {
    if (_busy == _Busy.music) return _endMusic();
    if (_busy == _Busy.listening || _busy == _Busy.video || _busy == _Busy.thinking) return;
    final stroked = pat && _me.animal == askodoxBrownie;
    if (stroked && _patting) return; // stroking on and on: she goes on enjoying it
    final line = stroked ? 'pat' : _tickle.tap(DateTime.now());
    if (line == null) return;
    await _stopAct();
    if (!mounted) return;
    _turn++;
    await _player.stop();
    if (!mounted) return;
    setState(() => _busy = _Busy.none);
    _patting = stroked;
    await _say(line, clip: stroked ? 'pat' : (line == 'enough' ? 'angry' : 'tickle'));
    if (stroked) _patting = false;
    _maybeRest();
  }

  // --- the video ----------------------------------------------------------------------------------------------

  Future<void> _makeVideo(Uint8List recording) async {
    final me = _me;
    setState(() {
      _busy = _Busy.video;
      _bubble = _t(askodoxWordsFor('Making your video...'), 'నీ వీడియో చేస్తున్నాను...', 'तुम्हारा वीडियो बना रही हूँ...');
    });
    var businessId = '';
    if (me.mode == 'shop') {
      final shops = ref.read(askodoxMyShopsProvider).valueOrNull ?? const [];
      businessId = '${askodoxPickShop(shops, null)?['id'] ?? ''}';
    }
    final out = await _api.video(recording,
        animal: me.animal, mode: me.mode, name: me.nameIn(_lang), lang: _lang, businessId: businessId);
    if (!mounted) return;
    final bytes = out.value;
    if (bytes == null) {
      setState(() {
        _busy = _Busy.none;
        _bubble = _missWords(out.miss);
      });
      return;
    }
    await _dropClip();
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/buddy_${DateTime.now().millisecondsSinceEpoch}.mp4');
      await file.writeAsBytes(bytes, flush: true);
      final controller = VideoPlayerController.file(file);
      await controller.initialize();
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _clip = file;
        _clipPlayer = controller;
        _busy = _Busy.none;
        _bubble = '';
      });
    } catch (_) {
      if (mounted) setState(() => _busy = _Busy.none);
      return;
    }
    if (_me.mode == 'kids') {
      // Kids mode never offers sharing.
      setState(() => _note = _t(askodoxWordsFor('Here is your video! It stays only on this page.'), 'ఇదిగో నీ వీడియో! ఇది ఈ పేజీలోనే ఉంటుంది.',
          'यह रहा तुम्हारा वीडियो! यह इसी पेज पर रहेगा।'));
      return;
    }
    _setAsk(_Ask('share', _t(askodoxWordsFor('Put this video on your WhatsApp status? Your contacts will see it.'),
        'ఈ వీడియో మీ WhatsApp స్టేటస్‌లో పెట్టనా? మీ కాంటాక్ట్స్ చూస్తారు.',
        'यह वीडियो आपके WhatsApp स्टेटस पर लगाऊँ? आपके कॉन्टैक्ट देखेंगे।'), edit: true));
  }

  Future<void> _share() async {
    final clip = _clip;
    if (clip == null) return;
    try {
      await _device.invokeMethod<bool>('shareFile', {
        'path': clip.path,
        'mime': 'video/mp4',
        'title': _t(askodoxWordsFor('Share video'), 'వీడియో షేర్', 'वीडियो शेयर'),
        'packages': ['com.whatsapp', 'com.whatsapp.w4b'],
      });
      if (mounted) {
        setState(() => _note = _t(askodoxWordsFor('In WhatsApp, pick "My status".'), 'WhatsApp లో "My status" ఎంచుకోండి.',
            'WhatsApp में "My status" चुनिए।'));
      }
    } catch (_) {}
  }

  Future<void> _dropClip() async {
    final player = _clipPlayer;
    final clip = _clip;
    _clipPlayer = null;
    _clip = null;
    try {
      await player?.dispose();
    } catch (_) {}
    try {
      await clip?.delete();
    } catch (_) {}
  }

  /// A video left behind when the app was closed mid-way is removed the next time the page opens.
  Future<void> _clearOldClips() async {
    try {
      final dir = await getTemporaryDirectory();
      await for (final entry in dir.list()) {
        final name = entry.uri.pathSegments.isEmpty ? '' : entry.uri.pathSegments.last;
        if (entry is File && name.startsWith('buddy_') && name.endsWith('.mp4')) await entry.delete();
      }
    } catch (_) {}
  }

  // --- the person's choices -------------------------------------------------------------------------------------

  Future<void> _setMode(String mode) async {
    final me = _me;
    if (mode == me.mode) return;
    if (me.mode == 'kids') {
      _setAsk(_Ask('kids_off', _t(askodoxWordsFor('Leaving Kids mode: is a grown-up choosing this?'), 'పిల్లల మోడ్ నుంచి మారుస్తున్నారు: పెద్దవాళ్ళే మారుస్తున్నారా?',
          'बच्चों का मोड बदल रहे हैं: क्या कोई बड़ा बदल रहा है?'), value: mode));
      return;
    }
    await ref.read(askodoxBuddyProvider.notifier).setMode(mode);
  }

  Future<void> _rename() async {
    final me = _me;
    var name = me.nameIn(_lang); // no controller: it was let go while the closing dialog still drew the box
    final typed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t(askodoxWordsFor("Friend's name"), 'బొమ్మ పేరు', 'दोस्त का नाम')),
        content: TextFormField(
          key: const Key('askodoxBuddyNameBox'),
          initialValue: name,
          onChanged: (text) => name = text,
          autofocus: true,
          maxLength: 24,
          decoration: InputDecoration(helperText: _t(askodoxWordsFor('Up to 16 letters, no numbers.'), '16 అక్షరాల వరకు, అంకెలు వద్దు.',
              '16 अक्षर तक, अंक नहीं।')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(_t(askodoxWordsFor('Cancel'), 'వద్దు', 'रहने दो'))),
          FilledButton(
              key: const Key('askodoxBuddyNameYes'),
              onPressed: () => Navigator.pop(context, name),
              child: Text(_t(askodoxWordsFor('Save'), 'సేవ్ చేయి', 'सेव करो'))),
        ],
      ),
    );
    if (typed == null) return;
    await ref.read(askodoxBuddyProvider.notifier).rename(typed);
  }

  // --- the page -----------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(askodoxBuddyProvider);
    final title = me.picked ? me.nameIn(_lang) : _t(askodoxWordsFor('Pick your friend'), 'నీ బొమ్మను ఎంచుకో', 'अपना दोस्त चुनो');
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        title: Text(title),
        actions: [
          if (me.picked) ...[
            IconButton(
                key: const Key('askodoxBuddyRename'),
                tooltip: _t(askodoxWordsFor('Change the name'), 'పేరు మార్చు', 'नाम बदलो'),
                icon: const Icon(Icons.edit_rounded),
                onPressed: _busy == _Busy.none ? _rename : null),
            IconButton(
                key: const Key('askodoxBuddySwap'),
                tooltip: _t(askodoxWordsFor('Another friend'), 'వేరే బొమ్మ', 'दूसरा दोस्त'),
                icon: const Icon(Icons.swap_horiz_rounded),
                onPressed: _busy == _Busy.none
                    ? () {
                        unawaited(_hush());
                        unawaited(ref.read(askodoxBuddyProvider.notifier).update(me.copy(animal: '', name: '')));
                      }
                    : null),
          ],
        ],
      ),
      body: !me.loaded
          ? const SizedBox.shrink()
          : SafeArea(child: me.picked ? _friend(me) : _picker(me)),
    );
  }

  Widget _picker(AskodoxBuddyState me) {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      Text(
        _t(askodoxWordsFor('Pick a friend. Talk to it: it answers you, does what you ask, eats and laughs.'),
            'ఒక బొమ్మను ఎంచుకో. మాట్లాడితే జవాబు ఇస్తుంది, అడిగింది చేస్తుంది, తింటుంది, నవ్వుతుంది.',
            'एक दोस्त चुनो। बात करो तो जवाब देता है, जो कहो वह करता है, खाता है, हँसता है।'),
        style: TextStyle(fontSize: 16, color: AskodoxLook.text, height: 1.35),
      ),
      const SizedBox(height: 12),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.85,
        children: [
          for (final animal in askodoxBuddyAnimals)
            InkWell(
              key: Key('askodoxBuddyPick-$animal'),
              borderRadius: BorderRadius.circular(20),
              onTap: () {
                setState(() => _picked = animal);
                final kind = askodoxBuddyKinds[animal]![_lang]!;
                _setAsk(_Ask('pick', _t(animal == askodoxBrownie ? 'Make Brownie your friend?' : askodoxFill('Make the {0} your friend?', [kind]), '$kind ని నీ బొమ్మగా పెట్టనా?', '$kind को अपना दोस्त बनाऊँ?'),
                    value: animal));
              },
              child: Container(
                decoration: BoxDecoration(
                  color: _picked == animal ? AskodoxLook.tealTint : AskodoxLook.cardA,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _picked == animal ? AskodoxLook.accentText : AskodoxLook.line, width: 2),
                ),
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  Expanded(
                      child: animal == askodoxBrownie
                          ? const AskodoxBrownieFace(loops: ['idle'])
                          : AskodoxBuddyFace(animal: animal, pose: 'idle')),
                  Text(askodoxBuddyKinds[animal]![_lang]!,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                ]),
              ),
            ),
        ],
      ),
      if (_ask != null) ...[const SizedBox(height: 12), _askCard(_ask!)],
      const SizedBox(height: 8),
      if (me.mode != 'kids')
        TextButton(
          key: const Key('askodoxPetVideosOwn'),
          onPressed: () => unawaited(askodoxShowOwnPet(context, _lang)),
          child: Text(_t(askodoxWordsFor("My own pet's video"), 'నా సొంత పెట్ వీడియో', 'मेरे अपने पालतू का वीडियो')),
        ),
      TextButton(
        key: const Key('askodoxBuddyNoThanks'),
        onPressed: () async {
          await ref.read(askodoxBuddyProvider.notifier).update(me.copy(pickerOff: true));
          if (mounted) context.pop();
        },
        child: Text(_t(askodoxWordsFor("No thanks, don't show it"), 'వద్దు, చూపించకు', 'नहीं, मत दिखाओ')),
      ),
    ]);
  }

  Widget _friend(AskodoxBuddyState me) {
    final belly = ref.read(askodoxBuddyProvider.notifier).bellyNow();
    final shops = ref.watch(askodoxMyShopsProvider).valueOrNull ?? const [];
    final modes = <String>['fun', if (shops.isNotEmpty || me.mode == 'shop') 'shop', 'kids'];
    final working = _busy != _Busy.none && _busy != _Busy.eating && _busy != _Busy.music; // a tap may end what she is doing
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(children: [
          Text(_t(askodoxWordsFor('Tummy'), 'కడుపు', 'पेट'), style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
          const SizedBox(width: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                key: const Key('askodoxBuddyBelly'),
                value: belly / 100,
                minHeight: 10,
                backgroundColor: AskodoxLook.line,
                color: AskodoxLook.accent,
              ),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          for (final mode in modes)
            ChoiceChip(
              key: Key('askodoxBuddyMode-$mode'),
              selected: me.mode == mode,
              label: Text(mode == 'fun'
                  ? _t(askodoxWordsFor('Fun'), 'సరదా', 'मज़ा')
                  : (mode == 'shop' ? _t(askodoxWordsFor('Shop'), 'షాప్', 'दुकान') : _t(askodoxWordsFor('Kids'), 'పిల్లలు', 'बच्चे'))),
              onSelected: working ? null : (_) => unawaited(_setMode(mode)),
            ),
        ]),
      ),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          // Brownie's videos: the words stand ABOVE the picture, never over what she eats (owner 2026-12-18).
          final brownie = me.animal == askodoxBrownie;
          final most = math.min(box.maxWidth - 16, 420.0);
          final side = (brownie ? math.min(box.maxHeight - 112, most) : box.maxHeight).clamp(120.0, 420.0);
          return Stack(alignment: brownie ? Alignment.bottomCenter : Alignment.center, children: [
            if (_clipPlayer != null && _clipPlayer!.value.isInitialized)
              AspectRatio(
                key: const Key('askodoxBuddyClip'),
                aspectRatio: _clipPlayer!.value.aspectRatio,
                child: VideoPlayer(_clipPlayer!),
              )
            else
              GestureDetector(
                key: const Key('askodoxBuddyStage'),
                behavior: HitTestBehavior.opaque, // the whole picture feels a touch
                onTapUp: (at) => unawaited(_tap(pat: at.localPosition.dy < side * 0.4)),
                onPanStart: (at) => _strokeAt = at.localPosition.dy,
                onPanEnd: (_) => unawaited(_tap(pat: _strokeAt < side * 0.5)),
                child: SizedBox(
                  height: side,
                  width: side,
                  child: me.animal == askodoxBrownie
                      ? AskodoxBrownieFace(
                          pose: _pose,
                          clip: _eating,
                          clipVolume: _clipVolume,
                          clipRepeats: _clipRepeats,
                          clipMoves: _clipMoves,
                          level: _level,
                          onClipDone: _ate)
                      : Transform.scale(
                          scaleY: _busy == _Busy.playing ? askodoxBuddyStretch(_level) : 1.0,
                          alignment: Alignment.bottomCenter,
                          child: AskodoxBuddyFace(animal: me.animal, pose: _pose),
                        ),
                ),
              ),
            if (_bubble.isNotEmpty && _clipPlayer == null)
              Positioned(
                top: 6,
                left: 16,
                right: 16,
                child: AskodoxBuddyBubble(key: const Key('askodoxBuddyBubble'), text: _bubble),
              ),
            if (_busy == _Busy.thinking || _busy == _Busy.video)
              const Positioned(bottom: 8, child: CircularProgressIndicator()),
          ]);
        }),
      ),
      if (_note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(_note, key: const Key('askodoxBuddyNote'),
              textAlign: TextAlign.center, style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
        ),
      if (_note.isEmpty && _ask == null && !_feeding && _clipPlayer == null && me.animal == askodoxBrownie)
        // Always there, so her picture never jumps when a talk starts.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Text(
              _t(askodoxWordsFor('Say: "sing a song", "give a speech", "dance", "I make the music, you dance"'),
                  'ఇలా అడగండి: "పాట పాడు", "స్పీచ్ ఇవ్వు", "డ్యాన్స్ చెయ్", "నేను మ్యూజిక్ చేస్తా, నువ్వు డ్యాన్స్ వెయ్యి"',
                  'ऐसे कहो: "गाना गाओ", "भाषण दो", "नाचो", "मैं संगीत बजाता हूँ, तुम नाचो"'),
              key: const Key('askodoxBrownieHints'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
        ),
      if (_ask != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: _askCard(_ask!)),
      if (_feeding && _ask == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
            for (final (i, food) in askodoxBuddyFoods[me.animal]!.indexed)
              ActionChip(
                key: Key('askodoxBuddyFood-$i'),
                label: Text('${food.emoji} ${food.say(_lang)}', style: const TextStyle(fontSize: 16)),
                onPressed: () => unawaited(_feed(food)),
              ),
          ]),
        ),
      if (_clipPlayer != null && _ask == null)
        TextButton(
          key: const Key('askodoxBuddyClipClose'),
          onPressed: () async {
            await _dropClip();
            if (mounted) setState(() => _note = '');
          },
          child: Text(_t(askodoxWordsFor('Close the video'), 'వీడియో మూసేయి', 'वीडियो बंद करो')),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
        child: Row(children: [
          _button('askodoxBuddyTalk', _busy == _Busy.listening && !_forVideo ? '⏹' : '🎤',
              _busy == _Busy.listening && !_forVideo ? _t(askodoxWordsFor('Stop'), 'ముగించు', 'रोको') : _t(askodoxWordsFor('Talk'), 'మాట్లాడు', 'बोलो'),
              _busy == _Busy.listening
                  ? () => unawaited(_stopListening())
                  : (working ? null : () => unawaited(_stopAct().then((_) => _startListening())))),
          _button('askodoxBuddyFeed', '🍽️', _t(askodoxWordsFor('Feed'), 'తినిపించు', 'खिलाओ'),
              working
                  ? null
                  : () {
                      unawaited(_stopAct());
                      setState(() => _feeding = !_feeding);
                    }),
          _button('askodoxBuddyTickle', '🤭', _t(askodoxWordsFor('Tickle'), 'గిలిగింత', 'गुदगुदी'), working ? null : () => unawaited(_tap())),
          _button('askodoxBuddyVideo', _busy == _Busy.listening && _forVideo ? '⏹' : '🎬',
              _busy == _Busy.listening && _forVideo ? _t(askodoxWordsFor('Stop'), 'ముగించు', 'रोको') : _t(askodoxWordsFor('Video'), 'వీడియో చెయ్', 'वीडियो'),
              _busy == _Busy.listening
                  ? () => unawaited(_stopListening())
                  : (working
                      ? null
                      : () {
                          unawaited(_stopAct());
                          _setAsk(_Ask('video', _t(askodoxWordsFor('Make a 10-second video? Say a line after you tap Yes.'),
                          '10 సెకన్ల వీడియో చేయనా? అవును నొక్కాక ఒక మాట చెప్పు.',
                          '10 सेकंड का वीडियो बनाऊँ? हाँ दबाकर एक बात बोलो।')));
                        })),
        ]),
      ),
    ]);
  }

  Widget _button(String key, String emoji, String label, VoidCallback? onTap) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            color: onTap == null ? AskodoxLook.raised : AskodoxLook.cardA,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              key: Key(key),
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AskodoxLook.line),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(emoji, style: const TextStyle(fontSize: 24)),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        maxLines: 1,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );

  /// The middle answer of the share question: a new video in place of this one.
  String get _againWord => _t(askodoxWordsFor('Make again'), 'మళ్ళీ చేయి', 'फिर से बनाओ');

  Widget _askCard(_Ask ask) => Container(
        key: const Key('askodoxBuddyAsk'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(ask.question, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 6, children: [
            if (ask.edit)
              TextButton(
                  key: const Key('askodoxBuddyEdit'),
                  onPressed: () => unawaited(_answer('edit')),
                  child: Text(_againWord)),
            // On a three-answer question కాదు does the old third button's job, so it keeps that registry key.
            OutlinedButton(
                key: Key(ask.edit ? 'askodoxBuddyStop' : 'askodoxBuddyNo'),
                onPressed: () => unawaited(_answer('no')),
                child: Text(_t(askodoxWordsFor('No'), 'కాదు', 'नहीं'))),
            FilledButton(
                key: const Key('askodoxBuddyYes'),
                onPressed: () => unawaited(_answer('yes')),
                child: Text(_t(askodoxWordsFor('Yes'), 'అవును', 'हाँ'))),
          ]),
        ]),
      );
}
