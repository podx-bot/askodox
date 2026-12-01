import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_pins.dart';

/// How often the person opens each page (owner 2026-12-01): nothing is pinned for them; when one page is used a lot,
/// the ☰ menu ASKS once "you use this a lot -- keep it at the top?". No = never asked again for that page.
const askodoxPageUseKey = 'askodox.pageuse.v1';
const askodoxPageUseThreshold = 3;

class AskodoxPageUseState {
  const AskodoxPageUseState({this.counts = const {}, this.pages = const {}, this.declined = const {}});

  final Map<String, int> counts;
  final Map<String, AskodoxChatPin> pages;
  final Set<String> declined;

  /// The most used page worth offering: used [askodoxPageUseThreshold]+ times, not pinned, not declined.
  AskodoxChatPin? suggestion(List<AskodoxChatPin> pinned) {
    final ids = counts.entries
        .where((e) => e.value >= askodoxPageUseThreshold && !declined.contains(e.key) && pages.containsKey(e.key))
        .where((e) => !pinned.any((p) => p.samePageAs(pages[e.key]!)))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ids.isEmpty ? null : pages[ids.first.key];
  }
}

class AskodoxPageUseController extends StateNotifier<AskodoxPageUseState> {
  AskodoxPageUseController() : super(const AskodoxPageUseState()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(askodoxPageUseKey);
      if (raw == null || !mounted) return;
      final data = jsonDecode(raw) as Map;
      state = AskodoxPageUseState(
        counts: {for (final e in (data['counts'] as Map? ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
        pages: {
          for (final v in (data['pages'] as List? ?? const []))
            if (AskodoxChatPin.fromJson(v) case final p?) p.id: p,
        },
        declined: {for (final v in (data['declined'] as List? ?? const [])) '$v'},
      );
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await (await SharedPreferences.getInstance()).setString(
          askodoxPageUseKey,
          jsonEncode({
            'counts': state.counts,
            'pages': [for (final p in state.pages.values) p.toJson()],
            'declined': state.declined.toList(),
          }));
    } catch (_) {}
  }

  void used(AskodoxChatPin page) {
    state = AskodoxPageUseState(
      counts: {...state.counts, page.id: (state.counts[page.id] ?? 0) + 1},
      pages: {...state.pages, page.id: page},
      declined: state.declined,
    );
    _save();
  }

  void decline(String id) {
    state = AskodoxPageUseState(counts: state.counts, pages: state.pages, declined: {...state.declined, id});
    _save();
  }
}

final askodoxPageUseProvider =
    StateNotifierProvider<AskodoxPageUseController, AskodoxPageUseState>((ref) => AskodoxPageUseController());

/// Starred chats (owner 2026-12-01): a star keeps a chat at the top of History.
const askodoxChatStarsKey = 'askodox.chatstars.v1';

class AskodoxChatStarsController extends StateNotifier<Set<String>> {
  AskodoxChatStarsController() : super(const {}) {
    SharedPreferences.getInstance().then((p) {
      if (mounted) state = {...p.getStringList(askodoxChatStarsKey) ?? const <String>[]};
    }).catchError((_) {});
  }

  void toggle(String id) {
    state = state.contains(id) ? ({...state}..remove(id)) : {...state, id};
    final list = state.toList();
    SharedPreferences.getInstance().then((p) => p.setStringList(askodoxChatStarsKey, list)).catchError((_) => false);
  }
}

final askodoxChatStarsProvider =
    StateNotifierProvider<AskodoxChatStarsController, Set<String>>((ref) => AskodoxChatStarsController());

/// History day sections: 0 today, 1 yesterday, 2 the day before, 3 earlier.
int askodoxHistoryDay(DateTime at, DateTime now) {
  final a = DateTime(at.year, at.month, at.day), b = DateTime(now.year, now.month, now.day);
  final days = b.difference(a).inDays;
  return days <= 0 ? 0 : (days >= 3 ? 3 : days);
}
