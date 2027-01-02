import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/navigation/open_route.dart';
import '../../core/ui/mode_names.dart';
import '../../core/ui/ui_switches.dart' show askodoxSkillCardsOn;
import '../home/presentation/skill_cards.dart' show askodoxSkillOfPage, askodoxSkillCardRequestProvider, AskodoxSkillCardRequest;
import '../../core/providers/backend_providers.dart';
import '../business/presentation/biz_hub.dart' show askodoxBizHubProvider;
import '../home/data/home_for_you.dart' show askodoxHomeForYouProvider;
import '../home/domain/shopping_mode.dart';
import '../money_home/money_home_pages.dart';
import '../money_home/money_home_store.dart';
import '../money_home/payment_voice_sheet.dart' show askodoxOpenPaymentVoice;
import '../money_home/earn_start.dart';
import '../pos/presentation/pos_queue_card.dart';
import 'agent_pages.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// The agent chosen on the chat box's button. Never saved: the app opens on Auto. It decides what the person SEES, and it
/// goes to the AI with their words as context (`askodoxWorkNow`): never a limit, never an action by itself.
final askodoxAgentProvider = StateProvider<String>((ref) => askodoxAutoAgent);

/// An old link chose an agent while a chat is on the screen: Home opens the list on that agent (the number only grows).
final askodoxAgentAskProvider = StateProvider<int>((ref) => 0);

Color askodoxSideColor(bool seller) =>
    seller ? AskodoxLook.good : AskodoxLook.accentText;

/// Opens one page of an agent the way the old grid did.
void askodoxOpenAgentPage(BuildContext context, AskodoxLaunchPage page, String? shop) {
  if (page.action == 'voice') {
    unawaited(askodoxOpenPaymentVoice(context, businessId: shop));
    return;
  }
  // Agents instead of pages (design section 13): a skill that has a chat card opens it in the chat.
  final skill = askodoxSkillOfPage[page.id];
  if (askodoxSkillCardsOn && skill != null) {
    ProviderScope.containerOf(context, listen: false).read(askodoxSkillCardRequestProvider.notifier).state =
        AskodoxSkillCardRequest(skill);
    context.go('/');
    return;
  }
  final route = page.route;
  if (route != null) askodoxOpenRoute(context, route);
}

/// A shop was just made: My Business opens with THIS shop in view and the button back on Auto, wherever the person goes
/// next (owner audit 2026-12-26: a new seller landed on the Me side, where there is no shop).
Future<void> askodoxShowNewShop(WidgetRef ref, String shopId) async {
  if (shopId.isEmpty) return;
  // Read before the first wait: the page that made the shop may be gone by then.
  final shop = ref.read(askodoxMoneyShopProvider.notifier), lines = ref.read(askodoxHomeForYouProvider.notifier);
  ref.invalidate(askodoxMyShopsProvider);
  ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
  await askodoxSetSellerMode(ref, true);
  lines.again(); // another life, other lines on Home
  await shop.choose(shopId);
}

/// Every page this person has on the side in view, with the shop it belongs to. Loading / error stay visible.
class AskodoxSidePages {
  const AskodoxSidePages(this.pages, {this.shop, this.noShop = false, this.signedOut = false});
  final List<AskodoxLaunchPage> pages;
  final String? shop;
  final bool noShop, signedOut;
}

final askodoxSidePagesProvider = Provider.autoDispose<AsyncValue<AskodoxSidePages>>((ref) {
  if (!ref.watch(askodoxSellerModeProvider)) {
    return AsyncValue.data(AskodoxSidePages([...askodoxBuyerPages, ...askodoxAgentExtraPages()]));
  }
  return ref.watch(askodoxShopPagesProvider);
});

/// The shop's pages whatever side is in view (the history shows both sides at once).
final askodoxShopPagesProvider = Provider.autoDispose<AsyncValue<AskodoxSidePages>>((ref) {
  if (ref.watch(authSessionProvider).user == null) {
    return const AsyncValue.data(AskodoxSidePages([], signedOut: true));
  }
  return ref.watch(askodoxMyShopsProvider).whenData((shops) {
    final shop = askodoxPickShop(shops, ref.watch(askodoxMoneyShopProvider));
    if (shop == null) return const AskodoxSidePages([], noShop: true);
    final id = '${shop['id']}';
    final business = ref.watch(askodoxBizHubProvider(id)).valueOrNull?.$1 ?? shop;
    return AskodoxSidePages([
      ...askodoxSellerPages(id, business),
      ...askodoxAgentExtraPages(shop: id, owner: '${shop['role']}' == 'owner', rechargeWork: ref.watch(askodoxHasRechargeWorkProvider).valueOrNull ?? false),
    ], shop: id);
  });
});

