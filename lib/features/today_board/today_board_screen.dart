import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_fonts.dart';
import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../pos/data/pos_repository.dart';
import '../pos/data/seen_before.dart';
import 'today_board_logic.dart';
import 'today_board_store.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';

/// Everything the board reads, each part on its own: a part the person may not see (a cashier and the month's money)
/// or that failed is null and its card says so or stays away. Nothing here writes to the server.
class AskodoxTodayBoardData {
  const AskodoxTodayBoardData({this.hub, this.attendance, this.month, this.week = const {}});
  final AskodoxJson? hub;
  final AskodoxJson? attendance;
  final AskodoxJson? month;

  /// staff ref -> date -> that day's attendance record.
  final Map<String, Map<String, Object?>> week;
}

/// The board as it was seen last today, for this sign-in only: it stands there (with its line) while the new one is read, which
/// takes up to twenty requests in a shop with many people.
final _seen = Expando<Map<String, AskodoxTodayBoardData>>();

String _seenKey(String shop, DateTime now) => '$shop|${now.year}-${now.month}-${now.day}';

final askodoxTodayBoardProvider = FutureProvider.autoDispose.family<AskodoxTodayBoardData, String>((ref, shop) async {
  final repo = ref.watch(askodoxPosRepositoryProvider);
  final now = ref.read(askodoxTodayBoardClockProvider)();
  Future<AskodoxJson?> safe(Future<AskodoxJson> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return null;
    }
  }

  final parts = await Future.wait([safe(() => repo.hub(shop)), safe(() => repo.attendanceToday(shop))]);
  final hub = parts[0], att = parts[1];
  final role = '${hub?['role'] ?? ''}';
  final month = const {'owner', 'manager', 'accountant'}.contains(role) ? await safe(() => repo.hubMonth(shop)) : null;
  final week = <String, Map<String, Object?>>{};
  final people = (att?['people'] is List ? att!['people'] as List : const []).whereType<Map>().take(8).toList();
  for (final p in people) {
    final refId = '${p['ref'] ?? ''}';
    final days = <String, Object?>{};
    for (final m in askodoxBoardWeekMonths(now)) {
      final got = await safe(() => repo.attendanceMonth(shop, ref: refId, month: m));
      for (final d in (got?['days'] is List ? got!['days'] as List : const []).whereType<Map>()) {
        days['${d['date']}'] = d['att'];
      }
    }
    week[refId] = days;
  }
  final board = AskodoxTodayBoardData(hub: hub, attendance: att, month: month, week: week);
  // Without an answer (no net) the board seen before stays the better one for the next time.
  if (hub != null) _seen[repo] = {_seenKey(shop, now): board};
  return board;
});

/// The today board (owner 2026-12-19): shop time, today's numbers, the month's target mountain, the savings jar and the
/// attendance garden on one page. Every card fills itself from the shop's own records; the owner only says
/// అవును / సరిచెయ్యి / కాదు where something is offered (owner 2026-12-20: no ఆపు).
class AskodoxTodayBoardScreen extends ConsumerWidget {
  const AskodoxTodayBoardScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final data = ref.watch(askodoxTodayBoardProvider(businessId));
    final now = ref.watch(askodoxTodayBoardClockProvider)();
    final before = _seen[ref.watch(askodoxPosRepositoryProvider)]?[_seenKey(businessId, now)];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఈ రోజు బోర్డు', "Today's board"))),
      body: SafeArea(
        child: data.when(
          loading: () => before == null
              ? const AskodoxPageLoading()
              : AskodoxSeenBefore(old: true, child: _board(before, now, te)),
          error: (_, __) => Center(
              child: Text(askodoxWords(te, 'ఇప్పుడు చూపలేకపోయాం. మళ్ళీ ప్రయత్నించండి.', 'Could not show this now. Please try again.'))),
          data: (d) => RefreshIndicator(
            onRefresh: () => ref.refresh(askodoxTodayBoardProvider(businessId).future),
            child: _board(d, now, te),
          ),
        ),
      ),
    );
  }

  Widget _board(AskodoxTodayBoardData d, DateTime now, bool te) => ListView(
        key: const Key('askodoxTodayBoard'),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 96),
        children: [
          _SkyCard(hours: AskodoxShopHours.from(_settings(d)['start_time'], _settings(d)['end_time']), now: now, te: te),
          _NumbersCard(shop: businessId, hub: d.hub, te: te),
          if (d.month != null) _TargetCard(shop: businessId, month: d.month!, now: now, te: te),
          _JarCard(shop: businessId, now: now, te: te),
          _GardenCard(shop: businessId, attendance: d.attendance, week: d.week, now: now, te: te),
        ],
      );

  static Map _settings(AskodoxTodayBoardData d) => d.attendance?['settings'] is Map ? d.attendance!['settings'] as Map : const {};
}

