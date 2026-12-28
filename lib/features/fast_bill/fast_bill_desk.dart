import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../guide/in_app_guide.dart' show askodoxHushGuide;
import '../pos/data/pos_repository.dart';
import '../shop_plans/shop_plan_data.dart';
import '../steps/domain/step_logic.dart' show askodoxLinePaise;
import 'fast_bill_logic.dart';
import 'money_said.dart';

/// How long a fast bill can still be changed before it is sent (owner's canvas: 5 seconds).
const askodoxFastHold = Duration(seconds: 5);

/// A parcel / table order: its token is waited for, so it can be changed only this long.
const askodoxFastOrderHold = Duration(seconds: 3);
const askodoxFastUsualPrefsKey = 'askodox.fastbill.usual.v1';

/// Bills made but not yet with the server (account-scoped).
const askodoxFastHeldPrefsKey = 'askodox.fastbill.held.v1';

class AskodoxFastLine {
  const AskodoxFastLine({required this.id, required this.name, required this.qtyMilli, required this.pricePaise});
  final String id;
  final String name;
  final int qtyMilli;
  final int pricePaise;
}

/// waiting = no answer came and this phone has no offline bill number: the SAME sale (same id) is sent again by itself.
enum AskodoxFastStage { holding, sending, waiting, saved, kept, refused }

/// One cash bill made by one word / one tap.
class AskodoxFastBill {
  AskodoxFastBill(
      {required this.lines,
      required this.summary,
      this.byVoice = false,
      this.order,
      this.showPaise,
      this.way,
      this.tookMs,
      this.method = 'cash',
      String? txn,
      DateTime? at})
      : txn = txn ?? askodoxNewTxnId(),
        at = at ?? DateTime.now();

  factory AskodoxFastBill.fromJson(AskodoxJson j) => AskodoxFastBill(
        txn: '${j['txn']}',
        at: DateTime.fromMillisecondsSinceEpoch(askodoxPosInt(j['at'])),
        summary: '${j['summary']}',
        byVoice: j['voice'] == true,
        order: j['order'] is Map ? askodoxPosMap(j['order']) : null,
        showPaise: j['show'] is num ? askodoxPosInt(j['show']) : null,
        way: j['way'] is String ? '${j['way']}' : null,
        method: j['method'] == 'upi' ? 'upi' : 'cash',
        tookMs: j['took_ms'] is num ? askodoxPosInt(j['took_ms']) : null,
        lines: [
          for (final l in askodoxPosList(j['lines']))
            AskodoxFastLine(
                id: '${l['id']}', name: '${l['name']}', qtyMilli: askodoxPosInt(l['qty']), pricePaise: askodoxPosInt(l['price'])),
        ],
      );

  final List<AskodoxFastLine> lines;

  /// "1 coffee, 2 tea".
  final String summary;

  /// Said, not tapped: counted once in the shop's plan when the bill is saved (never in its way).
  final bool byVoice;

  /// Not a plain bill but an order for the kitchen (owner 2026-12-16: a parcel as fast as Cash): its kind, how it is paid.
  final AskodoxJson? order;

  /// The total with tax, when the lines alone do not say it.
  final int? showPaise;

  /// How the person made it (tap, pad, voice, photo) and how long it took them, for the seconds-per-bill count.
  final String? way;
  final int? tookMs;

  /// How a plain bill was paid in full: cash | upi (owner 2026-12-23: UPI finished in the chat too).
  final String method;

  /// The order's token, once the server gave it.
  int token = 0;

  /// The server's answer for an order ({order, token, problems ...}).
  AskodoxJson? result;

  String get kind => '${order?['kind'] ?? 'now'}';
  /// The money the cashier has in hand with this tap: (cash, online). Nothing taken yet = (0, 0).
  (int, int) get taken {
    final list = order?['payments'];
    if (list is List) return askodoxMoneyParts([for (final p in list) askodoxPosMap(p)]);
    return switch (pay) { 'cash' => (shownPaise, 0), '' => (0, 0), _ => (0, shownPaise) };
  }

  String get pay => order == null ? method : '${order!['pay'] ?? ''}';

