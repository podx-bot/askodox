import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui/ui_switches.dart';
import '../pos/data/pos_repository.dart';

/// A number of tries with no limit of its own ("in the plan").
const askodoxPlanAny = -1;

/// One shop's plan page as the server sends it (GET /api/pos/businesses/{id}/shop-plan).
class AskodoxShopPlanView {
  const AskodoxShopPlanView(this.json);
  final AskodoxJson json;

  /// The limits run for this shop. Off = nothing is ever stopped.
  bool get on => json['on'] == true;

  /// The page may be shown (before the switch: only ASKODOX's own people and billing testers).
  bool get show => json['show'] == true;
  bool get owner => json['owner'] == true;
  bool get goOn => json['go_on'] == true;

  /// The online orders of the shop's month plan or free trial (server online_plans.py); empty from an older server.
  AskodoxJson get online => askodoxPosMap(json['online']);
  List<AskodoxJson> get plans => askodoxPosList(json['plans']);
  List<AskodoxJson> get trials => askodoxPosList(json['trials']);
  List<AskodoxJson> get terms => askodoxPosList(json['terms']);

  /// The GST bills of the plans this shop paid for (the owner sees them).
  List<AskodoxJson> get bills => askodoxPosList(json['bills']);
  List<AskodoxJson> get taste => askodoxPosList(json['taste']);

  /// false only when the server said this feature is used up; anything unknown is never a "no".
  bool can(String kind) => !on || goOn || askodoxPosMap(json['can'])[kind] != false;

  AskodoxJson? trialOf(String plan) => trials.where((t) => '${t['plan']}' == plan).firstOrNull;
  AskodoxJson? get running => terms.where((t) => t['kind'] == 'plan' && t['running'] == true).firstOrNull;
}

/// The last answer per shop, so the mic never waits for the network. Reading it is free; a failed read keeps the old one.
class AskodoxShopPlanDesk extends ChangeNotifier {
  AskodoxShopPlanDesk(this._repo);
  final AskodoxPosRepository Function() _repo;
  final _views = <String, AskodoxShopPlanView>{};
  final _readAt = <String, DateTime>{};

  AskodoxShopPlanView? of(String businessId) => _views[businessId];

  /// Asked when a voice / photo page opens; at most once in 5 minutes unless [now].
  Future<AskodoxShopPlanView?> read(String businessId, {bool now = false}) async {
    if (!askodoxShopPlansOn || businessId.isEmpty) return null;
    final at = _readAt[businessId];
    if (!now && at != null && DateTime.now().difference(at) < const Duration(minutes: 5)) return _views[businessId];
    _readAt[businessId] = DateTime.now();
    try {
      _views[businessId] = AskodoxShopPlanView(await _repo().shopPlan(businessId));
      notifyListeners();
    } catch (_) {
      _readAt.remove(businessId);
      if (now) rethrow;
    }
    return _views[businessId];
  }

  /// A bill / item made by voice is saved: counted once by its own id. Never in the way of the bill.
  Future<void> usedVoice(String businessId, String ref) async {
    if (!askodoxShopPlansOn || ref.length < 6) return;
    final before = _views[businessId];
    if (before != null && !before.on) return;
    try {
      await _repo().shopPlanUsed(businessId, 'voice', ref);
      if (before != null) await read(businessId, now: true);
    } catch (_) {}
  }
}

final askodoxShopPlanDeskProvider =
    ChangeNotifierProvider<AskodoxShopPlanDesk>((ref) => AskodoxShopPlanDesk(() => ref.read(askodoxPosRepositoryProvider)));