Widget _card({required Key key, required IconData icon, required String title, required Widget child, Widget? action}) =>
    Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: AskodoxLook.accentText),
          const SizedBox(width: 10),
          Expanded(
              child: Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AskodoxLook.text))),
          if (action != null) action,
        ]),
        const SizedBox(height: 10),
        child,
      ]),
    );

/// అవును / సరిచెయ్యి / కాదు in one row (owner rule: three answers, nothing else to learn). సరిచెయ్యి always changes
/// the offer (another amount); కాదు = no, nothing lost.
Widget _yesEditNo(String key, bool te, {required VoidCallback onYes, required VoidCallback onEdit, required VoidCallback onNo}) {
  const size = Size(0, 44);
  const pad = EdgeInsets.symmetric(horizontal: 14);
  Widget b(String id, String label, VoidCallback onTap, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(right: 6, top: 8),
        child: main
            ? FilledButton(
                key: Key('$key-$id'),
                style: FilledButton.styleFrom(
                    backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent, minimumSize: size, padding: pad),
                onPressed: onTap,
                child: Text(label))
            : OutlinedButton(
                key: Key('$key-$id'),
                style: OutlinedButton.styleFrom(minimumSize: size, padding: pad),
                onPressed: onTap,
                child: Text(label)),
      );
  return Wrap(children: [
    b('yes', askodoxWords(te, 'అవును', 'Yes'), onYes, main: true),
    b('edit', askodoxWords(te, 'సరిచెయ్యి', 'Change'), onEdit),
    b('no', askodoxWords(te, 'కాదు', 'No'), onNo),
  ]);
}

/// A rupee amount typed in a sheet; null = closed.
Future<int?> _askRupees(BuildContext context, String title, {int startPaise = 0, required bool te}) async {
  final box = TextEditingController(text: startPaise > 0 ? '${startPaise ~/ 100}' : '');
  final r = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        const SizedBox(height: 12),
        TextField(
          key: const Key('askodoxBoardRupeesBox'),
          controller: box,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)],
          decoration: const InputDecoration(prefixText: '₹ '),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('askodoxBoardRupeesSave'),
          onPressed: () {
            final v = int.tryParse(box.text) ?? 0;
            Navigator.of(sheet).pop(v > 0 ? v * 100 : null);
          },
          child: Text(askodoxWords(te, 'సరే', 'Save')),
        ),
      ]),
    ),
  );
  // The sheet is still animating out here, so the box is left to the sheet (disposing it now breaks the closing frame).
  return r;
}

// ---------------------------------------------------------------------------------------------------------------
// 1. Shop time: a sky that follows the shop's own hours, with a ring of the open day.