  /// The sale's id: however often it is sent, it is one bill.
  final String txn;
  final DateTime at;
  AskodoxFastStage stage = AskodoxFastStage.holding;

  /// The server's bill once it is saved (number, totals).
  AskodoxJson? invoice;
  AskodoxPosException? error;

  AskodoxJson toJson(String businessId) => {
        'biz': businessId,
        'txn': txn,
        'at': at.millisecondsSinceEpoch,
        'summary': summary,
        if (byVoice) 'voice': true,
        if (order != null) 'order': order,
        if (showPaise != null) 'show': showPaise,
        if (method != 'cash') 'method': method,
        if (way != null && tookMs != null) ...{'way': way, 'took_ms': tookMs},
        'lines': [
          for (final l in lines) {'id': l.id, 'name': l.name, 'qty': l.qtyMilli, 'price': l.pricePaise},
        ],
      };

  Map<String, int> get qty => {for (final l in lines) l.id: l.qtyMilli};

  /// What the cashier was shown (and collected).
  int get shownPaise => showPaise ?? lines.fold<int>(0, (sum, l) => sum + askodoxLinePaise(l.pricePaise, l.qtyMilli));

  int get totalPaise {
    final saved = askodoxPosInt(askodoxPosMap(invoice?['totals'])['grand_total_paise']);
    return saved > 0 ? saved : shownPaise;
  }

  /// A price changed on another phone: the saved bill is not the amount that was shown.
  bool get totalChanged => totalPaise != shownPaise;
}

/// A bill whose card must stay until the person acts: the order went but the bill did not.
bool askodoxFastNeedsEye(AskodoxFastBill bill) => askodoxPosList(bill.result?['problems']).isNotEmpty;

