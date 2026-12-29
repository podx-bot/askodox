import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../location/domain/geo_models.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../returns/returns_screens.dart' show askodoxReturnPhotoPicker;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop, askodoxAskYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'people_common.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/async/within.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/place_row.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Marketplace wave 2B (owner 2026-12-11): person-to-person posts -- a used item, a house / shop to rent, property for
/// sale, a vehicle. ASKODOX fills the title and details from the photos; the poster says yes / no / stop. Buyers look
/// by kind, distance and price and talk here (phone numbers stay hidden). Property: ask a time to see it. 3 reports
/// hide a post until the ASKODOX team looks. Posts end after 30 days unless renewed. No money moves here.
/// `/posts`  `/posts/new`  `/posts/mine`  `/posts/:id`  `/posts/:id/talk/:thread`

const askodoxPostKinds = <String, (String, String, IconData)>{
  'item': ('Used item', 'వాడిన వస్తువు', Icons.sell_outlined),
  'rent': ('Rent', 'అద్దెకు', Icons.home_rounded),
  'sale': ('Property sale', 'ఇల్లు / స్థలం అమ్మకం', Icons.apartment_rounded),
  'vehicle': ('Vehicle', 'వాహనం', Icons.directions_car),
};

/// The detail boxes of each kind (the server's `classifieds.KINDS` fields), with their names.
const askodoxPostFields = <String, List<(String, String, String)>>{
  'item': [('category', 'What it is', 'ఏమిటి'), ('brand', 'Brand', 'బ్రాండ్'), ('condition', 'Condition', 'కండిషన్'),
    ('age_years', 'Years used', 'ఎన్నేళ్ళు వాడారు')],
  'rent': [('property_type', 'House / shop / room', 'ఇల్లు / షాప్ / రూమ్'), ('bhk', 'BHK', 'BHK'),
    ('deposit_rupees', 'Deposit ₹', 'అడ్వాన్స్ ₹'), ('area_sqft', 'Area (sq ft)', 'విస్తీర్ణం (sq ft)'),
    ('furnishing', 'Furnishing', 'ఫర్నిచర్'), ('floor', 'Floor', 'అంతస్తు'), ('available_from', 'Available from', 'ఎప్పటి నుండి'),
    ('for_whom', 'For whom', 'ఎవరికి')],
  'sale': [('property_type', 'House / plot / flat', 'ఇల్లు / స్థలం / ఫ్లాట్'), ('bhk', 'BHK', 'BHK'),
    ('area_sqft', 'Area (sq ft)', 'విస్తీర్ణం (sq ft)'), ('facing', 'Facing', 'ఫేసింగ్'), ('age_years', 'Age (years)', 'ఎన్నేళ్ళ నాటిది'),
    ('approval', 'Approval', 'అనుమతి')],
  'vehicle': [('vehicle_type', 'Bike / car / auto…', 'బైక్ / కార్ / ఆటో…'), ('brand', 'Brand', 'బ్రాండ్'), ('model', 'Model', 'మోడల్'),
    ('year', 'Year', 'సంవత్సరం'), ('km', 'Km driven', 'తిరిగిన km'), ('fuel', 'Fuel', 'ఫ్యూయల్'), ('owners', 'Number of owners', 'ఓనర్లు')],
};

String askodoxPostKindName(String k, bool te) {
  final v = askodoxPostKinds[k];
  return v == null ? k : (te ? v.$2 : askodoxInWords(v.$1));
}

String _priceLabel(String kind, bool te) => kind == 'rent' ? (askodoxWords(te, 'నెల అద్దె ₹', 'Rent a month ₹')) : (askodoxWords(te, 'ధర ₹', 'Price ₹'));

String _statusName(String s, String kind, bool te) => switch (s) {
      'draft' => askodoxWords(te, 'డ్రాఫ్ట్', 'Draft'),
      'live' => askodoxWords(te, 'కనిపిస్తోంది', 'Live'),
      'hidden' => askodoxWords(te, 'టీమ్ చూస్తోంది', 'Under review'),
      'expired' => askodoxWords(te, 'గడువు అయిపోయింది', 'Expired'),
      'sold' => askodoxWords(te, 'అమ్మేశారు', 'Sold'),
      'rented' => askodoxWords(te, 'అద్దెకు ఇచ్చేశారు', 'Rented'),
      _ => askodoxWords(te, 'తీసేశారు', 'Removed'),
    };

// --------------------------------------------------------------------------------------------------- browse --
class AskodoxPostsBrowseScreen extends ConsumerStatefulWidget {
  const AskodoxPostsBrowseScreen({super.key, this.kind = ''});
  final String kind;

  @override
  ConsumerState<AskodoxPostsBrowseScreen> createState() => _BrowseState();
}

