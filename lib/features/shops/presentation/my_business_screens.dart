import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../config/router/old_shop_pages.dart' show askodoxShopSideRoute;
import '../../../shared/maps/place_row.dart';

import '../../growth/data/growth_repository.dart' show AskodoxPlace;
import '../../home/presentation/question_mic.dart';
import '../../location/presentation/map_pin_picker.dart';
import '../../money_home/money_home_store.dart' show askodoxMoneyShopProvider, askodoxMyShopsProvider;
import '../../money_home/shop_place_card.dart' show AskodoxShopPlaceFoundCard, askodoxShopPlaceFoundProvider;
import '../application/shop_place_taker.dart' show askodoxShopPlaceStateProvider;
import '../../pos/data/pos_repository.dart';
import '../../business/presentation/biz_hub.dart';
import '../../steps/presentation/marketplace_widgets.dart' show askodoxAskYesNoStop;
import '../domain/name_change_rule.dart';
import '../domain/shop_pin.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';

bool _bizTe(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

String _bizLang(BuildContext context) => Localizations.localeOf(context).languageCode;

/// A mic inside one text box (owner 2026-11-14): what you say is added to the box.
Widget askodoxBoxMic(BuildContext context, TextEditingController box, {VoidCallback? changed}) => AskodoxQuestionMic(
      lang: _bizLang(context),
      followCentre: false,
      onText: (words) {
        final now = box.text.trim();
        box.text = now.isEmpty ? words : '$now $words';
        box.selection = TextSelection.collapsed(offset: box.text.length);
        changed?.call();
      },
    );

/// My business (Phase 1, owner 2026-11-14): ONE simple desk -- the shop's own details, a calculator bill that
/// can be shared, the UPI QR for the bill amount, and today's post. The full POS stays Phase 2.
/// The businesses this person OWNS (role `owner`). Staff roles (manager / cashier / attendant ...) never get the
/// owner's desk here; their own screens (e.g. payment sound) are reached elsewhere.
List<AskodoxJson> askodoxOwnedBusinesses(List<AskodoxJson> all) =>
    [for (final b in all) if ('${b['role']}' == 'owner') b];

class AskodoxMyBusinessScreen extends ConsumerStatefulWidget {
  const AskodoxMyBusinessScreen({super.key, this.startNew = false});

  /// Opened from "+ a new shop" (`/me/business?new=1`): the new-shop boxes are on screen at once (owner phone
  /// 2026-12-15: that choice showed the shop he already had).
  final bool startNew;

  @override
  ConsumerState<AskodoxMyBusinessScreen> createState() => _AskodoxMyBusinessScreenState();
}

class _AskodoxMyBusinessScreenState extends ConsumerState<AskodoxMyBusinessScreen> {
  final _name = TextEditingController();
  List<AskodoxJson>? _shops;
  List<String> _helping = const [];
  String? _selected;
  AskodoxJson _states = const {};
  String? _state;
  String? _status;
  bool _busy = false;
  bool _failed = false;
  late bool _adding = widget.startNew;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final all = await repo.businesses();
      // Owner 2026-11-15: a person added as staff (e.g. payment sound only) must never see or edit the
      // employer's business here. This desk shows ONLY the businesses this person owns.
      final shops = askodoxOwnedBusinesses(all);
      final helping = [for (final b in all) if ('${b['role']}' != 'owner') '${b['name']}'];
      var states = _states;
      String? status;
      if (_selected != null && !shops.any((b) => '${b['id']}' == _selected)) _selected = null;
      // Owner test 2026-12-12: "Add another business" showed an empty State list (states were loaded only for the
      // first business), so Start stayed grey. Load them whenever they are missing.
      if (states.isEmpty) states = askodoxPosMap((await repo.meta())['states']);
      // A new shop is most likely in the same state as the one the person has.
      if (_adding && _state == null && shops.isNotEmpty) {
        final here = '${shops.first['state_code'] ?? ''}';
        if (states.containsKey(here)) _state = here;
      }
      if (shops.isNotEmpty) {
        final shop = await repo.shopState(_selected ?? '${shops.first['id']}');
        status = '${askodoxPosMap(shop['profile'])['status'] ?? ''}';
      }
      if (mounted) {
        setState(() {
          _shops = shops;
          _helping = helping;
          _states = states;
          _status = status;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    final state = _state;
    if (name.isEmpty || state == null || _busy) return;
    setState(() => _busy = true);
    try {
      final made = await ref
          .read(askodoxPosRepositoryProvider)
          .createBusiness({'name': name, 'state_code': state, 'registration_type': 'unregistered'});
      _name.clear();
      _adding = false;
      // The shop just made is the one in view, here and on the My Business side (bills must not go to the old shop).
      final id = '${made['id'] ?? ''}';
      if (id.isNotEmpty) {
        _selected = id;
        if (mounted) {
          ref.invalidate(askodoxMyShopsProvider);
          await ref.read(askodoxMoneyShopProvider.notifier).choose(id);
        }
        // Owner 2026-12-18: the old "My business" hub is gone -- the new shop opens on its side page (step groups).
        final router = mounted ? GoRouter.maybeOf(context) : null;
        if (router != null) {
          router.go(askodoxShopSideRoute(id));
          return;
        }
      }
      await _load();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _statusText(bool te) => switch (_status) {
        'verified' => askodoxWords(te, 'ASKODOX సరిచూసింది', 'Verified by ASKODOX'),
        'submitted' => askodoxWords(te, 'వివరాలు ఇచ్చారు · ASKODOX చూస్తుంది', 'Details given · ASKODOX will check'),
        _ => askodoxWords(te, 'వివరాలు పూర్తి చేయండి', 'Complete your details'),
      };

  /// The "start a business" boxes: used for the first business and for "Add another business".
  List<Widget> _createFields(bool te) => [
          Text(askodoxWords(te, 'మీ బిజినెస్ పేరు చెప్పండి', 'Tell us your business name'),
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            key: const Key('askodoxMyBusinessName'),
            controller: _name,
            maxLength: 80,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'షాప్ / బిజినెస్ పేరు', 'Shop / business name'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('askodoxMyBusinessState'),
            initialValue: _state,
            isExpanded: true,
            decoration:
                InputDecoration(labelText: askodoxWords(te, 'రాష్ట్రం', 'State'), border: const OutlineInputBorder()),
            items: [
              for (final entry in _states.entries)
                DropdownMenuItem<String>(value: entry.key, child: Text('${entry.value}')),
            ],
            onChanged: (value) => setState(() => _state = value),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy || _name.text.trim().isEmpty || _state == null ? null : _create,
            child: Text(askodoxWords(te, 'మొదలుపెట్టండి', 'Start')),
          ),
      ];

  String _shopLabel(AskodoxJson b, bool te) {
    final status = '${b['status'] ?? 'open'}';
    return status == 'open' ? '${b['name']}' : '${b['name']} · ${_statusLabel(status, te)}';
  }

  String _statusLabel(String status, bool te) => switch (status) {
        'paused' => askodoxWords(te, 'విరామంలో', 'Paused'),
        'closed' => askodoxWords(te, 'మూసివేశారు', 'Closed'),
        _ => askodoxWords(te, 'తెరిచి ఉంది', 'Open now'),
      };

  Future<void> _setStatus(String id, String status, bool te) async {
    final note = TextEditingController();
    final ok = status == 'open'
        ? true
        : await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(status == 'paused'
                  ? (askodoxWords(te, 'బిజినెస్‌కు విరామం ఇవ్వాలా?', 'Pause this business?'))
                  : (askodoxWords(te, 'బిజినెస్ మూసివేయాలా?', 'Close this business?'))),
              content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'కస్టమర్లకు కొత్త ఆర్డర్లు ఆగిపోతాయి (ఆన్‌లైన్ లిస్టింగ్‌లు దాగుతాయి, QR / కోడ్ పనిచేయదు). మీ బిల్లులు, లెక్కలు, కస్టమర్లు అలాగే ఉంటాయి. ఎప్పుడైనా మళ్ళీ తెరవవచ్చు.', 'New customer orders stop (online listings hide, the QR / code stops working). Your bills, accounts and customers stay. You can open it again any time.')),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('askodoxBizStatusNote'),
                  controller: note,
                  maxLength: 160,
                  decoration: InputDecoration(
                      labelText: askodoxWords(te, 'కారణం (కావాలంటే)', 'Reason (optional)'), border: const OutlineInputBorder()),
                ),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
                FilledButton(
                    key: const Key('askodoxBizStatusConfirm'),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(status == 'paused' ? (askodoxWords(te, 'విరామం', 'Pause')) : (askodoxWords(te, 'మూసేయి', 'Close')))),
              ],
            ),
          );
    final reason = note.text.trim();
    note.dispose();
    if (ok != true || !mounted) return;
    try {
      await ref.read(askodoxPosRepositoryProvider).setBusinessStatus(id, status, note: reason);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _statusCard(String id, String status, bool te) => Card(
        key: const Key('askodoxBusinessStatus'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(te ? 'బిజినెస్ స్థితి: ${_statusLabel(status, te)}' : askodoxFill('Business status: {0}', [_statusLabel(status, te)]),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final s in const ['open', 'paused', 'closed'])
                ChoiceChip(
                  key: Key('askodoxBizStatus-$s'),
                  label: Text(_statusLabel(s, te)),
                  selected: status == s,
                  onSelected: status == s ? null : (_) => _setStatus(id, s, te),
                ),
            ]),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final te = _bizTe(context);
    final shops = _shops;
    Widget body;
    if (shops == null) {
      body = _failed
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(askodoxWords(te, 'ఇప్పుడు లోడ్ కాలేదు.', 'Could not load right now.')),
                TextButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ ప్రయత్నించండి', 'Try again'))),
              ]),
            )
          : const Center(child: CircularProgressIndicator());
    } else if (shops.isEmpty || _adding) {
      // Adding = only these boxes on screen; they used to sit far below the old shop's whole page.
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (shops.isEmpty && _helping.isNotEmpty) ...[
            Card(
              key: const Key('askodoxMyBusinessHelping'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(te
                    ? 'మీరు ${_helping.join(', ')} లో సిబ్బందిగా ఉన్నారు. ఆ బిజినెస్ వివరాలు యజమాని మాత్రమే మారుస్తారు. మీ సొంత బిజినెస్ ఉంటే కింద మొదలుపెట్టండి.'
                    : askodoxFill('You help at {0}. Only its owner changes that business. If you have your own business, start it below.', [_helping.join(', ')])),
              ),
            ),
            const SizedBox(height: 12),
          ],
          ..._createFields(te),
          if (shops.isNotEmpty)
            TextButton(
                key: const Key('askodoxMyBusinessAddCancel'),
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).canPop()
                        ? Navigator.of(context).pop()
                        : GoRouter.maybeOf(context)?.go('/mode?seller=1'),
                child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          if (_failed) ...[
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not save. Try again.')),
          ],
        ],
      );
    } else {
      final current = shops.firstWhere((b) => '${b['id']}' == _selected, orElse: () => shops.first);
      final id = '${current['id']}';
      final status = '${current['status'] ?? 'open'}';
      final statusColor = switch (status) {
        'paused' => AskodoxLook.adapt(const Color(0xFFC15315)),
        'closed' => AskodoxLook.adapt(const Color(0xFFCF2C17)),
        _ => AskodoxLook.adapt(const Color(0xFF2B8251)),
      };
      // Owner 2026-11-18: ONE hub -- the shop card (tap: switch shop / open-pause-close / details), today's
      // numbers, three every-day buttons and the 6 groups. Every other business page opens from here.
      body = Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(askodoxBizHubProvider(id));
              await _load();
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
              children: [
                Material(
                  color: AskodoxLook.sheet,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    key: const Key('askodoxMyBusinessShop'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      showDragHandle: true,
                      isScrollControlled: true,
                      builder: (sheet) => SafeArea(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            if (shops.length > 1)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: DropdownButtonFormField<String>(
                                  key: const Key('askodoxMyBusinessPick'),
                                  initialValue: id,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                      labelText: askodoxWords(te, 'ఏ బిజినెస్?', 'Which business?'),
                                      border: const OutlineInputBorder()),
                                  items: [
                                    for (final b in shops)
                                      DropdownMenuItem<String>(value: '${b['id']}', child: Text(_shopLabel(b, te))),
                                  ],
                                  onChanged: (value) {
                                    Navigator.pop(sheet);
                                    setState(() => _selected = value);
                                    _load();
                                  },
                                ),
                              ),
                            _statusCard(id, status, te),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const Key('askodoxMyBusinessAdd'),
                              onPressed: () {
                                Navigator.pop(sheet);
                                setState(() {
                                  _adding = true;
                                  // the new shop is most likely in the same state as this one
                                  final here = '${current['state_code'] ?? ''}';
                                  if (_state == null && _states.containsKey(here)) _state = here;
                                });
                              },
                              icon: const Icon(Icons.add_business_outlined),
                              label: Text(askodoxWords(te, 'ఇంకో బిజినెస్ చేర్చండి', 'Add another business')),
                            ),
                          ]),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFF7EADA)), borderRadius: BorderRadius.circular(12)),
                          child: Icon(Icons.storefront_outlined, color: AskodoxLook.adapt(const Color(0xFFC15315))),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${current['name']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                            Text.rich(TextSpan(children: [
                              TextSpan(text: '● ${_statusLabel(status, te)}',
                                  style: TextStyle(color: statusColor, fontWeight: FontWeight.w800)),
                              TextSpan(text: te ? ' · ${_statusText(te)} · మార్చు' : askodoxFill(' · {0} · change', [_statusText(te)])),
                            ]), style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF4F3D2B)))),
                          ]),
                        ),
                        const Icon(Icons.expand_more),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                AskodoxBizHubBody(businessId: id),
              ],
            ),
          ),
        ),
        AskodoxAskBar(
          businessId: id,
          page: 'hub',
          hint: askodoxWords(te, '"ఈ రోజు ఎంత అమ్మాం?" "చికెన్ 65 ఆఫ్ చెయ్యి"', '"How much did we sell today?"'),
        ),
      ]);
    }
    return Scaffold(appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా బిజినెస్', 'My business'))), body: body);
  }
}