/// The button in the chat box: the chosen agent's name. Tap = the list.
class AskodoxAgentPill extends ConsumerWidget {
  const AskodoxAgentPill({super.key, required this.te, this.chatOpen = true});
  final bool te;

  /// A chat is on the screen: the chosen agent's pages show in the list itself. False = the empty Home shows them.
  final bool chatOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seller = ref.watch(askodoxSellerModeProvider);
    final agent = askodoxAgentById(ref.watch(askodoxAgentProvider), seller: seller);
    // A side or a work the person chose stays until Auto is chosen: the button is gold then (owner 2026-12-30).
    final fresh = AskodoxLook.fresh;
    final side = fresh && agent.id == askodoxAutoAgent && ref.watch(askodoxSideFixedProvider);
    final kept = side || (fresh && agent.id != askodoxAutoAgent);
    final name = side ? askodoxSideLabel(seller: seller, te: te) : agent.name(te);
    return Semantics(
      button: true,
      label: '${askodoxWords(te, 'పని ఎంచుకోండి', 'Choose the work')}: $name',
      excludeSemantics: true,
      child: Material(
        color: kept ? AskodoxLook.accent : fresh ? AskodoxLook.dockRaised : AskodoxLook.raised,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('askodoxAgentPill'),
          onTap: () => unawaited(askodoxShowAgents(context, te: te, chatOpen: chatOpen)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: LayoutBuilder(
              builder: (context, room) => Padding(
              padding: EdgeInsets.symmetric(horizontal: room.maxWidth < 120 ? 8 : 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                // A small phone: the name matters more than its picture.
                if (room.maxWidth >= 120) ...[
                  Icon(agent.icon, size: 20, color: kept ? AskodoxLook.onAccent : fresh ? AskodoxLook.accent : askodoxSideColor(seller)),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: AskodoxLook.fresh ? 16 : 14,
                          fontWeight: FontWeight.w700,
                          color: kept ? AskodoxLook.onAccent : fresh ? AskodoxLook.dockInk : AskodoxLook.text)),
                ),
                Icon(Icons.expand_more_rounded, size: 20, color: kept ? AskodoxLook.onAccent : fresh ? AskodoxLook.dockSoft : AskodoxLook.muted),
              ]),
            )),
          ),
        ),
      ),
    );
  }
}

/// The agents list. Tapping an agent shows everything it has: here when a chat is open, else on the empty Home itself.
/// [open] = start on this agent.
Future<void> askodoxShowAgents(BuildContext context, {required bool te, bool chatOpen = true, String? open}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AskodoxLook.bgTop,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => _AgentsSheet(te: te, page: context, chatOpen: chatOpen, open: open),
    );

class _AgentsSheet extends ConsumerStatefulWidget {
  const _AgentsSheet({required this.te, required this.page, required this.chatOpen, this.open});
  final bool te, chatOpen;
  final String? open;

  /// The page under the sheet: a chosen page opens on it after the sheet is gone.
  final BuildContext page;

  @override
  ConsumerState<_AgentsSheet> createState() => _AgentsSheetState();
}

class _AgentsSheetState extends ConsumerState<_AgentsSheet> {
  /// The agent whose pages are shown; null = the list.
  late String? _open = widget.open == askodoxAutoAgent ? null : widget.open;

  void _pick(String id) {
    final side = ref.read(askodoxSidePagesProvider).valueOrNull;
    if (side != null && !side.signedOut && !side.noShop) {
      final pages = [
        for (final (_, p) in askodoxAgentView(id, side.pages, seller: ref.read(askodoxSellerModeProvider))) ...p
      ];
      if (pages.length == 1 && askodoxOnePageAgents.contains(pages.single.id)) {
        Navigator.of(context).pop();
        if (widget.page.mounted) askodoxOpenAgentPage(widget.page, pages.single, side.shop);
        return;
      }
    }
    ref.read(askodoxAgentProvider.notifier).state = id;
    if (id == askodoxAutoAgent && AskodoxLook.fresh) unawaited(askodoxSetSideFixed(ref, false));
    if (id == askodoxAutoAgent || !widget.chatOpen) {
      Navigator.of(context).pop();
    } else {
      setState(() => _open = id);
    }
  }

