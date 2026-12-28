import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../trips/presentation/trip_card.dart' show askodoxShareText;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Buy together (owner 2026-12-05, problem 7 of the e-commerce list). Neighbours / relatives join with a 6-letter code;
/// when the group reaches the shop's own bulk quantity, each member gets that price on their own order.

String askodoxGroupStatus(String status, bool te) => switch (status) {
      'open' => askodoxWords(te, 'ఇంకా చేరుతున్నారు', 'Gathering'),
      'reached' => askodoxWords(te, 'పూర్తయింది — ఆర్డర్ చేయండి ✓', 'Target reached -- order now ✓'),
      'expired' => askodoxWords(te, 'సమయం అయిపోయింది', 'Ended'),
      _ => status,
    };

/// How far the group is (0..1).
double askodoxGroupProgress(AskodoxJson g) {
  final target = (g['target'] as num?)?.toDouble() ?? 0;
  final total = (g['total'] as num?)?.toDouble() ?? 0;
  if (target <= 0) return 0;
  return (total / target).clamp(0, 1).toDouble();
}

/// From an item in a shop: start a group (only when the shop has a bulk price). Returns the group or null.
Future<AskodoxJson?> askodoxStartGroupBuy(BuildContext context, WidgetRef ref,
    {required String businessId, required AskodoxJson item, required bool te}) async {
  final repo = ref.read(askodoxPosRepositoryProvider);
  AskodoxJson info;
  try {
    info = await repo.groupBuyInfo(businessId, '${item['id']}');
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return null;
  }
  final bulk = info['bulk'] is Map ? Map<String, dynamic>.from(info['bulk'] as Map) : null;
  if (!context.mounted) return null;
  if (bulk == null) {
    askodoxPosSnack(context, askodoxWords(te, 'ఈ ఐటమ్‌కి షాపులో బల్క్ ధర లేదు. "ధర అడుగు" వాడండి.', 'No bulk price here. Use "Ask for a better price".'));
    return null;
  }
  final box = TextEditingController(text: '1');
  final qty = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(askodoxWords(te, '👨‍👩‍👧 కలిసి కొందాం', '👨‍👩‍👧 Buy together')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(te
            ? 'అందరూ కలిసి ${(bulk['qty'] as num).toStringAsFixed(0)} కొంటే ఒక్కోటి ${askodoxPaise(askodoxPosInt(bulk['price_paise']))} (మామూలు ${askodoxPaise(askodoxPosInt(bulk['list_paise']))}).'
            : askodoxFill('If everyone together buys {0}, each is {1} (usually {2}).', [(bulk['qty'] as num).toStringAsFixed(0), askodoxPaise(askodoxPosInt(bulk['price_paise'])), askodoxPaise(askodoxPosInt(bulk['list_paise']))])),
        const SizedBox(height: 10),
        TextField(
          key: const Key('askodoxGroupBuyQty'),
          controller: box,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: InputDecoration(labelText: askodoxWords(te, 'మీకు ఎంత?', 'How much for you?')),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
        FilledButton(
            key: const Key('askodoxGroupBuyStart'),
            onPressed: () => Navigator.pop(ctx, double.tryParse(box.text.trim())),
            child: Text(askodoxWords(te, 'గ్రూప్ మొదలుపెట్టు', 'Start the group'))),
      ],
    ),
  );
  box.dispose();
  if (qty == null || qty <= 0 || !context.mounted) return null;
  try {
    final group = await repo.groupBuyStart(businessId, '${item['id']}', qty);
    await askodoxShareText('${group[te ? 'share_te' : 'share_en']}');
    return group;
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return null;
  }
}

/// `/group-buy[?code=]`: join with a code, see my groups, share, order when reached.
class AskodoxGroupBuyScreen extends ConsumerStatefulWidget {
  const AskodoxGroupBuyScreen({super.key, this.code = ''});
  final String code;

  @override
  ConsumerState<AskodoxGroupBuyScreen> createState() => _GroupBuyState();
}