class _SkyCard extends StatelessWidget {
  const _SkyCard({required this.hours, required this.now, required this.te});
  final AskodoxShopHours hours;
  final DateTime now;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final phase = hours.phase(now);
    final night = phase == AskodoxShopPhase.closed;
    final sky = switch (phase) {
      AskodoxShopPhase.beforeOpen => const [AskodoxBoardArt.dawnTop, AskodoxBoardArt.dawnMid, AskodoxBoardArt.dawnGround],
      AskodoxShopPhase.morning => const [AskodoxBoardArt.morningTop, AskodoxBoardArt.morningMid, AskodoxBoardArt.morningGround],
      AskodoxShopPhase.afternoon => const [AskodoxBoardArt.noonTop, AskodoxBoardArt.noonMid, AskodoxBoardArt.noonGround],
      AskodoxShopPhase.evening => const [AskodoxBoardArt.eveningTop, AskodoxBoardArt.eveningMid, AskodoxBoardArt.eveningGround],
      AskodoxShopPhase.closed => const [AskodoxBoardArt.nightTop, AskodoxBoardArt.nightMid, AskodoxBoardArt.nightGround],
    };
    final ink = night ? AskodoxLook.camText : AskodoxLook.inkOnLight;
    final (big, small) = askodoxBoardSkyWords(hours, now, te: te);
    return _card(
      key: const Key('askodoxBoardSky'),
      icon: night ? Icons.nightlight_round : Icons.wb_sunny_outlined,
      title: askodoxWords(te, 'షాప్ సమయం', 'Shop time'),
      child: Container(
        height: 132,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: sky)),
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _SkyPainter(done: hours.done(now), night: night))),
          Positioned(
              left: 16,
              bottom: 14,
              right: 120,
              child: Text(big,
                  key: const Key('askodoxBoardSkyWords'),
                  style: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w900, color: ink))),
          Positioned(
            right: 14,
            top: 18,
            child: SizedBox(
              width: 96,
              height: 96,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox(
                    width: 96,
                    height: 96,
                    child: CircularProgressIndicator(
                        value: hours.done(now),
                        strokeWidth: 9,
                        color: night ? AskodoxBoardArt.gold : AskodoxLook.tileTeal,
                        backgroundColor: AskodoxBoardArt.ringTrack)),
                Padding(
                  padding: const EdgeInsets.all(14),
                  // A long word gets a wider line made smaller, so it is never cut in the middle.
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                          width: small.length > 16 ? 84 : 68,
                          child: Text(small,
                              key: const Key('askodoxBoardRing'),
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w800, color: ink)))),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _SkyPainter extends CustomPainter {
  _SkyPainter({required this.done, required this.night});
  final double done;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    // The sun (or the moon at night) walks across the left part of the sky as the day goes.
    final w = size.width - 130;
    final x = 24 + w * (night ? .7 : done.clamp(0.0, 1.0));
    final y = 30 + 18 * math.sin(math.pi * (night ? .7 : done)).abs() * -1 + 18;
    canvas.drawCircle(Offset(x, y), 17, Paint()..color = night ? AskodoxBoardArt.moon : AskodoxBoardArt.sun);
    if (night) {
      canvas.drawCircle(Offset(x + 7, y - 5), 15, Paint()..color = AskodoxBoardArt.nightMid);
      for (final s in const [Offset(40, 20), Offset(90, 40), Offset(150, 18), Offset(200, 46)]) {
        if (s.dx < size.width - 130) canvas.drawCircle(s, 1.8, Paint()..color = AskodoxBoardArt.starTrail);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SkyPainter old) => old.done != done || old.night != night;
}

// ---------------------------------------------------------------------------------------------------------------
// 2. Today's numbers: from the shop's own bills and payments (the hub), each tile opens its page.

class _NumbersCard extends StatelessWidget {
  const _NumbersCard({required this.shop, required this.hub, required this.te});
  final String shop;
  final AskodoxJson? hub;
  final bool te;

  @override
  Widget build(BuildContext context) {
    int n(Object? m, String k) => m is Map ? (int.tryParse('${m[k] ?? 0}') ?? 0) : 0;
    final h = hub;
    final tiles = h == null
        ? const <(String, String, String, IconData, String)>[]
        : [
            if (askodoxHubShows(h, 'sales'))
              ('sales', askodoxWords(te, 'అమ్మకాలు', 'Sales'), askodoxBoardRupees(n(h['sales'], 'paise')), Icons.receipt_long_rounded,
                  '/pos/$shop/day'),
            if (askodoxHubShows(h, 'split')) ...[
              ('cash', askodoxWords(te, 'క్యాష్', 'Cash'), askodoxBoardRupees(n(h['split'], 'cash_paise')), Icons.payments_outlined,
                  '/pos/$shop/day'),
              ('upi', 'UPI', askodoxBoardRupees(n(h['split'], 'online_paise')), Icons.qr_code_2_rounded, '/pos/$shop/day'),
            ],
            ('low', askodoxWords(te, 'తక్కువ స్టాక్', 'Low stock'), '${n(h['menu'], 'low_stock')}', Icons.inventory_2_outlined,
                '/pos/$shop/items'),
          ];
    return _card(
      key: const Key('askodoxBoardNumbers'),
      icon: Icons.receipt_long_rounded,
      title: askodoxWords(te, 'ఈ రోజు లెక్కలు', 'Today\'s numbers'),
      child: h == null
          ? Text(askodoxWords(te, 'ఇప్పుడు లెక్కలు చదవలేకపోయాం.', 'Could not read today\'s numbers now.'),
              style: TextStyle(color: AskodoxLook.muted))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                for (final (id, label, value, icon, route) in tiles)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Material(
                        color: AskodoxLook.raised,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          key: Key('askodoxBoardTile-$id'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => context.push(route),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                            child: Column(children: [
                              Icon(icon, color: AskodoxLook.accentText),
                              const SizedBox(height: 4),
                              FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(value,
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                          color: AskodoxLook.text,
                                          fontFeatures: AskodoxLook.figures))),
                              FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 88), // two long words go on two lines
                                      child: Text(label,
                                          maxLines: 2,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)))),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
              if (askodoxHubShows(h, 'sales')) ...[
                const SizedBox(height: 8),
                Text(
                    te
                        ? 'ఈ రోజు ${askodoxHowMany(n(h['sales'], 'bills'), 'బిల్లు', 'బిల్లులు')}. బిల్లులు, పేమెంట్ల నుండి తానే నిండుతుంది.'
                        : askodoxFill('{0} bills today. Fills itself from bills and payments.', [n(h['sales'], 'bills')]),
                    style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
              ],
            ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// 3. The month's target mountain: flags at 25 / 50 / 75 / 100 %, the climber at this month's sales.

class _TargetCard extends ConsumerWidget {
  const _TargetCard({required this.shop, required this.month, required this.now, required this.te});
  final String shop;
  final AskodoxJson month;
  final DateTime now;
  final bool te;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(askodoxTodayBoardStoreProvider)[shop] ?? const AskodoxBoardShop();
    final ym = '${month['month'] ?? ''}';
    final sold = int.tryParse('${month['paise'] ?? 0}') ?? 0;
    final last = int.tryParse('${month['last_month_paise'] ?? 0}') ?? 0;
    final target = store.targetFor(ym);
    final offer = askodoxBoardTargetSuggestion(last);
    final notifier = ref.read(askodoxTodayBoardStoreProvider.notifier);

    Future<void> typeOwn() async {
      final v = await _askRupees(context, askodoxWords(te, 'ఈ నెల టార్గెట్ ఎంత?', 'This month\'s target?'), startPaise: target > 0 ? target : offer, te: te);
      if (v != null) await notifier.put(shop, store.copy(targetMonth: ym, targetPaise: v));
    }

    Widget body;
    if (target > 0) {
      final part = (sold / target).clamp(0.0, 1.0);
      final left = target - sold;
      final days = askodoxBoardDaysLeft(now);
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            height: 140,
            width: double.infinity,
            child: CustomPaint(key: const Key('askodoxBoardMountain'), painter: _MountainPainter(part, dark: AskodoxLook.isDark))),
        const SizedBox(height: 8),
        Text('${askodoxBoardRupees(sold)} / ${askodoxBoardRupees(target)}  ·  ${(part * 100).floor()}%',
            key: const Key('askodoxBoardTargetLine'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.text, fontFeatures: AskodoxLook.figures)),
        const SizedBox(height: 2),
        Text(
            left <= 0
                ? (askodoxWords(te, 'టార్గెట్ చేరారు! 🎉', 'Target reached! 🎉'))
                : (te
                    ? 'ఇంకా ${askodoxBoardRupees(left)}. రోజుకి ${askodoxBoardRupees((left / days).ceil())} అమ్మితే చేరుతారు.'
                    : askodoxFill('{0} more to sell: sell {1} a day to reach it.', [askodoxBoardRupees(left), askodoxBoardRupees((left / days).ceil())])),
            style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      ]);
    } else if (offer > 0 && store.targetNo != ym) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            te
                ? 'పోయిన నెల ${askodoxBoardRupees(last)} అమ్మారు. ఈ నెల టార్గెట్ ${askodoxBoardRupees(offer)} పెట్టనా?'
                : askodoxFill("Last month you sold {0}. Set this month's target at {1}?", [askodoxBoardRupees(last), askodoxBoardRupees(offer)]),
            key: const Key('askodoxBoardTargetOffer'),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        _yesEditNo('askodoxBoardTarget', te,
            onYes: () => unawaited(notifier.put(shop, store.copy(targetMonth: ym, targetPaise: offer))),
            onEdit: () => unawaited(typeOwn()),
            onNo: () => unawaited(notifier.put(shop, store.copy(targetNo: ym)))),
      ]);
    } else {
      body = Row(children: [
        Expanded(
          child: Text(
              te ? 'ఈ నెల ఇప్పటివరకు ${askodoxBoardRupees(sold)}. టార్గెట్ పెడితే కొండ కనిపిస్తుంది.' : askodoxFill('{0} so far this month. Set a target to see the mountain.', [askodoxBoardRupees(sold)]),
              style: TextStyle(fontSize: 14, color: AskodoxLook.text)),
        ),
        TextButton(key: const Key('askodoxBoardTargetSet'), onPressed: typeOwn, child: Text(askodoxWords(te, 'పెట్టు', 'Set'))),
      ]);
    }
    return _card(
      key: const Key('askodoxBoardTarget'),
      icon: Icons.flag_outlined,
      title: askodoxWords(te, 'నెల టార్గెట్ కొండ', 'Monthly target mountain'),
      action: target > 0
          ? IconButton(
              key: const Key('askodoxBoardTargetEdit'),
              tooltip: askodoxWords(te, 'మార్చు', 'Change'),
              icon: Icon(Icons.edit_rounded, color: AskodoxLook.muted, size: 20),
              onPressed: typeOwn)
          : null,
      child: body,
    );
  }
}

