import '../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/flags/askodox_release_phase.dart';
import '../../shared/widgets/header_menu.dart' show askodoxCareOpening;
import '../business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../pos/data/pos_repository.dart';
import '../../core/i18n/app_words.dart';

/// ONE TOUCH (owner 2026-11-25, design "ASKODOX ఒక్క టచ్ — కొను · అమ్ము"): the everyday jobs of each side on one strip
/// at the top of the కొను / అమ్ము page. A tap does the job or opens the ONE screen that finishes it; money always ends
/// on a confirm screen (reorder -> the order desk's total + Send), never paid by the strip itself.

// ------------------------------------------------------------------------------------------------ pure rules

/// Stages after which an order counts as finished (the person got it).
const askodoxFinishedOrderStages = {'served', 'handed', 'delivered', 'done'};

/// "Again the same" (మళ్ళీ అదే): the person's latest finished order, as the order-desk link that opens it with the same
/// items already in the cart (the desk asks only the last question and shows the total + Send). Dine-in comes back as
/// takeaway (no table now). Items the shop marked unavailable are left out; nothing left = null.
({String route, String shop, int items, int estimatePaise})? askodoxReorderOf(List<AskodoxJson> orders) {
  for (final o in orders) {
    if (!askodoxFinishedOrderStages.contains('${o['stage']}')) continue;
    final shop = '${o['business_id'] ?? ''}';
    if (shop.isEmpty) continue;
    final lines = <String>[];
    var estimate = 0;
    for (final i in (o['items'] as List? ?? const [])) {
      if (i is! Map || '${i['status']}' == 'unavailable') continue;
      final id = '${i['product_id'] ?? ''}';
      final qty = (i['qty'] as num?)?.toDouble() ?? 0;
      if (id.isEmpty || qty <= 0) continue;
      lines.add('$id:${qty == qty.roundToDouble() ? qty.toInt() : qty}');
      estimate += (((i['price_paise'] as num?) ?? 0) * qty).round();
    }
    if (lines.isEmpty) return null;
    final kind = '${o['kind']}' == 'delivery' ? 'delivery' : 'takeaway';
    final route = '/order-desk?code=${Uri.encodeQueryComponent(shop)}&kind=$kind'
        '&cart=${Uri.encodeQueryComponent(lines.join(','))}';
    return (route: route, shop: '${o['business_name'] ?? ''}', items: lines.length, estimatePaise: estimate);
  }
  return null;
}

/// What "today's count" says aloud (Seller): sales, dues, new orders -- short, numbers first.
String askodoxTodaySpoken(AskodoxJson hub, bool te) {
  int n(String key, String field) {
    final m = hub[key];
    return m is Map ? ((m[field] as num?)?.toInt() ?? 0) : 0;
  }

  String rupees(int paise) => '${(paise / 100).round()}'; // whole rupees: the voice never says ".00"
  final sales = n('sales', 'paise'), dues = n('dues', 'paise'), fresh = n('orders', 'new');
  final out = <String>[
    if (askodoxHubShows(hub, 'sales')) te ? 'ఈ రోజు అమ్మకం ${rupees(sales)} రూపాయలు.' : askodoxFill("Today's sales {0} rupees.", [rupees(sales)]),
    if (dues > 0) te ? 'బాకీ ${rupees(dues)} రూపాయలు.' : askodoxFill('Dues {0} rupees.', [rupees(dues)]),
    if (fresh > 0) te ? 'కొత్త ఆర్డర్లు $fresh.' : askodoxFill('{0} new orders.', [fresh]),
  ];
  return out.join(' ');
}

/// The next shop status for the one-touch switch: open <-> paused ("short break"); a closed shop opens.
String askodoxNextShopStatus(String status) => status == 'open' || status.isEmpty ? 'paused' : 'open';

// ------------------------------------------------------------------------------------------------ the strip

class _Touch {
  const _Touch(this.id, this.label, this.icon, this.color, this.onTap, {this.on});
  final String id;
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  /// A switch chip: true = green ON, false = grey OFF (null = a plain chip).
  final bool? on;
}

