import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_repository.dart';
import '../domain/pos_commands.dart';
import '../domain/pos_money.dart';
import '../domain/pos_pricing.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// One line the cashier approved from a spoken / typed order.
class AskodoxPosOrderLine {
  const AskodoxPosOrderLine({required this.product, required this.qtyMilli, this.pricePaise});
  final AskodoxJson product;
  final int qtyMilli;

  /// Only when the speaker named a price ("at 240"): a price change the server still checks.
  final int? pricePaise;
}

class AskodoxPosOrderResult {
  const AskodoxPosOrderResult(this.lines, {required this.pay});
  final List<AskodoxPosOrderLine> lines;
  final bool pay;
}

/// Reviews every item of a spoken order before anything enters the bill:
/// each line with its rate (rate by quantity applied), what was not found,
/// the total, "Read aloud", then Add or Add & pay. Nothing is added silently.
class AskodoxPosOrderReviewSheet extends StatefulWidget {
  const AskodoxPosOrderReviewSheet({
    super.key,
    required this.order,
    required this.products,
    required this.customerPrices,
    this.speak,
    this.meaning,
    this.learn,
  });

  final List<({String phrase, AskodoxPosCommand command})> order;
  final List<AskodoxJson> products;
  final Map<String, int> customerPrices;

  /// Says the read-back (the guide's voice: Sarvam, else device TTS); null = no voice.
  final Future<void> Function(String text, String language)? speak;

  /// Owner 2026-12-20 ("2 ఛాయ్" = Tea): said words -> item ids of this shop (its AI, own menu only); null = none.
  final Future<Map<String, List<String>>> Function(List<String> said)? meaning;

  /// The person picked an item for words the shop did not know: the shop learns its own way of saying it.
  final void Function(String said, AskodoxPosItemRef item)? learn;

  @override
  State<AskodoxPosOrderReviewSheet> createState() => _AskodoxPosOrderReviewSheetState();
}

class _Row {
  _Row(this.phrase, this.command);
  final String phrase;
  AskodoxPosCommand command;
  bool include = true;
}

class _AskodoxPosOrderReviewSheetState extends State<AskodoxPosOrderReviewSheet> {
  late final List<_Row> _rows = [for (final o in widget.order) _Row(o.phrase, o.command)];

  @override
  void initState() {
    super.initState();
    _askMeaning();
  }

  /// Rows nothing on the phone fits ("2 ఛాయ్"): the shop's AI says which item it is, offered as "ఇదేనా?".
  Future<void> _askMeaning() async {
    final rows = [
      for (final r in _rows)
        if (r.command.item == null && r.command.candidates.isEmpty && r.command.query.trim().isNotEmpty) r,
    ];
    if (rows.isEmpty || widget.meaning == null) return;
    Map<String, List<String>> found = const {};
    try {
      found = await widget.meaning!([for (final r in rows) r.command.query.trim()]);
    } catch (_) {}
    if (!mounted) return;
    final byId = {for (final r in _refs) r.id: r};
    setState(() {
      for (final r in rows) {
        final ids = found[r.command.query.trim()] ?? const <String>[];
        final cands = [for (final id in ids) if (byId.containsKey(id)) byId[id]!];
        if (cands.isNotEmpty) {
          r.command = AskodoxPosCommand(AskodoxPosCommandKind.add, query: r.command.query, candidates: cands);
        }
      }
    });
  }

  List<AskodoxPosItemRef> get _refs => [
        for (final p in widget.products)
          AskodoxPosItemRef.fromJson(p, itemNo: askodoxPosInt(p['item_no'])),
      ];

  AskodoxJson? _product(String id) => widget.products.where((p) => '${p['id']}' == id).firstOrNull;

  int _rate(AskodoxJson product, int qty, int? spoken) =>
      spoken ??
      widget.customerPrices['${product['id']}'] ??
      askodoxTierPrice(product, qty) ??
      askodoxPosInt(product['price_paise']);

  bool _ready(_Row r) => r.command.kind == AskodoxPosCommandKind.add && r.command.item != null && r.command.qtyMilli != null;

