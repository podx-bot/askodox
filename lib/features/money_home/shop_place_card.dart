import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxHushGuide;
import '../home/domain/shopping_mode.dart';
import '../location/application/location_controller.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../shops/domain/shop_pin.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'money_home_store.dart';

/// "No" keeps the card away this long on this phone, for this shop.
const askodoxShopPlaceQuiet = Duration(days: 7);

String askodoxShopPlaceQuietKey(String shop) => 'askodox.shopplace.quiet.v1.$shop';

/// The shop to ask about (owner 2026-12-27): a shop made with a name and a State only has no place on the map, so
/// nobody finds it. Asked only of its owner, and only when the server SAYS there is no place; a failed read says nothing.
final askodoxShopPlaceAskProvider = FutureProvider.autoDispose<String?>((ref) async {
  if (!ref.watch(askodoxSellerModeProvider) || ref.watch(authSessionProvider.select((s) => s.user)) == null) return null;
  final chosen = ref.watch(askodoxMoneyShopProvider);
  final repo = ref.watch(askodoxPosRepositoryProvider);
  try {
    final shop = askodoxPickShop(await ref.watch(askodoxMyShopsProvider.future), chosen);
    final id = '${shop?['id'] ?? ''}';
    if (id.isEmpty || '${shop?['role']}' != 'owner') return null;
    final till = (await SharedPreferences.getInstance()).getInt(askodoxShopPlaceQuietKey(id)) ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < till) return null;
    final state = await repo.shopState(id);
    // Home is opened all day: the server is asked once in this run; the card asks again itself after an answer.
    if (state['has_pin'] is bool) ref.keepAlive();
    return state['is_owner'] == true && state['has_pin'] == false ? id : null;
  } catch (_) {
    return null;
  }
});

/// ONE card "Where is your shop?": yes = the map, change = the shop's details page (address in words + map), no = quiet
/// for a week. It never speaks and never pushes.
class AskodoxShopPlaceCard extends ConsumerStatefulWidget {
  const AskodoxShopPlaceCard({super.key, this.margin = const EdgeInsets.only(bottom: 8)});
  final EdgeInsets margin;

  @override
  ConsumerState<AskodoxShopPlaceCard> createState() => _AskodoxShopPlaceCardState();
}

class _AskodoxShopPlaceCardState extends ConsumerState<AskodoxShopPlaceCard> {
  bool _busy = false;

  /// Home takes this card away while a keyboard is up, also the one of the map's search box: the place he marks is saved
  /// even when this card is gone by then.
  Future<void> _show(String shop, bool te) async {
    askodoxHushGuide();
    final scope = ProviderScope.containerOf(context, listen: false);
    final here = ref.read(locationControllerProvider), says = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(askodoxPosRepositoryProvider), router = GoRouter.maybeOf(context);
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
        center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null, here: true);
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
      scope.invalidate(askodoxShopPlaceAskProvider);
    }
  }

  Future<void> _notNow(String shop) async {
    askodoxHushGuide();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(askodoxShopPlaceQuietKey(shop), DateTime.now().add(askodoxShopPlaceQuiet).millisecondsSinceEpoch);
    if (mounted) ref.invalidate(askodoxShopPlaceAskProvider);
  }

  Future<void> _details(String shop) async {
    askodoxHushGuide();
    await context.push('/me/business/$shop/profile');
    if (mounted) ref.invalidate(askodoxShopPlaceAskProvider);
  }

  @override
  Widget build(BuildContext context) {
    final shop = ref.watch(askodoxShopPlaceAskProvider).valueOrNull;
    if (shop == null) return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    // Small phone, big letters: the question alone, or with the offer card there is no room left for the chat box.
    final tight = MediaQuery.sizeOf(context).height < 700 && MediaQuery.textScalerOf(context).scale(10) > 11.5;
    return Container(
      key: const Key('askodoxShopPlaceCard'),
      margin: widget.margin,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(18), border: Border.all(color: AskodoxLook.accentInk, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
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
          onYes: () => unawaited(_show(shop, te)),
          onEdit: () => unawaited(_details(shop)),
          onNo: () => unawaited(_notNow(shop)),
        ),
      ]),
    );
  }
}