Widget _strip(List<_Touch> touches) => SizedBox(
      height: 60, // 48 px chips (finger size, Screen Auditor 2026-12-05) + 12 px air
      child: ListView.separated(
        key: const Key('askodoxOneTouch'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        itemCount: touches.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final t = touches[i];
          final switchOn = t.on;
          final bg = switchOn == null ? AskodoxLook.sheet : (switchOn ? AskodoxLook.adapt(const Color(0xFF2B8262)) : AskodoxLook.adapt(const Color(0xFFEBD9BF)));
          final fg = switchOn == true ? AskodoxLook.sheet : AskodoxLook.adapt(const Color(0xFF2B1A0B));
          return Material(
            color: bg,
            elevation: switchOn == null ? 1 : 0,
            shadowColor: const Color(0x22000000),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              key: ValueKey(t.id), // the full key (registry + guide)
              borderRadius: BorderRadius.circular(16),
              onTap: t.onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(t.icon, size: 20, color: switchOn == true ? AskodoxLook.sheet : t.color),
                    const SizedBox(width: 6),
                    Text(t.label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: fg)),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );

void _ask(WidgetRef ref, BuildContext context, String text) {
  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(text);
  context.go('/');
}

/// Automation 1 (owner 2026-11-25): "same again?" -- the server's habit card for TODAY (the same shop on this weekday
/// three times), turned into the same order-desk link as "again the same". Null = no habit today / not signed in.
({String route, String shop, String ref, int times})? askodoxHabitOf(List<AskodoxJson> cards) {
  for (final c in cards) {
    if ('${c['kind']}' != 'habit' || c['order'] is! Map) continue;
    final again = askodoxReorderOf([askodoxPosMap(c['order'])]);
    if (again == null) continue;
    return (route: again.route, shop: again.shop, ref: '${c['ref'] ?? ''}', times: (c['times'] as num?)?.toInt() ?? 0);
  }
  return null;
}

final askodoxHabitProvider = FutureProvider.autoDispose((ref) async {
  try {
    return askodoxHabitOf(await ref.watch(askodoxPosRepositoryProvider).buyerAutomations());
  } catch (_) {
    return null; // not signed in / offline / an older server: simply no card
  }
});

/// The habit chip's sheet: open the same cart, not today ("వద్దు"), or never again for this shop ("ఇక చూపించకు").
Future<void> _habitSheet(BuildContext context, WidgetRef ref, ({String route, String shop, String ref, int times}) habit,
    bool te) async {
  final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                title: Text(te ? '${habit.shop}: ఈ రోజు మళ్ళీ అదే?' : askodoxFill('{0}: the same again today?', [habit.shop]),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(te
                    ? 'ఈ వారం రోజున ${habit.times} సార్లు ఇక్కడే తీసుకున్నారు. కార్ట్ తెరుస్తాను, మొత్తం చూసి మీరే పంపాలి.'
                    : askodoxFill('You ordered here {0} times on this weekday. The cart opens; you check the total and send.', [habit.times])),
              ),
              ListTile(
                  key: const Key('askodoxHabitYes'),
                  leading: const Icon(Icons.replay_rounded),
                  title: Text(askodoxWords(te, 'మళ్ళీ అదే', 'Same again')),
                  onTap: () => Navigator.of(sheet).pop('yes')),
              ListTile(
                  key: const Key('askodoxHabitNotNow'),
                  leading: const Icon(Icons.close_rounded),
                  title: Text(askodoxWords(te, 'వద్దు', 'Not today')),
                  onTap: () => Navigator.of(sheet).pop('no')),
              ListTile(
                  key: const Key('askodoxHabitNever'),
                  leading: const Icon(Icons.visibility_off_outlined),
                  title: Text(askodoxWords(te, 'ఇక చూపించకు', 'Do not show again')),
                  onTap: () => Navigator.of(sheet).pop('never')),
            ]),
          ));
  if (choice == null || !context.mounted) return;
  if (choice == 'yes') {
    unawaited(context.push(habit.route));
    return;
  }
  try {
    await ref.read(askodoxPosRepositoryProvider).automationDismiss('habit', habit.ref, forever: choice == 'never');
  } catch (_) {}
  ref.invalidate(askodoxHabitProvider);
}

