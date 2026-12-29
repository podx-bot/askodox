import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wrong_payment_logic.dart';

/// Complaints this person asked to be reminded of, on this phone only (account-scoped, `askodoxAccountScopedKeys`).
const askodoxWrongPayPrefsKey = 'askodox.wrongpay.v1';

final askodoxWrongPayClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class AskodoxWrongPayController extends StateNotifier<List<AskodoxWrongPayCase>> {
  AskodoxWrongPayController(this._now) : super(const []) {
    ready = _load();
  }
  final DateTime Function() _now;
  late final Future<void> ready;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(askodoxWrongPayPrefsKey);
      if (raw == null || !mounted) return;
      final list = jsonDecode(raw);
      if (list is List) state = askodoxWrongPayTrim([for (final x in list) if (AskodoxWrongPayCase.fromJson(x) case final c?) c], _now());
    } catch (_) {
      // unreadable = nothing kept
    }
  }

  Future<void> _put(List<AskodoxWrongPayCase> all) async {
    state = askodoxWrongPayTrim(all, _now());
    final prefs = await SharedPreferences.getInstance();
    state.isEmpty
        ? await prefs.remove(askodoxWrongPayPrefsKey)
        : await prefs.setString(askodoxWrongPayPrefsKey, jsonEncode([for (final c in state) c.toJson()]));
  }

  Future<void> save(AskodoxWrongPayCase c) async {
    await ready;
    await _put([c, for (final x in state) if (x.id != c.id) x]);
  }

  Future<void> remove(String id) async {
    await ready;
    await _put([for (final x in state) if (x.id != id) x]);
  }
}

final askodoxWrongPayProvider = StateNotifierProvider<AskodoxWrongPayController, List<AskodoxWrongPayCase>>(
    (ref) => AskodoxWrongPayController(ref.watch(askodoxWrongPayClockProvider)));
