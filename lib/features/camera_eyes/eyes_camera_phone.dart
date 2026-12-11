import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/push_registration.dart';
import '../pos/data/pos_repository.dart';
import '../shop_cameras/shop_cameras_logic.dart';
import '../shop_cameras/shop_cameras_screen.dart' show askodoxShopCamPrefsKey;
import 'eyes_crypto.dart';
import 'eyes_dvr.dart';
import 'eyes_logic.dart';
import 'eyes_runner.dart';
import 'eyes_store.dart';
import 'eyes_vision.dart';
import 'eyes_widgets.dart';

const _device = MethodChannel('com.askodox.app/device');

/// How many cameras this phone can watch live by day, from its memory (2 GB -> 1, 3-4 GB -> 2, more -> 4).
int askodoxEyesLiveCamsFor(int? totalMb) {
  if (totalMb == null || totalMb <= 0) return 2;
  if (totalMb <= 2600) return 1;
  if (totalMb <= 4600) return 2;
  return 4;
}

/// Default place for camera [index] when the AI could not guess: the plan's places in order.
String askodoxEyesDefaultPlace(List<String> places, int index) =>
    places.isEmpty ? 'door' : places[index.clamp(0, places.length - 1)];

/// The CAMERA PHONE side: set up once (DVR, each camera's job, scale, birds per trip, night), pair with the owner's
/// phone, then run with the screen on.
class AskodoxEyesCameraPhone extends ConsumerStatefulWidget {
  const AskodoxEyesCameraPhone({super.key, required this.businessId, required this.plan});
  final String businessId;
  final Map<String, Object?> plan;

  @override
  ConsumerState<AskodoxEyesCameraPhone> createState() => _AskodoxEyesCameraPhoneState();
}

enum _Step { dvr, password, cams, scale, perTrip, night, pair, run }