  /// Me / My Business chosen by hand: it stays, and the list shows that side's work.
  void _pickSide(bool seller) {
    ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
    unawaited(askodoxSetSideFixed(ref, true));
    unawaited(askodoxSetSellerMode(ref, seller));
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final seller = ref.watch(askodoxSellerModeProvider);
    final now = ref.watch(askodoxAgentProvider);
    final color = askodoxSideColor(seller);
    final open = _open;
    // Staff see only the agents that hold a page for them (the owner's ticks decide the pages).
    final side = ref.watch(askodoxSidePagesProvider).valueOrNull;
    bool shown(String id) =>
        id == askodoxAutoAgent ||
        side == null ||
        side.signedOut ||
        side.noShop ||
        askodoxAgentView(id, side.pages, seller: seller).isNotEmpty;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        // A new list starts at its top, never where the one before it was left.
        child: KeyedSubtree(key: ValueKey('askodoxAgentsList-${open ?? ''}'), child: SingleChildScrollView(
          key: const Key('askodoxAgentsSheet'),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (open == null && AskodoxLook.fresh)
              _FreshAgents(
                te: te,
                now: askodoxAgentById(now, seller: seller).id,
                agents: [for (final a in askodoxAgentsFor(seller: seller)) if (shown(a.id)) a],
                side: ref.watch(askodoxSideFixedProvider) ? seller : null,
                onSide: _pickSide,
                onPick: _pick,
              )
            else if (open == null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Text(askodoxWords(te, 'ఏ పని కావాలి?', 'What work do you need?'),
                    style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
              ),
              for (final a in askodoxAgentsFor(seller: seller).where((a) => shown(a.id)))
                Material(
                  color: a.id == now ? AskodoxLook.raised : AskodoxLook.sheet.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('askodoxAgent-${a.id}'),
                    onTap: () => _pick(a.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      child: Row(children: [
                        Icon(a.icon, color: color, size: 24),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(a.name(te),
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                            Text(a.line(te), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
            ] else ...[
              Row(children: [
                IconButton(
                  key: const Key('askodoxAgentsBack'),
                  tooltip: askodoxWords(te, 'వెనక్కి', 'Back'),
                  onPressed: () => setState(() => _open = null),
                  icon: Icon(Icons.arrow_back_rounded, color: AskodoxLook.text),
                ),
                Expanded(
                  child: Text(askodoxAgentById(open, seller: seller).name(te),
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: AskodoxAgentPanel(
                  te: te,
                  agent: open,
                  onOpen: (page, shop) {
                    Navigator.of(context).pop();
                    if (widget.page.mounted) askodoxOpenAgentPage(widget.page, page, shop);
                  },
                  beforeLeave: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ]),
        )),
      ),
    );
  }
}

/// The new look (docs/designs/new-look part 2): Auto wide on top, the other work two in a row as white cards.
class _FreshAgents extends StatelessWidget {
  const _FreshAgents({required this.te, required this.now, required this.agents, required this.onPick, required this.side, required this.onSide});

  /// The side the person keeps by hand; null = Auto.
  final bool? side;
  final ValueChanged<bool> onSide;
  final bool te;
  final String now;
  final List<AskodoxAgent> agents;
  final ValueChanged<String> onPick;

  Widget _sideCard(bool seller) {
    final on = side == seller && now == askodoxAutoAgent;
    final ink = on ? AskodoxLook.onAccent : AskodoxLook.text;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? AskodoxLook.accent : AskodoxLook.sheet,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: on ? AskodoxLook.accent : AskodoxLook.line, width: 1.2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key(seller ? 'askodoxMenuSide-sell' : 'askodoxMenuSide-buy'),
          onTap: () => onSide(seller),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(askodoxSideLabel(seller: seller, te: te),
                  style: TextStyle(fontSize: 18, height: 1.3, fontWeight: FontWeight.w700, color: ink)),
              Text(
                  seller
                      ? askodoxWords(te, 'అమ్మేవి, షాప్ పనులు', 'Selling, shop work')
                      : askodoxWords(te, 'కొనేవి, ఇంటి పనులు', 'Buying, home things'),
                  style: TextStyle(fontSize: 14.5, height: 1.35, color: on ? AskodoxLook.onAccent : AskodoxLook.muted)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(AskodoxAgent a, {bool wide = false}) {
    final on = a.id == now && !(a.id == askodoxAutoAgent && side != null);
    final ink = on ? AskodoxLook.onAccent : AskodoxLook.text;
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(a.name(te), style: TextStyle(fontSize: 18, height: 1.3, fontWeight: FontWeight.w700, color: ink)),
      Text(a.line(te), style: TextStyle(fontSize: 14.5, height: 1.35, color: on ? AskodoxLook.onAccent : AskodoxLook.muted)),
    ]);
    final icon = Icon(a.icon, size: 28, color: on ? AskodoxLook.onAccent : AskodoxLook.accentText);
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? AskodoxLook.accent : AskodoxLook.sheet,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: on ? AskodoxLook.accent : AskodoxLook.line, width: 1.2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('askodoxAgent-${a.id}'),
          onTap: () => onPick(a.id),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: wide
                ? Row(children: [
                    icon,
                    const SizedBox(width: 14),
                    Expanded(child: words),
                    if (on) const Icon(Icons.check_rounded, color: AskodoxLook.onAccent),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      icon,
                      const Spacer(),
                      if (on) const Icon(Icons.check_rounded, color: AskodoxLook.onAccent),
                    ]),
                    const SizedBox(height: 10),
                    words,
                  ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auto = [for (final a in agents) if (a.id == askodoxAutoAgent) a];
    final rest = [for (final a in agents) if (a.id != askodoxAutoAgent) a];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(askodoxWords(te, 'ఏ పని కావాలి?', 'What work do you need?'),
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
            ),
          ),
          IconButton(
            key: const Key('askodoxAgentsClose'),
            tooltip: askodoxWords(te, 'మూసేయండి', 'Close'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close_rounded, size: 26, color: AskodoxLook.text),
          ),
        ]),
        const SizedBox(height: 8),
        for (final a in auto) _card(a, wide: true),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _sideCard(false)),
            const SizedBox(width: 12),
            Expanded(child: _sideCard(true)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 6, top: 18),
          child: Text(askodoxWords(te, 'ఒకే పని మీద ఉండాలంటే', 'To stay on one kind of work'),
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
        ),
        for (var i = 0; i < rest.length; i += 2) ...[
          const SizedBox(height: 12),
          if (i + 1 == rest.length)
            _card(rest[i], wide: true)
          else
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _card(rest[i])),
                const SizedBox(width: 12),
                Expanded(child: _card(rest[i + 1])),
              ]),
            ),
        ],
      ]),
    );
  }
}

