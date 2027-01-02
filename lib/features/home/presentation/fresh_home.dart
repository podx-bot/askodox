import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../config/theme/askodox_fonts.dart';
import '../../../config/theme/askodox_look.dart';
import '../../../core/app_files/app_picture.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/providers/backend_providers.dart';
import '../../agents/agent_picker.dart' show askodoxSidePagesProvider;
import '../../auth/presentation/opening_look.dart' show askodoxOpeningPictures;
import '../../business/presentation/biz_hub.dart' show askodoxBizAllowed, askodoxBizHubProvider, askodoxBizRoute;
import '../../pos/data/pos_payment_alerts.dart' show askodoxPaymentAlertsBridgeProvider;
import '../../pos/data/pos_repository.dart' show AskodoxJson, askodoxHubShows, askodoxPosInt, askodoxPosMap, askodoxPosRepositoryProvider;
import '../../pos/domain/pos_money.dart' show askodoxShortPaise;
import '../../pos/domain/money_ledger.dart' show askodoxItemsFromPhone;
import '../../profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import '../data/home_for_you.dart';
import '../domain/shopping_mode.dart';
import 'chat_confirm_row.dart' show askodoxConfirmWords;
import '../../../core/i18n/how_many.dart';
import '../../../core/i18n/app_words.dart';

/// HOME OF THE NEW LOOK (owner 2026-12-27, docs/designs/new-look): a greeting for the time of day, today's
/// number in big figures and ONE thing ASKODOX offers to do, answered అవును / సరిచెయ్యి / కాదు. Nothing here is a second
/// copy of a page: the number opens the talk about today, the ask goes to the chat or to its own page.

/// A wish for the time of day, never a remark on the hour (owner 2026-12-25).
String askodoxDayGreeting(DateTime now, String lang, [String name = '']) {
  final wish = askodoxDayWish(now, lang);
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty ? wish : '$wish, $first';
}

/// Yesterday's sales out of `hub/month` ({today, days: [{date, paise}]}); null when that answer cannot know it (the 1st
/// of a month, no answer). A day with no bills is a real 0.
int? askodoxYesterdayPaise(Object? month) {
  final m = askodoxPosMap(month);
  final today = DateTime.tryParse('${m['today'] ?? ''}');
  final days = m['days'];
  if (today == null || today.day == 1 || days is! List) return null;
  final y = DateTime.utc(today.year, today.month, today.day - 1);
  final key = '${y.year}-${'${y.month}'.padLeft(2, '0')}-${'${y.day}'.padLeft(2, '0')}';
  for (final d in days) {
    if (askodoxPosMap(d)['date'] == key) return askodoxPosInt(askodoxPosMap(d)['paise']);
  }
  return 0;
}

/// The line under today's sales. More than yesterday is said; less is not (the day is not over): only the fact.
(String, bool)? askodoxYesterdayLine(int today, int? yesterday, String lang) {
  if (yesterday == null || yesterday <= 0) return null;
  if (today > yesterday) {
    final more = askodoxShortPaise(today - yesterday);
    return (
      switch (lang) {
        'te' => 'నిన్నటి కంటే $more ఎక్కువ',
        'hi' => 'कल से $more ज़्यादा',
        _ => askodoxSaid('{0} more than yesterday', [more]),
      },
      true
    );
  }
  final y = askodoxShortPaise(yesterday);
  return (switch (lang) { 'te' => 'నిన్న మొత్తం $y', 'hi' => 'कल कुल $y', _ => askodoxSaid('Yesterday in all {0}', [y]) }, false);
}

/// One thing ASKODOX offers: its words; అవును opens [open] when there is one, else says [say] to the chat; సరిచెయ్యి puts
/// [say] into the box to be changed.
class AskodoxHomeOffer {
  const AskodoxHomeOffer(this.id, this.words, {required this.say, this.open = ''});
  final String id, words, say, open;
}

/// Today's date in India, as the server writes it (the hub's own `date`).
String askodoxIndiaDay(DateTime now) =>
    now.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10);

