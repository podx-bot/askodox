import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../../shared/maps/place_row.dart' show askodoxOpenWay;
import '../../../shared/widgets/chat_pins.dart' show askodoxLiveOrdersProvider;
import '../../change_money/change_money.dart';
import '../../fair_deal/fair_deal.dart';
import '../../fast_bill/delivery_live.dart' show AskodoxComingMap, askodoxShopToGo;
import '../../pack_check/pack_check.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/order_steps.dart';
import '../../pos/presentation/courier_sheet.dart';
import '../../pos/presentation/pos_frontdesk_screens.dart' show AskodoxTableRequestsPanel;
import '../../pos/presentation/shop_rating_screens.dart' show askodoxAskRating;
import '../../steps/presentation/marketplace_widgets.dart' show askodoxAskYesNoStop;
import '../../steps/presentation/step_kit.dart' show askodoxStepPaise;

/// What a person says to the order that is open in the chat. Only the whole message counts; longer words go to the AI.
enum AskodoxOrderWord { cash, online, paid, received }

AskodoxOrderWord? askodoxOrderWordOf(String message) {
  final text = message.trim().toLowerCase().replaceAll(RegExp(r'[.!?।,]+$'), '').trim();
  bool any(String words) => RegExp('^(?:$words)\$').hasMatch(text);
  if (any('cash|by cash|క్యాష్|క్యాష్ ఇస్తాను|క్యాష్ కడతాను|నగదు|कैश|नकद')) return AskodoxOrderWord.cash;
  if (any('online|upi|pay online|ఆన్‌లైన్|ఆన్లైన్|యూపీఐ|యుపిఐ|ऑनलाइन|यूपीआई')) return AskodoxOrderWord.online;
  if (any('paid|i paid|i have paid|కట్టాను|కట్టేశాను|డబ్బు కట్టాను|పంపాను|kattanu|kattesanu|दे दिया|भुगतान कर दिया|पैसे भेज दिए')) {
    return AskodoxOrderWord.paid;
  }
  if (any('received|got it|i got it|అందింది|వచ్చింది|ఆర్డర్ వచ్చింది|andindi|vachindi|मिल गया|आ गया')) {
    return AskodoxOrderWord.received;
  }
  return null;
}

/// The one running order in the chat that hears "cash", "online", "I paid" and "I got it". An answer to what the card
/// itself asks, so it comes before the AI; anything the card does not ask right now is null and goes on.
class AskodoxOpenOrder {
  static Future<String>? Function(String words)? _hear;
  static Object? _owner;

  static Future<String>? hear(String words) => _hear?.call(words);
  static void open(Object owner, Future<String>? Function(String words) hear) {
    _owner = owner;
    _hear = hear;
  }

  static void close(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _hear = null;
  }
}

/// Owner 2026-12-24 ("no half features: the whole flow in the chat, step by step"): after "send" the buyer stays in the
/// chat. Where the order is, the bill, paying the shop (its own UPI, or cash), "I got it", the rating and cancelling
/// are here; the full page stays one small button away. ASKODOX never holds the money.
class AskodoxChatOrderLive extends ConsumerStatefulWidget {
  const AskodoxChatOrderLive({super.key, required this.orderId, required this.te, this.first = const {}, this.onChange});
  final String orderId;
  final bool te;

  /// What the server answered to the order itself (shown until the first look).
  final AskodoxJson first;

  /// The order was cancelled to change it: the menu above opens again with the same items.
  final VoidCallback? onChange;

  @override
  ConsumerState<AskodoxChatOrderLive> createState() => _ChatOrderLiveState();
}

const _over = {'done', 'rejected', 'cancelled'};

class _ChatOrderLiveState extends ConsumerState<AskodoxChatOrderLive> {
  late AskodoxJson _order = widget.first;
  Timer? _timer;
  bool _busy = false;
  bool _offline = false;
  bool _ratingAsked = false;

  /// Only on a tap, and only one in the whole chat: every open map costs money and memory.
  bool _mapOpen = false;
  static _ChatOrderLiveState? _mapOwner;

  bool get _te => widget.te;
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _stage => '${_order['stage'] ?? ''}';
  AskodoxJson get _payFirst => askodoxPosMap(_order['pay_first']);
  bool get _isOver => _over.contains(_stage);

  /// Still to pay: the bill's balance, else what the order comes to (0 = nothing to ask).
  int get _toPay {
    if (_stage.isEmpty || (_isOver && _stage != 'done') || _order['pay_choice'] == 'escrow' || _payFirst.isNotEmpty) return 0;
    if (_order['invoice'] is Map) return askodoxPosInt(askodoxPosMap(_order['invoice'])['balance_paise']);
    return _stage == 'done' ? 0 : askodoxPosInt(_order['estimate_paise']);
  }

