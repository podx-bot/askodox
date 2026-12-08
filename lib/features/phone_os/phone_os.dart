import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// ASKODOX phone-as-OS (owner 2026-12-08, canvas screens 1-4). The phone side is `AskodoxPhoneOs.kt`:
///  - ASKODOX as the phone's DIGITAL ASSISTANT: the phone's assistant gesture opens ASKODOX in listen mode from any app;
///  - an OPTIONAL ASKODOX home screen (off until the person turns it on);
///  - "Hey Asko" (owner 2026-12-08 13:31): the wake words, heard while ASKODOX is listening. Saying them anywhere else
///    needs a system-only Android permission, so there the assistant gesture / power key is the way in.
const askodoxPhoneOsChannel = MethodChannel('com.askodox.app/phone_os');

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
        return null;
      });
      unawaited(_first());
    }
  }

  final MethodChannel _channel;

  Future<void> _first() async {
    await refresh();
    try {
      final kind = await _channel.invokeMethod<String>('consumeLaunch');
      if (kind != null && kind.isNotEmpty) _launched(kind);
    } catch (_) {}
  }

  void _launched(String kind) {
    if (!mounted || (kind != 'assist' && kind != 'home')) return;
    state = state.copyWith(launches: state.launches + 1, lastLaunch: kind);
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
    'కింది మూల నుంచి పైకి swipe చేయండి (gestures) లేదా Home button పట్టుకోండి. Side key కి: Settings → Advanced features → Side key → Press and hold → Digital assistant.'
  ),
  'xiaomi': (
    'Hold the power button for half a second: Settings -> Additional settings -> Gesture shortcuts -> Launch assistant (power button). Or swipe up from a bottom corner.',
    'Power button అర సెకను పట్టుకోండి: Settings → Additional settings → Gesture shortcuts → Launch assistant (power button). లేదా కింది మూల నుంచి పైకి swipe.'
  ),
  'vivo': (
    'Settings -> Shortcuts & accessibility -> Power button -> Press and hold: voice assistant. Or swipe up from a bottom corner.',
    'Settings → Shortcuts & accessibility → Power button → Press and hold: voice assistant. లేదా కింది మూల నుంచి పైకి swipe.'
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
      'Power button పట్టుకోండి (Settings → System → Gestures → Press & hold power button → Digital assistant).'),
  'motorola': ('Hold the power button, or swipe up from a bottom corner.', 'Power button పట్టుకోండి, లేదా కింది మూల నుంచి పైకి swipe.'),
  'other': (
    'Hold the Home button, or swipe up from a bottom corner of the screen. Some phones also allow holding the power button (Settings -> Power button).',
    'Home button పట్టుకోండి, లేదా screen కింది మూల నుంచి పైకి swipe చేయండి. కొన్ని phones లో power button పట్టుకున్నా వస్తుంది (Settings → Power button).'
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
  AskodoxPhoneOsStep('assistant', 'Default assistant', 'Default assistant', 'ఏ app లో ఉన్నా ASKODOX రావడానికి',
      'To open ASKODOX from any app'),
  AskodoxPhoneOsStep('notifications', 'Notifications చదవడం', 'Read notifications', 'Payment వచ్చినప్పుడు voice తో చెప్పడానికి',
      'To say payments aloud when they come'),
  AskodoxPhoneOsStep('battery', 'Battery / Autostart', 'Battery / Autostart', 'Phone ASKODOX ని మధ్యలో ఆపకుండా',
      'So the phone never stops ASKODOX'),
  AskodoxPhoneOsStep('mic', 'Mic, Camera', 'Mic, Camera', 'మాట్లాడటానికి, బిల్లు / సరుకు చూడటానికి', 'To talk, and to see bills / items'),
  AskodoxPhoneOsStep('launcher', 'ASKODOX Launcher (మీ ఇష్టం)', 'ASKODOX home screen (your choice)',
      'Home screen నే ASKODOX చేయాలంటే', 'Only if you want ASKODOX as the home screen'),
];

/// One spoken line for a step, with this phone's own words (owner: "ASKODOX మాట్లాడుతూ చూపిస్తుంది").
String askodoxPhoneOsSay(String id, String family, {required bool te}) {
  final gesture = askodoxAssistGesture[family] ?? askodoxAssistGesture['other']!;
  return switch (id) {
    'assistant' => te
        ? 'Settings లో Digital assistant లో ASKODOX ఎంచుకోండి. తర్వాత: ${gesture.$2}'
        : 'In Settings pick ASKODOX as the Digital assistant. Then: ${gesture.$1}',
    'notifications' => te
        ? 'List లో ASKODOX వెతికి ఆన్ చేయండి. Payment వచ్చినప్పుడు voice తో చెప్తాను.'
        : 'Find ASKODOX in the list and turn it on, so payments are said aloud.',
    'battery' => te ? 'Battery లో ASKODOX కి పరిమితి తీసేయండి.' : 'Remove the battery limit for ASKODOX.',
    'mic' => te ? 'Phone అడిగినప్పుడు Allow నొక్కండి.' : 'Tap Allow when the phone asks.',
    'launcher' => te
        ? 'మీకు కావాలంటే మాత్రమే. ఆన్ చేస్తే Home నొక్కినప్పుడు ASKODOX వస్తుంది. ఎప్పుడైనా ఆపేయవచ్చు.'
        : 'Only if you want. When on, the Home key opens ASKODOX. You can turn it off any time.',
    _ => '',
  };
}
