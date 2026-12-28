import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/i18n/app_words.dart';

/// ASKODOX phone-as-OS (owner 2026-12-08, canvas screens 1-4). The phone side is `AskodoxPhoneOs.kt`:
///  - ASKODOX as the phone's DIGITAL ASSISTANT: the phone's assistant gesture opens ASKODOX in listen mode from any app;
///  - an OPTIONAL ASKODOX home screen (off until the person turns it on);
///  - "Hey Asko" (owner 2026-12-08 13:31): the wake words, heard while ASKODOX is listening. Saying them anywhere else
///    needs a system-only Android permission, so there the assistant gesture / power key is the way in.
const askodoxPhoneOsChannel = MethodChannel('com.askodox.app/phone_os');

bool _askodoxWakeOn = false;
String _askodoxWakeLang = 'en';
DateTime? _askodoxWakeStoppedAt;

/// Speed fix 4 (2026-12-11): the chat mic borrows the "Hey Asko" recogniser to show words while the person speaks.
/// While it does, words go to [askodoxLiveHeard] (never to the ear), and the ear's own start / stop wait until the
/// mic turn ends.
bool _askodoxLiveOn = false;

/// Once the phone's recogniser fails for the chat mic in this app run, every later mic turn records the old way.
bool askodoxLiveMicBroken = false;

/// Null = not asked yet; false = this phone (or test / web build) has no recogniser the mic can use right now.
bool? _askodoxLiveMicReady;
bool _askodoxLiveMicNoPhoneSide = false;

/// The chat mic may show words while the person speaks: the phone has a recogniser, the mic is allowed and it has
/// not failed in this app run. Known ahead (see [askodoxCheckLiveMic]) so the mic button never waits to find out.
bool get askodoxLiveMicReady => _askodoxLiveMicReady == true && !askodoxLiveMicBroken;

/// Asks the phone once whether its recogniser can serve the chat mic. Asked again later only when the answer was a
/// plain "not now" (mic not allowed yet), never when this build has no phone side.
Future<void> askodoxCheckLiveMic([MethodChannel channel = askodoxPhoneOsChannel]) async {
  if (_askodoxLiveMicReady == true || _askodoxLiveMicNoPhoneSide) return;
  try {
    _askodoxLiveMicReady = await channel.invokeMethod<bool>('wakeAvailable') ?? false;
  } on MissingPluginException {
    _askodoxLiveMicNoPhoneSide = true;
    _askodoxLiveMicReady = false;
  } catch (_) {
    _askodoxLiveMicReady = false;
  }
}

/// Tests only: forget what was learned about the phone's recogniser.
void askodoxResetLiveMicForTest({bool? ready}) {
  _askodoxLiveMicReady = ready;
  _askodoxLiveMicNoPhoneSide = false;
  askodoxLiveMicBroken = false;
}

/// One event from the phone's recogniser during a chat-mic turn: words ([isFinal] = a finished phrase), the mic
/// loudness in dB ([level]) or an Android recogniser error code ([error]).
class AskodoxLiveHeard {
  const AskodoxLiveHeard({this.text = '', this.isFinal = false, this.level, this.error});
  final String text;
  final bool isFinal;
  final double? level;
  final int? error;
}

/// Words, loudness and errors from the phone's recogniser while the chat mic listens live.
final askodoxLiveHeard = StreamController<AskodoxLiveHeard>.broadcast();

/// Words heard in one live mic turn: the finished phrases plus the phrase being said now.
class AskodoxLiveWords {
  final List<String> _done = [];
  String _now = '';

  void add(String words, {required bool isFinal}) {
    final w = words.trim();
    if (isFinal) {
      if (w.isNotEmpty) _done.add(w);
      _now = '';
    } else {
      _now = w;
    }
  }

  /// Words shown that the recogniser has not finished yet (its final words may still change them).
  bool get pending => _now.isNotEmpty;

