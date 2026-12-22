import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../camera_eyes/eyes_vision.dart';
import '../pos/data/pos_repository.dart';
import 'rack_areas_screen.dart';
import 'shop_cameras_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// DVR address / user / password: on THIS phone only, per shop (account-scoped, see `askodoxAccountScopedKeys`).
const askodoxShopCamPrefsKey = 'askodox.shopcam.v1';

/// Fetches ONE still picture from the DVR (Digest or Basic sign-in, as DVRs ask). Injectable for tests.
typedef AskodoxCamFetch = Future<List<int>?> Function(String url, String user, String password);

Future<List<int>?> askodoxFetchCamPicture(String url, String user, String password) async {
  final uri = Uri.tryParse(url);
  if (uri == null || url.isEmpty) return null;
  final client = http.Client();
  try {
    var res = await client.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode == 401) {
      final challenge = askodoxDigestChallenge(res.headers['www-authenticate'] ?? '');
      final auth = challenge.isEmpty
          ? 'Basic ${base64Encode(utf8.encode('$user:$password'))}'
          : askodoxDigestHeader(
              challenge: challenge, user: user, password: password, method: 'GET',
              uri: uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path);
      res = await client.get(uri, headers: {'Authorization': auth}).timeout(const Duration(seconds: 8));
    }
    final type = res.headers['content-type'] ?? '';
    if (res.statusCode != 200 || !type.startsWith('image/')) return null;
    return res.bodyBytes;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

final askodoxCamFetchProvider = Provider<AskodoxCamFetch>((ref) => askodoxFetchCamPicture);

/// Rack pictures stay sharp enough to read a shelf (the close-ups are cut from them); only the faces are blurred.
const askodoxCamPictureMaxW = 1280;

class AskodoxShopCamerasScreen extends ConsumerStatefulWidget {
  const AskodoxShopCamerasScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopCamerasScreen> createState() => _AskodoxShopCamerasScreenState();
}

class _AskodoxShopCamerasScreenState extends ConsumerState<AskodoxShopCamerasScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _brand = 'hikvision';
  int _every = 15;
  bool _learnOk = false;
  List<AskodoxShopCam> _cams = const [];
  Map<String, Object?> _today = const {};
  bool _loading = true, _saving = false, _running = false;
  String _note = '', _readNote = '';
  Timer? _timer;
  final Map<int, List<int>> _lastGrey = {};
  final Map<int, DateTime> _lastSent = {};
  final Map<int, DateTime> _relookAt = {};
  final _host = TextEditingController();
  final _user = TextEditingController(text: 'admin');
  final _pass = TextEditingController();
  final _custom = TextEditingController();

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _host.dispose();
    _user.dispose();
    _pass.dispose();
    _custom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(askodoxShopCamPrefsKey) ?? '{}');
      final mine = raw is Map ? raw[widget.businessId] : null;
      if (mine is Map) {
        _host.text = '${mine['host'] ?? ''}';
        _user.text = '${mine['user'] ?? 'admin'}';
        _pass.text = '${mine['password'] ?? ''}';
        _custom.text = '${mine['custom'] ?? ''}';
      }
    } catch (_) {
      // Nothing saved on this phone yet.
    }
    try {
      final setup = await _repo.shopCameras(widget.businessId);
      final cams = [for (final c in (setup['cameras'] is List ? setup['cameras'] as List : const [])) AskodoxShopCam.fromJson(c)];
      _cams = [for (final c in cams) if (c != null) c];
      final brand = '${setup['brand'] ?? ''}';
      if (askodoxCamBrands.contains(brand)) _brand = brand;
      _every = int.tryParse('${setup['every_min']}') ?? 15;
      _learnOk = setup['learn_ok'] == true;
    } catch (_) {
      _note = askodoxWords(_te, 'కెమెరా వివరాలు తెరవలేకపోయాను (ఓనర్ / మేనేజర్ మాత్రమే).', 'Could not open the camera setup (owner / manager only).');
    }
    await _refreshToday();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _refreshToday() async {
    try {
      final t = await _repo.shopCamerasToday(widget.businessId);
      if (mounted) setState(() => _today = t);
    } catch (_) {
      // Today stays as it was.
    }
  }

  Future<void> _keepOnPhone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(askodoxShopCamPrefsKey) ?? '{}');
      final all = raw is Map ? Map<String, Object?>.from(raw) : <String, Object?>{};
      all[widget.businessId] = {'host': _host.text.trim(), 'user': _user.text.trim(), 'password': _pass.text, 'custom': _custom.text.trim()};
      await prefs.setString(askodoxShopCamPrefsKey, jsonEncode(all));
    } catch (_) {
      // Kept on screen; saved next time.
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _note = '';
    });
    try {
      await _repo.saveShopCameras(widget.businessId, {
        'brand': _brand,
        'every_min': _every,
        'learn_ok': _learnOk,
        'cameras': [for (final c in _cams) c.toJson()],
      });
      await _keepOnPhone();
      _note = askodoxWords(_te, 'సేవ్ అయ్యింది ✓', 'Saved ✓');
    } catch (_) {
      _note = askodoxWords(_te, 'సేవ్ కాలేదు. ఓనర్ మాత్రమే మార్చగలరు, నెట్ చూడండి.', 'Not saved. Only the owner can change it; check the net.');
    }
    if (mounted) setState(() => _saving = false);
  }

  /// A tiny grey copy of a picture (looking at it is free and stays on the phone).
  Future<List<int>?> _grey(List<int> bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes),
          targetWidth: askodoxMotionW, targetHeight: askodoxMotionH);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      if (data == null) return null;
      final px = data.buffer.asUint8List();
      return [for (var i = 0; i + 3 < px.length; i += 4) (px[i] * 30 + px[i + 1] * 59 + px[i + 2] * 11) ~/ 100];
    } catch (_) {
      return null;
    }
  }

  Future<void> _send(int cam, List<int> bytes, {String trigger = 'timer'}) async {
    _lastSent[cam] = DateTime.now();
    final safe = await askodoxCamSafePicture(
        bytes, (p) => askodoxEyesBlurForGuess(p, maxW: askodoxCamPictureMaxW));
    if (safe == null) {
      _readNote = askodoxWords(_te, 'ముఖాలు మసకబార్చలేకపోయాను, అందుకే ఈ ఫోటో పంపలేదు.', 'Faces could not be blurred, so this picture was not sent.');
      if (mounted) setState(() {});
      return;
    }
    try {
      final out = await _repo.shopCameraRead(
          widget.businessId, cam, {'data': base64Encode(safe), 'mime': 'image/jpeg', 'trigger': trigger});
      final people = out['people'];
      if (out['relook'] == true) {
        final secs = out['relook_in_sec'] is num ? (out['relook_in_sec'] as num).toInt() : 120;
        _relookAt[cam] = DateTime.now().add(Duration(seconds: secs));
      }
      _readNote = _te ? 'కెమెరా $cam: ${people ?? '?'} మంది కనిపించారు' : 'Camera $cam: ${people ?? '?'} people seen';
      final moment = out['trial_moment'];
      if (moment is Map && moment['token'] is String) unawaited(_sendMoment(moment['token'] as String, bytes));
    } on AskodoxPosException catch (e) {
      _readNote = e.code == 'no_guess'
          ? askodoxWords(_te, 'పిల్లలు, పేషెంట్లు ఉండే చోట కెమెరా ఫోటో ఏఐకి పంపం.', 'Where there are children or patients, no camera picture goes to the AI.')
          : e.code == 'too_soon' || e.code == 'daily_cap'
          ? (_te ? 'కెమెరా $cam: $_every నిమిషాల తర్వాత మళ్ళీ' : 'Camera $cam: again after $_every minutes')
          : (_te ? 'కెమెరా $cam: పంపలేకపోయాను' : 'Camera $cam: could not send');
    } catch (_) {
      _readNote = askodoxWords(_te, 'నెట్ సమస్య', 'Network problem');
    }
    if (mounted) setState(() {});
  }

  /// Camera trial moment: the server asked for this reading's picture. Faces and writing are blurred HERE first; if
  /// that fails nothing is sent.
  Future<void> _sendMoment(String token, List<int> bytes) async {
    try {
      final safe = await askodoxTrialMomentPicture(bytes);
      if (safe == null) return;
      await _repo.cameraTrialMoment(widget.businessId, token, base64Encode(safe));
    } catch (_) {}
  }

  /// One round: every camera's still picture from the DVR -> ASKODOX (numbers only come back).
  Future<void> _round() async {
    final fetch = ref.read(askodoxCamFetchProvider);
    var got = 0;
    var sentAny = false;
    for (final c in _cams) {
      final url = askodoxCamSnapshotUrl(_brand, _host.text, c.no, custom: _custom.text);
      final bytes = await fetch(url, _user.text.trim(), _pass.text);
      if (bytes == null || bytes.isEmpty) continue;
      got++;
      final grey = await _grey(bytes);
      final sent = _lastSent[c.no];
      final relook = askodoxRelookDue(_relookAt[c.no], DateTime.now());
      if (relook) _relookAt.remove(c.no);
      final reason = relook ? 'relook' : askodoxMotionSendReason(
        score: grey == null ? 1 : askodoxMotionScore(_lastGrey[c.no] ?? const [], grey),
        minutesSinceSent: sent == null ? null : DateTime.now().difference(sent).inMinutes,
        everyMin: _every,
      );
      if (grey != null) _lastGrey[c.no] = grey;
      if (reason != null) {
        await _send(c.no, bytes, trigger: reason);
        sentAny = true;
      }
    }
    if (got == 0 && mounted) {
      setState(() => _readNote = askodoxWords(_te, 'DVR నుండి ఫోటో రాలేదు. ఈ ఫోన్ షాప్ Wi-Fi లో ఉందా, అడ్రస్ / పాస్వర్డ్ సరిగ్గా ఉన్నాయా చూడండి.', 'No picture from the DVR. Is this phone on the shop Wi-Fi, and the address / password right?'));
    }
    if (sentAny) await _refreshToday();
  }

  Future<void> _toggleReading() async {
    if (_running) {
      _timer?.cancel();
      setState(() => _running = false);
      return;
    }
    await _keepOnPhone();
    setState(() => _running = true);
    unawaited(_round());
    _timer = Timer.periodic(const Duration(seconds: askodoxMotionLookSeconds), (_) => _round());
  }

  Future<void> _photoNow(int cam) async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    await _send(cam, picked.first.bytes, trigger: 'manual');
    await _refreshToday();
  }

  /// Owner 2026-12-20: show ASKODOX where each rack is (it finds them on the DVR picture; the owner says yes or draws).
  Future<void> _markRacks(AskodoxShopCam cam) async {
    final te = _te;
    List<int>? picture;
    var mime = 'image/jpeg';
    final url = askodoxCamSnapshotUrl(_brand, _host.text, cam.no, custom: _custom.text);
    if (url.isNotEmpty) picture = await ref.read(askodoxCamFetchProvider)(url, _user.text.trim(), _pass.text);
    if (picture == null || picture.isEmpty) {
      // Not on the shop Wi-Fi: a photo taken from where the camera looks does the same job.
      if (mounted) {
        setState(() => _readNote = askodoxWords(te, 'DVR ఫోటో రాలేదు. కెమెరా ఉన్న చోటు నుంచి ర్యాక్‌ల ఫోటో తీయండి.', 'No DVR picture. Take a photo of the racks from where the camera is.'));
      }
      final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
      if (picked.isEmpty) return;
      picture = picked.first.bytes;
      mime = picked.first.mimeType;
    }
    if (!mounted) return;
    final out = await Navigator.of(context).push<AskodoxShopCam>(MaterialPageRoute(
        builder: (_) => AskodoxRackAreasScreen(businessId: widget.businessId, cam: cam, picture: picture!, mime: mime)));
    if (out == null || !mounted) return;
    setState(() => _cams = [for (final c in _cams) c.no == out.no ? out : c]);
    await _save();
  }

  Future<void> _editCam([AskodoxShopCam? cam]) async {
    final te = _te;
    final no = cam?.no ?? (_cams.isEmpty ? 1 : _cams.map((c) => c.no).reduce((a, b) => a > b ? a : b) + 1);
    final name = TextEditingController(text: cam?.name ?? '');
    final racks = TextEditingController(text: (cam?.racks ?? const []).join(', '));
    var role = cam?.role ?? 'door';
    final out = await showModalBottomSheet<AskodoxShopCam?>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(te ? 'కెమెరా $no' : 'Camera $no', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
                key: const ValueKey('askodoxShopCamName'),
                controller: name,
                decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు (ఉదా: ముందు గేట్)', 'Name (e.g. front gate)'))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final r in askodoxCamRoles)
                ChoiceChip(
                  key: ValueKey('askodoxShopCamRole-$r'),
                  label: Text(askodoxCamRoleName(r, te)),
                  selected: role == r,
                  onSelected: (_) => setSheet(() => role = r),
                ),
            ]),
            if (role == 'rack') ...[
              const SizedBox(height: 10),
              TextField(
                  key: const ValueKey('askodoxShopCamRacks'),
                  controller: racks,
                  decoration: InputDecoration(
                      labelText: askodoxWords(te, 'ఏ ర్యాక్స్ కనిపిస్తాయి? (కామాతో: బియ్యం, నూనె)', 'Racks it sees (commas: Rice, Oil)'))),
            ],
            const SizedBox(height: 14),
            Row(children: [
              if (cam != null)
                TextButton(
                    key: const ValueKey('askodoxShopCamRemove'),
                    onPressed: () => Navigator.pop(ctx, const AskodoxShopCam(no: -1)),
                    child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
              const Spacer(),
              FilledButton(
                key: const ValueKey('askodoxShopCamOk'),
                onPressed: () => Navigator.pop(
                    ctx,
                    AskodoxShopCam(
                        no: no,
                        name: name.text.trim(),
                        role: role,
                        racks: role == 'rack' ? askodoxCamRackNames(racks.text) : const [],
                        areas: role == 'rack'
                            ? {
                                for (final n in askodoxCamRackNames(racks.text))
                                  if (cam?.areas[n] != null) n: cam!.areas[n]!
                              }
                            : const {})),
                child: Text(askodoxWords(te, 'సరే', 'OK')),
              ),
            ]),
          ]),
        ),
      ),
    );
    name.dispose();
    racks.dispose();
    if (out == null || !mounted) return;
    setState(() {
      final rest = [for (final c in _cams) if (c.no != no) c];
      _cams = out.no < 0 ? rest : ([...rest, out]..sort((a, b) => a.no.compareTo(b.no)));
    });
  }

  Widget _card({required Key key, required String title, required List<Widget> children}) => Card(
        key: key,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final lines = askodoxCamTodayLines(_today, te);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షాప్ కెమెరాలు · AI', 'Shop cameras · AI'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              // Owner 2026-12-18: the free trial and its report come before any buying.
              Card(
                key: const ValueKey('askodoxShopCamTrial'),
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: Icon(Icons.fact_check_outlined, color: AskodoxLook.accentText),
                  title: Text(askodoxWords(te, 'కెమెరా ట్రయల్: ముందు చూసి, తర్వాత నిర్ణయం', 'Camera trial: see first, decide later')),
                  subtitle: Text(askodoxWords(te, 'మీ అనుమతితో 2-3 రోజులు చూసి గ్రాఫ్‌లు, ఖర్చు అంచనాతో రిపోర్ట్. కాదంటే అంతా తొలగిస్తాం.', 'With your permission we watch 2-3 days and give a report with graphs and a cost estimate. Say no and it is all deleted.')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/pos/${widget.businessId}/camera-trial'),
                ),
              ),
              // Owner 2026-12-10: the camera phone counts by itself (trips, scale, night guard), only numbers leave it.
              Card(
                key: const ValueKey('askodoxShopCamEyes'),
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: Icon(Icons.visibility_outlined, color: AskodoxLook.accentText),
                  title: Text(askodoxWords(te, 'కెమెరా కళ్ళు (కొత్తది)', 'Camera eyes (new)')),
                  subtitle: Text(askodoxWords(te, 'CCTV లేకపోయినా పాత ఫోనే కెమెరా: సరుకు, కాటా, రాత్రి కదలిక తనే చూస్తుంది.', 'No CCTV needed: an old phone is the camera and watches goods, the scale and the night.')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/pos/${widget.businessId}/camera-eyes'),
                ),
              ),
              _card(key: const ValueKey('askodoxShopCamToday'), title: askodoxWords(te, 'ఈ రోజు', 'Today'), children: [
                if (lines.isEmpty)
                  Text(askodoxWords(te, 'ఇంకా కెమెరా లెక్క లేదు.', 'No camera counts yet.'))
                else
                  for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $l')),
                const SizedBox(height: 6),
                Text(
                    askodoxWords(te, 'కొన్ని నిమిషాలకు ఒక ఫోటో నుండి లెక్క -- ఒకేసారి కనిపించిన వాళ్ళు, వచ్చిన అందరూ కాదు. ముఖాలు గుర్తుపట్టం, వీడియో ఉంచం.', 'Counts from a picture every few minutes -- people seen at a time, not everyone who came in. No faces identified, no video kept.'),
                    style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
              ]),
              _card(key: const ValueKey('askodoxShopCamReader'), title: askodoxWords(te, 'ఈ ఫోన్ చదువుతుంది', 'This phone reads'), children: [
                Text(askodoxWords(te, 'షాప్ Wi-Fi లో ఉన్న ఒక పాత ఫోన్ లో ఇది తెరిచి, ఛార్జింగ్ లో పెట్టండి. DVR పాస్వర్డ్ ఈ ఫోన్ లోనే ఉంటుంది, ASKODOX కి వెళ్ళదు.', 'Open this on a spare phone on the shop Wi-Fi and keep it charging. The DVR password stays on this phone; it never goes to ASKODOX.')),
                const SizedBox(height: 8),
                TextField(
                    key: const ValueKey('askodoxShopCamHost'),
                    controller: _host,
                    decoration: InputDecoration(labelText: askodoxWords(te, 'DVR అడ్రస్ (ఉదా: 192.168.1.64)', 'DVR address (e.g. 192.168.1.64)'))),
                TextField(
                    key: const ValueKey('askodoxShopCamUser'),
                    controller: _user,
                    decoration: InputDecoration(labelText: askodoxWords(te, 'యూజర్', 'User'))),
                TextField(
                    key: const ValueKey('askodoxShopCamPass'),
                    controller: _pass,
                    obscureText: true,
                    decoration: InputDecoration(labelText: askodoxWords(te, 'పాస్వర్డ్', 'Password'))),
                if (_brand == 'other')
                  TextField(
                      key: const ValueKey('askodoxShopCamCustomUrl'),
                      controller: _custom,
                      decoration: InputDecoration(
                          labelText: askodoxWords(te, 'ఫోటో అడ్రస్ ({n} = కెమెరా నంబర్)', 'Picture address ({n} = camera number)'))),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    key: const ValueKey('askodoxShopCamStart'),
                    onPressed: _cams.isEmpty ? null : _toggleReading,
                    icon: Icon(_running ? Icons.stop_rounded : Icons.play_arrow_rounded),
                    label: Text(_running
                        ? (askodoxWords(te, 'ముగించు', 'Stop')) // a running reader ends with ముగించు (owner 2026-12-20: no ఆపు)
                        : (te ? 'ప్రతి $_every నిమిషాలకు చదువు' : 'Read every $_every minutes')),
                  ),
                ),
                if (_readNote.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(_readNote, key: const ValueKey('askodoxShopCamReadNote'))),
              ]),
              _card(key: const ValueKey('askodoxShopCamSetup'), title: askodoxWords(te, 'కెమెరాలు', 'Cameras'), children: [
                Wrap(spacing: 8, children: [
                  for (final b in askodoxCamBrands)
                    ChoiceChip(
                        key: ValueKey('askodoxShopCamBrand-$b'),
                        label: Text(askodoxCamBrandName(b)),
                        selected: _brand == b,
                        onSelected: (_) => setState(() => _brand = b)),
                ]),
                const SizedBox(height: 6),
                Wrap(spacing: 8, children: [
                  for (final m in const [5, 15, 30, 60])
                    ChoiceChip(
                        key: ValueKey('askodoxShopCamEvery-$m'),
                        label: Text(te ? '$m నిమి' : '$m min'),
                        selected: _every == m,
                        onSelected: (_) => setState(() => _every = m)),
                ]),
                Text(
                    askodoxWords(te, 'తక్కువ నిమిషాలు = ఎక్కువ AI ఖర్చు.', 'Fewer minutes = more AI cost.'),
                    style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
                const SizedBox(height: 6),
                for (final c in _cams)
                  ListTile(
                    key: ValueKey('askodoxShopCam-${c.no}'),
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text('${c.no}')),
                    title: Text(c.name.isEmpty ? askodoxCamRoleName(c.role, te) : c.name),
                    subtitle: Text([
                      askodoxCamRoleName(c.role, te),
                      ...c.racks,
                      if (c.role == 'rack')
                        c.areas.isEmpty
                            ? (askodoxWords(te, 'ర్యాక్ చోటు ఇంకా గుర్తు లేదు', 'rack places not marked'))
                            : (te ? '${c.areas.length} ర్యాక్ చోట్లు ✓' : '${c.areas.length} rack places ✓'),
                    ].join(' · ')),
                    onTap: () => _editCam(c),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (c.role == 'rack')
                        IconButton(
                          key: ValueKey('askodoxShopCamMarkRacks-${c.no}'),
                          tooltip: askodoxWords(te, 'ర్యాక్‌లు ఎక్కడ', 'Where the racks are'),
                          icon: const Icon(Icons.shelves),
                          onPressed: () => _markRacks(c),
                        ),
                      IconButton(
                        key: ValueKey('askodoxShopCamPhoto-${c.no}'),
                        tooltip: askodoxWords(te, 'ఇప్పుడే ఫోటో', 'Photo now'),
                        icon: const Icon(Icons.photo_camera_outlined),
                        onPressed: () => _photoNow(c.no),
                      ),
                    ]),
                  ),
                TextButton.icon(
                    key: const ValueKey('askodoxShopCamAdd'),
                    onPressed: _editCam,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(askodoxWords(te, 'కెమెరా కలుపు', 'Add a camera'))),
                SwitchListTile(
                  key: const ValueKey('askodoxShopCamLearn'),
                  contentPadding: EdgeInsets.zero,
                  value: _learnOk,
                  onChanged: (v) => setState(() => _learnOk = v),
                  title: Text(askodoxWords(te, 'ASKODOX నేర్చుకోవచ్చు', 'ASKODOX may learn')),
                  subtitle: Text(askodoxWords(te, 'మీ షాప్ పేరు లేకుండా, ఈ రకం షాపులకు సలహాలు మెరుగుపరచడానికి గంటల వారీ లెక్కలు మాత్రమే.', 'Hourly counts only, without your shop name, to improve advice for this kind of shop.')),
                ),
                if (_note.isNotEmpty) Text(_note, key: const ValueKey('askodoxShopCamNote')),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton(
                    key: const ValueKey('askodoxShopCamSave'),
                    onPressed: _saving ? null : _save,
                    child: Text(askodoxWords(te, 'సేవ్', 'Save')),
                  ),
                ),
              ]),
            ]),
    );
  }
}
