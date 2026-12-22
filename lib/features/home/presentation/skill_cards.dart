import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../business/presentation/biz_hub.dart' show askodoxBizAllowed;
import '../../fast_bill/fast_bill_desk.dart';
import '../../fast_bill/fast_bill_logic.dart';
import '../../fast_bill/fast_bill_widgets.dart' show AskodoxFastBillCard;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_commands.dart' show AskodoxPosItemRef;
import '../../steps/domain/step_logic.dart' show askodoxLinePaise, askodoxQtyShort, askodoxWeighable;
import '../../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// Agents instead of pages (design `docs/designs/agents-chat-first/` section 13): a Shop skill opens as a CARD inside
/// the chat -- question, the values ASKODOX filled, అవును / సరిచెయ్యి / కాదు. One entry per card; a key that is not
/// here opens its page as before. The server's `ai_choice.SKILL_CARD_KEYS` must hold exactly these keys.
const askodoxSkillCardKeys = <String>{'shop_new_bill', 'shop_items'};

/// Side-page tiles whose skill opens as a card (page id -> chat key).
const askodoxSkillOfPage = <String, String>{'s.bill': 'shop_new_bill', 's.additem': 'shop_items'};

/// What each card needs on the shop (staff see only the cards their role allows).
const _permOf = {'shop_new_bill': 'sell', 'shop_items': 'products'};

/// A tile tap on the side page asks the chat to open a skill's card (only while `askodoxSkillCardsOn`).
class AskodoxSkillCardRequest {
  const AskodoxSkillCardRequest(this.key, {this.said = ''});
  final String key;
  final String said;
}

final askodoxSkillCardRequestProvider = StateProvider<AskodoxSkillCardRequest?>((ref) => null);

/// One open card in the chat, tied to the shop it opened with.
class AskodoxSkillCardSpec {
  const AskodoxSkillCardSpec({required this.key, required this.business, this.said = ''});
  final String key;
  final AskodoxJson business;
  final String said;
  String get businessId => '${business['id']}';
}

/// The line written above the card in the chat (the card brings the facts).
String askodoxSkillCardLine(String key, {required bool te}) => switch (key) {
      'shop_new_bill' => askodoxWords(te, 'బిల్లు ఇక్కడే వేద్దాం.', "Let's make the bill right here."),
      'shop_items' => askodoxWords(te, 'ఐటమ్స్ ఇక్కడే పెడదాం.', "Let's add the items right here."),
      _ => '',
    };

/// The card for [spec]; a person without the permission gets one honest line.
Widget askodoxSkillCard(AskodoxSkillCardSpec spec, {required bool te, ValueChanged<String>? onDone}) {
  if (!askodoxBizAllowed(_permOf[spec.key], spec.business)) {
    return _Note(askodoxWords(te, 'ఇది చేయడానికి మీ ఓనర్ అనుమతి కావాలి.', "This needs your owner's permission."),
        key: Key('askodoxSkillCardNoPerm-${spec.key}'));
  }
  return switch (spec.key) {
    'shop_new_bill' => AskodoxBillSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_items' => AskodoxItemsSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    _ => const SizedBox.shrink(),
  };
}

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(text, style: const TextStyle(fontSize: 15)),
      );
}

String _rs(int paise) {
  final r = paise / 100;
  return '₹${r == r.truncateToDouble() ? r.toInt() : r.toStringAsFixed(2)}';
}

BoxDecoration get _box => BoxDecoration(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AskodoxLook.line),
    );

// ============================================================================================ bill

/// "ఏం అమ్మారు?": the items said / tapped, the total, అవును = a cash bill held 5 seconds (change / cancel on the green
/// card, the same as the counter page). Anything the card cannot bill by itself (ask-the-price, rates by quantity,
/// serials, offers, UPI QR, బాకీ) goes to the counter page with the words already in it.
class AskodoxBillSkillCard extends ConsumerStatefulWidget {
  const AskodoxBillSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxBillSkillCard> createState() => _BillCardState();
}

enum _Stage { loading, open, billed, closed }