/// The shop's offers that are due now, the most waiting first (new orders, then dues, then low stock). [shop] = its id;
/// [money] = this person may see the shop's money (the owner's ticks, not the role's name).
List<AskodoxHomeOffer> askodoxHomeOffers(AskodoxJson hub, String shop, String lang, {required bool money}) {
  String t(String te, String hi, String en) => switch (lang) { 'te' => te, 'hi' => hi, _ => en };
  final orders = askodoxPosInt(askodoxPosMap(hub['orders'])['new']);
  final dues = askodoxPosMap(hub['dues']);
  final duesPaise = askodoxPosInt(dues['paise']);
  final people = askodoxPosInt(dues['people']);
  final low = askodoxPosInt(askodoxPosMap(hub['menu'])['low_stock']);
  return [
    if (orders > 0)
      AskodoxHomeOffer(
          'orders',
          t(orders == 1 ? 'ఒక కొత్త ఆర్డర్ వచ్చింది. చూపించనా?' : '$orders కొత్త ఆర్డర్లు వచ్చాయి. చూపించనా?',
              orders == 1 ? 'एक नया ऑर्डर आया है। दिखाऊँ?' : '$orders नए ऑर्डर आए हैं। दिखाऊँ?',
              askodoxSaid(orders == 1 ? 'One new order came. Shall I show it?' : '{0} new orders came. Shall I show them?', [orders])),
          say: t('కొత్త ఆర్డర్లు చూపించు', 'नए ऑर्डर दिखाओ', askodoxSaid('Show the new orders')),
          open: askodoxBizRoute(shop, 'orders.incoming')),
    if (duesPaise > 0 && money)
      AskodoxHomeOffer(
          'dues',
          t(
              people > 1
                  ? '$people మంది దగ్గర ${askodoxShortPaise(duesPaise)} బాకీ ఉంది. గుర్తు పంపనా?'
                  : '${askodoxShortPaise(duesPaise)} బాకీ రావాలి. గుర్తు పంపనా?',
              people > 1
                  ? '$people लोगों से ${askodoxShortPaise(duesPaise)} लेना है। याद दिलाऊँ?'
                  : '${askodoxShortPaise(duesPaise)} लेना है। याद दिलाऊँ?',
              people > 1
                  ? askodoxSaid('{0} people owe you {1}. Shall I send reminders?', [people, askodoxShortPaise(duesPaise)])
                  : askodoxSaid('{0} is due to you. Shall I send a reminder?', [askodoxShortPaise(duesPaise)])),
          say: t('బాకీ గుర్తులు పంపు', 'बाकी की याद भेजो', askodoxSaid('Send dues reminders'))),
    if (low > 0)
      AskodoxHomeOffer(
          'stock',
          t(low == 1 ? 'ఒక ఐటమ్ స్టాక్ తక్కువగా ఉంది. చూపించనా?' : '${askodoxHowMany(low, 'ఐటమ్', 'ఐటమ్స్')} స్టాక్ తక్కువగా ఉన్నాయి. చూపించనా?',
              'कम स्टॉक वाली चीज़ें: $low। दिखाऊँ?', askodoxSaid(low == 1 ? 'One item is low in stock. Shall I show it?' : '{0} items are low in stock. Shall I show them?', [low])),
          say: t('స్టాక్ తక్కువ ఉన్నవి ఏవి?', 'कौन सी चीज़ें कम हैं?', askodoxSaid('What is low in stock?'))),
  ];
}

const askodoxNewLookAsksKey = 'askodox.newlook.asks.v1';

final _yesterdayProvider = FutureProvider.autoDispose.family<int?, String>((ref, shop) async {
  try {
    return askodoxYesterdayPaise(await ref.watch(askodoxPosRepositoryProvider).hubMonth(shop));
  } catch (_) {
    return null;
  }
});

/// Money this phone saw come in today (Me side); 0 = nothing seen, nothing shown.
final _cameTodayProvider = FutureProvider.autoDispose<int>((ref) async {
  try {
    final now = DateTime.now();
    final events = await ref.watch(askodoxPaymentAlertsBridgeProvider).localEvents();
    return askodoxItemsFromPhone(events, const [], const {}, const {})
        .where((i) =>
            i.direction == 'in' && i.at.year == now.year && i.at.month == now.month && i.at.day == now.day)
        .fold<int>(0, (s, i) => s + i.amountPaise);
  } catch (_) {
    return 0;
  }
});