class _BrowseState extends ConsumerState<AskodoxPostsBrowseScreen> {
  String _kind = '';
  String _km = '10';
  final _max = TextEditingController();
  final _q = TextEditingController();
  GeoPoint? _at;
  AskodoxJson? _out;
  Object? _error;
  bool _loading = true;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _kind = askodoxPostKinds.containsKey(widget.kind) ? widget.kind : '';
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _at = await askodoxPeopleLocate(ref);
      await _load();
    });
  }

  @override
  void dispose() {
    _max.dispose();
    _q.dispose();
    super.dispose();
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    if (!mounted) return;
    final turn = _latest.next(); // another chip tapped meanwhile: only the last question's answer is shown
    setState(() => _loading = true);
    try {
      final max = askodoxParsePaise(_max.text) ?? 0;
      final out = await _repo.browsePosts({
        if (_kind.isNotEmpty) 'kind': _kind,
        if (_at != null) 'lat': '${_at!.latitude}',
        if (_at != null) 'lng': '${_at!.longitude}',
        'km': _km,
        if (max > 0) 'max_paise': '$max',
        if (_q.text.trim().isNotEmpty) 'q': _q.text.trim(),
      });
      if (mounted && _latest.isNow(turn)) {
        setState(() {
          _out = out;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _latest.isNow(turn)) setState(() => _error = e);
    }
    if (mounted && _latest.isNow(turn)) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final posts = askodoxPosList(_out?['posts']);
    return AskodoxStepScaffold(
      key: const Key('askodoxPostsBrowse'),
      title: askodoxWords(te, 'దగ్గర్లో కొను / అద్దె', 'Buy / rent near me'),
      more: [
        AskodoxStepMore('askodoxPostsMine', askodoxWords(te, 'నా పోస్ట్‌లు', 'My posts'), Icons.sell_outlined, () => context.push('/posts/mine')),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        AskodoxPeopleChips(
          keyPrefix: 'askodoxPostsKind',
          options: [('', askodoxWords(te, 'అన్నీ', 'All')), for (final k in askodoxPostKinds.keys) (k, askodoxPostKindName(k, te))],
          value: _kind,
          onPick: (v) {
            setState(() => _kind = v);
            unawaited(_load());
          },
        ),
        const SizedBox(height: 6),
        AskodoxPeopleChips(
          keyPrefix: 'askodoxPostsKm',
          options: [for (final k in const ['2', '5', '10', '25', '50']) (k, '$k km')],
          value: _km,
          onPick: (v) {
            setState(() => _km = v);
            unawaited(_load());
          },
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            flex: 3,
            child: TextField(
              key: const Key('askodoxPostsSearch'),
              controller: _q,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => unawaited(_load()),
              decoration: InputDecoration(
                  border: const OutlineInputBorder(), isDense: true, prefixIcon: const Icon(Icons.search_rounded),
                  hintText: askodoxWords(te, 'వెతకండి', 'Search')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextField(
              key: const Key('askodoxPostsMax'),
              controller: _max,
              keyboardType: TextInputType.number,
              onSubmitted: (_) => unawaited(_load()),
              decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, labelText: askodoxWords(te, 'గరిష్ఠ ₹', 'Max ₹')),
            ),
          ),
        ]),
        if (_at == null && !_loading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(askodoxWords(te, 'లొకేషన్ లేదు: అన్ని చోట్ల పోస్ట్‌లు చూపిస్తున్నాను.', 'No location: showing posts from everywhere.'),
                style: TextStyle(color: askodoxStepWarn)),
          ),
        const SizedBox(height: 10),
        if (_error != null && _out == null)
          AskodoxPosError(error: _error!, onRetry: _load)
        else if (_loading && _out == null)
          const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading())
        else if (posts.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(askodoxWords(te, 'ఈ దగ్గర్లో పోస్ట్‌లు లేవు. దూరం పెంచి చూడండి.', 'No posts near you. Try a longer distance.'),
                textAlign: TextAlign.center),
          ),
        for (final p in posts)
          Card(
            key: Key('askodoxPost-${p['id']}'),
            margin: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: () => context.push('/posts/${p['id']}'),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(children: [
                  if (askodoxPeopleIds(p['photos']).isNotEmpty)
                    AskodoxPeoplePhoto(size: 72, load: () => _repo.postPhoto(askodoxPeopleIds(p['photos']).first))
                  else
                    Icon(askodoxPostKinds['${p['kind']}']?.$3 ?? Icons.sell_outlined, size: 40, color: askodoxStepInfo),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      Text('${p['price'] ?? ''}${p['kind'] == 'rent' ? (askodoxWords(te, ' / నెల', ' / month')) : ''}',
                          style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepGreen)),
                      Text(
                          [askodoxPostKindName('${p['kind']}', te), askodoxKmAbout(p['distance_km'], te), '${p['area'] ?? ''}']
                              .where((x) => x.isNotEmpty)
                              .join(' · '),
                          style: TextStyle(color: askodoxStepMuted)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ]),
              ),
            ),
          ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxPostsNew'),
        label: askodoxWords(te, 'నేను పోస్ట్ చేస్తా', 'Post mine'),
        icon: Icons.add_rounded,
        onPressed: () => context.push('/posts/new'),
      ),
    );
  }
}


/// Where the thing is: the area words buyers read, and the place on the map they never see (they get the distance).
class _PostPlace extends StatelessWidget {
  const _PostPlace({required this.area, required this.at, required this.onPoint, required this.te, this.phone = false, this.now = '', this.error, this.boxKey, this.mapKey});
  final TextEditingController area;
  final LatLng? at;
  final ValueChanged<LatLng?> onPoint;
  final bool te;

  /// The place came from the phone, not from the map.
  final bool phone;

