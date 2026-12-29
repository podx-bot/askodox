import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/i18n/app_words.dart';
import '../../../core/providers/app_settings_provider.dart';
import '../../../core/ui/ui_switches.dart';
import '../../../services/place_name_service.dart';
import '../../growth/data/growth_repository.dart';
import '../../location/application/location_controller.dart';
import '../../location/domain/device_location_gateway.dart';
import '../../location/domain/geo_models.dart';
import '../../notifications/application/askodox_notifications.dart' show AskodoxDeviceNotifications, askodoxDeviceNotificationsProvider;
import '../../pos/data/pos_repository.dart';
import '../domain/shop_pin.dart';

/// Owner 2026-12-27: "when the location comes by itself it should be taken by itself" (docs/designs/shop-place-auto/, V2).
/// The phone notices where the owner makes the shop's bills. The same spot on two days = the shop. A shop people walk into
/// is then put on the map and he is told; every other one waits for his one yes (it may be a home), seen by nobody.

/// "No" on the question card keeps it away this long on this phone, for this shop; nothing is looked for meanwhile.
const askodoxShopPlaceQuiet = Duration(days: 7);
String askodoxShopPlaceQuietKey(String shop) => 'askodox.shopplace.quiet.v1.$shop';

/// Spots of bills, one a shop, on this phone only (part of the account: goes with sign-out).
const askodoxShopSpotsKey = 'askodox.shopplace.seen.v1';

/// Where bills of a shop were made. [found] = seen on two days: it waits for his yes.
class AskodoxShopSpot {
  const AskodoxShopSpot(this.point, {required this.accuracyM, required this.at, this.words = '', this.found = false});
  final LatLng point;
  final double accuracyM;
  final DateTime at;
  final String words;
  final bool found;

  Map<String, Object?> toJson() => {
        'lat': point.latitude, 'lng': point.longitude, 'acc': accuracyM, //
        'at': at.millisecondsSinceEpoch, if (words.isNotEmpty) 'words': words, if (found) 'found': true,
      };

  static AskodoxShopSpot? from(Object? j) {
    if (j is! Map) return null;
    final point = askodoxPinOf(j['lat'], j['lng']);
    if (point == null || j['at'] is! num) return null;
    return AskodoxShopSpot(point,
        accuracyM: j['acc'] is num ? (j['acc'] as num).toDouble() : 50,
        at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
        words: '${j['words'] ?? ''}',
        found: j['found'] == true);
  }
}