class AskodoxFreshHome extends ConsumerStatefulWidget {
  const AskodoxFreshHome({
    super.key,
    required this.lang,
    required this.onSay,
    required this.onEdit,
    required this.asks,
    this.guidance,
    this.chosen = false,
    this.busy = false,
    this.clock = DateTime.now,
  });

  final String lang;

  /// The words go to the chat as the person's own.
  final ValueChanged<String> onSay;

  /// సరిచెయ్యి: the words go into the box to be changed.
  final ValueChanged<String> onEdit;

  /// What stands under the greeting: the "you can ask" chips or the chosen agent's pages; with an offer on the screen
  /// (true) only what must never be hidden (bills waiting for the net).
  final Widget Function(bool offered) asks;

  /// ASKODOX has something to say right now (no net, pick your categories ...): it takes the greeting's place.
  final String? guidance;

  /// The person chose a kind of work on the pill: its pages ([asks]) stand here, not the offer.
  final bool chosen;
  final bool busy;
  final DateTime Function() clock;

  @override
  ConsumerState<AskodoxFreshHome> createState() => _AskodoxFreshHomeState();
}

/// The offer made for this person (the others are the shop's own numbers).
const _you = 'you';

class _AskodoxFreshHomeState extends ConsumerState<AskodoxFreshHome> with WidgetsBindingObserver {
  Timer? _every;
  bool _front = true;
  String _noDay = '';
  Set<String> _no = {};

  /// The language of the screens, not of the last answer ([AskodoxFreshHome.lang] follows the talk).
  String get _page => Localizations.localeOf(context).languageCode;