  /// The area as it is saved, when the box starts empty: a new place on the map then brings its own words.
  final String now;
  final String? error;
  final Key? boxKey;
  final Key? mapKey;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      AskodoxPlaceRow(
        boxKey: boxKey,
        mapKey: mapKey,
        controller: area,
        point: at,
        onPoint: (p) {
          onPoint(p);
          // A place the map has no name for tells buyers nothing: the poster writes the area.
          if (p != null && area.text.trim() == askodoxWithoutNumbers('0.000, 0.000', te)) area.clear();
        },
        te: te,
        maxLines: 1,
        label: '${askodoxWords(te, 'ఏరియా / కాలనీ పేరు', 'Area / colony name')}${now.isEmpty ? '' : ' · $now'}',
        title: askodoxWords(te, 'ఇది ఎక్కడ ఉంది?', 'Where is it?'),
        error: error,
      ),
      if (at != null && phone)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(askodoxWords(te, 'ఇది ఇప్పుడు మీ ఫోన్ ఉన్న చోటు. అమ్మేది వేరే చోట ఉంటే మ్యాప్‌లో మార్చండి.', 'This is where your phone is now. If the thing is somewhere else, change it on the map.'),
              key: const Key('askodoxPostNewFromPhone'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(askodoxWords(te, 'కొనేవారికి ఈ మాటలు, ఎంత దూరమో మాత్రమే కనిపిస్తాయి. మ్యాప్‌లో చోటు ఎవరికీ కనిపించదు.', 'Buyers see only these words and how far it is. Nobody sees the spot on the map.'),
            style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
      ),
    ]);
  }
}

// --------------------------------------------------------------------------------------- new post (yes/no/stop) --
class AskodoxPostNewScreen extends ConsumerStatefulWidget {
  const AskodoxPostNewScreen({super.key, this.kind = ''});
  final String kind;

  @override
  ConsumerState<AskodoxPostNewScreen> createState() => _NewState();
}

