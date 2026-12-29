import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../../location/application/location_controller.dart';
import '../../pos/data/pos_repository.dart';
import '../domain/service_logic.dart';
import 'service_shop_card.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import '../../steps/presentation/step_kit.dart' show AskodoxStepEmpty;

const _device = MethodChannel('com.askodox.app/device');

/// `/services/shop` -- the shop's recharge / bill requests (owner 2026-12-04). Polls every 10 s while open; a NEW
/// request is also SPOKEN ("రీఛార్జ్ రిక్వెస్ట్ — Jio 299"); the push brings the shop here when the app is closed.
/// Below the requests: today's count, ESTIMATED commission, the recharge-app wallet balance the shop types + its
/// low-balance level, and the shop's own settings (UPI, which recharge app, services, location, open / pause).
class AskodoxServiceShopScreen extends ConsumerStatefulWidget {
  const AskodoxServiceShopScreen({super.key});

  @override
  ConsumerState<AskodoxServiceShopScreen> createState() => _ServiceShopState();
}

class _ServiceShopState extends ConsumerState<AskodoxServiceShopScreen> {
  Map<String, Object?>? _data;
  final Map<String, Map<String, Object?>> _summaries = {};
  final Set<String> _spoken = {};
  AskodoxWhileInFront? _timer;
  String _error = '';

