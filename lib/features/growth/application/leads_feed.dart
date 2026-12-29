import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/backend_providers.dart';
import '../data/growth_repository.dart';

/// Customers' requests for this person's service, asked for in ONE place (audit 2026-12-28, APPSPEED-9): Home and the updates feed
/// each asked by themselves at every start. Home shows what is here, also when it came with a later look of the updates feed.
class AskodoxLeadsFeed extends StateNotifier<List<AskodoxLead>> {
  AskodoxLeadsFeed(this._ask, this._signedIn) : super(const []);

  final Future<List<AskodoxLead>> Function() _ask;
  final bool Function() _signedIn;
  Future<List<AskodoxLead>>? _coming;
  DateTime? _at;

  /// Two askers of one moment share one question; an answer not older than [within] is given again.
  Future<List<AskodoxLead>> load({Duration within = Duration.zero}) {
    final at = _at;
    if (at != null && DateTime.now().difference(at).abs() < within) return Future.value(state);
    return _coming ??= _bring().whenComplete(() => _coming = null);
  }

  Future<List<AskodoxLead>> _bring() async {
    final known = _signedIn(); // before the session is back nothing was really asked
    final came = await _ask();
    if (!mounted) return came;
    if (known) _at = DateTime.now();
    state = came;
    return came;
  }
}

/// One start = one question.
const askodoxLeadsWithin = Duration(minutes: 1);

final askodoxLeadsFeedProvider = StateNotifierProvider<AskodoxLeadsFeed, List<AskodoxLead>>((ref) {
  ref.watch(authSessionProvider.select((s) => s.user?.id)); // another person = an empty list; a renewed session keeps it
  return AskodoxLeadsFeed(() => ref.read(growthRepositoryProvider).leads(), () => ref.read(askodoxSignedApiProvider).signedIn);
});