final askodoxReorderProvider = FutureProvider.autoDispose((ref) async {
  try {
    return askodoxReorderOf(await ref.watch(askodoxPosRepositoryProvider).deskMine());
  } catch (_) {
    return null; // not signed in / offline: the strip simply has no reorder chip
  }
});

/// కొను page: again the same, the family list, need it now, compare price, report a problem.
class AskodoxBuyerOneTouch extends ConsumerWidget {
  const AskodoxBuyerOneTouch({super.key, required this.signedIn});
  final bool signedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final again = signedIn ? ref.watch(askodoxReorderProvider).valueOrNull : null;
    final habit = signedIn ? ref.watch(askodoxHabitProvider).valueOrNull : null;
    return _strip([
      if (habit != null)
        _Touch('askodoxOneTouch-habit', te ? 'ఈ రోజు మళ్ళీ ${habit.shop}?' : askodoxFill('{0} again today?', [habit.shop]),
            Icons.event_repeat_rounded, AskodoxLook.adapt(const Color(0xFF2B8262)), () => unawaited(_habitSheet(context, ref, habit, te))),
      if (again != null)
        _Touch('askodoxOneTouch-again', te ? 'మళ్ళీ అదే · ${again.shop}' : askodoxFill('Same again · {0}', [again.shop]), Icons.replay_rounded,
            AskodoxLook.adapt(const Color(0xFF2B8262)), () => context.push(again.route)),
      if (signedIn)
        _Touch('askodoxOneTouch-family', askodoxWords(te, 'ఇంటి లిస్ట్', 'Family list'), Icons.checklist_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
            () => context.push('/me/family-list')),
      _Touch('askodoxOneTouch-now', askodoxWords(te, 'ఇప్పుడే కావాలి', 'Need it now'), Icons.bolt_rounded, AskodoxLook.adapt(const Color(0xFFCF4417)),
          () => _ask(ref, context, askodoxWords(te, 'దగ్గర్లో ఇప్పుడు తెరిచి ఉన్న షాప్‌లు చూపించు', 'Show shops near me that are open now'))),
      _Touch('askodoxOneTouch-compare', askodoxWords(te, 'ధర పోల్చు', 'Compare price'), Icons.bar_chart_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
          () => _ask(ref, context, askodoxWords(te, 'ఈ ఐటమ్ దగ్గర్లో ఎక్కడ తక్కువ ధరకు దొరుకుతుంది?', 'Where nearby is this item cheapest?'))),
      _Touch('askodoxOneTouch-problem', askodoxWords(te, 'సమస్య చెప్పు', 'Report a problem'), Icons.report_gmailerrorred_rounded,
          AskodoxLook.adapt(const Color(0xFFCF3117)), () => _ask(ref, context, askodoxCareOpening(te))),
    ]);
  }
}

/// అమ్ము page: shop open / break, hear today's count, out of stock, baaki reminders, flash offer, share the shop.
class AskodoxSellerOneTouch extends ConsumerStatefulWidget {
  const AskodoxSellerOneTouch({super.key, required this.shop});
  final AskodoxJson shop;

  @override
  ConsumerState<AskodoxSellerOneTouch> createState() => _AskodoxSellerOneTouchState();
}

class _AskodoxSellerOneTouchState extends ConsumerState<AskodoxSellerOneTouch> {
  String? _status; // set after this phone changed it (the shop list answers later)
  bool _busy = false;

  String get _id => '${widget.shop['id']}';

