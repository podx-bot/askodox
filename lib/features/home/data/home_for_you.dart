import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../core/startup/after_start.dart';
import '../domain/shopping_mode.dart' show askodoxOwnShopPrefsKey;

/// THE FIRST PAGE FOLLOWS THE PERSON (owner 2027-01-02, docs/designs/home-for-you/): the lines that stand ready on Home and
/// one offer, made by the AI on the server from what this person buys, looks for, asks and runs. Empty = the page keeps
/// its fixed lines.
const askodoxHomeForYouKey = 'askodox.home.you.v1';
const askodoxHomeForYouNoKey = 'askodox.home.you.no.v1';

class AskodoxHomeForYou {
  const AskodoxHomeForYou({
    this.me = const [],
    this.shop = const [],
    this.shops = const {},
    this.offerId = '',
    this.offerWords = '',
    this.offerSay = '',
    this.answered = const [],
  });

  factory AskodoxHomeForYou.fromJson(Map<String, Object?> json, {List<String> answered = const []}) {
    List<String> lines(Object? raw) => [
          if (raw is List)
            for (final one in raw)
              if (one is String && one.trim().isNotEmpty) one.trim(),
        ];
    final offer = json['offer'];
    String part(String key) => offer is Map ? '${offer[key] ?? ''}'.trim() : '';
    return AskodoxHomeForYou(
      me: lines(json['me']),
      shop: lines(json['shop']),
      shops: {
        if (json['shops'] case final Map<Object?, Object?> each)
          for (final e in each.entries)
            if (lines(e.value) case final own when own.isNotEmpty) '${e.key}': own,
      },
      offerId: part('id'),
      offerWords: part('words'),
      offerSay: part('say'),
      answered: answered,
    );
  }

  final List<String> me, shop;

  /// More than one business: each one's own lines, by its id (owner 2027-01-02).
  final Map<String, List<String>> shops;
  final String offerId, offerWords, offerSay;

  /// Offers answered on this phone: yes or no, they never come again.
  final List<String> answered;

  bool get hasOffer => offerId.isNotEmpty && offerWords.isNotEmpty && offerSay.isNotEmpty && !answered.contains(offerId);

  /// The lines of the place in view. A business the server made none for keeps the fixed lines, never another shop's.
  List<String> asks({required bool seller, String shop = ''}) =>
      !seller ? me : shops.isEmpty ? this.shop : shops[shop] ?? const [];

  Map<String, Object?> toJson() => {
        'me': me,
        'shop': shop,
        if (shops.isNotEmpty) 'shops': shops,
        if (offerId.isNotEmpty) 'offer': {'id': offerId, 'words': offerWords, 'say': offerSay},
      };
}

class AskodoxHomeForYouStore extends StateNotifier<AskodoxHomeForYou> {
  AskodoxHomeForYouStore(this._api) : super(const AskodoxHomeForYou()) {
    if (_api.token != null) unawaited(_kept());
  }

  final SignedApiClient _api;

  /// Asked again when Home comes back, not more often than this.
  static const gap = Duration(minutes: 10);

  /// The lines are being made right now: one more look after this.
  static const making = Duration(seconds: 8);

  DateTime? _asked;
  String _lang = '';
  Timer? _later;

  /// The copy on the phone: no wait, and it is there without net.
  Future<void> _kept() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final kept = jsonDecode(prefs.getString(askodoxHomeForYouKey) ?? '{}');
      if (!mounted || kept is! Map || (_asked != null && state.me.isNotEmpty)) return;
      state = AskodoxHomeForYou.fromJson(Map<String, Object?>.from(kept),
          answered: prefs.getStringList(askodoxHomeForYouNoKey) ?? const []);
    } catch (_) {
      // Unreadable: the fixed lines stand there.
    }
  }

  Future<void> fresh(String lang, {bool now = false}) async {
    if (_api.token == null) return;
    final at = DateTime.now();
    if (!now && lang == _lang && _asked != null && at.difference(_asked!) < gap) return;
    _asked = at;
    _lang = lang;
    await AskodoxAfterStart.over;
    if (!mounted) return;
    try {
      final got = await _api.get<Map<String, Object?>>(
        Uri(path: '/api/me/home-asks', queryParameters: {'lang': lang}).toString(),
        options: const ApiRequestOptions(timeout: Duration(seconds: 12)),
      );
      if (!mounted || got is! ApiSuccess<Map<String, Object?>>) return;
      state = AskodoxHomeForYou.fromJson(got.data, answered: state.answered);
      if (got.data['making'] == true && _later == null) {
        _later = Timer(making, () {
          if (mounted) unawaited(fresh(_lang, now: true).whenComplete(() => _later = null));
        });
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxHomeForYouKey, jsonEncode(state.toJson()));
      // true = a shop of their own, false = none; anything else (they work in one) = the app opens where it was left.
      if (got.data['own_shop'] case final bool own) {
        await prefs.setBool(askodoxOwnShopPrefsKey, own);
      } else {
        await prefs.remove(askodoxOwnShopPrefsKey);
      }
    } catch (_) {
      // No net: what stands there stays.
    }
  }

  /// A shop was just made: another life, other lines. (Home not seen yet in this run = it asks by itself when it comes.)
  void again() {
    if (_lang.isNotEmpty) unawaited(fresh(_lang, now: true));
  }

  /// Something ASKODOX remembered was deleted or changed: lines made from it leave this phone at once.
  Future<void> forgotten() async {
    state = AskodoxHomeForYou(answered: state.answered);
    _asked = null;
    try {
      await (await SharedPreferences.getInstance()).remove(askodoxHomeForYouKey);
    } catch (_) {
      // Gone from the screen all the same.
    }
  }

  /// The offer was answered, yes or no.
  Future<void> answeredOffer() async {
    final id = state.offerId;
    if (id.isEmpty) return;
    final all = [id, ...state.answered.where((x) => x != id)].take(20).toList();
    state = AskodoxHomeForYou.fromJson(state.toJson(), answered: all);
    try {
      await (await SharedPreferences.getInstance()).setStringList(askodoxHomeForYouNoKey, all);
    } catch (_) {
      // Not kept: gone for this session.
    }
  }

  @override
  void dispose() {
    _later?.cancel();
    super.dispose();
  }
}

final askodoxHomeForYouProvider = StateNotifierProvider<AskodoxHomeForYouStore, AskodoxHomeForYou>(
    (ref) => AskodoxHomeForYouStore(ref.watch(askodoxSignedApiProvider)));
