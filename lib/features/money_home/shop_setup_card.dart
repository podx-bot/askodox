import '../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../pos/data/pos_repository.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// The kinds of shop offered first (the server's own templates; "Other" = general). The kind decides which pages the
/// Seller side shows (a hotel gets tables + kitchen) and the ready catalogue.
const askodoxShopKinds = <(String, String, String, IconData)>[
  ('kirana', 'Kirana / general store', 'కిరాణా', Icons.storefront_rounded),
  ('restaurant', 'Hotel / restaurant', 'హోటల్ / టిఫిన్', Icons.restaurant_rounded),
  ('meat_fish', 'Meat / fish', 'మాంసం / చేపలు', Icons.set_meal_rounded),
  ('vegetables', 'Vegetables / fruits', 'కూరగాయలు / పండ్లు', Icons.eco_rounded),
  ('pharmacy', 'Medical shop', 'మెడికల్ షాప్', Icons.local_pharmacy_rounded),
  ('bakery', 'Bakery / sweets', 'బేకరీ / స్వీట్స్', Icons.bakery_dining_rounded),
  ('clothing', 'Clothes', 'బట్టల షాప్', Icons.checkroom_rounded),
  ('electronics', 'Mobiles / electronics', 'మొబైల్ / ఎలక్ట్రానిక్స్', Icons.phone_android_rounded),
  ('salon', 'Salon / beauty', 'సెలూన్ / బ్యూటీ', Icons.content_cut_rounded),
  ('repair', 'Repair / service', 'రిపేర్ / సర్వీస్', Icons.build_rounded),
  ('general', 'Other', 'ఇతర', Icons.more_horiz_rounded),
];

/// Canvas "Kit" (owner 2026-11-29): what the chosen kind gets, shown as ONE white kit card above "Use this". Every kind
/// gets the three free shop tools; a hotel also gets tables + kitchen (the only kind-specific pages today: see `food` in
/// `askodoxSellerPages`). Words only -- nothing is created until the button. (id, en, te, line en, line te)
List<(String, String, String, String, String)> askodoxShopKitItems(String kind) => [
      kind == 'restaurant'
          ? ('bill', 'Bills', 'బిల్లు', 'Table, parcel, delivery', 'టేబుల్, పార్సెల్, డెలివరీ')
          : ('bill', 'Bills', 'బిల్లు', 'In one tap', 'ఒక్క నొక్కుతో'),
      ('dues', 'Baaki reminders', 'బాకీ గుర్తు', 'Before the pay date', 'కట్టాల్సిన రోజు ముందే'),
      ('sound', 'Payment sound', 'పేమెంట్ సౌండ్', 'A voice when money comes', 'డబ్బు రాగానే వాయిస్'),
      if (kind == 'restaurant')
        ('tables', 'Tables & kitchen', 'టేబుల్స్ & కిచెన్', 'Orders go straight to the kitchen', 'ఆర్డర్ నేరుగా కిచెన్‌కి'),
    ];

/// Seller side, first time (owner 2026-11-22): no shop yet -> one card: the shop's name, its state and its kind. The
/// QR / UPI and the payment sound come next as the shop's own pages. Nothing is created until "Start".
class AskodoxShopSetupCard extends ConsumerStatefulWidget {
  const AskodoxShopSetupCard({super.key, required this.onCreated});
  final Future<void> Function(String businessId) onCreated;

  @override
  ConsumerState<AskodoxShopSetupCard> createState() => _AskodoxShopSetupCardState();
}