/// How a box is filled (owner 2026-11-14: a mic only where people write sentences; links are pasted;
/// numbers use the number pad; hours come from a clock; the address is shown on the map).
enum _Fill { words, plain, link, phone, hours, place }

class _ProfileField {
  const _ProfileField(this.id, this.en, this.te, {this.must = false, this.lines = 1, this.fill = _Fill.plain});
  final String id;
  final String en;
  final String te;
  final bool must;
  final int lines;
  final _Fill fill;
}

const _profileFields = <_ProfileField>[
  _ProfileField('description', 'About your business', 'మీ బిజినెస్ గురించి', must: true, lines: 3, fill: _Fill.words),
  _ProfileField('address', 'Address', 'అడ్రస్', must: true, lines: 2, fill: _Fill.place),
  _ProfileField('hours', 'Open hours', 'తెరిచి ఉండే సమయం', must: true, fill: _Fill.hours),
  _ProfileField('landmark', 'Landmark', 'గుర్తు (ల్యాండ్‌మార్క్)'),
  _ProfileField('reg_number', 'GST / Udyam number (only ASKODOX sees it)', 'GST / Udyam నంబర్ (ASKODOX మాత్రమే చూస్తుంది)'),
  _ProfileField('whatsapp', 'WhatsApp number', 'వాట్సాప్ నంబర్', fill: _Fill.phone),
  _ProfileField('website', 'Website', 'వెబ్‌సైట్', fill: _Fill.link),
  _ProfileField('facebook', 'Facebook page', 'Facebook పేజీ', fill: _Fill.link),
  _ProfileField('instagram', 'Instagram', 'Instagram', fill: _Fill.link),
  _ProfileField('youtube', 'YouTube', 'YouTube', fill: _Fill.link),
  _ProfileField('offers', 'Offers / discounts', 'ఆఫర్లు / డిస్కౌంట్లు', lines: 2, fill: _Fill.words),
  _ProfileField('delivery', 'Delivery', 'డెలివరీ', fill: _Fill.words),
  _ProfileField('extra', 'Anything else', 'ఇంకేదైనా', lines: 3, fill: _Fill.words),
];

