import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shopping mode (owner 2026-11-19): ONE switch, the bottom-bar "Shopping" button. ON = green and ASKODOX-registered
/// shops answer first in the chat; OFF = grey and the normal chat. It is OFF whenever the app opens (never saved).
/// There is no separate Shopping page: the whole conversation stays in the chat.
final askodoxShoppingModeProvider = StateProvider<bool>((ref) => false);

/// Buy / sell switch (owner 2026-11-21): ONE app, two sides, flipped by the bottom-bar switch. false = Buyer (what the
/// app opens on the first time), true = Seller (the person's own shop side). The last side is kept on the phone.
final askodoxSellerModeProvider = StateProvider<bool>((ref) => false);

/// Phone storage key for the last side the person used.
const askodoxSellerModePrefsKey = 'askodox.mode.seller.v1';

/// THE SIDE BY ITSELF (owner 2026-12-30, docs/designs/side-chips/): false = Auto, the side follows what is said; true = the
/// person chose Me or My Business on the chat box's button and it stays there until they choose Auto.
final askodoxSideFixedProvider = StateProvider<bool>((ref) => false);

const askodoxSideFixedPrefsKey = 'askodox.mode.fixed.v1';

Future<void> askodoxSetSideFixed(WidgetRef ref, bool fixed) async {
  ref.read(askodoxSideFixedProvider.notifier).state = fixed;
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxSideFixedPrefsKey, fixed);
  } catch (_) {
    // Not saved: the choice still works for this session.
  }
}

/// When the app was left, and whether this person owns a shop (as the server said last, home_for_you.dart).
const askodoxLeftAtPrefsKey = 'askodox.mode.at.v1';
const askodoxOwnShopPrefsKey = 'askodox.mode.ownshop.v1';

/// The side the app opens on by itself (owner 2027-01-02: "who has a business too, show business"): back within 3 hours =
/// where they were; later My Business for whoever owns a shop, Me for everybody else. Nothing known = as it was left.
bool askodoxOpeningSide({required bool last, bool? ownShop, DateTime? leftAt, required DateTime now}) =>
    leftAt == null || ownShop == null || now.difference(leftAt) < const Duration(hours: 3) ? last : ownShop;

Future<void> askodoxLeftNow(DateTime now) async {
  try {
    await (await SharedPreferences.getInstance()).setInt(askodoxLeftAtPrefsKey, now.millisecondsSinceEpoch);
  } catch (_) {
    // Not kept: the app opens on the side it was left on.
  }
}

/// The empty Home comes to the front again: the same rule as at a start (an app that stayed in memory overnight).
Future<void> askodoxBackOnEmptyHome(WidgetRef ref, DateTime now) async {
  if (ref.read(askodoxSideFixedProvider)) return;
  final side = ref.read(askodoxSellerModeProvider.notifier);
  final last = ref.read(askodoxSellerModeProvider);
  try {
    final prefs = await SharedPreferences.getInstance();
    final left = prefs.getInt(askodoxLeftAtPrefsKey);
    final opens = askodoxOpeningSide(
        last: last,
        ownShop: prefs.getBool(askodoxOwnShopPrefsKey),
        leftAt: left == null ? null : DateTime.fromMillisecondsSinceEpoch(left),
        now: now);
    if (opens == last || !side.mounted) return;
    side.state = opens;
    await prefs.setBool(askodoxSellerModePrefsKey, opens);
  } catch (_) {
    // As it was left.
  }
}

/// The side an answer belongs to, when it is not the one in view: what the brain said, or a card of the person's own shop
/// opened on the Me side. Null = the side stays.
bool? askodoxSideOfAnswer({required bool seller, String? switchMode, String chatCard = '', String skill = ''}) {
  if (switchMode == 'seller' && !seller) return true;
  if (switchMode == 'buyer' && seller) return false;
  if (!seller && (chatCard == 'shop_talk' || (chatCard == 'skill' && skill.startsWith('shop_') && skill != 'shop_purchase_bill'))) return true;
  return null;
}

/// Flips the app to [seller] (or back to the Buyer side) and keeps the choice on the phone.
Future<void> askodoxSetSellerMode(WidgetRef ref, bool seller) async {
  ref.read(askodoxSellerModeProvider.notifier).state = seller;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(askodoxSellerModePrefsKey, seller);
  } catch (_) {
    // Not saved: the switch still works for this session.
  }
}
