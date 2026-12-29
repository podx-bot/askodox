import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/ui/ui_switches.dart' show askodoxShopPlansOn;
import '../../shared/widgets/askodox_page_chat_bar.dart';
import '../phone_os/phone_os.dart' show askodoxCheckLiveMic;
import '../pos/data/pos_repository.dart' show askodoxPosList, askodoxPosMap;
import '../pos/presentation/pos_common.dart';
import '../pos/presentation/pos_queue_card.dart';
import '../shop_plans/shop_plan_data.dart';
import '../shop_plans/shop_plan_limit.dart';
import '../steps/domain/step_logic.dart';
import 'fast_bill_desk.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/how_many.dart';

/// The result of the newest fast bill + any bill the shop's rules refused (owner's canvas, screen 3).
class AskodoxFastBillCard extends ConsumerWidget {
  const AskodoxFastBillCard({super.key, required this.businessId, required this.onChange, this.onChangeSaved, this.live});
  final String businessId;

  /// An order with a live card of its own is not shown here too.
  final bool Function(String orderId)? live;

  /// "Change": the bill was taken back (nothing was sent); put its items on the page again.
  final ValueChanged<AskodoxFastBill> onChange;

  /// "Change" after it was saved (same day); null = opens the bill.
  final ValueChanged<AskodoxFastBill>? onChangeSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = askodoxPosTe(context);
    final desk = ref.watch(askodoxFastBillDeskProvider(businessId));
    final now = desk.current;
    final order = '${askodoxPosMap(now?.result?['order'])['id'] ?? ''}';
    final bill = order.isNotEmpty && askodoxPosList(now?.result?['problems']).isEmpty && (live?.call(order) ?? false) ? null : now;
    if (bill == null && desk.refused.isEmpty && desk.rejected == 0 && desk.tokens.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (desk.rejected > 0)
          TextButton(
            key: const Key('askodoxFastBillRejected'),
            // The old shop dashboard that held these is gone (owner 2026-12-18): the same card opens here, so the
            // counter stays where it is.
            onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => SafeArea(
                    child: AskodoxPosQueueCard(businessId: businessId, padding: const EdgeInsets.all(12)))),
            child: Text(te
                ? 'నెట్ లేనప్పుడు చేసిన ${askodoxHowMany(desk.rejected, 'బిల్లు', 'బిల్లులు')} నమోదు కాలేదు — ఇక్కడ చూడండి'
                : askodoxFill('{0} bills made without internet were not accepted — see them here', [desk.rejected])),
          ),
        for (final r in desk.refused) _refused(desk, r, te),
        if (desk.tokens.isNotEmpty)
          Wrap(spacing: 6, children: [
            for (final t in desk.tokens)
              InputChip(
                key: Key('askodoxFastBillTokenChip-${t.token}'),
                label: Text('${askodoxWords(te, 'టోకెన్', 'Token')} ${t.token} · ${askodoxStepRupees(t.totalPaise)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                onDeleted: () => desk.dropToken(t),
                deleteIcon: const Icon(Icons.close, size: 18),
                deleteButtonTooltipMessage: askodoxWords(te, 'తీసేయి', 'Remove'),
              ),
          ]),
        if (bill != null)
          // Swipe it left or right when the order is over (owner 2026-12-18): it leaves the screen, the bill stays.
          Dismissible(
            key: ValueKey('askodoxFastBillSwipe-${bill.txn}'),
            direction: askodoxFastNeedsEye(bill) ? DismissDirection.none : DismissDirection.horizontal,
            confirmDismiss: (_) async => identical(desk.current, bill) && !askodoxFastNeedsEye(bill),
            onDismissed: (_) {
              if (!desk.hide(bill)) return;
              final messenger = ScaffoldMessenger.maybeOf(context);
              messenger?.hideCurrentSnackBar();
              messenger?.showSnackBar(SnackBar(
                key: const Key('askodoxFastBillGone'),
                duration: const Duration(seconds: 4),
                content: Text(askodoxWords(te, 'కార్డు తీసేశాను, బిల్లు భద్రంగా ఉంది', 'Card removed, the bill is kept'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                action: SnackBarAction(
                    key: const Key('askodoxFastBillBack'), label: askodoxWords(te, 'తిరిగి తెచ్చు', 'Bring back'), onPressed: desk.unhide),
              ));
            },
            child: _card(context, desk, bill, te),
          ),
      ]),
    );
  }

  Widget _refused(AskodoxFastBillDesk desk, AskodoxFastBill bill, bool te) => Container(
        key: Key('askodoxFastBillRefused-${bill.txn}'),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
        decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              te
                  ? 'ఈ బిల్లు అవ్వలేదు: ${bill.summary} · ${askodoxStepRupees(bill.totalPaise)}'
                  : askodoxFill('This bill was not made: {0} · {1}', [bill.summary, askodoxStepRupees(bill.totalPaise)]),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
          if (bill.error != null) Text(bill.error!.message(te), style: TextStyle(color: AskodoxLook.warnText)),
          Row(children: [
            TextButton(
              key: const Key('askodoxFastBillFix'),
              onPressed: () {
                desk.drop(bill);
                onChange(bill);
              },
              child: Text(askodoxWords(te, 'సరిచేయి', 'Fix it')),
            ),
            TextButton(
              key: const Key('askodoxFastBillDrop'),
              onPressed: () => desk.drop(bill),
              child: Text(askodoxWords(te, 'వదిలేయి', 'Drop it')),
            ),
          ]),
        ]),
      );

  Widget _card(BuildContext context, AskodoxFastBillDesk desk, AskodoxFastBill bill, bool te) {
    final held = bill.stage == AskodoxFastStage.holding;
    final order = bill.order != null;
    final way = bill.pay == 'cash'
        ? (te ? 'క్యాష్' : 'cash')
        : bill.pay == 'upi' || bill.order?['payments'] is List
            ? 'UPI'
            : (askodoxWords(te, 'డబ్బు ఇంకా తీసుకోలేదు', 'not paid yet'));
    final what = switch (bill.kind) {
      'dine_in' => askodoxWords(te, 'టేబుల్', 'Table'),
      'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
      _ => askodoxWords(te, 'పార్సిల్', 'Parcel'),
    };
    final problem = askodoxPosList(bill.result?['problems']).map((p) => p['step']).any((s) => s == 'bill' || s == 'accept');
    final status = order
        ? (bill.stage == AskodoxFastStage.waiting
            ? (te ? '$what · నెట్ కోసం ఆగింది, దానంతట అదే వెళ్తుంది' : askodoxFill('{0} · waiting for the internet, it will go by itself', [what]))
            : '$what · $way')
        : switch (bill.stage) {
      AskodoxFastStage.waiting => te ? '$way · నెట్ కోసం ఆగింది, దానంతట అదే వెళ్తుంది' : askodoxFill('{0} · waiting for the internet, it will go by itself', [way]),
      AskodoxFastStage.kept => te ? 'బిల్లు అయింది · $way · నెట్ వచ్చాక వెళ్తుంది' : askodoxFill('Bill made · {0} · sent when the internet is back', [way]),
      _ => te ? 'బిల్లు అయింది · $way' : askodoxFill('Bill made · {0}', [way]),
    };
    final white = TextStyle(color: AskodoxLook.sheet);
    return Container(
      key: const Key('askodoxFastBillCard'),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(color: AskodoxLook.good, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          // The amount stands on the left: a floating button on the right edge of a phone never covers it.
          Text(askodoxStepRupees(bill.totalPaise),
              key: const Key('askodoxFastBillTotal'), style: white.copyWith(fontSize: 34, fontWeight: FontWeight.w900)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (bill.token > 0)
                Text(te ? 'టోకెన్ ${bill.token}' : askodoxFill('Token {0}', [bill.token]),
                    key: const Key('askodoxFastBillToken'), style: white.copyWith(fontSize: 24, height: 1.2, fontWeight: FontWeight.w900)),
              Text(status, style: white.copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
              Text(bill.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: white.copyWith(fontSize: 15)),
            ]),
          ),
        ]),
        if (problem)
          Text(askodoxWords(te, 'ఆర్డర్ వెళ్ళింది, బిల్లు మాత్రం అవ్వలేదు. వచ్చిన ఆర్డర్లలో క్యాష్ నొక్కండి.', 'The order is sent but not billed. Tap Cash in Live orders.'),
              key: const Key('askodoxFastBillProblem'), style: white.copyWith(fontSize: 16, fontWeight: FontWeight.w900)),
        if (bill.stage == AskodoxFastStage.saved && bill.totalChanged)
          Text(
              te
                  ? 'ధర మారింది: ముందు ${askodoxStepRupees(bill.shownPaise)} చూపించాను, బిల్లు ${askodoxStepRupees(bill.totalPaise)}. తీసుకున్న డబ్బు చూసుకోండి.'
                  : askodoxFill('The price changed: I showed {0}, the bill is {1}. Check the money you took.', [askodoxStepRupees(bill.shownPaise), askodoxStepRupees(bill.totalPaise)]),
              key: const Key('askodoxFastBillTotalChanged'),
              style: white.copyWith(fontSize: 16, fontWeight: FontWeight.w900)),
        if (held && !desk.paused) ...[
          const SizedBox(height: 6),
          TweenAnimationBuilder<double>(
            key: ValueKey('askodoxFastBillTime-${bill.txn}'),
            tween: Tween(begin: 1, end: 0),
            duration: desk.holdOf(bill),
            builder: (_, left, __) => LinearProgressIndicator(
                value: left, minHeight: 5, color: AskodoxLook.sheet, backgroundColor: AskodoxLook.sheet54, borderRadius: BorderRadius.circular(3)),
          ),
        ],
        Wrap(alignment: WrapAlignment.spaceBetween, children: [
          if (held || bill.stage == AskodoxFastStage.saved)
            TextButton(
              key: const Key('askodoxFastBillChange'),
              style: TextButton.styleFrom(foregroundColor: AskodoxLook.sheet, minimumSize: const Size(64, 48)),
              onPressed: () {
                final back = desk.takeBack();
                if (back != null) {
                  onChange(back);
                } else if (bill.stage == AskodoxFastStage.saved) {
                  if (order) {
                    context.push('/desk/$businessId');
                    return;
                  }
                  final change = onChangeSaved;
                  if (change != null) {
                    desk.drop(bill);
                    change(bill);
                  } else {
                    context.push('/pos/$businessId/invoice/${bill.invoice!['id']}');
                  }
                }
              },
              child: Text(order && !held ? (askodoxWords(te, 'ఆర్డర్లు చూడు', 'See orders')) : (askodoxWords(te, 'మార్చు', 'Change')), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          if (held)
            TextButton(
              key: const Key('askodoxFastBillCancel'),
              style: TextButton.styleFrom(foregroundColor: AskodoxLook.sheet, minimumSize: const Size(64, 48)),
              onPressed: desk.takeBack,
              child: Text(askodoxWords(te, 'రద్దు', 'Cancel'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          if (bill.stage == AskodoxFastStage.saved && bill.invoice != null)
            TextButton(
              key: const Key('askodoxFastBillOpen'),
              style: TextButton.styleFrom(foregroundColor: AskodoxLook.sheet, minimumSize: const Size(64, 48)),
              onPressed: () => context.push('/pos/$businessId/invoice/${bill.invoice!['id']}'),
              child: Text(askodoxWords(te, 'WhatsApp / ప్రింట్', 'WhatsApp / print'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
        ]),
      ]),
    );
  }
}

/// Press, say the bill, let go (owner's canvas, screens 1-2). A short tap keeps listening until the next tap, for a
/// person who cannot hold it. The words come out of the same mic as the bottom bar's.
class AskodoxHoldMic extends ConsumerStatefulWidget {
  const AskodoxHoldMic({super.key, required this.onWords, this.onLive, this.onListening, this.onLetGo, this.size = 84, this.businessId = '', this.label = ''});

  /// What the button is for ('' = the bill), read by a screen reader.
  final String label;

  /// The shop whose plan holds the voice entries (owner 2026-12-16); '' = no plan is asked.
  final String businessId;

  /// [complete] false = the person did not end it (the time limit): the words are shown, never billed by themselves.
  final void Function(String words, bool complete) onWords;
  final ValueChanged<String>? onLive;

  /// true once the mic is really open ("speak now"), false when it is over.
  final ValueChanged<bool>? onListening;

  /// The moment he lets go, before the words are written down.
  final VoidCallback? onLetGo;
  final double size;

  @override
  ConsumerState<AskodoxHoldMic> createState() => _AskodoxHoldMicState();
}

class _AskodoxHoldMicState extends ConsumerState<AskodoxHoldMic> {
  static const _tapIsShorter = Duration(milliseconds: 350);
  final _mic = GlobalKey<AskodoxPageChatBarState>();
  AskodoxBarMicPhase _phase = AskodoxBarMicPhase.idle;
  DateTime? _downAt;
  Future<void>? _starting;
  bool _ours = false;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    unawaited(askodoxCheckLiveMic().then((_) {}, onError: (_) {}));
    if (askodoxShopPlansOn && widget.businessId.isNotEmpty) {
      unawaited(ref.read(askodoxShopPlanDeskProvider).read(widget.businessId).then((_) {}, onError: (_) {}));
    }
  }

  void _down() {
    if (_phase == AskodoxBarMicPhase.reading) return;
    if (_phase == AskodoxBarMicPhase.listening) {
      _downAt = null; // the second tap ends a "tap to talk"
      unawaited(_finish());
      return;
    }
    if (askodoxShopPlansOn && widget.businessId.isNotEmpty) {
      final plan = ref.read(askodoxShopPlanDeskProvider).of(widget.businessId);
      if (plan != null && !plan.can('voice')) {
        unawaited(askodoxShowPlanLimit(context, widget.businessId, 'voice')); // before the first word, never mid-bill
        return;
      }
    }
    _ours = false;
    _downAt = DateTime.now();
    _starting = _mic.currentState?.start().then((_) {
      if (!mounted || _phase != AskodoxBarMicPhase.listening) return;
      HapticFeedback.mediumImpact(); // "speak now": only when the mic is open
      setState(() => _open = true);
      widget.onListening?.call(true);
    });
  }

  void _up() {
    final at = _downAt;
    _downAt = null;
    if (at == null || DateTime.now().difference(at) < _tapIsShorter) return;
    unawaited(_finish());
  }

  /// A call / another gesture broke the press: nothing is billed.
  void _broken() {
    if (_downAt == null) return;
    _downAt = null;
    unawaited(() async {
      await _starting;
      await _mic.currentState?.cancel();
    }());
  }

  Future<void> _finish() async {
    widget.onLetGo?.call();
    await _starting; // let go before the mic had opened
    _ours = true;
    await _mic.currentState?.finish(send: true);
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final on = _open && _phase == AskodoxBarMicPhase.listening;
    return Stack(alignment: Alignment.center, children: [
      Offstage(
        child: OverflowBox(
          minWidth: 320,
          maxWidth: 320,
          minHeight: 0,
          maxHeight: 300,
          child: ExcludeFocus(
            child: AskodoxPageChatBar(
              key: _mic,
              keyPrefix: 'askodoxHoldMicBar',
              lang: lang,
              talk: false,
              readingAbove: false,
              onSend: (_) {},
              onLive: widget.onLive,
              onWords: (words) {
                widget.onWords(words, _ours);
                return true;
              },
              onPhase: (p) {
                if (!mounted) return;
                final over = p == AskodoxBarMicPhase.idle;
                setState(() {
                  _phase = p;
                  if (over) _open = false;
                });
                if (over) widget.onListening?.call(false);
              },
            ),
          ),
        ),
      ),
      Semantics(
        button: true,
        label: widget.label.isNotEmpty ? widget.label : askodoxWords(te, 'పట్టుకుని బిల్లు చెప్పండి', 'Hold and say the bill'),
        onTap: _down,
        child: Listener(
          key: const Key('askodoxHoldMicButton'),
          onPointerDown: (_) => _down(),
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _broken(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AskodoxLook.accent,
              border: Border.all(color: on ? AskodoxLook.warnStrong : AskodoxLook.accent, width: on ? 6 : 0),
            ),
            child: _phase == AskodoxBarMicPhase.reading
                ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, color: AskodoxLook.onAccent))
                : Icon(Icons.mic_rounded, size: widget.size * 0.5, color: AskodoxLook.onAccent),
          ),
        ),
      ),
    ]);
  }
}