class _MountainPainter extends CustomPainter {
  _MountainPainter(this.part, {required this.dark});
  final double part;
  final bool dark;

  @override
  void paint(Canvas c, Size s) {
    final sky = dark ? AskodoxBoardArt.hillSkyNight : AskodoxBoardArt.hillSky;
    c.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(14)), Paint()..color = sky);
    final top = Offset(s.width * .58, 16);
    final hill = Path()
      ..moveTo(0, s.height)
      ..lineTo(top.dx, top.dy)
      ..lineTo(s.width, s.height)
      ..close();
    c.drawPath(hill, Paint()..color = dark ? AskodoxBoardArt.hillNight : AskodoxBoardArt.hill);
    final start = Offset(s.width * .06, s.height - 6);
    Offset at(double p) => Offset.lerp(start, top + const Offset(0, 6), p)!;
    c.drawLine(start, at(1), Paint()
      ..color = AskodoxBoardArt.starTrail
      ..strokeWidth = 3);
    // The climber.
    final me = at(part);
    c.drawCircle(me - const Offset(0, 8), 8, Paint()..color = AskodoxBoardArt.teal);
    c.drawCircle(me - const Offset(0, 8), 8, Paint()
      ..color = AskodoxBoardArt.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    for (final p in const [.25, .5, .75, 1.0]) {
      final o = at(p);
      c.drawLine(o, o - const Offset(0, 22), Paint()
        ..color = AskodoxBoardArt.pole
        ..strokeWidth = 2);
      c.drawPath(
          Path()
            ..moveTo(o.dx, o.dy - 22)
            ..lineTo(o.dx + 14, o.dy - 17)
            ..lineTo(o.dx, o.dy - 12)
            ..close(),
          Paint()..color = p <= part + 1e-9 ? AskodoxBoardArt.flagOn : AskodoxBoardArt.flagOff);
      final tp = TextPainter(
          text: TextSpan(
              text: '${(p * 100).round()}%',
              style: TextStyle(
                  fontFamily: AskodoxLook.font,
                  fontFamilyFallback: askodoxFontFallback,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: dark ? AskodoxBoardArt.labelNight : AskodoxBoardArt.pole)),
          textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(c, Offset(o.dx + 16, o.dy - 28));
    }
  }

  @override
  bool shouldRepaint(covariant _MountainPainter old) => old.part != part || old.dark != dark;
}

