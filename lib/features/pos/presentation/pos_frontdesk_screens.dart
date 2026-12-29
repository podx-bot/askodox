import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../shared/widgets/navigator_section.dart' show AskodoxNavSection;
import '../../shops/presentation/my_business_screens.dart' show askodoxBoxMic;
import '../data/pos_repository.dart';
import '../domain/order_steps.dart';
import 'pos_common.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';

/// Front desk, customer side (owner 2026-11-15): the table requests panel and the menu marks. The customer's menu and
/// order page is the 3-step `/order-desk` (its old page here was removed 2026-12-11, stage 2 of tester advice 25).

/// The picture for a table request (water, gravy, onions, plate, tissue, bill, waiter; a shop's own = plus).
IconData askodoxTableAskIcon(String key) => switch (key) {
      'water' => Icons.water_drop_outlined,
      'extra_gravy' || 'gravy' => Icons.ramen_dining_outlined,
      'onions' || 'onion' => Icons.spa_outlined,
      'extra_plate' || 'plate' => Icons.restaurant_outlined,
      'tissue' => Icons.clean_hands_outlined,
      'bill' => Icons.receipt_long,
      'call' => Icons.front_hand_outlined,
      _ => Icons.add_circle_outline,
    };

/// The veg / non-veg / egg mark printed on Indian menus: a square with a dot (green / red / brown).
Widget askodoxFoodDot(String type) {
  final color = type == 'veg' ? AskodoxLook.adapt(const Color(0xFF2B8251)) : (type == 'egg' ? AskodoxLook.adapt(const Color(0xFFC15315)) : AskodoxLook.adapt(const Color(0xFFCF2C17)));
  return Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(3)),
    alignment: Alignment.center,
    child: Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
  );
}

/// "Need something?" on a running dine-in order: tap water / extra gravy / onions / bring the bill / call the waiter
/// (the shop chooses the list), or say it in words. The waiter gets it with the table's name.
class AskodoxTableRequestsPanel extends ConsumerStatefulWidget {
  const AskodoxTableRequestsPanel({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<AskodoxTableRequestsPanel> createState() => _AskodoxTableRequestsPanelState();
}

class _AskodoxTableRequestsPanelState extends ConsumerState<AskodoxTableRequestsPanel> {
  AskodoxJson? _data;
  final _say = TextEditingController();
  bool _busy = false;
  AskodoxWhileInFront? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = AskodoxWhileInFront(const Duration(seconds: 10), _load, page: this)..start();
  }

  @override
  void dispose() {
    _timer?.stop();
    _say.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).deskMyRequests(widget.orderId);
      if (mounted) setState(() => _data = d);
    } catch (_) {}
  }

  Future<void> _ask({List<String> kinds = const [], String text = ''}) async {
    if (_busy) return;
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).deskAsk(widget.orderId, kinds: kinds, text: text);
      if (!mounted) return;
      _say.clear();
      final asked = askodoxPosList(out['asked']);
      askodoxPosSnack(
          context,
          asked.isEmpty
              ? (askodoxWords(te, 'ఇప్పటికే చెప్పారు, వెయిటర్ వస్తున్నారు.', 'Already asked, the waiter is coming.'))
              : (askodoxWords(te, 'వెయిటర్‌కి చెప్పాం ✓', 'Told the waiter ✓')));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final d = _data;
    if (d == null || d['can_ask'] != true) return const SizedBox.shrink();
    final waiting = askodoxPosList(d['requests']).where((r) => r['status'] == 'open').toList();
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'ఏమైనా కావాలా?', 'Need something?'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          // Owner 2026-11-17: big coloured buttons (3 in a row), one tap = the waiter's phone rings and says it.
          LayoutBuilder(builder: (context, box) {
            final w = (box.maxWidth - 16) / 3;
            final quick = askodoxPosList(d['quick']);
            return Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (i, q) in quick.indexed)
                SizedBox(
                  width: w,
                  child: Material(
                    color: AskodoxNavSection.palette[i % AskodoxNavSection.palette.length].$1,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      key: Key('askodoxTableAsk-${q['key']}'),
                      borderRadius: BorderRadius.circular(14),
                      onTap: _busy ? null : () => _ask(kinds: ['${q['key']}']),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 80),
                        padding: const EdgeInsets.all(6),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(askodoxTableAskIcon('${q['key']}'),
                              size: 26, color: AskodoxNavSection.palette[i % AskodoxNavSection.palette.length].$2),
                          const SizedBox(height: 4),
                          Text(te ? '${q['te']}' : '${q['en']}',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]);
          }),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxTableSay'),
            controller: _say,
            textInputAction: TextInputAction.send,
            onSubmitted: (t) => _ask(text: t),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              labelText: askodoxWords(te, 'చెప్పండి: "ఆనియన్స్, నీళ్లు"', 'Say it: "onions and water"'),
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                askodoxBoxMic(context, _say, changed: () => unawaited(_ask(text: _say.text))),
                IconButton(tooltip: askodoxIconTip(Icons.send), icon: const Icon(Icons.send), onPressed: () => _ask(text: _say.text)),
              ]),
            ),
          ),
          if (askodoxPosList(d['requests']).isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'మీరు అడిగినవి', 'What you asked for'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
            Column(key: waiting.isEmpty ? null : const Key('askodoxTableWaiting'), children: [
              for (final r in askodoxPosList(d['requests']).take(6))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Icon(askodoxTableAskIcon('${r['kind']}'), size: 18, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${r['text']}'.isNotEmpty ? '${r['text']}' : '${r['label']}')),
                    Text(
                        switch ('${r['status']}') {
                          'done' => '${'${r['done_by_name'] ?? ''}'.isNotEmpty ? '${r['done_by_name']} ' : ''}${askodoxWords(te, 'తెచ్చారు ✓', 'brought it ✓')}',
                          'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
                          _ => '${askodoxWords(te, 'పంపాం', 'Sent')} · ${askodoxClockWords(r['created_at'], te)}',
                        },
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: r['status'] == 'done' ? AskodoxLook.adapt(const Color(0xFF2B8251)) : AskodoxLook.adapt(const Color(0xFFC15315)))),
                  ]),
                ),
            ]),
          ],
        ]),
      ),
    );
  }
}