class _NewState extends ConsumerState<AskodoxPostNewScreen> {
  int _step = 1;
  String _kind = '';
  final _photos = <String>[];
  final _area = TextEditingController();
  final _title = TextEditingController();
  final _about = TextEditingController();
  final _price = TextEditingController();
  final _titleFocus = FocusNode();
  final _details = <String, TextEditingController>{};
  LatLng? _at;
  bool _fromPhone = false;
  bool _placeTouched = false;
  Future<void>? _finding;
  bool _busy = false;
  AskodoxJson? _draft;
  String _done = '';
  final String _txn = askodoxNewTxnId();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    if (askodoxPostKinds.containsKey(widget.kind)) {
      _kind = widget.kind;
      _step = 2;
      _finding = _here();
    }
  }

  @override
  void dispose() {
    for (final c in [_area, _title, _about, _price, ..._details.values]) {
      c.dispose();
    }
    _titleFocus.dispose();
    super.dispose();
  }

  TextEditingController _d(String f) => _details.putIfAbsent(f, TextEditingController.new);

  Future<void> _photo(bool camera) async {
    if (_photos.length >= 6) return;
    final p = await askodoxReturnPhotoPicker(camera);
    if (p != null && mounted) setState(() => _photos.add(p));
  }

  /// The phone's own place, shown on the map before anything is sent; what the person marked is never written over.
  Future<void> _here({bool tapped = false}) async {
    final at = await askodoxPeopleLocate(ref);
    if (!mounted || (_placeTouched && !tapped)) return;
    if (at != null && at.isValid) {
      setState(() {
        _at = LatLng(at.latitude, at.longitude);
        _fromPhone = true;
      });
    } else if (tapped) {
      askodoxPosSnack(context, askodoxWords(_te, 'ఫోన్ లొకేషన్ దొరకలేదు. చోటు మ్యాప్‌లో చూపించండి.', 'The phone gave no location. Show the place on the map.'));
    }
  }

  void _pointed(LatLng? at) => setState(() {
        _at = at;
        _fromPhone = false;
        _placeTouched = true;
      });

  Future<void> _makeDraft() async {
    if (_busy) return;
    setState(() => _busy = true);
    if (_at == null && !_placeTouched) await _finding;
    if (!mounted) return;
    final at = _at;
    if (at == null) {
      setState(() => _busy = false);
      _askPlace();
      return;
    }
    try {
      final out = await _repo.draftPost({
        'kind': _kind,
        'photos': _photos,
        'lat': at.latitude,
        'lng': at.longitude,
        'area': _area.text.trim(),
        'client_txn_id': _txn,
      });
      if (!mounted) return;
      _title.text = '${out['title'] ?? ''}';
      _about.text = '${out['about'] ?? ''}';
      final price = askodoxPosInt(out['price_paise']);
      _price.text = price > 0 ? askodoxPaise(price, symbol: false) : '';
      final details = askodoxPosMap(out['details']);
      for (final f in askodoxPostFields[_kind] ?? const <(String, String, String)>[]) {
        _d(f.$1).text = '${details[f.$1] ?? ''}';
      }
      setState(() {
        _draft = out;
        _step = 3;
      });
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _askPlace() => askodoxPosSnack(context, askodoxWords(_te, 'ఇది ఎక్కడ ఉందో మ్యాప్‌లో చూపించండి.', 'Show on the map where it is.'));

  /// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). సరిచెయ్యి puts the cursor in the boxes above;
  /// కాదు keeps it as a draft (what the old stop did -- nothing lost; remove stays on My posts).
  Future<void> _answer(String answer) async {
    final id = '${_draft?['id'] ?? ''}';
    if (id.isEmpty || _busy) return;
    if (answer == 'edit') {
      _titleFocus.requestFocus();
      askodoxPosSnack(context, askodoxWords(_te, 'పైన బాక్స్‌లలో మార్చండి, తర్వాత అవును నొక్కండి.', 'Change the boxes above, then tap Yes.'));
      return;
    }
    if (answer == 'no') {
      askodoxPosSnack(context, askodoxWords(_te, 'సరే, డ్రాఫ్ట్‌గా ఉంచాను. "నా పోస్ట్‌లు"లో ఉంది.', 'Kept as a draft in My posts.'));
      context.pop();
      return;
    }
    if (_at == null) return _askPlace(); // other area words took the place away: never one town's words over another's pin
    setState(() => _busy = true);
    try {
      if (answer == 'yes') {
        await _repo.editPost(id, {
          'title': _title.text.trim(),
          'about': _about.text.trim(),
          'area': _area.text.trim(),
          'lat': _at!.latitude,
          'lng': _at!.longitude,
          'price_paise': askodoxParsePaise(_price.text) ?? 0,
          'details': {for (final e in _details.entries) if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim()},
        });
      }
      final out = await _repo.answerPost(id, answer);
      if (mounted) {
        setState(() {
          _done = '${out['reply'] ?? ''}';
          _step = 4;
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _place(bool te) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _PostPlace(
            boxKey: const Key('askodoxPostNewArea'),
            mapKey: const Key('askodoxPostNewMap'),
            area: _area,
            at: _at,
            onPoint: _pointed,
            te: te,
            phone: _fromPhone),
        if (_at == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              key: const Key('askodoxPostNewHere'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => unawaited(_here(tapped: true)),
              icon: const Icon(Icons.my_location_rounded, size: 20),
              label: Text(askodoxWords(te, 'నేను ఉన్న చోటే', 'It is where I am now')),
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'పోస్ట్ చేయండి', 'Post it');
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxPostNew1'),
          title: title,
          step: 1,
          question: askodoxWords(te, 'ఏం పోస్ట్ చేస్తారు?', 'What are you posting?'),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            for (final k in askodoxPostKinds.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AskodoxStepChoice(
                  key: Key('askodoxPostNewKind-${k.key}'),
                  icon: k.value.$3,
                  color: askodoxStepInfo,
                  title: te ? k.value.$2 : askodoxInWords(k.value.$1),
                  sub: te ? k.value.$1 : askodoxTeluguToo(k.value.$2),
                  selected: _kind == k.key,
                  onTap: () => setState(() {
                    _kind = k.key;
                    _step = 2;
                    _finding ??= _here();
                  }),
                ),
              ),
          ]),
        );
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxPostNew2'),
          title: title,
          sub: askodoxPostKindName(_kind, te),
          step: 2,
          question: askodoxWords(te, 'ఫోటోలు తీయండి, మిగతాది నేను నింపుతా', 'Add photos, I will fill the rest'),
          onBack: () => setState(() => _step = 1),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                key: const Key('askodoxPostNewPhoto'),
                onPressed: _photos.length >= 6 ? null : () => unawaited(_photo(true)),
                icon: const Icon(Icons.photo_camera),
                label: Text(te ? 'ఫోటో (${_photos.length}/6)' : askodoxFill('Photo ({0}/6)', [_photos.length])),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxPostNewGallery'),
                onPressed: _photos.length >= 6 ? null : () => unawaited(_photo(false)),
                icon: const Icon(Icons.image_rounded),
                label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')),
              ),
            ]),
            const SizedBox(height: 12),
            _place(te),
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'మీ ఫోన్ నంబర్ ఎవరికీ కనిపించదు. కొనేవారు ఇక్కడే మెసేజ్ చేస్తారు.', 'Your phone number stays hidden. Buyers message you here.'),
                style: TextStyle(color: askodoxStepMuted)),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPostNewFill'),
            label: askodoxWords(te, 'వివరాలు నింపు', 'Fill the details'),
            icon: Icons.arrow_forward,
            busy: _busy,
            onPressed: _photos.isEmpty ? null : () => unawaited(_makeDraft()),
          ),
        );
      case 3:
        return AskodoxStepScaffold(
          key: const Key('askodoxPostNew3'),
          title: title,
          sub: askodoxPostKindName(_kind, te),
          step: 3,
          question: askodoxWords(te, 'ఇలా పోస్ట్ చేయనా?', 'Post it like this?'),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            if ('${_draft?['reply'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${_draft?['reply']}', key: const Key('askodoxPostNewReply'),
                    style: TextStyle(color: askodoxStepMuted)),
              ),
            TextField(
              key: const Key('askodoxPostNewTitle'),
              controller: _title,
              focusNode: _titleFocus,
              maxLength: 60,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Title')),
            ),
            TextField(
              key: const Key('askodoxPostNewPrice'),
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: _priceLabel(_kind, te)),
            ),
            const SizedBox(height: 8),
            for (final f in askodoxPostFields[_kind] ?? const <(String, String, String)>[])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  key: Key('askodoxPostNewField-${f.$1}'),
                  controller: _d(f.$1),
                  decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, labelText: te ? f.$3 : askodoxInWords(f.$2)),
                ),
              ),
            TextField(
              key: const Key('askodoxPostNewAbout'),
              controller: _about,
              maxLines: 3,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'వివరం', 'About')),
            ),
            const SizedBox(height: 8),
            _place(te),
            const SizedBox(height: 8),
            Text(askodoxWords(te, '30 రోజులు కనిపిస్తుంది. డబ్బు ASKODOX ద్వారా కాదు, నేరుగా.', 'Shown for 30 days. Money is between you two, not through ASKODOX.'),
                style: TextStyle(color: askodoxStepMuted)),
          ]),
          bottom: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: AskodoxYesNoStop(
              keyPrefix: 'askodoxPostNew',
              busy: _busy,
              onYes: () => unawaited(_answer('yes')),
              onEdit: () => unawaited(_answer('edit')),
              onNo: () => unawaited(_answer('no')),
            ),
          ),
        );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxPostNewDone'),
      title: title,
      step: 3,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
        const Center(child: AskodoxStepDoneMark()),
        const SizedBox(height: 18),
        Text(_done, key: const Key('askodoxPostNewDoneText'), textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxPostNewMine'),
        label: askodoxWords(te, 'నా పోస్ట్‌లు', 'My posts'),
        icon: Icons.arrow_forward,
        onPressed: () => context.pushReplacement('/posts/mine'),
      ),
    );
  }
}