/// The shop's own details: four required boxes first, the rest optional. Nothing here comes from Google.
class AskodoxBusinessProfileScreen extends ConsumerStatefulWidget {
  const AskodoxBusinessProfileScreen({super.key, required this.businessId, this.openQuestions = false});
  final String businessId;

  /// Opened from the owner's "A customer asked" notification: the customer questions open at once.
  final bool openQuestions;

  @override
  ConsumerState<AskodoxBusinessProfileScreen> createState() => _AskodoxBusinessProfileScreenState();
}

class _AskodoxBusinessProfileScreenState extends ConsumerState<AskodoxBusinessProfileScreen> {
  final _boxes = {for (final f in _profileFields) f.id: TextEditingController()};
  // The shop name is typed (never spoken): a spoken name is where the wrong letters came from.
  final _name = TextEditingController();
  String _savedName = '';
  AskodoxNameChange? _nameRule;
  final _catOther = TextEditingController();
  final _subOther = TextEditingController();
  LatLng? _point;

  /// What the address said when the place was marked (nothing where the map had no name for it).
  String _pinWords = '';

  /// The place the server has. Another one marked on this page is his answer already: the found card goes.
  LatLng? _pointWas;
  List<AskodoxJson> _cats = const [];
  String? _cat;
  String? _sub;
  // Business Kit (owner 2026-11-24): a shop may do many things -- the other sub-categories it picked (keys).
  List<String> _more = [];
  int _waiting = 0;
  bool _loaded = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final box in _boxes.values) {
      box.dispose();
    }
    _name.dispose();
    _catOther.dispose();
    _subOther.dispose();
    super.dispose();
  }

  List<AskodoxJson> _subsOf(String? cat) {
    for (final c in _cats) {
      if (c['key'] == cat) return askodoxPosList(c['subs']);
    }
    return const [];
  }

  /// A stored value -> (dropdown choice, typed words). "other:words" and old free text become Others.
  (String?, String) _choice(String stored, Iterable<String> keys) {
    if (stored.isEmpty) return (null, '');
    if (stored.startsWith('other:')) return ('other', stored.substring(6));
    if (keys.contains(stored)) return (stored, '');
    return ('other', stored);
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      _cats = await repo.shopCategories();
    } catch (_) {}
    try {
      try {
        _nameRule = AskodoxNameChange.fromJson((await repo.business(widget.businessId))['name_change']);
      } catch (_) {}
      final shop = await repo.shopState(widget.businessId);
      if (mounted) ref.invalidate(askodoxShopPlaceStateProvider(widget.businessId)); // the card speaks about the same place
      _savedName = '${shop['name'] ?? ''}';
      _name.text = _savedName;
      final fields = askodoxPosMap(askodoxPosMap(shop['profile'])['fields']);
      for (final entry in _boxes.entries) {
        entry.value.text = '${fields[entry.key] ?? ''}';
      }
      if (_boxes['address']!.text.isEmpty) _boxes['address']!.text = '${shop['address'] ?? ''}';
      _pointWas = _point = askodoxPinOf(fields['lat'], fields['lng']);
      _pinWords = askodoxShopAddress(_boxes['address']!.text);
      final (cat, catWords) = _choice('${fields['category'] ?? ''}', [for (final c in _cats) '${c['key']}']);
      _cat = cat;
      _catOther.text = catWords;
      final (sub, subWords) =
          _choice('${fields['subcategory'] ?? ''}', [for (final x in _subsOf(cat)) '${x['key']}']);
      _sub = sub;
      _subOther.text = subWords;
      _more = [
        for (final k in '${fields['more'] ?? ''}'.split(','))
          if (k.trim().isNotEmpty) k.trim()
      ];
    } catch (_) {}
    try {
      _waiting = askodoxPosInt((await repo.shopQuestions(widget.businessId))['waiting']);
    } catch (_) {}
    if (mounted) setState(() => _loaded = true);
    if (widget.openQuestions && mounted) unawaited(_openQuestions(saveFirst: false));
  }

  AskodoxJson? _subByKey(String key) {
    for (final c in _cats) {
      for (final x in askodoxPosList(c['subs'])) {
        if (x['key'] == key) return x;
      }
    }
    return null;
  }

  /// Everything else the shop sells / does: chips side by side, picked in one sheet with a search box.
  Future<void> _pickMore(bool te) async {
    final chosen = <String>{..._more};
    final search = TextEditingController();
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, set) {
        final q = search.text.trim().toLowerCase();
        final rows = <Widget>[];
        for (final c in _cats) {
          final subs = [
            for (final x in askodoxPosList(c['subs']))
              if (x['key'] != _sub &&
                  (q.isEmpty || '${x['en']} ${x['te']} ${c['en']} ${c['te']}'.toLowerCase().contains(q)))
                x
          ];
          if (subs.isEmpty) continue;
          rows.add(Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Text(te ? '${c['te']}' : '${c['en']}', style: const TextStyle(fontWeight: FontWeight.w800))));
          rows.add(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final x in subs)
                FilterChip(
                  key: Key('askodoxBusinessMorePick-${x['key']}'),
                  label: Text(te ? '${x['te']}' : '${x['en']}'),
                  selected: chosen.contains('${x['key']}'),
                  onSelected: (on) => set(() {
                    if (!on) {
                      chosen.remove('${x['key']}');
                    } else if (chosen.length < 12) {
                      chosen.add('${x['key']}');
                    }
                  }),
                ),
            ]),
          ));
        }
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheet).size.height * 0.85,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  key: const Key('askodoxBusinessMoreSearch'),
                  controller: search,
                  onChanged: (_) => set(() {}),
                  decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: askodoxWords(te, 'వెతకండి (ఉదా: మోటార్లు, కేక్స్)', 'Search (e.g. motors, cakes)'),
                      border: const OutlineInputBorder()),
                ),
              ),
              Expanded(child: ListView(children: rows)),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('askodoxBusinessMoreDone'),
                    onPressed: () => Navigator.of(sheet).pop(chosen),
                    child: Text(te ? 'సరే (${chosen.length})' : askodoxFill('Done ({0})', [chosen.length])),
                  ),
                ),
              ),
            ]),
          ),
        );
      }),
    );
    search.dispose();
    if (picked != null && mounted) setState(() => _more = picked.toList());
  }

  Widget _moreRow(bool te) {
    String name(String key) {
      final x = _subByKey(key);
      return x == null ? key : (te ? '${x['te']}' : '${x['en']}');
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InputDecorator(
        decoration: InputDecoration(
            labelText: askodoxWords(te, 'ఇంకా ఏమేమి అమ్ముతారు / చేస్తారు', 'What else you sell / do'),
            helperText: askodoxWords(te, 'ఒకే షాప్‌లో చాలా ఉంటే అన్నీ ఎంచుకోండి', 'Pick them all if your shop does many things'),
            border: const OutlineInputBorder()),
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final k in _more)
            InputChip(
                key: Key('askodoxBusinessMore-$k'),
                label: Text(name(k)),
                onDeleted: () => setState(() => _more = [..._more]..remove(k))),
          ActionChip(
              key: const Key('askodoxBusinessMoreAdd'),
              avatar: const Icon(Icons.add, size: 18),
              label: Text(askodoxWords(te, 'చేర్చు', 'Add')),
              onPressed: () => _pickMore(te)),
        ]),
      ),
    );
  }

  /// What customers ask this shop: saved first (the picks decide the questions), then one page of answers.
  Future<void> _openQuestions({bool saveFirst = true}) async {
    if (saveFirst) {
      await _save();
      if (!mounted) return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AskodoxShopQuestionsScreen(businessId: widget.businessId)));
    try {
      final waiting = askodoxPosInt((await ref.read(askodoxPosRepositoryProvider).shopQuestions(widget.businessId))['waiting']);
      if (mounted) setState(() => _waiting = waiting);
    } catch (_) {}
  }

  String _stored(String? choice, TextEditingController words) {
    if (choice == null) return '';
    if (choice != 'other') return choice;
    final typed = words.text.trim();
    return typed.isEmpty ? '' : 'other:$typed';
  }

  Future<void> _save() async {
    final te = _bizTe(context);
    if (_busy || !await _placeRight(te) || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final repo = ref.read(askodoxPosRepositoryProvider);
    final newName = _name.text.trim();
    if (newName.isEmpty) {
      setState(() {
        _busy = false;
        _message = askodoxWords(te, 'షాప్ పేరు ఖాళీగా ఉంచకండి.', 'The shop name cannot be empty.');
      });
      return;
    }
    try {
      if (newName != _savedName) {
        await repo.renameBusiness(widget.businessId, newName);
        _savedName = newName;
      }
      final saved = await repo.saveShopProfile(widget.businessId, {
            for (final e in _boxes.entries) e.key: e.key == 'address' ? askodoxShopAddress(e.value.text) : e.value.text.trim(),
            'lat': _point?.latitude.toStringAsFixed(6) ?? '',
            'lng': _point?.longitude.toStringAsFixed(6) ?? '',
            'category': _stored(_cat, _catOther),
            'subcategory': _cat == null ? '' : _stored(_cat == 'other' ? 'other' : _sub, _subOther),
            'more': _more.join(','),
          });
      if (mounted) ref.invalidate(askodoxShopPlaceStateProvider(widget.businessId)); // its cards read the shop again
      final missing = askodoxPosMap(saved['profile'])['missing'];
      final left = missing is List ? missing.length : 0;
      if (mounted) {
        setState(() => _message = left == 0
            ? (askodoxWords(te, 'సేవ్ అయింది. ASKODOX సరిచూస్తుంది.', 'Saved. ASKODOX will check and verify.'))
            : (te ? 'సేవ్ అయింది. ఇంకా $left తప్పనిసరి వివరాలు మిగిలాయి.' : askodoxFill('Saved. {0} required details are still empty.', [left])));
      }
    } on AskodoxPosException catch (e) {
      // The server's own reason (for example "name can be changed after 12 Dec") is shown as it is.
      if (mounted) {
        setState(() => _message = e.kind == 'conflict' && e.detail.isNotEmpty
            ? e.detail
            : (askodoxWords(te, 'సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not save. Try again.')));
      }
    } catch (_) {
      if (mounted) setState(() => _message = askodoxWords(te, 'సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not save. Try again.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste(TextEditingController box) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty && mounted) setState(() => box.text = text);
  }

  Future<void> _pickHours(TextEditingController box, bool te) async {
    final open = await showTimePicker(
        context: context, initialTime: const TimeOfDay(hour: 9, minute: 0), helpText: askodoxWords(te, 'తెరిచే సమయం', 'Opens at'));
    if (open == null || !mounted) return;
    final close = await showTimePicker(
        context: context, initialTime: const TimeOfDay(hour: 21, minute: 0), helpText: askodoxWords(te, 'మూసే సమయం', 'Closes at'));
    if (close == null || !mounted) return;
    final fmt = MaterialLocalizations.of(context);
    setState(() => box.text = '${fmt.formatTimeOfDay(open)} – ${fmt.formatTimeOfDay(close)}');
  }

  /// Customers and delivery people are sent to the pin, not to the words: when the words now say another place, the
  /// owner is asked once, at Save. False = no answer, nothing is saved.
  Future<bool> _placeRight(bool te) async {
    final words = _boxes['address']!.text, at = _point;
    if (at == null || askodoxWordsKeepPin(_pinWords, words)) return true;
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxBusinessPlace',
        title: askodoxWords(te, 'అడ్రస్ మారింది', 'The address changed'),
        text: askodoxWords(te, 'మ్యాప్‌లో పెట్టిన చోటు ఇంకా సరైనదేనా?', 'Is the place on the map still right?'),
        yesLabel: askodoxWords(te, 'సరైనదే', 'Still right'),
        editLabel: askodoxWords(te, 'మ్యాప్‌లో మారుస్తా', 'Change on the map'),
        noLabel: askodoxWords(te, 'మ్యాప్ నుంచి తీసేయి', 'Take it off the map'));
    if (!mounted) return false;
    switch (answer) {
      case 'yes':
        _pinWords = words;
        return true;
      case 'no':
        // Off the map for good, whoever put it there: a plain save of no place is no answer about one.
        return _offTheMap(te);
      case 'edit':
        final place = await AskodoxMapPinPicker.open(context,
            title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
            initial: AskodoxPlace(latitude: at.latitude, longitude: at.longitude, label: words));
        if (place == null || !mounted) return false;
        setState(() {
          _point = LatLng(place.latitude, place.longitude);
          _pinWords = words;
        });
        return true;
    }
    return false;
  }

  /// The found card stands on this page now.
  bool _found(WidgetRef ref) =>
      _point == _pointWas && ref.watch(askodoxShopPlaceFoundProvider(widget.businessId)).valueOrNull != null;

  /// Off the map now, not at Save: as easy as putting it there. The words of the address are his own and stay.
  Future<bool> _offTheMap(bool te) async {
    setState(() => _busy = true); // Save waits: it would send the place as it was before
    try {
      final was = _point;
      await ref.read(askodoxPosRepositoryProvider).removeShopPin(widget.businessId);
      if (!mounted) return false;
      setState(() {
        _pointWas = null;
        if (_point != was) return; // another place marked meanwhile is his own answer
        _point = null;
        _pinWords = '';
      });
      ref.invalidate(askodoxShopPlaceStateProvider(widget.businessId));
      return true;
    } on AskodoxPosException catch (e) {
      // Said where he is looking: the page's own line stands far below.
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message(te))));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _takeOff(bool te) async {
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxBusinessPlaceOff',
        title: askodoxWords(te, 'మ్యాప్ నుంచి తీసేయనా?', 'Take your shop off the map?'),
        text: askodoxWords(te, 'కస్టమర్లకు మీ చోటు ఇక మ్యాప్‌లో కనిపించదు. స్టాఫ్ ఉంటే వాళ్ల హాజరు అక్కడే నడుస్తుంది. పైన రాసిన అడ్రస్ అలాగే ఉంటుంది; అది కూడా వద్దంటే చెరిపి సేవ్ చేయండి.',
            'Customers no longer see your place on the map. If you have staff, their attendance still uses that place. The address written above stays; to hide it too, clear it and save.'),
        yesLabel: askodoxWords(te, 'తీసేయి', 'Take it off'),
        editLabel: askodoxWords(te, 'వేరే చోటు పెడతా', 'Put another place'),
        noLabel: askodoxWords(te, 'వద్దు', 'No'));
    if (!mounted || answer == null || answer == 'no') return;
    if (answer == 'edit') return _elsewhere(te);
    if (await _offTheMap(te) && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(askodoxWords(te, 'తీసేశాను. కస్టమర్లకు ఇక మ్యాప్‌లో కనిపించదు.', 'Done. Customers no longer see it on the map.'))));
    }
  }

  /// "Change" there: the map; the place is saved with the page, as every other change on it.
  Future<void> _elsewhere(bool te) async {
    final at = _point, words = _boxes['address']!.text;
    if (at == null) return;
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
        initial: AskodoxPlace(latitude: at.latitude, longitude: at.longitude, label: words));
    if (place == null || !mounted) return;
    setState(() {
      _point = LatLng(place.latitude, place.longitude);
      _pinWords = words;
    });
  }

  /// The right helper inside each box: mic for sentences, paste for links, clock for hours.
  Widget? _suffix(_ProfileField f, bool te) {
    final box = _boxes[f.id]!;
    return switch (f.fill) {
      _Fill.words => askodoxBoxMic(context, box),
      _Fill.link => IconButton(
          key: Key('askodoxBusinessPaste-${f.id}'),
          tooltip: askodoxWords(te, 'పేస్ట్ చేయండి', 'Paste'),
          icon: const Icon(Icons.content_paste_rounded),
          onPressed: () => _paste(box)),
      _Fill.hours => IconButton(
          key: const Key('askodoxBusinessHoursPick'),
          tooltip: askodoxWords(te, 'సమయం ఎంచుకోండి', 'Pick the hours'),
          icon: const Icon(Icons.schedule_rounded),
          onPressed: () => _pickHours(box, te)),
      _ => null,
    };
  }

  Widget _placeRow(_ProfileField f, bool te) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AskodoxPlaceRow(
          controller: _boxes[f.id]!,
          boxKey: Key('askodoxBusinessField-${f.id}'),
          mapKey: const Key('askodoxBusinessMapPick'),
          title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
          te: te,
          label: '${f.must ? '★ ' : ''}${te ? f.te : askodoxInWords(f.en)}',
          point: _point,
          showMap: !_found(ref), // one map on a page: the found card shows it, where it asks
          // Other words do not drop the shop's place by themselves: Save asks (see [_placeRight]).
          onPoint: (p) {
            if (p == null) return;
            setState(() {
              _point = p;
              _pinWords = askodoxShopAddress(_boxes[f.id]!.text);
            });
          },
        ),
        if (_point != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('askodoxBusinessPlaceOff'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _busy ? null : () => unawaited(_takeOff(te)),
              child: Text(askodoxWords(te, 'మ్యాప్ నుంచి తీసేయి', 'Take it off the map')),
            ),
          ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _boxes[f.id]!,
          builder: (_, words, __) => _point == null || askodoxShopAddress(words.text).isNotEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(askodoxWords(te, 'కస్టమర్లు చదవడానికి వీధి, ఊరు పేరు కూడా రాయండి.', 'Write the street and the town too, for customers to read.'),
                      key: const Key('askodoxBusinessAddressHint'), style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
                ),
        ),
      ]);

  TextInputType _keyboard(_Fill fill, int lines) => switch (fill) {
        _Fill.link => TextInputType.url,
        _Fill.phone => TextInputType.phone,
        _ => lines > 1 ? TextInputType.multiline : TextInputType.text,
      };

  Widget _otherBox(String key, TextEditingController box, String en, String teLabel, bool te) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          key: Key(key),
          controller: box,
          decoration: InputDecoration(
              labelText: te ? teLabel : askodoxInWords(en),
              border: const OutlineInputBorder(),
              suffixIcon: askodoxBoxMic(context, box)),
        ),
      );

  /// What you sell: category, then sub-category, both picked from the ready list; "Others" = type your own.
  List<Widget> _categoryPickers(bool te) {
    String label(AskodoxJson m) => '${te ? m['te'] : askodoxInWords(m['en'])}';
    final others = askodoxWords(te, 'ఇతరాలు (మీరే రాయండి)', 'Others (type your own)');
    final subs = _subsOf(_cat);
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DropdownButtonFormField<String>(
          key: const Key('askodoxBusinessCategory'),
          initialValue: _cat,
          isExpanded: true,
          decoration: InputDecoration(
              labelText: askodoxWords(te, '★ ఏం అమ్ముతారు / చేస్తారు (కేటగిరీ)', '★ What you sell / do (category)'),
              border: const OutlineInputBorder()),
          items: [
            for (final c in _cats) DropdownMenuItem(value: '${c['key']}', child: Text(label(c))),
            DropdownMenuItem(value: 'other', child: Text(others)),
          ],
          onChanged: (v) => setState(() {
            _cat = v;
            _sub = null;
          }),
        ),
      ),
      if (_cat == 'other')
        _otherBox('askodoxBusinessCategoryOther', _catOther, 'Your category', 'మీ కేటగిరీ', te),
      if (_cat != null && _cat != 'other')
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: DropdownButtonFormField<String>(
            key: ValueKey('askodoxBusinessSubcategory-$_cat'),
            initialValue: _sub,
            isExpanded: true,
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'సబ్ కేటగిరీ', 'Sub-category'), border: const OutlineInputBorder()),
            items: [
              for (final x in subs) DropdownMenuItem(value: '${x['key']}', child: Text(label(x))),
              DropdownMenuItem(value: 'other', child: Text(others)),
            ],
            onChanged: (v) => setState(() => _sub = v),
          ),
        ),
      if (_cat == 'other' || _sub == 'other')
        _otherBox('askodoxBusinessSubcategoryOther', _subOther, 'What exactly (e.g. country chicken)',
            'సరిగ్గా ఏమిటి (ఉదా: నాటు కోడి)', te),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _bizTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'బిజినెస్ వివరాలు', 'Business details'))),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_point == _pointWas)
                  AskodoxShopPlaceFoundCard(
                    shopId: widget.businessId,
                    margin: const EdgeInsets.only(bottom: 14),
                    onBusy: (busy) {
                      if (mounted) setState(() => _busy = busy);
                    },
                    onAnswer: (point, words) {
                      if (!mounted) return;
                      setState(() {
                        // Save sends what this page holds: it holds the answer from now on, or another place marked meanwhile.
                        final same = _point == _pointWas;
                        _pointWas = point;
                        if (!same) return;
                        _point = point;
                        final box = _boxes['address']!;
                        if (point != null && box.text.trim().isEmpty) box.text = words;
                        _pinWords = askodoxShopAddress(box.text);
                      });
                    },
                  ),
                Text(askodoxWords(te, '★ ఉన్నవి తప్పనిసరి. మిగతావి మీ ఇష్టం. ఇవే కస్టమర్లకు ముందు కనిపిస్తాయి.', '★ are required. The rest is up to you. Customers see these first.')),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('askodoxBusinessName'),
                  controller: _name,
                  maxLength: 80,
                  enabled: _nameRule?.canChange ?? true,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                      labelText: askodoxWords(te, '★ షాప్ పేరు', '★ Shop name'),
                      helperMaxLines: 3,
                      helperText: _nameRule?.text(te) ?? (askodoxWords(te, 'టైప్ చేయండి; మైక్ ఇక్కడ లేదు', 'Type it; no mic here')),
                      border: const OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                ..._categoryPickers(te),
                _moreRow(te),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton.icon(
                    key: const Key('askodoxBusinessQuestions'),
                    onPressed: _busy ? null : () => _openQuestions(),
                    icon: const Icon(Icons.forum_outlined),
                    label: Text(_waiting > 0
                        ? (te ? 'కస్టమర్లు అడిగేవి · $_waiting జవాబు కావాలి' : askodoxFill('What customers ask · {0} need an answer', [_waiting]))
                        : (askodoxWords(te, 'కస్టమర్లు అడిగేవి · ఒక్కసారి జవాబు రాయండి', 'What customers ask · answer once'))),
                  ),
                ),
                for (final f in _profileFields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: f.fill == _Fill.place ? _placeRow(f, te) : TextField(
                      key: Key('askodoxBusinessField-${f.id}'),
                      controller: _boxes[f.id],
                      maxLines: f.lines,
                      keyboardType: _keyboard(f.fill, f.lines),
                      decoration: InputDecoration(
                          labelText: '${f.must ? '★ ' : ''}${te ? f.te : askodoxInWords(f.en)}',
                          border: const OutlineInputBorder(),
                          suffixIcon: _suffix(f, te)),
                    ),
                  ),
                FilledButton(
                  key: const Key('askodoxBusinessProfileSave'),
                  onPressed: _busy ? null : _save,
                  child: Text(askodoxWords(te, 'సేవ్ చేయండి', 'Save')),
                ),
                if (_message != null) ...[
                  const SizedBox(height: 10),
                  Text(_message!),
                ],
              ],
            ),
    );
  }
}