class _BillCardState extends ConsumerState<AskodoxBillSkillCard> {
  _Stage _stage = _Stage.loading;
  List<AskodoxJson> _menu = const [];
  Map<String, AskodoxJson> _full = const {};
  bool _gstShop = false;
  final Map<String, int> _qty = {};
  bool _editing = false;
  String _closedLine = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final menu = [
        for (final m in askodoxPosList((await _repo.deskMenu(widget.businessId))['items']))
          if (m['buy_only'] != true && m['available'] != false) m,
      ];
      Map<String, AskodoxJson> full = const {};
      var gst = false;
      try {
        final items = await _repo.sellableProducts(widget.businessId);
        final combos = await _repo.combos(widget.businessId);
        // A combo offer is worked out by the counter page: such a shop always goes there.
        if (combos.isEmpty) full = {for (final p in items) '${p['id']}': p};
        final biz = await _repo.business(widget.businessId);
        gst = '${biz['registration_type'] ?? 'unregistered'}' != 'unregistered';
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _menu = menu;
        _full = full;
        _gstShop = gst;
        _stage = _Stage.open;
      });
      _hear(widget.said);
    } catch (_) {
      if (mounted) setState(() => _stage = _Stage.open);
    }
  }

  List<AskodoxPosItemRef> get _refs =>
      [for (final m in _menu) AskodoxPosItemRef.fromJson(m, itemNo: askodoxPosInt(m['item_no']))];

  AskodoxJson? _item(String id) => _menu.where((m) => '${m['id']}' == id).firstOrNull;

  String _name(AskodoxJson m) => _te && '${m['name_te'] ?? ''}'.isNotEmpty ? '${m['name_te']}' : '${m['name']}';

  int get _total => _qty.entries.fold(0, (sum, e) {
        final m = _item(e.key);
        return m == null ? sum : sum + askodoxLinePaise(askodoxPosInt(m['price_paise']), e.value);
      });

  /// The card may make this bill itself only when every item has one plain price (the counter page's own rule).
  bool get _plain =>
      _qty.isNotEmpty &&
      _qty.keys.every((id) {
        final m = _item(id);
        final f = _full[id];
        return m != null &&
            f != null &&
            askodoxFastPlainItem(f) &&
            askodoxPosInt(m['price_paise']) > 0 &&
            m['ask_price'] != true &&
            m['offer'] == null &&
            !(_gstShop && m['price_includes_tax'] == false && askodoxPosInt(m['rate_bp']) > 0);
      });

  void _hear(String words) {
    if (words.trim().isEmpty || _menu.isEmpty) return;
    final heard = askodoxHearBill(words, _refs);
    if (!heard.understood) return;
    setState(() {
      for (final l in heard.lines) {
        _qty[l.item.id] = (_qty[l.item.id] ?? 0) + l.qtyMilli;
      }
      for (final r in heard.removed) {
        _qty.remove(r.id);
      }
    });
    // Owner 2026-12-16 (voice speed): a clear cash bill said in one go is made at once; 5 s to change it.
    if (heard.ready && heard.clear && _plain) {
      _cash();
    } else if (heard.pay == 'online' || heard.pay == 'due') {
      _toCounter(heard.pay == 'online' ? 'upi' : 'బాకీ');
    }
  }

  String get _saidLines => [
        for (final e in _qty.entries)
          if (_item(e.key) case final m?)
            '${askodoxQtyShort(e.value)}${askodoxWeighable('${m['unit'] ?? ''}') ? ' kg' : ''} ${_name(m)}',
      ].join(', ');

  void _cash() {
    if (!_plain) {
      _toCounter('cash');
      return;
    }
    final bill = AskodoxFastBill(
      byVoice: widget.said.trim().isNotEmpty,
      summary: _saidLines,
      lines: [
        for (final e in _qty.entries)
          if (e.value > 0 && _item(e.key) != null)
            AskodoxFastLine(
                id: e.key, name: '${_item(e.key)!['name']}', qtyMilli: e.value, pricePaise: askodoxPosInt(_item(e.key)!['price_paise'])),
      ],
    );
    ref.read(askodoxFastBillDeskProvider(widget.businessId)).make(bill);
    setState(() => _stage = _Stage.billed);
    widget.onDone?.call(askodoxWords(_te, 'క్యాష్ బిల్లు: $_saidLines', 'Cash bill: $_saidLines'));
  }

  /// The counter page does what a card cannot (QR, బాకీ, prices by quantity ...), with the same items in it.
  void _toCounter(String pay) {
    final say = [_saidLines, pay].where((s) => s.trim().isNotEmpty).join(' ');
    unawaited(context.push('/pos/${widget.businessId}/sale?say=${Uri.encodeQueryComponent(say)}'));
  }

  void _no() => setState(() {
        _stage = _Stage.closed;
        _closedLine = askodoxWords(_te, 'సరే, ఏమీ మార్చలేదు.', 'Okay, nothing was changed.');
      });

  @override
  Widget build(BuildContext context) {
    final te = _te;
    switch (_stage) {
      case _Stage.loading:
        return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
      case _Stage.closed:
        return _Note(_closedLine, key: const Key('askodoxSkillBillClosed'));
      case _Stage.billed:
        return AskodoxFastBillCard(
          key: const Key('askodoxSkillBillFast'),
          businessId: widget.businessId,
          onChange: (bill) => setState(() {
            _qty
              ..clear()
              ..addAll(bill.qty);
            _editing = true;
            _stage = _Stage.open;
          }),
        );
      case _Stage.open:
        break;
    }
    if (_menu.isEmpty) {
      return _Note(
          askodoxWords(te, 'బిల్లుకి ముందు షాప్ ఐటమ్స్ పెట్టాలి. "ఐటమ్స్ పెట్టు" అని చెప్పండి.',
              'Add your shop items first. Say "add items".'),
          key: const Key('askodoxSkillBillNoItems'));
    }
    final total = _total;
    return Container(
      key: const Key('askodoxSkillBill'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(
          _qty.isEmpty
              ? askodoxWords(te, 'ఏం అమ్మారు? చెప్పండి లేదా కింద నొక్కండి.', 'What was sold? Say it or tap below.')
              : _saidLines,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        if (total > 0) ...[
          const SizedBox(height: 4),
          Text('${askodoxWords(te, 'మొత్తం', 'Total')} ${_rs(total)}',
              key: const Key('askodoxSkillBillTotal'), style: TextStyle(fontSize: 16, color: AskodoxLook.accentInk)),
        ],
        if (_editing || _qty.isEmpty) ...[const SizedBox(height: 10), _editor(te)],
        const SizedBox(height: 12),
        if (_qty.isNotEmpty) ...[
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillBill',
            onYes: _cash,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: _no,
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
                child: TextButton(
                    key: const Key('askodoxSkillBillUpi'),
                    onPressed: () => _toCounter('upi'),
                    child: Text(askodoxWords(te, 'UPI QR తో', 'By UPI QR')))),
            Expanded(
                child: TextButton(
                    key: const Key('askodoxSkillBillDue'),
                    onPressed: () => _toCounter('బాకీ'),
                    child: Text(askodoxWords(te, 'బాకీ', 'On credit')))),
          ]),
        ],
        TextButton(
          key: const Key('askodoxSkillBillBig'),
          onPressed: () => _toCounter(''),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (కౌంటర్ పేజీ)', 'See it big (counter page)')),
        ),
      ]),
    );
  }

  Widget _editor(bool te) {
    final chosen = [for (final e in _qty.entries) if (_item(e.key) != null) e];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final e in chosen)
        Row(key: Key('askodoxSkillBillRow-${e.key}'), children: [
          Expanded(child: Text(_name(_item(e.key)!), style: const TextStyle(fontSize: 15))),
          TextButton(
              key: Key('askodoxSkillBillLess-${e.key}'),
              onPressed: () => setState(() {
                    final left = e.value - 1000;
                    if (left <= 0) {
                      _qty.remove(e.key);
                    } else {
                      _qty[e.key] = left;
                    }
                  }),
              child: const Text('−', style: TextStyle(fontSize: 20))),
          Text(askodoxQtyShort(e.value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          TextButton(
              key: Key('askodoxSkillBillMore-${e.key}'),
              onPressed: () => setState(() => _qty[e.key] = e.value + 1000),
              child: const Text('+', style: TextStyle(fontSize: 20))),
        ]),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final m in _menu.take(12))
          ActionChip(
            key: Key('askodoxSkillBillChip-${m['id']}'),
            label: Text('${_name(m)} ${askodoxPosInt(m['price_paise']) > 0 ? _rs(askodoxPosInt(m['price_paise'])) : ''}'.trim()),
            onPressed: () => setState(() => _qty['${m['id']}'] = (_qty['${m['id']}'] ?? 0) + 1000),
          ),
      ]),
    ]);
  }
}

