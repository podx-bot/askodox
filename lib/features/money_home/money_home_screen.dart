import '../../core/ui/ui_switches.dart';
import '../../config/theme/askodox_look.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/flags/early_access.dart';

import '../../core/providers/backend_providers.dart';
import '../business/presentation/biz_hub.dart' show askodoxBizHubProvider, askodoxBizRoute;
import '../home/domain/shopping_mode.dart';
import '../pos/data/pos_payment_alerts.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_queue_card.dart';
import '../pos/domain/money_ledger.dart';
import '../pos/domain/pos_money.dart' show askodoxPaise;
import '../../shared/widgets/chat_pins.dart' show AskodoxChatPin, askodoxChatPinsProvider, askodoxOfferChatPin;
import '../../shared/widgets/page_use.dart' show askodoxPageUseProvider;
import 'launcher_layout.dart';
import 'money_home_pages.dart';
import 'money_home_store.dart';
import 'one_touch.dart';
import 'payment_voice_sheet.dart';
import 'shop_place_card.dart';
import 'shop_setup_card.dart';
import 'side_now.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/i18n/app_words.dart';

Color get _buyerColor => AskodoxLook.adapt(const Color(0xFF0F5E63));
Color get _sellerColor => AskodoxLook.adapt(const Color(0xFF2A8450));
Color get _ink => AskodoxLook.adapt(const Color(0xFF2B1A0B));

/// "Money" on the bottom bar, in BOTH sides (owner 2026-11-22):
/// - Buyer side = the person's own money: one card (this month in / out + the latest two) and their pages;
/// - Seller side = the shop's money: the shop in view (a chooser when they run / help in more than one), today's
///   numbers and that shop's own tools, only those the person's role allows. Never mixed with the personal account.
/// Pages sit like apps on a phone: icon + name, more screens when one is full. Nothing comes grouped -- every page
/// starts on its own and the person makes their own folders (owner 2026-11-22). Press and hold: let go = the page's
/// menu (put it above the Home chat -- the same five shortcuts for everyone --, move, take out of a folder, hide); move
/// it = arrange: drop it anywhere = it sits there and the rest shift (never a group, owner 2026-11-23; folders only from
/// the menu), to the screen's edge = the next screen, out of an
/// open folder = back on the screen, inside a folder = its new place. Pages are hidden (never deleted) and brought
/// back; "Reset" brings the shipped screen back.
class AskodoxMoneyHomeScreen extends ConsumerStatefulWidget {
  const AskodoxMoneyHomeScreen({super.key, this.section = 'money', this.openShop, this.openSeller = false});

  /// Owner 2026-12-18 (old pages out): the old shop pages (`/biz/<id>`, `/pos/<id>`, `/pos`, `/me/business`) now land
  /// here: `/mode?shop=<id>` = the shop's side with that shop in view, `/mode?seller=1` = the shop side.
  final String? openShop;
  final bool openSeller;

  /// Owner 2026-11-23: `money` = the Money tab (money only); `side` = the కొను / అమ్ము page (everything else of the
  /// side: orders, shops, items, staff, customers, settings).
  final String section;

  @override
  ConsumerState<AskodoxMoneyHomeScreen> createState() => _AskodoxMoneyHomeScreenState();
}

class _AskodoxMoneyHomeScreenState extends ConsumerState<AskodoxMoneyHomeScreen> {
  final _pager = PageController();
  int _page = 0;
  bool _editing = false;

  /// Saved screens: the Buyer one, and the Seller one per shop (null = the shipped screen).
  AskodoxLaunchLayout? _buyer;
  final Map<String, AskodoxLaunchLayout?> _shops = {};
  final Set<String> _loadingShops = {};
  Timer? _edge;

  List<AskodoxJson> _events = const [];
  AskodoxMyPhoneAlerts? _mine;

  /// The folder open over the screen (its id), and whether a page is being dragged out of it (the folder then fades so
  /// the screen under it takes the page).
  String? _folderOpen;
  bool _folderLeaving = false;
  final _panelKey = GlobalKey();

  /// What is on screen now (the menus act on it after the person chooses).
  AskodoxLaunchLayout _current = const AskodoxLaunchLayout([]);