  String? _problem(_Row r, bool te) {
    final c = r.command;
    if (c.needsChoice) {
      return c.candidates.length == 1 ? (askodoxWords(te, 'ఇదేనా? నొక్కండి', 'This one? Tap it')) : (askodoxWords(te, 'ఏది? ఎంచుకోండి', 'Which one? Pick'));
    }
    if (c.kind != AskodoxPosCommandKind.add || c.item == null) return askodoxWords(te, 'ఏ సరుకో పక్కన జాబితాలో ఎంచుకోండి', 'Pick the item from the list');
    final p = _product(c.item!.id);
    final min = p == null ? null : askodoxMinQty(p);
    if (min != null && (c.qtyMilli ?? 0) < min) {
      return te ? 'కనీసం ${askodoxQty(min, c.item!.unit)}' : askodoxFill('Least is {0}', [askodoxQty(min, c.item!.unit)]);
    }
    return null;
  }

  int get _total {
    var sum = 0;
    for (final r in _rows) {
      if (!r.include || !_ready(r) || _problem(r, false) != null) continue;
      final p = _product(r.command.item!.id);
      if (p == null) continue;
      sum += askodoxRoundDiv(r.command.qtyMilli! * _rate(p, r.command.qtyMilli!, r.command.pricePaise), 1000);
    }
    return sum;
  }

  /// The cashier's own choice wins: the phrase gives only the quantity (a Telugu phrase for an English-named item
  /// used to stay "Item not found" even after picking it from the list).
  void _pick(_Row r, AskodoxPosItemRef item) {
    final said = r.command.query.trim();
    if (r.command.item == null && askodoxIsNewName(said, _refs)) widget.learn?.call(said, item);
    final again = askodoxParsePosCommand(r.phrase, [item], pick: item);
    setState(() => r.command = again.item != null ? again : AskodoxPosCommand(AskodoxPosCommandKind.unknown, query: r.phrase));
  }

  String _speech(bool te) {
    final parts = <String>[];
    for (final r in _rows) {
      if (!r.include || !_ready(r) || _problem(r, te) != null) continue;
      final item = r.command.item!;
      parts.add('${askodoxQty(r.command.qtyMilli!, item.unit)} ${te && item.nameTe.isNotEmpty ? item.nameTe : item.name}');
    }
    final total = askodoxPaise(_total).replaceAll('₹', '');
    return te ? '${parts.join(', ')}. మొత్తం $total రూపాయలు. సరేనా?' : askodoxFill('{0}. Total {1} rupees. Shall I add these?', [parts.join(', '), total]);
  }

  Future<void> _readAloud(bool te) async {
    try {
      await widget.speak?.call(_speech(te), te ? 'te' : 'en');
    } catch (_) {
      // No voice on this device: the list on screen is the read-back.
    }
  }