// ----------------------------------------------------------------------------------------------------- my posts --
class AskodoxMyPostsScreen extends ConsumerStatefulWidget {
  const AskodoxMyPostsScreen({super.key});

  @override
  ConsumerState<AskodoxMyPostsScreen> createState() => _MyPostsState();
}

class _MyPostsState extends ConsumerState<AskodoxMyPostsScreen> {
  List<AskodoxJson>? _list;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await _repo.myPosts();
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

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    return AskodoxStepScaffold(
      key: const Key('askodoxMyPosts'),
      title: askodoxWords(te, 'నా పోస్ట్‌లు', 'My posts'),
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా ఏ పోస్ట్ లేదు.', 'No posts yet.'), textAlign: TextAlign.center),
                      ),
                    for (final p in list)
                      Card(
                        key: Key('askodoxMyPost-${p['id']}'),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: Icon(askodoxPostKinds['${p['kind']}']?.$3 ?? Icons.sell_outlined, color: askodoxStepInfo),
                          title: Text('${p['title']}'.isEmpty ? askodoxPostKindName('${p['kind']}', te) : '${p['title']}'),
                          subtitle: Text([
                            _statusName('${p['status']}', '${p['kind']}', te),
                            '${p['price'] ?? ''}',
                            if (askodoxPosInt(p['threads']) > 0) te ? '${p['threads']} మంది అడిగారు' : askodoxFill('{0} asked', [p['threads']]),
                          ].where((x) => x.isNotEmpty).join(' · ')),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () async {
                            await context.push('/posts/${p['id']}');
                            if (mounted) await _load();
                          },
                        ),
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxMyPostsNew'),
        label: askodoxWords(te, 'కొత్త పోస్ట్', 'New post'),
        icon: Icons.add_rounded,
        onPressed: () async {
          await context.push('/posts/new');
          if (mounted) await _load();
        },
      ),
    );
  }
}

// ----------------------------------------------------------------------------------------------------- one post --
class AskodoxPostScreen extends ConsumerStatefulWidget {
  const AskodoxPostScreen({super.key, required this.postId});
  final String postId;

  @override
  ConsumerState<AskodoxPostScreen> createState() => _PostState();
}

