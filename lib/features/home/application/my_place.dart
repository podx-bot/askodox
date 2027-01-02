import 'dart:async';

import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/backend_providers.dart' show authSessionProvider;
import '../../agents/agent_pages.dart' show askodoxAutoAgent;
import '../../agents/agent_picker.dart' show askodoxAgentProvider;
import '../../money_home/money_home_store.dart';
import '../../pos/data/pos_repository.dart' show AskodoxJson;
import '../domain/place.dart';
import '../domain/shopping_mode.dart';
import 'conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;

export '../domain/place.dart';

/// [chosen], else the first of the shops that are there.
AskodoxMyPlace askodoxPlaceOfShop(List<AskodoxJson> shops, String? chosen) {
  final shop = askodoxPickShop(askodoxLivingShops(shops), chosen);
  return shop == null ? const AskodoxMyPlace.business('') : AskodoxMyPlace.business('${shop['id']}', name: '${shop['name'] ?? ''}'.trim());
}

/// Where the person stands now. Their shops are asked for only in a business: on Me nothing waits for them.
final askodoxPlaceProvider = Provider.autoDispose<AskodoxMyPlace>((ref) {
  if (!ref.watch(askodoxSellerModeProvider)) return const AskodoxMyPlace.me();
  final chosen = ref.watch(askodoxMoneyShopProvider);
  final store = ref.watch(askodoxMoneyShopProvider.notifier);
  final got = ref.watch(askodoxMyShopsProvider);
  final shops = got.valueOrNull;
  // The empty answer of a phone not signed in yet stays behind while the real one is asked for.
  final known = shops != null && ref.watch(authSessionProvider).user != null && (shops.isNotEmpty || !(got.isLoading || got.hasError));
  if (!known) {
    // Not here yet (a start before the session is back, no net): the name as it was last.
    final last = store.lastSeen;
    final id = chosen ?? last.id;
    return AskodoxMyPlace.business(id, name: last.id == id ? last.name : '');
  }
  final place = askodoxPlaceOfShop(shops, chosen);
  store.seen(place.shop, place.name);
  return place;
});

/// Stands in [place] from now on. The talk on the screen stays as it is.
void askodoxSetPlace(WidgetRef ref, AskodoxMyPlace place) {
  // The shop first: whoever listens to the side reads the right one.
  if (place.shop.isNotEmpty) unawaited(ref.read(askodoxMoneyShopProvider.notifier).choose(place.shop));
  if (ref.read(askodoxSellerModeProvider) != place.seller) unawaited(askodoxSetSellerMode(ref, place.seller));
}

/// Chosen by hand (the name on top, the three lines): the Home of that place comes; the chat itself does it, once the
/// answer on its way is there, and keeps the old talk in the history.
void askodoxGoToPlace(WidgetRef ref, BuildContext context, AskodoxMyPlace place) {
  ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent; // another place = other work
  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.goTo(place);
  context.go('/');
}