class _AskodoxEyesCameraPhoneState extends ConsumerState<AskodoxEyesCameraPhone> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  _Step _step = _Step.dvr;
  AskodoxEyesPhone _phone = const AskodoxEyesPhone();
  String _brand = 'hikvision', _host = '', _user = 'admin', _custom = '';
  final _pass = TextEditingController();
  List<AskodoxEyesFound> _found = const [];
  bool _busy = false, _nightOn = true;
  String _note = '';
  AskodoxEyesDvr? _dvr;

  // cameras step
  final Map<int, List<int>> _pictures = {};
  List<AskodoxEyesCam> _draft = const [];
  int _camAt = 0;

  // pair step
  String _key = '', _kid = '';
  DateTime? _qrUntil;

  // run step
  AskodoxEyesRunner? _runner;
  AskodoxEyesDisplayReader? _reader;
  Timer? _refresh;
  String _runNote = '';

  List<Map<String, Object?>> get _places => [
        for (final p in (widget.plan['places'] is List ? widget.plan['places'] as List : const []))
          if (p is Map) Map<String, Object?>.from(p)
      ];
  List<String> get _placeKeys => [for (final p in _places) '${p['key']}'];
  String _placeName(String key) {
    for (final p in _places) {
      if (p['key'] == key) return '${_te ? p['te'] : p['en']}';
    }
    return key;
  }

  String get _nightFrom => '${(widget.plan['night'] as Map?)?['from'] ?? '22:00'}';
  String get _nightTo => '${(widget.plan['night'] as Map?)?['to'] ?? '06:00'}';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    unawaited(_runner?.stop());
    unawaited(_reader?.close());
    _dvr?.close();
    _pass.dispose();
    unawaited(_screen(false));
    super.dispose();
  }

  Future<void> _screen(bool on) async {
    try {
      await _device.invokeMethod('keepScreenOn', {'on': on});
      await _device.invokeMethod('screenDim', {'on': on});
    } catch (_) {}
  }

  Future<void> _load() async {
    _phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, widget.businessId));
    final cam = await askodoxEyesRead(askodoxShopCamPrefsKey, widget.businessId);
    _host = '${cam['host'] ?? ''}';
    _user = '${cam['user'] ?? 'admin'}';
    _pass.text = '${cam['password'] ?? ''}';
    _custom = '${cam['custom'] ?? ''}';
    final b = '${cam['brand'] ?? ''}';
    if (askodoxCamBrands.contains(b)) _brand = b;
    final key = await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId);
    _key = '${key['key'] ?? ''}';
    _kid = '${key['kid'] ?? ''}';
    _nightOn = _phone.cams.isEmpty
        ? (_places.where((p) => p['key'] == 'night').firstOrNull?['night_default'] == true)
        : _phone.cams.any((c) => c.night);
    if (_phone.registered && _phone.cams.isNotEmpty && _key.isNotEmpty && _host.isNotEmpty) {
      _step = _Step.run;
    } else if (_host.isEmpty) {
      unawaited(_scan());
    } else {
      _step = _Step.dvr;
    }
    if (_phone.cams.isEmpty) {
      try {
        final raw = await _device.invokeMethod<Map>('deviceHealth');
        _phone = _phone.copyWith(liveCams: askodoxEyesLiveCamsFor(int.tryParse('${raw?['deviceTotalMb']}')));
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveDvr() async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, Object?> all;
    try {
      final raw = jsonDecode(prefs.getString(askodoxShopCamPrefsKey) ?? '{}');
      all = raw is Map ? Map<String, Object?>.from(raw) : {};
    } catch (_) {
      all = {};
    }
    all[widget.businessId] = {'host': _host, 'user': _user, 'password': _pass.text, 'custom': _custom, 'brand': _brand};
    await prefs.setString(askodoxShopCamPrefsKey, jsonEncode(all));
  }

  Future<void> _savePhone(AskodoxEyesPhone p) async {
    _phone = p;
    await askodoxEyesWrite(askodoxEyesPhonePrefs, widget.businessId, p.toJson());
  }

  AskodoxEyesDvr _newDvr() {
    _dvr?.close();
    return _dvr = AskodoxEyesDvr(brand: _brand, host: _host, user: _user, password: _pass.text, custom: _custom);
  }

  // ---------------------------------------------------------------------------------------------- DVR

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _note = _te ? 'షాప్ Wi-Fi లో DVR వెతుకుతున్నాను...' : 'Looking for the DVR on the shop Wi-Fi...';
    });
    final found = await askodoxEyesScan();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = found;
      if (found.isNotEmpty) {
        _host = found.first.host;
        _brand = found.first.brand;
        _note = '';
      } else {
        _note = _te
            ? 'DVR దొరకలేదు. ఈ ఫోన్ DVR ఉన్న Wi-Fi లోనే ఉందా? XMEye / ఇతర DVR అయితే "ఇతర" ఎంచుకోండి.'
            : 'No DVR found. Is this phone on the same Wi-Fi as the DVR? For XMEye / other DVRs pick "Other".';
      }
    });
  }

  Future<void> _tryPassword() async {
    setState(() {
      _busy = true;
      _note = '';
    });
    final dvr = _newDvr();
    final pic = await dvr.picture(1);
    if (!mounted) return;
    if (pic == null) {
      setState(() {
        _busy = false;
        _note = dvr.state == AskodoxEyesDvrState.wrongPassword
            ? (_te
                ? 'పాస్వర్డ్ సరిపోలేదు. ఒక్కసారి మాత్రమే ప్రయత్నించాను (DVR lock అవ్వకుండా). సరిచూసి మళ్ళీ నొక్కండి.'
                : 'Password did not match. I tried only once (so the DVR does not lock). Check it and tap again.')
            : (_te ? 'DVR నుండి ఫోటో రాలేదు. Wi-Fi చూడండి.' : 'No picture from the DVR. Check the Wi-Fi.');
      });
      return;
    }
    await _saveDvr();
    await _findCams(dvr, first: pic);
  }

  // ---------------------------------------------------------------------------------------------- cameras

  Future<void> _findCams(AskodoxEyesDvr dvr, {required List<int> first}) async {
    setState(() => _note = _te ? 'కెమెరాలు చూస్తున్నాను...' : 'Looking at the cameras...');
    _pictures
      ..clear()
      ..[1] = first;
    for (var n = 2; n <= 16; n++) {
      final p = await dvr.picture(n, sub: false);
      if (p == null) {
        if (n > 4) break; // past the first empty channel after 4: no more cameras
        continue;
      }
      _pictures[n] = p;
    }
    final old = {for (final c in _phone.cams) c.no: c};
    final draft = <AskodoxEyesCam>[];
    var i = 0;
    for (final no in _pictures.keys.toList()..sort()) {
      draft.add(old[no] ??
          AskodoxEyesCam(
            no: no,
            place: askodoxEyesDefaultPlace(_placeKeys, i),
            line: const AskodoxEyesLine(0.1, 0.55, 0.9, 0.55),
            night: _nightOn,
          ));
      i++;
    }
    if (!mounted) return;
    setState(() {
      _draft = draft;
      _camAt = 0;
      _busy = false;
      _note = '';
      _step = _Step.cams;
    });
    if (old.isEmpty) unawaited(_guess(0));
  }

  /// The AI's guess for one camera: faces pixelated on THIS phone first; nothing leaves if that fails.
  Future<void> _guess(int at) async {
    if (at >= _draft.length) return;
    final cam = _draft[at];
    final pic = _pictures[cam.no];
    if (pic == null) return;
    setState(() => _busy = true);
    try {
      final safe = await askodoxEyesBlurForGuess(pic);
      if (safe != null) {
        final g = await _repo.eyesGuess(widget.businessId, base64Encode(safe));
        final place = '${g['place'] ?? ''}';
        final line = AskodoxEyesLine.from(g['line'], g['inside']);
        final display = AskodoxEyesBox.from(g['display']);
        _draft[at] = cam.copyWith(
          place: _placeKeys.contains(place) ? place : null,
          line: line,
          display: display,
          zone: place == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
        );
      }
    } catch (_) {
      // keep the default guess; the owner says yes / no
    }
    if (mounted) setState(() => _busy = false);
  }

  void _nextPlace() {
    final cam = _draft[_camAt];
    final keys = _placeKeys;
    final next = keys.isEmpty ? 'door' : keys[(keys.indexOf(cam.place) + 1) % keys.length];
    setState(() => _draft[_camAt] = cam.copyWith(
          place: next,
          zone: next == 'counter' ? const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95) : null,
          clearZone: next != 'counter',
        ));
  }

  Future<void> _camDone(bool keep) async {
    if (!keep) _draft[_camAt] = _draft[_camAt].copyWith(on: false);
    if (_camAt + 1 < _draft.length) {
      setState(() => _camAt++);
      unawaited(_guess(_camAt));
      return;
    }
    final cams = [for (final c in _draft) c.copyWith(night: _nightOn && c.on)];
    await _savePhone(_phone.copyWith(cams: cams));
    setState(() => _step = cams.any((c) => c.on && c.display != null) ? _Step.scale : _Step.perTrip);
    if (_step == _Step.scale) unawaited(_guessDecimals());
  }

  int _decimals = 2;
  double? _scaleRead;

  /// Reads the display once now to guess how many digits come after the point.
  Future<void> _guessDecimals() async {
    final cam = _phone.cams.where((c) => c.on && c.display != null).firstOrNull;
    final pic = cam == null ? null : await _dvr?.picture(cam.no, sub: false);
    if (cam == null || pic == null) return;
    final reader = _reader ??= AskodoxEyesDisplayReader();
    for (final d in const [2, 3, 1, 0]) {
      final v = await reader.read(pic, cam.display!, decimals: d);
      if (v != null) {
        if (mounted) {
          setState(() {
            _decimals = d;
            _scaleRead = v;
          });
        }
        return;
      }
    }
  }

  // ---------------------------------------------------------------------------------------------- pair + run

  Future<void> _pair() async {
    setState(() => _busy = true);
    try {
      if (_key.isEmpty) {
        _key = askodoxEyesNewKey();
        _kid = askodoxEyesKid(_key);
        await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, {'key': _key, 'kid': _kid});
      }
      String token = '';
      try {
        token = await ref.read(askodoxPushBackendProvider).token() ?? '';
      } catch (_) {}
      final out = await _repo.eyesDevice(widget.businessId, pushToken: token, kid: _kid);
      await _savePhone(_phone.copyWith(secret: '${out['secret'] ?? ''}'));
      setState(() {
        _qrUntil = DateTime.now().add(const Duration(minutes: 2));
        _step = _Step.pair;
      });
    } catch (_) {
      _note = _te ? 'జత కాలేదు. నెట్ చూడండి (ఓనర్ / మేనేజర్ మాత్రమే).' : 'Could not pair. Check the net (owner / manager only).';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _start() async {
    final dvr = _dvr ?? _newDvr();
    final reader = _reader ??= AskodoxEyesDisplayReader();
    final runner = AskodoxEyesRunner(
      businessId: widget.businessId,
      phone: _phone,
      keyB64: _key,
      nightFrom: _nightFrom,
      nightTo: _nightTo,
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) => dvr.picture(cam, sub: sub),
        grey: (jpeg, w, h) => askodoxEyesGrey(jpeg, w: w, h: h),
        readDisplay: (jpeg, box, decimals) => reader.read(jpeg, box, decimals: decimals),
        crop: (jpeg, box) {
          final c = askodoxEyesCrop(jpeg, box, maxW: 320, quality: 80);
          return c == null ? null : askodoxEyesB64(c);
        },
        ask: (b64) async {
          try {
            final out = await _repo.eyesAsk(widget.businessId, _phone.secret, b64);
            return double.tryParse('${out['kg']}');
          } catch (_) {
            return null;
          }
        },
        putBox: (box, {bool news = false}) async {
          try {
            await _repo.eyesPutBox(widget.businessId, _phone.secret, box, news: news);
            return true;
          } catch (_) {
            return false;
          }
        },
        alert: (name) async {
          try {
            await _repo.eyesAlert(widget.businessId, _phone.secret, name);
          } catch (_) {}
        },
        alive: (from, to) async {
          try {
            final out = await _repo.eyesAlive(widget.businessId, _phone.secret, guardFrom: from, guardTo: to);
            return DateTime.tryParse('${out['server_time']}');
          } catch (_) {
            return null;
          }
        },
        savePhone: _savePhone,
      ),
      onNote: (te, en) {
        if (mounted) setState(() => _runNote = _te ? te : en);
      },
    );
    _runner = runner..start();
    await _screen(true);
    _refresh?.cancel();
    _refresh = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
    setState(() {});
  }

  Future<void> _stop() async {
    _refresh?.cancel();
    await _runner?.stop();
    final p = _runner?.phone;
    if (p != null) await _savePhone(p);
    _runner = null;
    await _screen(false);
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------------------------- build

  Widget _chip(String key, String label, bool on, VoidCallback tap) =>
      ChoiceChip(key: ValueKey(key), label: Text(label), selected: on, onSelected: (_) => tap());

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final cards = <Widget>[];
    switch (_step) {
      case _Step.dvr:
        final brandName = askodoxCamBrandName(_brand);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesDvr'),
          te: te,
          busy: _busy,
          title: te ? 'DVR' : 'DVR',
          line: _host.isEmpty
              ? (te ? 'DVR ఇంకా దొరకలేదు.' : 'No DVR found yet.')
              : (te ? '$brandName DVR $_host దొరికింది. ఇదేనా?' : 'Found $brandName DVR at $_host. Is this it?'),
          yes: _host.isEmpty ? null : () => setState(() => _step = _Step.password),
          no: () {
            final i = _found.indexWhere((f) => f.host == _host);
            if (i >= 0 && i + 1 < _found.length) {
              setState(() {
                _host = _found[i + 1].host;
                _brand = _found[i + 1].brand;
              });
            } else {
              unawaited(_scan());
            }
          },
          chips: [
            for (final b in askodoxCamBrands)
              _chip('askodoxEyesBrand-$b', askodoxCamBrandName(b), _brand == b, () => setState(() => _brand = b)),
          ],
        ));
      case _Step.password:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPassword'),
          te: te,
          busy: _busy,
          title: te ? 'DVR పాస్వర్డ్' : 'DVR password',
          line: te
              ? 'DVR పాస్వర్డ్ ఈ ఫోన్ లోనే ఉంటుంది, ASKODOX కి వెళ్ళదు. యూజర్: $_user'
              : 'The DVR password stays on this phone; it never goes to ASKODOX. User: $_user',
          yesLabel: te ? 'కెమెరాలు చూడు' : 'Look at the cameras',
          yes: _tryPassword,
          stop: () => setState(() => _step = _Step.dvr),
          chips: [
            for (final u in const ['admin', 'user'])
              _chip('askodoxEyesUser-$u', u, _user == u, () => setState(() => _user = u)),
          ],
          child: TextField(
            key: const ValueKey('askodoxEyesPass'),
            controller: _pass,
            obscureText: true,
            decoration: InputDecoration(labelText: te ? 'పాస్వర్డ్' : 'Password'),
          ),
        ));
      case _Step.cams:
        if (_draft.isNotEmpty) {
          final cam = _draft[_camAt];
          final pic = _pictures[cam.no];
          final hasLine = _places.where((p) => p['key'] == cam.place).firstOrNull?['pieces'] is List &&
              ((_places.firstWhere((p) => p['key'] == cam.place)['pieces'] as List).contains('line'));
          cards.add(AskodoxEyesAsk(
            key: ValueKey('askodoxEyesCam-${cam.no}'),
            te: te,
            busy: _busy,
            title: te ? 'కెమెరా ${cam.no} (${_camAt + 1}/${_draft.length})' : 'Camera ${cam.no} (${_camAt + 1}/${_draft.length})',
            line: te
                ? 'ఇది "${_placeName(cam.place)}" అనుకుంటున్నాను.${hasLine ? ' నారింజ గీత దాటితే లెక్క (పచ్చ చుక్క = లోపల). గీత మార్చాలంటే ఫోటో పై రెండు చోట్ల నొక్కండి.' : ''} సరేనా?'
                : 'I think this is "${_placeName(cam.place)}".${hasLine ? ' Crossing the orange line is counted (green dot = inside). Tap two points on the picture to move the line.' : ''} OK?',
            yes: () => _camDone(true),
            no: _nextPlace,
            stop: () => _camDone(false),
            chips: [
              if (hasLine)
                _chip('askodoxEyesInside-${cam.no}', te ? 'లోపల వైపు మార్చు' : 'Swap inside', false, () {
                  final l = cam.line;
                  if (l == null) return;
                  setState(() => _draft[_camAt] = cam.copyWith(
                      line: AskodoxEyesLine(l.x1, l.y1, l.x2, l.y2, inside: l.inside == 'a' ? 'b' : 'a')));
                }),
            ],
            child: pic == null
                ? null
                : AskodoxEyesPicture(
                    jpeg: pic,
                    line: hasLine ? cam.line : null,
                    zone: cam.zone,
                    display: cam.display,
                    onLine: hasLine ? (l) => setState(() => _draft[_camAt] = cam.copyWith(line: l)) : null,
                  ),
          ));
          cards.add(Text(
              te
                  ? 'ఫోటో ఈ ఫోన్ లోనే ఉంటుంది. గుర్తించడానికి ఒక్క ఫోటో AI కి వెళ్తుంది, ముఖాలు ఈ ఫోన్ లోనే మసకబారుస్తాను.'
                  : 'The picture stays on this phone. One picture goes to the AI to guess, with faces blurred on this phone first.',
              style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
        }
      case _Step.scale:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesScale'),
          te: te,
          title: te ? 'కాటా' : 'Scale',
          line: _scaleRead != null
              ? (te
                  ? 'కాటా పై $_scaleRead kg చదివాను. point తర్వాత $_decimals అంకెలు. సరేనా?'
                  : 'I read $_scaleRead kg on the scale: $_decimals digits after the point. OK?')
              : (te
                  ? 'కాటా పై point తర్వాత $_decimals అంకెలు ఉంటాయా?'
                  : 'Does the scale show $_decimals digits after the point?'),
          yes: () async {
            await _savePhone(_phone.copyWith(cams: [
              for (final c in _phone.cams) c.display == null ? c : c.copyWith(decimals: _decimals)
            ]));
            setState(() => _step = _Step.perTrip);
          },
          no: () => setState(() => _decimals = (_decimals + 1) % 4),
          stop: () async {
            await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.copyWith(clearDisplay: true)]));
            setState(() => _step = _Step.perTrip);
          },
          chips: [
            for (final d in const [0, 1, 2, 3])
              _chip('askodoxEyesDecimals-$d', '$d', _decimals == d, () => setState(() => _decimals = d)),
          ],
        ));
      case _Step.perTrip:
        final item = askodoxEyesItem(_phone.item);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPerTrip'),
          te: te,
          title: te ? 'ఒక trip లో ఎన్ని?' : 'How many in one trip?',
          line: te
              ? 'బండి నుండి ఒక్కసారి సుమారు ${_phone.perTrip} ${item.te} దించుతారు. సరేనా? (మీ "కాదు" జవాబులతో నేర్చుకుంటాను)'
              : 'About ${_phone.perTrip} ${item.en} are carried in one trip from the van. OK? (I learn from your "no" answers)',
          yes: () => setState(() => _step = _Step.night),
          no: () {
            const steps = [5, 8, 10, 12, 15, 20];
            final i = steps.indexOf(_phone.perTrip);
            unawaited(_savePhone(_phone.copyWith(perTrip: steps[(i + 1) % steps.length])));
            setState(() {});
          },
          chips: [
            for (final it in askodoxEyesItems)
              _chip('askodoxEyesItem-${it.key}', te ? it.te : it.en, _phone.item == it.key, () {
                unawaited(_savePhone(_phone.copyWith(item: it.key)));
                setState(() {});
              }),
            for (final n in const [5, 8, 10, 12, 15, 20])
              _chip('askodoxEyesPer-$n', '$n', _phone.perTrip == n, () {
                unawaited(_savePhone(_phone.copyWith(perTrip: n)));
                setState(() {});
              }),
          ],
        ));
      case _Step.night:
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesNight'),
          te: te,
          title: te ? 'రాత్రి కాపలా' : 'Night guard',
          line: te
              ? 'రాత్రి $_nightFrom నుండి $_nightTo వరకు కదలిక వస్తే మీ ఫోన్ లో గట్టిగా alert పెట్టనా? మొదటి రాత్రి practice: ఏమి మోగదు, ఉదయం ఏమి మోగేదో చూపిస్తాను.'
              : 'From $_nightFrom to $_nightTo, ring a loud alert on your phone on movement? The first night is practice: nothing rings, in the morning I show what would have.',
          yes: () async {
            _nightOn = true;
            await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.copyWith(night: c.on)]));
            await _pair();
          },
          no: () async {
            _nightOn = false;
            await _savePhone(_phone.copyWith(cams: [for (final c in _phone.cams) c.copyWith(night: false)]));
            await _pair();
          },
        ));
      case _Step.pair:
        final live = _qrUntil != null && DateTime.now().isBefore(_qrUntil!);
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesPair'),
          te: te,
          title: te ? 'ఓనర్ ఫోన్ తో జత' : 'Pair with the owner phone',
          line: live
              ? (te
                  ? 'ఓనర్ ఫోన్ లో ASKODOX → కెమెరా కళ్ళు → "QR scan" తో ఈ QR scan చేయండి. 2 నిమిషాలు మాత్రమే కనిపిస్తుంది.'
                  : 'On the owner phone open ASKODOX → Camera eyes → "Scan QR" and scan this. It shows for 2 minutes only.')
              : (te ? 'QR సమయం అయిపోయింది.' : 'The QR has timed out.'),
          yesLabel: te ? 'ప్రారంభించు' : 'Start',
          yes: () => setState(() => _step = _Step.run),
          no: live ? null : () => setState(() => _qrUntil = DateTime.now().add(const Duration(minutes: 2))),
          child: live
              ? Center(
                  child: QrImageView(
                      key: const ValueKey('askodoxEyesQr'),
                      data: askodoxEyesQr(widget.businessId, _kid, _key),
                      size: 220,
                      backgroundColor: AskodoxLook.cardA))
              : null,
        ));
      case _Step.run:
        final runner = _runner;
        final lines = runner?.todayLines(te) ?? const <String>[];
        cards.add(AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesRun'),
          te: te,
          title: runner == null ? (te ? 'కెమెరా కళ్ళు సిద్ధం' : 'Camera eyes ready') : (te ? 'చూస్తున్నాను' : 'Watching'),
          line: runner == null
              ? (te
                  ? 'ఈ ఫోన్ ని ఛార్జింగ్ లో, షాప్ Wi-Fi లో ఉంచండి. Screen ఆన్ లో ఉంటుంది (కాంతి తగ్గిస్తాను). మొదలుపెట్టనా?'
                  : 'Keep this phone charging on the shop Wi-Fi. The screen stays on (dimmed). Start?')
              : (runner.practiceNight
                  ? (te ? 'ఈ రాత్రి practice రాత్రి.' : 'Tonight is the practice night.')
                  : (te ? 'రాత్రి కాపలా సిద్ధం.' : 'Night guard is on.')),
          yesLabel: runner == null ? (te ? 'మొదలుపెట్టు' : 'Start') : null,
          yes: runner == null ? _start : null,
          no: runner == null
              ? () => setState(() {
                    _step = _Step.dvr;
                  })
              : null,
          stop: runner == null ? null : _stop,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines) Text('• $l', key: ValueKey('askodoxEyesToday-$l')),
            if (_runNote.isNotEmpty) Text(_runNote, style: const TextStyle(color: AskodoxLook.muted)),
          ]),
        ));
    }
    if (_note.isNotEmpty) {
      cards.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(_note, key: const ValueKey('askodoxEyesNote'))));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
  }
}