  /// Everything heard so far, in order.
  String get text => [..._done, if (_now.isNotEmpty) _now].join(' ').trim();
  bool get heardAny => text.isNotEmpty;

  /// Finished phrases so far.
  int get phrases => _done.length;
}

/// Ends a live mic turn (also from a page being closed); the "Hey Asko" ear listens again if it wanted to.
Future<void> askodoxLiveMicStop([MethodChannel channel = askodoxPhoneOsChannel]) async {
  if (!_askodoxLiveOn) return;
  _askodoxLiveOn = false;
  _askodoxWakeStoppedAt = DateTime.now();
  try {
    await channel.invokeMethod<Object?>('wakeStop');
  } catch (_) {}
  if (_askodoxWakeOn) {
    try {
      _askodoxWakeOn = await channel.invokeMethod<bool>('wakeStart', {'lang': _askodoxWakeLang}) ?? false;
    } catch (_) {
      _askodoxWakeOn = false;
    }
  }
}

/// Recogniser errors after which this phone cannot show words live (no recogniser, audio, permission, language not
/// supported / not available): the mic records the old way at once. Others (busy, client, network blips) are retried
/// by the phone side and only a run of them falls back.
bool askodoxLiveMicErrorIsFinal(int code) => const {-1, 3, 9, 12, 13}.contains(code);

/// Android's recogniser reports loudness roughly from -2 dB (quiet) to 10 dB (loud speech): 0..1 for the mic bars.
double askodoxLiveLevel(double rmsDb) => ((rmsDb + 2) / 12).clamp(0.0, 1.0).toDouble();

/// Counts every mic button pressed. The phone has ONE recorder: who holds it for long (Brownie dancing to the person's
/// music) sees here that another mic took it, and then never cancels that one's recording.
int askodoxMicAsks = 0;

/// Owner 2026-12-10 "mic nokki matladithe record avvatledu": the "Hey Asko" ear holds the phone's mic, so a
/// recording started while it listens catches only silence. Every mic button calls this first.
Future<void> askodoxFreeMicForRecording() async {
  askodoxMicAsks++;
  if (_askodoxWakeOn) {
    _askodoxWakeOn = false;
    _askodoxWakeStoppedAt = DateTime.now();
    try {
      await askodoxPhoneOsChannel.invokeMethod<Object?>('wakeStop');
    } catch (_) {}
  }
  final stopped = _askodoxWakeStoppedAt;
  if (stopped == null) return;
  // The recogniser gives the mic back a moment after it is stopped.
  final wait = const Duration(milliseconds: 350) - DateTime.now().difference(stopped);
  if (wait > Duration.zero) await Future<void>.delayed(wait);
}

/// Words that wake ASKODOX, as people say them (Telugu / English / Hindi letters). Removed from the front of what was
/// heard, so "Hey Asko, రాజు కి 500 పంపు" sends only "రాజు కి 500 పంపు".
const askodoxWakeWords = [
  'hey askodox', 'hey asko', 'hi askodox', 'hi asko', 'hello askodox', 'hello asko', 'ok askodox', 'ok asko',
  'హే ఆస్కోడాక్స్', 'హే ఆస్కో', 'హాయ్ ఆస్కో', 'హలో ఆస్కో', 'హే అస్కో',
  'हे आस्कोडॉक्स', 'हे आस्को', 'हाय आस्को', 'हैलो आस्को',
];

/// What was heard, without the wake words in front ('' when the person said only "Hey Asko": the caller then sends
/// the greeting as it was said).
String askodoxStripWakeWords(String heard) {
  var text = heard.trimLeft();
  final low = text.toLowerCase();
  for (final w in [...askodoxWakeWords]..sort((a, b) => b.length.compareTo(a.length))) {
    if (low.startsWith(w)) {
      text = text.substring(w.length);
      break;
    }
  }
  return text.replaceFirst(RegExp(r'^[\s,.!?:;।-]+'), '').trim();
}

