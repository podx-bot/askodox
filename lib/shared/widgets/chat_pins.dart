import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../features/notices/offer_home_card.dart';
import '../../features/location/presentation/place_moved_card.dart';
import '../../features/business_story/about_you_interview.dart';
import '../../features/flow_asks/flow_ask_card.dart';
import '../../features/early_access/ready_for_you.dart';
import '../../features/guide_session/guide_reminders.dart';
import '../../features/morning_brief/morning_brief_screen.dart';
import '../../features/pos/data/pos_repository.dart';
import '../../features/pos/domain/shop_page_names.dart';
import '../../features/unpaid/unpaid_card.dart';
import '../../features/vault/vault_screen.dart';
import '../../features/yield/closing_alert.dart';
import '../../core/i18n/app_words.dart';
import '../../core/ui/ui_switches.dart' show askodoxOneSetupOn;

/// Chat shortcut strip (owner 2026-11-19): at most FIVE buttons the person pinned themselves, shown just above the
/// chat box. Long-press a tile / row anywhere (the ☰ menu, every Buyer and Seller page on the Money screen) -> "Pin
/// above the chat"; the same five for everyone (buyer, seller, staff). A pin is a LINK to the same page (never a copy
/// of the button); a 4th pin asks which one to replace. The strip folds to a thin handle and opens again on a tap.
const askodoxChatPinsKey = 'askodox.chat.pins.v1';
const askodoxChatPinsFoldedKey = 'askodox.chat.pins.folded.v1';
const askodoxChatPinsMax = 3; // owner 2026-11-28: three, shown only inside the ☰ menu (was five above the chat)

class AskodoxChatPin {
  const AskodoxChatPin({required this.id, required this.route, required this.en, required this.te});

  /// The tile's fixed key id (never its shown name), so a renamed tile stays the same pin.
  final String id;
  final String route;
  final String en;
  final String te;

  String label(bool telugu) => telugu && te.isNotEmpty ? te : en;

  /// A shop page always shows its ONE name (`shop_page_names.dart`), whatever button it was pinned from.
  AskodoxChatPin named() {
    final name = askodoxShopPageName(route);
    return name == null ? this : AskodoxChatPin(id: id, route: route, en: name.$1, te: name.$2);
  }

  /// The same pin, or the same page under another button (owner 2026-11-24: "New bill" and "Counter bill" were two
  /// pins for one counter page).
  bool samePageAs(AskodoxChatPin other) => id == other.id || askodoxSamePage(route, other.route);

  Map<String, Object?> toJson() => {'id': id, 'route': route, 'en': en, 'te': te};

  static AskodoxChatPin? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = '${v['id'] ?? ''}';
    final route = '${v['route'] ?? ''}';
    if (id.isEmpty || !route.startsWith('/')) return null;
    return AskodoxChatPin(id: id, route: route, en: '${v['en'] ?? ''}', te: '${v['te'] ?? ''}');
  }
}

class AskodoxChatPinsState {
  const AskodoxChatPinsState({this.pins = const [], this.folded = false});
  final List<AskodoxChatPin> pins;
  final bool folded;
}

