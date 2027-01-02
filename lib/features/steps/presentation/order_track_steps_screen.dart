import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/widgets/chat_pins.dart' show askodoxLiveOrdersProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/order_steps.dart';
import '../../pos/presentation/courier_sheet.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_frontdesk_screens.dart' show AskodoxTableRequestsPanel;
import '../../pos/presentation/shop_rating_screens.dart';
import '../../change_money/change_money.dart';
import '../../fair_deal/fair_deal.dart';
import '../../fast_bill/delivery_live.dart' show AskodoxComingMap, askodoxShopToGo;
import '../../order_care/order_care.dart';
import '../../pack_check/pack_check.dart';
import '../../print/print_track_card.dart';
import '../../town_map/town_map.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/shared/maps/place_row.dart' show AskodoxStillMap, askodoxOpenWay;
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-11-25 (3-step design, batch 31): a customer's own order `/order-desk/track/:oid`.
/// Top = where the order is now (one big line), middle = ONE list (the steps with their times, then the items and the
/// bill), bottom = ONE big button (how will you pay: cash / online, or rate it once it is done, or call the shop).
/// Cancel (asks once), call, shop page live in ⋮. Refreshes every 8 s like before; the rating sheet
/// still opens by itself when the server asks. The old page was removed 2026-12-11.
class AskodoxOrderTrackStepsScreen extends ConsumerStatefulWidget {
  const AskodoxOrderTrackStepsScreen({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<AskodoxOrderTrackStepsScreen> createState() => _OrderTrackStepsState();
}

const _closed = {'done', 'rejected', 'cancelled'};

class _OrderTrackStepsState extends ConsumerState<AskodoxOrderTrackStepsScreen> {
  AskodoxJson? _order;
  Object? _error;
  bool _ratingAsked = false;
  AskodoxWhileInFront? _timer;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = AskodoxWhileInFront(const Duration(seconds: 8), _load, page: this)..start();
  }

  @override
  void dispose() {
    _timer?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await _repo.deskMineOne(widget.orderId);
      if (!mounted) return;
      final wasOpen = !_closed.contains('${_order?['stage']}');
      if (wasOpen && _closed.contains('${o['stage']}')) unawaited(ref.read(askodoxLiveOrdersProvider.notifier).refresh());
      setState(() {
        _order = o;
        _error = null;
      });
      if (_closed.contains('${o['stage']}')) _timer?.stop(); // nothing on it can change any more (audit 2026-12-28)
      if (o['can_rate'] == true && !_ratingAsked) {
        _ratingAsked = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _rate());
      }
    } catch (e) {
      if (mounted && _order == null) setState(() => _error = e);
    }
  }

  /// For the town over the whole screen: this order once more, and what there is to show of it (null = it has come, or is over).
  Future<AskodoxJson?> _liveAgain() async {
    final o = await _repo.deskMineOne(widget.orderId);
    if (!mounted) return null;
    setState(() => _order = o);
    final live = askodoxPosMap(o['live']);
    return _closed.contains('${o['stage']}') || !AskodoxComingMap.shows(live) ? null : live;
  }

  Future<void> _rate() async {
    if (!mounted) return;
    if (await askodoxAskRating(context, ref, widget.orderId) && mounted) {
      askodoxPosSnack(context, askodoxWords(_te, 'ధన్యవాదాలు! ⭐', 'Thank you! ⭐'));
      unawaited(_load());
    }
  }

  /// Owner 2026-12-12: the buyer says "I got it" -- the shop's order moves to Handed over / Served / Delivered.
  Future<void> _gotIt() async {
    try {
      final o = await _repo.deskReceivedMine(widget.orderId);
      if (!mounted) return;
      setState(() => _order = o);
      askodoxPosSnack(context, askodoxWords(_te, 'షాప్‌కి చెప్పాం: మీకు అందింది', 'The shop knows you got it'));
    } catch (e) {
      if (mounted) askodoxPosSnack(context, '$e');
    }
  }

  Future<void> _cancel() async {
    final te = _te;
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'ఆర్డర్ రద్దు చేయాలా?', 'Cancel the order?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
          FilledButton(
              key: const Key('askodoxOrderTrackStepsCancelYes'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(askodoxWords(te, 'రద్దు చేయి', 'Cancel it'))),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      final o = await _repo.deskCancelMine(widget.orderId);
      if (mounted) setState(() => _order = o);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  /// Safe pay (owner 2026-12-11): the buyer says received (money goes to the shop) or problem (it stays held).
  Future<void> _says(String basketId, String answer) async {
    final sure = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxOrderTrackStepsSays',
        text: answer == 'received'
            ? askodoxBoth(_te, 'సరుకు అందిందా? "అందింది" నొక్కితే డబ్బు షాప్‌కి వెళ్తుంది.', 'Got it? "Received" sends the money to the shop.')
            : askodoxBoth(_te, 'సమస్య ఉందా? డబ్బు షాప్‌కి వెళ్ళదు, మా దగ్గరే ఉంటుంది.', 'A problem? The money stays held.'),
        yesLabel: answer == 'received' ? askodoxWords(_te, 'అందింది', 'Received') : askodoxWords(_te, 'సమస్య ఉంది', 'There is a problem'),
        editLabel: answer == 'received' ? askodoxWords(_te, 'సమస్య ఉంది', 'There is a problem') : askodoxWords(_te, 'అందింది', 'Received'),
        noLabel: askodoxWords(_te, 'వెనక్కి', 'Back'));
    // The middle button is the other answer (received <-> problem): asked once more, because it moves the money.
    if (sure == 'edit' && mounted) return _says(basketId, answer == 'received' ? 'problem' : 'received');
    if (sure != 'yes' || !mounted) return;
    try {
      final out = await _repo.escrowSays(basketId, widget.orderId, answer);
      if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
      unawaited(_load());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Future<void> _call(String phone) async {
    try {
      await launchUrl(Uri.parse('tel:$phone'));
    } catch (_) {}
  }

  /// Owner 2026-12-22, a shop that asks for the money first: pay to the shop's own UPI (this order's exact amount), then
  /// "కట్టాను" so the shop checks. ASKODOX never holds it.
  Future<void> _payShop(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _saidPaid() async {
    try {
      final out = await _repo.deskSaidPaid(widget.orderId);
      if (mounted) setState(() => _order = out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Widget _payFirstCard(AskodoxJson first, bool te) => Container(
        key: const Key('askodoxOrderTrackStepsPayFirst'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: askodoxStepGreen)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${first[te ? 'te' : 'en'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if (first['state'] == 'pay') ...[
            const SizedBox(height: 4),
            Text(
                askodoxWords(te, 'డబ్బు నేరుగా షాప్‌కి వెళ్తుంది. షాప్ పంపలేకపోతే షాప్ తిరిగి ఇవ్వాలి.',
                    'The money goes straight to the shop. If the shop cannot send the goods, it must return the money.'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('askodoxOrderTrackStepsSaidPaid'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _saidPaid,
              child: Text(askodoxWords(te, 'కట్టాను', 'I have paid')),
            ),
          ],
        ]),
      );

  /// Cash or online is the customer's choice; the shop sees it on the order (owner 2026-11-18).
  Future<void> _payChoice(AskodoxJson o, int toPay, bool waiting, String? payLink) async {
    final te = _te;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView( // big letters on a small phone
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxStepPaise(toPay), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
            Text(waiting ? (askodoxWords(te, 'షాప్ ఒప్పుకున్నాక కట్టండి', 'Pay after the shop accepts')) : (askodoxWords(te, 'ఎలా కడతారు?', 'How will you pay?')),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('askodoxOrderTrackStepsCash'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: () => Navigator.pop(ctx, 'cash'),
              icon: const Icon(Icons.payments_outlined),
              label: Text(o['pay_choice'] == 'cash' ? (askodoxWords(te, '✓ క్యాష్', '✓ Cash')) : (askodoxWords(te, 'క్యాష్', 'Cash'))),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('askodoxOrderTrackStepsOnline'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
              onPressed: waiting || payLink == null ? null : () => Navigator.pop(ctx, 'online'),
              icon: const Icon(Icons.qr_code_2),
              label: Text(payLink == null && !waiting
                  ? (askodoxWords(te, 'బిల్లు రాగానే ఆన్‌లైన్', 'Pay online once the bill is made'))
                  : (askodoxWords(te, 'ఆన్‌లైన్ (UPI)', 'Online (UPI)'))),
            ),
          ]),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      final out = await _repo.deskPayChoice(widget.orderId, choice);
      if (mounted) setState(() => _order = out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (choice == 'online' && payLink != null) {
      final uri = Uri.tryParse(payLink);
      if (uri != null) {
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      }
    } else if (choice == 'cash' && mounted) {
      askodoxPosSnack(context, askodoxWords(te, 'క్యాష్ కడతారని షాప్‌కి చెప్పాం', 'The shop knows you will pay cash'));
    }
  }

  /// The new look: how far it is, top to bottom, with the times. The step it is at NOW stands out (the same words as the
  /// big line above); the waiting ones stay quiet.
  Widget _calmWay(AskodoxJson o, bool te) {
    final steps = askodoxOrderSteps(o);
    final closed = const ['done', 'rejected', 'cancelled'].contains('${o['stage']}');
    final here = closed ? -1 : steps.lastIndexWhere((s) => s.state == AskodoxStepState.done);
    return AskodoxStepCard(
      child: Column(children: [
        for (final (i, st) in steps.indexed)
          IntrinsicHeight(
            key: Key('askodoxOrderTrackStepsStep-${st.stage}'),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Column(children: [
                Icon(
                    i == here
                        ? Icons.radio_button_checked
                        : st.state == AskodoxStepState.done
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                    size: 24,
                    color: i == here
                        ? AskodoxLook.accentInk
                        : st.state == AskodoxStepState.done
                            ? AskodoxLook.good
                            : AskodoxLook.line),
                if (i < steps.length - 1)
                  Expanded(
                      child: Container(
                          width: 2, color: st.state == AskodoxStepState.done && i != here ? AskodoxLook.good : AskodoxLook.line)),
              ]),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: i < steps.length - 1 ? 14 : 0),
                  // The time beside the words, or under them when the letters are big.
                  child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 10, children: [
                    Text(askodoxOrderStepName(st.stage, te),
                        style: TextStyle(
                            fontSize: 17,
                            height: 1.4,
                            fontWeight: i == here ? FontWeight.w700 : FontWeight.w400,
                            color: st.state == AskodoxStepState.done ? AskodoxLook.text : AskodoxLook.muted)),
                    Text(askodoxClockWords(st.at, te), style: TextStyle(fontSize: 15, height: 1.55, color: AskodoxLook.muted)),
                  ]),
                ),
              ),
            ]),
          ),
      ]),
    );
  }

  /// The new look: what was ordered and what it comes to, in one card.
  Widget _calmBill(AskodoxJson o, AskodoxJson? invoice, int balance, bool te) {
    const money = AskodoxLook.figures;
    return AskodoxStepCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final i in askodoxPosList(o['items']))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${((i['qty'] as num?) ?? 0).round()} × ${i['name']}',
                      style: TextStyle(
                          fontSize: 16,
                          height: 1.35,
                          color: AskodoxLook.text,
                          decoration: i['status'] == 'unavailable' ? TextDecoration.lineThrough : null)),
                  if (i['status'] == 'unavailable')
                    Text(askodoxWords(te, 'ఇది ఈ రోజు లేదు', 'Not available today'), style: TextStyle(fontSize: 14.5, color: AskodoxLook.bad))
                  else if ('${i['note'] ?? ''}'.isNotEmpty)
                    Text('${i['note']}', style: TextStyle(fontSize: 14.5, color: AskodoxLook.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              Text(askodoxStepPaise(askodoxPosInt(i['price_paise']) * ((i['qty'] as num?) ?? 0).round()),
                  style: TextStyle(fontSize: 16, color: AskodoxLook.text, fontFeatures: money)),
            ]),
          ),
        Divider(height: 14, color: AskodoxLook.line),
        Row(children: [
          Expanded(
              child: Text(
                  invoice != null
                      ? '${askodoxWords(te, 'బిల్లు', 'Bill')} ${invoice['number']}'
                      : askodoxWords(te, 'మొత్తం (సుమారు)', 'Total (about)'),
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.text))),
          Text(askodoxStepPaise(invoice != null ? askodoxPosInt(invoice['total_paise']) : askodoxPosInt(o['estimate_paise'])),
              key: const Key('askodoxOrderTrackStepsTotal'),
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AskodoxLook.text, fontFeatures: money)),
        ]),
        if (invoice != null)
          Text(
              balance > 0
                  ? '${askodoxWords(te, 'ఇంకా కట్టాల్సింది', 'Still to pay')}: ${askodoxStepPaise(balance)}'
                  : askodoxWords(te, 'కట్టేశారు ✓', 'Paid ✓'),
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 16, color: balance > 0 ? AskodoxLook.warnStrong : AskodoxLook.good)),
      ]),
    );
  }

  String _kind(String kind, bool te) => switch (kind) {
        'dine_in' => askodoxWords(te, 'ఇక్కడ తింటాను', 'Dine in'),
        'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
        _ => askodoxWords(te, 'పార్సిల్', 'Takeaway'),
      };

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final o = _order;
    final phone = '${o?['business_phone'] ?? ''}';
    final more = [
      if (o?['can_cancel'] == true)
        AskodoxStepMore('askodoxOrderTrackStepsCancel', askodoxWords(te, 'ఆర్డర్ రద్దు', 'Cancel the order'), Icons.cancel_outlined, _cancel),
      if (phone.isNotEmpty) AskodoxStepMore('askodoxOrderTrackStepsCall', askodoxWords(te, 'షాప్‌కి కాల్', 'Call the shop'), Icons.call, () => _call(phone)),
      if ('${o?['business_id'] ?? ''}'.isNotEmpty)
        AskodoxStepMore('askodoxOrderTrackStepsShop', askodoxWords(te, 'షాప్ పేజీ', 'Shop page'), Icons.storefront_outlined,
            () => context.push('/shops/${o!['business_id']}')),
    ];
    final title = o == null ? (askodoxWords(te, 'నా ఆర్డర్', 'My order')) : '${o['business_name'] ?? ''}';
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    if (o == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final waiting = askodoxOrderAwaitsShop(o);
    final payLink = askodoxOrderPayLink(o);
    final invoice = o['invoice'] is Map ? askodoxPosMap(o['invoice']) : null;
    final balance = invoice == null ? 0 : askodoxPosInt(invoice['balance_paise']);
    final toPay = balance > 0 ? balance : askodoxPosInt(o['estimate_paise']);
    final closed = const ['rejected', 'cancelled'].contains('${o['stage']}');
    final safePay = o['pay_choice'] == 'escrow';
    // QR print: its own pay box (the exact amount with paise) lives in the print card, never the cash / online sheet.
    final isPrint = o['print'] is Map;
    final first = askodoxPosMap(o['pay_first']);
    final refund = askodoxPosMap(o['refund']);
    final canPay = !isPrint && !safePay && first.isEmpty && !closed && !(invoice != null && balance == 0) && toPay > 0;
    final promise = askodoxPosMap(o['promise']);
    final trackUrl = '${askodoxPosMap(o['track'])['url'] ?? ''}';
    final live = askodoxPosMap(o['live']);
    final coming = !closed && o['stage'] != 'done' && AskodoxComingMap.shows(live);
    final shop = askodoxShopToGo(o);
    final basketId = '${o['basket_id'] ?? ''}';
    final stageText = o['stage_text'] is Map ? '${(o['stage_text'] as Map)[te ? 'te' : 'en'] ?? ''}' : '${o['stage'] ?? ''}';
    final reason = '${o['reason'] ?? ''}';
    Widget? bottom;
    if (o['can_rate'] == true) {
      bottom = AskodoxStepBottom(
          buttonKey: const Key('askodoxOrderTrackStepsRate'), label: askodoxWords(te, 'రేటింగ్ ఇవ్వండి', 'Rate it'), icon: Icons.star_rounded, onPressed: _rate);
    } else if (first['state'] == 'pay' && payLink != null) {
      final amount = askodoxStepPaise(askodoxPosInt(first['amount_paise']));
      bottom = AskodoxStepBottom(
        buttonKey: const Key('askodoxOrderTrackStepsPayNow'),
        label: te ? 'షాప్‌కి $amount కట్టండి' : askodoxFill('Pay {0} to the shop', [amount]),
        icon: Icons.payments_outlined,
        onPressed: () => _payShop(payLink),
      );
    } else if (canPay) {
      bottom = AskodoxStepBottom(
        buttonKey: const Key('askodoxOrderTrackStepsPay'),
        label: o['pay_choice'] == 'cash'
            ? (te ? '✓ క్యాష్ · ${askodoxStepPaise(toPay)}' : askodoxFill('✓ Cash · {0}', [askodoxStepPaise(toPay)]))
            : (te
                ? '${askodoxStepPaise(toPay)}${AskodoxLook.fresh ? ' · ' : ' — '}ఎలా కడతారు?'
                : askodoxFill('{0}{1}how will you pay?', [askodoxStepPaise(toPay), AskodoxLook.fresh ? ' · ' : ' — '])),
        icon: Icons.payments_outlined,
        onPressed: () => _payChoice(o, toPay, waiting, payLink),
      );
    } else if (phone.isNotEmpty) {
      bottom = AskodoxStepBottom(
          buttonKey: const Key('askodoxOrderTrackStepsCallBig'),
          label: askodoxWords(te, 'షాప్‌కి కాల్', 'Call the shop'),
          icon: Icons.call,
          outline: true,
          onPressed: () => _call(phone));
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxOrderTrackSteps'),
      title: title,
      sub: '${_kind('${o['kind']}', te)}${o['table_name'] != null ? ' · ${o['table_name']}' : ''}',
      question: waiting ? (askodoxWords(te, 'షాప్ ఒప్పుకోవడానికి వేచి ఉంది…', 'Waiting for the shop to accept…')) : stageText,
      hint: waiting
          ? (askodoxWords(te, 'ఒప్పుకోగానే మీకు చెప్తాం. ఇంకా డబ్బు కట్టకండి.', 'You are told the moment they accept. Do not pay yet.'))
          : (reason.isNotEmpty && reason != 'null' ? reason : null),
      more: more,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          if (first.isNotEmpty && '${first['te'] ?? ''}'.isNotEmpty && first['state'] != 'paid') _payFirstCard(first, te),
          if (o['change'] is Map)
            AskodoxChangeCard(
                key: Key('askodoxOrderTrackChange-${widget.orderId}'), orderId: widget.orderId, change: askodoxPosMap(o['change']), te: te, onChanged: _load),
          AskodoxOrderCareCard(
              key: Key('askodoxOrderTrackCare-${widget.orderId}'),
              orderId: widget.orderId,
              cases: askodoxCareToShow(askodoxPosList(o['care']), askodoxPosMap(o['fair'])),
              te: te,
              onChanged: _load),
          if (o['fair'] is Map)
            AskodoxFairCard(
                key: Key('askodoxOrderTrackFair-${widget.orderId}'), orderId: widget.orderId, fair: askodoxPosMap(o['fair']), te: te, onChanged: _load),
          if (refund.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('${refund[te ? 'te' : 'en'] ?? ''}',
                  key: const Key('askodoxOrderTrackStepsRefund'),
                  style: TextStyle(fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800, fontSize: 16, color: askodoxStepBad)),
            ),
          if ('${o['thanks'] ?? ''}'.isNotEmpty)
            Container(
              key: const Key('askodoxOrderTrackStepsThanks'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: AskodoxLook.fresh ? AskodoxLook.saidTint : AskodoxLook.adapt(const Color(0xFFF3ECDE)), borderRadius: BorderRadius.circular(14)),
              child: Text('🙏 ${o['thanks']}',
                  style: AskodoxLook.fresh
                      ? TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text)
                      : const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ),
          if ('${promise['te'] ?? ''}'.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(bottom: AskodoxLook.fresh ? 12 : 6),
              child: Text(AskodoxLook.fresh && !te && '${promise['en'] ?? ''}'.isNotEmpty ? '${promise['en']}' : '${promise['te']}',
                  key: const Key('askodoxOrderTrackStepsPromise'),
                  style: AskodoxLook.fresh
                      ? TextStyle(fontSize: 17, height: 1.4, color: AskodoxLook.accentText)
                      : TextStyle(fontWeight: FontWeight.w700, color: askodoxStepInfo)),
            ),
          if (const ['ready', 'packed', 'out_for_delivery'].contains('${o['stage']}') && (first.isEmpty || first['state'] == 'paid'))
            Padding(
              padding: EdgeInsets.only(bottom: AskodoxLook.fresh ? 12 : 6),
              child: FilledButton.tonal(
                key: const Key('askodoxOrderTrackStepsGotIt'),
                style: AskodoxLook.fresh
                    ? FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(54),
                        backgroundColor: AskodoxLook.saidTint,
                        foregroundColor: AskodoxLook.accentText,
                        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))
                    : null,
                onPressed: _gotIt,
                child: Text(askodoxWords(te, 'అందింది', 'I got it')),
              ),
            ),
          if (coming && AskodoxLook.fresh)
            AskodoxTownCard(
                key: const Key('askodoxOrderTrackStepsMap'), orderId: widget.orderId, live: live, te: te, again: _liveAgain, shopPhone: phone),
          if (AskodoxLook.fresh) _calmWay(o, te),
          if (coming && !AskodoxLook.fresh) AskodoxComingMap(key: const Key('askodoxOrderTrackStepsMap'), orderId: widget.orderId, live: live, te: te),
          if (trackUrl.startsWith('https://'))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('askodoxOrderTrackStepsTrackLink'),
                onPressed: () => _open(trackUrl),
                child: Text(coming ? askodoxWords(te, 'లింక్ పేజీ తెరువు', 'Open the link page') : askodoxWords(te, 'ఎక్కడుందో చూడు', 'See where it is')),
              ),
            ),
          if (shop != null) ...[
            AskodoxStillMap(key: const Key('askodoxOrderTrackStepsShopMap'), at: shop.pin, semantics: askodoxWords(te, 'షాప్ మ్యాప్‌లో', 'The shop on the map')),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('askodoxOrderTrackStepsWay'),
                onPressed: () => unawaited(askodoxOpenWay(context, lat: shop.pin?.latitude, lng: shop.pin?.longitude, words: shop.words)),
                icon: const Icon(Icons.directions_rounded),
                label: Text(askodoxWords(te, 'షాప్‌కి దారి', 'Way to the shop')),
              ),
            ),
          ],
          if (safePay)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                  o['stage'] == 'awaiting_pay'
                      ? askodoxBoth(te, 'సేఫ్ పే: డబ్బు ఇంకా పట్టలేదు', 'Safe pay: money not held yet')
                      : askodoxBoth(te, 'సేఫ్ పే: మీకు అందాక షాప్‌కి వెళ్తుంది', 'Safe pay: the money goes to the shop after you get the order'),
                  key: const Key('askodoxOrderTrackStepsSafePay'),
                  style: TextStyle(color: askodoxStepMuted)),
            ),
          if (safePay && basketId.isNotEmpty && ('${o['delivered_at'] ?? ''}'.isNotEmpty || o['stage'] == 'done'))
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxOrderTrackStepsReceived'),
                  onPressed: () => _says(basketId, 'received'),
                  child: Text(askodoxBoth(te, 'అందింది', 'Received')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxOrderTrackStepsProblem'),
                  onPressed: () => _says(basketId, 'problem'),
                  child: Text(askodoxBoth(te, 'సమస్య', 'Problem')),
                ),
              ),
            ]),
          if (o['can_return'] == true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('askodoxOrderTrackStepsReturn'),
                onPressed: () => context.push('/me/returns${'${o['return_invoice_id'] ?? ''}'.isEmpty ? '' : '?bill=${o['return_invoice_id']}'}'),
                child: Text(askodoxBoth(te, 'తిరిగి ఇవ్వు', 'Return')),
              ),
            ),
          if (AskodoxLook.fresh) _calmBill(o, invoice, balance, te),
          if (isPrint) AskodoxPrintTrackCard(key: Key('askodoxPrintTrack-${widget.orderId}'), orderId: widget.orderId, order: o, onChanged: _load),
          AskodoxPackCheckCard(key: Key('askodoxOrderTrackPack-${widget.orderId}'), orderId: widget.orderId),
          if ('${o['awb'] ?? ''}'.isNotEmpty)
            AskodoxCourierCard(courier: '${o['courier']}', awb: '${o['awb']}', trackUrl: '${o['track_url'] ?? ''}', te: te),
          if (!AskodoxLook.fresh) ...[
          for (final st in askodoxOrderSteps(o))
            Padding(
              key: Key('askodoxOrderTrackStepsStep-${st.stage}'),
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Icon(
                    switch (st.state) {
                      AskodoxStepState.done => Icons.check_circle,
                      AskodoxStepState.now => Icons.radio_button_checked,
                      AskodoxStepState.next => Icons.radio_button_unchecked,
                    },
                    size: 26,
                    color: switch (st.state) {
                      AskodoxStepState.done => askodoxStepDone,
                      AskodoxStepState.now => askodoxStepWarn,
                      AskodoxStepState.next => AskodoxLook.adapt(const Color(0xFF795D41)),
                    }),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(askodoxOrderStepName(st.stage, te),
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: st.state == AskodoxStepState.next ? FontWeight.w500 : FontWeight.w800,
                            color: st.state == AskodoxStepState.next ? askodoxStepMuted : askodoxStepInk))),
                Text(askodoxClockWords(st.at, te), style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
              ]),
            ),
          const Divider(height: 24),
          for (final i in askodoxPosList(o['items']))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${((i['qty'] as num?) ?? 0).round()} × ${i['name']}',
                        style: TextStyle(fontSize: 15, decoration: i['status'] == 'unavailable' ? TextDecoration.lineThrough : null)),
                    if (i['status'] == 'unavailable')
                      Text(askodoxWords(te, 'ఇది ఈ రోజు లేదు', 'Not available today'), style: TextStyle(fontSize: 12, color: askodoxStepBad))
                    else if ('${i['note'] ?? ''}'.isNotEmpty)
                      Text('${i['note']}', style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
                  ]),
                ),
                Text(askodoxStepPaise(askodoxPosInt(i['price_paise']) * ((i['qty'] as num?) ?? 0).round()),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
                child: Text(invoice != null ? '${askodoxWords(te, 'బిల్లు', 'Bill')} ${invoice['number']}' : (askodoxWords(te, 'మొత్తం (సుమారు)', 'Total (about)')),
                    style: const TextStyle(fontWeight: FontWeight.w800))),
            Text(askodoxStepPaise(invoice != null ? askodoxPosInt(invoice['total_paise']) : askodoxPosInt(o['estimate_paise'])),
                key: const Key('askodoxOrderTrackStepsTotal'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          ]),
          if (invoice != null)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                  balance > 0 ? '${askodoxWords(te, 'ఇంకా కట్టాల్సింది', 'Still to pay')}: ${askodoxStepPaise(balance)}' : (askodoxWords(te, 'కట్టేశారు ✓', 'Paid ✓')),
                  style: TextStyle(color: balance > 0 ? askodoxStepWarn : askodoxStepDone, fontWeight: FontWeight.w700)),
            ),
          ],
          if (o['kind'] == 'dine_in' && !const ['placed', 'accepting', 'done', 'rejected', 'cancelled'].contains('${o['stage']}'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AskodoxTableRequestsPanel(key: const Key('askodoxOrderTrackStepsRequests'), orderId: widget.orderId),
            ),
        ]),
      ),
      bottom: bottom,
    );
  }
}
