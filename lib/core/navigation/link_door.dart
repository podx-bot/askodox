import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/home/domain/shopping_mode.dart';
import '../../features/print/print_logic.dart' show askodoxPrintLinkRoute;

/// A link of ours that somebody tapped (owner 2027-01-01: a shop's link opened the app on Home, on the My Business side, and the
/// shop was forgotten). The address bar of the app only tells it HERE and goes Home; the app opens what the link names once the
/// person's sign-in is there and Home stands, so Back leads Home, and a page rebuilt at start never opens it twice.
class AskodoxLinkDoor {
  AskodoxLinkDoor._();

  /// The in-app page a tapped link asks for, until it is opened.
  static final ValueNotifier<String?> waiting = ValueNotifier<String?>(null);

  /// The person came as a customer in this run of the app: the side they used last time (My Business) is not put back at start.
  static bool cameAsCustomer = false;

  /// A link was read in this run of the app: pages built again do not read the link of the start once more. Set when it IS read, not
  /// when the pages are first made: at a start they may be made anew before anybody looked at the address.
  static bool startRead = false;

  /// [uri] is one of ours and names something: it waits. True = taken. Never anything but a name or a number of it goes on.
  static bool arrived(Uri uri) {
    final to = askodoxLinkTarget(uri);
    if (to == null) return false;
    startRead = true;
    scheduleMicrotask(() => waiting.value = to);
    return true;
  }
}

final _shop = RegExp(r'^/s/([A-Za-z0-9-]{2,40})(/.*)?$');
final _order = RegExp(r'^/o/([A-Za-z0-9_-]{10,64})/?$');
final _product = RegExp(r'^/p/([0-9]{1,12})(/buy)?/?$');
final _video = RegExp(r'^/v/([A-Za-z0-9_-]{2,64})/?$');

/// `askodox.com/s/<shop>` -> that shop's menu; `.../print` -> its print page; `.../o/<order>`, `/p/<item>`, `/v/<video>` -> that page
/// of ours, shown in the app. Null = not a link of ours (it opens Home and nothing else).
String? askodoxLinkTarget(Uri uri) {
  if (uri.host.isNotEmpty && uri.host != 'askodox.com' || uri.hasScheme && uri.scheme != 'https') return null;
  final path = uri.path, print = askodoxPrintLinkRoute(path);
  if (print != null) return print;
  final shop = _shop.firstMatch(path);
  if (shop != null) {
    final slug = shop[1]!.toLowerCase(), rest = shop[2] ?? '';
    final order = _order.firstMatch(rest);
    if (order != null) return '/from-link?page=${Uri.encodeQueryComponent('/s/$slug/o/${order[1]}')}';
    return '/from-link?shop=$slug';
  }
  final product = _product.firstMatch(path);
  if (product != null) return '/from-link?page=${Uri.encodeQueryComponent('/p/${product[1]}')}';
  final video = _video.firstMatch(path);
  if (video != null) return '/from-link?page=${Uri.encodeQueryComponent('/v/${video[1]}')}';
  return null;
}

/// Who taps a shop's link is its customer, also when they have a shop of their own: the Me side for this run of the app. Their
/// usual side is not changed on the phone, the next start has it again.
void askodoxComeAsCustomer(WidgetRef ref) {
  AskodoxLinkDoor.cameAsCustomer = true;
  ref.read(askodoxSellerModeProvider.notifier).state = false;
}
