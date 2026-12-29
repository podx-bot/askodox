import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../shops/domain/shop_link_install.dart';

/// Town and way of installing, counted with nobody in them (owner 2026-12-29, docs/designs/users-and-cost section 5).
///
/// The phone looks for ONE known town (or state) name in the place of the app and tells only that name, once a month; and once an
/// install, one word for the way it came (Play, an advertisement, a shop's link ...). Sent WITHOUT the sign-in: never the
/// point, the address, Play's own text, or anything that says whose phone it is. A server that does not say `on` gets nothing.
const askodoxCountsTownKey = 'askodox.counts.town.v1'; // the month told last: "2026-12"
const askodoxCountsWayKey = 'askodox.counts.way.v1'; // the way was told
const askodoxCountsBeforeKey = 'askodox.counts.before.v1'; // the app was here before the counting began
const _wayTriesKey = 'askodox.counts.way.tries.v1';
const _placeKey = 'askodox.selected_location.v1'; // LocationController's own
const _path = '/api/app-counts';

/// The first day of the counting in India. A phone that had the app before it tells no way of installing.
final askodoxCountsFrom = DateTime.utc(2026, 12, 29, 18, 30);

/// Remembered once: was the app on this phone before the counting? Android's own first install time says it. The marks of
/// the app cannot: the first start after an install runs without the Shorebird patch and sets them. Without a time, they do.
Future<bool> askodoxHereBeforeCounts(SharedPreferences prefs, {DateTime? installed}) async {
  final known = prefs.getBool(askodoxCountsBeforeKey);
  if (known != null) return known;
  var at = installed;
  if (at == null) {
    try {
      at = (await PackageInfo.fromPlatform()).installTime;
    } catch (_) {}
  }
  final before = at?.isBefore(askodoxCountsFrom) ??
      (prefs.getBool(askodoxShopLinkInstallAskedKey) == true || prefs.getBool('askodox.onboarding.complete') == true);
  await prefs.setBool(askodoxCountsBeforeKey, before);
  return before;
}

/// One word for the way of installing; Play's text itself never leaves the phone.
String askodoxInstallWay(String referrer) {
  final text = referrer.trim();
  if (text.isEmpty) return 'unknown';
  final Map<String, String> values;
  try {
    values = Uri.splitQueryString(text);
  } catch (_) {
    return 'other';
  }
  final source = (values['utm_source'] ?? '').toLowerCase(), medium = (values['utm_medium'] ?? '').toLowerCase();
  if (source.isEmpty && !values.keys.any(_ad.contains) || source == '(not set)') return 'unknown';
  if (source == 'shop_link' || source == 'shop_link_join') return 'shop_link';
  if (source == 'product_page' || source == 'partner_invite') return source;
  if (values.keys.any(_ad.contains) || const {'cpc', 'ppc', 'paid'}.contains(medium)) return 'ad';
  return source == 'google-play' ? 'play' : 'other';
}

const _ad = {'gclid', 'gbraid', 'wbraid'};
final _between = RegExp(r'[^a-z0-9\u0C00-\u0C7F\u200c]+');

/// The one known name inside the place of the app ("Vuyyuru, Andhra Pradesh" -> "vuyyuru"; a town we do not know -> its
/// state; neither -> "other").
String askodoxKnownPlace(String place, Set<String> towns, Set<String> states) {
  final parts = place.toLowerCase().split(RegExp(r'[,\n;/|]+')).map((p) => p.trim()).toList().reversed;
  for (final part in parts) {
    for (final word in part.split(_between).reversed) {
      if (word.isNotEmpty && towns.contains(word)) return word;
    }
  }
  return parts.firstWhere(states.contains, orElse: () => 'other');
}

bool _telling = false;
bool _askedPlay = false; // once a start: this runs again with every new place

@visibleForTesting
void askodoxCountsNewStart() => _askedPlay = false;

/// Tells what was not told yet. Never throws; what fails is told at the next start.
Future<void> askodoxTellAppCounts(ApiClient api, SharedPreferences prefs,
    {DateTime? now, DateTime? installed, MethodChannel device = const MethodChannel('com.askodox.app/device')}) async {
  if (_telling) return;
  _telling = true;
  try {
    final at = now ?? DateTime.now();
    final month = '${at.year}-${'${at.month}'.padLeft(2, '0')}';
    final place = prefs.getString(askodoxCountsTownKey) == month ? '' : _placeOf(prefs);
    final wayDue = !_askedPlay && prefs.getBool(askodoxCountsWayKey) != true && !await askodoxHereBeforeCounts(prefs, installed: installed);
    if (place.isEmpty && !wayDue) return;
    final names = await api.get<Map<String, dynamic>>(_path);
    if (names is! ApiSuccess<Map<String, dynamic>> || names.data['on'] != true) return;
    Set<String> list(String key) => {for (final name in (names.data[key] as List? ?? const [])) '$name'};
    if (place.isNotEmpty) {
      final town = askodoxKnownPlace(place, list('towns'), list('states'));
      final told = await api.post<Map<String, dynamic>>(_path, body: {'town': town});
      if (told is ApiSuccess<Map<String, dynamic>>) await prefs.setString(askodoxCountsTownKey, month);
    }
    if (!wayDue) return;
    _askedPlay = true;
    final String way;
    try {
      way = askodoxInstallWay(await device.invokeMethod<String>('installReferrer') ?? '');
    } catch (_) {
      return; // not an Android phone: no way of installing to tell
    }
    final tries = (prefs.getInt(_wayTriesKey) ?? 0) + 1;
    if (way == 'unknown' && tries < 3) {
      await prefs.setInt(_wayTriesKey, tries); // Play may only be not ready yet: asked again at the next start
      return;
    }
    final told = await api.post<Map<String, dynamic>>(_path, body: {'way': way});
    if (told is ApiSuccess<Map<String, dynamic>>) await prefs.setBool(askodoxCountsWayKey, true);
  } catch (_) {
    // told at the next start
  } finally {
    _telling = false;
  }
}

String _placeOf(SharedPreferences prefs) {
  try {
    final saved = jsonDecode(prefs.getString(_placeKey) ?? '{}');
    return saved is Map ? '${saved['address'] ?? ''}'.trim() : '';
  } catch (_) {
    return '';
  }
}
