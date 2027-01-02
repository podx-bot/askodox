import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/back_arrow.dart';
import '../../shared/widgets/header_menu.dart' show askodoxRestoreChatPrefix, askodoxRunMenuChoice;
import '../../shared/widgets/page_use.dart' show askodoxChatStarsProvider;
import '../agents/agent_picker.dart' show askodoxShopPagesProvider, askodoxSidePagesProvider;
import '../business/presentation/biz_hub.dart' show askodoxBizAllowed;
import '../home/application/conversation_archive.dart' show askodoxConversationArchiveProvider;
import '../home/application/saved_options.dart' show askodoxSavedOptionsProvider;
import '../home/domain/shopping_mode.dart';
import '../money_home/money_home_pages.dart' show AskodoxLaunchPage;
import '../money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../pos/data/pos_payment_alerts.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/money_ledger.dart';
import '../pos/domain/pos_money.dart' show askodoxShortPaise;
import '../pos/presentation/pos_common.dart' show askodoxPosSnack;
import '../steps/presentation/step_kit.dart' show AskodoxStepOlder;
import 'history_data.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/ui/mode_names.dart';
import '../../shared/widgets/side_tag.dart';

/// `/me/history`: "చరిత్ర అంతా" of the menu. Chats, bills, payments, orders of the side in view, by day.
class AskodoxHistoryScreen extends ConsumerStatefulWidget {
  const AskodoxHistoryScreen({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;

  @override
  ConsumerState<AskodoxHistoryScreen> createState() => _AskodoxHistoryScreenState();
}

/// What can fail on its own; the rest of the page still shows. [shop] = which shop this is did not come.
enum _Source { shop, bills, payments, orders }

/// Whose list this is, and the parts the owner's ticks let this person see (the same pages the work button offers).
typedef _For = ({bool mine, bool seller, String? shop, bool signedIn, bool noAnswer, bool bills, bool payments, bool orders});

class _AskodoxHistoryScreenState extends ConsumerState<AskodoxHistoryScreen> {
  static const _firstDays = 7, _moreDays = 30, _mostDays = 370;

  AskodoxHistoryKind? _kind; // null = everything

  /// Whose rows (owner 2026-12-30): null = Me and My Business together, else that side alone.
  bool? _view;
  late final bool _both = AskodoxLook.fresh;
  int _days = _firstDays;
  bool _finding = false, _loading = true;
  final _find = TextEditingController();
  Timer? _typed;
  List<AskodoxHistoryItem> _bills = const [], _payments = const [], _orders = const [];

  /// The shop's bills of any date the server found for the word typed.
  List<AskodoxHistoryItem> _found = const [];
  bool _searching = false;
  int _search = 0;
  Map<String, int> _sales = const {};
  Set<_Source> _failed = const {};

  /// Older rows left out by the server's own limits: bills (a search still finds them), the rest.
  bool _cutBills = false, _cutRest = false;

  /// The server keeps payments it heard this long.
  static const _paymentDays = 90;
  _For? _for;
  int _turn = 0;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _words => _find.text.trim().toLowerCase();

  @override
  void dispose() {
    _typed?.cancel();
    _find.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final who = _for;
    if (who == null) return;
    final shop = who.shop;
    final turn = ++_turn;
    final te = _te;
    final repo = ref.read(askodoxPosRepositoryProvider);
    final now = widget.clock();
    final from = DateTime(now.year, now.month, now.day - _days + 1);
    // Each side's own misses: the other side's rows come all the same.
    final missedShop = <_Source>{}, missedMine = <_Source>{};
    var failed = missedShop;
    // A person the owner did not let see something is not an error: that part is just not there.
    Future<T?> part<T>(_Source? source, Future<T> Function() read) async {
      try {
        return await read();
      } on AskodoxPosException catch (e) {
        if (source != null && e.kind != 'permission' && e.kind != 'not_found') failed.add(source);
      } catch (_) {
        if (source != null) failed.add(source);
      }
      return null;
    }

    var bills = const <AskodoxHistoryItem>[], payments = const <AskodoxHistoryItem>[], orders = const <AskodoxHistoryItem>[];
    var sales = const <String, int>{};
    var cutBills = false, cutRest = false;
    if (who.noAnswer) {
      failed.add(_Source.shop);
    }
    if (!who.noAnswer && who.seller && shop != null) {
      await Future.wait<void>([
        if (who.bills) part(_Source.bills, () async {
          final d = await repo.billHistory(shop, from: askodoxDay(from), to: askodoxDay(now));
          cutBills = d['more'] == true;
          bills = [...bills, ...askodoxHistoryShopBills(askodoxPosList(d['bills']), shop, te)];
        }),
        if (who.payments) part(_Source.payments, () async {
          final d = await repo.paymentEvents(shop, since: from.toUtc().toIso8601String(), limit: 500);
          if (_days > _paymentDays || askodoxPosList(d['events']).length >= 500) cutRest = true;
          payments = [...payments, ...askodoxHistoryPayments(
              askodoxItemsFromShopAlerts(askodoxPosList(d['events'])), '/me/payment-alerts/$shop/history', te, shop: true)];
        }),
        if (who.orders) part(_Source.orders, () async {
          final lanes = await Future.wait([repo.deskOrders(shop), repo.deskOrders(shop, lane: 'done')]);
          final all = [for (final l in lanes) ...askodoxPosList(l['orders'])];
          if (all.length >= 300) cutRest = true; // the server reads the newest 300
          orders = [...orders, ...askodoxHistoryOrders(all, te, shop: shop)];
        }),
        part(null, () async {
          if (!askodoxBizAllowed('reports', await repo.business(shop))) return;
          final both = await Future.wait([
            part(null, () => repo.hub(shop)),
            part(null, () => repo.hubMonth(shop)),
          ]);
          sales = askodoxHistorySales(both[0], both[1]);
        }),
      ]);
    }
    void show({required bool all}) {
      setState(() {
        // A part that failed now keeps what was read before.
        List<AskodoxHistoryItem> sided(_Source s, List<AskodoxHistoryItem> now, List<AskodoxHistoryItem> before) => [
              ...now,
              if (missedShop.contains(s)) ...before.where((i) => i.seller),
              if (missedMine.contains(s)) ...before.where((i) => !i.seller),
            ];
        _bills = sided(_Source.bills, bills, _bills);
        _payments = sided(_Source.payments, payments, _payments);
        _orders = sided(_Source.orders, orders, _orders);
        _sales = sales;
        _failed = {...missedShop, ...missedMine};
        _cutBills = cutBills;
        _cutRest = cutRest;
        if (all) _loading = false;
      });
    }

    if (who.mine && who.seller && _loading) {
      if (!mounted || turn != _turn) return;
      show(all: false); // the shop's rows do not wait for the person's own
    }
    failed = missedMine;
    if (who.mine) {
      await Future.wait<void>([
        part(_Source.payments, () async {
          final mine = await AskodoxMyPhoneAlerts.load();
          final events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
          payments = [...payments, ...askodoxHistoryPayments(
              // A row with no direction = heard for a shop: not this person's own money.
              askodoxItemsFromPhone(events.where((e) => e['direction'] != null), mine.places, mine.assigned, mine.links,
                  labelToPackage: {for (final e in mine.apps.entries) e.value: e.key}),
              '/money?owner=me&lock=1',
              te)];
        }),
        if (who.signedIn) ...[
          part(_Source.bills, () async {
            final all = await repo.myBills();
            if (all.length >= 60) cutRest = true;
            bills = [...bills, ...askodoxHistoryMyBills(all, te)];
          }),
          part(_Source.orders, () async {
            final all = await repo.deskMine();
            if (all.length >= 20) cutRest = true;
            orders = [...orders, ...askodoxHistoryOrders(all, te)];
          }),
        ],
      ]);
    }
    if (!mounted || turn != _turn) return;
    show(all: true);
  }

  bool _askingBills = false;

  /// One answer holds 300 bills: a tap brings the ones before them, from the last one here on.
  Future<void> _moreBills() async {
    final shop = _for?.shop;
    final last = _bills.where((b) => b.seller).lastOrNull;
    if (shop == null || last == null || _askingBills) return;
    final turn = _turn;
    final now = widget.clock();
    setState(() => _askingBills = true);
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).olderBills(shop,
          skip: _bills.where((b) => b.seller).length, before: last.id.substring('bill:'.length), from: askodoxDay(DateTime(now.year, now.month, now.day - _days + 1)), to: askodoxDay(now));
      if (!mounted || turn != _turn) return;
      final have = {for (final b in _bills) b.id};
      setState(() {
        _bills = [..._bills, ...askodoxHistoryShopBills(askodoxPosList(d['bills']), shop, _te).where((b) => !have.contains(b.id))];
        _cutBills = d['more'] == true && (d['before'] != null || d['skipped'] != null);
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _askingBills = false);
    }
  }

  void _reload() {
    setState(() => _loading = true);
    unawaited(_again());
  }

  /// Which shop it is may be what did not come: that is asked first, and a new answer reads everything by itself.
  Future<void> _again() async {
    if (_both && ref.read(askodoxMyShopsProvider).hasError) ref.invalidate(askodoxMyShopsProvider);
    if (_for?.noAnswer ?? false) {
      setState(() => _for = null);
      ref.invalidate(askodoxMyShopsProvider);
      return;
    }
    await _load();
  }

  /// A bill of any date is found by the server; everything else is looked for in what is already here.
  void _onType(String _) {
    _typed?.cancel();
    final who = _for;
    final shop = who?.shop;
    final ask = ++_search;
    final words = _words;
    setState(() {
      _found = const [];
      _searching = false;
    });
    if (words.isEmpty || who == null || shop == null || !who.bills) return;
    setState(() => _searching = true);
    _typed = Timer(const Duration(milliseconds: 450), () async {
      var found = const <AskodoxHistoryItem>[];
      try {
        final d = await ref.read(askodoxPosRepositoryProvider).billHistory(shop, q: words);
        if (mounted) found = askodoxHistoryShopBills(askodoxPosList(d['bills']), shop, _te);
      } catch (_) {} // what is here still shows
      if (!mounted || ask != _search) return;
      setState(() {
        _found = found;
        _searching = false;
      });
    });
  }

  void _closeFind() {
    _typed?.cancel();
    _search++;
    setState(() {
      _finding = _searching = false;
      _found = const [];
      _find.clear();
    });
  }

  Future<void> _open(AskodoxHistoryItem i) async {
    if (i.open.startsWith(askodoxRestoreChatPrefix)) {
      await askodoxRunMenuChoice(context, ref, i.open, te: _te);
      return;
    }
    await context.push(i.open);
    if (mounted) unawaited(_load()); // paid, cancelled, received there
  }

  /// The business's own name beside its row; an old chat that only says "the shop's side" keeps that word.
  String _nameOf(AskodoxHistoryItem i) {
    final id = i.shop.isNotEmpty || i.kind == AskodoxHistoryKind.chat ? i.shop : _for?.shop ?? '';
    for (final s in ref.read(askodoxMyShopsProvider).valueOrNull ?? const <AskodoxJson>[]) {
      if (id.isNotEmpty && '${s['id']}' == id) return '${s['name'] ?? ''}';
    }
    return '';
  }

  void _clear() {
    _bills = _payments = _orders = _found = const [];
    _sales = const {};
    _failed = const {};
    _cutBills = _cutRest = false;
    _loading = true;
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final stands = ref.watch(askodoxSellerModeProvider);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final view = _both ? _view : stands;
    final side = ref.watch(stands || view == false ? askodoxSidePagesProvider : askodoxShopPagesProvider);
    // Both sides asked for and no shop there: only the person's own rows, and nothing is missing.
    final seller = view ?? (stands || (signedIn && !side.hasError && !(side.valueOrNull?.noShop ?? false)));
    final waiting = seller && signedIn && side.isLoading;
    final pages = {for (final p in side.valueOrNull?.pages ?? const <AskodoxLaunchPage>[]) p.id};
    final _For who = (
      mine: view != true,
      seller: seller,
      shop: seller ? side.valueOrNull?.shop : null,
      signedIn: signedIn,
      noAnswer: seller && signedIn && side.hasError && !side.hasValue,
      bills: pages.contains('s.history'),
      payments: pages.contains('s.voice'),
      orders: pages.contains('s.orders'),
    );
    // Another side or shop: nothing of the old one stays, and an answer still on its way for it is not taken.
    if (waiting && _for != null && _for?.shop != who.shop) {
      _for = null;
      _turn++;
      _clear();
    }
    if (!waiting && who != _for) {
      _for = who;
      _clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_load());
      });
    }

    final now = widget.clock();
    final from = DateTime(now.year, now.month, now.day - _days + 1);
    final words = _words;
    final stars = ref.watch(askodoxChatStarsProvider);
    final chats = askodoxHistoryChats(ref.watch(askodoxConversationArchiveProvider), te);
    final onlyChats = _kind == AskodoxHistoryKind.chat;
    bool shows(AskodoxHistoryItem i) =>
        (_kind == null || i.kind == _kind) &&
        // A chat from before its side was kept stands on both.
        (!_both || view == null || i.seller == view || (i.kind == AskodoxHistoryKind.chat && i.unknownSide)) &&
        // Chats are all on the phone: their own list has no window. A word looked for is looked for everywhere.
        (onlyChats || words.isNotEmpty || !i.at.isBefore(from)) &&
        (words.isEmpty || i.has(words));
    final ids = <String>{};
    final items = [
      // The server's own answer to the word: a phone number it matched is not written on the row.
      if (words.isNotEmpty && (_kind == null || _kind == AskodoxHistoryKind.bill)) ..._found.where((i) => (view == null || i.seller == view) && ids.add(i.id)),
      ...[...chats, ..._bills, ..._payments, ..._orders].where((i) => shows(i) && ids.add(i.id)),
    ]
      ..sort((a, b) => b.at.compareTo(a.at));

    final rows = <Widget>[];
    final starred = onlyChats ? [for (final i in items) if (stars.contains(i.id)) i] : const <AskodoxHistoryItem>[];
    if (starred.isNotEmpty) {
      rows.add(_DayHead(askodoxWords(te, 'నచ్చినవి', 'Starred')));
      rows.addAll([for (final i in starred) _row(i, te, stars)]);
    }
    var day = '';
    for (final i in items) {
      if (starred.contains(i)) continue;
      final key = askodoxDay(i.at);
      if (key != day) {
        day = key;
        final sales = _kind == null || _kind == AskodoxHistoryKind.bill ? _sales[key] : null;
        rows.add(_DayHead(askodoxHistoryDay(i.at, now, te),
            right: sales == null || words.isNotEmpty ? null : '${askodoxWords(te, 'అమ్మకం', 'Sales')} ${askodoxShortPaise(sales)}'));
      }
      rows.add(_row(i, te, stars));
    }

    return Scaffold(
      key: const Key('askodoxHistory'),
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        leading: const AskodoxBackArrow(),
        brandTile: !AskodoxLook.fresh,
        title: Text(askodoxWords(te, 'చరిత్ర', 'History')),
        actions: [
          IconButton(
            key: const Key('askodoxHistoryFindButton'),
            tooltip: _finding ? askodoxWords(te, 'మూసేయండి', 'Close') : askodoxWords(te, 'వెతకండి', 'Search'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _finding ? _closeFind() : setState(() => _finding = true),
            icon: Icon(_finding ? Icons.close_rounded : Icons.search_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_finding)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
                child: TextField(
                  key: const Key('askodoxHistoryFind'),
                  controller: _find,
                  autofocus: true,
                  onChanged: _onType,
                  style: TextStyle(fontSize: 17, color: AskodoxLook.text),
                  decoration: InputDecoration(
                    hintText: askodoxWords(te, 'పేరు, బిల్లు నంబర్ లేదా మొత్తం', 'Name, bill number or amount'),
                    prefixIcon: Icon(Icons.search_rounded, color: AskodoxLook.muted),
                  ),
                ),
              ),
            if (_both && signedIn) _sides(te),
            _pills(te),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _again,
                child: ListView(
                  key: const Key('askodoxHistoryList'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    for (final f in _Source.values)
                      if (_failed.contains(f) && !onlyChats && (_kind == null || _kindOf(f) == null || _kind == _kindOf(f))) _late(f, te),
                    ...rows,
                    if (!signedIn && !onlyChats)
                      Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: OutlinedButton(
                          key: const Key('askodoxHistorySignIn'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: const StadiumBorder()),
                          onPressed: () => unawaited(context.push('/onboarding?signin=1')),
                          child: Text(askodoxWords(te, 'బిల్లులు, ఆర్డర్లు చూడటానికి సైన్ ఇన్', 'Sign in to see bills and orders'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        ),
                      )
                    else if ((_loading || waiting || _searching) && !onlyChats)
                      const Padding(padding: EdgeInsets.all(28), child: AskodoxPageLoading())
                    else if (items.isEmpty && _failed.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Text(_nothing(te),
                            key: const Key('askodoxHistoryEmpty'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.muted)),
                      ),
                    if (_cutBills && !onlyChats && words.isEmpty && !_loading)
                      AskodoxStepOlder(
                          key: const Key('askodoxHistoryMoreBills'),
                          label: askodoxWords(te, 'ఇంకా పాత బిల్లులు', 'Older bills'),
                          busy: _askingBills,
                          onTap: () => unawaited(_moreBills())),
                    for (final note in [
                      if (_cutBills)
                        askodoxWords(te, 'బిల్లులు చాలా ఉన్నాయి. పాతది కావాలంటే పేరు లేదా నంబర్‌తో వెతకండి.',
                            'There are many bills. For an older one, search by name or number.'),
                      if (_cutRest)
                        askodoxWords(te, 'చాలా పాత పేమెంట్లు, ఆర్డర్లు కొన్ని ఇక్కడ లేవు.',
                            'Some very old payments and orders are not here.'),
                    ])
                      if (!onlyChats && words.isEmpty && !_loading)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(note, style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
                        ),
                    if (signedIn && !onlyChats && words.isEmpty && !_loading && !waiting && _days < _mostDays)
                      Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: OutlinedButton(
                          key: const Key('askodoxHistoryOlder'),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(54),
                              backgroundColor: AskodoxLook.sheet,
                              shape: const StadiumBorder()),
                          onPressed: () {
                            _days = _days == _firstDays ? _moreDays : (_days * 3).clamp(0, _mostDays);
                            _reload();
                          },
                          child: Text(askodoxWords(te, 'ఇంకా పాతవి చూపించు', 'Show older'),
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  String _nothing(bool te) => _words.isNotEmpty
      ? askodoxWords(te, 'ఆ మాటతో ఏమీ దొరకలేదు.', 'Nothing has that word.')
      : _kind == AskodoxHistoryKind.chat
          ? askodoxWords(te, 'ఇంకా చాట్స్ లేవు.', 'No chats yet.')
          : te
              ? 'ఈ $_days రోజుల్లో ఏమీ లేదు.'
              : '${askodoxWordsFor('Nothing in these days')}: $_days';

  static AskodoxHistoryKind? _kindOf(_Source s) => switch (s) {
        _Source.shop => null,
        _Source.bills => AskodoxHistoryKind.bill,
        _Source.payments => AskodoxHistoryKind.payment,
        _Source.orders => AskodoxHistoryKind.order,
      };

  /// Never an empty list for something that did not come.
  Widget _late(_Source s, bool te) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(key: ValueKey('askodoxHistoryLate-${s.name}'), children: [
          Expanded(
            child: Text(
                switch (s) {
                  _Source.shop => askodoxWords(te, 'మీ షాప్ వివరాలు ఇప్పుడు రాలేదు.', 'Your shop details did not come just now.'),
                  _Source.bills => askodoxWords(te, 'బిల్లులు ఇప్పుడు రాలేదు.', 'Could not get the bills just now.'),
                  _Source.payments => askodoxWords(te, 'పేమెంట్లు ఇప్పుడు రాలేదు.', 'The payments list could not be loaded now.'),
                  _Source.orders => askodoxWords(te, 'ఆర్డర్లు ఇప్పుడు రాలేదు.', 'Orders could not be loaded now.'),
                },
                style: TextStyle(fontSize: 16, color: AskodoxLook.text)),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _reload,
            child: Text(askodoxWords(te, 'మళ్లీ చూడు', 'Try again')),
          ),
        ]),
      );

  /// Me and My Business in one list (owner 2026-12-30), or one of them.
  Widget _sides(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
        child: DecoratedBox(
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(26)),
          child: Row(children: [
            for (final (v, text) in [
              (null, askodoxWords(te, 'అన్నీ', 'All')),
              (false, askodoxSideLabel(seller: false, te: te)),
              (true, askodoxSideLabel(seller: true, te: te)),
            ])
              Expanded(
                child: Semantics(
                  button: true,
                  selected: _view == v,
                  child: Material(
                    color: _view == v ? AskodoxLook.dock : AskodoxLook.raised,
                    borderRadius: BorderRadius.circular(26),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey('askodoxHistorySide-${v == null ? 'all' : v ? 'shop' : 'me'}'),
                      onTap: () {
                        setState(() => _view = v);
                        // A word being looked for is looked for on this side too.
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _words.isNotEmpty) _onType('');
                        });
                      },
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        alignment: Alignment.center,
                        child: Text(text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: _view == v ? AskodoxLook.dockInk : AskodoxLook.text)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );

  Widget _pills(bool te) {
    Widget pill(Key key, String text, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Semantics(
            button: true,
            selected: on,
            child: Material(
              color: on ? AskodoxLook.dock : AskodoxLook.sheet,
              shape: StadiumBorder(side: BorderSide(color: on ? AskodoxLook.dock : AskodoxLook.line, width: 1.5)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: key,
                onTap: tap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.center,
                  child: Text(text,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                          color: on ? AskodoxLook.dockInk : AskodoxLook.text)),
                ),
              ),
            ),
          ),
        );
    void choose(AskodoxHistoryKind? k) => setState(() => _kind = k);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 6, 10, 6),
      child: Row(children: [
        pill(const Key('askodoxHistoryKind-all'), askodoxWords(te, 'అన్నీ', 'All'), _kind == null, () => choose(null)),
        for (final (k, text) in [
          (AskodoxHistoryKind.chat, askodoxWords(te, 'చాట్లు', 'Chats')),
          (AskodoxHistoryKind.bill, askodoxWords(te, 'బిల్లులు', 'Bills')),
          (AskodoxHistoryKind.payment, askodoxWords(te, 'పేమెంట్లు', 'Payments')),
          (AskodoxHistoryKind.order, askodoxWords(te, 'ఆర్డర్లు', 'Orders')),
        ])
          pill(ValueKey('askodoxHistoryKind-${k.name}'), text, _kind == k, () => choose(k)),
        if (ref.watch(askodoxSavedOptionsProvider).isNotEmpty)
          pill(const ValueKey('askodoxMenu-saved'), askodoxWords(te, 'దాచినవి', 'Saved'), false,
              () => unawaited(context.push('/me/saved'))),
      ]),
    );
  }

  Widget _row(AskodoxHistoryItem i, bool te, Set<String> stars) {
    final chat = i.kind == AskodoxHistoryKind.chat;
    return InkWell(
      key: ValueKey('askodoxHistoryRow-${i.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () => unawaited(_open(i)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: AskodoxLook.saidTint,
              child: Icon(
                  switch (i.kind) {
                    AskodoxHistoryKind.chat => Icons.chat_bubble_outline_rounded,
                    AskodoxHistoryKind.bill => Icons.receipt_long_outlined,
                    AskodoxHistoryKind.payment => Icons.account_balance_wallet_outlined,
                    AskodoxHistoryKind.order => Icons.local_shipping_outlined,
                  },
                  size: 23,
                  color: AskodoxLook.accentText),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                // The tag goes under a long name or on a small phone.
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(i.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                  if (_both && _view == null && !i.unknownSide) AskodoxSideTag(seller: i.seller, te: te, name: i.seller ? _nameOf(i) : ''),
                ]),
                const SizedBox(height: 1),
                Text(i.sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
              ]),
            ),
            if (i.amount.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Text(i.amount,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        fontFeatures: AskodoxLook.figures,
                        decoration: i.gone ? TextDecoration.lineThrough : null,
                        color: i.cameIn ? AskodoxLook.good : (i.gone ? AskodoxLook.muted : AskodoxLook.text))),
              ),
            if (chat && _kind == AskodoxHistoryKind.chat)
              IconButton(
                key: ValueKey('askodoxHistoryStar-${i.id}'),
                tooltip: askodoxWords(te, 'నచ్చినది', 'Star'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => ref.read(askodoxChatStarsProvider.notifier).toggle(i.id),
                icon: Icon(stars.contains(i.id) ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 23, color: stars.contains(i.id) ? AskodoxLook.accentInk : AskodoxLook.muted),
              ),
          ]),
        ),
      ),
    );
  }
}

/// "ఈ రోజు ........ అమ్మకం ₹8,420" over a thin line.
class _DayHead extends StatelessWidget {
  const _DayHead(this.text, {this.right});
  final String text;
  final String? right;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(text, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.accentText))),
            if (right != null) Text(right!, style: TextStyle(fontSize: 15.5, color: AskodoxLook.muted)),
          ]),
          const SizedBox(height: 8),
          Divider(height: 1, color: AskodoxLook.line),
        ]),
      );
}