class _GroupBuyState extends ConsumerState<AskodoxGroupBuyScreen> {
  final _code = TextEditingController();
  final _qty = TextEditingController(text: '1');
  List<AskodoxJson> _groups = const [];
  bool _busy = false;
  String _note = '';

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _code.text = widget.code.toUpperCase();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    _qty.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.groupBuysMine();
      if (mounted) setState(() => _groups = askodoxPosList(out['groups']));
    } catch (_) {}
  }

  Future<void> _join() async {
    final te = askodoxPosTe(context);
    final qty = double.tryParse(_qty.text.trim()) ?? 0;
    if (_code.text.trim().length != 6 || qty <= 0) {
      setState(() => _note = askodoxWords(te, '6 అక్షరాల కోడ్, మీకు ఎంత కావాలో రాయండి.', 'Type the 6-letter code and how much you want.'));
      return;
    }
    setState(() => _busy = true);
    try {
      await _repo.groupBuyJoin(_code.text.trim().toUpperCase(), qty);
      _note = '';
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      key: const Key('askodoxGroupBuy'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కలిసి కొనుగోలు', 'Buy together'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'కోడ్‌తో చేరండి', 'Join with a code'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      flex: 3,
                      child: TextField(
                          key: const Key('askodoxGroupBuyCode'),
                          controller: _code,
                          textCapitalization: TextCapitalization.characters,
                          maxLength: 6,
                          decoration: InputDecoration(labelText: askodoxWords(te, 'కోడ్', 'Code'), counterText: ''))),
                  const SizedBox(width: 10),
                  Expanded(
                      flex: 2,
                      child: TextField(
                          key: const Key('askodoxGroupBuyJoinQty'),
                          controller: _qty,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: askodoxWords(te, 'ఎంత', 'How much')))),
                ]),
                const SizedBox(height: 10),
                FilledButton(
                  key: const Key('askodoxGroupBuyJoin'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : _join,
                  child: Text(askodoxWords(te, 'చేరు', 'Join')),
                ),
                if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_note, style: TextStyle(color: AskodoxLook.warnText))),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          if (_groups.isEmpty)
            Text(askodoxWords(te, 'షాపు ఐటమ్‌పై "కలిసి కొను" నొక్కితే గ్రూప్ మొదలవుతుంది.', 'Tap "Buy together" on a shop item to start a group.'),
                style: TextStyle(color: AskodoxLook.muted)),
          for (final g in _groups)
            Card(
              key: Key('askodoxGroupBuyCard-${g['code']}'),
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${g['name']} · ${g['shop']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('${askodoxGroupStatus('${g['status']}', te)} · ${askodoxWords(te, 'కోడ్', 'Code')} ${g['code']}'),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: askodoxGroupProgress(g), minHeight: 8, borderRadius: BorderRadius.circular(8)),
                  Text('${(g['total'] as num? ?? 0).toStringAsFixed(0)} / ${(g['target'] as num? ?? 0).toStringAsFixed(0)} · '
                      '${g['members']} ${te ? 'మంది' : askodoxWordsFor('people')} · ${askodoxPaise(askodoxPosInt(g['deal_paise']))} ${te ? 'ఒక్కోటి' : askodoxWordsFor('each')}',
                      style: TextStyle(color: AskodoxLook.muted)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton.icon(
                        key: Key('askodoxGroupBuyShare-${g['code']}'),
                        onPressed: () => askodoxShareText('${g[te ? 'share_te' : 'share_en']}'),
                        icon: const Icon(Icons.share_rounded),
                        label: Text(askodoxWords(te, 'పంపు', 'Share'))),
                    if ('${g['my_deal_id'] ?? ''}'.isNotEmpty)
                      FilledButton(
                          key: Key('askodoxGroupBuyOrder-${g['code']}'),
                          onPressed: () => context.push('/order-desk?code=${Uri.encodeComponent('ASKODOX-ORDER:${g['business_id']}')}'),
                          child: Text(askodoxWords(te, 'ఆర్డర్ చేయి', 'Order now'))),
                  ]),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
