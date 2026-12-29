import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart' show askodoxPosTe;
import 'shop_plan_data.dart';
import '../../core/i18n/app_words.dart';

/// True = the mic / camera may start. At the limit it says what ended and the ways on (owner 2026-12-16): the plans, going
/// on with credits, or typing, which is always free. Never asked in the middle of a bill.
Future<bool> askodoxPlanAllows(BuildContext context, WidgetRef ref, String businessId, String kind) async {
  final view = ref.read(askodoxShopPlanDeskProvider).of(businessId);
  if (view == null || view.can(kind)) return true;
  await askodoxShowPlanLimit(context, businessId, kind);
  return false;
}

Future<void> askodoxShowPlanLimit(BuildContext context, String businessId, String kind) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AskodoxLook.sheet,
      builder: (_) => AskodoxPlanLimitSheet(businessId: businessId, kind: kind),
    );

class AskodoxPlanLimitSheet extends ConsumerStatefulWidget {
  const AskodoxPlanLimitSheet({super.key, required this.businessId, required this.kind});
  final String businessId, kind;

  @override
  ConsumerState<AskodoxPlanLimitSheet> createState() => _AskodoxPlanLimitSheetState();
}

class _AskodoxPlanLimitSheetState extends ConsumerState<AskodoxPlanLimitSheet> {
  bool _busy = false;
  String _note = '';

  Future<void> _goOn(bool te) async {
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).shopPlanGoOn(widget.businessId, true);
      await ref.read(askodoxShopPlanDeskProvider).read(widget.businessId, now: true);
      if (mounted) Navigator.of(context).pop();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final view = ref.watch(askodoxShopPlanDeskProvider).of(widget.businessId);
    final owner = view?.owner ?? false;
    final voice = widget.kind == 'voice';
    final byHand = voice || widget.kind == 'photo';
    // The plans are a way on only when one on sale holds this feature; else credits are (owner 2026-12-29, the old plans put away).
    final inPlans = view?.plans.any((p) => askodoxPosMap(p['limits']).containsKey(widget.kind)) ?? false;
    final credits = voice ? 5 : 2;
    final title = switch (widget.kind) {
      'voice' => askodoxWords(te, 'ఈ నెల గొంతు బిల్లులు అయిపోయాయి', 'The voice bills are used up'),
      'photo' => askodoxWords(te, 'ఫోటోతో నింపడం అయిపోయింది', 'The limit for filling from photos is used up'),
      _ => askodoxWords(te, 'ఇది మీ ప్లాన్‌లో లేదు లేదా అయిపోయింది', 'This is not in your plan, or it is used up'),
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title,
              key: const Key('askodoxPlanLimitTitle'),
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
          const SizedBox(height: 6),
          Text(
              !owner
                  ? (askodoxWords(te, 'షాపు ఓనర్‌కి చెప్పండి. అప్పటివరకు టైప్ చేస్తే ఫ్రీ.', 'Tell the shop\'s owner. Until then typing is free.'))
                  : (askodoxWords(te, 'మీ లెక్కలన్నీ అలాగే ఉన్నాయి. ఎలా కొనసాగిద్దాం?', 'Everything you saved is safe. How shall we go on?')),
              style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
          const SizedBox(height: 16),
          if (owner && inPlans)
            FilledButton(
              key: const Key('askodoxPlanLimitPlans'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.push('/pos/${widget.businessId}/plans');
              },
              child: Text(askodoxWords(te, 'ప్లాన్‌లు చూడండి', 'See the plans')),
            ),
          if (owner && byHand) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('askodoxPlanLimitGoOn'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : () => _goOn(te),
              child: Text(te ? 'క్రెడిట్స్‌తో కొనసాగించు (ఒక్కోటి $credits క్రెడిట్స్)' : askodoxFill('Go on with credits ({0} credits each)', [credits]),
                  textAlign: TextAlign.center),
            ),
          ],
          const SizedBox(height: 6),
          TextButton(
            key: const Key('askodoxPlanLimitType'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(byHand ? (askodoxWords(te, 'టైప్ చేసుకుంటా (ఫ్రీ)', 'I will type it (free)')) : (askodoxWords(te, 'సరే', 'OK'))),
          ),
          if (_note.isNotEmpty) Text(_note, style: TextStyle(color: AskodoxLook.warnStrong)),
        ]),
      ),
    );
  }
}