// ---------------------------------------------------------------------------------------------------------------
// 4. The savings jar: rent / EMI / GST / anything, filled by the owner's own "yes, I put it aside". No money moves.

class _JarCard extends ConsumerWidget {
  const _JarCard({required this.shop, required this.now, required this.te});
  final String shop;
  final DateTime now;
  final bool te;

  static String goalName(String goal, bool te) => switch (goal) {
        'rent' => askodoxWords(te, 'అద్దె', 'Rent'),
        'emi' => 'EMI',
        'gst' => 'GST',
        _ => askodoxWords(te, 'పొదుపు', 'Savings'),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(askodoxTodayBoardStoreProvider)[shop] ?? const AskodoxBoardShop();
    final jar = store.jar;
    final notifier = ref.read(askodoxTodayBoardStoreProvider.notifier);
    final today = askodoxBoardWeek(now).last;
    Future<void> save(AskodoxBoardJar j) => notifier.put(shop, store.copy(jar: j));

    Future<void> start(String goal) async {
      final v = await _askRupees(context, te ? '${goalName(goal, true)} కోసం ఎంత కావాలి?' : askodoxFill('How much for {0}?', [goalName(goal, false)]),
          te: te);
      if (v != null) await save(AskodoxBoardJar(goal: goal, goalPaise: v));
    }

    Widget body;
    if (!jar.set) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(askodoxWords(te, 'దేని కోసం పొదుపు మొదలుపెట్టాలి?', 'What do you want to save for?'),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final g in const ['rent', 'emi', 'gst', 'other'])
            ActionChip(key: Key('askodoxBoardJarGoal-$g'), label: Text(goalName(g, te)), onPressed: () => unawaited(start(g))),
        ]),
      ]);
    } else {
      final part = (jar.savedPaise / jar.goalPaise).clamp(0.0, 1.0);
      final daily = askodoxBoardDailySave(jar.goalPaise, jar.savedPaise, now);
      final ask = !jar.stopped && daily > 0 && jar.lastDay != today;
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 90,
              height: 112,
              child: CustomPaint(key: const Key('askodoxBoardJarPicture'), painter: _JarPainter(part, dark: AskodoxLook.isDark))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(te ? '${goalName(jar.goal, true)} కోసం' : askodoxFill('For {0}', [goalName(jar.goal, false)]),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
              const SizedBox(height: 2),
              Text('${askodoxBoardRupees(jar.savedPaise)} / ${askodoxBoardRupees(jar.goalPaise)}',
                  key: const Key('askodoxBoardJarLine'),
                  style: TextStyle(fontSize: 16, color: AskodoxLook.text, fontFeatures: AskodoxLook.figures)),
              const SizedBox(height: 4),
              if (part >= 1)
                Text(askodoxWords(te, 'డబ్బా నిండింది! 🎉', 'The jar is full! 🎉'), style: TextStyle(fontSize: 13, color: AskodoxLook.good))
              else if (ask)
                Text(
                    te
                        ? 'ఈ రోజు ${askodoxBoardRupees(daily)} పక్కన పెట్టారా?'
                        : askodoxFill('Did you put {0} aside today?', [askodoxBoardRupees(daily)]),
                    key: const Key('askodoxBoardJarAsk'),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AskodoxLook.text))
              else
                Text(
                    jar.stopped
                        ? (askodoxWords(te, 'ఇక అడగను. మళ్ళీ కావాలంటే ✏ నొక్కండి.', 'Not asking any more. Tap ✏ to start again.'))
                        : (askodoxWords(te, 'రేపు మళ్ళీ అడుగుతాను.', 'I will ask again tomorrow.')),
                    style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ]),
          ),
        ]),
        if (part < 1 && ask)
          // కాదు = not today (asked again tomorrow); సరిచెయ్యి = the amount really put aside today.
          _yesEditNo('askodoxBoardJar', te,
              onYes: () => unawaited(save(jar.copy(savedPaise: jar.savedPaise + daily, lastDay: today))),
              onEdit: () async {
                final v = await _askRupees(context, askodoxWords(te, 'ఈ రోజు ఎంత పక్కన పెట్టారు?', 'How much did you put aside today?'),
                    startPaise: daily, te: te);
                if (v != null) await save(jar.copy(savedPaise: jar.savedPaise + v, lastDay: today));
              },
              onNo: () => unawaited(save(jar.copy(lastDay: today)))),
        const SizedBox(height: 6),
        Text(askodoxWords(te, 'డబ్బు ఎక్కడికీ వెళ్ళదు; మీరు పక్కన పెట్టింది మాత్రమే గుర్తుంటుంది.', 'No money moves; it only remembers what you put aside.'),
            style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
      ]);
    }
    return _card(
      key: const Key('askodoxBoardJar'),
      icon: Icons.savings_outlined,
      title: askodoxWords(te, 'పొదుపు డబ్బా', 'Savings jar'),
      action: jar.set
          ? IconButton(
              key: const Key('askodoxBoardJarEdit'),
              tooltip: askodoxWords(te, 'మార్చు', 'Change'),
              icon: Icon(Icons.edit_rounded, color: AskodoxLook.muted, size: 20),
              onPressed: () async {
                final v = await _askRupees(context, askodoxWords(te, 'ఎంత కావాలి?', 'How much do you need?'), startPaise: jar.goalPaise, te: te);
                if (v != null) await save(jar.copy(goalPaise: v, stopped: false));
              })
          : null,
      child: body,
    );
  }
}