class AskodoxChatPinsController extends StateNotifier<AskodoxChatPinsState> {
  AskodoxChatPinsController() : super(const AskodoxChatPinsState()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(askodoxChatPinsKey);
      final list = raw == null ? const [] : (jsonDecode(raw) as List? ?? const []);
      if (!mounted) return;
      state = AskodoxChatPinsState(
        pins: askodoxOnePinPerPage([for (final v in list) AskodoxChatPin.fromJson(v)].whereType<AskodoxChatPin>())
            .take(askodoxChatPinsMax)
            .toList(),
        folded: prefs.getBool(askodoxChatPinsFoldedKey) ?? false,
      );
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxChatPinsKey, jsonEncode([for (final p in state.pins) p.toJson()]));
      await prefs.setBool(askodoxChatPinsFoldedKey, state.folded);
    } catch (_) {}
  }

  bool isPinned(String id) => state.pins.any((p) => p.id == id);

  /// The pin already holding [pin]'s page (the same pin, or the same page pinned from another button), if any.
  AskodoxChatPin? pinnedAs(AskodoxChatPin pin) => state.pins.where((p) => p.samePageAs(pin)).firstOrNull;

  /// Adds [pin]; with five already, [replace] names the one it takes the place of. A page already pinned (under
  /// any button) keeps its place -- never a second pin for the same page.
  void pin(AskodoxChatPin pin, {String? replace}) {
    final named = pin.named();
    final at = state.pins.indexWhere((p) => p.samePageAs(named));
    if (at >= 0) {
      final list = [...state.pins]..[at] = named;
      state = AskodoxChatPinsState(pins: list, folded: false);
      _save();
      return;
    }
    final list = [for (final p in state.pins) if (p.id != replace) p];
    if (list.length >= askodoxChatPinsMax) return;
    state = AskodoxChatPinsState(pins: [...list, named], folded: false);
    _save();
  }

  void unpin(String id) {
    state = AskodoxChatPinsState(pins: [for (final p in state.pins) if (p.id != id) p], folded: state.folded);
    _save();
  }

  /// Moves a pin one place earlier (-1) or later (+1) in the strip.
  void move(String id, int delta) {
    final list = [...state.pins];
    final at = list.indexWhere((p) => p.id == id);
    final to = at + delta;
    if (at < 0 || to < 0 || to >= list.length) return;
    final pin = list.removeAt(at);
    list.insert(to, pin);
    state = AskodoxChatPinsState(pins: list, folded: state.folded);
    _save();
  }

  void setFolded(bool folded) {
    state = AskodoxChatPinsState(pins: state.pins, folded: folded);
    _save();
  }
}

/// Pins as saved, one per page (the first one stays, in its place), each showing the page's one name.
List<AskodoxChatPin> askodoxOnePinPerPage(Iterable<AskodoxChatPin> pins) {
  final out = <AskodoxChatPin>[];
  for (final p in pins) {
    final named = p.named();
    if (!out.any((o) => o.samePageAs(named))) out.add(named);
  }
  return out;
}

final askodoxChatPinsProvider =
    StateNotifierProvider<AskodoxChatPinsController, AskodoxChatPinsState>((ref) => AskodoxChatPinsController());