/// Is what the phone heard "Hey Asko"? (owner 2026-12-08: only while the chat is on screen.) The recogniser writes the
/// name many ways ("hey ask o", "hey asco", "హే ఆస్కో", "हे आस्को"), so a greeting word followed closely by a word that
/// starts like ASKO counts. A plain "hello" or "ask" never does.
bool askodoxIsWakeWord(String heard) {
  final low = heard.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\s]', unicode: true), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (low.isEmpty) return false;
  for (final w in askodoxWakeWords) {
    if (low.contains(w)) return true;
  }
  return RegExp(r'\b(hey|hi|hay|he|ok|okay|hello)\s?(ask\s?o|asko|asco|aasko|askod|ascod|asgo|oscar)').hasMatch(low) ||
      RegExp(r'(హే|హాయ్|హలో|హె)\s?(ఆస్క|అస్క|ఆస్కో|అస్కో)').hasMatch(low) ||
      RegExp(r'(हे|हाय|हैलो|है)\s?(आस्क|अस्क|आस्को|अस्को)').hasMatch(low);
}

/// Words heard by the "Hey Asko" listener (Home listens only while the chat is in front).
final askodoxWakeHeard = StreamController<String>.broadcast();

/// The phone's own state for the setup page.
class AskodoxPhoneOsState {
  const AskodoxPhoneOsState({
    this.assistant = false,
    this.launcher = false,
    this.home = false,
    this.micCamera = false,
    this.maker = '',
    this.onPhone = true,
    this.launches = 0,
    this.lastLaunch = '',
  });

  /// ASKODOX is the phone's digital assistant.
  final bool assistant;

  /// The optional ASKODOX home screen is switched on (the person's own choice).
  final bool launcher;

  /// ASKODOX is the phone's home app right now.
  final bool home;

  /// Mic and camera are allowed.
  final bool micCamera;
  final String maker;

  /// False on web / tests / a build without the phone side.
  final bool onPhone;

  /// Opened by the assistant gesture ("assist") or the home key ("home"); a counter so two in a row both fire.
  final int launches;
  final String lastLaunch;

  AskodoxPhoneOsState copyWith({bool? assistant, bool? launcher, bool? home, bool? micCamera, String? maker, bool? onPhone, int? launches,
          String? lastLaunch}) =>
      AskodoxPhoneOsState(
        assistant: assistant ?? this.assistant,
        launcher: launcher ?? this.launcher,
        home: home ?? this.home,
        micCamera: micCamera ?? this.micCamera,
        maker: maker ?? this.maker,
        onPhone: onPhone ?? this.onPhone,
        launches: launches ?? this.launches,
        lastLaunch: lastLaunch ?? this.lastLaunch,
      );
}