  /// The pages on the screen now (for the "put in a folder" list).
  List<AskodoxLaunchPage> _pagesNow = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _openAsked();
  }

  @override
  void didUpdateWidget(covariant AskodoxMoneyHomeScreen old) {
    super.didUpdateWidget(old);
    if (old.openShop != widget.openShop || old.openSeller != widget.openSeller) _openAsked();
  }

  /// A link that names the shop side (or one shop) switches to it once.
  void _openAsked() {
    final shop = widget.openShop?.trim() ?? '';
    if (shop.isEmpty && !widget.openSeller) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!ref.read(askodoxSellerModeProvider)) await askodoxSetSellerMode(ref, true);
      if (!mounted || shop.isEmpty) return;
      setState(() => _page = 0);
      if (_pager.hasClients) _pager.jumpToPage(0);
      await ref.read(askodoxMoneyShopProvider.notifier).choose(shop);
    });
  }

  @override
  void dispose() {
    _edge?.cancel();
    _pager.dispose();
    super.dispose();
  }

  bool get _side => widget.section == 'side';

  /// "నా ఆర్డర్ ఉంచు" on this side (owner 2026-12-04): true = no AI row on top. null = not read yet.
  bool? _nowOff;
  bool? _nowOffFor;

  Future<void> _readNowOff(bool seller) async {
    _nowOffFor = seller;
    try {
      final prefs = await SharedPreferences.getInstance();
      final off = prefs.getBool(askodoxSideNowOffKey(seller)) ?? false;
      if (mounted && _nowOffFor == seller) setState(() => _nowOff = off);
    } catch (_) {}
  }

  Future<void> _setNowOff(bool seller, bool off) async {
    setState(() => _nowOff = off);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(askodoxSideNowOffKey(seller), off);
    } catch (_) {}
  }

  /// "ఇప్పుడు ముందు": up to 4 pages ASKODOX picks (most opened, then time of day) above the person's own layout.
  Widget _nowRow(bool te, String? shop, List<AskodoxLaunchPage> pages, Color color) {
    final seller = shop != null;
    if (_nowOff == null) return const SizedBox.shrink();
    final byId = {for (final p in pages) p.id: p};
    final ids = askodoxSideNowIds(
      available: [for (final p in pages) p.id],
      uses: ref.watch(askodoxPageUseProvider).counts,
      scope: shop ?? 'me',
      seller: seller,
      hour: DateTime.now().hour,
    );
    if (ids.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('askodoxSideNow'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AskodoxLook.line, width: 1.5)),
      child: Column(children: [
        Row(children: [
          const SizedBox(width: 6),
          Expanded(
            child: Text(askodoxWords(te, 'ఇప్పుడు ముందు', 'Now first'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _ink)),
          ),
          TextButton(
            key: const Key('askodoxSideNowOff'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => unawaited(_setNowOff(seller, true)),
            child: Text(askodoxWords(te, 'నా ఆర్డర్ ఉంచు', 'Keep my order'), style: TextStyle(color: color, fontSize: 12)),
          ),
        ]),
        Row(children: [
          for (final id in ids)
            Expanded(
              child: InkWell(
                key: ValueKey('askodoxSideNow-$id'),
                borderRadius: BorderRadius.circular(14),
                onTap: () => _open(byId[id]!, shop),
                child: _pageFace(te, byId[id]!, size: 46),
              ),
            ),
          for (var i = ids.length; i < askodoxSideNowShown; i++) const Expanded(child: SizedBox()),
        ]),
      ]),
    );
  }

  /// The page search on the కొను / అమ్ము page (owner 2026-11-23): finds a page of either section of this side.
  String _query = '';

  Future<void> _load() async {
    final buyer = await askodoxLoadMoneyLayout(false, side: _side);
    List<AskodoxJson> events = const [];
    AskodoxMyPhoneAlerts? mine;
    try {
      events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
    } catch (_) {}
    try {
      mine = await AskodoxMyPhoneAlerts.load();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _buyer = buyer;
      _events = events;
      _mine = mine;
    });
  }

  void _loadShop(String id) {
    if (_shops.containsKey(id) || _loadingShops.contains(id)) return;
    _loadingShops.add(id);
    unawaited(askodoxLoadMoneyLayout(true, shop: id, side: _side).then((l) {
      _loadingShops.remove(id);
      if (mounted) setState(() => _shops[id] = l);
    }));
  }

  AskodoxLaunchLayout _layoutFor(String? shop, List<String> available) {
    final saved = shop == null ? _buyer : _shops[shop];
    final shipped = askodoxShippedLayout(seller: shop != null, side: _side);
    final base = (saved ?? shipped).withoutFolders(askodoxRetiredFolderIds);
    if (!_side) return base.fitTo(available);
    // Owner 2026-12-18: a side screen saved before the step groups takes them once; new pages join their step group.
    return base.adoptSteps(shipped).fitTo(available, shipped: shipped);
  }

  void _change(String? shop, AskodoxLaunchLayout? next) {
    setState(() {
      if (shop == null) {
        _buyer = next;
      } else {
        _shops[shop] = next;
      }
    });
    unawaited(askodoxSaveMoneyLayout(shop != null, next, shop: shop, side: _side));
  }

  // ------------------------------------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final seller = ref.watch(askodoxSellerModeProvider);
    if (!seller) {
      return _launcher(
        te: te,
        shop: null,
        color: _buyerColor,
        pages: askodoxPagesFor(askodoxBuyerPages, widget.section),
        allPages: askodoxBuyerPages,
        card: _side ? _buyerSideCard(te) : _buyerCard(te),
        canEdit: true,
        oneTouch: _side ? AskodoxBuyerOneTouch(signedIn: ref.watch(authSessionProvider).user != null) : null,
      );
    }
    final signedIn = ref.watch(authSessionProvider).user != null;
    if (!signedIn) return _signIn(te);
    final shops = ref.watch(askodoxMyShopsProvider);
    return shops.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _retry(te, () => ref.invalidate(askodoxMyShopsProvider)),
      data: (list) {
        if (list.isEmpty) {
          return AskodoxShopSetupCard(onCreated: (id) async {
            await ref.read(askodoxMoneyShopProvider.notifier).choose(id);
            ref.invalidate(askodoxMyShopsProvider);
          });
        }
        final shop = askodoxPickShop(list, ref.watch(askodoxMoneyShopProvider))!;
        final id = '${shop['id']}';
        _loadShop(id);
        final hub = ref.watch(askodoxBizHubProvider(id));
        final business = hub.valueOrNull?.$1 ?? shop;
        final all = askodoxSellerPages(id, business);
        return _launcher(
          te: te,
          shop: id,
          color: _sellerColor,
          pages: askodoxPagesFor(all, widget.section),
          allPages: all,
          card: _sellerCard(te, list, shop, hub.valueOrNull?.$2),
          // A staff member's pages are known once the shop answers: arranging before that could lose hidden ones.
          canEdit: hub.hasValue && _shops.containsKey(id),
          oneTouch: _side
              ? AskodoxSellerOneTouch(
                  key: ValueKey('askodoxSellerOneTouch-$id'),
                  shop: {...business, 'role': shop['role'], 'status': business['status'] ?? shop['status']})
              : null,
          // Owner 2026-12-18: the offline-bills card moved here from the old shop dashboard (removed).
          // Owner 2026-12-18: the shops were inside a switch menu -- now every shop and "+ new shop" sit in view.
          banner: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _shopChips(te, list, id),
            AskodoxPosQueueCard(
                key: ValueKey('askodoxPosQueue-$id'), businessId: id, padding: const EdgeInsets.fromLTRB(12, 6, 12, 0)),
            if (_side && '${shop['role']}' == 'owner')
              AskodoxShopPlaceFoundCard(key: ValueKey('askodoxShopPlaceFound-$id'), shopId: id, margin: const EdgeInsets.fromLTRB(12, 6, 12, 0)),
          ]),
        );
      },
    );
  }

  Widget _signIn(bool te) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.storefront_rounded, size: 48, color: _sellerColor),
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'షాప్ డబ్బు చూడటానికి సైన్ ఇన్ చేయండి', 'Sign in to see your shop money'),
                textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('askodoxMoneyHomeSignIn'),
              style: FilledButton.styleFrom(backgroundColor: _sellerColor, foregroundColor: AskodoxLook.inkOn(_sellerColor)),
              onPressed: () => context.push('/onboarding?signin=1'),
              child: Text(askodoxWords(te, 'సైన్ ఇన్', 'Sign in')),
            ),
          ]),
        ),
      );

  Widget _retry(bool te, VoidCallback onRetry) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(askodoxWords(te, 'షాప్ వివరాలు రాలేదు. ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.', 'Could not load your shops. Check the internet and try again.'),
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onRetry, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );

  // ------------------------------------------------------------------------------------------------ the cards

  /// Buyer: this month's money on this phone + the latest two; tap = the full history (own money only).
  Widget _buyerCard(bool te) {
    final m = _mine;
    final items = askodoxItemsFromPhone(_events, m?.places ?? const [], m?.assigned ?? const {}, m?.links ?? const {})
      ..sort((a, b) => b.at.compareTo(a.at));
    final now = DateTime.now();
    final totals = askodoxTotals(items, DateTime(now.year, now.month), DateTime(now.year, now.month + 1),
        rowCategory: m?.rowCategory ?? const {}, payeeCategory: m?.payeeCategory ?? const {});
    final latest = items.where((i) => i.kind == 'payment').take(2).toList();
    return _card(
      key: const Key('askodoxMoneyHomeCard'),
      color: _buyerColor,
      onTap: () => context.push('/money?owner=me&lock=1'),
      title: askodoxWords(te, 'నా డబ్బు · ఈ నెల', 'My money · this month'),
      numbers: [
        (askodoxWords(te, 'వచ్చింది', 'In'), askodoxPaise(totals.inPaise), AskodoxLook.adapt(const Color(0xFF2B8244))),
        (askodoxWords(te, 'పోయింది', 'Out'), askodoxPaise(totals.outPaise), AskodoxLook.adapt(const Color(0xFFCF2F17))),
      ],
      lines: [
        for (final i in latest)
          (i.title.isEmpty ? (askodoxWords(te, 'పేమెంట్', 'Payment')) : i.title, '${i.direction == 'in' ? '+' : '−'}${askodoxPaise(i.amountPaise)}',
              i.direction == 'in' ? AskodoxLook.adapt(const Color(0xFF2B8244)) : AskodoxLook.adapt(const Color(0xFFCF2F17))),
        if (latest.isEmpty)
          (m?.enabled == true
              ? (askodoxWords(te, 'ఇంకా పేమెంట్లు రాలేదు', 'No payments yet'))
              : (askodoxWords(te, 'పేమెంట్ వాయిస్ ఆన్ చేస్తే ఇక్కడ కనిపిస్తాయి', 'Turn on Payment voice to see them here')), '', AskodoxLook.adapt(const Color(0xFF54402D))),
      ],
    );
  }

  /// Buyer page (కొను): what the person buys -- orders, shops they follow, shop updates (money stays in Money).
  Widget _buyerSideCard(bool te) => _card(
        key: const Key('askodoxBuyPageCard'),
        color: _buyerColor,
        onTap: () => context.push('/updates'),
        title: askodoxWords(te, 'కొను — నా ఆర్డర్లు, షాప్‌లు', 'Buy — my orders and shops'),
        numbers: const [],
        lines: [
          (askodoxWords(te, 'ఆర్డర్ల స్థితి, ఫాలో చేసే షాప్‌లు, వాటి అప్‌డేట్స్ — అన్నీ ఇక్కడ.', 'Order status, shops you follow and their updates — all here.'),
              '', AskodoxLook.adapt(const Color(0xFF54402D))),
          (askodoxWords(te, 'డబ్బు, బిల్లులు, ఖాతాలు కింద "మనీ" లో.', 'Money, bills and accounts are under "Money".'), '', AskodoxLook.adapt(const Color(0xFF54402D))),
        ],
      );

  /// Seller: the shop in view (chooser), today's sales / dues / new orders; tap = the shop's full money history.
  Widget _sellerCard(bool te, List<AskodoxJson> shops, AskodoxJson shop, AskodoxJson? hub) {
    final id = '${shop['id']}';
    final staff = '${shop['role']}' != 'owner';
    return _card(
      key: Key(_side ? 'askodoxShopPageCard' : 'askodoxMoneyHomeCard'),
      color: _sellerColor,
      onTap: () => context.push(_side ? askodoxBizRoute(id, 'orders.incoming') : '/money?owner=$id&lock=1'),
      // Owner 2026-11-22: one person can own a shop AND work in another -- each shows that person's side of it.
      title: '${shop['name'] ?? ''}${staff ? (askodoxWords(te, ' · నేను ఇక్కడ సిబ్బంది', ' · I work here')) : ''}',
      numbers: _side
          ? [
              (askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders'), hub == null ? '…' : '${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}',
                  AskodoxLook.adapt(const Color(0xFF0F5E63))),
            ]
          : [
        (askodoxWords(te, 'ఈ రోజు అమ్మకం', 'Today'), hub == null ? '…' : askodoxPaise(askodoxPosInt(askodoxPosMap(hub['sales'])['paise'])),
            AskodoxLook.adapt(const Color(0xFF2B8244))),
        (askodoxWords(te, 'బాకీ', 'Dues'), hub == null ? '…' : askodoxPaise(askodoxPosInt(askodoxPosMap(hub['dues'])['paise'])),
            AskodoxLook.adapt(const Color(0xFFC15315))),
        (askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders'), hub == null ? '…' : '${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}',
            AskodoxLook.adapt(const Color(0xFF0F5E63))),
      ],
      lines: _side
          ? [(askodoxWords(te, 'ఆర్డర్లు, ఐటమ్స్, సిబ్బంది, కస్టమర్లు, సెట్టింగ్స్', 'Orders, items, staff, customers, settings'), '',
              AskodoxLook.adapt(const Color(0xFF54402D)))]
          : const [],
    );
  }

  Widget _shopChips(bool te, List<AskodoxJson> shops, String id) => AskodoxShopChips(
        shops: shops,
        current: id,
        te: te,
        onChoose: _editing
            ? null
            : (sid) {
                setState(() => _page = 0);
                if (_pager.hasClients) _pager.jumpToPage(0);
                unawaited(ref.read(askodoxMoneyShopProvider.notifier).choose(sid));
              },
        onAdd: () => context.push('/me/business?new=1'),
      );

  static const _cardHeight = 150.0;

  Widget _card({
    required Key key,
    required Color color,
    required VoidCallback onTap,
    required String title,
    required List<(String, String, Color)> numbers,
    required List<(String, String, Color)> lines,
    Widget? trailing,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: SizedBox(
          height: _cardHeight - 16,
          child: Material(
            color: AskodoxLook.sheet,
            elevation: 1,
            shadowColor: const Color(0x22000000),
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: key,
              onTap: _editing ? null : onTap,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  color: color,
                  padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Row(children: [
                    Expanded(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AskodoxLook.inkOn(color), fontWeight: FontWeight.w900, fontSize: 15)),
                    ),
                    if (trailing != null) trailing else Icon(Icons.chevron_right_rounded, color: AskodoxLook.inkOn(color)),
                  ]),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        for (final (label, value, c) in numbers)
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(label, style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: c)),
                              ),
                            ]),
                          ),
                      ]),
                      const SizedBox(height: 4),
                      for (final (text, amount, c) in lines)
                        Row(children: [
                          Expanded(
                            child: Text(text,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: _ink)),
                          ),
                          if (amount.isNotEmpty)
                            Text(amount, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: c)),
                        ]),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );

  // ------------------------------------------------------------------------------------------------ the screens

  static const _cols = 4;
  static const _tileHeight = 96.0;
  static const _dotsHeight = 26.0;
  static const _nowHeight = 156.0;

  Widget _launcher({
    required bool te,
    required String? shop,
    required Color color,
    required List<AskodoxLaunchPage> pages,
    required Widget card,
    required bool canEdit,
    List<AskodoxLaunchPage> allPages = const [],
    Widget? oneTouch,
    Widget? banner,
  }) {
    if (_side && _query.trim().isNotEmpty) return _searchResults(te, shop, allPages, color);
    // The person's "keep my order" choice for this side is read once (the now row waits for it).
    if (_side && _nowOffFor != (shop != null)) {
      _nowOff = null;
      unawaited(_readNowOff(shop != null));
    }
    final byId = {for (final p in pages) p.id: p};
    final layout = _layoutFor(shop, [for (final p in pages) p.id]);
    _current = layout;
    _pagesNow = pages;
    // While arranging, the account card's place shows the arranging panel: nothing on the screen moves under the
    // finger (a moved grid would drop a page on the wrong neighbour).
    final editPanel = _editing ? _editBar(te, shop, layout, byId, color) : null;
    return Column(key: Key(_side ? 'askodoxSidePage' : 'askodoxMoneyHome'), children: [
      if (_side && !_editing && askodoxSideTopRowsOn)
        _searchBox(te, onAiOrder: _nowOff == true ? () => unawaited(_setNowOff(shop != null, false)) : null),
      // ONE TOUCH (owner 2026-11-25): the side's everyday jobs on one strip, above the pages.
      if (_side && !_editing && askodoxSideTopRowsOn && oneTouch != null) oneTouch,
      if (!_editing && banner != null) banner,
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          var h = box.maxHeight.isFinite ? box.maxHeight : 600.0;
          List<List<AskodoxLaunchEntry>> fit(double height) => askodoxLaunchScreens(
              layout.entries,
              math.max(1, ((height - _cardHeight - _dotsHeight) / _tileHeight).floor()) * _cols,
              math.max(1, ((height - _dotsHeight) / _tileHeight).floor()) * _cols);
          // ఇప్పుడు ముందు (owner 2026-12-04): ASKODOX's guess of the pages needed now, only when the side's pages do not
          // fit one screen (a short side shows everything at once anyway). The layout below stays the person's own.
          // Owner 2026-12-18: with step groups the pages inside a group are out of sight, so the row shows then too.
          final wantNow = _side &&
              !_editing &&
              _query.trim().isEmpty &&
              _nowOff == false &&
              (fit(h).length > 1 || layout.entries.any((e) => e.isFolder));
          if (wantNow) h = math.max(_tileHeight * 2, h - _nowHeight);
          final firstRows = math.max(1, ((h - _cardHeight - _dotsHeight) / _tileHeight).floor());
          final otherRows = math.max(1, ((h - _dotsHeight) / _tileHeight).floor());
          final firstSlots = firstRows * _cols;
          final slots = otherRows * _cols;
          final screens = askodoxLaunchScreens(layout.entries, firstSlots, slots);
          // While arranging, one empty screen more: a page can be moved to a screen of its own.
          final count = screens.length + (_editing ? 1 : 0);
          final page = _page.clamp(0, count - 1);
          return Stack(children: [
            Column(children: [
              if (wantNow) SizedBox(height: _nowHeight, child: _nowRow(te, shop, pages, color)),
              Expanded(
                child: PageView.builder(
                  key: const Key('askodoxMoneyHomePages'),
                  controller: _pager,
                  itemCount: count,
                  onPageChanged: (p) => setState(() => _page = p),
                  itemBuilder: (context, i) {
                    final entries = i < screens.length ? screens[i] : const <AskodoxLaunchEntry>[];
                    final start = askodoxLaunchScreenStart(i, firstSlots, slots);
                    return _screen(te, shop, layout, byId, entries, start, i == 0 ? (editPanel ?? card) : null, canEdit);
                  },
                ),
              ),
              SizedBox(
                height: _dotsHeight,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < count; i++)
                    AnimatedContainer(
                      key: ValueKey('askodoxMoneyHomeDot-$i'),
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == page ? 18 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                          color: i == page ? color : AskodoxLook.adapt(const Color(0xFF7A5E42)), borderRadius: BorderRadius.circular(4)),
                    ),
                ]),
              ),
            ]),
            // On the other screens "Done" floats (the panel lives on the first screen).
            if (_editing && page > 0)
              Positioned(
                right: 12,
                bottom: _dotsHeight + 6,
                child: FilledButton(
                  key: const Key('askodoxMoneyHomeDoneFloat'),
                  style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color)),
                  onPressed: () => setState(() => _editing = false),
                  child: Text(askodoxWords(te, 'పూర్తి', 'Done')),
                ),
              ),
            // An open folder sits over the screen (like a phone): its pages can be opened, moved inside it, or dragged
            // out onto the screen.
            if (_folderOpen != null) _folderPanel(te, shop, layout, byId, canEdit),
            // Drag a page to the screen's edge: the next / earlier screen comes (like a phone).
            if (_editing) ...[
              Positioned(left: 0, top: 0, bottom: _dotsHeight, width: 22, child: _edgeTarget(-1, count)),
              Positioned(right: 0, top: 0, bottom: _dotsHeight, width: 22, child: _edgeTarget(1, count)),
            ],
          ]);
        }),
      ),
    ]);
  }

  /// "Which page? Search here" (owner 2026-11-23 design): any page of this side, in Money or here.
  /// [onAiOrder]: shown after "keep my order" -- one tap brings ASKODOX's "now first" row back (no extra height).
  Widget _searchBox(bool te, {VoidCallback? onAiOrder}) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          key: const Key('askodoxSidePageSearch'),
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: onAiOrder == null
                ? null
                : IconButton(
                    key: const Key('askodoxSideNowOn'),
                    tooltip: askodoxWords(te, 'AI ఆర్డర్ వాడు', 'Use AI order'),
                    onPressed: onAiOrder,
                    icon: const Icon(Icons.auto_awesome_rounded),
                  ),
            hintText: askodoxWords(te, 'ఏ పేజీ కావాలి? ఇక్కడ వెతకండి', 'Which page? Search here'),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );

  Widget _searchResults(bool te, String? shop, List<AskodoxLaunchPage> all, Color color) {
    final q = _query.trim().toLowerCase();
    final hits = [
      for (final p in all)
        if (p.en.toLowerCase().contains(q) || p.te.contains(q)) p,
    ];
    return Column(key: const Key('askodoxSidePage'), children: [
      _searchBox(te),
      Expanded(
        child: hits.isEmpty
            ? Center(child: Text(askodoxWords(te, 'ఆ పేరుతో పేజీ లేదు', 'No page by that name')))
            : ListView(children: [
                for (final p in hits)
                  ListTile(
                    key: ValueKey('askodoxSidePageHit-${p.id}'),
                    leading: CircleAvatar(backgroundColor: p.color, child: Icon(p.icon, color: AskodoxLook.inkOn(p.color), size: 20)),
                    title: Text(te ? p.te : p.en),
                    subtitle: Text(askodoxMoneySectionIds.contains(p.id) && !askodoxBothSectionIds.contains(p.id) ? (askodoxWords(te, 'మనీ లో', 'in Money')) : (askodoxWords(te, 'ఈ పేజీలో', 'on this page'))),
                    onTap: () => _open(p, shop),
                  ),
              ]),
      ),
    ]);
  }

  Widget _edgeTarget(int step, int count) => DragTarget<String>(
        onWillAcceptWithDetails: (_) {
          _edge?.cancel();
          _edge = Timer(const Duration(milliseconds: 550), () {
            final next = (_page + step).clamp(0, count - 1);
            if (next != _page && _pager.hasClients) {
              _pager.animateToPage(next, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
            }
          });
          return false;
        },
        onLeave: (_) => _edge?.cancel(),
        builder: (context, _, __) => const SizedBox.expand(),
      );

  Widget _screen(bool te, String? shop, AskodoxLaunchLayout layout, Map<String, AskodoxLaunchPage> byId,
      List<AskodoxLaunchEntry> entries, int start, Widget? card, bool canEdit) {
    final grid = GridView(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: _cols, mainAxisExtent: _tileHeight),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        for (final e in entries) _tile(te, shop, layout, byId, e, canEdit),
      ],
    );
    // Dropping on the empty part of a screen puts the page at the end of that screen.
    final body = DragTarget<String>(
      // Not over the page's own (now empty) place on the screen: a press-and-release never moves it. A page from a
      // folder may land anywhere.
      onWillAcceptWithDetails: (d) =>
          _editing && (layout.folderOf(d.data) != null || !(_tileBoxes[d.data]?.contains(d.offset) ?? false)),
      onAcceptWithDetails: (d) {
        final base = _loosen(layout, d.data);
        final from = base.indexOf(d.data);
        var to = start + entries.length;
        if (from >= 0 && from < to) to -= 1;
        _change(shop, base.move(d.data, to));
      },
      builder: (context, _, __) => grid,
    );
    return Column(children: [
      if (card != null) card,
      Expanded(child: body),
    ]);
  }

  // ------------------------------------------------------------------------------------------------ tiles

  /// A page dragged out of a folder becomes a page on the screen first (where its folder was).
  AskodoxLaunchLayout _loosen(AskodoxLaunchLayout l, String id) => l.folderOf(id) != null ? l.takeOut(id) : l;

  Widget _tile(bool te, String? shop, AskodoxLaunchLayout layout, Map<String, AskodoxLaunchPage> byId, AskodoxLaunchEntry e,
      bool canEdit) {
    final face = _face(te, byId, e);
    final keyName = e.isFolder ? null : byId[e.page]?.keyName;
    final tile = InkWell(
      key: ValueKey('askodoxMoneyTile-${e.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        if (e.isFolder) {
          setState(() => _folderOpen = e.folder);
        } else {
          _open(byId[e.page]!, shop);
        }
      },
      child: keyName == null ? face : KeyedSubtree(key: ValueKey(keyName), child: face),
    );
    final target = DragTarget<String>(
      onWillAcceptWithDetails: (d) => _editing && d.data != e.id,
      onAcceptWithDetails: (d) => _dropOnTile(te, shop, layout, e, d),
      builder: (context, candidates, _) => _Measured(
        id: e.id,
        boxes: _tileBoxes,
        child: AnimatedScale(
          scale: candidates.isNotEmpty ? 1.12 : 1,
          duration: const Duration(milliseconds: 120),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: tile),
            if (_editing && !e.isFolder) _hideBadge(shop, layout, e.page!),
            if (!_editing && !e.isFolder && _soon(byId[e.page], shop)) _soonBadge(e.page!),
          ]),
        ),
      ),
    );
    if (!canEdit) return target;
    return _lift(
      id: e.id,
      face: face,
      child: target,
      onMenu: () {
        if (e.isFolder) {
          unawaited(_folderMenu(te, shop, e));
        } else {
          unawaited(_pageMenu(te, shop, byId[e.page]!));
        }
      },
    );
  }

  /// Early Access (owner 2026-12-09): a page still being built carries a 🚧 digging badge; opening it asks the
  /// person how they want it (`/soon`). Payment voice is never one of them.
  bool _soon(AskodoxLaunchPage? page, String? shop) {
    if (page == null || page.action == 'voice' || page.route == null) return false;
    return askodoxEarlyAccessSoon(page.pinRoute(shop));
  }

  Widget _soonBadge(String page) => Positioned(
        top: 0,
        right: 6,
        child: IgnorePointer(
          child: Container(
            key: ValueKey('askodoxMoneyTileSoon-$page'),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
                color: AskodoxLook.warnBg,
                shape: BoxShape.circle,
                border: Border.all(color: AskodoxLook.accent, width: 1.5)),
            child: Icon(Icons.construction_rounded, size: 15, color: AskodoxLook.warnStrong),
          ),
        ),
      );

  Widget _hideBadge(String? shop, AskodoxLaunchLayout layout, String page) => Positioned(
        top: 0,
        right: 6,
        child: GestureDetector(
          key: ValueKey('askodoxMoneyTileHide-$page'),
          onTap: () => _change(shop, layout.hide(page)),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFF54402D)), shape: BoxShape.circle),
            child: Icon(Icons.remove_rounded, size: 16, color: AskodoxLook.sheet),
          ),
        ),
      );

  void _dropOnTile(bool te, String? shop, AskodoxLaunchLayout layout, AskodoxLaunchEntry e, DragTargetDetails<String> d) {
    // Back onto its own folder: it stays inside.
    if (e.isFolder && e.children.contains(d.data)) return;
    // Owner 2026-11-23: a page dropped on another page takes THAT place (the rest shift) -- it never becomes a group.
    // Folders are made only from the page's menu. Only a folder the person already made takes a page dropped on its
    // middle; its left / right quarter = beside it.
    var zone = 'middle';
    final r = _tileBoxes[e.id];
    if (r != null) {
      final x = d.offset.dx - r.left;
      if (x < r.width * .25) zone = 'before';
      if (x > r.width * .75) zone = 'after';
    }
    final base = _loosen(layout, d.data);
    final dragged = base.entry(d.data);
    if (dragged == null || base.entry(e.id) == null) {
      _change(shop, base);
      return;
    }
    if (!e.isFolder || dragged.isFolder) {
      _change(shop, base.placeAt(d.data, e.id));
      return;
    }
    if (zone == 'middle') {
      _change(shop, base.combine(d.data, e.id, newFolderId: e.folder!, name: e.name));
      return;
    }
    final from = base.indexOf(d.data);
    var to = base.indexOf(e.id) + (zone == 'after' ? 1 : 0);
    if (from < to) to -= 1;
    _change(shop, base.move(d.data, to));
  }

  /// Press and hold lifts a page / folder. Moving it = arranging; letting go where it was = its menu.
  Widget _lift({
    required String id,
    required Widget face,
    required Widget child,
    required VoidCallback onMenu,
    bool inFolder = false,
  }) =>
      LongPressDraggable<String>(
        data: id,
        delay: _editing ? const Duration(milliseconds: 150) : const Duration(milliseconds: 450),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => unawaited(HapticFeedback.mediumImpact().catchError((Object _) {})),
        onDragUpdate: (d) {
          final home = _tileBoxes[id];
          final away = home == null || !home.inflate(10).contains(d.globalPosition);
          if (away && !_editing) setState(() => _editing = true);
          if (inFolder && away && !_folderLeaving) {
            final panel = _panelRect();
            if (panel == null || !panel.contains(d.globalPosition)) setState(() => _folderLeaving = true);
          }
        },
        onDraggableCanceled: (_, offset) {
          final home = _tileBoxes[id];
          final stayed = home != null && home.inflate(10).contains(offset);
          final wasEditing = _editing;
          _endDrag();
          if (stayed && !wasEditing) onMenu();
        },
        onDragCompleted: _endDrag,
        feedback: Transform.translate(
          offset: const Offset(-36, -40),
          child: Material(color: Colors.transparent, child: SizedBox(width: 78, height: _tileHeight, child: face)),
        ),
        childWhenDragging: Opacity(opacity: .3, child: face),
        child: child,
      );

  void _endDrag() {
    _edge?.cancel();
    if (!mounted || !_folderLeaving) return;
    setState(() {
      _folderOpen = null;
      _folderLeaving = false;
    });
  }

  Rect? _panelRect() {
    final box = _panelKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Each tile's place on the screen (for "beside it" vs "on it" drops).
  final Map<String, Rect> _tileBoxes = {};

  Widget _pageFace(bool te, AskodoxLaunchPage p, {double size = 56}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(size * .29)),
            child: Icon(p.icon, color: AskodoxLook.inkOn(p.color), size: size / 2),
          ),
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(p.label(te),
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, height: 1.15, fontWeight: FontWeight.w700, color: _ink)),
          ),
        ]),
      );

  Widget _face(bool te, Map<String, AskodoxLaunchPage> byId, AskodoxLaunchEntry e) {
    if (!e.isFolder) return _pageFace(te, byId[e.page]!);
    final label = e.name.isEmpty ? askodoxLaunchFolderName(e.folder!, te) : e.name;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(children: [
        Container(
          width: 56,
          height: 56,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(16)),
          child: GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              for (final c in e.children.take(4))
                if (byId[c] != null)
                  Container(
                    decoration: BoxDecoration(color: byId[c]!.color, borderRadius: BorderRadius.circular(5)),
                    child: Icon(byId[c]!.icon, size: 12, color: AskodoxLook.inkOn(byId[c]!.color)),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, height: 1.15, fontWeight: FontWeight.w700, color: _ink)),
        ),
      ]),
    );
  }

  // ------------------------------------------------------------------------------------------------ an open folder

  Widget _folderPanel(bool te, String? shop, AskodoxLaunchLayout layout, Map<String, AskodoxLaunchPage> byId, bool canEdit) {
    final f = layout.entry('f:$_folderOpen');
    if (f == null) {
      // Its last pages went out: the folder is gone.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _folderOpen != null && !_folderLeaving) setState(() => _folderOpen = null);
      });
      return const SizedBox.shrink();
    }
    final name = f.name.isEmpty ? askodoxLaunchFolderName(f.folder!, te) : f.name;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: _folderLeaving,
        child: AnimatedOpacity(
          opacity: _folderLeaving ? 0 : 1,
          duration: const Duration(milliseconds: 150),
          child: Stack(children: [
            Positioned.fill(
              child: GestureDetector(
                key: const Key('askodoxMoneyFolderClose'),
                onTap: () => setState(() => _folderOpen = null),
                child: const ColoredBox(color: Color(0x66000000)),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Material(
                  key: _panelKey,
                  color: AskodoxLook.sheet,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(24),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
                    child: Column(key: ValueKey('askodoxMoneyFolder-${f.folder}'), mainAxisSize: MainAxisSize.min, children: [
                      Row(children: [
                        const SizedBox(width: 40),
                        Expanded(
                          child: Text(name,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: _ink)),
                        ),
                        IconButton(
                          key: const Key('askodoxMoneyFolderRename'),
                          tooltip: askodoxWords(te, 'పేరు మార్చు', 'Rename'),
                          icon: const Icon(Icons.edit_rounded, size: 20),
                          onPressed: () => _rename(te, shop, f),
                        ),
                      ]),
                      Text(
                          askodoxWords(te, 'పట్టుకుని బయటకు లాగితే పేజీ స్క్రీన్ మీదకు వస్తుంది; లోపలే లాగితే వరుస మారుతుంది.', 'Hold and drag a page out to put it on the screen; inside the folder to change its place.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                      const SizedBox(height: 6),
                      // A step group can hold up to ten pages: on a small screen the folder scrolls instead of overflowing.
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                        child: GridView(
                        key: const Key('askodoxMoneyFolderGrid'),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: _cols, mainAxisExtent: _tileHeight),
                        shrinkWrap: true,
                        children: [
                          for (final (i, c) in f.children.indexed)
                            if (byId[c] != null)
                              _folderTile(te, shop, layout, byId[c]!, f, i, canEdit,
                                  step: f.children.take(i).where((x) => byId[x] != null).length + 1),
                        ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _folderTile(bool te, String? shop, AskodoxLaunchLayout layout, AskodoxLaunchPage p, AskodoxLaunchEntry f, int index,
      bool canEdit, {int step = 0}) {
    final face = _pageFace(te, p);
    final tile = InkWell(
      key: ValueKey('askodoxMoneyFolderPage-${p.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        if (_editing) return;
        setState(() => _folderOpen = null);
        _open(p, shop);
      },
      child: p.keyName == null ? face : KeyedSubtree(key: ValueKey<String>(p.keyName!), child: face),
    );
    final target = DragTarget<String>(
      // Another page of this folder = a new place inside it; a page from the screen = into this folder here.
      onWillAcceptWithDetails: (d) => d.data != p.id && !d.data.startsWith('f:'),
      onAcceptWithDetails: (d) => _change(shop, layout.moveInFolder(f.folder!, d.data, index)),
      builder: (context, candidates, _) => _Measured(
        id: p.id,
        boxes: _tileBoxes,
        child: AnimatedScale(
          scale: candidates.isNotEmpty ? 1.1 : 1,
          duration: const Duration(milliseconds: 120),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: tile),
            // Owner 2026-12-18: inside a step group the pages carry their step (1, 2, 3 ...) in the order the job is done.
            if (!_editing && step > 0 && askodoxNumberedStepFolders.contains(f.folder))
              Positioned(
                left: 4,
                top: 2,
                child: Container(
                  key: ValueKey('askodoxMoneyStep-${p.id}'),
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AskodoxLook.accentText, shape: BoxShape.circle),
                  child: Text('$step',
                      style: const TextStyle(color: AskodoxLook.paperWhite, fontSize: 12, fontWeight: FontWeight.w900)),
                ),
              ),
            if (_editing) _hideBadge(shop, layout, p.id),
          ]),
        ),
      ),
    );
    if (!canEdit) return target;
    return _lift(id: p.id, face: face, child: target, inFolder: true, onMenu: () => unawaited(_pageMenu(te, shop, p)));
  }

  // ------------------------------------------------------------------------------------------------ menus

  Future<String?> _menu(Rect? at, List<(String, IconData, String)> items) {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final rect = at ?? Rect.fromCenter(center: overlay.size.center(Offset.zero), width: 1, height: 1);
    return showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      items: [
        for (final (id, icon, text) in items)
          PopupMenuItem(
            value: id,
            key: ValueKey('askodoxMoneyMenu-$id'),
            child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 10), Flexible(child: Text(text))]),
          ),
      ],
    );
  }

  /// A page's own menu: put it above the Home chat (one of the same five shortcuts for everyone), move, take it out of
  /// its folder, hide.
  Future<void> _pageMenu(bool te, String? shop, AskodoxLaunchPage page) async {
    final pinId = 'money:${shop ?? 'me'}:${page.id}';
    final mine = AskodoxChatPin(id: pinId, route: page.pinRoute(shop), en: page.en, te: page.te);
    final pinned = ref.read(askodoxChatPinsProvider).pins.any((p) => p.samePageAs(mine));
    final inFolder = _current.folderOf(page.id) != null;
    final choice = await _menu(_tileBoxes[page.id], [
      ('pin', Icons.push_pin_rounded,
          pinned ? (askodoxWords(te, 'హోమ్ చాట్ షార్ట్‌కట్ (మార్చు / తీసేయి)', 'Home chat shortcut (move / remove)')) : (askodoxWords(te, 'హోమ్ చాట్ పైన పెట్టు', 'Put above the Home chat'))),
      ('arrange', Icons.open_with_rounded, askodoxWords(te, 'జరుపు', 'Move')),
      if (!inFolder) ('folder', Icons.create_new_folder_rounded, askodoxWords(te, 'ఫోల్డర్‌లో పెట్టు', 'Put in a folder')),
      if (inFolder) ('out', Icons.north_east_rounded, askodoxWords(te, 'ఫోల్డర్ నుంచి బయటకు', 'Take out of the folder')),
      ('hide', Icons.visibility_off_outlined, askodoxWords(te, 'దాచు', 'Hide')),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'pin':
        await askodoxOfferChatPin(context, mine);
      case 'arrange':
        setState(() => _editing = true);
      case 'folder':
        await _folderSheet(te, shop, page);
      case 'out':
        _change(shop, _current.takeOut(page.id));
      case 'hide':
        _change(shop, _current.hide(page.id));
    }
  }

  /// Folders are the person's own choice, made here (never by a drop): into a folder they already have, or a new one
  /// with another page.
  Future<void> _folderSheet(bool te, String? shop, AskodoxLaunchPage page) async {
    final byId = {for (final p in _pagesNow) p.id: p};
    final layout = _current;
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text(te ? '"${page.label(te)}" ని దేనితో కలిపి ఫోల్డర్ చేయాలి?' : 'Put "${page.label(te)}" in a folder with…',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          for (final e in layout.entries)
            if (e.isFolder)
              ListTile(
                key: ValueKey('askodoxMoneyFolderPick-${e.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_rounded),
                title: Text(e.name.isEmpty ? askodoxLaunchFolderName(e.folder!, te) : e.name),
                onTap: () => Navigator.pop(sheet, e.id),
              )
            else if (e.page != page.id && byId[e.page] != null)
              ListTile(
                key: ValueKey('askodoxMoneyFolderPick-${e.id}'),
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: byId[e.page]!.color, borderRadius: BorderRadius.circular(10)),
                  child: Icon(byId[e.page]!.icon, color: AskodoxLook.inkOn(byId[e.page]!.color), size: 20),
                ),
                title: Text(byId[e.page]!.label(te)),
                onTap: () => Navigator.pop(sheet, e.id),
              ),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    final now = _current;
    if (pick.startsWith('f:')) {
      _change(shop, now.addToFolder(pick.substring(2), page.id));
    } else {
      _change(
        shop,
        now.combine(page.id, pick,
            newFolderId: 'u${DateTime.now().microsecondsSinceEpoch}', name: askodoxWords(te, 'కొత్త ఫోల్డర్', 'New folder')),
      );
    }
  }

  Future<void> _folderMenu(bool te, String? shop, AskodoxLaunchEntry f) async {
    final choice = await _menu(_tileBoxes[f.id], [
      ('open', Icons.folder_open_rounded, askodoxWords(te, 'తెరువు', 'Open')),
      ('rename', Icons.edit_rounded, askodoxWords(te, 'పేరు మార్చు', 'Rename')),
      ('ungroup', Icons.unfold_more_rounded, askodoxWords(te, 'ఫోల్డర్ విడదీయి (పేజీలు బయటకు)', 'Ungroup (pages back out)')),
      ('arrange', Icons.open_with_rounded, askodoxWords(te, 'జరుపు', 'Move')),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        setState(() => _folderOpen = f.folder);
      case 'rename':
        await _rename(te, shop, f);
      case 'ungroup':
        _change(shop, _current.ungroup(f.folder!));
      case 'arrange':
        setState(() => _editing = true);
    }
  }

  Future<void> _rename(bool te, String? shop, AskodoxLaunchEntry f) async {
    final box = TextEditingController(text: f.name.isEmpty ? askodoxLaunchFolderName(f.folder!, te) : f.name);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'ఫోల్డర్ పేరు', 'Folder name')),
        content: TextField(
          key: const Key('askodoxMoneyFolderName'),
          controller: box,
          autofocus: true,
          maxLength: 30,
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
            key: const Key('askodoxMoneyFolderNameSave'),
            onPressed: () => Navigator.pop(d, box.text),
            child: Text(askodoxWords(te, 'సేవ్', 'Save')),
          ),
        ],
      ),
    );
    if (name == null || !mounted) return;
    _change(shop, _current.rename(f.folder!, name));
  }

  // ------------------------------------------------------------------------------------------------ opening

  void _open(AskodoxLaunchPage page, String? shop) {
    if (_editing) return;
    if (page.action == 'voice') {
      unawaited(askodoxOpenPaymentVoice(context, businessId: shop));
      return;
    }
    final route = page.route;
    if (route == null) return;
    // Counted on the phone so the ☰ menu can ASK to keep a much-used page at the top (owner 2026-12-01).
    ref.read(askodoxPageUseProvider.notifier)
        .used(AskodoxChatPin(id: 'money:${shop ?? 'me'}:${page.id}', route: page.pinRoute(shop), en: page.en, te: page.te));
    // A bottom-bar tab is switched to, never stacked on top.
    if (route == '/updates' || route == '/profile') {
      context.go(route);
    } else {
      context.push(route);
    }
  }

  // ------------------------------------------------------------------------------------------------ arranging

  Widget _editBar(bool te, String? shop, AskodoxLaunchLayout layout, Map<String, AskodoxLaunchPage> byId, Color color) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: SizedBox(
          height: _cardHeight - 16,
          child: Container(
        key: const Key('askodoxMoneyHomeEditBar'),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(18)),
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(askodoxWords(te, 'సర్దుతున్నారు', 'Arranging'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w900, color: color, fontSize: 15)),
            ),
            FilledButton(
              key: const Key('askodoxMoneyHomeDone'),
              style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color), visualDensity: VisualDensity.compact),
              onPressed: () => setState(() => _editing = false),
              child: Text(askodoxWords(te, 'పూర్తి', 'Done')),
            ),
          ]),
          // A narrow phone wraps these instead of squeezing the title.
          Wrap(spacing: 4, children: [
            TextButton(
              key: const Key('askodoxMoneyHomeHidden'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: layout.hidden.isEmpty ? null : () => _hiddenSheet(te, shop, byId),
              child: Text(te ? 'దాచినవి (${layout.hidden.length})' : 'Hidden (${layout.hidden.length})'),
            ),
            TextButton(
              key: const Key('askodoxMoneyHomeReset'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                    content: Text(askodoxWords(te, 'మొదట ఉన్నట్టు పెట్టాలా? మీ ఫోల్డర్లు, వరుస పోతాయి.', 'Put the screen back as it came? Your folders and order go.')),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
                      FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
                    ],
                  ),
                );
                if (ok == true) _change(shop, null);
              },
              child: Text(askodoxWords(te, 'మొదటిలా', 'Reset')),
            ),
          ]),
          Text(
              askodoxWords(te, 'పట్టుకుని లాగండి: ఎక్కడ వదిలితే అక్కడే ఉంటుంది, మిగతావి జరుగుతాయి. అంచుకి = తర్వాతి స్క్రీన్. ఫోల్డర్: నొక్కి పట్టి వదిలి "ఫోల్డర్‌లో పెట్టు". "−" = దాచు.', 'Hold and drag: it stays where you drop it, the others shift. Edge = next screen. Folder: press, hold, let go → "Put in a folder". "−" = hide.'),
              style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
        ])),
          ),
        ),
      );

  Future<void> _hiddenSheet(bool te, String? shop, Map<String, AskodoxLaunchPage> byId) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
          final layout = _layoutFor(shop, byId.keys.toList());
          return SafeArea(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              Text(askodoxWords(te, 'దాచిన పేజీలు', 'Hidden pages'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
              const SizedBox(height: 6),
              if (layout.hidden.isEmpty) Text(askodoxWords(te, 'ఏమీ లేవు', 'None')),
              for (final id in layout.hidden)
                if (byId[id] != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(color: byId[id]!.color, borderRadius: BorderRadius.circular(10)),
                      child: Icon(byId[id]!.icon, color: AskodoxLook.inkOn(byId[id]!.color), size: 20),
                    ),
                    title: Text(byId[id]!.label(te)),
                    trailing: TextButton(
                      key: ValueKey('askodoxMoneyRestore-$id'),
                      onPressed: () {
                        _change(shop, layout.restore(id));
                        setSheet(() {});
                      },
                      child: Text(askodoxWords(te, 'తిరిగి పెట్టు', 'Bring back')),
                    ),
                  ),
            ]),
          );
        }),
      );
}