bool _te(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

/// Bottom-bar tabs (Home, Money, Updates, Profile) are switched to; every other page opens on top.
const askodoxShellTabRoutes = {'/', '/money-home', '/updates', '/profile'};

void askodoxOpenPinRoute(BuildContext context, String route) {
  if (askodoxShellTabRoutes.contains(route.split('?').first)) {
    context.go(route);
  } else {
    context.push(route);
  }
}

/// Long-press on a tile / row: pin it above the chat (or take it off). Three already -> choose one to replace.
Future<void> askodoxOfferChatPin(BuildContext context, AskodoxChatPin pin) async {
  final container = ProviderScope.containerOf(context);
  final pins = container.read(askodoxChatPinsProvider.notifier);
  final te = _te(context);
  // The page may already be pinned from another button: then this sheet moves / removes THAT pin.
  pin = pins.pinnedAs(pin) ?? pin.named();
  final pinned = pins.isPinned(pin.id);
  final current = container.read(askodoxChatPinsProvider).pins;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(children: [
            Icon(Icons.push_pin_rounded, color: AskodoxLook.accentText),
            const SizedBox(width: 10),
            Expanded(
                child: Text(pin.label(te),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AskodoxLook.text))),
          ]),
        ),
        if (pinned && current.indexWhere((p) => p.id == pin.id) > 0)
          ListTile(
            key: const Key('askodoxChatPinEarlier'),
            leading: const Icon(Icons.arrow_back_rounded),
            title: Text(askodoxWords(te, 'ముందుకు జరుపు', 'Move earlier')),
            onTap: () => Navigator.pop(sheet, 'earlier'),
          ),
        if (pinned && current.indexWhere((p) => p.id == pin.id) < current.length - 1)
          ListTile(
            key: const Key('askodoxChatPinLater'),
            leading: const Icon(Icons.arrow_forward_rounded),
            title: Text(askodoxWords(te, 'వెనక్కి జరుపు', 'Move later')),
            onTap: () => Navigator.pop(sheet, 'later'),
          ),
        if (pinned)
          ListTile(
            key: const Key('askodoxChatPinRemove'),
            leading: const Icon(Icons.push_pin_outlined),
            title: Text(askodoxWords(te, 'చాట్ పైనుంచి తీసేయి', 'Remove from above the chat')),
            onTap: () => Navigator.pop(sheet, 'remove'),
          )
        else if (current.length < askodoxChatPinsMax)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: FilledButton(
              key: const Key('askodoxChatPinAdd'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: () => Navigator.pop(sheet, 'add'),
              child: Text(askodoxWords(te, 'చాట్ పైన పిన్ చేయి', 'Pin above the chat'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          )
        else ...[
          ListTile(
              title: Text(te ? '$askodoxChatPinsMax పిన్‌లు ఉన్నాయి — దేని బదులు పెట్టాలి?' : askodoxFill('{0} pins already — replace which one?', [askodoxChatPinsMax]))),
          for (final p in current)
            ListTile(
              key: ValueKey('askodoxChatPinReplace-${p.id}'),
              leading: const Icon(Icons.swap_horiz),
              title: Text(p.label(te)),
              onTap: () => Navigator.pop(sheet, 'replace:${p.id}'),
            ),
        ],
      ]),
    ),
  );
  if (choice == null) return;
  if (choice == 'earlier' || choice == 'later') {
    pins.move(pin.id, choice == 'earlier' ? -1 : 1);
  } else if (choice == 'remove') {
    pins.unpin(pin.id);
  } else if (choice == 'add') {
    pins.pin(pin);
  } else if (choice.startsWith('replace:')) {
    pins.pin(pin, replace: choice.substring(8));
  }
}

/// ON in the real app (main.dart): the person's RUNNING shop orders show as an automatic chip in the strip.
/// Widget tests keep it off (no surprise API call).
bool askodoxLiveOrderChip = false;

/// Owner 2026-11-19: once a table / parcel / delivery order is placed, a shortcut to it sits above the chat by itself
/// ("ask for water, a spoon, the bill ...") until the order is finished, then goes away. Not one of the five pins.
class AskodoxLiveOrdersController extends StateNotifier<List<AskodoxJson>> {
  AskodoxLiveOrdersController(this._ref) : super(const []) {
    refresh();
  }
  final Ref _ref;
  static const _closed = {'done', 'rejected', 'cancelled'};

  Future<void> refresh() async {
    if (!askodoxLiveOrderChip) return;
    try {
      final repo = _ref.read(askodoxPosRepositoryProvider);
      final orders = await repo.deskMine();
      var reserved = const <AskodoxJson>[];
      try {
        reserved = await repo.myReservations();
      } catch (_) {
        // an older server: orders only
      }
      // A shop person: the running orders of their own shop(s), one chip per shop, while any is running.
      final shopChips = <AskodoxJson>[];
      try {
        for (final shop in (await repo.businesses()).take(3)) {
          final running = askodoxPosList((await repo.deskOrders('${shop['id']}'))['orders']);
          if (running.isNotEmpty) {
            shopChips.add({'shop_orders': true, 'id': 'shop-${shop['id']}', 'business_id': shop['id'], 'count': running.length});
          }
        }
      } catch (_) {
        // not a shop person, or no permission for the orders desk: no chip
      }
      if (mounted) {
        state = [
          ...shopChips,
          for (final r in reserved) if ('${r['status']}' == 'booked') {...r, 'reservation': true},
          for (final o in orders) if (!_closed.contains('${o['stage']}')) o,
        ];
      }
    } catch (_) {
      // signed out / offline: no chip
    }
  }
}