class _PostState extends ConsumerState<AskodoxPostScreen> {
  AskodoxJson? _post;
  List<AskodoxJson> _threads = const [];
  Object? _error;
  bool _busy = false;
  final _msg = TextEditingController();
  String _part = 'evening';
  DateTime? _day;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await _repo.onePost(widget.postId);
      var threads = const <AskodoxJson>[];
      if (p['mine'] == true) threads = await _repo.postThreads(widget.postId);
      if (mounted) {
        setState(() {
          _post = p;
          _threads = threads;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<AskodoxJson> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final out = await call();
      if (mounted) askodoxPosSnack(context, done ?? '${out['reply'] ?? (askodoxWords(_te, 'సరే', 'Done'))}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Future<void> _send() async {
    final text = _msg.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.postMessage(widget.postId, text);
      _msg.clear();
      if (!mounted) return;
      if ('${out['note'] ?? ''}'.isNotEmpty) askodoxPosSnack(context, '${out['note']}');
      await context.push('/posts/${widget.postId}/talk/${out['thread_id']}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  /// సరిచెయ్యి on a draft: the name, price and words in boxes; saved with the post's own edit call.
  Future<void> _editDraft(AskodoxJson p) async {
    final te = _te;
    final title = TextEditingController(text: '${p['title'] ?? ''}');
    final price = TextEditingController(
        text: askodoxPosInt(p['price_paise']) > 0 ? askodoxPaise(askodoxPosInt(p['price_paise']), symbol: false) : '');
    final about = TextEditingController(text: '${p['about'] ?? ''}');
    final area = TextEditingController(), before = '${p['area'] ?? ''}'.trim();
    LatLng? at; // nothing shown or written = the place stays as it was (the server never tells the old point)
    var same = false;
    String? areaError;
    final save = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheet).viewInsets.bottom),
        child: StatefulBuilder(builder: (sheet, redraw) => SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('askodoxPostDraftEditTitle'),
            controller: title,
            autofocus: true,
            maxLength: 60,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Title')),
          ),
          TextField(
            key: const Key('askodoxPostDraftEditPrice'),
            controller: price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ధర', 'Price')),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxPostDraftEditAbout'),
            controller: about,
            maxLines: 3,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'వివరం', 'About')),
          ),
          const SizedBox(height: 8),
          _PostPlace(
              boxKey: const Key('askodoxPostDraftEditArea'),
              mapKey: const Key('askodoxPostDraftEditMap'),
              area: area,
              now: before,
              error: areaError,
              at: at,
              onPoint: (v) => redraw(() => at = v),
              te: te),
          const SizedBox(height: 10),
          FilledButton(
            key: const Key('askodoxPostDraftEditSave'),
            onPressed: () async {
              final words = area.text.trim();
              if (at != null && words.isEmpty && before.isNotEmpty) {
                return redraw(() => areaError = askodoxWords(te, 'కొత్త చోటు ఏరియా పేరు రాయండి.', 'Write the area name of the new place.'));
              }
              if (at == null && words.isNotEmpty && (before.isEmpty || !askodoxWordsKeepPin(before, words))) {
                final answer = await askodoxAskYesNoStop(sheet,
                    keyPrefix: 'askodoxPostPlaceMoved',
                    title: askodoxWords(te, 'మ్యాప్‌లో చోటు కూడా మారిందా?', 'Has the place on the map changed too?'),
                    text: [if (before.isNotEmpty) before, words].join(' → '),
                    yesLabel: askodoxWords(te, 'మారింది', 'Yes, moved'),
                    noLabel: askodoxWords(te, 'లేదు, అదే చోటు', 'No, same place'),
                    noEdit: true);
                if (!sheet.mounted || (answer != 'yes' && answer != 'no')) return; // closed: the boxes are still open
                if (answer == 'yes') {
                  final place = await AskodoxMapPinPicker.open(sheet, title: askodoxWords(te, 'ఇది ఎక్కడ ఉంది?', 'Where is it?'), here: true);
                  if (place == null || !sheet.mounted) return;
                  at = LatLng(place.latitude, place.longitude);
                } else {
                  same = true;
                }
              }
              Navigator.of(sheet).pop(true);
            },
            child: Text(askodoxWords(te, 'ఇలా మార్చు', 'Save the change')),
          ),
        ]))),
      ),
    );
    final data = {
      'title': title.text.trim(),
      'about': about.text.trim(),
      'price_paise': askodoxParsePaise(price.text) ?? 0,
      if (area.text.trim().isNotEmpty) 'area': area.text.trim(),
      if (at != null) ...{'lat': at!.latitude, 'lng': at!.longitude},
      if (same) 'same_place': true,
    };
    if (save != true || !mounted) return;
    await _run(() => _repo.editPost(widget.postId, data), done: askodoxWords(te, 'మార్చాను. ఇప్పుడు పోస్ట్ చేయనా?', 'Changed. Post it now?'));
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context, firstDate: now, lastDate: now.add(const Duration(days: 30)), initialDate: _day ?? now.add(const Duration(days: 1)));
    if (d != null && mounted) setState(() => _day = d);
  }

  String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  List<(String, String)> _parts(bool te) => [
        ('morning', askodoxWords(te, 'ఉదయం', 'Morning')),
        ('afternoon', askodoxWords(te, 'మధ్యాహ్నం', 'Afternoon')),
        ('evening', askodoxWords(te, 'సాయంత్రం', 'Evening')),
      ];

  Widget _owner(AskodoxJson p, bool te) {
    final status = '${p['status']}';
    final kind = '${p['kind']}';
    final done = kind == 'rent' ? 'rented' : 'sold';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (status == 'live')
          FilledButton(
            key: const Key('askodoxPostMarkDone'),
            onPressed: _busy ? null : () => unawaited(_run(() => _repo.markPost(widget.postId, done))),
            child: Text(kind == 'rent' ? (askodoxWords(te, 'అద్దెకు ఇచ్చేశా', 'Rented out')) : (askodoxWords(te, 'అమ్మేశా', 'Sold'))),
          ),
        if (status == 'live' || status == 'expired')
          OutlinedButton.icon(
            key: const Key('askodoxPostRenew'),
            onPressed: _busy ? null : () => unawaited(_run(() => _repo.markPost(widget.postId, 'renew'))),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(askodoxWords(te, 'ఇంకో 30 రోజులు', '30 more days')),
          ),
        if (status != 'removed')
          OutlinedButton.icon(
            key: const Key('askodoxPostRemove'),
            onPressed: _busy ? null : () => unawaited(_run(() => _repo.markPost(widget.postId, 'remove'))),
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
          ),
      ]),
      if (status == 'draft') ...[
        const SizedBox(height: 10),
        Text('${p['question'] ?? (askodoxWords(te, 'ఇలా పోస్ట్ చేయనా?', 'Post it like this?'))}', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxPostDraft',
          busy: _busy,
          onYes: () => unawaited(_run(() => _repo.answerPost(widget.postId, 'yes'))),
          // సరిచెయ్యి: title / price / about in a sheet; కాదు: leave, the draft stays (old stop; remove is above).
          onEdit: () => unawaited(_editDraft(p)),
          onNo: () => context.pop(),
        ),
      ],
      const SizedBox(height: 14),
      Text(askodoxWords(te, 'అడిగినవారు', 'People who asked'), style: const TextStyle(fontWeight: FontWeight.w800)),
      if (_threads.isEmpty) Text(askodoxWords(te, 'ఇంకా ఎవరూ అడగలేదు.', 'Nobody has asked yet.'), style: TextStyle(color: askodoxStepMuted)),
      for (final t in _threads)
        Card(
          key: Key('askodoxPostThread-${t['thread_id']}'),
          margin: const EdgeInsets.only(top: 8),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              InkWell(
                onTap: () => context.push('/posts/${widget.postId}/talk/${t['thread_id']}'),
                child: Row(children: [
                  Icon(Icons.chat_bubble_outline_rounded, color: askodoxStepInfo),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${t['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${t['last'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ]),
              ),
              if (t['visit'] is Map && '${askodoxPosMap(t['visit'])['status']}' == 'asked') ...[
                const SizedBox(height: 6),
                Text(
                    '${askodoxWords(te, 'చూడటానికి', 'Visit')}: ${askodoxPosMap(t['visit'])['day']} · '
                    '${_parts(te).firstWhere((x) => x.$1 == '${askodoxPosMap(t['visit'])['part']}', orElse: () => ('', '')).$2}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  FilledButton(
                    key: Key('askodoxPostVisitYes-${t['thread_id']}'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_run(() => _repo.answerVisit(widget.postId, '${askodoxPosMap(t['visit'])['id']}', 'yes'))),
                    child: Text(askodoxWords(te, 'రావచ్చు', 'Yes, come')),
                  ),
                  OutlinedButton(
                    key: Key('askodoxPostVisitNo-${t['thread_id']}'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_run(() => _repo.answerVisit(widget.postId, '${askodoxPosMap(t['visit'])['id']}', 'no'))),
                    child: Text(askodoxWords(te, 'కుదరదు', 'Not possible then')),
                  ),
                ]),
              ],
            ]),
          ),
        ),
    ]);
  }

  Widget _buyer(AskodoxJson p, bool te) {
    final kind = '${p['kind']}';
    final property = kind == 'rent' || kind == 'sale';
    final thread = '${p['thread_id'] ?? ''}';
    final visit = p['visit'] is Map ? askodoxPosMap(p['visit']) : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 12),
      if (thread.isNotEmpty)
        OutlinedButton.icon(
          key: const Key('askodoxPostOpenTalk'),
          onPressed: () => context.push('/posts/${widget.postId}/talk/$thread'),
          icon: const Icon(Icons.chat_bubble_outline_rounded),
          label: Text(askodoxWords(te, 'మెసేజ్‌లు చూడు', 'Open messages')),
        ),
      // The Claude-style chat bar (owner 2026-12-12); a message to a person, so no Talk.
      AskodoxPageChatBar(
        keyPrefix: 'askodoxPostMsgBar',
        fieldKey: const Key('askodoxPostMsg'),
        sendKey: const Key('askodoxPostMsgSend'),
        controller: _msg,
        lang: te ? 'te' : 'en',
        hint: askodoxWords(te, 'ఓనర్‌కి మెసేజ్ (ఫోన్ నంబర్ కనిపించదు)', 'Message the owner (phone numbers stay hidden)'),
        maxLength: 500,
        multiline: true,
        maxLines: 2,
        enabled: !_busy,
        talk: false,
        clearOnSend: false,
        onSend: (_) => unawaited(_send()),
      ),
      if (property) ...[
        const SizedBox(height: 8),
        Text(askodoxWords(te, 'చూడటానికి సమయం అడగండి', 'Ask for a time to see it'), style: const TextStyle(fontWeight: FontWeight.w800)),
        if (visit != null)
          Text('${visit['day']} · ${switch ('${visit['status']}') {
                'asked' => te ? 'జవాబు కోసం' : 'waiting',
                'ok' => askodoxWords(te, 'రావచ్చు అన్నారు', 'owner said yes'),
                _ => askodoxWords(te, 'కుదరదన్నారు', 'owner said no'),
              }}', key: const Key('askodoxPostVisitStatus')),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('askodoxPostVisitDay'),
            onPressed: () => unawaited(_pickDay()),
            icon: const Icon(Icons.event_available_rounded),
            label: Text(_day == null ? (askodoxWords(te, 'రోజు', 'Day')) : _iso(_day!)),
          ),
        ),
        const SizedBox(height: 6),
        AskodoxPeopleChips(keyPrefix: 'askodoxPostVisitPart', options: _parts(te), value: _part, onPick: (v) => setState(() => _part = v)),
        const SizedBox(height: 6),
        FilledButton(
          key: const Key('askodoxPostVisitAsk'),
          onPressed: (_day == null || _busy) ? null : () => unawaited(_run(() => _repo.askVisit(widget.postId, _iso(_day!), _part))),
          child: Text(askodoxWords(te, 'ఓనర్‌ని అడుగు', 'Ask the owner')),
        ),
      ],
      const SizedBox(height: 14),
      if (p['reported'] == true)
        Text(askodoxWords(te, 'మీరు రిపోర్ట్ చేశారు.', 'You reported this post.'), style: TextStyle(color: askodoxStepMuted))
      else
        TextButton.icon(
          key: const Key('askodoxPostReport'),
          onPressed: _busy ? null : () => unawaited(_run(() => _repo.reportPost(widget.postId, 'fake'))),
          icon: const Icon(Icons.flag_outlined),
          label: Text(askodoxWords(te, 'నకిలీ / మోసం అనిపిస్తే రిపోర్ట్', 'Report fake / fraud')),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final p = _post;
    return AskodoxStepScaffold(
      key: const Key('askodoxPost'),
      title: p == null ? (askodoxWords(te, 'పోస్ట్', 'Post')) : '${p['title']}',
      sub: p == null ? '' : askodoxPostKindName('${p['kind']}', te),
      body: _error != null && p == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : p == null
              ? const AskodoxPageLoading()
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  SizedBox(
                    height: 150,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      for (final ph in askodoxPeopleIds(p['photos']))
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: AskodoxPeoplePhoto(size: 150, load: () => _repo.postPhoto(ph)),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: Text('${p['price'] ?? ''}${p['kind'] == 'rent' ? (askodoxWords(te, ' / నెల', ' / month')) : ''}',
                          key: const Key('askodoxPostPrice'),
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepGreen)),
                    ),
                    AskodoxStepPill(_statusName('${p['status']}', '${p['kind']}', te),
                        kind: '${p['status']}' == 'live' ? 'good' : 'grey'),
                  ]),
                  Text([askodoxKmAbout(p['distance_km'], te), '${p['area'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
                      style: TextStyle(color: askodoxStepMuted)),
                  const SizedBox(height: 8),
                  for (final f in askodoxPostFields['${p['kind']}'] ?? const <(String, String, String)>[])
                    if ('${askodoxPosMap(p['details'])[f.$1] ?? ''}'.isNotEmpty)
                      Text('${te ? f.$3 : askodoxInWords(f.$2)}: ${askodoxPosMap(p['details'])[f.$1]}'),
                  if ('${p['about'] ?? ''}'.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('${p['about']}'),
                  ],
                  if (p['mine'] == true) _owner(p, te) else _buyer(p, te),
                ]),
    );
  }
}

