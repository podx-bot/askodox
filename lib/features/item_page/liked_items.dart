import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Items this person liked (`shop:item`), on this phone and for this account only (sign_out.dart). Nobody is told.
const askodoxLikedItemsKey = 'askodox.liked.items.v1';

class AskodoxLikedItems extends StateNotifier<Set<String>> {
  AskodoxLikedItems() : super(const {}) {
    _load();
  }

  Future<void> _load() async {
    try {
      final kept = (await SharedPreferences.getInstance()).getStringList(askodoxLikedItemsKey) ?? const [];
      if (mounted) state = {...kept, ...state};
    } catch (_) {}
  }

  Future<void> set(String item, bool on) async {
    state = on ? {...state, item} : ({...state}..remove(item));
    try {
      final all = state.toList();
      await (await SharedPreferences.getInstance())
          .setStringList(askodoxLikedItemsKey, all.length > 400 ? all.sublist(all.length - 400) : all);
    } catch (_) {}
  }
}

final askodoxLikedItemsProvider = StateNotifierProvider<AskodoxLikedItems, Set<String>>((ref) => AskodoxLikedItems());
