import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart' show askodoxOfferCardOn;
import '../guide/in_app_guide.dart' show askodoxHushGuide;
import '../home/domain/shopping_mode.dart';
import '../money_home/money_home_store.dart' show askodoxMoneyShopProvider, askodoxMyShopsProvider, askodoxPickShop;
import 'notice_repository.dart';
import '../../shared/widgets/card_away.dart';

/// OFFER CARD on the shop's Home (owner 2026-12-22, docs/designs/offer-notices/): ASKODOX found an offer worth telling and
/// counted who is near; or how the last offer did; or, with nobody to tell yet, "send your shop link". One card, one
/// question. The server decides which one and when it is quiet.
final askodoxOfferHomeProvider = FutureProvider<Map<String, Object?>>((ref) async {
  if (!askodoxOfferCardOn || !ref.watch(askodoxSellerModeProvider)) return const {};
  if (ref.watch(authSessionProvider.select((s) => s.user)) == null) return const {};
  final chosen = ref.watch(askodoxMoneyShopProvider);
  final lang = ref.watch(askodoxOfferLanguageProvider) ?? WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  final repo = ref.watch(askodoxNoticeRepositoryProvider);
  final picked = askodoxPickShop(await ref.watch(askodoxMyShopsProvider.future), chosen);
  if ('${picked?['role']}' != 'owner') return const {};
  final shop = '${picked?['id']}';
  final answer = await repo.home(shop, lang);
  return answer.ok && answer.data.isNotEmpty ? {...answer.data, 'shop': shop} : const {};
});

/// The app's language, told by the card (a provider has no context).
final askodoxOfferLanguageProvider = StateProvider<String?>((ref) => null);

class AskodoxOfferHomeCard extends ConsumerStatefulWidget {
  const AskodoxOfferHomeCard({super.key});

  @override
  ConsumerState<AskodoxOfferHomeCard> createState() => _AskodoxOfferHomeCardState();
}

class _AskodoxOfferHomeCardState extends ConsumerState<AskodoxOfferHomeCard> with WidgetsBindingObserver {
  /// Answered here: gone at once, whatever the server says next.
  String _done = '';