class _AskodoxShopSetupCardState extends ConsumerState<AskodoxShopSetupCard> {
  final _name = TextEditingController();
  final _kindsKey = GlobalKey();
  Map<String, String> _states = const {};
  String? _state;
  String _kind = 'kirana';
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStates());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadStates() async {
    try {
      final meta = await ref.read(askodoxPosRepositoryProvider).meta();
      final states = {for (final e in askodoxPosMap(meta['states']).entries) e.key: '${e.value}'};
      if (mounted) setState(() => _states = states);
    } catch (_) {
      if (mounted) setState(() => _error = 'states');
    }
  }

  Future<void> _start(bool te) async {
    final name = _name.text.trim();
    if (name.isEmpty || _state == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(askodoxPosRepositoryProvider).createBusiness(
          {'name': name, 'state_code': _state, 'registration_type': 'unregistered', 'template': _kind});
      final id = '${r['id'] ?? ''}';
      if (id.isNotEmpty) await widget.onCreated(id);
    } catch (_) {
      if (mounted) setState(() => _error = 'create');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Change" = back to the kinds (the kit follows the kind).
  void _showKinds() {
    final at = _kindsKey.currentContext;
    if (at != null) unawaited(Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 250)));
  }

  Widget _kitCard(bool te) {
    final kind = askodoxShopKinds.firstWhere((k) => k.$1 == _kind, orElse: () => askodoxShopKinds.last);
    return Container(
      key: const Key('askodoxShopKit'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(kind.$4, color: AskodoxLook.accentText, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(te ? '${kind.$3} కిట్' : askodoxFill('{0} kit', [kind.$2]),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AskodoxLook.accentText)),
          ),
        ]),
        const SizedBox(height: 6),
        for (final (id, en, tel, lineEn, lineTe) in askodoxShopKitItems(_kind))
          Container(
            key: ValueKey('askodoxShopKitItem-$id'),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AskodoxLook.line))),
            child: Row(children: [
              Icon(Icons.check_circle_rounded, size: 20, color: AskodoxLook.accentText),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(te ? tel : askodoxInWords(en), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                  Text(te ? lineTe : askodoxInWords(lineEn), style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                ]),
              ),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final states = _states.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    final ready = _name.text.trim().isNotEmpty && _state != null && !_busy;
    return ListView(key: const Key('askodoxShopSetup'), padding: const EdgeInsets.all(16), children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Row(children: [
          Icon(Icons.storefront_rounded, color: AskodoxLook.accentText, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(askodoxWords(te, 'మీ షాప్ మొదలుపెట్టండి', 'Start your shop'),
                  style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w900, fontSize: 18)),
              const SizedBox(height: 2),
              AskodoxTeach(
                id: 'shop-setup',
                te: te,
                child: Text(
                    askodoxWords(te, 'షాప్ డబ్బు మీ సొంత డబ్బుతో కలవదు. బిల్లులు, బాకీలు, పేమెంట్ సౌండ్ అన్నీ షాప్ పేరు మీద.', 'Shop money never mixes with your own. Bills, dues and the payment sound stay under the shop.'),
                    style: TextStyle(color: AskodoxLook.muted, fontSize: 12.5)),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      // Owner 2026-12-04 (askodox-auto-fill-yes-no): the name alone is enough -- ASKODOX fills the rest, you say yes.
      SizedBox(
        height: 56,
        child: FilledButton.icon(
          key: const Key('askodoxShopSetupAuto'),
          style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
          onPressed: () => context.push('/me/auto-setup'),
          icon: const Icon(Icons.auto_awesome_rounded),
          label: Text(askodoxWords(te, 'పేరు చెప్తే చాలు — మేమే సెట్ చేస్తాం', 'Just say the name — we set it up'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),
      const SizedBox(height: 10),
      Text(askodoxWords(te, 'లేదా మీరే నింపండి:', 'Or fill it yourself:'), style: TextStyle(color: AskodoxLook.muted)),
      const SizedBox(height: 8),
      TextField(
        key: const Key('askodoxShopSetupName'),
        controller: _name,
        maxLength: 80,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
            labelText: askodoxWords(te, 'షాప్ పేరు', 'Shop name'),
            hintText: askodoxWords(te, 'ఉదా: శ్రీ లక్ష్మి కిరాణా', 'e.g. Sri Lakshmi Kirana'),
            border: const OutlineInputBorder()),
      ),
      const SizedBox(height: 6),
      DropdownButtonFormField<String>(
        key: const Key('askodoxShopSetupState'),
        initialValue: _state,
        isExpanded: true,
        decoration: InputDecoration(labelText: askodoxWords(te, 'రాష్ట్రం', 'State'), border: const OutlineInputBorder()),
        items: [for (final e in states) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => setState(() => _state = v),
      ),
      const SizedBox(height: 14),
      Text(askodoxWords(te, 'ఏ రకం షాప్?', 'What kind of shop?'),
          key: _kindsKey, style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (id, en, tel, icon) in askodoxShopKinds)
          ChoiceChip(
            key: ValueKey('askodoxShopKind-$id'),
            selected: _kind == id,
            avatar: Icon(icon, size: 18),
            label: Text(te ? tel : askodoxInWords(en)),
            onSelected: (_) => setState(() => _kind = id),
          ),
      ]),
      const SizedBox(height: 16),
      _kitCard(te),
      const SizedBox(height: 12),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
              _error == 'states'
                  ? (askodoxWords(te, 'రాష్ట్రాల లిస్ట్ రాలేదు. ఇంటర్నెట్ చూసి మళ్ళీ తెరవండి.', 'Could not load the states. Check the internet.'))
                  : (askodoxWords(te, 'షాప్ సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'The shop was not saved. Try again.')),
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      if (!ready && !_busy)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(askodoxWords(te, 'పైన షాప్ పేరు, రాష్ట్రం పెట్టండి.', 'Add the shop name and state above.'),
              key: const Key('askodoxShopSetupMissing'), style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
        ),
      Row(children: [
        Expanded(
          flex: 3,
          child: FilledButton.icon(
            key: const Key('askodoxShopSetupStart'),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent,
                foregroundColor: AskodoxLook.onAccent,
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            onPressed: ready ? () => _start(te) : null,
            icon: _busy
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AskodoxLook.onAccent))
                : const Icon(Icons.check_rounded),
            label: Text(askodoxWords(te, 'ఇది వాడతాను', 'Use this')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: OutlinedButton(
            key: const Key('askodoxShopSetupChange'),
            style: OutlinedButton.styleFrom(
                foregroundColor: AskodoxLook.text,
                minimumSize: const Size.fromHeight(56),
                side: BorderSide(color: AskodoxLook.line, width: 1.5),
                backgroundColor: AskodoxLook.sheet,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            onPressed: _busy ? null : _showKinds,
            child: Text(askodoxWords(te, 'మార్చు', 'Change')),
          ),
        ),
      ]),
      const SizedBox(height: 10),
      Text(
          askodoxWords(te, 'తర్వాత: మీ QR / UPI పెట్టండి, పేమెంట్ సౌండ్ ఆన్ చేయండి — రెండూ షాప్ పేజీల్లోనే ఉంటాయి. ASKODOX మీ డబ్బు ఎప్పుడూ పట్టుకోదు.', 'Next: add your QR / UPI and turn on the payment sound -- both are in the shop pages. ASKODOX never holds your money.'),
          style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
    ]);
  }
}