/// The one place that holds and sends fast bills of a shop (owner 2026-12-16). It outlives the page, and every bill is
/// written on the phone the moment it is made and stays there until the server (or the offline queue) has it: the app
/// being closed never loses a paid bill, and a bill is only ever sent again under the same id, never made twice.
class AskodoxFastBillDesk extends ChangeNotifier with WidgetsBindingObserver {
  AskodoxFastBillDesk(this._repoNow, this._queueNow, this.businessId, {this.hold = askodoxFastHold, Future<void> Function(String businessId, String ref)? voiceUsed, this.said})
      : _voiceUsed = voiceUsed {
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  // Asked for each time: the sign-in may be renewed while this desk lives.
  final AskodoxPosRepository Function() _repoNow;
  final AskodoxPosOfflineQueue Function() _queueNow;
  final String businessId;
  final Duration hold;
  final Future<void> Function(String businessId, String ref)? _voiceUsed;

  /// Says the money taken, the moment the cashier taps (not 5 seconds later).
  final AskodoxMoneySaid? said;

  /// The bill on the card (the newest).
  AskodoxFastBill? current;

  /// Orders whose token came after the next bill took the card: the customers still wait by these numbers.
  final List<AskodoxFastBill> tokens = [];

  /// Bills the server said no to: they stay on the screen until the person changes or drops them.
  final List<AskodoxFastBill> refused = [];

  /// Offline sales of this shop the server did not take (the dashboard lists them).
  int rejected = 0;

  /// Signature -> (times, last time) of this shop's bills on this phone.
  Map<String, (int, int)> usual = {};

  final List<AskodoxFastBill> _waiting = [];
  Timer? _timer;
  Timer? _retry;
  bool _paused = false;
  bool _gone = false;

  bool get paused => _paused;

  Duration holdOf(AskodoxFastBill bill) => bill.order == null || hold < askodoxFastOrderHold ? hold : askodoxFastOrderHold;

  void _tell() {
    if (!_gone) notifyListeners();
  }

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = askodoxPosMap(jsonDecode(prefs.getString(askodoxFastUsualPrefsKey) ?? '{}'));
      usual = {
        for (final e in askodoxPosMap(all[businessId]).entries)
          if (e.value case [final num n, final num at]) e.key: (n.toInt(), at.toInt()),
      };
      _tell();
      // Bills the app was closed on: the same id is sent again, so one that did arrive is not made twice.
      final live = {current?.txn, for (final b in _waiting) b.txn, for (final b in refused) b.txn};
      for (final j in askodoxPosList(jsonDecode(prefs.getString(askodoxFastHeldPrefsKey) ?? '[]'))) {
        if ('${j['biz']}' != businessId || live.contains('${j['txn']}')) continue;
        final bill = AskodoxFastBill.fromJson(j)..stage = AskodoxFastStage.waiting;
        _waiting.add(bill);
        current ??= bill;
      }
    } catch (_) {}
    try {
      await _queueNow().ensureSeries(businessId); // this phone's own bill numbers, for a bill made with no net
    } catch (_) {}
    await _sendWaiting();
  }

  // One list for every shop on this phone, so one writer at a time across desks.
  static Future<void>? _writing;
  @visibleForTesting
  static void resetForTests() => _writing = null;

  Future<void> _disk(void Function(List<AskodoxJson> rows) edit) {
    final before = _writing;
    Future<void> write() async {
      if (before != null) await before;
      try {
        final prefs = await SharedPreferences.getInstance();
        final rows = [...askodoxPosList(jsonDecode(prefs.getString(askodoxFastHeldPrefsKey) ?? '[]'))];
        edit(rows);
        await prefs.setString(askodoxFastHeldPrefsKey, jsonEncode(rows));
      } catch (_) {}
    }

    return _writing = write();
  }

  Future<void> _forget(AskodoxFastBill bill) => _disk((rows) => rows.removeWhere((r) => r['txn'] == bill.txn));

  /// A clear cash bill: held for [hold], then sent. The bill before it is sent now.
  void make(AskodoxFastBill bill) {
    final before = current;
    if (before != null &&
        askodoxFastSig(before.qty) == askodoxFastSig(bill.qty) &&
        before.kind == bill.kind &&
        bill.at.difference(before.at) < const Duration(milliseconds: 900)) {
      return; // a double tap on one chip is one bill
    }
    sendNow();
    current = bill;
    _paused = false;
    _timer = Timer(holdOf(bill), sendNow);
    unawaited(_disk((rows) => rows.add(bill.toJson(businessId))));
    final (cash, online) = bill.taken;
    said?.call(cash: cash, online: online);
    _tell();
  }

  /// An order that was sent and got no answer (it may have arrived): it waits here under the SAME id and goes again by
  /// itself, so it is never filled in and made a second time.
  void keep(AskodoxFastBill bill) {
    sendNow();
    bill.stage = AskodoxFastStage.waiting;
    _waiting.add(bill);
    current = bill;
    unawaited(_disk((rows) => rows.add(bill.toJson(businessId))));
    _later();
    _tell();
  }

  void dropToken(AskodoxFastBill bill) {
    tokens.remove(bill);
    _tell();
  }

  /// The person is speaking: the held bill waits (the words may change it).
  void pause() {
    if (current?.stage != AskodoxFastStage.holding) return;
    _timer?.cancel();
    _paused = true;
    _tell();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    if (current?.stage == AskodoxFastStage.holding) _timer = Timer(holdOf(current!), sendNow);
    _tell();
  }

  /// Change / Cancel while it is still held: nothing was sent. Null when there is nothing to take back.
  AskodoxFastBill? takeBack() {
    final bill = current;
    if (bill == null || bill.stage != AskodoxFastStage.holding) return null;
    _timer?.cancel();
    _paused = false;
    current = null;
    if (said != null && bill.taken != (0, 0)) askodoxHushGuide(); // taken back: "cash received" stops at once
    unawaited(_forget(bill));
    _tell();
    return bill;
  }

  void drop(AskodoxFastBill bill) {
    refused.remove(bill);
    if (identical(current, bill)) current = null;
    unawaited(_forget(bill));
    _tell();
  }

  /// The bill swiped off the card (owner 2026-12-18), for "bring it back" a few seconds after.
  AskodoxFastBill? hidden;

  /// Swiped away: off the card only, never out of the shop's bills. A held bill is made now; a bill waiting for the
  /// net keeps going by itself. A bill with a problem on it stays, so it is never missed. False = it stays.
  bool hide(AskodoxFastBill bill) {
    if (!identical(current, bill) || askodoxFastNeedsEye(bill)) return false;
    sendNow();
    hidden = bill;
    current = null;
    _tell();
    return true;
  }

  /// "Bring it back" after a swipe: the card shows again, unless a newer bill took its place.
  void unhide() {
    final bill = hidden;
    hidden = null;
    if (bill == null || current != null || bill.stage == AskodoxFastStage.refused) return;
    tokens.remove(bill); // its own card shows the token again
    current = bill;
    _tell();
  }

  /// The next customer's bill has started: a finished bill's card goes by itself (no undo needed, it is saved).
  void clearDone() {
    final bill = current;
    // A changed price stays until the person has seen it and swiped it away.
    if (bill == null || askodoxFastNeedsEye(bill) || (bill.stage == AskodoxFastStage.saved && bill.totalChanged)) return;
    if (bill.stage != AskodoxFastStage.saved && bill.stage != AskodoxFastStage.kept) return;
    if (bill.token > 0 && !tokens.contains(bill)) {
      tokens.add(bill); // the customer still waits by this number
      if (tokens.length > 3) tokens.removeAt(0);
    }
    current = null;
    _tell();
  }

  /// The held bill goes now (the next bill, the app left, the time is over).
  void sendNow() {
    _timer?.cancel();
    _paused = false;
    final bill = current;
    if (bill == null || bill.stage != AskodoxFastStage.holding) return;
    unawaited(_send(bill));
  }

  /// [here] false = it waited (no net, the app was closed): it may be sent from home.
  Future<void> _send(AskodoxFastBill bill, {bool here = true}) async {
    bill.stage = AskodoxFastStage.sending;
    _tell();
    final body = <String, Object?>{
      'client_txn_id': bill.txn,
      'lines': [
        for (final l in bill.lines) {'product_id': l.id, 'qty_milli': l.qtyMilli},
      ],
      'pay_full_method': bill.method,
      if (bill.way != null && bill.tookMs != null) ...{'way': bill.way, 'took_ms': bill.tookMs},
    };
    try {
      if (bill.order != null) {
        final out = await _repoNow().deskFast(businessId, orderBody(bill), here: here);
        bill.result = out;
        bill.token = askodoxPosInt(out['token']);
        if (bill.token > 0 && !identical(current, bill) && !identical(hidden, bill)) {
          tokens.add(bill);
          if (tokens.length > 3) tokens.removeAt(0);
        }
        final inv = askodoxPosMap(askodoxPosMap(out['order'])['invoice']);
        if (inv.isNotEmpty) {
          bill.invoice = {...inv, 'totals': {'grand_total_paise': askodoxPosInt(inv['total_paise'])}};
        }
      } else {
        bill.invoice = await _repoNow().createInvoice(businessId, body, here: here);
      }
      bill.stage = AskodoxFastStage.saved;
      _waiting.remove(bill);
      _tell(); // the token / the live delivery shows now, not after the phone's disk
      await _forget(bill);
      unawaited(_count(bill));
      unawaited(_sendWaiting());
    } on AskodoxPosException catch (e) {
      if (e.retryable || e.kind == 'sign_in') {
        await _keep(bill, body);
      } else {
        bill.error = e;
        bill.stage = AskodoxFastStage.refused;
        _waiting.remove(bill);
        if (identical(current, bill)) current = null;
        refused.add(bill);
      }
    } catch (_) {
      await _keep(bill, body); // an answer that could not be read: it may have arrived
    }
    _tell();
  }

  static AskodoxJson orderBody(AskodoxFastBill bill) => {
        ...bill.order!,
        'client_txn_id': bill.txn,
        'source': 'counter',
        'items': [
          // the price on the counter goes too: the server takes it only for an ask-the-price item (owner 2026-12-17)
          for (final l in bill.lines) {'product_id': l.id, 'qty': l.qtyMilli / 1000, if (l.pricePaise > 0) 'price_paise': l.pricePaise},
        ],
      };

  /// No answer: the counter's offline queue keeps it under this phone's own number (same id). No number yet = it waits
  /// here and is sent again by itself; it is never called "not made", because it may have arrived.
  Future<void> _keep(AskodoxFastBill bill, AskodoxJson body) async {
    if (bill.order == null) {
      // an order has no offline number: it waits here
      try {
        final queue = _queueNow();
        final number = await queue.takeNumber(businessId, askodoxFinancialYear(bill.at));
        if (number != null) {
          final offset = bill.at.timeZoneOffset;
          final hh = offset.inHours.abs().toString().padLeft(2, '0');
          final mm = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
          await queue.add(businessId, {
            ...body,
            'offline': true,
            'issued_at': '${bill.at.toIso8601String().split('.').first}${offset.isNegative ? '-' : '+'}$hh:$mm',
            'device_id': await queue.deviceId(),
            'invoice_number': number,
          });
          bill.stage = AskodoxFastStage.kept;
          _waiting.remove(bill);
          await _forget(bill);
          unawaited(_count(bill));
          _later();
          return;
        }
      } catch (_) {}
    }
    bill.stage = AskodoxFastStage.waiting;
    if (!_waiting.contains(bill)) _waiting.add(bill);
    _later();
  }

  /// Tried again every 30 s while something has not reached the server.
  void _later() {
    if (_gone) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 30), () => unawaited(_sendWaiting()));
  }

  bool _flushing = false;

  Future<void> _sendWaiting() async {
    if (_flushing || _gone) return;
    _flushing = true;
    try {
      for (final bill in [..._waiting]) {
        await _send(bill, here: false);
        if (bill.stage == AskodoxFastStage.waiting || bill.stage == AskodoxFastStage.kept) break; // still no net
      }
      final queue = _queueNow();
      final mine = [for (final i in await queue.pending()) if (i['business_id'] == businessId) i];
      if (mine.any((i) => i['status'] == 'pending')) {
        final left = await queue.sync();
        if (left.pending > 0) {
          _later();
        } else if (current?.stage == AskodoxFastStage.kept) {
          current = null;
        }
      }
      rejected = (await queue.pending()).where((i) => i['business_id'] == businessId && i['status'] == 'rejected').length;
      if (_waiting.isNotEmpty) _later();
    } catch (_) {
    } finally {
      _flushing = false;
      _tell();
    }
  }

  Future<void> _count(AskodoxFastBill bill) async {
    if (bill.byVoice) unawaited(_voiceUsed?.call(businessId, bill.txn));
    if (bill.order != null) return; // "the usual" chips make plain cash bills
    final sig = askodoxFastSig(bill.qty);
    usual[sig] = ((usual[sig]?.$1 ?? 0) + 1, bill.at.millisecondsSinceEpoch);
    if (usual.length > 60) {
      final rows = usual.entries.toList()..sort((a, b) => b.value.$2.compareTo(a.value.$2));
      usual = {for (final r in rows.take(60)) r.key: r.value};
    }
    _tell();
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = askodoxPosMap(jsonDecode(prefs.getString(askodoxFastUsualPrefsKey) ?? '{}'));
      all[businessId] = {for (final e in usual.entries) e.key: [e.value.$1, e.value.$2]};
      await prefs.setString(askodoxFastUsualPrefsKey, jsonEncode(all));
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached || state == AppLifecycleState.hidden) {
      sendNow();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_sendWaiting());
    }
  }

  @override
  void dispose() {
    _gone = true;
    _timer?.cancel(); // still on the phone's disk: sent when the desk opens again
    _retry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// One desk per shop for the whole app run (a page that closes never takes a bill with it).
final askodoxFastBillDeskProvider = ChangeNotifierProvider.family<AskodoxFastBillDesk, String>((ref, businessId) => AskodoxFastBillDesk(
    () => ref.read(askodoxPosRepositoryProvider), () => ref.read(askodoxPosQueueProvider), businessId,
    voiceUsed: (id, txn) => ref.read(askodoxShopPlanDeskProvider).usedVoice(id, txn),
    said: ref.read(askodoxMoneySaidProvider)));
