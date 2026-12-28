import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart' show CameraPreview;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'screen_rest.dart';
import 'eyes_camera_phone.dart' show askodoxEyesLiveCamsFor, askodoxEyesStandLine;
import 'eyes_dual.dart' show askodoxEyesDualSupport;
import 'eyes_keep.dart';
import 'eyes_helper.dart';
import 'eyes_logic.dart';
import 'eyes_source.dart';
import 'eyes_widgets.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

const _device = MethodChannel('com.askodox.app/device');

/// {id, token, main}: this old phone's id and its pairing with the main phone. Not account-scoped on purpose: an
/// old phone keeps being the shop's camera whoever signs in on it; the card's కాదు (drawn by AskodoxEyesAsk in
/// eyes_widgets.dart; owner 2026-12-20: no ఆపు) removes the pairing.
const askodoxEyesHelperPrefs = 'askodox.eyes.helper.v1';

/// True when THIS phone is paired as an old-phone camera (it then opens straight on its camera card).
Future<bool> askodoxEyesHelperPaired() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonDecode(prefs.getString(askodoxEyesHelperPrefs) ?? '{}');
    return raw is Map && '${raw['token'] ?? ''}'.isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// The line the OLD PHONE shows while it waits / works, besides the stand guide.
String askodoxEyesHelperLine({required bool paired, required String main, required bool te, DateTime? lastSeen,
    DateTime? now}) {
  if (!paired) {
    return askodoxWords(te, 'మెయిన్ ఫోన్ కోసం ఎదురు చూస్తున్నాను. మెయిన్ ఫోన్‌లో ASKODOX → కెమెరా → "పాత ఫోన్లు కెమెరాలుగా" లో ఈ ఫోన్ కనిపిస్తుంది. రెండు ఫోన్లు ఒకే Wi-Fi (లేదా మెయిన్ ఫోన్ హాట్‌స్పాట్) లో ఉండాలి.', 'Waiting for the main phone. On the main phone open ASKODOX → Camera → "Old phones as cameras"; this phone shows there. Both phones must be on the same Wi-Fi (or the main phone\'s hotspot).');
  }
  final ago = lastSeen == null ? null : (now ?? DateTime.now()).difference(lastSeen);
  final who = main.isEmpty ? (askodoxWords(te, 'మెయిన్ ఫోన్', 'The main phone')) : main;
  if (ago == null || ago > const Duration(minutes: 1)) {
    return te
        ? '$who తో జత ఉంది, కానీ ఇప్పుడు చూడటం లేదు. రెండూ ఒకే Wi-Fi లో ఉన్నాయా, మెయిన్ ఫోన్‌లో కెమెరా నడుస్తోందా చూడండి.'
        : askodoxFill('Paired with {0}, but it is not looking now. Check that both are on the same Wi-Fi and the camera is running on the main phone.', [who]);
  }
  return te ? '$who చూస్తోంది ✓ ఈ ఫోన్ కెమెరాగా పని చేస్తోంది.' : askodoxFill('{0} is watching ✓ This phone works as a camera.', [who]);
}

/// The OLD PHONE side: camera on, a small server on the shop Wi-Fi, pairing only after a tap here.
class AskodoxEyesHelperPhone extends ConsumerStatefulWidget {
  const AskodoxEyesHelperPhone({super.key, required this.onStop});
  final VoidCallback onStop;

  @override
  ConsumerState<AskodoxEyesHelperPhone> createState() => _AskodoxEyesHelperPhoneState();
}

