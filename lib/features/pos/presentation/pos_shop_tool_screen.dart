import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../agents/agent_picker.dart' show askodoxShowNewShop;
import '../../money_home/money_home_pages.dart' show askodoxSellerPageAddress;
import '../../money_home/money_home_store.dart' show askodoxMoneyShopProvider;
import '../data/pos_repository.dart';
import '../domain/shop_page_names.dart';
import 'pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Shop tool -> its page inside the shop (`<id>` is filled in) + the page's ONE name (`shop_page_names.dart`). Owner
/// 2026-11-19: a shop person opens ANY shop tool by talking ("counter bill", "my AI agents", "stock") or from a pin,
/// without first finding the shop dashboard.
final askodoxShopTools = <String, (String, String, String)>{
  for (final e in askodoxShopToolPages.entries)
    e.key: (e.value, askodoxShopPageNames[e.value]!.$1, askodoxShopPageNames[e.value]!.$2),
};

String askodoxShopToolRoute(String tool, String businessId, [String query = '']) =>
    (tool.startsWith('s.') ? askodoxSellerPageAddress(businessId, tool) : askodoxShopTools[tool]?.$1 ?? '/pos/<id>').replaceFirst('<id>', businessId) + (query.isEmpty ? '' : '?$query');

/// `/my-shop/<tool>`: one shop -> straight to the tool; several -> choose the shop; none -> add a shop first.
class AskodoxShopToolScreen extends ConsumerStatefulWidget {
  const AskodoxShopToolScreen({super.key, required this.tool, this.query = '', this.page});
  final String tool;

  /// A page that is not a named shop tool (owner 2026-12-04: `/catalog-video` -> `/desk/<id>/menu?video=1`).
  final String? page;

  /// Passed on to the tool's page (e.g. `say=` spoken items for a new bill).
  final String query;

  @override
  ConsumerState<AskodoxShopToolScreen> createState() => _AskodoxShopToolScreenState();
}

class _AskodoxShopToolScreenState extends ConsumerState<AskodoxShopToolScreen> {
  late final Future<List<AskodoxJson>> _shops = ref.read(askodoxPosRepositoryProvider).businesses();
  bool _jumped = false;

  String _route(String id) => widget.page == null
      ? askodoxShopToolRoute(widget.tool, id, widget.query)
      : widget.page!.replaceFirst('<id>', id) + (widget.query.isEmpty ? '' : '?${widget.query}');

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final names = askodoxShopTools[widget.tool];
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(names == null ? (askodoxWords(te, 'నా షాప్', 'My shop')) : (te ? names.$3 : askodoxInWords(names.$2)))),
      body: FutureBuilder<List<AskodoxJson>>(
        future: _shops,
        builder: (context, snap) {
          if (snap.hasError) return AskodoxPosError(error: snap.error!);
          if (!snap.hasData) return const AskodoxPageLoading();
          final shops = snap.data!;
          // Several shops: the one the person works in now, never the same question each time (phone test 2026-12-24).
          final chosen = ref.watch(askodoxMoneyShopProvider);
          final straight = shops.length == 1
              ? '${shops.first['id']}'
              : (shops.any((s) => '${s['id']}' == chosen) ? chosen : null);
          if (straight != null && !_jumped) {
            _jumped = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) context.replace(_route(straight));
            });
            return const AskodoxPageLoading();
          }
          if (shops.isEmpty && widget.tool == 'catalog-video') return const AskodoxShopFromVideoStart();
          if (shops.isEmpty) {
            return ListView(padding: const EdgeInsets.all(16), children: [
              Text(askodoxWords(te, 'ఇది షాప్ ఉన్నవారి టూల్. ముందు మీ షాప్‌ని చేర్చండి.', 'This is a shop tool. Add your shop first.')),
              const SizedBox(height: 12),
              FilledButton(
                  key: const Key('askodoxShopToolCreate'),
                  onPressed: () => context.replace('/pos'),
                  child: Text(askodoxWords(te, 'షాప్ చేర్చండి', 'Add my shop'))),
            ]);
          }
          return ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(askodoxWords(te, 'ఏ షాప్?', 'Which shop?'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            for (final s in shops)
              ListTile(
                key: ValueKey('askodoxShopToolShop-${s['id']}'),
                leading: const Icon(Icons.storefront_outlined),
                title: Text('${s['name']}'),
                subtitle: Text('${s['my_role'] ?? ''}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  _jumped = true;
                  unawaited(ref.read(askodoxMoneyShopProvider.notifier).choose('${s['id']}'));
                  context.replace(_route('${s['id']}'));
                },
              ),
          ]);
        },
      ),
    );
  }
}