abstract final class AskodoxShopSpots {
  static Future<Map<String, Object?>> _all(SharedPreferences prefs) async {
    try {
      return Map<String, Object?>.from(jsonDecode(prefs.getString(askodoxShopSpotsKey) ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<AskodoxShopSpot?> of(String shop) async =>
      AskodoxShopSpot.from((await _all(await SharedPreferences.getInstance()))[shop]);

  /// null = forgotten.
  static Future<void> keep(String shop, AskodoxShopSpot? spot) async {
    final prefs = await SharedPreferences.getInstance(), all = await _all(prefs);
    spot == null ? all.remove(shop) : all[shop] = spot.toJson();
    await prefs.setString(askodoxShopSpotsKey, jsonEncode(all));
  }
}

class AskodoxShopPlaceTaker {
  AskodoxShopPlaceTaker({
    required this.repo,
    required this.gate,
    required this.phone,
    required this.nameOf,
    required this.te,
    required this.changed,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final AskodoxPosRepository Function() repo;
  final DeviceLocationGateway Function() gate;
  final AskodoxDeviceNotifications Function() phone;

  /// What the map calls a spot ("" when it has no name).
  final Future<String> Function(double lat, double lng) nameOf;
  final bool Function() te;

  /// Its cards read the shop again.
  final void Function(String shop) changed;
  final DateTime Function() _now;

  static const sameSpotM = 80.0, sureM = 50.0;
  static const apart = Duration(hours: 8), between = Duration(minutes: 20);
  static const triesADay = 3;

  bool _busy = false;

  /// Nothing to look for in this app run: it has a place, he took it off, or the work is at the customer's home.
  final _settled = <String>{};
  final _tries = <String, (String, int, DateTime)>{};

  static String _day(DateTime t) => t.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10);

  /// A bill of [shop] was just made on this phone. Never waits, never throws, never asks for a permission.
  Future<void> worked(String shop) async {
    if (!askodoxTakeShopPlace || _busy || shop.isEmpty || _settled.contains(shop)) return;
    _busy = true;
    try {
      await _look(shop);
    } catch (_) {
      // no net, no fix: the next bill looks again
    } finally {
      _busy = false;
    }
  }

  Future<void> _look(String shop) async {
    final now = _now(), prefs = await SharedPreferences.getInstance();
    if (now.millisecondsSinceEpoch < (prefs.getInt(askodoxShopPlaceQuietKey(shop)) ?? 0)) return;
    final before = await AskodoxShopSpots.of(shop);
    if (before != null && (before.found || _day(before.at) == _day(now) || now.difference(before.at) < apart)) return;
    final tried = _tries[shop], today = tried != null && tried.$1 == _day(now);
    if (today && (tried.$2 >= triesADay || now.difference(tried.$3) < between)) return;
    if (await gate().checkPermission() != LocationPermissionStatus.granted || await gate().isApproximate()) return;
    // Read each time (the tries above keep it to three a day): he may have answered on a page meanwhile.
    final state = await repo().shopState(shop), name = '${state['name'] ?? ''}'.trim();
    final take = state['is_owner'] == true ? '${state['take_place'] ?? ''}' : '';
    if (take.isEmpty) {
      // Put there after an earlier bill, but the answer was lost on the way: he has not been told yet.
      if (before != null && state['is_owner'] == true && state['place_by'] == 'work') {
        await _tell(shop, name, '${state['place_words'] ?? ''}', shown: true);
        changed(shop);
      }
      await AskodoxShopSpots.keep(shop, null);
      _settled.add(shop);
      return;
    }
    _tries[shop] = (_day(now), today ? tried.$2 + 1 : 1, now);
    final p = await gate().getQuietPosition(), sure = p?.accuracyM;
    if (p == null || p.mocked || sure == null || sure > sureM) return;
    final here = AskodoxShopSpot(LatLng(p.latitude, p.longitude), accuracyM: sure, at: now);
    if (before == null || const Distance().as(LengthUnit.Meter, before.point, here.point) > sameSpotM) {
      return AskodoxShopSpots.keep(shop, here);
    }
    final best = here.accuracyM <= before.accuracyM ? here : before;
    final words = await nameOf(best.point.latitude, best.point.longitude);
    // Shown by itself only where he will surely be told: this phone can show him a notification.
    if (take == 'save' && await phone().enabledInSystem() == true) {
      final out = await repo().saveShopPin(shop, best.point.latitude, best.point.longitude, address: words, byWork: true);
      if (out['taken'] == true || out['has_pin'] == true) {
        // The request goes twice when an answer is lost: the second finds the place there already, "by work".
        if (out['taken'] == true || out['place_by'] == 'work') await _tell(shop, name, words, shown: true);
        await AskodoxShopSpots.keep(shop, null); // only now: a kept spot = he has not been told
        _settled.add(shop);
        changed(shop);
        return;
      }
    }
    await AskodoxShopSpots.keep(shop, AskodoxShopSpot(best.point, accuracyM: best.accuracyM, at: now, words: words, found: true));
    changed(shop);
    await _tell(shop, name, words, shown: false);
  }

  Future<void> _tell(String shop, String name, String words, {required bool shown}) {
    final t = te(), at = words.isEmpty ? '' : '$words. ';
    final (title, body) = shown
        ? (
            askodoxWords(t, 'మ్యాప్‌లో పెట్టాను', 'put on the map'),
            askodoxWords(t, 'కస్టమర్లకు ఈ చోటు కనిపిస్తుంది. తప్పు అయితే, లేదా వద్దంటే నొక్కండి: వెంటనే తీసేయొచ్చు.',
                'Customers see this place. Wrong, or you do not want it? Tap: you can take it off at once.')
          )
        : (
            askodoxWords(t, 'చోటు గుర్తించాను', 'I found its place'),
            askodoxWords(t, 'కస్టమర్లకు చూపించనా? చూసి చెప్పండి. ఇప్పుడు ఎవరికీ కనిపించడం లేదు.',
                'Shall I show it to customers? Take a look and tell me. Nobody can see it yet.')
          );
    return phone().show(
        id: 7400 + shop.hashCode.abs() % 100,
        title: '${name.isEmpty ? askodoxWords(t, 'మీ షాప్', 'Your shop') : name}: $title',
        body: '$at$body',
        route: '/me/business/$shop/profile');
  }
}

/// The server's word on one of my shops (its place, whether it may be looked for): asked once in this run, again after an answer.
final askodoxShopPlaceStateProvider = FutureProvider.autoDispose.family<AskodoxJson, String>((ref, shop) async {
  final state = await ref.watch(askodoxPosRepositoryProvider).shopState(shop);
  if (state['has_pin'] is bool) ref.keepAlive();
  return state;
});

final Provider<AskodoxShopPlaceTaker> askodoxShopPlaceTakerProvider = Provider<AskodoxShopPlaceTaker>((ref) => AskodoxShopPlaceTaker(
      // Read, never watched: the repository itself calls this one.
      repo: () => ref.read(askodoxPosRepositoryProvider),
      gate: () => ref.read(deviceLocationGatewayProvider),
      phone: () => ref.read(askodoxDeviceNotificationsProvider),
      te: () => (ref.read(appSettingsProvider).locale ?? WidgetsBinding.instance.platformDispatcher.locale).languageCode == 'te',
      nameOf: (lat, lng) async {
        // As the map page names a pin: the town, and the landmark near it.
        final names = await Future.wait([
          const PlaceNameService().resolve(lat, lng).catchError((_) => null),
          ref.read(askodoxJunctionLookupProvider)(lat, lng).then((j) => j == null ? null : 'near ${j.name}').catchError((_) => null),
        ]).timeout(const Duration(seconds: 8), onTimeout: () => const [null, null]);
        return askodoxShopAddress([for (final n in names) if ((n ?? '').trim().isNotEmpty) n!.trim()].join(', '));
      },
      changed: (shop) => ref.invalidate(askodoxShopPlaceStateProvider(shop)),
    ));
