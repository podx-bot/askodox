import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

bool _te(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

String _errorText(Object error, bool te) => askodoxWords(te, 'ఇప్పుడు సాధ్యం కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not load right now. Try again.');

/// One shop: its name, what it does, how many people follow it, and Follow / Unfollow.
/// Shop owners see "your shop" and no follow button; everyone else sees the same follow control.
class AskodoxShopFollowScreen extends ConsumerStatefulWidget {
  const AskodoxShopFollowScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopFollowScreen> createState() => _AskodoxShopFollowScreenState();
}

class _AskodoxShopFollowScreenState extends ConsumerState<AskodoxShopFollowScreen> {
  AskodoxJson? _shop;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shop = await ref.read(askodoxPosRepositoryProvider).shopState(widget.businessId);
      if (mounted) setState(() => _shop = shop);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// Follow / not any more: seen at once, saved behind; back again with a word when it was not saved.
  late final _now = AskodoxShownAtOnce<bool>(() {
    if (mounted) setState(() {});
  });

  bool _following(AskodoxJson shop) => _now.of('follow') ?? shop['following'] == true;
  int _followers(AskodoxJson shop) =>
      askodoxPosInt(shop['followers']) + (_following(shop) ? 1 : 0) - (shop['following'] == true ? 1 : 0);

  void _toggle() {
    final shop = _shop;
    if (shop == null) return;
    final repo = ref.read(askodoxPosRepositoryProvider);
    final on = !_following(shop);
    _error = null;
    unawaited(_now.tap('follow', on, () async {
      _shop = on ? await repo.followShop(widget.businessId) : await repo.unfollowShop(widget.businessId);
    }, refused: (e) {
      if (mounted) setState(() => _error = e);
    }));
  }

  /// "Meat & fish · Chicken" in the reader's language (from the server's labels).
  String _categoryText(AskodoxJson profile, bool te) {
    final labels = askodoxPosMap(profile['labels']);
    String pick(String key) => '${askodoxPosMap(labels[key])[te ? 'te' : 'en'] ?? ''}';
    return [pick('category'), pick('subcategory')].where((x) => x.isNotEmpty).join(' · ');
  }

  /// The shop's own details (the owner's words), shown before anything else.
  List<Widget> _details(AskodoxJson shop, bool te) {
    final profile = askodoxPosMap(shop['profile']);
    final fields = askodoxPosMap(profile['fields']);
    String v(String key) => '${fields[key] ?? ''}';
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('$label: $value'),
        );
    return [
      if (profile['status'] == 'verified')
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(askodoxWords(te, '✓ ASKODOX సరిచూసింది', '✓ Verified by ASKODOX')),
        ),
      if (_categoryText(profile, te).isNotEmpty) line(askodoxWords(te, 'ఏం దొరుకుతుంది', 'What they offer'), _categoryText(profile, te)),
      if (v('description').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(v('description'))),
      if (v('hours').isNotEmpty) line(askodoxWords(te, 'సమయం', 'Hours'), v('hours')),
      if (v('landmark').isNotEmpty) line(askodoxWords(te, 'గుర్తు', 'Landmark'), v('landmark')),
      if (v('offers').isNotEmpty) line(askodoxWords(te, 'ఆఫర్లు', 'Offers'), v('offers')),
      if (v('delivery').isNotEmpty) line(askodoxWords(te, 'డెలివరీ', 'Delivery'), v('delivery')),
      if (v('whatsapp').isNotEmpty) line('WhatsApp', v('whatsapp')),
      if (v('website').isNotEmpty) line(askodoxWords(te, 'వెబ్‌సైట్', 'Website'), v('website')),
      if (v('facebook').isNotEmpty) line('Facebook', v('facebook')),
      if (v('instagram').isNotEmpty) line('Instagram', v('instagram')),
      if (v('youtube').isNotEmpty) line('YouTube', v('youtube')),
      if (v('extra').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(v('extra'))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    final shop = _shop;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షాప్', 'Shop'))),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: shop == null
            ? (_error != null
                ? Text(_errorText(_error!, te))
                : const AskodoxPageLoading())
            : ListView(
                children: [
                  Text('${shop['name']}', style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  if ('${shop['address'] ?? ''}'.isNotEmpty) Text('${shop['address']}'),
                  ..._details(shop, te),
                  const SizedBox(height: 12),
                  Text(te
                      ? '${_followers(shop)} మంది ఫాలో చేస్తున్నారు'
                      : askodoxFill('{0} followers', [_followers(shop)])),
                  const SizedBox(height: 16),
                  if (shop['is_owner'] == true) ...[
                    Text(askodoxWords(te, 'ఇది మీ షాప్.', 'This is your shop.')),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () => context.push('/shops/${widget.businessId}/post'),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(askodoxWords(te, 'ఈ రోజు పోస్ట్ చేయండి', "Post today's picture")),
                    ),
                  ] else ...[
                    FilledButton(
                      onPressed: _toggle,
                      child: Text(_following(shop)
                          ? (askodoxWords(te, 'ఫాలో వద్దు', 'Unfollow'))
                          : (askodoxWords(te, 'ఫాలో చేయండి', 'Follow'))),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_errorText(_error!, te)),
                  ],
                ],
              ),
      ),
    );
  }
}

/// The shops this person follows. Tap one to open it.
class AskodoxFollowingShopsScreen extends ConsumerStatefulWidget {
  const AskodoxFollowingShopsScreen({super.key});

  @override
  ConsumerState<AskodoxFollowingShopsScreen> createState() => _AskodoxFollowingShopsScreenState();
}

class _AskodoxFollowingShopsScreenState extends ConsumerState<AskodoxFollowingShopsScreen> {
  late final Future<List<AskodoxJson>> _follows = ref.read(askodoxPosRepositoryProvider).myFollows();

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'నేను ఫాలో చేస్తున్న షాప్‌లు', 'Shops I follow')),
        actions: [
          IconButton(
            tooltip: askodoxWords(te, 'షాప్ అప్‌డేట్స్', 'Shop updates'),
            icon: const Icon(Icons.dynamic_feed_outlined),
            onPressed: () => context.push('/me/shop-feed'),
          ),
        ],
      ),
      body: FutureBuilder<List<AskodoxJson>>(
        future: _follows,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const AskodoxPageLoading();
          }
          if (snapshot.hasError) return Center(child: Text(_errorText(snapshot.error!, te)));
          final shops = snapshot.data ?? const <AskodoxJson>[];
          if (shops.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(askodoxWords(te, 'ఇంకా ఏ షాప్‌ను ఫాలో చేయలేదు. షాప్ పేజీలో ఫాలో నొక్కండి.', 'You do not follow any shop yet. Open a shop and tap Follow.')),
              ),
            );
          }
          return ListView.separated(
            itemCount: shops.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final shop = shops[index];
              return ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text('${shop['name']}'),
                subtitle: Text('${shop['address'] ?? ''}'),
                onTap: () => context.push('/shops/${shop['business_id']}'),
              );
            },
          );
        },
      ),
    );
  }
}