  Future<void> _toggle(bool te) async {
    if (_busy) return;
    final before = _status ?? '${widget.shop['status'] ?? 'open'}';
    final next = askodoxNextShopStatus(before);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).setBusinessStatus(_id, next);
      if (!mounted) return;
      setState(() => _status = next);
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        content: Text(next == 'open'
            ? (askodoxWords(te, 'షాప్ ఓపెన్ — ఆర్డర్లు వస్తాయి', 'Shop open — orders come in'))
            : (askodoxWords(te, 'షాప్ బ్రేక్ — కొత్త ఆర్డర్లు రావు', 'Shop on a break — no new orders'))),
        action: SnackBarAction(label: askodoxWords(te, 'వెనక్కి', 'Undo'), onPressed: () => unawaited(_set(before))),
      ));
    } on AskodoxPosException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message(te))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'ఇంటర్నెట్ చూసి మళ్ళీ నొక్కండి', 'Check the internet and tap again'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _set(String status) async {
    try {
      await ref.read(askodoxPosRepositoryProvider).setBusinessStatus(_id, status);
      if (mounted) setState(() => _status = status);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final owner = '${widget.shop['role']}' == 'owner';
    final status = _status ?? '${widget.shop['status'] ?? 'open'}';
    final hub = ref.watch(askodoxBizHubProvider(_id)).valueOrNull?.$2;
    final perms = {for (final p in (widget.shop['permissions'] as List? ?? const [])) '$p'};
    bool may(String perm) => owner || perms.contains(perm);
    void go(String route) => context.push(route);
    final touches = <_Touch>[
      if (owner)
        _Touch('askodoxOneTouch-open', status == 'open' ? (askodoxWords(te, 'షాప్ ఓపెన్', 'Shop open')) : (askodoxWords(te, 'షాప్ బ్రేక్', 'On a break')),
            status == 'open' ? Icons.storefront_rounded : Icons.pause_circle_rounded, AskodoxLook.adapt(const Color(0xFF2B8262)),
            () => unawaited(_toggle(te)),
            on: status == 'open'),
      if (hub != null && may('reports') && askodoxHubShows(hub, 'sales'))
        _Touch('askodoxOneTouch-today', askodoxWords(te, 'ఈ రోజు లెక్క వినండి', 'Hear today'), Icons.volume_up_rounded, AskodoxLook.adapt(const Color(0xFF297F74)),
            () => unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxTodaySpoken(hub, te), te ? 'te' : 'en'))),
      if (may('products') || may('stock'))
        _Touch('askodoxOneTouch-stock', askodoxWords(te, 'స్టాక్ లేదు', 'Out of stock'), Icons.remove_shopping_cart_rounded, AskodoxLook.adapt(const Color(0xFFCF3117)),
            () => go('/desk/$_id/menu')),
      if (may('products'))
        _Touch('askodoxOneTouch-prices', askodoxWords(te, 'ధరలు మార్చు', 'Change prices'), Icons.price_change_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)),
            () => go('/pos/$_id/prices')),
      if (may('collect') || may('customers'))
        _Touch('askodoxOneTouch-dues', askodoxWords(te, 'బాకీ గుర్తు', 'Baaki reminders'), Icons.notifications_active_rounded, AskodoxLook.adapt(const Color(0xFFC15315)),
            () => go('/pos/$_id/dues')),
      if (may('purchases') || may('customers'))
        _Touch('askodoxOneTouch-noticed', askodoxWords(te, 'ASKODOX గమనించింది', 'ASKODOX noticed'), Icons.auto_awesome_rounded,
            AskodoxLook.adapt(const Color(0xFF297F74)), () => go('/pos/$_id/automations')),
      if (owner)
        _Touch('askodoxOneTouch-offer', askodoxWords(te, 'ఫ్లాష్ ఆఫర్', 'Flash offer'), Icons.local_offer_rounded, AskodoxLook.adapt(const Color(0xFFCF4417)),
            () => go('/notices/new')),
      if (owner)
        _Touch('askodoxOneTouch-share', askodoxWords(te, 'షాప్ షేర్', 'Share shop'), Icons.share_rounded, AskodoxLook.adapt(const Color(0xFF0F5E63)), () => go('/pos/$_id/link')),
    ];
    final shown = [
      for (final t in touches)
        if (t.id == 'askodoxOneTouch-open' || t.id == 'askodoxOneTouch-today' || askodoxRouteShownNow(_routeOf(t.id))) t,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return _strip(shown);
  }

  String _routeOf(String id) => switch (id) {
        'askodoxOneTouch-stock' => '/desk/$_id/menu',
        'askodoxOneTouch-dues' => '/pos/$_id/dues',
        'askodoxOneTouch-prices' => '/pos/$_id/prices',
        'askodoxOneTouch-noticed' => '/pos/$_id/automations',
        'askodoxOneTouch-offer' => '/notices/new',
        'askodoxOneTouch-share' => '/pos/$_id/link',
        _ => '/',
      };
}