final askodoxLiveOrdersProvider =
    StateNotifierProvider<AskodoxLiveOrdersController, List<AskodoxJson>>((ref) => AskodoxLiveOrdersController(ref));

/// A reserved table: where, when, and one button to cancel it.
Future<void> _showReservation(BuildContext context, WidgetRef ref, AskodoxJson r, bool te) async {
  final at = DateTime.tryParse('${r['at']}')?.toLocal();
  final when = at == null ? '' : '${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  final cancel = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.event_seat_outlined),
          title: Text('${r['shop']} · ${r['table_name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('$when · ${r['people']} ${te ? 'మంది' : askodoxWordsFor('people')}'),
        ),
        ListTile(
          key: const Key('askodoxReservationCancel'),
          leading: Icon(Icons.close_rounded, color: AskodoxLook.adapt(const Color(0xFFCF3117))),
          title: Text(askodoxWords(te, 'రిజర్వేషన్ రద్దు చేయి', 'Cancel this reservation')),
          onTap: () => Navigator.pop(sheet, true),
        ),
      ]),
    ),
  );
  if (cancel != true) return;
  try {
    await ref.read(askodoxPosRepositoryProvider).cancelMyReservation('${r['id']}');
  } catch (_) {
    // the refresh after this shows the real state
  }
}

/// A running order's short words on a chip.
String askodoxLiveOrderWords(AskodoxJson o, bool te) => o['shop_orders'] == true
    ? (te ? 'నడుస్తున్న ఆర్డర్లు (${o['count']})' : askodoxFill('Running orders ({0})', [o['count']]))
    : o['reservation'] == true
        ? '${o['table_name']} · ${askodoxWords(te, 'రిజర్వ్', 'Reserved')}'
        : '${o['table_name'] ?? o['business_name'] ?? ''} · ${'${o['kind']}' == 'dine_in' ? (askodoxWords(te, 'అడగండి', 'Ask')) : (askodoxWords(te, 'ఆర్డర్', 'Order'))}';

Future<void> askodoxOpenLiveOrder(BuildContext context, WidgetRef ref, AskodoxJson o, bool te) async {
  if (o['shop_orders'] == true) {
    await context.push('/desk/${o['business_id']}');
  } else if (o['reservation'] == true) {
    await _showReservation(context, ref, o, te);
  } else {
    await context.push('/order-desk/track/${o['id']}');
  }
  if (context.mounted) await ref.read(askodoxLiveOrdersProvider.notifier).refresh();
}

/// Cards above the chat box that ask the person something.
const _askCards = <Widget>[
  AskodoxPlaceMovedCard(),
  AskodoxOfferHomeCard(),
  AskodoxFlowAskCard(),
  AskodoxFlowChecklistCard(),
  AskodoxReadyForYouCard(),
];

/// The small pills of the empty Home; in the new look they stand at the side of the chat.
const askodoxWaitingPills = <Widget>[
  AskodoxAboutYouChipStrip(),
  AskodoxMorningBriefChipStrip(),
  AskodoxVaultChipStrip(),
  AskodoxClosingChipStrip(),
  AskodoxGuideReminderChips(),
];

/// The strip above the chat box: the person's pins (a tap opens the page; long-press offers removal) and an arrow
/// that folds it to a thin handle. Nothing is drawn when nothing is pinned.
class AskodoxChatPinStrip extends ConsumerWidget {
  const AskodoxChatPinStrip({super.key, this.chatOpen = false, this.cardsOnly = false});

  /// New look: the running orders and the small pills stand at the side of the chat; only cards that ask something are here.
  final bool cardsOnly;