  bool get te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
    _timer = AskodoxWhileInFront(const Duration(seconds: 10), _load, page: this)..start();
  }

  @override
  void dispose() {
    _timer?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final data = await repo.serviceShopInbox(te: te);
      final shops = (data['shops'] as List? ?? const []).whereType<Map>();
      for (final s in shops) {
        try {
          _summaries['${s['id']}'] = await repo.serviceShopSummary('${s['id']}');
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = '';
      });
      for (final r in (data['requests'] as List? ?? const []).whereType<Map>()) {
        if (r['state'] == 'offered' && _spoken.add('${r['id']}')) {
          unawaited(_speak('${askodoxWords(te, 'రీఛార్జ్ రిక్వెస్ట్', 'Recharge request')} — ${r['operator_label']} '
              '${((r['amount_paise'] as num? ?? 0) ~/ 100)}'));
        }
      }
    } catch (_) {
      if (mounted) setState(() => _error = askodoxWords(te, 'లోడ్ కాలేదు', 'Could not load'));
    }
  }

  Future<void> _speak(String text) async {
    try {
      await _device.invokeMethod<bool>('speakReply', {'text': text, 'languageCode': te ? 'te' : 'en'});
    } catch (_) {}
  }

  Future<void> _openApp(Map<String, Object?> app) async {
    final package = '${app['package'] ?? ''}';
    var opened = false;
    if (package.isNotEmpty) {
      try {
        opened = await _device.invokeMethod<bool>('openPackage', {'package': package}) ?? false;
      } catch (_) {
        opened = false;
      }
      if (!opened) {
        await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$package'),
            mode: LaunchMode.externalApplication);
      }
    }
  }

  Future<void> _settings(Map<String, Object?> shop) async {
    final upi = TextEditingController(text: '${shop['upi_vpa'] ?? ''}');
    final wallet = TextEditingController(text: '${((shop['wallet_paise'] as num? ?? 0) ~/ 100)}');
    final low = TextEditingController(text: '${((shop['low_alert_paise'] as num? ?? 0) ~/ 100)}');
    var app = '${shop['recharge_app'] ?? 'other'}';
    final apps = <String, String>{
      for (final e in ((shop['apps'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
    };
    final savedWallets = (shop['wallets'] as Map?) ?? const {};
    final appWallets = <String, TextEditingController>{
      for (final op in askodoxDirectRechargeApps.values)
        op.$2: TextEditingController(text: '${((savedWallets[op.$2] as num? ?? 0) ~/ 100)}'),
    };
    var open = shop['status'] == 'active';
    var here = false;
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${shop['name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            SwitchListTile(
              key: const Key('askodoxServiceShopOpen'),
              value: open,
              onChanged: (v) => set(() => open = v),
              title: Text(askodoxWords(te, 'రిక్వెస్ట్‌లు తీసుకుంటాను', 'Taking requests')),
            ),
            TextField(controller: upi, decoration: InputDecoration(labelText: askodoxWords(te, 'మీ UPI ID', 'Your UPI ID'))),
            DropdownButtonFormField<String>(isExpanded: true, 
              initialValue: app,
              decoration: InputDecoration(labelText: askodoxWords(te, 'రీఛార్జ్ యాప్', 'Recharge app')),
              items: const [
                DropdownMenuItem(value: 'biznext', child: Text('Biznext retailer')),
                DropdownMenuItem(value: 'jiopos_lite', child: Text('JioPOS Lite')),
                DropdownMenuItem(value: 'airtel_retailer', child: Text('Airtel Mitra')),
                DropdownMenuItem(value: 'vi_smart_connect', child: Text('Vi Smart Connect')),
                DropdownMenuItem(value: 'other', child: Text('Other')),
              ],
              onChanged: (v) => set(() => app = v ?? app),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(askodoxWords(te, 'ఆపరేటర్ సొంత యాప్ (ఎక్కువ కమిషన్)', "Operator's own app (more commission)"),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final op in askodoxDirectRechargeApps.entries)
              DropdownButtonFormField<String>(isExpanded: true, 
                key: Key('askodoxServiceOpApp-${op.key}'),
                initialValue: apps[op.key] == op.value.$2 ? op.value.$2 : '',
                decoration: InputDecoration(labelText: op.value.$1),
                items: [
                  DropdownMenuItem(value: '', child: Text(askodoxWords(te, 'పై యాప్‌నే వాడు', 'Use the app above'))),
                  DropdownMenuItem(value: op.value.$2, child: Text(op.value.$3)),
                ],
                onChanged: (v) => set(() => apps[op.key] = v ?? ''),
              ),
            TextField(
              controller: wallet,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: askodoxWords(te, 'పై యాప్ వాలెట్ బ్యాలెన్స్ ₹', 'Wallet balance of the app above ₹')),
            ),
            for (final key in {...apps.values}.where((k) => k.isNotEmpty && k != app && appWallets.containsKey(k)))
              TextField(
                key: Key('askodoxServiceAppWallet-$key'),
                controller: appWallets[key],
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    labelText: '${askodoxDirectRechargeApps.values.firstWhere((o) => o.$2 == key).$3} '
                        '${askodoxWords(te, 'వాలెట్ బ్యాలెన్స్ ₹', 'wallet balance ₹')}'),
              ),
            TextField(
              controller: low,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: askodoxWords(te, 'దీని కంటే తగ్గితే చెప్పు ₹', 'Alert me below ₹')),
            ),
            CheckboxListTile(
              value: here,
              onChanged: (v) => set(() => here = v ?? false),
              title: Text(askodoxWords(te, 'నా ప్రస్తుత స్థలమే షాప్ స్థలం', 'My current place is the shop')),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
          ]),
        ),
      ),
    );
    if (save != true) return;
    final place = ref.read(locationControllerProvider);
    try {
      await ref.read(askodoxPosRepositoryProvider).serviceShopSettings('${shop['id']}', {
        'upi_vpa': upi.text.trim(),
        'recharge_app': app,
        'apps': apps,
        'open': open,
        'wallet_paise': (int.tryParse(wallet.text.trim()) ?? 0) * 100,
        'wallets': {
          app: (int.tryParse(wallet.text.trim()) ?? 0) * 100,
          for (final key in {...apps.values}.where((k) => k.isNotEmpty && k != app && appWallets.containsKey(k)))
            key: (int.tryParse(appWallets[key]!.text.trim()) ?? 0) * 100,
        },
        'low_alert_paise': (int.tryParse(low.text.trim()) ?? 0) * 100,
        if (here && place.hasPlace) 'lat': place.centre.latitude,
        if (here && place.hasPlace) 'lon': place.centre.longitude,
      });
    } catch (_) {
      if (mounted) setState(() => _error = askodoxWords(te, 'సేవ్ కాలేదు', 'Not saved'));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final requests = (_data?['requests'] as List? ?? const []).whereType<Map>().toList();
    final shops = (_data?['shops'] as List? ?? const []).whereType<Map>().toList();
    final teams = (_data?['teams'] as List? ?? const []).whereType<Map>().toList();
    final onDuty = teams.any((t) => t['on_duty'] == true);
    final repo = ref.read(askodoxPosRepositoryProvider);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'రీఛార్జ్ రిక్వెస్ట్‌లు', 'Recharge requests'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error.isNotEmpty) Text(_error, style: TextStyle(color: AskodoxLook.warnStrong)),
          // Owner 2026-12-04: our own staff do the recharges; each one says when they are working.
          if (teams.isNotEmpty)
            Card(
              child: SwitchListTile(
                key: const Key('askodoxServiceDuty'),
                value: onDuty,
                title: Text(askodoxWords(te, 'ఇప్పుడు రీఛార్జ్ పని చేస్తున్నాను', 'I am doing recharges now')),
                subtitle: Text('${teams.map((t) => t['shop']).join(', ')} · '
                    '${askodoxWords(te, 'ఆన్‌లో ఉంటేనే రిక్వెస్ట్‌లు వస్తాయి', 'requests come only while this is on')}'),
                onChanged: (v) async {
                  try {
                    await repo.serviceSetDuty(v);
                  } catch (_) {}
                  await _load();
                },
              ),
            ),
          // Tester advice 33 (2026-12-14): no empty dead end -- say what the page is and give the way back.
          if (_data != null && shops.isEmpty && teams.isEmpty)
            Card(
              key: const Key('askodoxServiceNoShop'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(askodoxWords(te, 'ఈ పేజీ రీఛార్జ్ / బిల్ షాపుల కోసం', 'This page is for recharge / bill shops'),
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(askodoxWords(te, 'కస్టమర్లు ASKODOX లో అడిగే మొబైల్ రీఛార్జ్, కరెంట్ బిల్ లాంటి పనులు ఇక్కడ షాప్‌కి వస్తాయి. '
                          'మీకు అలాంటి షాప్ లేదు, కాబట్టి ఇక్కడ మీకు చేయాల్సింది ఏమీ లేదు.', 'Mobile recharges and bill payments that customers ask for in ASKODOX come to the shop here. '
                          'You do not run such a shop, so there is nothing to do here.')),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('askodoxServiceNoShopHome'),
                    onPressed: () => context.go('/'),
                    child: Text(askodoxWords(te, 'హోమ్‌కి వెళ్ళు', 'Go to Home')),
                  ),
                ]),
              ),
            ),
          if (_data != null && shops.isNotEmpty && requests.isEmpty)
            AskodoxStepEmpty(
              icon: Icons.phone_android_rounded,
              title: askodoxWords(te, 'ఇప్పుడు రిక్వెస్ట్‌లు లేవు.', 'No requests right now.'),
              why: askodoxWords(te, 'దగ్గర్లో ఎవరైనా రీఛార్జ్ లేదా బిల్లు అడిగితే ఇక్కడ వస్తుంది, ఫోన్ చెబుతుంది. షాప్ ఆన్‌లో ఉంచండి.',
                  'When somebody near asks for a recharge or a bill it comes here and the phone tells you. Keep the shop on.'),
            ),
          for (final r in requests)
            AskodoxServiceShopCard(
              request: Map<String, Object?>.from(r),
              te: te,
              onOpenApp: _openApp,
              onAction: (action, data) async {
                try {
                  await repo.serviceShopAction('${r['id']}', action,
                      txnId: '${data['txn_id'] ?? ''}',
                      refunded: data['refunded'] == true,
                      image: '${data['image'] ?? ''}',
                      te: te);
                } catch (_) {
                  if (mounted) setState(() => _error = askodoxWords(te, 'కుదరలేదు', 'Could not do that'));
                }
                await _load();
              },
            ),
          for (final s in shops) ...[
            _shopSummary(Map<String, Object?>.from(s)),
            _team(Map<String, Object?>.from(s)),
          ],
        ]),
      ),
    );
  }

  /// The owner's own staff for this shop: who is on duty / busy / done today, add by phone, remove.
  Widget _team(Map<String, Object?> shop) {
    final workers = (shop['workers'] as List? ?? const []).whereType<Map>().toList();
    final repo = ref.read(askodoxPosRepositoryProvider);
    return Card(
      key: ValueKey('askodoxServiceTeam-${shop['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'మా స్టాఫ్ (రీఛార్జ్ చేసేవాళ్ళు)', 'Our staff (who do the recharges)'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(
              askodoxWords(te, 'డబ్బు ఎప్పుడూ ఈ షాప్ UPI కే. పని మాత్రం ఖాళీగా ఉన్న స్టాఫ్‌కి వెళ్తుంది; ఎవరూ తీసుకోకపోతే మీకు చెబుతుంది.', 'The money always comes to this shop\'s UPI. The work goes to free staff; if nobody takes it, you are told.'),
              style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
          for (final w in workers)
            ListTile(
              key: ValueKey('askodoxServiceWorker-${w['id']}'),
              dense: true,
              title: Text('${w['name']} · ${w['phone_masked']}'),
              subtitle: Text(w['joined'] != true
                  ? (askodoxWords(te, 'ఇంకా ASKODOX లో సైన్ ఇన్ కాలేదు', 'Not signed in to ASKODOX yet'))
                  : [
                      w['on_duty'] == true ? (askodoxWords(te, 'పనిలో ఉన్నారు', 'On duty')) : (askodoxWords(te, 'పనిలో లేరు', 'Off duty')),
                      if (w['busy'] == true) askodoxWords(te, 'ఇప్పుడు ఒకటి చేస్తున్నారు', 'busy with one job'),
                      '${te ? 'ఈ రోజు' : askodoxWordsFor('today')} ${w['done_today']}',
                    ].join(' · ')),
              trailing: IconButton(
                tooltip: askodoxWords(te, 'తీసేయి', 'Remove'),
                icon: const Icon(Icons.person_remove_outlined),
                onPressed: () async {
                  try {
                    await repo.serviceRemoveWorker('${shop['id']}', '${w['id']}');
                  } catch (_) {}
                  await _load();
                },
              ),
            ),
          TextButton.icon(
            key: const Key('askodoxServiceAddWorker'),
            icon: const Icon(Icons.person_add_alt_1_outlined),
            label: Text(askodoxWords(te, 'స్టాఫ్‌ని చేర్చు', 'Add staff')),
            onPressed: () => unawaited(_addWorker('${shop['id']}')),
          ),
        ]),
      ),
    );
  }

  Future<void> _addWorker(String shopId) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(askodoxWords(te, 'స్టాఫ్‌ని చేర్చు', 'Add staff')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'))),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: askodoxWords(te, 'మొబైల్ నంబర్', 'Mobile number')),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(askodoxWords(te, 'చేర్చు', 'Add'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(askodoxPosRepositoryProvider).serviceAddWorker(shopId, name.text.trim(), phone.text.trim());
    } catch (_) {
      if (mounted) setState(() => _error = askodoxWords(te, 'చేర్చలేకపోయాను — పేరు, 10 అంకెల నంబర్ చూడండి', 'Not added -- check name and number'));
    }
    await _load();
  }

  Widget _shopSummary(Map<String, Object?> shop) {
    final sum = _summaries['${shop['id']}'] ?? const {};
    String rs(Object? paise) => '₹${((paise as num? ?? 0) / 100).toStringAsFixed(0)}';
    return Card(
      key: ValueKey('askodoxServiceShopSummary-${shop['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${shop['name']}', style: const TextStyle(fontWeight: FontWeight.w800))),
            IconButton(tooltip: askodoxIconTip(Icons.settings), icon: const Icon(Icons.settings), onPressed: () => unawaited(_settings(shop))),
          ]),
          if (shop['effect'] != 'active')
            Text(askodoxWords(te, 'స్ట్రైక్స్ వల్ల రీఛార్జ్ సర్వీస్ ఆగింది. ASKODOX తో మాట్లాడండి', 'Paused after warnings -- contact ASKODOX'),
                style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w700)),
          if ('${shop['upi_vpa'] ?? ''}'.isEmpty)
            Text(askodoxWords(te, 'UPI ID పెట్టేవరకు రిక్వెస్ట్‌లు రావు', 'No requests until your UPI ID is set'),
                style: TextStyle(color: AskodoxLook.warnText)),
          if (shop['has_location'] != true)
            Text(askodoxWords(te, 'షాప్ స్థలం పెట్టండి (⚙️) — దగ్గర్లో వాళ్ళకి మీరు కనిపిస్తారు', 'Set the shop place (⚙️) to be found nearby'),
                style: TextStyle(color: AskodoxLook.warnText)),
          const SizedBox(height: 6),
          Text('${askodoxWords(te, 'ఈ రోజు', 'Today')}: ${sum['count'] ?? 0} · ${rs(sum['amount_paise'])}'),
          Text('${askodoxWords(te, 'కమిషన్ (అంచనా)', 'Commission (estimate)')}: ${rs(sum['commission_paise'])}',
              style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
          if (sum['wallets'] is List && (sum['wallets'] as List).length > 1)
            for (final w in (sum['wallets'] as List).whereType<Map>())
              Text('${w['label']} wallet: ${rs(w['paise'])}'
                  '${w['low'] == true ? (askodoxWords(te, ' · టాప్-అప్ చేయండి', ' · top up')) : ''}',
                  style: TextStyle(color: w['low'] == true ? AskodoxLook.warnStrong : AskodoxLook.text))
          else
            Text('${askodoxWords(te, 'యాప్ వాలెట్', 'App wallet')}: ${rs(sum['wallet_paise'])}'
                '${sum['low'] == true ? (askodoxWords(te, ' · టాప్-అప్ చేయండి', ' · top up')) : ''}',
                style: TextStyle(color: sum['low'] == true ? AskodoxLook.warnStrong : AskodoxLook.text)),
        ]),
      ),
    );
  }
}