class _AskodoxEyesHelperPhoneState extends ConsumerState<AskodoxEyesHelperPhone> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  AskodoxEyesPhoneCamera? _cam;
  AskodoxEyesHelperServer? _server;
  String _id = '', _token = '', _main = '', _name = '', _note = '';
  List<String> _ips = const [];
  bool? _charging;
  int? _battery;
  AskodoxEyesStand _stand = AskodoxEyesStand.waiting;
  List<int>? _before;
  Timer? _tick, _health;
  Completer<bool>? _ask;
  String _askMain = '';

  // owner 2026-12-11: a camera phone keeps watching with the screen dark or locked (newer apps; else screen on)
  final _keep = AskodoxEyesKeep();

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _health?.cancel();
    if (_ask?.isCompleted == false) _ask!.complete(false);
    unawaited(_keep.stop());
    unawaited(_server?.stop());
    unawaited(_cam?.stop());
    unawaited(_screen(false));
    super.dispose();
  }

  Future<void> _screen(bool on) => on ? AskodoxScreenRest.instance.watch(this) : AskodoxScreenRest.instance.stop(this);

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(askodoxEyesHelperPrefs, jsonEncode({'id': _id, 'token': _token, 'main': _main}));
  }

  Future<void> _open() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = jsonDecode(prefs.getString(askodoxEyesHelperPrefs) ?? '{}');
      if (raw is Map) {
        _id = '${raw['id'] ?? ''}';
        _token = '${raw['token'] ?? ''}';
        _main = '${raw['main'] ?? ''}';
      }
    } catch (_) {}
    if (_id.isEmpty) {
      _id = askodoxEyesHelperSecret(9);
      await _save();
    }
    int? totalMb;
    try {
      final h = await _device.invokeMethod<Map>('deviceHealth');
      totalMb = int.tryParse('${h?['deviceTotalMb']}');
      _name = '${h?['model'] ?? ''}';
      _charging = h?['charging'] is bool ? h!['charging'] as bool : null;
      _battery = int.tryParse('${h?['batteryPercent'] ?? ''}');
    } catch (_) {}
    if (!mounted) return;
    final cam = _cam = AskodoxEyesPhoneCamera(lowMemory: askodoxEyesLiveCamsFor(totalMb) <= 1);
    final opened = await cam.start();
    if (!mounted) return unawaited(cam.stop()); // he went back while it opened: nothing stays on
    if (!opened) {
      if (mounted) {
        setState(() => _note = askodoxWords(_te, 'కెమెరా తెరవలేకపోయాను. ASKODOX కి కెమెరా అనుమతి ఇవ్వండి (Settings → Apps → ASKODOX → Camera).', 'Could not open the camera. Give ASKODOX camera permission (Settings → Apps → ASKODOX → Camera).'));
      }
      return;
    }
    final server = _server = AskodoxEyesHelperServer(
      id: _id,
      name: _name.isEmpty ? 'Phone' : _name,
      token: _token,
      grey: (w, h) => cam.grey(w, h),
      picture: (sub) => sub ? cam.colorPicture() : cam.picture(sub: false),
      status: () async => {
        'charging': _charging,
        'battery': _battery,
        'stand': _stand.name,
      },
      askPair: _askPair,
      onPaired: (token, main) {
        _token = token;
        _main = main;
        unawaited(_save());
        if (mounted) setState(() {});
      },
    );
    try {
      await server.start();
    } catch (_) {
      if (mounted) {
        setState(() => _note = askodoxWords(_te, 'ఈ ఫోన్ లో కెమెరా server మొదలవలేదు. ASKODOX మూసి మళ్ళీ తెరవండి.', 'Could not start the camera server on this phone. Close and reopen ASKODOX.'));
      }
      return;
    }
    if (mounted) _ips = await askodoxEyesOwnAddresses();
    if (mounted && (await askodoxEyesDualSupport()).keep && mounted) await _keep.start(_te);
    if (!mounted) {
      unawaited(server.stop());
      unawaited(cam.stop());
      return unawaited(_keep.stop());
    }
    await _screenRun();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _look());
    _health = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(_checkHealth()));
    if (mounted) setState(() {});
  }

  /// With the screen-off service the screen may go dark (dimmed while it shows); without it, on as before.
  Future<void> _screenRun() async {
    if (!mounted) return; // nobody could take it back any more
    final plan = askodoxEyesKeepPlan(_keep.on);
    await AskodoxScreenRest.instance.watch(this, keepOn: plan.keepScreenOn, dim: plan.dim);
  }

  Future<void> _checkHealth() async {
    if (_keep.on) {
      await _keep.renew(_te);
      if (!_keep.on) await _screenRun();
    }
    try {
      final h = await _device.invokeMethod<Map>('deviceHealth');
      _charging = h?['charging'] is bool ? h!['charging'] as bool : null;
      _battery = int.tryParse('${h?['batteryPercent'] ?? ''}');
    } catch (_) {}
    _ips = await askodoxEyesOwnAddresses();
    if (mounted) setState(() {});
  }

  void _look() {
    final g = _cam?.grey(askodoxEyesGridW, askodoxEyesGridH);
    if (g == null || !mounted) return;
    final hint = askodoxEyesStandHint(g, _before);
    _before = g;
    if (hint == _stand) {
      setState(() {}); // the "main phone is watching" line moves on
      return;
    }
    setState(() => _stand = hint);
    if (hint != AskodoxEyesStand.waiting && hint != AskodoxEyesStand.ok) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxEyesStandLine(hint, _te), _te ? 'te' : 'en')
          .catchError((_) {}));
    }
  }

  Future<bool> _askPair(String main) {
    final c = _ask = Completer<bool>();
    if (mounted) setState(() => _askMain = main);
    unawaited(ref
        .read(askodoxGuideSpeakerProvider)(
            askodoxWords(_te, 'మెయిన్ ఫోన్ ఈ ఫోన్‌ని కెమెరాగా కలుపుతోంది. సరే అయితే అవును నొక్కండి.', 'The main phone wants this phone as a camera. Tap yes if that is right.'),
            _te ? 'te' : 'en')
        .catchError((_) {}));
    return c.future;
  }

  void _answer(bool yes) {
    final c = _ask;
    _ask = null;
    if (c != null && !c.isCompleted) c.complete(yes);
    setState(() {});
  }

  Future<void> _stopAll() async {
    _token = '';
    _main = '';
    await _save();
    widget.onStop();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final ctrl = _cam?.controller;
    final paired = _token.isNotEmpty;
    final cards = <Widget>[];
    if (_ask != null) {
      cards.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesHelperPair'),
        te: te,
        title: askodoxWords(te, 'జత చేయాలా?', 'Pair?'),
        line: te
            ? 'మెయిన్ ఫోన్ "${_askMain.isEmpty ? '?' : _askMain}" ఈ ఫోన్‌ని కెమెరాగా కలుపుతోంది. మీ షాప్ ఫోనేనా?'
            : askodoxFill('The main phone "{0}" wants this phone as a camera. Is it your shop\'s phone?', [_askMain.isEmpty ? '?' : _askMain]),
        yes: () => _answer(true),
        no: () => _answer(false),
      ));
    }
    cards.add(AskodoxEyesAsk(
      key: const ValueKey('askodoxEyesHelper'),
      te: te,
      title: askodoxWords(te, 'ఈ ఫోన్ = కెమెరా', 'This phone = a camera'),
      line: '${askodoxEyesStandLine(_stand, te).split('.').first}.\n'
          '${askodoxEyesHelperLine(paired: paired, main: _main, te: te, lastSeen: _server?.lastSeen)}',
      // this phone is not a camera any more: the pairing is removed
      noLabel: askodoxWords(te, 'కెమెరాగా వద్దు', 'Remove as camera'),
      no: _stopAll,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (ctrl != null && ctrl.value.isInitialized)
          ClipRRect(
              borderRadius: BorderRadius.circular(12), child: AspectRatio(aspectRatio: 3 / 4, child: CameraPreview(ctrl))),
        AskodoxTeach(
          id: 'camera-helper',
          te: te,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (k, tTe, tEn) in const [
              ('high', 'ఎత్తుగా: గోడ / స్టాండ్', 'High: wall or stand'),
              ('charge', 'ఛార్జర్ పెట్టి ఉంచండి', 'Keep it on the charger'),
              ('wifi', 'మెయిన్ ఫోన్ ఉన్న Wi-Fi లోనే', 'Same Wi-Fi as the main phone'),
            ])
              Text('• ${te ? tTe : askodoxInWords(tEn)}', key: ValueKey('askodoxEyesHelperTip-$k')),
          ]),
        ),
      ]),
    ));
    final muted = TextStyle(color: AskodoxLook.muted, fontSize: 12);
    if (_charging == false) {
      cards.add(Text(
          te
              ? 'ఛార్జింగ్‌లో లేదు${_battery == null ? '' : ' (బ్యాటరీ $_battery%)'}. రోజంతా కెమెరాగా ఉండాలంటే ఛార్జర్ పెట్టండి.'
              : askodoxFill('Not charging{0}. Put it on the charger to watch all day.', [_battery == null ? '' : askodoxFill(' (battery {0}%)', [_battery])]),
          key: const ValueKey('askodoxEyesHelperCharge')));
    }
    if (_ips.isNotEmpty) cards.add(Text('${askodoxWords(te, 'ఈ ఫోన్ Wi-Fi అడ్రస్', 'This phone\'s Wi-Fi address')}: ${_ips.join(', ')}', style: muted));
    // where the picture goes always stands; how the screen behaves is only a tip
    cards.add(Text(
        askodoxWords(te, 'ఈ ఫోన్‌లో ఏమీ సేవ్ అవ్వదు. బొమ్మ షాప్ Wi-Fi లోనే మెయిన్ ఫోన్‌కి మాత్రమే వెళ్తుంది, ASKODOX కి వెళ్ళదు.',
            'Nothing is saved on this phone. The picture goes only to the main phone over the shop Wi-Fi, never to ASKODOX.'),
        style: muted));
    cards.add(AskodoxTeach(
      id: 'camera-helper',
      te: te,
      ask: false, // the tips above ask
      child: Text(
          _keep.on
              ? askodoxWords(te, 'స్క్రీన్ ఆఫ్ అయినా చూస్తూనే ఉంటాను; ఈ పేజీ తెరిచే ఉంచండి.', 'I keep watching with the screen off; keep this page open.')
              : askodoxWords(te, 'స్క్రీన్ ఆన్‌లో ఉంటుంది; 5 నిమిషాలు ఎవరూ తాకకపోతే కాంతి తగ్గిస్తాను.', 'The screen stays on; untouched for 5 minutes it gets dim.'),
          style: muted),
    ));
    if (_note.isNotEmpty) cards.add(Text(_note, key: const ValueKey('askodoxEyesHelperNote')));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
  }
}
