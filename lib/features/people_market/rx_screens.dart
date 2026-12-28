import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../location/application/location_controller.dart' show locationControllerProvider;
import '../location/domain/geo_models.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../returns/returns_screens.dart' show askodoxReturnPhotoPicker;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'people_common.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/place_row.dart';

/// Marketplace wave 2B (owner 2026-12-11): a prescription photo goes to up to 3 nearby pharmacies. The shop's
/// pharmacist checks it and answers with the items and the price, or "not available"; the buyer says yes / change / no
/// and a yes becomes a normal order on the shop's desk. ASKODOX never picks or doses medicines; the AI may only
/// pre-fill the names it read, for the pharmacist. Schedule H / X: picked up in person with the original.
/// `/me/prescriptions/new`  the buyer sends the photo.
/// `/me/prescriptions`      the replies -> అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు).
/// `/biz/:id/rx`            the pharmacy answers.

const askodoxRxPharmacistLine = (
  'The shop\'s pharmacist checks the prescription. ASKODOX never picks or doses medicines.',
  'షాప్ ఫార్మసిస్ట్ ప్రిస్క్రిప్షన్ చెక్ చేస్తారు. ASKODOX మందులు ఎంచుకోదు, డోస్ చెప్పదు.',
);

// ------------------------------------------------------------------------------------------------ the buyer asks --
class AskodoxRxAskScreen extends ConsumerStatefulWidget {
  const AskodoxRxAskScreen({super.key});

  @override
  ConsumerState<AskodoxRxAskScreen> createState() => _AskState();
}

class _AskState extends ConsumerState<AskodoxRxAskScreen> {
  int _step = 1;
  final _photos = <String>[];
  final _note = TextEditingController();
  final _area = TextEditingController();
  GeoPoint? _at;

  /// The name of a place shown on the map; only this page shows it, the shops get the distance.
  String _place = '';
  bool _locating = false;
  List<AskodoxJson>? _shops;
  final _picked = <String>{};
  bool _busy = false;
  AskodoxJson? _sent;
  final String _txn = askodoxNewTxnId();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void dispose() {
    _note.dispose();
    _area.dispose();
    super.dispose();
  }

  Future<void> _photo(bool camera) async {
    if (_photos.length >= 3) return;
    final p = await askodoxReturnPhotoPicker(camera);
    if (p != null && mounted) setState(() => _photos.add(p));
  }

  /// Shops near a place shown on the map, else near the phone.
  Future<void> _near({GeoPoint? shown, String name = ''}) async {
    setState(() {
      _step = 2;
      _locating = true;
      _shops = null;
      _picked.clear();
    });
    final at = shown ?? await askodoxPeopleLocate(ref);
    if (!mounted) return;
    _at = at;
    _place = name;
    if (at == null) {
      setState(() => _locating = false);
      return;
    }
    try {
      final shops = await _repo.rxPharmacies(at.latitude, at.longitude);
      if (!mounted) return;
      setState(() {
        _shops = shops;
        _picked
          ..clear()
          ..addAll(shops.take(3).map((s) => '${s['id']}'));
      });
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    if (mounted) setState(() => _locating = false);
  }

  /// On from the photos: a place shown on the map and the shops ticked there stay; only without one is the phone asked.
  void _toShops() {
    if (_place.isNotEmpty && _shops != null) return setState(() => _step = 2);
    unawaited(_near(shown: _place.isEmpty ? null : _at, name: _place));
  }

  /// The medicines are for a home elsewhere, or the phone's location is off.
  Future<void> _otherPlace() async {
    final here = ref.read(locationControllerProvider), at = _at;
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(_te, 'ఏ చోటు దగ్గర షాపులు కావాలి?', 'Shops near which place?'),
        center: at != null ? (at.latitude, at.longitude) : (here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null));
    if (place != null && mounted) await _near(shown: GeoPoint(place.latitude, place.longitude), name: askodoxWithoutNumbers(place.label, _te));
  }

