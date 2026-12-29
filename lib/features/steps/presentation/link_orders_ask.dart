import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/order_steps.dart' show askodoxClockWords;
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart' show AskodoxYesNoStop;
import 'step_kit.dart';

/// "Are these real?" on the live orders page (full audit 2026-12-28): many orders of new numbers from the shop's web link wait
/// and nobody took them. Yes = they stay, change = tick the wrong ones, no = all of them are turned down after one more yes.
/// [ask] = `link_ask` of the orders list; the server only ever turns down the ones named here.
class AskodoxLinkOrdersAsk extends ConsumerStatefulWidget {
  const AskodoxLinkOrdersAsk({super.key, required this.businessId, required this.ask, required this.te, required this.onChanged});
  final String businessId;
  final AskodoxJson ask;
  final bool te;
  final VoidCallback onChanged;

  @override
  ConsumerState<AskodoxLinkOrdersAsk> createState() => _LinkOrdersAskState();
}

class _LinkOrdersAskState extends ConsumerState<AskodoxLinkOrdersAsk> {
  final _wrong = <String>{};
  bool _choosing = false, _busy = false;

  /// The orders on the card when "no" was tapped: one that comes while the last question stands there was never meant.
  List<String>? _meant;

  List<AskodoxJson> get _orders => askodoxPosList(widget.ask['orders']);

  /// Only orders still on the card: one that was taken in the meantime is not sent.
  List<String> get _ids => [for (final o in _orders) '${o['id']}'];

  Future<void> _answer({required List<String> refuse, required List<String> keep}) async {
    if (_busy) return;
    final te = widget.te;
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).deskLinkOrders(widget.businessId, refuse: refuse, keep: keep);
      if (!mounted) return;
      final gone = askodoxPosInt(out['refused']), left = askodoxPosInt(out['left']);
      askodoxPosSnack(
          context,
          [
            if (refuse.isEmpty) askodoxWords(te, 'సరే, ఇవి ఉంటాయి.', 'Ok, these stay.'),
            if (gone == 1) askodoxWords(te, 'ఒక ఆర్డర్ వద్దని చెప్పాం.', 'One order was turned down.'),
            if (gone > 1) te ? '$gone ఆర్డర్లు వద్దని చెప్పాం.' : askodoxFill('{0} orders were turned down.', [gone]),
            if (left > 0) te ? '$left అప్పటికే మారాయి, అవి అలాగే ఉన్నాయి.' : askodoxFill('{0} had changed already and stay as they are.', [left]),
          ].join(' '));
      setState(() {
        _choosing = false;
        _meant = null;
        _wrong.clear();
      });
      widget.onChanged();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      widget.onChanged(); // some may have been turned down: the page shows what is true now
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose() => setState(() {
        _choosing = !_choosing;
        _meant = null;
        _wrong.clear();
      });

  @override
  Widget build(BuildContext context) {
    final te = widget.te, ids = _ids, n = ids.length;
    if (n == 0) return const SizedBox.shrink();
    final sure = _meant == null ? const <String>[] : [for (final id in _meant!) if (ids.contains(id)) id];
    final wrong = [for (final id in ids) if (_wrong.contains(id)) id];
    final bold = TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: askodoxStepInk);
    final small = TextStyle(fontSize: 14, color: askodoxStepMuted);
    return AskodoxStepCard(
      key: const Key('askodoxLinkOrdersAsk'),
      strong: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(te ? 'మీ షాప్ లింక్ నుండి వచ్చిన $n ఆర్డర్లు ఆగి ఉన్నాయి. ఇవి నిజమైనవేనా?' : askodoxFill('{0} orders from your shop link are waiting. Are they real?', [n]), style: bold),
        const SizedBox(height: 4),
        Text(askodoxWords(te, 'అన్నీ కొత్త నంబర్లు. ఇంతకు ముందు మీ దగ్గర కొనలేదు.', 'All are new numbers. They have not bought from you before.'), style: small),
        const SizedBox(height: 10),
        if (sure.isNotEmpty) ...[
          Text(te ? 'ఈ ${sure.length} ఆర్డర్లు వద్దని చెప్పాలా? ఆర్డర్ చేసినవాళ్లకు "షాప్ ఒప్పుకోలేదు" అని కనిపిస్తుంది.' : askodoxFill('Turn down these {0} orders? The people who ordered will see that the shop did not take them.', [sure.length]),
              style: bold),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
              keyPrefix: 'askodoxLinkOrdersSure',
              busy: _busy,
              onYes: () => _answer(refuse: sure, keep: const []),
              onEdit: _choose,
              onNo: () => setState(() => _meant = null)),
        ] else
          AskodoxYesNoStop(
              keyPrefix: 'askodoxLinkOrders',
              busy: _busy,
              editing: _choosing,
              onYes: () => _answer(refuse: const [], keep: ids),
              onEdit: _choose,
              onNo: () => setState(() {
                    _meant = ids;
                    _choosing = false;
                  })),
        if (_choosing) ...[
          const SizedBox(height: 10),
          Text(askodoxWords(te, 'నిజం కాని వాటిని నొక్కండి. మిగిలినవి ఉంటాయి.', 'Tap the ones that are not real. The others stay.'), style: small),
          for (final o in _orders)
            CheckboxListTile(
              key: ValueKey('askodoxLinkOrdersPick-${o['id']}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${o['name'] ?? ''} · ${o['phone'] ?? ''}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              subtitle: Text('${askodoxStepPaise(askodoxPosInt(o['total_paise']))} · ${askodoxClockWords(o['at'], te)}', style: small),
              value: _wrong.contains('${o['id']}'),
              onChanged: _busy ? null : (on) => setState(() => on == true ? _wrong.add('${o['id']}') : _wrong.remove('${o['id']}')),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('askodoxLinkOrdersPicked'),
            style: FilledButton.styleFrom(backgroundColor: askodoxStepBad, foregroundColor: AskodoxLook.inkOn(askodoxStepBad), minimumSize: const Size.fromHeight(52)),
            onPressed: _busy || wrong.isEmpty ? null : () => _answer(refuse: wrong, keep: [for (final id in ids) if (!wrong.contains(id)) id]),
            child: Text(wrong.isEmpty
                ? askodoxWords(te, 'నిజం కాని వాటిని నొక్కండి', 'Tap the ones that are not real')
                : (te ? 'నొక్కిన ${wrong.length} వద్దని చెప్పు' : askodoxFill('Turn down the {0} I tapped', [wrong.length]))),
          ),
        ],
      ]),
    );
  }
}