/// What customers ask a shop (Business Kit, owner 2026-11-24): the usual questions of the businesses it picked and
/// customers' own ones (asked first). The owner answers once; customers asking in the chat then get that answer.
class AskodoxShopQuestionsScreen extends ConsumerStatefulWidget {
  const AskodoxShopQuestionsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopQuestionsScreen> createState() => _AskodoxShopQuestionsScreenState();
}

class _AskodoxShopQuestionsScreenState extends ConsumerState<AskodoxShopQuestionsScreen> {
  List<AskodoxJson> _questions = const [];
  final _boxes = <String, TextEditingController>{};
  final _saved = <String, String>{};
  bool _loaded = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final box in _boxes.values) {
      box.dispose();
    }
    super.dispose();
  }

  void _take(AskodoxJson data) {
    _questions = askodoxPosList(data['questions']);
    for (final q in _questions) {
      final key = '${q['key']}';
      final answer = '${q['answer'] ?? ''}';
      _saved[key] = answer;
      (_boxes[key] ??= TextEditingController()).text = answer;
    }
  }

  Future<void> _load() async {
    var failed = false;
    try {
      _take(await ref.read(askodoxPosRepositoryProvider).shopQuestions(widget.businessId));
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loaded = true;
      if (failed) _message = _bizTe(context) ? askodoxTalk('లోడ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.') : 'Could not load. Try again.';
    });
  }

  Future<void> _save() async {
    final te = _bizTe(context);
    final changed = <String, String>{
      for (final e in _boxes.entries)
        if (e.value.text.trim() != (_saved[e.key] ?? '')) e.key: e.value.text.trim()
    };
    if (changed.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final data = await ref.read(askodoxPosRepositoryProvider).saveShopAnswers(widget.businessId, changed);
      _take(data);
      if (mounted) {
        setState(() => _message =
            askodoxWords(te, 'సేవ్ అయింది. చాట్‌లో అడిగిన వాళ్ళకి ఇదే జవాబు వెళ్తుంది.', 'Saved. Customers asking in the chat get these.'));
      }
    } catch (_) {
      if (mounted) setState(() => _message = askodoxWords(te, 'సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not save. Try again.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _bizTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కస్టమర్లు అడిగేవి', 'What customers ask'))),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                Text(askodoxWords(te, 'ఒక్కసారి జవాబు రాయండి. చాట్‌లో మీ షాప్ గురించి అడిగిన ప్రతి ఒక్కరికీ ASKODOX ఇదే చెప్తుంది. తెలియనివి ఖాళీగా వదిలేయండి.', 'Answer once. ASKODOX tells everyone who asks about your shop in the chat. Leave blank what you do not know.')),
                const SizedBox(height: 12),
                if (_questions.isEmpty)
                  Text(askodoxWords(te, 'ముందు "ఏం అమ్ముతారు / చేస్తారు" ఎంచుకుని సేవ్ చేయండి.', 'First pick what you sell / do, then save.')),
                for (final q in _questions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      key: Key('askodoxShopAnswer-${q['key']}'),
                      controller: _boxes['${q['key']}'],
                      maxLength: 300,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: '${q['question']}',
                        helperText: askodoxPosInt(q['asked']) > 0
                            ? (te ? '${askodoxPosInt(q['asked'])} సార్లు అడిగారు' : askodoxFill('Asked {0} times', [askodoxPosInt(q['asked'])]))
                            : null,
                        border: const OutlineInputBorder(),
                        suffixIcon: askodoxBoxMic(context, _boxes['${q['key']}']!),
                      ),
                    ),
                  ),
                if (_message != null) Text(_message!),
              ],
            ),
      bottomNavigationBar: !_loaded || _questions.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  key: const Key('askodoxShopAnswersSave'),
                  onPressed: _busy ? null : _save,
                  child: Text(askodoxWords(te, 'సేవ్ చేయండి', 'Save')),
                ),
              ),
            ),
    );
  }
}