  void _toggle(String id) => setState(() {
        if (_picked.contains(id)) {
          _picked.remove(id);
        } else if (_picked.length < 3) {
          _picked.add(id);
        }
      });

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.rxAsk({
        'photos': _photos,
        'note': _note.text.trim(),
        'area': _area.text.trim(),
        if (_at != null) 'lat': _at!.latitude,
        if (_at != null) 'lng': _at!.longitude,
        'business_ids': _picked.toList(),
        'client_txn_id': _txn,
      });
      if (mounted) {
        setState(() {
          _sent = out;
          _step = 3;
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'ప్రిస్క్రిప్షన్ పంపండి', 'Send a prescription');
    final line = Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(te ? askodoxRxPharmacistLine.$2 : askodoxInWords(askodoxRxPharmacistLine.$1),
          key: const Key('askodoxRxPharmacistLine'), style: TextStyle(color: askodoxStepMuted)),
    );
    if (_step == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxRxAsk1'),
        title: title,
        step: 1,
        total: 2,
        question: askodoxWords(te, 'ప్రిస్క్రిప్షన్ ఫోటో తీయండి', 'Take a photo of the prescription'),
        more: [
          AskodoxStepMore('askodoxRxMine', askodoxWords(te, 'నా ప్రిస్క్రిప్షన్లు', 'My prescriptions'), Icons.medication_rounded,
              () => context.push('/me/prescriptions')),
        ],
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const Key('askodoxRxPhoto'),
              onPressed: _photos.length >= 3 ? null : () => unawaited(_photo(true)),
              icon: const Icon(Icons.photo_camera),
              label: Text(te ? 'ఫోటో (${_photos.length}/3)' : askodoxFill('Photo ({0}/3)', [_photos.length])),
            ),
            OutlinedButton.icon(
              key: const Key('askodoxRxGallery'),
              onPressed: _photos.length >= 3 ? null : () => unawaited(_photo(false)),
              icon: const Icon(Icons.image_rounded),
              label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            key: const Key('askodoxRxNote'),
            controller: _note,
            maxLines: 2,
            decoration: InputDecoration(
                border: const OutlineInputBorder(), labelText: askodoxWords(te, 'షాపుకి మాట (కావాలంటే)', 'Note to the shop (optional)')),
          ),
          line,
          const SizedBox(height: 6),
          Text(
              askodoxWords(te, 'ఫోటో మీకు, మీరు పంపిన షాపులకు మాత్రమే కనిపిస్తుంది. 30 రోజుల్లో తీసేస్తాము.', 'Only you and the shops you send it to see the photo. It is deleted after 30 days.'),
              style: TextStyle(color: askodoxStepMuted)),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxRxNext'),
          label: askodoxWords(te, 'దగ్గర షాపులు', 'Nearby shops'),
          icon: Icons.arrow_forward,
          onPressed: _photos.isEmpty ? null : _toShops,
        ),
      );
    }
    if (_step == 2) {
      final shops = _shops;
      return AskodoxStepScaffold(
        key: const Key('askodoxRxAsk2'),
        title: title,
        step: 2,
        total: 2,
        question: askodoxWords(te, 'ఏ షాపులకు పంపాలి? (3 వరకు)', 'Which shops? (up to 3)'),
        onBack: () => setState(() => _step = 1),
        body: _locating
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                if (_at == null) ...[
                  Text(askodoxWords(te, 'ఫోన్ లొకేషన్ దొరకలేదు. లొకేషన్ ఆన్ చేయండి, లేదా చోటు మ్యాప్‌లో చూపించండి.', 'The phone gave no location. Turn it on, or show the place on the map.'),
                      style: TextStyle(color: askodoxStepWarn, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('askodoxRxLocate'),
                    onPressed: () => unawaited(_near()),
                    icon: const Icon(Icons.my_location_rounded),
                    label: Text(askodoxWords(te, 'మళ్ళీ చూడు', 'Try again')),
                  ),
                ] else ...[
                  if (_place.isNotEmpty)
                    Text(_place, key: const Key('askodoxRxPlaceName'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  if (shops != null && shops.isEmpty)
                    Text(askodoxWords(te, 'ఈ దగ్గర్లో ASKODOX లో మెడికల్ షాపులు ఇంకా లేవు.', 'No pharmacies on ASKODOX near this place yet.')),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: OutlinedButton.icon(
                    key: const Key('askodoxRxPlace'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => unawaited(_otherPlace()),
                    icon: const Icon(Icons.map_outlined, size: 20),
                    label: Text(_at == null ? askodoxWords(te, 'మ్యాప్‌లో చూపించు', 'Show it on the map') : askodoxWords(te, 'వేరే చోటు', 'Another place')),
                  ),
                ),
                for (final s in shops ?? const <AskodoxJson>[])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AskodoxStepChoice(
                      key: Key('askodoxRxShop-${s['id']}'),
                      icon: Icons.local_pharmacy_rounded,
                      color: askodoxStepInfo,
                      title: '${s['name']}',
                      sub: [askodoxKm(s['distance_km']), '${s['address'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
                      selected: _picked.contains('${s['id']}'),
                      onTap: () => _toggle('${s['id']}'),
                    ),
                  ),
                line,
              ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxRxSend'),
          label: askodoxWords(te, 'షాపులకు పంపు', 'Send to the shops'),
          icon: Icons.send_rounded,
          busy: _busy,
          onPressed: (_at == null || _picked.isEmpty) ? null : _send,
        ),
      );
    }
    final sent = _sent ?? const {};
    return AskodoxStepScaffold(
      key: const Key('askodoxRxAskDone'),
      title: title,
      step: 2,
      total: 2,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
        const Center(child: AskodoxStepDoneMark()),
        const SizedBox(height: 18),
        Text('${sent['reply'] ?? (askodoxWords(te, 'షాపులకు పంపాను. జవాబు వచ్చాక చెప్తాను.', 'Sent. I will tell you when they reply.'))}',
            key: const Key('askodoxRxReply'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        line,
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxRxGoMine'),
        label: askodoxWords(te, 'నా ప్రిస్క్రిప్షన్లు', 'My prescriptions'),
        icon: Icons.arrow_forward,
        onPressed: () => context.pushReplacement('/me/prescriptions'),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------- the buyer's list --
class AskodoxMyRxScreen extends ConsumerStatefulWidget {
  const AskodoxMyRxScreen({super.key});

  @override
  ConsumerState<AskodoxMyRxScreen> createState() => _MineState();
}

class _MineState extends ConsumerState<AskodoxMyRxScreen> {
  List<AskodoxJson>? _list;
  Object? _error;
  String _busy = '';
  final _delivery = <String, bool>{};
  final _addr = <String, TextEditingController>{};
  final _pins = <String, LatLng?>{};

  /// The reply whose place was marked last: only that one draws its map (one map on a page).
  String _mapOf = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in _addr.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await _repo.myRx();
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(String rid, String biz, String answer, {bool hx = false}) async {
    final key = '$rid/$biz';
    final delivery = !hx && (_delivery[key] ?? false);
    if (answer == 'yes' && delivery && (_addr[key]?.text.trim() ?? '').isEmpty) {
      askodoxPosSnack(context, askodoxWords(_te, 'డెలివరీ అడ్రస్ రాయండి.', 'Write the delivery address.'));
      return;
    }
    setState(() => _busy = key);
    try {
      final out = await _repo.rxAnswer(rid, {
        'business_id': biz,
        'answer': answer,
        'kind': delivery ? 'delivery' : 'takeaway',
        if (delivery) 'address': _short(_addr[key]!.text),
        if (delivery && _pins[key] != null) ...{'lat': _pins[key]!.latitude, 'lng': _pins[key]!.longitude},
      });
      if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    if (mounted) setState(() => _busy = '');
    await _load();
  }

  /// The server takes 240 letters of an address.
  static String _short(String words) => words.trim().length > 240 ? words.trim().substring(0, 240) : words.trim();

  /// సరిచెయ్యి: change how it comes (pick up <-> home delivery with the address box); a Schedule H/X
  /// prescription has only pick-up, so there it asks other pharmacies again with a new photo.
  Future<void> _change(String key, bool hx) async {
    if (hx) {
      await context.push('/me/prescriptions/new');
      if (mounted) await _load();
      return;
    }
    final delivery = !(_delivery[key] ?? false);
    setState(() => _delivery[key] = delivery);
    askodoxPosSnack(
        context,
        delivery
            ? (askodoxWords(_te, 'ఇంటికి పంపాలి: అడ్రస్ రాసి అవును నొక్కండి.', 'Deliver it: write the address, then tap Yes.'))
            : (askodoxWords(_te, 'షాపులో తీసుకుంటా: అవును నొక్కండి.', 'I will pick up: tap Yes.')));
  }

  String _status(String s, bool te) => switch (s) {
        'asked' => askodoxWords(te, 'షాప్ చూస్తోంది', 'Shop is checking'),
        'replied' => askodoxWords(te, 'ధర వచ్చింది', 'Price received'),
        'not_available' => askodoxWords(te, 'అక్కడ లేవు', 'Not available'),
        'picked' => askodoxWords(te, 'ఆర్డర్ చేశారు', 'Ordered'),
        'declined' => askodoxWords(te, 'వద్దన్నారు', 'Said no'),
        'expired' => askodoxWords(te, 'జవాబు రాలేదు', 'No reply'),
        _ => askodoxWords(te, 'ముగిసింది', 'Closed'),
      };

  Widget _reply(AskodoxJson req, AskodoxJson r, bool te) {
    final rid = '${req['id']}';
    final biz = '${r['business_id']}';
    final key = '$rid/$biz';
    final hx = r['schedule_hx'] == true;
    final status = '${r['status']}';
    return Container(
      key: Key('askodoxMyRxReply-$biz'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: askodoxStepLine), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.local_pharmacy_rounded, color: askodoxStepInfo, size: 20),
          const SizedBox(width: 6),
          Expanded(child: Text('${r['shop']}', style: const TextStyle(fontWeight: FontWeight.w800))),
          AskodoxStepPill(_status(status, te),
              kind: switch (status) { 'replied' || 'picked' => 'good', 'asked' => 'info', 'not_available' => 'warn', _ => 'grey' }),
        ]),
        if (r['distance_km'] != null) Text(askodoxKmAbout(r['distance_km'], te), style: TextStyle(color: askodoxStepMuted)),
        for (final li in askodoxPosList(r['items']))
          Text('${li['name']} × ${li['qty']} · ${askodoxPaise(askodoxPosInt(li['line_paise']))}'),
        if (askodoxPosList(r['items']).isNotEmpty)
          Text('${askodoxWords(te, 'మొత్తం', 'Total')} ${r['total'] ?? askodoxPaise(askodoxPosInt(r['total_paise']))}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        if ('${r['note'] ?? ''}'.isNotEmpty) Text('${r['note']}', style: TextStyle(color: askodoxStepMuted)),
        if (r['checked_by_pharmacist'] == true)
          Text(askodoxWords(te, 'ఫార్మసిస్ట్ చెక్ చేశారు', 'Checked by the pharmacist'),
              style: TextStyle(color: askodoxStepGreen, fontWeight: FontWeight.w700)),
        if (hx)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                askodoxWords(te, 'షెడ్యూల్ H/X: అసలు ప్రిస్క్రిప్షన్‌తో మీరే షాపుకి వెళ్ళి తీసుకోవాలి.', 'Schedule H/X: pick up in person with the original prescription.'),
                key: Key('askodoxMyRxHx-$biz'),
                style: TextStyle(color: askodoxStepWarn, fontWeight: FontWeight.w700)),
          ),
        if ('${r['question'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('${r['question']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (!hx) ...[
            const SizedBox(height: 6),
            AskodoxPeopleChips(
              keyPrefix: 'askodoxMyRxWay-$biz',
              options: [('pickup', askodoxWords(te, 'షాపులో తీసుకుంటా', 'I will pick up')), ('delivery', askodoxWords(te, 'ఇంటికి పంపాలి', 'Deliver it'))],
              value: (_delivery[key] ?? false) ? 'delivery' : 'pickup',
              onPick: (v) => setState(() => _delivery[key] = v == 'delivery'),
            ),
            if (_delivery[key] ?? false)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: AskodoxPlaceRow(
                  boxKey: Key('askodoxMyRxAddr-$biz'),
                  mapKey: Key('askodoxMyRxMap-$biz'),
                  controller: _addr.putIfAbsent(key, TextEditingController.new),
                  point: _pins[key],
                  showMap: _mapOf == key,
                  onPoint: (at) => setState(() {
                    _pins[key] = at;
                    if (at != null) _mapOf = key;
                  }),
                  te: te,
                  label: askodoxWords(te, 'అడ్రస్', 'Address'),
                  title: askodoxWords(te, 'డెలివరీ చోటు', 'Delivery spot'),
                ),
              ),
          ],
          const SizedBox(height: 8),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxMyRx-$biz',
            busy: _busy == key,
            onYes: () => unawaited(_answer(rid, biz, 'yes', hx: hx)),
            onEdit: () => unawaited(_change(key, hx)),
            // కాదు = not this shop (the server's 'no': this reply is closed, the shop is told; other shops stay).
            onNo: () => unawaited(_answer(rid, biz, 'no')),
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    return AskodoxStepScaffold(
      key: const Key('askodoxMyRx'),
      title: askodoxWords(te, 'నా ప్రిస్క్రిప్షన్లు', 'My prescriptions'),
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    Text(te ? askodoxRxPharmacistLine.$2 : askodoxInWords(askodoxRxPharmacistLine.$1),
                        key: const Key('askodoxMyRxPharmacistLine'), style: TextStyle(color: askodoxStepMuted)),
                    const SizedBox(height: 8),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా ఏ ప్రిస్క్రిప్షన్ పంపలేదు.', 'No prescriptions sent yet.'),
                            textAlign: TextAlign.center),
                      ),
                    for (final req in list)
                      Card(
                        key: Key('askodoxMyRx-${req['id']}'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              for (final p in askodoxPeopleIds(req['photos']).take(3))
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: AskodoxPeoplePhoto(size: 56, load: () => _repo.myRxPhoto(p)),
                                ),
                              const Spacer(),
                              if ('${req['status']}' == 'open')
                                TextButton(
                                  key: Key('askodoxMyRxCancel-${req['id']}'),
                                  onPressed: () => unawaited(_cancel('${req['id']}')),
                                  child: Text(askodoxWords(te, 'రద్దు', 'Cancel')),
                                ),
                            ]),
                            for (final r in askodoxPosList(req['replies'])) _reply(req, r, te),
                          ]),
                        ),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxMyRxNew'),
        label: askodoxWords(te, 'కొత్త ప్రిస్క్రిప్షన్', 'New prescription'),
        icon: Icons.photo_camera,
        onPressed: () async {
          await context.push('/me/prescriptions/new');
          if (mounted) await _load();
        },
      ),
    );
  }

  Future<void> _cancel(String rid) async {
    try {
      await _repo.rxAnswer(rid, {'answer': 'cancel'});
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    await _load();
  }
}

