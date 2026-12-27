import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/early_access.dart';
import '../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider;
import 'buddy_logic.dart';
import 'buddy_store.dart';
import 'buddy_widgets.dart';

const askodoxBuddyCornerSize = 40.0;

/// Whether the header shows the friend's corner (an invitation before a pick, the friend after it).
bool askodoxBuddyCornerShown(AskodoxBuddyState state) =>
    state.loaded && (state.picked || !state.pickerOff) && !askodoxEarlyAccessSoon('/me/buddy');

/// The friend's small face at the top right of the chat (owner 2026-12-12). Before a pick it is a 🐣 that opens the
/// picker (never a sheet that opens by itself). After a pick: tap = the friend's page; once a day from 5 am a dot asks
/// "feed me?" (అవును / సరిచెయ్యి / కాదు, owner 2026-12-20: no ఆపు; సరిచెయ్యి opens the friend's page to change it);
/// when money comes in on this phone it shows the cheer picture and the amount for 4 s, with NO voice (the payment
/// voice already spoke).
class AskodoxBuddyCorner extends ConsumerStatefulWidget {
  const AskodoxBuddyCorner({super.key, this.lang = 'te', this.big});
  final String lang;

  /// New look (owner 2026-12-27): the same friend standing on Home, this tall, with no round frame. Null = the header corner.
  final double? big;

  @override
  ConsumerState<AskodoxBuddyCorner> createState() => _AskodoxBuddyCornerState();
}

class _AskodoxBuddyCornerState extends ConsumerState<AskodoxBuddyCorner> with WidgetsBindingObserver {
  final _label = OverlayPortalController();
  final _link = LayerLink();
  Timer? _every, _back;
  String _cheer = '';

  String _t(String en, String te, String hi) => widget.lang == 'te' ? te : (widget.lang == 'hi' ? hi : en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _every = Timer.periodic(const Duration(minutes: 5), (_) => unawaited(_lookForMoney()));
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_lookForMoney()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _every?.cancel();
    _back?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_lookForMoney());
  }

  /// Reads this phone's own payment rows (never the server). The first look only records the newest row.
  Future<void> _lookForMoney() async {
    final me = ref.read(askodoxBuddyProvider);
    if (!me.picked || !mounted) return;
    List<Map<String, Object?>> events;
    try {
      events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
    } catch (_) {
      return;
    }
    if (!mounted || events.isEmpty) return;
    final notifier = ref.read(askodoxBuddyProvider.notifier);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (me.cheeredMs == 0) {
      await notifier.update(me.copy(cheeredMs: askodoxBuddyNewestIn(events).clamp(1, now)));
      return;
    }
    final cheer = askodoxBuddyCheerFrom(events, me.cheeredMs, now);
    if (cheer == null) return;
    await notifier.update(ref.read(askodoxBuddyProvider).copy(cheeredMs: cheer.atMs));
    if (!mounted) return;
    setState(() => _cheer = askodoxBuddyCheerWords(cheer.amountPaise, widget.lang));
    _label.show();
    _back?.cancel();
    _back = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      _label.hide();
      setState(() => _cheer = '');
    });
  }

  Future<void> _open(AskodoxBuddyState me) async {
    if (!me.picked || !askodoxBuddyHelloDue(DateTime.now(), picked: true, off: me.helloOff, lastDay: me.helloDay)) {
      unawaited(context.push('/me/buddy'));
      return;
    }
    final notifier = ref.read(askodoxBuddyProvider.notifier);
    final today = askodoxBuddyDay(DateTime.now());
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('askodoxBuddyHello'),
        content: Row(children: [
          SizedBox(width: 72, height: 72, child: AskodoxBuddyFace(animal: me.animal, pose: 'idle')),
          const SizedBox(width: 12),
          Expanded(
            child: Text(askodoxBuddyLine('morning', widget.lang),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          ),
        ]),
        actions: [
          TextButton(
              key: const Key('askodoxBuddyHelloEdit'),
              onPressed: () => Navigator.pop(context, 'edit'),
              child: Text(_t('Change', 'సరిచెయ్యి', 'बदलें'))),
          OutlinedButton(
              key: const Key('askodoxBuddyHelloNo'),
              onPressed: () => Navigator.pop(context, 'no'),
              child: Text(_t('No', 'కాదు', 'नहीं'))),
          FilledButton(
              key: const Key('askodoxBuddyHelloYes'),
              onPressed: () => Navigator.pop(context, 'yes'),
              child: Text(_t('Yes', 'అవును', 'हाँ'))),
        ],
      ),
    );
    final latest = ref.read(askodoxBuddyProvider);
    if (choice == 'edit') {
      // సరిచెయ్యి: no feeding now; the friend's page opens to change the friend (asked again tomorrow).
      await notifier.update(latest.copy(helloDay: today));
      if (mounted) unawaited(context.push('/me/buddy'));
    } else if (choice == 'no' || choice == null) {
      await notifier.update(latest.copy(helloDay: today));
    } else {
      await notifier.update(latest.copy(helloDay: today));
      if (mounted) unawaited(context.push('/me/buddy?start=feed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(askodoxBuddyProvider);
    if (!askodoxBuddyCornerShown(me)) return const SizedBox.shrink();
    final hello = me.picked && askodoxBuddyHelloDue(DateTime.now(), picked: true, off: me.helloOff, lastDay: me.helloDay);
    final face = me.picked
        ? AskodoxBuddyFace(animal: me.animal, pose: _cheer.isNotEmpty ? 'cheer' : 'idle')
        : (widget.big != null
            // Not picked yet: the puppy stands there; a tap opens the picker.
            ? const AskodoxBuddyFace(animal: 'puppy')
            : const FittedBox(child: Text('🐣', style: TextStyle(fontSize: 26))));
    final side = widget.big ?? askodoxBuddyCornerSize;
    final onHome = widget.big != null;
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _label,
        overlayChildBuilder: (_) => CompositedTransformFollower(
          link: _link,
          targetAnchor: onHome ? Alignment.centerRight : Alignment.bottomRight,
          followerAnchor: onHome ? Alignment.centerLeft : Alignment.topRight,
          offset: Offset(0, onHome ? 0 : 6),
          child: Align(
            alignment: onHome ? Alignment.centerLeft : Alignment.topRight,
            child: Material(
              color: AskodoxLook.cardA,
              elevation: 3,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(_cheer,
                    key: const Key('askodoxBuddyCheer'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.good)),
              ),
            ),
          ),
        ),
        child: Tooltip(
          message: me.picked ? me.nameIn(widget.lang) : _t('Pick your friend', 'నీ బొమ్మను ఎంచుకో', 'अपना दोस्त चुनो'),
          child: InkWell(
            key: const Key('askodoxBuddyCorner'),
            customBorder: onHome ? null : const CircleBorder(),
            borderRadius: onHome ? BorderRadius.circular(24) : null,
            onTap: () => unawaited(_open(me)),
            child: SizedBox(
              width: side,
              height: side,
              child: Stack(children: [
                Positioned.fill(
                  child: onHome ? face : Container(
                    decoration: BoxDecoration(color: AskodoxLook.bgTop, shape: BoxShape.circle),
                    padding: const EdgeInsets.all(3),
                    child: ClipOval(child: face),
                  ),
                ),
                if (hello)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: SizedBox(
                      width: 11,
                      height: 11,
                      child: DecoratedBox(decoration: BoxDecoration(color: AskodoxLook.accent, shape: BoxShape.circle)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