  String get _today {
    final d = widget.clock();
    return '${d.year}-${d.month}-${d.day}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _every = Timer.periodic(const Duration(minutes: 3), (_) => _fetchAgain());
    unawaited(_loadNo());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(askodoxHomeForYouProvider.notifier).fresh(_page));
    });
  }

  /// Back on Home from a page over it (a bill was made, an order taken): the numbers are read again at once.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final front = TickerMode.valuesOf(context).enabled; // false while another page or tab covers this one
    if (front == _front) return;
    _front = front;
    if (front) WidgetsBinding.instance.addPostFrameCallback((_) => _fetchAgain());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _every?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!widget.chosen) unawaited(askodoxBackOnEmptyHome(ref, widget.clock()));
    _fetchAgain();
  }

  /// The numbers and the greeting are read again (the old ones stay on screen until the new ones are here).
  void _fetchAgain() {
    if (!mounted || !_front) return;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    final shop = ref.read(askodoxSidePagesProvider).valueOrNull?.shop;
    if (shop != null) {
      ref.invalidate(askodoxBizHubProvider(shop));
      ref.invalidate(_yesterdayProvider(shop));
    }
    ref.invalidate(_cameTodayProvider);
    unawaited(ref.read(askodoxHomeForYouProvider.notifier).fresh(_page));
    setState(() {});
  }

  Future<void> _loadNo() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getStringList(askodoxNewLookAsksKey) ?? const [];
      if (!mounted || kept.isEmpty) return;
      setState(() {
        _noDay = kept.first;
        _no = kept.skip(1).toSet();
      });
    } catch (_) {}
  }

  Future<void> _sayNo(String id) async {
    setState(() {
      if (_noDay != _today) _no = {};
      _noDay = _today;
      _no = {..._no, id};
    });
    try {
      await (await SharedPreferences.getInstance()).setStringList(askodoxNewLookAsksKey, [_noDay, ..._no]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.lang;
    String t(String te, String hi, String en) => switch (lang) { 'te' => te, 'hi' => hi, _ => en };
    final screen = MediaQuery.sizeOf(context);
    final small = screen.width < 350 || screen.height < 640;
    final seller = ref.watch(askodoxSellerModeProvider);
    final name = ref.watch(askodoxUserProfileProvider).valueOrNull?.name ??
        ref.watch(authSessionProvider).user?.displayName ??
        '';
    final shop = seller ? ref.watch(askodoxSidePagesProvider).valueOrNull?.shop : null;
    final pair = shop == null ? null : ref.watch(askodoxBizHubProvider(shop)).valueOrNull;
    // An answer kept from yesterday (the app left open, no net) is never shown as today's.
    final hub = pair == null || '${pair.$2['date'] ?? ''}' != askodoxIndiaDay(widget.clock()) ? null : pair.$2;
    // The shop's money in big letters only for a person the owner lets see reports.
    final money = pair != null && askodoxBizAllowed('reports', pair.$1);
    final sales =
        hub == null || !money || hub['sales'] is! Map || !askodoxHubShows(hub, 'sales') ? null : askodoxPosInt(askodoxPosMap(hub['sales'])['paise']);
    final yesterday = shop == null || sales == null
        ? null
        : ref.watch(_yesterdayProvider(shop)).valueOrNull;
    final came = seller ? 0 : (ref.watch(_cameTodayProvider).valueOrNull ?? 0);
    final quiet = _noDay == _today ? _no : const <String>{};
    final you = ref.watch(askodoxHomeForYouProvider);
    final offer = !seller && you.hasOffer
        // Their own side: the one thing they were looking for (made for this person, home_for_you.dart).
        ? AskodoxHomeOffer(_you, you.offerWords, say: you.offerSay)
        : shop == null || hub == null
            ? null
            : askodoxHomeOffers(hub, shop, lang, money: money).where((o) => !quiet.contains(o.id)).firstOrNull;

    return Column(key: const Key('askodoxFreshHome'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // No friend's face here (owner 2026-12-28, "take it off"): he lives on /me/buddy.
      if (widget.guidance == null && !small && !widget.chosen)
        _band(askodoxDayGreeting(widget.clock(), lang, name), seller: seller)
      else
        Text(widget.guidance ?? askodoxDayGreeting(widget.clock(), lang, name),
            key: const Key('askodoxHomeGreeting'),
            style: TextStyle(
                fontSize: widget.guidance != null ? 21 : (small ? 23 : 27),
                height: 1.45,
                fontWeight: FontWeight.w700,
                color: AskodoxLook.text)),
      if (sales != null)
        _number(
          key: const Key('askodoxHomeToday'),
          label: t('ఈ రోజు అమ్మకం', 'आज की बिक्री', askodoxSaid("Today's sales")),
          paise: sales,
          small: small,
          line: askodoxYesterdayLine(sales, yesterday, lang),
          onTap: () => widget.onSay(t('నా షాప్‌లో ఈ రోజు ఏం జరిగింది?', 'आज मेरी दुकान में क्या हुआ?', askodoxSaid('What happened in my shop today?'))),
        )
      else if (came > 0)
        _number(
          key: const Key('askodoxHomeCame'),
          label: t('ఈ రోజు వచ్చిన డబ్బు', 'आज आया पैसा', askodoxSaid('Money in today')),
          paise: came,
          small: small,
          onTap: () => widget.onSay(t('ఈ రోజు ఎవరు ఎంత పంపారు?', 'आज किसने कितना भेजा?', askodoxSaid('Who sent me money today?'))),
        ),
      SizedBox(height: small ? 12 : 24),
      if (offer != null && !widget.chosen) ...[_offer(offer, small), const SizedBox(height: 16)],
      widget.asks(offer != null && !widget.chosen),
    ]);
  }

  /// The greeting over a picture of the side one stands on: the bazaar for oneself, the street of shops for a business (owner
  /// 2027-01-02, docs/designs/opening-pages, part 3). The picture comes from the server and is kept on the phone; without it the
  /// band is plain teal. Small phones keep only the words.
  Widget _band(String words, {required bool seller}) => Container(
        key: const Key('askodoxHomeBand'),
        height: 180,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: AskodoxLook.dock, borderRadius: BorderRadius.circular(30)),
        child: Stack(fit: StackFit.expand, children: [
          ExcludeSemantics(
            child: AskodoxAppPicture(seller ? askodoxOpeningPictures.join : askodoxOpeningPictures.welcome,
                align: seller ? Alignment.center : const Alignment(0, -.25), // the bridge and the stalls
                fallback: ColoredBox(color: AskodoxLook.dock)),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [AskodoxLook.dock.withValues(alpha: 0), AskodoxLook.dock.withValues(alpha: .9)],
                stops: const [.35, 1],
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.bottomStart,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(words,
                  key: const Key('askodoxHomeGreeting'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                  style: const TextStyle(fontSize: 28, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.dockInk)),
            ),
          ),
        ]),
      );

  Widget _number({
    required Key key,
    required String label,
    required int paise,
    required bool small,
    required VoidCallback onTap,
    (String, bool)? line,
  }) =>
      Semantics(
        button: true,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(16),
          onTap: widget.busy ? null : onTap,
          child: Padding(
            padding: EdgeInsets.only(top: small ? 6 : 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.muted)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(askodoxShortPaise(paise),
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: small ? 52 : 68,
                        height: 1.15,
                        letterSpacing: -1,
                        fontWeight: FontWeight.w700,
                        fontFeatures: AskodoxLook.figures,
                        color: AskodoxLook.accentText)),
              ),
              if (line != null)
                Text(line.$1,
                    key: const Key('askodoxHomeYesterday'),
                    style: TextStyle(
                        fontSize: 17, height: 1.5, color: line.$2 ? AskodoxLook.good : AskodoxLook.muted)),
            ]),
          ),
        ),
      );

  Widget _offer(AskodoxHomeOffer offer, bool small) {
    String t(String te, String hi, String en) => switch (widget.lang) { 'te' => te, 'hi' => hi, _ => en };
    // Dues are something ASKODOX sends (it may be changed first); orders and stock are only shown. [_you] is a question of its own.
    final own = offer.id == _you, sends = offer.id == 'dues' || own;
    final words = askodoxConfirmWords(widget.lang);
    void done() => unawaited(ref.read(askodoxHomeForYouProvider.notifier).answeredOffer());
    const shape = StadiumBorder();
    // A button's own style replaces the theme's: name the letters again.
    final letters = TextStyle(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: 17,
        fontWeight: FontWeight.w700);
    return Column(key: ValueKey('askodoxHomeOffer-${offer.id}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(offer.words,
          style: TextStyle(fontSize: small ? 19 : 21, height: 1.5, fontWeight: FontWeight.w500, color: AskodoxLook.text)),
      SizedBox(height: small ? 10 : 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(
          key: const Key('askodoxHomeOfferYes'),
          style: FilledButton.styleFrom(
              minimumSize: const Size(72, 52),
              padding: EdgeInsets.symmetric(horizontal: small ? 22 : 28),
              shape: shape,
              textStyle: letters),
          onPressed: widget.busy
              ? null
              : () {
                  if (own) done();
                  if (offer.open.isNotEmpty) {
                    unawaited(context.push(offer.open));
                  } else {
                    widget.onSay(offer.say);
                  }
                },
          child: Text(own ? words.yes : sends ? t('పంపు', 'भेजो', askodoxSaid('Send')) : t('చూపించు', 'दिखाओ', askodoxSaid('Show'))),
        ),
        if (sends) OutlinedButton(
          key: const Key('askodoxHomeOfferEdit'),
          style: OutlinedButton.styleFrom(
              minimumSize: const Size(72, 52),
              backgroundColor: AskodoxLook.sheet,
              foregroundColor: AskodoxLook.text,
              side: BorderSide(color: AskodoxLook.line, width: 1.5),
              padding: EdgeInsets.symmetric(horizontal: small ? 16 : 20),
              shape: shape,
              textStyle: letters),
          onPressed: widget.busy ? null : () => widget.onEdit(offer.say),
          child: Text(words.edit),
        ),
        TextButton(
          key: const Key('askodoxHomeOfferNo'),
          style: TextButton.styleFrom(
              minimumSize: const Size(60, 52), foregroundColor: AskodoxLook.muted, shape: shape, textStyle: letters),
          onPressed: () => own ? done() : unawaited(_sayNo(offer.id)),
          child: Text(own ? words.no : sends ? t('వద్దు', 'नहीं', askodoxSaid('No')) : t('తర్వాత', 'बाद में', askodoxSaid('Later'))),
        ),
      ]),
    ]);
  }
}