class _JarPainter extends CustomPainter {
  _JarPainter(this.fill, {required this.dark});
  final double fill;
  final bool dark;

  @override
  void paint(Canvas c, Size s) {
    final body = RRect.fromRectAndRadius(Rect.fromLTWH(6, 16, s.width - 12, s.height - 18), const Radius.circular(18));
    c.drawRRect(body, Paint()..color = dark ? AskodoxBoardArt.jarGlassNight : AskodoxBoardArt.jarGlass);
    c.save();
    c.clipRRect(body);
    final h = s.height - 18;
    c.drawRect(Rect.fromLTWH(0, 16 + h * (1 - fill), s.width, s.height), Paint()..color = AskodoxBoardArt.jarMoney);
    final coins = (fill * 9).round();
    for (var i = 0; i < coins; i++) {
      c.drawCircle(Offset(20.0 + (i % 3) * 25, s.height - 13 - (i ~/ 3) * 17), 8, Paint()..color = AskodoxBoardArt.coin);
    }
    c.restore();
    c.drawRRect(body, Paint()
      ..color = AskodoxBoardArt.jarRim
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(18, 2, s.width - 36, 14), const Radius.circular(4)),
        Paint()..color = AskodoxBoardArt.teal);
    final tp = TextPainter(
        text: TextSpan(
            text: '${(fill * 100).floor()}%',
            style: const TextStyle(
                fontFamily: AskodoxLook.font,
                fontFamilyFallback: askodoxFontFallback,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: AskodoxBoardArt.white,
                shadows: [
              Shadow(color: AskodoxBoardArt.shadow, blurRadius: 3),
            ])),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(c, Offset((s.width - tp.width) / 2, s.height * .42));
  }