/// Everything one agent has for this person, as buttons under small headings. Also shown on the empty Home chat.
class AskodoxAgentPanel extends ConsumerWidget {
  const AskodoxAgentPanel({super.key, required this.te, required this.agent, this.onOpen, this.beforeLeave});
  final bool te;
  final String agent;
  final void Function(AskodoxLaunchPage page, String? shop)? onOpen;

  /// Called before the panel itself leads to another page (sign in).
  final VoidCallback? beforeLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seller = ref.watch(askodoxSellerModeProvider);
    final color = askodoxSideColor(seller);
    return ref.watch(askodoxSidePagesProvider).when(
          loading: () => const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading()),
          error: (_, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'మీ షాప్ వివరాలు ఇప్పుడు రాలేదు.', 'Your shop details did not come just now.'),
                style: TextStyle(color: AskodoxLook.text)),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('askodoxAgentRetry'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => ref.invalidate(askodoxMyShopsProvider),
              child: Text(askodoxWords(te, 'మళ్లీ ప్రయత్నించండి', 'Try again')),
            ),
          ]),
          data: (side) {
            if (side.signedOut) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, 'మీ షాప్ పనులకు ముందు సైన్ ఇన్ చేయండి.', 'Sign in first for your shop work.'),
                    style: TextStyle(color: AskodoxLook.text)),
                const SizedBox(height: 10),
                FilledButton(
                  key: const Key('askodoxAgentSignIn'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accent,
                      foregroundColor: AskodoxLook.onAccent,
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: () {
                    final router = GoRouter.of(context);
                    beforeLeave?.call();
                    unawaited(router.push('/onboarding?signin=1'));
                  },
                  child: Text(askodoxWords(te, 'సైన్ ఇన్', 'Sign in')),
                ),
              ]);
            }
            if (side.noShop) return const AskodoxOneShopSetup();
            final view = askodoxAgentView(agent, side.pages, seller: seller);
            if (view.isEmpty) {
              return Text(
                  askodoxWords(te, 'ఇక్కడ మీకు పేజీలు లేవు. కావాల్సింది చాట్‌లో చెప్పండి.',
                      'No pages here for you. Say what you need in the chat.'),
                  style: TextStyle(color: AskodoxLook.text));
            }
            return Column(key: ValueKey('askodoxAgentPanel-$agent'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (section, pages) in view) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                  child: Text(section.title(te),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
                ),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in pages)
                    OutlinedButton(
                      key: ValueKey('askodoxAgentPage-${p.id}'),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          foregroundColor: AskodoxLook.text,
                          backgroundColor: AskodoxLook.sheet,
                          side: BorderSide(color: AskodoxLook.line, width: 1.2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
                      onPressed: () => onOpen != null ? onOpen!(p, side.shop) : askodoxOpenAgentPage(context, p, side.shop),
                      child: Text(askodoxWords(te, p.te, p.en),
                          textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                ]),
              ],
              const SizedBox(height: 8),
            ]);
          },
        );
  }
}