  /// A result read today ("OK"); it may still ask "send again?" tomorrow.
  String _read = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!askodoxOfferCardOn) return;
    final lang = Localizations.localeOf(context).languageCode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(askodoxOfferLanguageProvider) != lang) ref.read(askodoxOfferLanguageProvider.notifier).state = lang;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!askodoxOfferCardOn || state != AppLifecycleState.resumed) return;
    _done = ''; // the server remembers the answers; tomorrow's card for the same item must show
    ref.invalidate(askodoxOfferHomeProvider);
  }

  Future<void> _answer(Map<String, Object?> d, String answer, {String? open}) async {
    askodoxHushGuide();
    final card = '${d['card']}', ref_ = '${d['ref']}', shop = '${d['shop']}';
    // An opened offer that is not sent yet may be asked again; every other answer closes the card.
    if (!(card == 'offer' && answer != 'no')) setState(() => _done = '$card:$ref_');
    final told = ref.read(askodoxNoticeRepositoryProvider).answerHome(shop, card, ref_, answer);
    if (open != null) await context.push(open);
    await told;
    if (mounted) ref.invalidate(askodoxOfferHomeProvider);
  }

  @override
  Widget build(BuildContext context) {
    if (!askodoxOfferCardOn) return const SizedBox.shrink();
    final d = ref.watch(askodoxOfferHomeProvider).valueOrNull ?? const <String, Object?>{};
    if (d.isEmpty || _done == '${d['card']}:${d['ref']}') return const SizedBox.shrink();
    if (d['can_again'] != true && d['card'] == 'result' && _read == '${d['ref']}') return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    final shop = Uri.encodeQueryComponent('${d['shop']}');
    int n(String key) => (d[key] as num?)?.toInt() ?? 0;
    final small = TextStyle(fontSize: 14, height: 1.4, color: AskodoxLook.muted);
    final big = TextStyle(fontSize: MediaQuery.sizeOf(context).height < 700 ? 15 : 17, height: 1.35, fontWeight: FontWeight.w800, color: AskodoxLook.text);

    Widget three(String prefix, String yes, VoidCallback onYes, VoidCallback? onEdit, VoidCallback onNo, {String? no}) =>
        Row(children: [
          Expanded(
            child: FilledButton(
                key: Key('${prefix}Yes'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: onYes,
                child: Text(yes, maxLines: 1)),
          ),
          if (onEdit != null) const SizedBox(width: 8),
          if (onEdit != null) Expanded(
            child: OutlinedButton(
                key: Key('${prefix}Edit'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: onEdit,
                child: FittedBox(child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')))),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
                key: Key('${prefix}No'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: onNo,
                child: Text(no ?? askodoxWords(te, 'కాదు', 'No'))),
          ),
        ]);

    final List<Widget> inside;
    switch ('${d['card']}') {
      case 'offer':
        final open = '/notices/new?shop=$shop';
        final cost = d['charging'] == true
            ? '${askodoxWords(te, 'మొత్తం', 'Total')} ${askodoxNoticeRupees(n('cost_paise'))}'
            : askodoxWords(te, 'ఇప్పుడు ఉచితం', 'Free for now');
        inside = [
          Text(te ? 'మీ ఆఫర్ ${n('people')} మందికి చెప్పనా?' : askodoxFill('Tell {0} people about your offer?', [n('people')]), style: big),
          const SizedBox(height: 2),
          Text('${d['title']} · $cost', style: small),
          const SizedBox(height: 10),
          three('askodoxOfferCard', askodoxWords(te, 'అవును', 'Yes'), () => unawaited(_answer(d, 'yes', open: open)),
              () => unawaited(_answer(d, 'edit', open: '$open&edit=1')), () => unawaited(_answer(d, 'no'))),
        ];
      case 'result':
        inside = [
          Text(askodoxWords(te, 'మీ ఆఫర్ ఫలితం', 'How your offer did'), style: big),
          Text('${d['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
          const SizedBox(height: 8),
          AskodoxOfferNumbers(te: te, reached: n('reached'), opened: n('opened'), orders: n('orders')),
          const SizedBox(height: 10),
          if (d['can_again'] == true) ...[
            Text(askodoxWords(te, 'మళ్ళీ పంపనా?', 'Send it again?'),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
            const SizedBox(height: 8),
            three(
                'askodoxOfferAgain',
                askodoxWords(te, 'అవును', 'Yes'),
                () => unawaited(_answer(d, 'yes', open: '/notices/new?shop=$shop&again=${d['ref']}')),
                () => unawaited(_answer(d, 'edit', open: '/notices/new?shop=$shop&again=${d['ref']}&edit=1')),
                () => unawaited(_answer(d, 'no'))),
          ] else
            OutlinedButton(
                key: const Key('askodoxOfferResultOk'),
                onPressed: () => setState(() => _read = '${d['ref']}'),
                child: Text(askodoxWords(te, 'సరే', 'OK'))),
        ];
      case 'grow':
        inside = [
          Text(askodoxWords(te, 'ఆఫర్లు అందుకోవడానికి ఇంకా ఎవరూ లేరు. మీ షాప్ లింక్ కస్టమర్లకి పంపనా?',
              'Nobody to send offers to yet. Share your shop link with customers?'), style: big),
          const SizedBox(height: 10),
          three(
              'askodoxOfferGrow',
              askodoxWords(te, 'పంపు', 'Send'),
              () => unawaited(_answer(d, 'yes', open: '/pos/$shop/link')),
              null, // nothing to change here: the link page is the same for both
              () => unawaited(_answer(d, 'no')),
              no: askodoxWords(te, 'తర్వాత', 'Later')),
        ];
        // It comes back every few days: this one can be taken away for good (the link page is in the shop's own menu).
        return AskodoxCardAway(id: 'offer-grow', te: te, builder: (context, away) => _box('grow', [...inside, away]));
      default:
        return const SizedBox.shrink();
    }
    return _box('${d['card']}', inside);
  }

  Widget _box(String card, List<Widget> inside) => Container(
      key: Key('askodoxOfferCard-$card'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AskodoxLook.accentInk, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: inside),
      );
}

/// reached · opened · orders, three big numbers (Home card and the sender's own offer page).
class AskodoxOfferNumbers extends StatelessWidget {
  const AskodoxOfferNumbers({super.key, required this.te, required this.reached, required this.opened, required this.orders});

  final bool te;
  final int reached;
  final int opened;
  final int orders;

  @override
  Widget build(BuildContext context) {
    Widget box(int n, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            decoration: BoxDecoration(color: AskodoxLook.bgTop, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              Text('$n', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
              Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            ]),
          ),
        );
    return Row(key: const Key('askodoxOfferNumbers'), children: [
      box(reached, askodoxWords(te, 'మందికి చేరింది', 'reached')),
      const SizedBox(width: 6),
      box(opened, askodoxWords(te, 'మంది చూశారు', 'opened it')),
      const SizedBox(width: 6),
      box(orders, askodoxWords(te, 'ఆర్డర్లు', 'orders')),
    ]);
  }
}

final askodoxReceivedOffersProvider = FutureProvider.autoDispose<List<Map<String, Object?>>>((ref) async {
  if (ref.watch(authSessionProvider.select((s) => s.user)) == null) return const [];
  return ref.read(askodoxNoticeRepositoryProvider).received();
});

/// The offers this person got, on the Updates page: a notification swiped away is found again here.
class AskodoxReceivedOffers extends ConsumerWidget {
  const AskodoxReceivedOffers({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final rows = ref.watch(askodoxReceivedOffersProvider).valueOrNull ?? const [];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(key: const Key('askodoxReceivedOffers'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Text(askodoxWords(te, 'మీకు వచ్చిన ఆఫర్లు', 'Offers you got'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      for (final r in rows)
        ListTile(
          key: ValueKey('askodoxReceivedOffer-${r['id']}'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.local_offer_outlined, color: AskodoxLook.accentText),
          title: Text('${r['title']}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: r['seen'] == true ? FontWeight.w500 : FontWeight.w800)),
          subtitle: '${r['from_shop'] ?? ''}'.isEmpty ? null : Text('${r['from_shop']}'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            await context.push('/notice/${r['id']}');
            ref.invalidate(askodoxReceivedOffersProvider);
          },
        ),
    ]);
  }
}
