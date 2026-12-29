import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/maps/place_row.dart';
import '../growth/data/growth_repository.dart' show AskodoxPlace;
import '../guide/in_app_guide.dart' show askodoxHushGuide;
import '../location/application/location_controller.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../shops/application/shop_place_taker.dart';
import '../shops/domain/shop_pin.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../../shared/widgets/card_away.dart';

/// Does this shop still need its owner to say where it is? Only on the server's plain "no place"; a failed read says
/// nothing.
final askodoxShopPlaceAskProvider = FutureProvider.autoDispose.family<bool, String>((ref, shop) async {
  if (shop.isEmpty || ref.watch(authSessionProvider.select((s) => s.user)) == null) return false;
  try {
    final till = (await SharedPreferences.getInstance()).getInt(askodoxShopPlaceQuietKey(shop)) ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < till) return false;
    final state = await ref.watch(askodoxShopPlaceStateProvider(shop).future);
    // Taken off the map by himself = answered.
    return state['is_owner'] == true && state['has_pin'] == false && state['place_off'] != true;
  } catch (_) {
    return false;
  }
});

/// Another place, by his own hand: the map, then saved. Null = he went back (nothing changes).
Future<AskodoxPlace?> _mark(WidgetRef ref, BuildContext context, {AskodoxPlace? initial}) {
  final here = ref.read(locationControllerProvider), te = Localizations.localeOf(context).languageCode == 'te';
  return AskodoxMapPinPicker.open(context,
      title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
      initial: initial,
      center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null,
      here: initial == null);
}