// ------------------------------------------------------------------------------------------- the pharmacy answers --
class AskodoxShopRxScreen extends ConsumerStatefulWidget {
  const AskodoxShopRxScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopRxScreen> createState() => _ShopState();
}

class _Line {
  _Line(String name, {String price = '', String qty = '1'})
      : name = TextEditingController(text: name),
        price = TextEditingController(text: price),
        qty = TextEditingController(text: qty);
  final TextEditingController name, price, qty;

  void dispose() {
    name.dispose();
    price.dispose();
    qty.dispose();
  }
}

class _ShopState extends ConsumerState<AskodoxShopRxScreen> {
  List<AskodoxJson>? _list;
  Object? _error;
  String _open = '';
  final _lines = <String, List<_Line>>{};
  final _checked = <String, bool>{};
  final _hx = <String, bool>{};
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final l in _lines.values) {
      for (final x in l) {
        x.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.shopRx(widget.businessId);
      if (mounted) {
        setState(() {
          _list = askodoxPosList(out['requests']);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<_Line> _linesFor(AskodoxJson r) => _lines.putIfAbsent('${r['id']}', () {
        final raw = r['ai_names'];
        final names = raw is List ? [for (final n in raw) '$n'] : const <String>[];
        final fromAi = [for (final n in names) _Line(n)];
        return fromAi.isEmpty ? [_Line('')] : fromAi;
      });

  Future<void> _reply(String rid, {required bool available}) async {
    if (_busy) return;
    final te = _te;
    final body = <String, Object?>{'available': available};
    if (available) {
      if (_checked[rid] != true) {
        askodoxPosSnack(context, askodoxWords(te, 'ముందు ఫార్మసిస్ట్ చెక్ చేసినట్టు టిక్ పెట్టండి.', 'Tick that the pharmacist checked it.'));
        return;
      }
      final items = <AskodoxJson>[];
      for (final l in _lines[rid] ?? const <_Line>[]) {
        final name = l.name.text.trim();
        if (name.isEmpty) continue;
        final price = askodoxParsePaise(l.price.text);
        if (price == null || price <= 0) {
          askodoxPosSnack(context, te ? '$name కి ధర రాయండి.' : askodoxFill('Write the price of {0}.', [name]));
          return;
        }
        items.add({'name': name, 'price_paise': price, 'qty': int.tryParse(l.qty.text.trim()) ?? 1});
      }
      if (items.isEmpty) {
        askodoxPosSnack(context, askodoxWords(te, 'కనీసం ఒక మందు రాయండి.', 'Write at least one item.'));
        return;
      }
      body.addAll({'checked': true, 'items': items, 'schedule_hx': _hx[rid] ?? false});
    }
    setState(() => _busy = true);
    try {
      await _repo.shopRxReply(widget.businessId, rid, body);
      if (mounted) {
        askodoxPosSnack(context, askodoxWords(te, 'కస్టమర్‌కి పంపాను.', 'Sent to the customer.'));
        setState(() => _open = '');
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Widget _answerBox(AskodoxJson r, bool te) {
    final rid = '${r['id']}';
    final lines = _linesFor(r);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (r['ai_names'] is List && (r['ai_names'] as List).isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('${r['ai_note'] ?? ''}', style: TextStyle(color: askodoxStepWarn)),
        ),
      for (var i = 0; i < lines.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Expanded(
              flex: 5,
              child: TextField(
                key: Key('askodoxShopRxName-$rid-$i'),
                controller: lines[i].name,
                decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, labelText: askodoxWords(te, 'మందు', 'Item')),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: TextField(
                key: Key('askodoxShopRxQty-$rid-$i'),
                controller: lines[i].qty,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, labelText: askodoxWords(te, 'ఎన్ని', 'Qty')),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 3,
              child: TextField(
                key: Key('askodoxShopRxPrice-$rid-$i'),
                controller: lines[i].price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, labelText: askodoxWords(te, 'ధర ₹', 'Price ₹')),
              ),
            ),
          ]),
        ),
      TextButton.icon(
        key: Key('askodoxShopRxAddLine-$rid'),
        onPressed: () => setState(() => lines.add(_Line(''))),
        icon: const Icon(Icons.add_rounded),
        label: Text(askodoxWords(te, 'ఇంకో మందు', 'Add item')),
      ),
      CheckboxListTile(
        key: Key('askodoxShopRxChecked-$rid'),
        contentPadding: EdgeInsets.zero,
        value: _checked[rid] ?? false,
        onChanged: (v) => setState(() => _checked[rid] = v ?? false),
        title: Text(askodoxWords(te, 'ఫార్మసిస్ట్‌గా ప్రిస్క్రిప్షన్ చెక్ చేశాను', 'I checked the prescription as the pharmacist')),
      ),
      SwitchListTile(
        key: Key('askodoxShopRxHx-$rid'),
        contentPadding: EdgeInsets.zero,
        value: _hx[rid] ?? false,
        onChanged: (v) => setState(() => _hx[rid] = v),
        title: Text(askodoxWords(te, 'షెడ్యూల్ H / X మందు ఉంది', 'Has a Schedule H / X medicine')),
        subtitle: Text(askodoxWords(te, 'కస్టమర్ అసలు ప్రిస్క్రిప్షన్‌తో వచ్చి తీసుకోవాలి', 'The customer picks up in person with the original')),
      ),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: Key('askodoxShopRxSend-$rid'),
          onPressed: _busy ? null : () => unawaited(_reply(rid, available: true)),
          icon: const Icon(Icons.send_rounded),
          label: Text(askodoxWords(te, 'ధర పంపు', 'Send price')),
        ),
      ),
      const SizedBox(height: 6),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          key: Key('askodoxShopRxNone-$rid'),
          onPressed: _busy ? null : () => unawaited(_reply(rid, available: false)),
          child: Text(askodoxWords(te, 'లేవు', 'Not available')),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    return AskodoxStepScaffold(
      key: const Key('askodoxShopRx'),
      title: askodoxWords(te, 'ప్రిస్క్రిప్షన్ ఫోటోలు', 'Prescription photos'),
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    Text(te ? askodoxRxPharmacistLine.$2 : askodoxInWords(askodoxRxPharmacistLine.$1),
                        style: TextStyle(color: askodoxStepMuted)),
                    const SizedBox(height: 8),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా ఏ ప్రిస్క్రిప్షన్ రాలేదు.', 'No prescriptions yet.'), textAlign: TextAlign.center),
                      ),
                    for (final r in list)
                      Card(
                        key: Key('askodoxShopRx-${r['id']}'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Text(
                                    [askodoxKmAbout(r['distance_km'], te), '${r['area'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                              ),
                              AskodoxStepPill(
                                  switch ('${r['status']}') {
                                    'asked' => askodoxWords(te, 'కొత్తది', 'New'),
                                    'replied' => askodoxWords(te, 'ధర పంపాం', 'Price sent'),
                                    'picked' => askodoxWords(te, 'ఆర్డర్ వచ్చింది', 'Ordered'),
                                    'not_available' => askodoxWords(te, 'లేవన్నాం', 'Not available'),
                                    _ => askodoxWords(te, 'ముగిసింది', 'Closed'),
                                  },
                                  kind: '${r['status']}' == 'asked' ? 'info' : 'grey'),
                            ]),
                            if ('${r['note'] ?? ''}'.isNotEmpty) Text('${r['note']}'),
                            const SizedBox(height: 6),
                            Wrap(spacing: 6, runSpacing: 6, children: [
                              for (final p in askodoxPeopleIds(r['photos']))
                                AskodoxPeoplePhoto(size: 110, load: () => _repo.shopRxPhoto(widget.businessId, p)),
                            ]),
                            for (final li in askodoxPosList(r['items']))
                              Text('${li['name']} × ${li['qty']} · ${askodoxPaise(askodoxPosInt(li['line_paise']))}'),
                            if ('${r['status']}' == 'asked') ...[
                              const SizedBox(height: 6),
                              if (_open == '${r['id']}')
                                _answerBox(r, te)
                              else
                                FilledButton.icon(
                                  key: Key('askodoxShopRxOpen-${r['id']}'),
                                  onPressed: () => setState(() => _open = '${r['id']}'),
                                  icon: const Icon(Icons.medication_rounded),
                                  label: Text(askodoxWords(te, 'చూసి జవాబు ఇవ్వండి', 'Check and answer')),
                                ),
                            ],
                          ]),
                        ),
                      ),
                  ]),
                ),
    );
  }
}
