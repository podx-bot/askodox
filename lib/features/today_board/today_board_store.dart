import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The board's own choices, kept on the phone per shop (account-scoped key, see sign_out.dart): the month's target the
/// owner said yes to, and the savings jar. No money moves: the jar only remembers what the owner put aside.
const askodoxTodayBoardPrefsKey = 'askodox.todayboard.v1';

class AskodoxBoardJar {
  const AskodoxBoardJar({this.goal = '', this.goalPaise = 0, this.savedPaise = 0, this.lastDay = '', this.stopped = false});
  factory AskodoxBoardJar.fromJson(Object? raw) {
    final m = raw is Map ? raw : const {};
    int n(Object? v) => int.tryParse('${v ?? 0}') ?? 0;
    return AskodoxBoardJar(
        goal: '${m['goal'] ?? ''}',
        goalPaise: n(m['goal_paise']),
        savedPaise: n(m['saved_paise']),
        lastDay: '${m['last_day'] ?? ''}',
        stopped: m['stopped'] == true);
  }

  /// 'rent' / 'emi' / 'gst' / 'other' ('' = no jar yet).
  final String goal;
  final int goalPaise;
  final int savedPaise;

  /// The last day a "yes" or "no" was given for today's amount ("YYYY-MM-DD").
  final String lastDay;

  /// The jar asks nothing until the owner opens it again (kept from older builds' third answer).
  final bool stopped;

  bool get set => goal.isNotEmpty && goalPaise > 0;
  Map<String, Object> toJson() =>
      {'goal': goal, 'goal_paise': goalPaise, 'saved_paise': savedPaise, 'last_day': lastDay, 'stopped': stopped};
  AskodoxBoardJar copy({String? goal, int? goalPaise, int? savedPaise, String? lastDay, bool? stopped}) => AskodoxBoardJar(
      goal: goal ?? this.goal,
      goalPaise: goalPaise ?? this.goalPaise,
      savedPaise: savedPaise ?? this.savedPaise,
      lastDay: lastDay ?? this.lastDay,
      stopped: stopped ?? this.stopped);
}

class AskodoxBoardShop {
  const AskodoxBoardShop({this.targetMonth = '', this.targetPaise = 0, this.targetNo = '', this.jar = const AskodoxBoardJar()});
  factory AskodoxBoardShop.fromJson(Object? raw) {
    final m = raw is Map ? raw : const {};
    return AskodoxBoardShop(
        targetMonth: '${m['target_month'] ?? ''}',
        targetPaise: int.tryParse('${m['target_paise'] ?? 0}') ?? 0,
        targetNo: '${m['target_no'] ?? ''}',
        jar: AskodoxBoardJar.fromJson(m['jar']));
  }

  /// The month ("YYYY-MM") the target belongs to; a new month asks again.
  final String targetMonth;
  final int targetPaise;

  /// The month the owner said కాదు to the offered target.
  final String targetNo;
  final AskodoxBoardJar jar;

  int targetFor(String month) => targetMonth == month ? targetPaise : 0;
  Map<String, Object> toJson() =>
      {'target_month': targetMonth, 'target_paise': targetPaise, 'target_no': targetNo, 'jar': jar.toJson()};
  AskodoxBoardShop copy({String? targetMonth, int? targetPaise, String? targetNo, AskodoxBoardJar? jar}) => AskodoxBoardShop(
      targetMonth: targetMonth ?? this.targetMonth,
      targetPaise: targetPaise ?? this.targetPaise,
      targetNo: targetNo ?? this.targetNo,
      jar: jar ?? this.jar);
}

class AskodoxTodayBoardStore extends StateNotifier<Map<String, AskodoxBoardShop>> {
  AskodoxTodayBoardStore() : super(const {}) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(askodoxTodayBoardPrefsKey) ?? '{}');
      if (raw is Map && mounted) {
        state = {...state, for (final e in raw.entries) '${e.key}': AskodoxBoardShop.fromJson(e.value), ...state};
      }
    } catch (_) {}
  }

  AskodoxBoardShop of(String shop) => state[shop] ?? const AskodoxBoardShop();

  Future<void> put(String shop, AskodoxBoardShop value) async {
    state = {...state, shop: value};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxTodayBoardPrefsKey, jsonEncode({for (final e in state.entries) e.key: e.value.toJson()}));
    } catch (_) {}
  }
}

final askodoxTodayBoardStoreProvider =
    StateNotifierProvider<AskodoxTodayBoardStore, Map<String, AskodoxBoardShop>>((ref) => AskodoxTodayBoardStore());

/// The clock the board reads (tests replace it).
final askodoxTodayBoardClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