/// The bill page's own number pad: always there, so the phone's keyboard never covers the page (owner 2026-12-16).
/// Three short rows: 1 2 3 ⌫ / 4 5 6 0 / 7 8 9 and a dot (things sold by weight) or C.
class AskodoxBillPad extends StatelessWidget {
  const AskodoxBillPad({super.key, required this.onKey, this.dot = false, this.keyHeight = 46});
  final ValueChanged<String> onKey;
  final bool dot;
  final double keyHeight;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final rows = [
      const ['1', '2', '3', 'del'],
      const ['4', '5', '6', '0'],
      ['7', '8', '9', dot ? '.' : 'C'],
    ];
    Widget cell(String k) => Expanded(
          child: SizedBox(
            height: keyHeight,
            child: Material(
              color: AskodoxLook.bg,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: AskodoxLook.line)),
              child: InkWell(
                key: Key('askodoxPadKey-$k'),
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onKey(k);
                },
                child: Center(
                  child: k == 'del'
                      ? Semantics(
                          label: askodoxWords(te, 'తగ్గించు', 'Erase'), child: Icon(Icons.backspace_outlined, size: 22, color: AskodoxLook.text))
                      : Semantics(
                          label: k == 'C' ? (askodoxWords(te, 'ఖాళీ చేయి', 'Clear')) : null,
                          child: Text(k, style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: AskodoxLook.text))),
                ),
              ),
            ),
          ),
        );
    return Column(key: const Key('askodoxBillPad'), mainAxisSize: MainAxisSize.min, children: [
      for (final (r, row) in rows.indexed) ...[
        if (r > 0) const SizedBox(height: 6),
        Row(children: [
          for (final (i, k) in row.indexed) ...[if (i > 0) const SizedBox(width: 6), cell(k)],
        ]),
      ],
    ]);
  }
}