  bool get _canGet =>
      const ['ready', 'packed', 'out_for_delivery'].contains(_stage) && (_payFirst.isEmpty || _payFirst['state'] == 'paid');

  @override
  void initState() {
    super.initState();
    AskodoxOpenOrder.open(this, _hear);
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    AskodoxOpenOrder.close(this);
    if (identical(_mapOwner, this)) _mapOwner = null;
    super.dispose();
  }

  void _next() {
    _timer?.cancel();
    if (mounted && !_isOver) _timer = Timer(const Duration(seconds: 8), () => unawaited(_load()));
  }

  Future<void> _load() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return _next(); // the app is not in front: ask nothing
    try {
      final o = await _repo.deskMineOne(widget.orderId);
      if (!mounted) return;
      _take(o);
    } catch (_) {
      if (mounted) setState(() => _offline = true);
    }
    _next();
  }

  void _take(AskodoxJson o) {
    final wasOver = _isOver;
    setState(() {
      _order = o;
      _offline = false;
      _mapOpen = _mapOpen && _coming;
    });
    if (_isOver) {
      AskodoxOpenOrder.close(this);
      if (!wasOver) unawaited(ref.read(askodoxLiveOrdersProvider.notifier).refresh());
    }
  }

  bool get _coming => !_isOver && AskodoxComingMap.shows(askodoxPosMap(_order['live']));

  void _map() {
    final other = _mapOwner;
    if (!_mapOpen && other != null && !identical(other, this) && other.mounted) other.setState(() => other._mapOpen = false);
    setState(() => _mapOpen = !_mapOpen);
    _mapOwner = _mapOpen ? this : null;
  }

  void _say(String words) {
    if (words.isNotEmpty && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  /// One tap or one said word: the server's answer is shown at once; a refusal says why and changes nothing.
  Future<String> _do(Future<AskodoxJson> Function() call, String done) async {
    if (_busy) return askodoxWords(_te, 'ఒక్క క్షణం, పని జరుగుతోంది.', 'One moment, still working.');
    setState(() => _busy = true);
    try {
      final o = await call();
      if (mounted) _take(o);
      return done;
    } on AskodoxPosException catch (e) {
      return e.message(_te);
    } catch (_) {
      return askodoxWords(_te, 'ఇప్పుడు కుదరలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work now. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _cash() => _do(() => _repo.deskPayChoice(widget.orderId, 'cash'),
      askodoxWords(_te, 'క్యాష్ కడతారని షాప్‌కి చెప్పాం.', 'The shop knows you will pay cash.'));

  Future<String> _online() async {
    final link = askodoxOrderPayLink(_order);
    if (link == null) {
      return askodoxWords(_te, 'షాప్ బిల్లు వేయగానే ఇక్కడే ఆన్‌లైన్‌లో కట్టవచ్చు.', 'You can pay online here as soon as the shop makes the bill.');
    }
    if (_payFirst.isEmpty && _order['pay_choice'] != 'online') {
      final refused = await _do(() => _repo.deskPayChoice(widget.orderId, 'online'), '');
      if (refused.isNotEmpty) return refused;
    }
    final uri = Uri.tryParse(link);
    final opened = uri != null && await askodoxOpenOutside(null, uri, source: 'order');
    return opened
        ? askodoxWords(_te, 'మీ UPI యాప్‌లో కట్టండి. డబ్బు నేరుగా షాప్‌కి వెళ్తుంది.',
            'Pay in your UPI app. The money goes straight to the shop.')
        : askodoxWords(_te, 'ఈ ఫోన్‌లో UPI యాప్ తెరుచుకోలేదు. క్యాష్ కట్టవచ్చు.', 'No UPI app opened on this phone. You can pay cash.');
  }

  Future<String> _paid() => _do(() => _repo.deskSaidPaid(widget.orderId),
      askodoxWords(_te, 'కట్టారని షాప్‌కి చెప్పాం. షాప్ చూసుకుంటుంది.', 'The shop was told you paid. It will check.'));

  Future<String> _got() => _do(() => _repo.deskReceivedMine(widget.orderId),
      askodoxWords(_te, 'మీకు అందిందని షాప్‌కి చెప్పాం.', 'The shop knows you got it.'));

  Future<String>? _hear(String words) => switch (askodoxOrderWordOf(words)) {
        AskodoxOrderWord.cash when _toPay > 0 => _cash(),
        AskodoxOrderWord.online when _toPay > 0 || _payFirst['state'] == 'pay' => _online(),
        AskodoxOrderWord.paid when _payFirst['state'] == 'pay' => _paid(),
        AskodoxOrderWord.received when _canGet => _got(),
        _ => null,
      };

  Future<void> _rate() async {
    if (_ratingAsked) return;
    _ratingAsked = true;
    final saved = await askodoxAskRating(context, ref, widget.orderId);
    _ratingAsked = false;
    if (saved && mounted) {
      _say(askodoxWords(_te, 'ధన్యవాదాలు! ⭐', 'Thank you! ⭐'));
      unawaited(_load());
    }
  }

  Future<void> _cancel() async {
    final canChange = widget.onChange != null; // a card with nowhere to change the list offers no change
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxChatOrderCancel',
        text: askodoxWords(_te, 'ఈ ఆర్డర్ రద్దు చేయాలా?', 'Cancel this order?'),
        yesLabel: askodoxWords(_te, 'అవును, రద్దు చేయి', 'Yes, cancel'),
        editLabel: askodoxWords(_te, 'రద్దు చేసి మార్చు', 'Cancel and change'),
        noLabel: askodoxWords(_te, 'వద్దు, ఉంచు', 'No, keep it'),
        noEdit: !canChange);
    if (!mounted || (answer != 'yes' && !(answer == 'edit' && canChange))) return;
    final said = await _do(() => _repo.deskCancelMine(widget.orderId), askodoxWords(_te, 'ఆర్డర్ రద్దయింది.', 'The order is cancelled.'));
    if (!mounted) return;
    _say(said);
    if (answer == 'edit' && _stage == 'cancelled') widget.onChange?.call();
  }

  Widget _line(String text, {Key? key, Color? color, bool strong = false}) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(text,
            key: key,
            style: AskodoxLook.fresh
                ? TextStyle(fontSize: 16, height: 1.4, color: color ?? AskodoxLook.text, fontWeight: strong ? FontWeight.w700 : FontWeight.w400)
                : TextStyle(fontSize: 14, height: 1.35, color: color ?? AskodoxLook.text, fontWeight: strong ? FontWeight.w800 : FontWeight.w500)),
      );

  Widget _big(String key, String label, Future<String> Function() tap, {bool main = true}) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: main
            ? FilledButton(
                key: Key(key),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: _busy ? null : () async => _say(await tap()),
                child: Text(label, textAlign: TextAlign.center))
            : OutlinedButton(
                key: Key(key),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: _busy ? null : () async => _say(await tap()),
                child: Text(label, textAlign: TextAlign.center)),
      );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final o = _order;
    final waiting = askodoxOrderAwaitsShop(o);
    final words = o['stage_text'] is Map ? '${askodoxPosMap(o['stage_text'])[te ? 'te' : 'en'] ?? ''}' : askodoxOrderStepName(_stage, te);
    final reason = '${o['reason'] ?? ''}';
    final steps = askodoxOrderSteps(o);
    final done = steps.where((s) => s.state == AskodoxStepState.done).toList();
    final track = askodoxPosMap(o['track']);
    final trackUrl = '${track['url'] ?? ''}';
    final code = '${track['drop_code'] ?? ''}';
    final promise = askodoxPosMap(o['promise']);
    final refund = askodoxPosMap(o['refund']);
    final invoice = askodoxPosMap(o['invoice']);
    final first = _payFirst;
    final toPay = _toPay;
    final link = askodoxOrderPayLink(o);
    final total = invoice.isNotEmpty ? askodoxPosInt(invoice['total_paise']) : askodoxPosInt(o['estimate_paise']);
    final items = [
      for (final i in askodoxPosList(o['items']))
        if (i['status'] != 'unavailable') '${((i['qty'] as num?) ?? 0).round()} × ${i['name']}',
    ].join(', ');
    final coming = _coming, shop = askodoxShopToGo(o);
    final missing = [for (final i in askodoxPosList(o['items'])) if (i['status'] == 'unavailable') '${i['name']}'].join(', ');
    return Column(key: const Key('askodoxChatOrderLive'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      Text(
          waiting || _stage.isEmpty
              ? askodoxWords(te, 'ఆర్డర్ పంపాం ✓ షాప్ ఒప్పుకోవడానికి వేచి ఉంది…', 'Order sent ✓ Waiting for the shop to accept…')
              : words,
          key: const Key('askodoxChatOrderStage'),
          style: TextStyle(
              fontSize: AskodoxLook.fresh ? 19 : 17,
              height: AskodoxLook.fresh ? 1.35 : null,
              fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w900,
              color: AskodoxLook.text)),
      if (steps.length > 1 && !const ['rejected', 'cancelled'].contains(_stage))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            for (final s in steps)
              Expanded(
                child: Container(
                  key: Key('askodoxChatOrderStep-${s.stage}'),
                  height: 6,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      color: s.state == AskodoxStepState.done ? AskodoxLook.good : AskodoxLook.line),
                ),
              ),
          ]),
        ),
      if (done.isNotEmpty && askodoxClockWords(done.last.at, te).isNotEmpty)
        _line('${askodoxOrderStepName(done.last.stage, te)} · ${askodoxClockWords(done.last.at, te)}', color: AskodoxLook.muted),
      if (_offline)
        _line(askodoxWords(te, 'నెట్ లేదు. వచ్చాక కొత్త వివరం చూపిస్తాను.', 'No internet. It updates when the internet is back.'),
            color: AskodoxLook.warnText),
      if (reason.isNotEmpty && reason != 'null') _line(reason, color: AskodoxLook.warnText, strong: true),
      if ('${promise[te ? 'te' : 'en'] ?? promise['te'] ?? ''}'.isNotEmpty && !_isOver)
        _line('${promise[te ? 'te' : 'en'] ?? promise['te']}', strong: true),
      if (items.isNotEmpty) _line(items),
      if (missing.isNotEmpty) _line('${askodoxWords(te, 'ఇవి ఈ రోజు లేవు', 'Not available today')}: $missing', color: AskodoxLook.warnText),
      if (total > 0)
        _line(
            '${invoice.isNotEmpty ? '${askodoxWords(te, 'బిల్లు', 'Bill')} ${invoice['number'] ?? ''}' : askodoxWords(te, 'మొత్తం (సుమారు)', 'Total (about)')} · ${askodoxStepPaise(total)}',
            key: const Key('askodoxChatOrderTotal'),
            strong: true),
      if (invoice.isNotEmpty && askodoxPosInt(invoice['balance_paise']) == 0)
        _line(askodoxWords(te, 'కట్టేశారు ✓', 'Paid ✓'), key: const Key('askodoxChatOrderPaid'), color: AskodoxLook.good, strong: true),
      if ('${refund[te ? 'te' : 'en'] ?? ''}'.isNotEmpty) _line('${refund[te ? 'te' : 'en']}', color: AskodoxLook.warnText, strong: true),
      if (code.isNotEmpty && _stage == 'out_for_delivery')
        _line('${askodoxWords(te, 'డెలివరీ కోడ్ (సరుకు చేతికి వచ్చాకే చెప్పండి)', 'Delivery code (say it only when the goods are in your hand)')}: $code',
            key: const Key('askodoxChatOrderCode'), strong: true),
      // The shop asks for the money first: its words, its own UPI, then "I have paid".
      if (first.isNotEmpty && '${first[te ? 'te' : 'en'] ?? ''}'.isNotEmpty && first['state'] != 'paid') ...[
        _line('${first[te ? 'te' : 'en']}', key: const Key('askodoxChatOrderPayFirst'), strong: true),
        if (first['state'] == 'pay') ...[
          _line(
              askodoxWords(te, 'డబ్బు నేరుగా షాప్‌కి వెళ్తుంది. షాప్ పంపలేకపోతే షాప్ తిరిగి ఇవ్వాలి.',
                  'The money goes straight to the shop. If the shop cannot send the goods, it must return the money.'),
              color: AskodoxLook.muted),
          if (link != null)
            _big('askodoxChatOrderPayNow',
                '${askodoxStepPaise(askodoxPosInt(first['amount_paise']))} · ${askodoxWords(te, 'షాప్‌కి కట్టండి', 'pay the shop')}', _online),
          _big('askodoxChatOrderSaidPaid', askodoxWords(te, 'కట్టాను', 'I have paid'), _paid, main: false),
        ],
      ],
      // Owner 2026-12-25: which amount will be handed over, and is the change in the hand.
      if (o['change'] is Map)
        AskodoxChangeCard(
            key: Key('askodoxChatOrderChange-${widget.orderId}'), orderId: widget.orderId, change: askodoxPosMap(o['change']), te: te, onChanged: _load),
      if (o['fair'] is Map)
        AskodoxFairCard(
            key: Key('askodoxChatOrderFair-${widget.orderId}'), orderId: widget.orderId, fair: askodoxPosMap(o['fair']), te: te, onChanged: _load),
      // Cash or online is the buyer's choice; online opens only once the shop's bill is there.
      if (toPay > 0) ...[
        const SizedBox(height: 6),
        _line(
            o['pay_choice'] == 'cash'
                ? '${askodoxStepPaise(toPay)} · ${askodoxWords(te, 'క్యాష్ కడతారని షాప్‌కి తెలుసు ✓', 'the shop knows you pay cash ✓')}'
                : '${askodoxStepPaise(toPay)} · ${askodoxWords(te, 'ఎలా కడతారు?', 'how will you pay?')}',
            key: const Key('askodoxChatOrderPayAsk'),
            strong: true),
        Row(children: [
          Expanded(child: _big('askodoxChatOrderCash', askodoxWords(te, 'క్యాష్', 'Cash'), _cash, main: false)),
          const SizedBox(width: 8),
          Expanded(
              child: link == null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(askodoxWords(te, 'బిల్లు రాగానే ఆన్‌లైన్', 'Pay online once the bill is made'),
                          textAlign: TextAlign.center, style: TextStyle(fontSize: AskodoxLook.fresh ? 15 : 13, color: AskodoxLook.muted)))
                  : _big('askodoxChatOrderOnline', askodoxWords(te, 'ఆన్‌లైన్ (UPI)', 'Online (UPI)'), _online)),
        ]),
      ],
      if (_canGet) _big('askodoxChatOrderGotIt', askodoxWords(te, 'అందింది', 'I got it'), _got),
      if ('${o['thanks'] ?? ''}'.isNotEmpty) _line('🙏 ${o['thanks']}', strong: true),
      if (_stage.isNotEmpty) AskodoxPackCheckCard(key: Key('askodoxChatOrderPack-${widget.orderId}-$_stage'), orderId: widget.orderId),
      if ('${o['awb'] ?? ''}'.isNotEmpty)
        AskodoxCourierCard(courier: '${o['courier']}', awb: '${o['awb']}', trackUrl: '${o['track_url'] ?? ''}', te: te),
      if (o['kind'] == 'dine_in' && _stage.isNotEmpty && !waiting && !_isOver)
        AskodoxTableRequestsPanel(key: Key('askodoxChatOrderRequests-${widget.orderId}'), orderId: widget.orderId),
      if (coming && _mapOpen) ...[
        const SizedBox(height: 8),
        AskodoxComingMap(key: Key('askodoxChatOrderComing-${widget.orderId}'), orderId: widget.orderId, live: askodoxPosMap(o['live']), te: te),
      ],
      Wrap(spacing: 4, children: [
        if (coming)
          TextButton(
              key: const Key('askodoxChatOrderMap'),
              onPressed: _map,
              child: Text(_mapOpen ? askodoxWords(te, 'మ్యాప్ మూసేయి', 'Close the map') : askodoxWords(te, 'ఎక్కడుందో మ్యాప్‌లో చూడు', 'See it on the map'))),
        if (trackUrl.startsWith('https://') && !_isOver) // the link page: to send to somebody, and for older servers
          TextButton(
              key: Key(coming ? 'askodoxChatOrderLinkPage' : 'askodoxChatOrderMap'),
              onPressed: () => unawaited(askodoxOpenOutside(context, Uri.parse(trackUrl), source: 'order')),
              child: Text(coming ? askodoxWords(te, 'లింక్ పేజీ తెరువు', 'Open the link page') : askodoxWords(te, 'ఎక్కడుందో చూడు', 'See where it is'))),
        if (shop != null)
          TextButton(
              key: const Key('askodoxChatOrderWay'),
              onPressed: () => unawaited(askodoxOpenWay(context, lat: shop.pin?.latitude, lng: shop.pin?.longitude, words: shop.words)),
              child: Text(askodoxWords(te, 'షాప్‌కి దారి', 'Way to the shop'))),
        if (o['can_rate'] == true)
          TextButton(key: const Key('askodoxChatOrderRate'), onPressed: _rate, child: Text(askodoxWords(te, 'రేటింగ్ ఇవ్వండి', 'Rate it'))),
        if (o['can_cancel'] == true)
          TextButton(key: const Key('askodoxChatOrderCancel'), onPressed: _busy ? null : _cancel, child: Text(askodoxWords(te, 'ఆర్డర్ రద్దు', 'Cancel the order'))),
        TextButton(
            key: const Key('askodoxChatShopMenuTrack'),
            onPressed: () => context.push('/order-desk/track/${widget.orderId}'),
            child: Text(askodoxWords(te, 'పూర్తి వివరాలు', 'Full details'))),
      ]),
    ]);
  }
}