// --------------------------------------------------------------------------------------------------------- talk --
class AskodoxPostTalkScreen extends ConsumerStatefulWidget {
  const AskodoxPostTalkScreen({super.key, required this.postId, required this.threadId});
  final String postId;
  final String threadId;

  @override
  ConsumerState<AskodoxPostTalkScreen> createState() => _TalkState();
}

class _TalkState extends ConsumerState<AskodoxPostTalkScreen> {
  AskodoxJson? _t;
  Object? _error;
  bool _busy = false;
  final _msg = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = await _repo.postThread(widget.postId, widget.threadId);
      if (mounted) {
        setState(() {
          _t = t;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _send() async {
    final text = _msg.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.postMessage(widget.postId, text, thread: widget.threadId);
      _msg.clear();
      if (mounted) {
        setState(() => _t = out);
        if ('${out['note'] ?? ''}'.isNotEmpty) askodoxPosSnack(context, '${out['note']}');
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, askodoxPeopleErr(e, _te));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final t = _t;
    return AskodoxStepScaffold(
      key: const Key('askodoxPostTalk'),
      title: t == null ? (askodoxWords(te, 'మెసేజ్‌లు', 'Messages')) : '${t['title']}',
      sub: askodoxWords(te, 'ఫోన్ నంబర్లు కనిపించవు', 'Phone numbers stay hidden'),
      body: _error != null && t == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : t == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    for (final m in askodoxPosList(t['messages']))
                      Align(
                        alignment: m['mine'] == true ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          constraints: const BoxConstraints(maxWidth: 300),
                          decoration: BoxDecoration(
                            color: m['mine'] == true ? askodoxStepGreenSoft : askodoxStepLine,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text('${m['text']}'),
                        ),
                      ),
                  ]),
                ),
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        // The Claude-style chat bar (owner 2026-12-12); a chat with a person, so no Talk.
        child: AskodoxPageChatBar(
          keyPrefix: 'askodoxPostTalkBar',
          fieldKey: const Key('askodoxPostTalkMsg'),
          sendKey: const Key('askodoxPostTalkSend'),
          controller: _msg,
          lang: te ? 'te' : 'en',
          hint: askodoxWords(te, 'మెసేజ్ రాయండి', 'Write a message'),
          maxLength: 500,
          enabled: !_busy,
          talk: false,
          clearOnSend: false,
          onSend: (_) => unawaited(_send()),
        ),
      ),
    );
  }
}