  @override
  bool shouldRepaint(covariant _JarPainter old) => old.fill != fill || old.dark != dark;
}

// ---------------------------------------------------------------------------------------------------------------
// 5. The attendance garden: one plant a day for the last 7 days, per person (a staff member sees only themself).

class _GardenCard extends StatelessWidget {
  const _GardenCard({required this.shop, required this.attendance, required this.week, required this.now, required this.te});
  final String shop;
  final AskodoxJson? attendance;
  final Map<String, Map<String, Object?>> week;
  final DateTime now;
  final bool te;

  static const _te = ['సో', 'మం', 'బు', 'గు', 'శు', 'శ', 'ఆ'];
  static const _en = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

  @override
  Widget build(BuildContext context) {
    final people = (attendance?['people'] is List ? attendance!['people'] as List : const []).whereType<Map>().take(8).toList();
    final days = askodoxBoardWeek(now);
    Widget body;
    if (people.isEmpty) {
      body = Row(children: [
        Expanded(
            child: Text(askodoxWords(te, 'సిబ్బంది హాజరు ఇంకా లేదు.', 'No staff attendance yet.'),
                style: TextStyle(fontSize: 14, color: AskodoxLook.text))),
        TextButton(
            key: const Key('askodoxBoardGardenOpen'),
            onPressed: () => context.push('/biz/$shop/staff/today'),
            child: Text(askodoxWords(te, 'హాజరు', 'Attendance'))),
      ]);
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const SizedBox(width: 76),
          for (final d in days)
            Expanded(
                child: Text((te ? _te : _en)[DateTime.parse(d).weekday - 1],
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted))),
        ]),
        for (final p in people) ...[
          const SizedBox(height: 6),
          Row(key: Key('askodoxBoardGardenRow-${p['ref']}'), children: [
            SizedBox(
                width: 76,
                child: Text('${p['name'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.text))),
            for (final d in days)
              Expanded(
                child: SizedBox(
                    height: 34,
                    child: CustomPaint(
                        painter: _BloomPainter(askodoxBoardBloom(
                            d == days.last && p['today'] is Map ? p['today'] : week['${p['ref']}']?[d]),
                            dark: AskodoxLook.isDark))),
              ),
          ]),
          () {
            final count = [
              for (final d in days)
                askodoxBoardBloom(d == days.last && p['today'] is Map ? p['today'] : week['${p['ref']}']?[d])
            ].where((b) => b == AskodoxBloom.flower).length;
            return Padding(
              padding: const EdgeInsets.only(left: 76, top: 2),
              child: Text(te ? 'ఈ వారం ${askodoxHowMany(count, 'రోజు', 'రోజులు')} టైమ్‌కి' : askodoxFill('{0} days on time this week', [count]),
                  style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            );
          }(),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 12, children: [
          for (final (b, label) in [
            (AskodoxBloom.flower, askodoxWords(te, 'టైమ్‌కి', 'On time')),
            (AskodoxBloom.bud, askodoxWords(te, 'లేట్', 'Late')),
            (AskodoxBloom.leave, askodoxWords(te, 'సెలవు', 'Leave')),
            (AskodoxBloom.grass, askodoxWords(te, 'రాలేదు', 'Absent')),
          ])
            Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 20, height: 22, child: CustomPaint(painter: _BloomPainter(b, dark: AskodoxLook.isDark))),
              const SizedBox(width: 3),
              Text(label, style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
            ]),
        ]),
      ]);
    }
    return _card(key: const Key('askodoxBoardGarden'), icon: Icons.event_available_rounded, title: askodoxWords(te, 'హాజరు తోట', 'Attendance garden'), child: body);
  }
}