/// Owner 2026-12-04: a NEW user signs in, sends a shop video in the chat and says "sell all these" -- there is no shop
/// yet. One card, already filled (name "My shop", the State guessed from the app language), one yes: the shop is made
/// and the video is read straight away. The real shop name / phone / area from the video are offered after the save.
class AskodoxShopFromVideoStart extends ConsumerStatefulWidget {
  const AskodoxShopFromVideoStart({super.key});

  @override
  ConsumerState<AskodoxShopFromVideoStart> createState() => _ShopFromVideoState();
}

class _ShopFromVideoState extends ConsumerState<AskodoxShopFromVideoStart> {
  final _name = TextEditingController();
  Map<String, String> _states = const {};
  String? _state;
  bool _busy = false;
  String _note = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _name.text = askodoxPosTe(context) ? 'నా షాప్' : 'My shop';
      _loadStates();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadStates() async {
    try {
      final meta = await ref.read(askodoxPosRepositoryProvider).meta();
      if (!mounted) return;
      final states = {for (final e in askodoxPosMap(meta['states']).entries) e.key: '${e.value}'};
      final te = askodoxPosTe(context);
      setState(() {
        _states = states;
        // A guess the person can change: Telugu app -> Andhra Pradesh.
        _state = te && states.containsKey('37') ? '37' : null;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    }
  }

  Future<void> _start() async {
    final te = askodoxPosTe(context);
    setState(() {
      _busy = true;
      _note = '';
    });
    try {
      final shop = await ref.read(askodoxPosRepositoryProvider).createBusiness({
        'name': _name.text.trim(),
        'template': 'general',
        'registration_type': 'unregistered',
        'state_code': _state,
      });
      if (!mounted) return;
      unawaited(askodoxShowNewShop(ref, '${shop['id'] ?? ''}'));
      context.replace('/desk/${shop['id']}/menu?video=1');
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return ListView(key: const Key('askodoxShopFromVideo'), padding: const EdgeInsets.all(16), children: [
      Text(askodoxWords(te, 'మీ వీడియోలోని ఐటమ్స్ అమ్మడానికి ముందు మీ షాప్ తయారు చేస్తాను. ఇలా సరేనా?', 'I will make your shop first, then list every item from your video. Is this right?'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      TextField(
        key: const Key('askodoxShopFromVideoName'),
        controller: _name,
        maxLength: 80,
        decoration: InputDecoration(labelText: askodoxWords(te, 'షాప్ పేరు (వీడియోలో ఉంటే తర్వాత అదే పెడతాను)', 'Shop name (the one in your video can replace it later)')),
        onChanged: (_) => setState(() {}),
      ),
      DropdownButtonFormField<String>(
        key: const Key('askodoxShopFromVideoState'),
        isExpanded: true,
        initialValue: _state,
        decoration: InputDecoration(labelText: askodoxWords(te, 'రాష్ట్రం', 'State')),
        items: [for (final e in _states.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => setState(() => _state = v),
      ),
      const SizedBox(height: 14),
      FilledButton(
        key: const Key('askodoxShopFromVideoYes'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        onPressed: _busy || _name.text.trim().isEmpty || _state == null ? null : _start,
        child: Text(askodoxWords(te, 'అవును, షాప్ తయారు చేసి వీడియో చదువు', 'Yes, make my shop and read the video')),
      ),
      if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_note)),
    ]);
  }
}