/// Measures where its tile sits on the screen.
class _Measured extends StatefulWidget {
  const _Measured({required this.id, required this.boxes, required this.child});
  final String id;
  final Map<String, Rect> boxes;
  final Widget child;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        widget.boxes[widget.id] = box.localToGlobal(Offset.zero) & box.size;
      }
    });
    return widget.child;
  }
}

/// Owner 2026-12-18: the shops sat inside a switch menu ("నా బిజినెస్‌లు"). Now every shop -- owned first, then where the
/// person works -- and "+ new shop" sit in view on one row: one tap changes the shop.
class AskodoxShopChips extends StatelessWidget {
  const AskodoxShopChips({
    super.key,
    required this.shops,
    required this.current,
    required this.te,
    required this.onChoose,
    required this.onAdd,
  });

  final List<AskodoxJson> shops;
  final String current;
  final bool te;
  final ValueChanged<String>? onChoose;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final owned = [for (final s in shops) if ('${s['role']}' == 'owner') s];
    final working = [for (final s in shops) if ('${s['role']}' != 'owner') s];
    Widget heading(String text) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF54402D)))));
    Widget chip(AskodoxJson s) {
      final sid = '${s['id']}';
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          key: ValueKey('askodoxMoneyShop-$sid'),
          label: Text('${s['name'] ?? ''}', style: TextStyle(fontWeight: sid == current ? FontWeight.w900 : FontWeight.w600)),
          selected: sid == current,
          visualDensity: VisualDensity.compact,
          onSelected: onChoose == null || sid == current ? null : (_) => onChoose!(sid),
        ),
      );
    }

    return SingleChildScrollView(
      key: const Key('askodoxMoneyShopChooser'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Row(children: [
        if (owned.isNotEmpty) heading(askodoxWords(te, 'నా బిజినెస్‌లు', 'My businesses')),
        for (final s in owned) chip(s),
        if (working.isNotEmpty) heading(askodoxWords(te, 'నేను పనిచేసే చోట్లు', 'Where I work')),
        for (final s in working) chip(s),
        ActionChip(
          key: const Key('askodoxMoneyShopAdd'),
          avatar: const Icon(Icons.add_rounded, size: 18),
          label: Text(askodoxWords(te, 'కొత్త షాప్', 'Add a shop')),
          visualDensity: VisualDensity.compact,
          onPressed: onAdd,
        ),
      ]),
    );
  }
}