// ============================================================================================ items

/// "కొత్త ఐటమ్స్ చెప్పండి": the said list read by the shop's menu reader (nothing saved), each row "కొత్త" or "ధర
/// మారుతుంది ₹old → ₹new"; అవును saves them all, సరిచెయ్యి = rates editable in the card, కాదు = nothing saved.
class AskodoxItemsSkillCard extends ConsumerStatefulWidget {
  const AskodoxItemsSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxItemsSkillCard> createState() => _ItemsCardState();
}

class _ItemsCardState extends ConsumerState<AskodoxItemsSkillCard> {
  List<AskodoxJson> _rows = const [];
  final Map<int, TextEditingController> _price = {};
  bool _busy = false;
  bool _editing = false;
  String _line = '';
  bool _done = false;
  final _words = TextEditingController();
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    if (widget.said.trim().isNotEmpty) unawaited(_read(widget.said));
  }

  @override
  void dispose() {
    _words.dispose();
    for (final c in _price.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _read(String words) async {
    if (words.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final out = await _repo.deskMenuParse(widget.businessId, words);
      if (!mounted) return;
      final rows = [for (final m in askodoxPosList(out['items'])) Map<String, Object?>.from(m)];
      for (final c in _price.values) {
        c.dispose();
      }
      _price.clear();
      for (var i = 0; i < rows.length; i++) {
        final p = askodoxPosInt(rows[i]['price_paise']);
        _price[i] = TextEditingController(text: p > 0 ? '${p ~/ 100}' : '');
      }
      setState(() {
        _rows = rows;
        _busy = false;
        _editing = rows.any((r) => askodoxPosInt(r['price_paise']) <= 0); // a missing rate is asked in the card
        if (rows.isEmpty) {
          _line = askodoxWords(_te, 'ఐటమ్స్ అర్థం కాలేదు. ఉదా: "టీ 15, కాఫీ 20".', 'Could not read the items. Example: "tea 15, coffee 20".');
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  int _rateOf(int i) => ((num.tryParse(_price[i]?.text.trim() ?? '') ?? 0) * 100).round();

  Future<void> _save() async {
    final items = <AskodoxJson>[];
    for (var i = 0; i < _rows.length; i++) {
      final rate = _rateOf(i);
      if (rate <= 0) {
        setState(() {
          _editing = true;
          _line = askodoxWords(_te, '"${_rows[i]['name']}" రేటు చెప్పండి.', 'Tell the rate of "${_rows[i]['name']}".');
        });
        return;
      }
      items.add({..._rows[i], 'price_paise': rate});
    }
    setState(() => _busy = true);
    try {
      await _repo.deskMenuImport(widget.businessId, items);
      if (!mounted) return;
      final said = askodoxWords(_te, '${items.length} ఐటమ్స్ పెట్టాను.', 'Added ${items.length} items.');
      setState(() {
        _busy = false;
        _done = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_done) return _Note(_line, key: const Key('askodoxSkillItemsDone'));
    return Container(
      key: const Key('askodoxSkillItems'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (_rows.isEmpty) ...[
          Text(askodoxWords(te, 'కొత్త ఐటమ్స్, రేట్లు చెప్పండి. ఉదా: "టీ 15, కాఫీ 20".', 'Say the items and rates. Example: "tea 15, coffee 20".'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxSkillItemsWords'),
            controller: _words,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(hintText: askodoxWords(te, 'టీ 15, కాఫీ 20', 'tea 15, coffee 20')),
            onSubmitted: (w) => unawaited(_read(w)),
          ),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('askodoxSkillItemsRead'),
              onPressed: _busy ? null : () => unawaited(_read(_words.text)),
              child: Text(askodoxWords(te, 'చూపించు', 'Show'))),
        ] else ...[
          for (var i = 0; i < _rows.length; i++) _row(i, te),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillItems',
            busy: _busy,
            onYes: () => unawaited(_save()),
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _done = true;
              _line = askodoxWords(te, 'సరే, ఏమీ పెట్టలేదు.', 'Okay, nothing was added.');
            }),
          ),
        ],
        if (_busy && _rows.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillItemsLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillItemsBig'),
          onPressed: () => unawaited(context.push('/desk/${widget.businessId}/menu')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (ఐటమ్స్ పేజీ)', 'See it big (items page)')),
        ),
      ]),
    );
  }

  Widget _row(int i, bool te) {
    final r = _rows[i];
    final old = askodoxPosInt(r['old_price_paise']);
    final exists = r['exists'] == true;
    final rate = _rateOf(i);
    final tag = !exists
        ? askodoxWords(te, 'కొత్త', 'New')
        : (rate > 0 && rate != old
            ? '${askodoxWords(te, 'ధర మారుతుంది', 'Price changes')} ${_rs(old)} → ${_rs(rate)}'
            : askodoxWords(te, 'ఉన్నదే', 'Already there'));
    return Padding(
      key: Key('askodoxSkillItemsRow-$i'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(tag, style: TextStyle(fontSize: 13, color: exists ? AskodoxLook.accentInk : AskodoxLook.muted)),
          ]),
        ),
        SizedBox(
          width: 90,
          child: _editing
              ? TextField(
                  key: Key('askodoxSkillItemsPrice-$i'),
                  controller: _price[i],
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(prefixText: '₹'),
                  onChanged: (_) => setState(() {}),
                )
              : Text(rate > 0 ? _rs(rate) : '₹ ?', textAlign: TextAlign.end, style: const TextStyle(fontSize: 16)),
        ),
      ]),
    );
  }
}