  /// Words are on screen: only the running orders stay above the chat box (owner phone 2026-12-22: three rows of chips
  /// covered the answer). The other chips wait on the empty Home.
  final bool chatOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListenableBuilder(
        listenable: AskodoxUnpaid.instance,
        builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          AskodoxUnpaidCard(chatOpen: chatOpen),
          // Money not in: the only yes / no question on the empty Home, so a said yes can mean nothing else.
          if (AskodoxUnpaid.instance.ask == null || chatOpen) _strip(context, ref),
        ]),
      );

  Widget _strip(BuildContext context, WidgetRef ref) {
    // Owner 2026-11-28 (chat-first): pins live only in the ☰ menu (top 3); above the chat only live orders + chips.
    const state = AskodoxChatPinsState();
    final live = askodoxLiveOrderChip && !cardsOnly ? ref.watch(askodoxLiveOrdersProvider) : const <AskodoxJson>[];
    final quiet = chatOpen && askodoxOneSetupOn;
    if (quiet && live.isEmpty) return const SizedBox.shrink();
    if (cardsOnly) return const Column(mainAxisSize: MainAxisSize.min, children: _askCards);
    if (state.pins.isEmpty && live.isEmpty) {
      return const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AskodoxPlaceMovedCard(),
            AskodoxOfferHomeCard(),
            AskodoxFlowAskCard(),
            AskodoxFlowChecklistCard(),
            AskodoxReadyForYouCard(),
            AskodoxAboutYouChipStrip(),
            AskodoxMorningBriefChipStrip(),
            AskodoxVaultChipStrip(),
            AskodoxClosingChipStrip(),
            AskodoxGuideReminderChips()
          ]);
    }
    final te = _te(context);
    final control = ref.read(askodoxChatPinsProvider.notifier);
    if (state.folded && live.isEmpty) {
      return Center(
        child: InkWell(
          key: const Key('askodoxChatPinsOpen'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => control.setFolded(false),
          child: Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Container(
                width: 42, height: 4, decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFF7B5E42)), borderRadius: BorderRadius.circular(4))),
          ),
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (!quiet) ...const [
        AskodoxPlaceMovedCard(),
        AskodoxOfferHomeCard(),
        AskodoxFlowAskCard(),
        AskodoxFlowChecklistCard(),
        AskodoxReadyForYouCard(),
        AskodoxAboutYouChipStrip(),
        AskodoxMorningBriefChipStrip(),
        AskodoxVaultChipStrip(),
        AskodoxClosingChipStrip(),
        AskodoxGuideReminderChips(),
      ],
      Padding(
      key: const Key('askodoxChatPins'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final o in live)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    key: ValueKey('askodoxLiveOrder-${o['id']}'),
                    backgroundColor: AskodoxLook.adapt(const Color(0xFFE2EFE7)),
                    avatar: Icon('${o['kind']}' == 'dine_in' ? Icons.table_restaurant_outlined : Icons.receipt_long_outlined,
                        size: 16, color: AskodoxLook.adapt(const Color(0xFF2B8251))),
                    label: Text(askodoxLiveOrderWords(o, te), style: const TextStyle(fontWeight: FontWeight.w700)),
                    onPressed: () => unawaited(askodoxOpenLiveOrder(context, ref, o, te)),
                  ),
                ),
              for (final p in state.folded ? const <AskodoxChatPin>[] : state.pins)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onLongPress: () => askodoxOfferChatPin(context, p),
                    child: ActionChip(
                      key: ValueKey('askodoxChatPin-${p.id}'),
                      avatar: const Icon(Icons.push_pin, size: 16),
                      label: Text(p.label(te), style: const TextStyle(fontWeight: FontWeight.w700)),
                      onPressed: () => askodoxOpenPinRoute(context, p.route),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        IconButton(
          key: const Key('askodoxChatPinsFold'),
          tooltip: askodoxWords(te, 'దాచు', 'Hide'),
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: () => control.setFolded(true),
        ),
      ]),
      ),
    ]);
  }
}