Widget _box(Key key, EdgeInsets margin, List<Widget> children) => Container(
      key: key,
      margin: margin,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(18), border: Border.all(color: AskodoxLook.accentInk, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
    );

/// The question "Where is your shop?" -- where the place is needed (the shop link page), never above the Home chat (owner
/// 2026-12-27: "why does this come here?"). Yes = the map, change = the shop's details page, no = quiet for a week.
class AskodoxShopPlaceCard extends ConsumerStatefulWidget {
  const AskodoxShopPlaceCard({super.key, required this.shopId, this.margin = const EdgeInsets.only(bottom: 8)});
  final String shopId;
  final EdgeInsets margin;

  @override
  ConsumerState<AskodoxShopPlaceCard> createState() => _AskodoxShopPlaceCardState();
}

class _AskodoxShopPlaceCardState extends ConsumerState<AskodoxShopPlaceCard> {
  bool _busy = false;
  String get _shop => widget.shopId;

  /// The page may rebuild without this card while the map is open: the place he marks is saved even then.
  Future<void> _show(bool te) async {
    askodoxHushGuide();
    final shop = _shop, scope = ProviderScope.containerOf(context, listen: false);
    final says = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(askodoxPosRepositoryProvider), router = GoRouter.maybeOf(context);
    final place = await _mark(ref, context);
    if (place == null) return;
    if (mounted) setState(() => _busy = true);
    try {
      final out = await repo.saveShopPin(shop, place.latitude, place.longitude, address: askodoxShopAddress(place.label));
      final saved = askodoxWords(te, 'షాప్ చోటు సేవ్ అయింది ✓', "Your shop's place is saved ✓");
      // The map had no name for it and the shop has no address: customers would read nothing.
      final bare = '${out['address'] ?? ''}'.trim().isEmpty;
      says?.showSnackBar(SnackBar(
          persist: false,
          duration: Duration(seconds: bare ? 8 : 4),
          content: Text(bare ? '$saved ${askodoxWords(te, 'కస్టమర్లు చదవడానికి వీధి పేరు కూడా రాయండి.', 'Write the street too, for customers to read.')}' : saved),
          action: bare && router != null
              ? SnackBarAction(label: askodoxWords(te, 'రాస్తాను', 'Write it'), onPressed: () => router.push('/me/business/$shop/profile'))
              : null));
    } on AskodoxPosException catch (e) {
      says?.showSnackBar(SnackBar(content: Text(e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
      scope.invalidate(askodoxShopPlaceStateProvider(shop));
    }
  }

  Future<void> _notNow() async {
    askodoxHushGuide();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(askodoxShopPlaceQuietKey(_shop), DateTime.now().add(askodoxShopPlaceQuiet).millisecondsSinceEpoch);
    if (mounted) ref.invalidate(askodoxShopPlaceAskProvider(_shop));
  }

  Future<void> _details() async {
    askodoxHushGuide();
    await context.push('/me/business/$_shop/profile');
    if (mounted) ref.invalidate(askodoxShopPlaceStateProvider(_shop));
  }

  @override
  Widget build(BuildContext context) {
    // The phone knows it already: that is the question then.
    if (ref.watch(askodoxShopPlaceFoundProvider(_shop)).valueOrNull != null) return AskodoxShopPlaceFoundCard(shopId: _shop, margin: widget.margin);
    if (ref.watch(askodoxShopPlaceAskProvider(_shop)).valueOrNull != true) return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    // Small phone, big letters: the question alone.
    final tight = MediaQuery.sizeOf(context).height < 700 && MediaQuery.textScalerOf(context).scale(10) > 11.5;
    return AskodoxCardAway(
      id: 'shop-place-$_shop',
      te: te,
      builder: (context, away) => _box(const Key('askodoxShopPlaceCard'), widget.margin, [
        Text(askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది? మ్యాప్‌లో చూపిస్తారా?', 'Where is your shop? Will you show it on the map?'),
            style: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        if (!tight) ...[
          const SizedBox(height: 2),
          Text(askodoxWords(te, 'కస్టమర్లు, డెలివరీ వాళ్ళు సరిగ్గా మీ షాప్‌కే వస్తారు.', 'Customers and delivery people then come right to your shop.'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
        ],
        const SizedBox(height: 8),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxShopPlace',
          busy: _busy,
          yesLabel: askodoxWords(te, 'మ్యాప్‌లో చూపిస్తా', 'Show on the map'),
          editLabel: askodoxWords(te, 'అడ్రస్ రాస్తా', 'Write the address'),
          noLabel: askodoxWords(te, 'తర్వాత', 'Later'),
          onYes: () => unawaited(_show(te)),
          onEdit: () => unawaited(_details()),
          onNo: () => unawaited(_notNow()),
        ),
        away,
      ]),
    );
  }
}

/// The place the phone found by itself and its owner has not answered yet. [shown] = customers see it already.
typedef AskodoxFoundPlace = ({LatLng point, String words, bool shown, String address});

final askodoxShopPlaceFoundProvider = FutureProvider.autoDispose.family<AskodoxFoundPlace?, String>((ref, shop) async {
  if (shop.isEmpty) return null;
  try {
    // The phone's own memory first: a shop with nothing found on this phone may still have been put on the map by another.
    final state = await ref.watch(askodoxShopPlaceStateProvider(shop).future);
    if (state['is_owner'] != true) return null;
    final address = '${state['address'] ?? ''}'.trim();
    if (state['place_by'] == 'work') {
      final fields = askodoxPosMap(askodoxPosMap(state['profile'])['fields']);
      final point = askodoxPinOf(fields['lat'], fields['lng']);
      return point == null ? null : (point: point, words: '${state['place_words'] ?? ''}', shown: true, address: address);
    }
    if ('${state['take_place'] ?? ''}'.isEmpty) return null;
    final spot = await AskodoxShopSpots.of(shop);
    return spot == null || !spot.found ? null : (point: spot.point, words: spot.words, shown: false, address: address);
  } catch (_) {
    return null;
  }
});

/// "I found your shop's place": on My shop setup, the shop's details and its link page until he answers, never in the Home
/// chat.
class AskodoxShopPlaceFoundCard extends ConsumerStatefulWidget {
  const AskodoxShopPlaceFoundCard({super.key, required this.shopId, this.margin = const EdgeInsets.only(bottom: 8), this.onAnswer, this.onBusy});
  final String shopId;
  final EdgeInsets margin;

  /// The page's own boxes follow the answer: the place and its words, or null = off the map.
  final void Function(LatLng? point, String words)? onAnswer;

  /// An answer is on its way: the page's Save waits, or it would send the place as it was before.
  final void Function(bool busy)? onBusy;

  @override
  ConsumerState<AskodoxShopPlaceFoundCard> createState() => _AskodoxShopPlaceFoundCardState();
}

class _AskodoxShopPlaceFoundCardState extends ConsumerState<AskodoxShopPlaceFoundCard> {
  bool _busy = false;

  /// Gone at once, not when the shop has been read again.
  bool _answered = false;

  @override
  void didUpdateWidget(AskodoxShopPlaceFoundCard old) {
    super.didUpdateWidget(old);
    if (old.shopId != widget.shopId) _answered = false;
  }

  /// Saves an answer. Everything it needs is taken when it is made: while the map is open the page may rebuild without
  /// this card, and the place he marks there is saved even then.
  Future<void> Function(Future<AskodoxJson> Function(AskodoxPosRepository repo) save, String said, LatLng? point, String words) _answer(bool te) {
    final shop = widget.shopId, scope = ProviderScope.containerOf(context, listen: false), says = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(askodoxPosRepositoryProvider), tell = widget.onAnswer, busy = widget.onBusy;
    askodoxHushGuide();
    return (save, said, point, words) async {
      if (mounted) setState(() => _busy = true);
      busy?.call(true);
      try {
        await save(repo);
        await AskodoxShopSpots.keep(shop, null);
        _answered = true;
        tell?.call(point, words); // the page lives on when this card was scrolled away
        says?.showSnackBar(SnackBar(content: Text(said)));
        scope.invalidate(askodoxShopPlaceStateProvider(shop));
      } on AskodoxPosException catch (e) {
        says?.showSnackBar(SnackBar(content: Text(e.message(te))));
      } finally {
        if (mounted) setState(() => _busy = false);
        busy?.call(false);
      }
    };
  }

  /// [map] = another place first.
  Future<void> _save(bool te, AskodoxFoundPlace found, {bool map = false}) async {
    final shop = widget.shopId, answer = _answer(te);
    var at = found.point, words = found.words;
    if (map) {
      final place = await _mark(ref, context, initial: AskodoxPlace(latitude: at.latitude, longitude: at.longitude, label: words));
      if (place == null) return;
      at = LatLng(place.latitude, place.longitude);
      words = askodoxShopAddress(place.label);
    }
    await answer((repo) => repo.saveShopPin(shop, at.latitude, at.longitude, address: words),
        askodoxWords(te, 'షాప్ చోటు సేవ్ అయింది ✓', "Your shop's place is saved ✓"), at, words);
  }

  Future<void> _no(bool te) {
    final shop = widget.shopId;
    return _answer(te)(
        (repo) => repo.removeShopPin(shop),
        askodoxWords(te, 'సరే, ఎవరికీ చూపించను. తర్వాత పెట్టాలంటే బిజినెస్ వివరాల్లో మ్యాప్‌లో చూపించండి.',
            'Okay, nobody sees it. To put it there later, show it on the map in Business details.'),
        null,
        '');
  }

  @override
  Widget build(BuildContext context) {
    final found = ref.watch(askodoxShopPlaceFoundProvider(widget.shopId)).valueOrNull;
    if (found == null || _answered) return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    Widget line(String text, {double size = 15, bool strong = false}) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(text,
            style: TextStyle(fontSize: size, height: 1.3, fontWeight: strong ? FontWeight.w800 : null, color: strong ? AskodoxLook.text : AskodoxLook.muted)));
    return _box(const Key('askodoxShopPlaceFoundCard'), widget.margin, [
      line(
          found.shown
              ? askodoxWords(te, 'మీ షాప్‌ను మ్యాప్‌లో పెట్టాను. సరిగ్గా ఉందా?', 'I put your shop on the map. Is it right?')
              : askodoxWords(te, 'మీ షాప్ చోటు గుర్తించాను. కస్టమర్లకు మ్యాప్‌లో చూపించనా?', "I found your shop's place. Shall I show it to customers on the map?"),
          size: 17,
          strong: true),
      if (found.words.isNotEmpty) line(found.words, strong: true),
      if (found.address.isNotEmpty && !found.shown) line(te ? 'మీరు రాసిన అడ్రస్: ${found.address}' : askodoxFill('The address you wrote: {0}', [found.address])),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: AskodoxStillMap(
            at: found.point,
            height: 130,
            onTap: _busy ? null : () => unawaited(_save(te, found, map: true)),
            semantics: askodoxWords(te, 'మ్యాప్‌లో మీ షాప్', 'Your shop on the map')),
      ),
      line(found.shown
          ? askodoxWords(te, 'కస్టమర్లకు ఈ చోటు ఇప్పుడు కనిపిస్తోంది.', 'Customers see this place now.')
          : askodoxWords(te, 'మీరు బిల్లులు వేసే చోటు ఇది. ఇప్పుడు ఎవరికీ కనిపించడం లేదు.', 'This is where you make your bills. Nobody sees it now.')),
      line(askodoxWords(te, 'ఇది మీ ఇల్లు అయి, చూపించడం వద్దంటే కాదు నొక్కండి.', 'If it is your home and you do not want it shown, tap No.')),
      const SizedBox(height: 8),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxShopPlaceFound',
        busy: _busy,
        onYes: () => unawaited(_save(te, found)),
        onEdit: () => unawaited(_save(te, found, map: true)),
        onNo: () => unawaited(_no(te)),
      ),
    ]);
  }
}