  void _finish(bool pay) {
    final lines = <AskodoxPosOrderLine>[];
    for (final r in _rows) {
      if (!r.include || !_ready(r) || _problem(r, false) != null) continue;
      final p = _product(r.command.item!.id);
      if (p != null) lines.add(AskodoxPosOrderLine(product: p, qtyMilli: r.command.qtyMilli!, pricePaise: r.command.pricePaise));
    }
    Navigator.pop(context, AskodoxPosOrderResult(lines, pay: pay));
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final good = _rows.where((r) => r.include && _ready(r) && _problem(r, te) == null).length;
    return SafeArea(
      child: Padding(
        key: const Key('askodoxPosMultiReview'),
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
            child: Row(children: [
              Expanded(
                child: Text(askodoxWords(te, 'ఈ సరుకులు బిల్లులో వేయాలా?', 'Add these to the bill?'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              IconButton(
                key: const Key('askodoxPosMultiRead'),
                tooltip: askodoxWords(te, 'చదివి వినిపించు', 'Read aloud'),
                onPressed: () => _readAloud(te),
                icon: const Icon(Icons.volume_up_outlined),
              ),
            ]),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (var i = 0; i < _rows.length; i++) _line(i, te),
            ]),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(children: [
              Expanded(
                child: Text('${askodoxWords(te, 'మొత్తం (పన్ను ముందు)', 'Total (before tax)')} ${askodoxPaise(_total)}',
                    key: const Key('askodoxPosMultiTotal'), style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              OutlinedButton(
                key: const Key('askodoxPosMultiAdd'),
                onPressed: good == 0 ? null : () => _finish(false),
                child: Text(askodoxWords(te, 'జోడించు', 'Add')),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('askodoxPosMultiPay'),
                onPressed: good == 0 ? null : () => _finish(true),
                child: Text(askodoxWords(te, 'జోడించి బిల్లు', 'Add & pay')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _line(int i, bool te) {
    final r = _rows[i];
    final problem = _problem(r, te);
    final c = r.command;
    if (c.needsChoice) {
      return ListTile(
        key: ValueKey('askodoxPosMultiLine-$i'),
        dense: true,
        leading: Icon(Icons.help_outline, color: AskodoxLook.adapt(const Color(0xFFC15315))),
        title: Text('"${r.phrase}" — $problem'),
        trailing: PopupMenuButton<AskodoxPosItemRef>(
          key: ValueKey('askodoxPosMultiChoose-$i'),
          tooltip: askodoxWords(te, 'సరుకు ఎంచుకోండి', 'Choose the item'),
          onSelected: (item) => _pick(r, item),
          itemBuilder: (_) => [
            for (final ref in _refs) PopupMenuItem(value: ref, child: Text(te && ref.nameTe.isNotEmpty ? ref.nameTe : ref.name)),
          ],
          icon: const Icon(Icons.list),
        ),
        subtitle: Wrap(spacing: 6, children: [
          for (final cand in c.candidates)
            ActionChip(
              key: ValueKey('askodoxPosMultiPick-$i-${cand.id}'),
              label: Text(te && cand.nameTe.isNotEmpty ? cand.nameTe : cand.name),
              onPressed: () => _pick(r, cand),
            ),
        ]),
      );
    }
    if (problem != null) {
      return ListTile(
        key: ValueKey('askodoxPosMultiLine-$i'),
        dense: true,
        leading: Icon(Icons.error_outline, color: AskodoxLook.adapt(const Color(0xFFCF2C17))),
        title: Text('"${r.phrase}"'),
        subtitle: Text(problem, style: TextStyle(color: AskodoxLook.adapt(const Color(0xFFCF2C17)))),
        trailing: c.item == null
            ? PopupMenuButton<AskodoxPosItemRef>(
                key: ValueKey('askodoxPosMultiChoose-$i'),
                tooltip: askodoxWords(te, 'సరుకు ఎంచుకోండి', 'Choose the item'),
                onSelected: (item) => _pick(r, item),
                itemBuilder: (_) => [
                  for (final ref in _refs) PopupMenuItem(value: ref, child: Text(te && ref.nameTe.isNotEmpty ? ref.nameTe : ref.name)),
                ],
                icon: const Icon(Icons.list),
              )
            : null,
      );
    }
    final p = _product(c.item!.id)!;
    final rate = _rate(p, c.qtyMilli!, c.pricePaise);
    final amount = askodoxRoundDiv(c.qtyMilli! * rate, 1000);
    final tier = c.pricePaise == null && widget.customerPrices['${p['id']}'] == null && askodoxTierPrice(p, c.qtyMilli!) != null;
    return CheckboxListTile(
      key: ValueKey('askodoxPosMultiLine-$i'),
      dense: true,
      value: r.include,
      onChanged: (v) => setState(() => r.include = v ?? false),
      title: Text('${askodoxQty(c.qtyMilli!, c.item!.unit)} ${te && c.item!.nameTe.isNotEmpty ? c.item!.nameTe : c.item!.name}'),
      subtitle: Text([
        '${askodoxPaise(rate)}/${c.item!.unit}',
        if (tier) (askodoxWords(te, '· పరిమాణం ధర', '· quantity rate')),
        if (c.pricePaise != null) (askodoxWords(te, '· ధర మార్పు (మేనేజర్)', '· price change (manager)')),
      ].join(' ')),
      secondary: Text(askodoxPaise(amount), style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}