class _BloomPainter extends CustomPainter {
  _BloomPainter(this.bloom, {required this.dark});
  final AskodoxBloom bloom;
  final bool dark;

  @override
  void paint(Canvas c, Size s) {
    final cx = s.width / 2, base = s.height - 2;
    final stem = Paint()
      ..color = AskodoxBoardArt.stem
      ..strokeWidth = 2.2;
    switch (bloom) {
      case AskodoxBloom.none:
        c.drawCircle(Offset(cx, base - 3), 2.5, Paint()..color = dark ? AskodoxBoardArt.ringTrack : AskodoxBoardArt.dot);
      case AskodoxBloom.grass:
        for (final dx in const [-5.0, 0.0, 5.0]) {
          c.drawLine(Offset(cx + dx, base), Offset(cx + dx * 1.6, base - 11), stem);
        }
      case AskodoxBloom.leave:
        c.drawLine(Offset(cx, base), Offset(cx, base - 14), stem);
        c.drawOval(Rect.fromCenter(center: Offset(cx + 5, base - 12), width: 11, height: 6), Paint()..color = AskodoxBoardArt.leaf);
      case AskodoxBloom.bud:
        c.drawLine(Offset(cx, base), Offset(cx, base - 16), stem);
        c.drawOval(Rect.fromCenter(center: Offset(cx, base - 20), width: 9, height: 12), Paint()..color = AskodoxBoardArt.bud);
      case AskodoxBloom.flower:
        c.drawLine(Offset(cx, base), Offset(cx, base - 15), stem);
        final centre = Offset(cx, base - 21);
        for (var i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          c.drawCircle(centre + Offset(math.cos(a) * 6, math.sin(a) * 6), 4.6, Paint()..color = AskodoxBoardArt.petal);
        }
        c.drawCircle(centre, 3.6, Paint()..color = AskodoxBoardArt.gold);
    }
  }

  @override
  bool shouldRepaint(covariant _BloomPainter old) => old.bloom != bloom || old.dark != dark;
}
