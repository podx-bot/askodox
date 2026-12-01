import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cash_count_logic.dart';

/// Saved cash counts, on this phone only (account-scoped, see `askodoxAccountScopedKeys`). Photos are never kept.
const askodoxCashPrefsKey = 'askodox.cashcount.v1';

final askodoxCashClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class AskodoxCashSlipsController extends StateNotifier<List<AskodoxCashSlip>> {
  AskodoxCashSlipsController() : super(const []) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) state = askodoxCashDecode(prefs.getString(askodoxCashPrefsKey));
    } catch (_) {
      // Nothing saved yet.
    }
  }

  Future<void> _put(List<AskodoxCashSlip> slips) async {
    state = slips;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxCashPrefsKey, askodoxCashEncode(slips));
    } catch (_) {
      // Stays on screen; saved with the next change.
    }
  }

  /// Newest first; only the last [askodoxCashKeep] stay.
  Future<void> save(AskodoxCashSlip slip) async {
    final all = [slip, for (final s in state) if (s.id != slip.id) s];
    await _put(all.length > askodoxCashKeep ? all.sublist(0, askodoxCashKeep) : all);
  }

  Future<void> remove(String id) => _put([for (final s in state) if (s.id != id) s]);
}

final askodoxCashSlipsProvider =
    StateNotifierProvider<AskodoxCashSlipsController, List<AskodoxCashSlip>>((ref) => AskodoxCashSlipsController());
