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
import '../agents/agent_picker.dart' show askodoxSidePagesProvider;
import '../business/presentation/biz_hub.dart' show askodoxBizAllowed;
import '../home/application/conversation_archive.dart' show askodoxConversationArchiveProvider;
import '../home/application/saved_options.dart' show askodoxSavedOptionsProvider;
import '../home/domain/shopping_mode.dart';
import '../pos/data/pos_payment_alerts.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/money_ledger.dart';
import '../pos/domain/pos_money.dart' show askodoxShortPaise;
import 'history_data.dart';

/// `/me/history`: "చరిత్ర అంతా" of the menu. Chats, bills, payments, orders of the side in view, by day.
class AskodoxHistoryScreen extends ConsumerStatefulWidget {
  const AskodoxHistoryScreen({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;

  @override
  ConsumerState<AskodoxHistoryScreen> createState() => _AskodoxHistoryScreenState();
}

/// What can fail on its own; the rest of the page still shows.
enum _Source { bills, payments, orders }

class _AskodoxHistoryScreenState extends ConsumerState<AskodoxHistoryScreen> {
  static const _firstDays = 7, _moreDays = 30, _mostDays = 370;

  AskodoxHistoryKind? _kind; // null = everything
  int _days = _firstDays;
  bool _finding = false, _loading = true;
  final _find = TextEditingController();
  Timer? _typed;
  List<AskodoxHistoryItem> _bills = const [], _payments = const [], _orders = const [];
  Map<String, int> _sales = const {};
  Set<_Source> _failed = const {};

  /// Older rows were cut off by the server's own limit.
  bool _cut = false;

  /// (business side, shop, signed in) this list was read for.
  (bool, String?, bool)? _for;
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
    final (seller, shop, signedIn) = who;
    final turn = ++_turn;
    final te = _te;
    final repo = ref.read(askodoxPosRepositoryProvider);
    final now = widget.clock();
    final from = DateTime(now.year, now.month, now.day - _days + 1);
    final failed = <_Source>{};
    // A person the owner did not let see something is not an error: that part is just not there.
    Future<T?> part<T>(_Source? source, Future<T> Function() read) async {
      try {
        return await read();
      } on AskodoxPosException catch (e) {
        if (source != null && e.kind != 'permission' && e.kind != 'not_found' && e.kind != 'sign_in') failed.add(source);
      } catch (_) {
        if (source != null) failed.add(source);
      }
      return null;
    }

    var bills = const <AskodoxHistoryItem>[], payments = const <AskodoxHistoryItem>[], orders = const <AskodoxHistoryItem>[];
    var sales = const <String, int>{};
    var cut = false;
    if (seller && shop != null) {
      final words = _words;
      await Future.wait<void>([
        part(_Source.bills, () async {
          final d = await (words.isEmpty
              ? repo.billHistory(shop, from: askodoxDay(from), to: askodoxDay(now))
              : repo.billHistory(shop, q: words));
          cut = cut || d['more'] == true;
          bills = askodoxHistoryShopBills(askodoxPosList(d['bills']), shop, te);
        }),
        part(_Source.payments, () async {
          final d = await repo.paymentEvents(shop, since: from.toUtc().toIso8601String(), limit: 300);
          payments = askodoxHistoryPayments(
              askodoxItemsFromShopAlerts(askodoxPosList(d['events'])), '/me/payment-alerts/$shop/history', te);
        }),
        part(_Source.orders, () async {
          final lanes = await Future.wait([repo.deskOrders(shop), repo.deskOrders(shop, lane: 'done')]);
          orders = askodoxHistoryOrders([for (final l in lanes) ...askodoxPosList(l['orders'])], te, shop: shop);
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
    } else if (!seller) {
      await Future.wait<void>([
        part(_Source.payments, () async {
          final mine = await AskodoxMyPhoneAlerts.load();
          final events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
          payments = askodoxHistoryPayments(
              askodoxItemsFromPhone(events, mine.places, mine.assigned, mine.links,
                  labelToPackage: {for (final e in mine.apps.entries) e.value: e.key}),
              '/money?owner=me&lock=1',
              te);
        }),
        if (signedIn) ...[
          part(_Source.bills, () async {
            bills = askodoxHistoryMyBills(await repo.myBills(), te);
          }),
          part(_Source.orders, () async {
            orders = askodoxHistoryOrders(await repo.deskMine(), te);
          }),
        ],
      ]);
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      // A part that failed now keeps what was read before.
      if (!failed.contains(_Source.bills)) _bills = bills;
      if (!failed.contains(_Source.payments)) _payments = payments;
      if (!failed.contains(_Source.orders)) _orders = orders;
      _sales = sales;
      _failed = failed;
      _cut = cut;
      _loading = false;
    });
  }

  void _reload() {
    setState(() => _loading = true);
    unawaited(_load());
  }

  void _onType(String _) {
    setState(() {});
    if (!(_for?.$1 ?? false)) return;
    _typed?.cancel();
    _typed = Timer(const Duration(milliseconds: 450), _load); // an old bill is found by the server
  }

  void _closeFind() {
    final had = _find.text.isNotEmpty;
    _typed?.cancel();
    setState(() {
      _finding = false;
      _find.clear();
    });
    if (had) unawaited(_load());
  }

  Future<void> _open(AskodoxHistoryItem i) async {
    if (i.open.startsWith(askodoxRestoreChatPrefix)) {
      await askodoxRunMenuChoice(context, ref, i.open, te: _te);
      return;
    }
    await context.push(i.open);
    if (mounted) unawaited(_load()); // paid, cancelled, received there
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final seller = ref.watch(askodoxSellerModeProvider);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final side = ref.watch(askodoxSidePagesProvider);
    final who = (seller, side.valueOrNull?.shop, signedIn);
    final waiting = seller && signedIn && side.isLoading && !side.hasValue;
    if (!waiting && who != _for) {
      _for = who;
      _bills = _payments = _orders = const [];
      _sales = const {};
      _failed = const {};
      _loading = true;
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
        // Chats are all on the phone: their own list has no window. A word looked for is looked for everywhere.
        (onlyChats || words.isNotEmpty || !i.at.isBefore(from)) &&
        (words.isEmpty || i.has(words));
    final ids = <String>{};
    final items = [...chats, ..._bills, ..._payments, ..._orders].where((i) => shows(i) && ids.add(i.id)).toList()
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
            _pills(te),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  key: const Key('askodoxHistoryList'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    for (final f in _Source.values)
                      if (_failed.contains(f) && (_kind == null || _kind == _kindOf(f))) _late(f, te),
                    ...rows,
                    if ((_loading || waiting) && !onlyChats)
                      const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
                    else if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Text(_nothing(te),
                            key: const Key('askodoxHistoryEmpty'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.muted)),
                      ),
                    if (_cut && !onlyChats)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(
                            askodoxWords(te, 'బిల్లులు చాలా ఉన్నాయి. పాతది కావాలంటే పేరు లేదా నంబర్‌తో వెతకండి.',
                                'There are many bills. For an older one, search by name or number.'),
                            style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
                      ),
                    if (!onlyChats && words.isEmpty && !_loading && !waiting && _days < _mostDays)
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

  static AskodoxHistoryKind _kindOf(_Source s) => switch (s) {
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
                  _Source.bills => askodoxWords(te, 'బిల్లులు ఇప్పుడు రాలేదు.', 'Bills did not come just now.'),
                  _Source.payments => askodoxWords(te, 'పేమెంట్లు ఇప్పుడు రాలేదు.', 'Payments did not come just now.'),
                  _Source.orders => askodoxWords(te, 'ఆర్డర్లు ఇప్పుడు రాలేదు.', 'Orders did not come just now.'),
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
                Text(i.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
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