class AskodoxPhoneOs extends StateNotifier<AskodoxPhoneOsState> {
  AskodoxPhoneOs({MethodChannel channel = askodoxPhoneOsChannel, bool listen = true})
      : _channel = channel,
        super(const AskodoxPhoneOsState()) {
    if (listen) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'launch') _launched('${call.arguments}');
        if (call.method == 'wake') {
          final args = call.arguments;
          final text = args is Map ? '${args['text'] ?? ''}' : '$args';
          if (_askodoxLiveOn) {
            askodoxLiveHeard.add(AskodoxLiveHeard(text: text, isFinal: args is Map && args['final'] == true));
          } else if (text.trim().isNotEmpty) {
            askodoxWakeHeard.add(text);
          }
        }
        if (call.method == 'wakeLevel' && _askodoxLiveOn) {
          final v = call.arguments;
          if (v is num) askodoxLiveHeard.add(AskodoxLiveHeard(level: v.toDouble()));
        }
        if (call.method == 'wakeError' && _askodoxLiveOn) {
          final v = call.arguments;
          askodoxLiveHeard.add(AskodoxLiveHeard(error: v is int ? v : -1));
        }
        return null;
      });
      unawaited(_first());
    }
  }

  final MethodChannel _channel;

  Future<void> _first() async {
    await refresh();
    if (!mounted) return;
    // Owner 2026-12-08 23:41: the phone setup option is taken out for now, so nobody may stay stuck with the
    // ASKODOX home screen they can no longer turn off.
    if (state.launcher) await setLauncher(false);
    try {
      final kind = await _channel.invokeMethod<String>('consumeLaunch');
      if (kind != null && kind.isNotEmpty) _launched(kind);
    } catch (_) {}
  }

  void _launched(String kind) {
    if (!mounted || !const {'assist', 'home', 'write'}.contains(kind)) return;
    state = state.copyWith(launches: state.launches + 1, lastLaunch: kind);
  }

  /// "Hey Asko" listener: true when it started (the phone has a recogniser and the mic is allowed).
  Future<bool> wakeStart(String lang) async {
    _askodoxWakeLang = lang;
    if (_askodoxLiveOn) {
      // The chat mic holds the recogniser right now; the ear starts again when that mic turn ends.
      _askodoxWakeOn = true;
      return true;
    }
    try {
      final on = await _channel.invokeMethod<bool>('wakeStart', {'lang': lang}) ?? false;
      _askodoxWakeOn = on;
      return on;
    } catch (_) {
      return false;
    }
  }

  Future<void> wakeStop() async {
    if (_askodoxWakeOn) _askodoxWakeStoppedAt = DateTime.now();
    _askodoxWakeOn = false;
    if (_askodoxLiveOn) return; // the chat mic is using the recogniser: leave it running
    try {
      await _channel.invokeMethod<Object?>('wakeStop');
    } catch (_) {}
  }

  /// The chat mic listens with the phone's own recogniser and shows words while the person speaks (speed fix 4).
  /// False when the phone has no recogniser, the mic is not allowed or this build has no phone side; then the caller
  /// records the old way.
  /// [talk] = the voice conversation (a 3 s pause ends the phrase, tester 2026-12-11: 1.5 s cut people off); the chat
  /// mic lets the person pause to think (4 s).
  Future<bool> liveStart(String lang, {bool talk = false}) async {
    _askodoxLiveOn = true;
    bool ok;
    try {
      ok = await _channel.invokeMethod<bool>('wakeStart', {'lang': lang, 'live': true, 'silence': talk ? 3000 : 4000}) ??
          false;
    } catch (_) {
      ok = false;
    }
    if (!ok) _askodoxLiveOn = false;
    return ok;
  }

  /// The chat mic's Stop: the phone finishes the phrase in progress and sends its final words. False when this phone
  /// side cannot (older build); then the words shown so far are used.
  Future<bool> liveFinish() async {
    if (!_askodoxLiveOn) return false;
    try {
      return await _channel.invokeMethod<bool>('wakeFinish') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Ends the live mic turn; the "Hey Asko" ear listens again if it wanted to.
  Future<void> liveStop() => askodoxLiveMicStop(_channel);

  /// Back to the app the person was in (the bubble write page, after "copy").
  Future<bool> backToPrevious() async {
    try {
      return await _channel.invokeMethod<bool>('backToPrevious') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> refresh() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('status');
      if (!mounted || raw is! Map) return;
      state = state.copyWith(
        assistant: raw['assistant'] == true,
        launcher: raw['launcher'] == true,
        home: raw['home'] == true,
        micCamera: raw['mic_camera'] == true,
        maker: '${raw['maker'] ?? ''}',
        onPhone: true,
      );
    } on MissingPluginException {
      if (mounted) state = state.copyWith(onPhone: false);
    } catch (_) {}
  }

  Future<void> openAssistantSettings() async {
    try {
      await _channel.invokeMethod<Object?>('openAssistantSettings');
    } catch (_) {}
  }

  Future<void> openHomeSettings() async {
    try {
      await _channel.invokeMethod<Object?>('openHomeSettings');
    } catch (_) {}
  }

  Future<void> askMicCamera() async {
    try {
      await _channel.invokeMethod<Object?>('askMicCamera');
    } catch (_) {}
  }

  Future<void> setLauncher(bool on) async {
    try {
      await _channel.invokeMethod<Object?>('setLauncher', {'on': on});
    } catch (_) {}
    await refresh();
  }

  Future<List<Map<String, String>>> apps() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('launcherApps');
      return [
        for (final a in raw ?? const <Object?>[])
          if (a is Map) {'label': '${a['label'] ?? ''}', 'package': '${a['package'] ?? ''}'},
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<bool> openApp(String package) async {
    try {
      return await _channel.invokeMethod<bool>('openApp', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

final askodoxPhoneOsProvider = StateNotifierProvider<AskodoxPhoneOs, AskodoxPhoneOsState>((ref) => AskodoxPhoneOs());

/// How the assistant gesture is reached on this maker's phone, (English, Telugu). Owner rule: never promise the power
/// key where the maker keeps it for its own assistant / the power menu -- say what really works on that phone.
const askodoxAssistGesture = <String, (String, String)>{
  'samsung': (
    'Swipe up from a bottom corner (gestures) or hold the Home button. For the side key: Settings -> Advanced features -> Side key -> Press and hold -> Digital assistant.',
    'కింది మూల నుంచి పైకి స్వైప్ చేయండి (gestures) లేదా హోమ్ బటన్ పట్టుకోండి. Side key కి: Settings → Advanced features → Side key → Press and hold → Digital assistant.'
  ),
  'xiaomi': (
    'Hold the power button for half a second: Settings -> Additional settings -> Gesture shortcuts -> Launch assistant (power button). Or swipe up from a bottom corner.',
    'పవర్ బటన్ అర సెకను పట్టుకోండి: Settings → Additional settings → Gesture shortcuts → Launch assistant (power button). లేదా కింది మూల నుంచి పైకి స్వైప్ చేయండి.'
  ),
  'vivo': (
    'Settings -> Shortcuts & accessibility -> Power button -> Press and hold: voice assistant. Or swipe up from a bottom corner.',
    'Settings → Shortcuts & accessibility → Power button → Press and hold: voice assistant. లేదా కింది మూల నుంచి పైకి స్వైప్ చేయండి.'
  ),
  'oppo': (
    'Settings -> Additional settings -> Power button -> Press and hold to call voice assistant.',
    'Settings → Additional settings → Power button → Press and hold to call voice assistant ఆన్ చేయండి.'
  ),
  'realme': (
    'Settings -> Additional settings -> Power button -> Press and hold to call voice assistant.',
    'Settings → Additional settings → Power button → Press and hold to call voice assistant ఆన్ చేయండి.'
  ),
  'oneplus': (
    'Settings -> Buttons & gestures -> Power button -> Press and hold: voice assistant.',
    'Settings → Buttons & gestures → Power button → Press and hold: voice assistant ఎంచుకోండి.'
  ),
  'google': ('Hold the power button (Settings -> System -> Gestures -> Press & hold power button -> Digital assistant).',
      'పవర్ బటన్ పట్టుకోండి (Settings → System → Gestures → Press & hold power button → Digital assistant).'),
  'motorola': ('Hold the power button, or swipe up from a bottom corner.', 'పవర్ బటన్ పట్టుకోండి, లేదా కింది మూల నుంచి పైకి స్వైప్ చేయండి.'),
  'other': (
    'Hold the Home button, or swipe up from a bottom corner of the screen. Some phones also allow holding the power button (Settings -> Power button).',
    'హోమ్ బటన్ పట్టుకోండి, లేదా స్క్రీన్ కింది మూల నుంచి పైకి స్వైప్ చేయండి. కొన్ని ఫోన్లలో పవర్ బటన్ పట్టుకున్నా వస్తుంది (Settings → Power button).'
  ),
};

/// The setup rows of screen 4, in order. Each says what it is for, in the person's words.
class AskodoxPhoneOsStep {
  const AskodoxPhoneOsStep(this.id, this.te, this.en, this.whyTe, this.whyEn);
  final String id;
  final String te;
  final String en;
  final String whyTe;
  final String whyEn;
}

const askodoxPhoneOsSteps = [
  AskodoxPhoneOsStep('assistant', 'Default assistant', 'Default assistant', 'ఏ యాప్‌లో ఉన్నా ASKODOX రావడానికి',
      'To open ASKODOX from any app'),
  AskodoxPhoneOsStep('notifications', 'నోటిఫికేషన్లు చదవడం', 'Read notifications', 'పేమెంట్ వచ్చినప్పుడు వాయిస్‌తో చెప్పడానికి',
      'To say payments aloud when they come'),
  AskodoxPhoneOsStep('battery', 'Battery / Autostart', 'Battery / Autostart', 'ఫోన్ ASKODOX ని మధ్యలో ఆపకుండా',
      'So the phone never stops ASKODOX'),
  AskodoxPhoneOsStep('mic', 'Mic, Camera', 'Mic, Camera', 'మాట్లాడటానికి, బిల్లు / సరుకు చూడటానికి', 'To talk, and to see bills / items'),
  // 'bubble' (write in other apps) taken out by the owner 2026-12-08 23:35: "later, in the future". Code kept.
  AskodoxPhoneOsStep('launcher', 'ASKODOX Launcher (మీ ఇష్టం)', 'ASKODOX home screen (your choice)',
      'హోమ్ స్క్రీన్‌నే ASKODOX చేయాలంటే', 'Only if you want ASKODOX as the home screen'),
];

/// One spoken line for a step, with this phone's own words (owner: "ASKODOX మాట్లాడుతూ చూపిస్తుంది").
String askodoxPhoneOsSay(String id, String family, {required bool te}) {
  final gesture = askodoxAssistGesture[family] ?? askodoxAssistGesture['other']!;
  return switch (id) {
    'assistant' => te
        ? 'Settings లో Digital assistant లో ASKODOX ఎంచుకోండి. తర్వాత: ${gesture.$2}'
        : askodoxFill('In Settings pick ASKODOX as the Digital assistant. Then: {0}', [gesture.$1]),
    'notifications' => askodoxWords(te, 'లిస్ట్‌లో ASKODOX వెతికి ఆన్ చేయండి. పేమెంట్ వచ్చినప్పుడు వాయిస్‌తో చెప్తాను.', 'Find ASKODOX in the list and turn it on, so payments are said aloud.'),
    'battery' => askodoxWords(te, 'Battery లో ASKODOX కి పరిమితి తీసేయండి.', 'Remove the battery limit for ASKODOX.'),
    'mic' => askodoxWords(te, 'ఫోన్ అడిగినప్పుడు Allow నొక్కండి.', 'Tap Allow when the phone asks.'),
    'bubble' => askodoxWords(te, 'Display over other apps లో ASKODOX ఆన్ చేయండి. తర్వాత WhatsApp లాంటి యాప్‌లో పక్కన ASKODOX బుడగ కనిపిస్తుంది. నొక్కి చెప్పండి, నేను రాసి ఇస్తాను. నొక్కినప్పుడు మాత్రమే వింటాను.', 'Turn ASKODOX on in "Display over other apps". The ASKODOX bubble then sits beside apps like WhatsApp. Tap it and speak; I write it for you. I listen only when you tap.'),
    'launcher' => askodoxWords(te, 'మీకు కావాలంటే మాత్రమే. ఆన్ చేస్తే Home నొక్కినప్పుడు ASKODOX వస్తుంది. ఎప్పుడైనా ఆఫ్ చేయవచ్చు.', 'Only if you want. When on, the Home key opens ASKODOX. You can turn it off any time.'),
    _ => '',
  };
}