/// A person on the business side with no shop yet: what do you do? (a shop, delivery, driver, repairs, work for others).
class AskodoxOneShopSetup extends ConsumerWidget {
  const AskodoxOneShopSetup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
        // The card is a scrolling page of its own: inside another scroll it needs a height.
        builder: (context, box) => SizedBox(
          height: box.hasBoundedHeight ? box.maxHeight : MediaQuery.sizeOf(context).height * .62,
          child: AskodoxEarnStart(onCreated: (id) => askodoxShowNewShop(ref, id)),
        ),
      );
}

/// The middle of an empty Home chat: the chosen agent's pages; on Auto [auto] (what one can ask). Bills waiting for the
/// net and a missing shop show on the business side whatever is chosen.
class AskodoxAgentHome extends ConsumerWidget {
  const AskodoxAgentHome({super.key, required this.te, required this.auto, this.bare = false});
  final bool te;

  /// New look: the chosen work's pages stand at the side of the chat, not here.
  final bool bare;
  final Widget auto;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agent = ref.watch(askodoxAgentProvider);
    final seller = ref.watch(askodoxSellerModeProvider);
    final side = ref.watch(askodoxSidePagesProvider).valueOrNull;
    final shop = side?.shop;
    if (seller && (side?.noShop ?? false)) return const AskodoxOneShopSetup();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (seller && shop != null)
        AskodoxPosQueueCard(
            key: ValueKey('askodoxPosQueue-$shop'), businessId: shop, padding: const EdgeInsets.only(bottom: 10)),
      if (bare || askodoxAgentById(agent, seller: seller).id == askodoxAutoAgent) auto else AskodoxAgentPanel(te: te, agent: agent),
    ]);
  }
}

/// `/mode` and `/money-home` (old icon grids): chooses the side + shop the link named, then shows the Home chat with
/// that work open. Old pushes, chat cards and pins keep working.
class AskodoxOneSetupHop extends ConsumerStatefulWidget {
  const AskodoxOneSetupHop({super.key, required this.path, this.agent, this.shop, this.seller = false});

  /// The address this door stands at. Its tab stays alive behind Home, so it must hop on EVERY visit, not only the first.
  final String path;
  final String? agent;
  final String? shop;
  final bool seller;

  @override
  ConsumerState<AskodoxOneSetupHop> createState() => _AskodoxOneSetupHopState();
}

class _AskodoxOneSetupHopState extends ConsumerState<AskodoxOneSetupHop> {
  GoRouter? _router;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _hop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.of(context);
    if (identical(router, _router)) return;
    _router?.routerDelegate.removeListener(_moved);
    _router = router..routerDelegate.addListener(_moved);
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    if (_router?.routerDelegate.currentConfiguration.uri.path == widget.path) _hop();
  }

  void _hop() {
    if (_busy) return;
    _busy = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_go()));
  }

  Future<void> _go() async {
    try {
      if (!mounted) return;
      final shop = widget.shop?.trim() ?? '';
      if ((widget.seller || shop.isNotEmpty) && !ref.read(askodoxSellerModeProvider)) {
        await askodoxSetSellerMode(ref, true);
      }
      if (!mounted) return;
      if (shop.isNotEmpty) await ref.read(askodoxMoneyShopProvider.notifier).choose(shop);
      if (!mounted) return;
      // The agent last: nothing after it may put the button back to Auto.
      final agent = widget.agent ?? (ref.read(askodoxSellerModeProvider) ? 'shop' : 'me');
      ref.read(askodoxAgentProvider.notifier).state = agent;
      GoRouter.of(context).go('/');
      ref.read(askodoxAgentAskProvider.notifier).state++;
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => const Center(key: Key('askodoxOneSetupHop'), child: CircularProgressIndicator());
}
