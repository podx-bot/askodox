import '../../../config/theme/askodox_look.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/media_picker.dart';
import '../../../shared/widgets/qr_poster.dart';
import '../../fast_bill/bill_pad_logic.dart';
import '../../fast_bill/fast_bill_desk.dart';
import '../../fast_bill/fast_bill_logic.dart';
import '../../fast_bill/fast_bill_widgets.dart';
import '../../fast_bill/money_said.dart';
import '../../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../../pos/data/pos_invoice_pdf.dart' show askodoxShareInvoicePdf;
import '../../pos/data/pos_repository.dart';
import '../../shop_plans/shop_plan_data.dart';
import '../../shop_plans/shop_plan_limit.dart';
import '../../pos/domain/pos_commands.dart';
import '../../pos/domain/pos_item_icons.dart';
import '../../pos/presentation/ask_price_sheet.dart';
import '../../pos/presentation/paper_bill.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_dues_screen.dart' show askodoxDueDateChoices, askodoxIsoDay;
import '../../pos/presentation/pos_sale_screen.dart' show askodoxPrintInvoice;
import '../domain/step_logic.dart';
import '../../history/calm_words.dart';
import 'money_faces.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// `/me/business/:id/bill` (owner 2026-11-22, "3 steps"): ① what did they take? (item tiles: tap = 1, tap again =
/// more, hold = type the weight; a shop with no items types the amount) ② how did they pay? (cash / online / due,
/// three big cards) ③ ✓ with WhatsApp / print. The mic takes "12 number 2, UPI": the items appear on the tiles and the
/// way of paying is pre-selected -- the cashier still sees and taps it (nothing is billed silently).
/// Owner 2026-12-11 (tester advice 25, no old page): GST for a registered shop (typed lines take the shop's own rate,
/// items their own), the UPI app / card the money came on, a payment sound of this amount ("₹X came -- this one?"
/// yes / no), PDF and the paper bill on ③, and "Change this bill" (same day: a new bill, the old one cancelled, after
/// a yes / no / stop with both totals).
/// Owner 2026-12-16 (one-word bill, docs/designs/fast-bill): hold the mic, say "one coffee, two tea, cash", let go = the
/// bill is made (5 seconds to change it); or tap the tiles and tap Cash. Anything unclear is asked with one tap.
/// Same day (number pad): the page has its OWN small number pad, the phone's keyboard never comes up for a bill. Coffee, 2,
/// tea, 3 -- or 2, coffee, 3, tea -- or only 55 -- then Cash. "Show" = a photo of the goods fills the tiles.
class AskodoxBillStepsScreen extends ConsumerStatefulWidget {
  const AskodoxBillStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBillStepsScreen> createState() => _AskodoxBillStepsScreenState();
}

class _Extra {
  const _Extra(this.name, this.paise, {this.qtyMilli = 0, this.ratePaise = 0});
  final String name;
  final int paise;

  /// Only calculator rows (quantity x rate) carry these; "Other" lines are a name + one amount.
  final int qtyMilli;
  final int ratePaise;
}

class _CalcRow {
  final name = TextEditingController();
  final qty = TextEditingController();
  final rate = TextEditingController();
  void dispose() {
    name.dispose();
    qty.dispose();
    rate.dispose();
  }
}

const _tileColors = [
  Color(0xFFDEF4E9), Color(0xFFF8ECDA), Color(0xFFEBD9BF), Color(0xFFEBD9BF), Color(0xFFEEE2E0), Color(0xFFDDF5F5),
];

/// The UPI apps / card a bill can be tagged with (the bill history groups by it). Values = server `pay_choice`.
const askodoxBillStepsApps = <(String, String, String)>[
  ('phonepe', 'PhonePe', 'PhonePe'),
  ('gpay', 'Google Pay', 'Google Pay'),
  ('paytm', 'Paytm', 'Paytm'),
  ('other_upi', 'Other UPI', 'ఇతర UPI'),
  ('card', 'Card', 'కార్డ్'),
];

class _AskodoxBillStepsScreenState extends ConsumerState<AskodoxBillStepsScreen> {
  int _step = 1;
  List<AskodoxJson>? _menu;
  Object? _menuError;
  final Map<String, int> _qty = {};
  final List<_Extra> _extras = [];
  String _typed = '';

  /// The item the pad's numbers go to; null = the pad types a count for the next item, or an amount in rupees.
  String? _sel;
  String _padText = '';
  bool _seeing = false;
  final _search = TextEditingController();
  final _tiles = ScrollController();
  String _q = '';
  String? _said;
  bool _busy = false;
  String _txn = askodoxNewTxnId();
  AskodoxJson? _saved;
  String _paidHow = '';
  String _dueOn = '';
  String _shopName = '';
  String _upi = '';
  String _payee = '';
  String _phone = '';
  int _onlinePart = 0;

  /// A GST-registered shop (`registration_type`): typed lines get the shop's own rate (items keep their own).
  bool _gstShop = false;
  int _rateBp = 0;

  /// The UPI app / card the money came on (optional; the bill history groups by it).
  String _app = '';

  /// A payment sound of exactly this bill's amount in the last 15 minutes ("₹X came on PhonePe -- this one?").
  AskodoxJson? _sound;
  final _soundNo = <String>{};

  /// The paper bill of the saved bill (shop name, GST / no GST, items, paid / due box).
  AskodoxJson? _paper;

  /// "Change this bill": the saved bill being changed (same day); the next bill made replaces it.
  AskodoxJson? _reviseFrom;

  /// Words being heard right now (shown as lines while the person speaks).
  AskodoxHeardBill? _live;
  bool _listening = false;

  /// What was heard but not sure: asked on the page, one tap each. [_doubtPay] = the way of paying said with it.
  AskodoxHeardBill? _asked;
  List<AskodoxHeardDoubt> _doubts = const [];
  String? _doubtPay;
  bool _doubtUnsure = false;
  String _dueSaid = '';

  /// Same items, another count, said while the last bill could still be changed: a new customer, or a correction?
  AskodoxFastBill? _again;

  /// What the counter knows of each item (rates by quantity, least quantity, serials): a bill is made by itself only
  /// when these were read and are plain. Null = not read yet / no net.
  Map<String, AskodoxJson>? _full;

  static const _pattern = '/me/business/:id/bill';

  bool get _te => askodoxPosTe(context);

  List<AskodoxJson> get _items => [
        for (final m in _menu ?? const <AskodoxJson>[])
          if (m['available'] != false) m,
      ];

  AskodoxJson? _item(String id) => _items.where((m) => '${m['id']}' == id).firstOrNull;

  /// This sale's price typed for an "ask the price" item (owner 2026-12-04), else the item's own price.
  final _typedPrice = <String, int>{};
  int _priceOf(AskodoxJson m) => _typedPrice['${m['id']}'] ?? askodoxPosInt(m['price_paise']);

  int get _totalPaise {
    var sum = 0;
    for (final e in _qty.entries) {
      final m = _item(e.key);
      if (m != null) sum += askodoxLinePaise(_priceOf(m), e.value);
    }
    for (final x in _extras) {
      sum += x.paise;
    }
    return sum + askodoxKeypadPaise(_typed);
  }

  int get _lineCount => _qty.values.where((q) => q > 0).length + _extras.length + (_typed.isNotEmpty ? 1 : 0);

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.takeQuick(_pattern, _fromBar);
    unawaited(_load());
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseQuick(_pattern, _fromBar);
    _search.dispose();
    _tiles.dispose();
    for (final r in _calcRows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    void show(List<AskodoxJson> rows) {
      if (!mounted) return;
      setState(() {
        _menu = [for (final m in rows) if (m['buy_only'] != true) m]; // a bought item with no selling price is never billed
        _menuError = null;
      });
    }

    try {
      show(await repo.keptMenu(widget.businessId, meanwhile: show)); // the tiles of the last time stand there at once
    } catch (e) {
      // Staff who may bill but not open the menu, or no network: the amount pad still works (as the old page did).
      if (mounted) {
        setState(() {
          _menu = const [];
          _menuError = e;
        });
      }
    }
    unawaited(() async {
      try {
        final items = await repo.keptItems(widget.businessId);
        final combos = await repo.keptCombos(widget.businessId);
        // A combo offer is worked out by the counter bill: here such a shop always taps the way of paying.
        if (mounted) setState(() => _full = combos.isEmpty ? {for (final p in items) '${p['id']}': p} : const {});
      } catch (_) {}
    }());
    unawaited(repo.keptBusiness(widget.businessId).then((biz) {
      if (mounted) setState(() => _gstShop = '${biz['registration_type'] ?? 'unregistered'}' != 'unregistered');
    }, onError: (_) {}));
    unawaited(repo.shopState(widget.businessId).then((shop) {
      if (mounted) setState(() => _shopName = '${shop['name'] ?? ''}');
    }, onError: (_) {}));
    unawaited(repo.myPaymentMethods().then((methods) {
      final upis = [for (final m in methods) if ('${m['upi_id'] ?? ''}'.isNotEmpty) m];
      if (upis.isEmpty || !mounted) return;
      final m = upis.firstWhere((u) => u['is_default'] == true, orElse: () => upis.first);
      setState(() {
        _upi = '${m['upi_id']}';
        _payee = '${m['payee_name'] ?? ''}';
      });
    }, onError: (_) {}));
  }

  String _unitTe(String unit) => switch (unit.toLowerCase()) {
        'kg' => 'kg',
        'pcs' || 'pc' || 'piece' => _te ? 'ఒకటి' : 'each',
        'plate' => _te ? 'ప్లేట్' : 'plate',
        'dozen' => _te ? 'డజను' : 'dozen',
        'l' || 'litre' => _te ? 'లీటర్' : 'litre',
        'pack' => _te ? 'ప్యాకెట్' : 'pack',
        _ => unit,
      };

  String _name(AskodoxJson m) => _te && '${m['name_te'] ?? ''}'.isNotEmpty ? '${m['name_te']}' : '${m['name']}';

  void _tap(AskodoxJson m) {
    HapticFeedback.selectionClick();
    final id = '${m['id']}';
    if (askodoxAsksPrice(m) && !_typedPrice.containsKey(id)) {
      // No fixed price: ask this sale's price once, then the tile adds like any other.
      unawaited(askodoxAskItemPrice(context, _name(m)).then((typed) {
        if (typed == null || !mounted) return;
        setState(() => _typedPrice[id] = typed);
        _tap(m);
      }));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus(); // found by the search box: the keyboard goes, the pad is back
    _started();
    final unit = '${m['unit'] ?? 'pcs'}';
    final first = askodoxPadCountFirst(_typed, unit);
    setState(() {
      if (first != null) {
        // "2", then the item: two of it; the next number is the next item's.
        _qty[id] = first;
        _typed = '';
        _sel = null;
      } else {
        _qty[id] = askodoxBillTapQty(_qty[id] ?? 0, unit);
        _sel = id;
      }
      _padText = '';
      _q = '';
      _search.clear();
      _txn = askodoxNewTxnId();
    });
  }

  String _unitOf(String id) => '${_item(id)?['unit'] ?? 'pcs'}';

  void _setQty(String id, int milli) {
    if (milli > 0) {
      _qty[id] = milli;
    } else {
      _qty.remove(id);
    }
  }

  /// One key of the page's number pad.
  void _padKey(String k) {
    if (k != 'C' && k != 'del') _started();
    final id = _sel;
    setState(() {
      if (id == null || _item(id) == null) {
        _typed = k == 'C' ? '' : askodoxKeypadPress(_typed, k);
      } else if (k == 'del' && _padText.isEmpty) {
        // Counted by taps: one less.
        final left = (_qty[id] ?? 0) - 1000;
        _setQty(id, left);
      } else {
        _padText = askodoxPadPress(_padText, k, _unitOf(id));
        final milli = askodoxPadMilli(_padText, _unitOf(id));
        _setQty(id, milli);
      }
      _txn = askodoxNewTxnId();
    });
  }

  /// "Show": one photo of what the customer is taking -> the tiles are filled, what is not sure is asked, nothing is
  /// billed until a way of paying is tapped.
  Future<void> _show() async {
    if (_busy || _seeing) return;
    final te = _te;
    final picked = await ref.read(askodoxMediaPickerProvider).pick('camera');
    final photos = picked.where((a) => a.isImage).take(1).toList();
    if (!mounted || photos.isEmpty) return;
    if (photos.first.bytes.length > 4400000) {
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో చాలా పెద్దది. ఇంకొకటి తీయండి.', 'The photo is too large. Take another.'));
      return;
    }
    setState(() {
      _busy = true;
      _seeing = true;
    });
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).cameraWorkGoods(widget.businessId, [
        {'data': base64Encode(photos.first.bytes), 'mime': photos.first.mimeType},
      ]);
      if (mounted) _seen(out);
    } on AskodoxPosException catch (e) {
      if (mounted && e.code == 'PLAN_LIMIT') {
        unawaited(askodoxShowPlanLimit(context, widget.businessId, 'photo'));
      } else if (mounted) {
        askodoxPosSnack(context, e.message(te));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _seeing = false;
        });
      }
    }
  }

  void _seen(AskodoxJson out) {
    final te = _te;
    final refs = {for (final r in _refs()) r.id: r};
    String? priceless; // no fixed price: this sale's price is asked like on a tap
    String? ask; // seen, but how much is for the person to say
    final doubts = <AskodoxHeardDoubt>[];
    setState(() {
      for (final m in askodoxPosList(out['items'])) {
        final id = '${m['product_id']}';
        if (!refs.containsKey(id)) continue;
        final n = askodoxPosInt(m['count']);
        if (askodoxAsksPrice(_item(id)!)) {
          priceless = id;
        } else if (n > 0) {
          _qty[id] = n * 1000;
        } else {
          ask ??= id;
        }
      }
      for (final a in askodoxPosList(out['asks'])) {
        final ids = [for (final id in (a['product_ids'] as List? ?? const [])) '$id'].where(refs.containsKey);
        if (ids.isNotEmpty) {
          doubts.add(AskodoxHeardDoubt('${a['name'] ?? ''}', [for (final id in ids) refs[id]!], seen: askodoxPosInt(a['count'])));
        }
      }
      _asked = null;
      _doubts = doubts;
      _doubtPay = null;
      _doubtUnsure = true;
      _typed = '';
      _padText = '';
      _sel = ask;
      _step = 1;
      _txn = askodoxNewTxnId();
    });
    if (priceless != null) _tap(_item(priceless!)!);
    final others = [for (final o in (out['others'] as List? ?? const [])) '$o'].join(', ');
    final name = ask == null ? '' : _name(_item(ask!)!);
    if (out['read'] != true && others.isEmpty) {
      askodoxPosSnack(context, askodoxWords(te, 'ఐటమ్స్ కనిపించలేదు. దగ్గరగా, వెలుతురులో ఇంకోసారి చూపించండి.', 'No items seen. Show them closer, in good light.'));
    } else if (others.isNotEmpty) {
      askodoxPosSnack(context, te ? 'మెనూలో లేవు: $others. "వేరేది" తో చేర్చండి.' : askodoxFill('Not on your menu: {0}. Add with "Other".', [others]));
    } else if (ask != null) {
      askodoxPosSnack(context, te ? '$name ఎంత? కింద నంబర్లు నొక్కండి.' : askodoxFill('How much {0}? Tap the numbers below.', [name]));
    }
  }

  /// "250 g", "1½ kg", "3": an amount of an item as the page says it.
  String _amountOf(AskodoxJson m, int milli) {
    final unit = '${m['unit'] ?? 'pcs'}'.toLowerCase();
    if (!askodoxWeighable(unit)) return askodoxQtyShort(milli);
    final kg = unit == 'kg';
    if (milli < 1000) return '$milli ${kg ? 'g' : 'ml'}';
    return '${askodoxQtyShort(milli)} ${kg ? 'kg' : (_te ? 'లీటర్' : 'litre')}';
  }

  /// Hold a tile: the exact weight / count (quick ¼ ½ ¾ 1 1½ 2), or take it off the bill.
  Future<void> _hold(AskodoxJson m) async {
    final id = '${m['id']}';
    final unit = '${m['unit'] ?? 'pcs'}';
    final weighed = askodoxWeighable(unit);
    var typed = '';
    final quick = weighed ? const [250, 500, 750, 1000, 1500, 2000] : const [1000, 2000, 3000, 4000, 5000, 6000];
    final te = _te;
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setInner) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(te ? '${_name(m)} — ఎంత?' : askodoxFill('{0} — how much?', [_name(m)]),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in quick)
              ActionChip(
                key: Key('askodoxBillQty-$q'),
                label: Text('${askodoxQtyShort(q)} ${_unitTe(unit)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () => Navigator.of(sheet).pop(q),
              ),
          ]),
          const SizedBox(height: 10),
          Text(typed.isEmpty ? ' ' : _amountOf(m, askodoxPadMilli(typed, unit)),
              key: const Key('askodoxBillQtyBox'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          const SizedBox(height: 6),
          AskodoxBillPad(dot: askodoxPadDot(unit), onKey: (k) => setInner(() => typed = askodoxPadPress(typed, k, unit))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('askodoxBillQtyRemove'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), foregroundColor: askodoxStepBad),
                onPressed: () => Navigator.of(sheet).pop(0),
                child: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const Key('askodoxBillQtyOk'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () => Navigator.of(sheet).pop(typed.isEmpty ? null : askodoxPadMilli(typed, unit)),
                child: Text(askodoxWords(te, 'సరే', 'OK')),
              ),
            ),
          ]),
        ]),
      )),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked <= 0) {
        _qty.remove(id);
      } else {
        _qty[id] = picked;
      }
      _sel = picked > 0 ? id : null;
      _padText = '';
      _txn = askodoxNewTxnId();
    });
  }

  /// "Something else": a name + an amount for a thing not on the menu.
  Future<void> _other() async {
    final te = _te;
    final name = TextEditingController();
    var typed = '';
    final out = await showModalBottomSheet<_Extra>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              key: const Key('askodoxBillOtherName'),
              controller: name,
              maxLength: 60,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఏం ఇచ్చారు?', 'What was it?')),
            ),
            AskodoxStepAmountPad(value: typed, onChanged: (v) => setInner(() => typed = v), label: askodoxWords(te, 'ఎంత?', 'How much?')),
            const SizedBox(height: 10),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxBillOtherOk'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () {
                  final paise = askodoxKeypadPaise(typed);
                  if (paise <= 0 || name.text.trim().isEmpty) return;
                  Navigator.of(sheet).pop(_Extra(name.text.trim(), paise));
                },
                child: Text(askodoxWords(te, 'చేర్చు', 'Add'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    );
    if (out == null || !mounted) return;
    setState(() {
      _extras.add(out);
      _txn = askodoxNewTxnId();
    });
  }

  List<AskodoxPosItemRef> _refs() => [
        for (final m in _items) AskodoxPosItemRef.fromJson(m, itemNo: askodoxPosInt(m['item_no'])),
      ];

  /// Owner 2026-12-20 ("2 ఛాయ్" = Tea): a part the phone could not place is asked of the shop's AI (its own menu only);
  /// no answer = the shop's items to pick. Never "not understood" alone.
  Future<void> _askMeaning() async {
    final asks = [for (final d in _doubts) if (d.ask && d.candidates.isEmpty) d.phrase];
    if (asks.isEmpty) return;
    final refs = {for (final r in _refs()) r.id: r};
    final found = <String, List<AskodoxPosItemRef>>{};
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).itemNameMeaning(widget.businessId, asks.take(6).toList());
      for (final row in askodoxPosList(out['phrases'])) {
        found['${row['said']}'] = [
          for (final id in (row['ids'] as List? ?? const [])) if (refs.containsKey('$id')) refs['$id']!,
        ];
      }
    } catch (_) {}
    if (!mounted) return;
    final list = _shopList();
    setState(() {
      _doubts = [
        for (final d in _doubts)
          if (d.ask && d.candidates.isEmpty)
            (found[d.phrase]?.isNotEmpty ?? false)
                ? AskodoxHeardDoubt(d.phrase, found[d.phrase]!)
                : AskodoxHeardDoubt(d.phrase, list, ask: true)
          else
            d,
      ];
    });
  }

  /// The shop's items to pick from when nothing fits: the ones on this bill's tiles first, then the menu order.
  List<AskodoxPosItemRef> _shopList() => _refs().take(8).toList();

  /// "సరిచెయ్యి" on the card: the shop's items to pick instead of the offered one.
  bool _pickAll = false;

  /// The person picked [item] for [phrase] the phone did not know: the shop learns it (instant on this phone).
  void _learn(String phrase, AskodoxPosItemRef item) {
    final said = askodoxParsePosCommand(phrase, _refs()).query.trim();
    if (!askodoxIsNewName(said, _refs())) return; // the item's own name was heard: nothing new to learn
    final m = _item(item.id);
    if (m != null) {
      final taught = item.withAlias(said).aliases;
      try {
        setState(() => m['aliases'] = taught);
      } catch (_) {} // a read-only row: the shop still learns on the server
    }
    unawaited(ref.read(askodoxPosRepositoryProvider).itemNameLearn(widget.businessId, said, item.id).then((_) {}, onError: (_) {}));
  }

  /// An item whose price the phone is sure of: a fixed price, no offer, tax not added on top.
  bool _plainPrice(AskodoxJson m) {
    final full = _full?['${m['id']}'];
    return full != null &&
        askodoxFastPlainItem(full) &&
        askodoxPosInt(full['price_paise']) == askodoxPosInt(m['price_paise']) &&
        !askodoxAsksPrice(m) &&
        askodoxPosInt(m['price_paise']) > 0 &&
        m['offer'] == null &&
        !(_gstShop && m['price_includes_tax'] == false && askodoxPosInt(m['rate_bp']) > 0);
  }

  /// The bill on the tiles can be made by itself (the rest waits for a tap on a way of paying).
  bool get _fastOk =>
      _reviseFrom == null &&
      _extras.isEmpty &&
      _typed.isEmpty &&
      _items.isNotEmpty &&
      _totalPaise > 0 &&
      _qty.entries.where((e) => e.value > 0).every((e) => _item(e.key) != null && _plainPrice(_item(e.key)!));

  /// Cash on step 1 (said or tapped): the bill is held 5 seconds, then sent; the page is ready for the next customer.
  void _cashNow() {
    if (_busy) return;
    if (!_fastOk) {
      unawaited(_make('cash'));
      return;
    }
    HapticFeedback.mediumImpact();
    final timing = _billTiming();
    final bill = AskodoxFastBill(
      byVoice: _byVoice,
      way: timing['way'] as String?,
      tookMs: timing['took_ms'] as int?,
      lines: [
        for (final e in _qty.entries)
          if (e.value > 0)
            AskodoxFastLine(id: e.key, name: _name(_item(e.key)!), qtyMilli: e.value, pricePaise: _priceOf(_item(e.key)!)),
      ],
      summary: _saidLines([
        for (final r in _refs())
          if ((_qty[r.id] ?? 0) > 0) (item: r, qtyMilli: _qty[r.id]!),
      ]),
    );
    final desk = _desk;
    final before = desk.current;
    if (before != null && before.stage == AskodoxFastStage.holding && askodoxFastLooksAgain(before.qty, bill.qty)) {
      desk.pause();
      setState(() => _again = bill);
      return;
    }
    desk.make(bill);
    _newBill();
  }

  AskodoxFastBillDesk get _desk => ref.read(askodoxFastBillDeskProvider(widget.businessId));

  /// The answer to "new customer, or a correction of the last bill?".
  void _againIs({required bool newCustomer}) {
    final bill = _again;
    if (bill == null) return;
    if (!newCustomer) _desk.takeBack();
    _desk.make(bill);
    _newBill();
  }

  /// "Change" on the card: the items are on the tiles again.
  void _takeBack(AskodoxFastBill bill) => setState(() {
        _qty
          ..clear()
          ..addAll(bill.qty);
        _typed = '';
        _sel = null;
        _padText = '';
        _step = 1;
        _txn = askodoxNewTxnId();
      });

  /// "Change" after it was saved: the next bill made replaces it (same rules as step 3's Change).
  void _changeSaved(AskodoxFastBill bill) {
    _takeBack(bill);
    setState(() => _reviseFrom = bill.invoice);
  }

  String _saidLines(List<AskodoxHeardLine> lines) => [
        for (final l in lines)
          '${askodoxQtyShort(l.qtyMilli)}${askodoxWeighable(l.item.unit) ? ' kg' : ''} ${_te && l.item.nameTe.isNotEmpty ? l.item.nameTe : l.item.name}',
      ].join(', ');

  int _linesPaise(List<AskodoxHeardLine> lines) => lines.fold<int>(0, (sum, l) {
        final m = _item(l.item.id);
        return m == null ? sum : sum + askodoxLinePaise(_priceOf(m), l.qtyMilli);
      });

  /// The bottom bar's words: a bill is taken here at once; a question goes on to the page help.
  bool _fromBar(String words) {
    if (_menu == null || _busy || askodoxFastIsQuestion(words)) return false;
    if (_cancelled(words)) return true;
    if (_items.isEmpty) {
      if (_menuError != null || askodoxFastAmount(words) == null) return false;
    } else if (!askodoxHearBill(words, _refs()).looksLikeOrder) {
      return false;
    }
    _heard(words);
    return true;
  }

  /// "no" / "cancel" alone while the last bill can still be changed: its items come back, nothing was billed.
  bool _cancelled(String words) {
    if (!askodoxFastIsCancel(words)) return false;
    final back = _desk.takeBack();
    if (back == null) return false;
    _takeBack(back);
    return true;
  }

  /// The mic: the items said go onto the tiles; "cash" with a clear order makes the bill; online / due open their step.
  /// Items of this bill were said (not only tapped): one voice entry of the shop's plan.
  bool _byVoice = false;

  /// When this bill was started (first tap, key or word), for the seconds-per-bill count (owner 2026-12-18).
  DateTime? _billStart;

  void _started() {
    // The next customer's first tap: the last bill's card (already saved) goes by itself (owner 2026-12-18).
    if (_billStart == null) _desk.clearDone();
    _billStart ??= DateTime.now();
  }

  /// The way and the milliseconds sent with a new bill (not with a change of a saved one).
  Map<String, Object> _billTiming() {
    final start = _billStart;
    if (start == null) return const {};
    final ms = DateTime.now().difference(start).inMilliseconds;
    if (ms <= 0 || ms > 15 * 60 * 1000) return const {};
    return {'way': _byVoice ? 'voice' : 'tap', 'took_ms': ms};
  }

  void _heard(String words, [bool complete = true]) {
    final te = _te;
    _live = null;
    if (words.trim().isEmpty || _menu == null || _cancelled(words)) return;
    if (_step == 3) _newBill(); // the next customer's words start the next bill
    _started();
    if (_items.isEmpty) {
      // The items did not load (no net): "2 tea" must never become Rs 2.
      final paise = _menuError != null ? null : askodoxFastAmount(words);
      final way = paise == null ? null : askodoxHearBill(words, const []).pay;
      setState(() {
        if (paise != null && paise > 0) _typed = '${paise ~/ 100}';
        if (way != null) _said = way;
        _txn = askodoxNewTxnId();
        if (way != null && _totalPaise > 0) _step = 2;
      });
      if (_step == 2) unawaited(_findSound());
      if (paise == null) askodoxPosSnack(context, askodoxWords(te, 'ఎంత అయిందో చెప్పండి: "55 క్యాష్".', 'Say the amount: "55 cash".'));
      return;
    }
    final heard = askodoxHearBill(words, _refs());
    if (!heard.looksLikeOrder) {
      // "cash" alone = how THIS bill was paid.
      if (heard.pay != null && _totalPaise > 0 && heard.doubts.isEmpty) {
        _payBy(heard.pay!, sure: !heard.unsure && complete, dueName: heard.dueName);
        return;
      }
      setState(() {});
      askodoxPosSnack(context, te ? 'అర్థం కాలేదు: "$words" — మళ్ళీ చెప్పండి లేదా బొమ్మలు నొక్కండి.' : askodoxFill('Not understood: "{0}" — say it again or tap the tiles.', [words]));
      return;
    }
    final fresh = _totalPaise == 0;
    setState(() {
      _sel = null;
      _padText = '';
      _byVoice = true;
      _put(heard.lines);
      for (final r in heard.removed) {
        _qty.remove(r.id);
      }
      _asked = heard.readings.isEmpty ? null : heard;
      _doubts = heard.doubts;
      _doubtPay = heard.pay;
      // Tiles already on the page may belong to someone else: then the way of paying is tapped.
      _doubtUnsure = heard.unsure || !fresh || !complete;
      _dueSaid = heard.dueName;
      _step = 1;
    });
    if (heard.unknown.isNotEmpty) {
      askodoxPosSnack(
          context,
          te
              ? '"${heard.unknown.join(' ')}" అర్థం కాలేదు — ఎన్నో ఒకసారి చూసుకోండి.'
              : askodoxFill('"{0}" was not understood — please check how many.', [heard.unknown.join(' ')]));
    }
    if (_asked == null && _doubts.isEmpty) _settled();
    _pickAll = false;
    if (_doubts.any((d) => d.ask && d.candidates.isEmpty)) unawaited(_askMeaning());
  }

  void _put(List<AskodoxHeardLine> lines) {
    for (final l in lines) {
      _qty[l.item.id] = l.qtyMilli > 0 ? l.qtyMilli : 1000;
    }
    _txn = askodoxNewTxnId();
  }

  /// Every doubt is answered: the way of paying that was said is used now.
  void _settled() {
    final pay = _doubtPay;
    final sure = !_doubtUnsure;
    final due = _dueSaid;
    _doubtPay = null;
    _doubtUnsure = false;
    _dueSaid = '';
    if (pay != null && _totalPaise > 0) _payBy(pay, sure: sure, dueName: due);
  }

  void _payBy(String way, {required bool sure, String dueName = ''}) {
    if (way == 'cash' && sure && _fastOk && _totalPaise <= askodoxFastMaxPaise) {
      _cashNow();
      return;
    }
    setState(() {
      _said = way;
      _step = 2;
      _sound = null;
    });
    unawaited(_findSound());
    if (way == 'due' && dueName.isNotEmpty) unawaited(_due(name: dueName));
  }

  AskodoxJson _lineFor(AskodoxJson m, int milli) {
    final price = _priceOf(m);
    final no = askodoxPosInt(m['item_no']);
    return {
      if (no > 0) 'item_no': no,
      'name': '${m['name']}',
      'amount_paise': askodoxLinePaise(price, milli),
      'rate_paise': price,
      'qty_milli': milli,
    };
  }

  List<AskodoxJson> _lines() => [
        for (final e in _qty.entries)
          if (e.value > 0 && _item(e.key) != null) _lineFor(_item(e.key)!, e.value),
        for (final x in _extras)
          {
            'name': x.name,
            'amount_paise': x.paise,
            if (x.qtyMilli > 0 && x.ratePaise > 0) ...{'qty_milli': x.qtyMilli, 'rate_paise': x.ratePaise},
          },
        if (askodoxKeypadPaise(_typed) > 0) {'name': '', 'amount_paise': askodoxKeypadPaise(_typed)},
      ];

  String _summary() {
    final parts = <String>[
      for (final e in _qty.entries)
        if (e.value > 0 && _item(e.key) != null)
          '${_name(_item(e.key)!)} ${askodoxQtyShort(e.value)}${askodoxWeighable('${_item(e.key)!['unit']}') ? ' kg' : ''}',
      for (final x in _extras) x.name,
      if (_items.isNotEmpty && _typed.isNotEmpty) askodoxStepRupees(askodoxKeypadPaise(_typed)),
    ];
    return parts.join(', ');
  }

  /// Makes the real bill (one tap on a way of paying). The same tap twice is the same bill (txn id).
  Future<void> _make(String how, {int advance = -1, int cash = 0, int online = 0, String name = '', String phone = '', String dueDate = ''}) async {
    final te = _te;
    final total = _totalPaise;
    if (total <= 0 || _busy) return;
    final old = _reviseFrom;
    if (old != null) {
      final said = await _confirmRevise(old, total);
      if (!mounted || said == 'edit' || said == null) return;
      if (said == 'no') {
        // కాదు: the saved bill stays as it was.
        setState(() {
          _saved = old;
          _reviseFrom = null;
          _step = 3;
        });
        unawaited(_loadPaper('${old['id']}'));
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final paidOnline = how == 'online' || how == 'split';
      final out = await ref.read(askodoxPosRepositoryProvider).quickBill(widget.businessId, {
        'lines': _lines(),
        'advance_paise': how == 'split' ? 0 : (advance < 0 ? total : advance),
        'method': paidOnline ? (_app.isEmpty ? 'online' : _app) : 'cash',
        if (how == 'split') ...{'cash_paise': cash, 'online_paise': online},
        if (old != null) 'revise_of': '${old['id']}',
        'name': name,
        'phone': phone,
        'rate_bp': _gstShop && _hasTypedLines ? _rateBp : 0,
        'client_txn_id': _txn,
        if (old == null) ..._billTiming(),
      });
      if (!mounted) return;
      setState(() {
        _saved = out;
        _reviseFrom = null;
        _sound = null;
        _paidHow = how;
        _phone = phone;
        _dueOn = dueDate;
        _onlinePart = how == 'split' ? online : (how == 'online' ? askodoxPosInt(askodoxPosMap(out['totals'])['grand_total_paise']) : 0);
        _step = 3;
      });
      if (old == null) {
        // A changed bill: that money was said when it was taken.
        final taken = askodoxPosInt(askodoxPosMap(out['totals'])['grand_total_paise']);
        final paid = (taken > 0 ? taken : total) - askodoxPosInt(out['pending_paise']);
        ref.read(askodoxMoneySaidProvider)(
            cash: how == 'split' ? cash : (paidOnline ? 0 : paid), online: how == 'split' ? online : (paidOnline ? paid : 0));
      }
      unawaited(_loadPaper('${out['id']}'));
      if (_byVoice) unawaited(ref.read(askodoxShopPlanDeskProvider).usedVoice(widget.businessId, _txn));
      // Changed after the day was over (GST rule): the new bill stands, the old one could not be cancelled -- say why.
      if ('${out['revise_note'] ?? ''}'.isNotEmpty) askodoxPosSnack(context, '${out['revise_note']}');
      if (dueDate.isNotEmpty && askodoxPosInt(out['pending_paise']) > 0) {
        unawaited(ref
            .read(askodoxPosRepositoryProvider)
            .setDueDate(widget.businessId, '${out['id']}', dueDate)
            .then((_) => null, onError: (_) => null));
      }
    } on AskodoxPosException catch (e) {
      if (mounted) {
        askodoxPosSnack(
            context,
            e.code == 'balance' || e.code == 'payment'
                ? (askodoxWords(te, 'బాకీ ఉంటే కస్టమర్ పేరు లేదా ఫోన్ రాయండి.', 'For a due bill give the customer name or phone.'))
                : e.message(te));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Lines typed by hand (Other / calculator / amount pad): they become new items at the shop's GST rate.
  bool get _hasTypedLines => _extras.isNotEmpty || askodoxKeypadPaise(_typed) > 0;

  Future<void> _loadPaper(String invoiceId) async {
    try {
      final paper = await ref.read(askodoxPosRepositoryProvider).billPaper(widget.businessId, invoiceId);
      if (mounted && '${_saved?['id']}' == invoiceId) setState(() => _paper = paper);
    } catch (_) {}
  }

  /// The app the money came on, from a payment alert's source ("com.phonepe.app", "sms" ...).
  static String _appOf(AskodoxJson ev) {
    final s = '${ev['source_app']} ${ev['source_label']}'.toLowerCase();
    if (s.contains('phonepe')) return 'phonepe';
    if (s.contains('paisa') || s.contains('google') || s.contains('gpay')) return 'gpay';
    if (s.contains('paytm')) return 'paytm';
    if (s.contains('bhim')) return 'bhim';
    return 'other_upi';
  }

  /// Step 2 opens: a payment sound of exactly this bill's amount in the last 15 minutes is offered (yes / no).
  Future<void> _findSound() async {
    final want = _totalPaise;
    if (want <= 0) return;
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(minutes: 15)).toIso8601String();
      final events = askodoxPosList((await ref.read(askodoxPosRepositoryProvider).paymentEvents(widget.businessId,
          since: since, q: (want / 100).toStringAsFixed(want % 100 == 0 ? 0 : 2), limit: 5))['events']);
      final hit = events
          .where((e) => askodoxPosInt(e['amount_paise']) == want && e['test'] != true && !_soundNo.contains('${e['id']}'))
          .firstOrNull;
      if (mounted && _step == 2 && _totalPaise == want) setState(() => _sound = hit);
    } catch (_) {}
  }

  void _toPay() {
    setState(() {
      _step = 2;
      _sound = null;
    });
    unawaited(_findSound());
  }

  /// "Change this bill" (same day): the lines come back; the next bill made replaces this one.
  void _edit() {
    final saved = _saved;
    if (saved == null) return;
    setState(() {
      // How it was paid stays: "stop" brings this same bill back as it was.
      _reviseFrom = saved;
      _saved = null;
      _paper = null;
      _sound = null;
      _txn = askodoxNewTxnId();
      _step = 1;
    });
  }

  /// Old and new totals side by side (owner 2026-12-20: no ఆపు): అవును = the new bill (the old one is cancelled),
  /// సరిచెయ్యి = keep changing ('edit'), కాదు = keep the old bill as it was ('no'). The old Stop key stays on కాదు.
  Future<String?> _confirmRevise(AskodoxJson old, int newTotal) {
    final te = _te;
    final oldTotal = askodoxPosInt(askodoxPosMap(old['totals'])['grand_total_paise']);
    final number = '${old['number'] ?? ''}';
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'బిల్లు మార్చాలా?', 'Change the bill?'),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 8),
            Text(
              te
                  ? 'పాత బిల్లు $number: ${askodoxStepRupees(oldTotal)} — రద్దు అవుతుంది.\nకొత్త బిల్లు: ${askodoxStepRupees(newTotal)}'
                  : askodoxFill('Old bill {0}: {1} — it is cancelled.\nNew bill: {2}', [number, askodoxStepRupees(oldTotal), askodoxStepRupees(newTotal)]),
              key: const Key('askodoxBillReviseTotals'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxBillReviseYes'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                onPressed: () => Navigator.of(sheet).pop('yes'),
                child: Text(askodoxWords(te, 'అవును, కొత్త బిల్లు', 'Yes, the new bill'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxBillReviseEdit'),
                  onPressed: () => Navigator.of(sheet).pop('edit'),
                  child: Text(askodoxWords(te, 'సరిచెయ్యి, ఇంకా మారుస్తా', 'Change, keep changing')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: KeyedSubtree(
                  key: const Key('askodoxBillReviseStop'),
                  child: OutlinedButton(
                    key: const Key('askodoxBillReviseNo'),
                    onPressed: () => Navigator.of(sheet).pop('no'),
                    child: Text(askodoxWords(te, 'కాదు, పాతదే ఉంచు', 'No, keep the old one')),
                  ),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  /// Due: who (name / number), when they will pay, and anything paid now.
  Future<void> _due({String name = ''}) => _askDue(name);

  Future<void> _askDue(String said) async {
    final te = _te;
    final name = TextEditingController(text: said);
    final phone = TextEditingController();
    final paid = TextEditingController();
    final choices = askodoxDueDateChoices(DateTime.now());
    var pick = choices[2];
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'బాకీ ఎవరిది?', 'Whose due?'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxBillDueName'),
              controller: name,
              maxLength: 60,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Name')),
            ),
            TextField(
              key: const Key('askodoxBillDuePhone'),
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఫోన్ నంబర్ (గుర్తు పంపడానికి)', 'Phone (for reminders)')),
            ),
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'ఎప్పుడు కడతారు?', 'When will they pay?'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in choices)
                ChoiceChip(
                  key: Key('askodoxBillDueWhen-${c.$1}'),
                  label: Text(te ? c.$2 : askodoxInWords(c.$1)),
                  selected: pick == c,
                  onSelected: (_) => setInner(() => pick = c),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxBillDuePaid'),
              controller: paid,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఇప్పుడు కొంత ఇచ్చారా? (₹, లేకపోతే ఖాళీ)', 'Paid anything now? (₹, leave empty if not)')),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('askodoxBillDueOk'),
                style: FilledButton.styleFrom(backgroundColor: AskodoxLook.adapt(const Color(0xFFCF4417)), foregroundColor: AskodoxLook.sheet),
                onPressed: () {
                  if (name.text.trim().isEmpty && askodoxTenDigits(phone.text).isEmpty) return;
                  Navigator.of(sheet).pop(true);
                },
                child: Text(askodoxWords(te, 'బాకీగా బిల్లు వేయి', 'Save the bill as due'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    );
    final n = name.text.trim();
    final p = askodoxTenDigits(phone.text);
    final paidNow = askodoxSpokenRupees(paid.text) ?? 0;
    // The sheet's boxes are still drawn while it slides away, so the controllers are left to the garbage collector.
    if (go != true || !mounted) return;
    await _make('due', advance: paidNow.clamp(0, _totalPaise), name: n, phone: p, dueDate: askodoxIsoDay(pick.$3));
  }

  /// Part cash, part online: the cash typed, the rest online.
  Future<void> _split() async {
    final te = _te;
    final total = _totalPaise;
    final cash = await askodoxAskAmount(context,
        title: askodoxWords(te, 'క్యాష్ ఎంత ఇచ్చారు? మిగతాది ఆన్‌లైన్', 'How much in cash? The rest online'));
    if (cash == null || !mounted) return;
    if (cash <= 0 || cash >= total) {
      askodoxPosSnack(context, askodoxWords(te, 'క్యాష్ బిల్లు కంటే తక్కువ ఉండాలి.', 'Cash must be less than the bill.'));
      return;
    }
    await _make('split', cash: cash, online: total - cash);
  }

  Future<void> _send() async {
    final te = _te;
    var digits = _phone;
    if (digits.isEmpty) {
      final box = TextEditingController();
      final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'కస్టమర్ నంబర్', "Customer's number"),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxBillSendPhone'),
              controller: box,
              autofocus: true,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(border: OutlineInputBorder(), prefixText: '+91 '),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 52,
              child: FilledButton(
                key: const Key('askodoxBillSendOk'),
                style: FilledButton.styleFrom(backgroundColor: AskodoxLook.adapt(const Color(0xFF29843E)), foregroundColor: AskodoxLook.sheet),
                onPressed: () => Navigator.of(sheet).pop(true),
                child: Text(askodoxWords(te, 'పంపు', 'Send')),
              ),
            ),
          ]),
        ),
      );
      digits = askodoxTenDigits(box.text);
      if (ok != true || !mounted) return;
      if (digits.isEmpty) {
        askodoxPosSnack(context, askodoxWords(te, '10 అంకెల నంబర్ రాయండి.', 'Type a 10-digit number.'));
        return;
      }
      _phone = digits;
    }
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).billSend(widget.businessId, '${_saved!['id']}', digits);
      if (!mounted) return;
      if ('${out['channel']}' == 'askodox') {
        askodoxPosSnack(context, askodoxWords(te, 'బిల్లు కస్టమర్ ASKODOX యాప్‌లోకి వెళ్ళింది ✓', "Sent to the customer's ASKODOX app ✓"));
        return;
      }
      final text = '${out['text'] ?? ''}';
      final uri = Uri.parse('https://wa.me/${out['whatsapp_to']}?text=${Uri.encodeComponent(text)}');
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
      if (!opened) {
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) askodoxPosSnack(context, askodoxWords(te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Calculator bill (owner 2026-11-26): rows of name + quantity x rate with a running total, added to THIS bill; the
  /// way of paying, WhatsApp share and print are the same steps 2-3 as every other bill.
  final List<_CalcRow> _calcRows = [];

  Future<void> _calculator() async {
    final rows = <_CalcRow>[_CalcRow()];
    final out = await showModalBottomSheet<List<_Extra>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) {
          final te = _te;
          final total = rows.fold<int>(0, (sum, r) => sum + askodoxCalcRowPaise(r.qty.text, r.rate.text));
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(askodoxWords(te, 'కాలిక్యులేటర్ బిల్లు', 'Calculator bill'),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (var i = 0; i < rows.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        Expanded(
                          flex: 5,
                          child: TextField(
                            key: Key('askodoxBillCalcName-$i'),
                            controller: rows[i].name,
                            decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Name')),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            key: Key('askodoxBillCalcQty-$i'),
                            controller: rows[i].qty,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setInner(() {}),
                            decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), labelText: askodoxWords(te, 'సంఖ్య', 'Qty')),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            key: Key('askodoxBillCalcRate-$i'),
                            controller: rows[i].rate,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setInner(() {}),
                            decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), labelText: askodoxWords(te, 'రేటు ₹', 'Rate ₹')),
                          ),
                        ),
                        SizedBox(
                          width: 64,
                          child: Text(askodoxStepRupees(askodoxCalcRowPaise(rows[i].qty.text, rows[i].rate.text)),
                              key: Key('askodoxBillCalcAmount-$i'),
                              textAlign: TextAlign.end,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: askodoxStepGreenDark)),
                        ),
                      ]),
                    ),
                ]),
              ),
              Row(children: [
                TextButton.icon(
                  key: const Key('askodoxBillCalcAddRow'),
                  onPressed: () => setInner(() => rows.add(_CalcRow())),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(askodoxWords(te, 'వరుస చేర్చు', 'Add a row')),
                ),
                const Spacer(),
                Text(askodoxStepRupees(total),
                    key: const Key('askodoxBillCalcTotal'),
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              ]),
              const SizedBox(height: 8),
              SizedBox(
                height: 52,
                child: FilledButton(
                  key: const Key('askodoxBillCalcOk'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: total <= 0
                      ? null
                      : () {
                          final lines = <_Extra>[];
                          for (final r in rows) {
                            final paise = askodoxCalcRowPaise(r.qty.text, r.rate.text);
                            if (paise <= 0) continue;
                            final name = r.name.text.trim();
                            lines.add(_Extra(name.isEmpty ? (askodoxWords(te, 'ఐటమ్', 'Item')) : name, paise,
                                qtyMilli: askodoxParseQtyMilli(r.qty.text) ?? 0,
                                ratePaise: askodoxCalcRatePaise(r.rate.text)));
                          }
                          Navigator.of(sheet).pop(lines);
                        },
                  child: Text(askodoxWords(te, 'బిల్లులో చేర్చు', 'Add to the bill'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          );
        },
      ),
    );
    // The sheet is still animating out here: disposing now breaks its last frame.
    // The controllers are disposed with the page instead.
    _calcRows.addAll(rows);
    if (out == null || out.isEmpty || !mounted) return;
    setState(() {
      _extras.addAll(out);
      _txn = askodoxNewTxnId();
    });
  }

  void _newBill() {
    _billStart = null;
    // The tiles start from the top again: the usual-bill chips are never half hidden under the card.
    if (_tiles.hasClients) _tiles.jumpTo(0);
    setState(() {
      _byVoice = false;
      _live = null;
      _again = null;
      _asked = null;
      _doubts = const [];
      _doubtPay = null;
      _doubtUnsure = false;
      _dueSaid = '';
      _typedPrice.clear();
      _qty.clear();
      _extras.clear();
      _typed = '';
      _sel = null;
      _padText = '';
      _said = null;
      _saved = null;
      _paidHow = '';
      _dueOn = '';
      _phone = '';
      _onlinePart = 0;
      _app = '';
      _sound = null;
      _paper = null;
      _reviseFrom = null;
      _q = '';
      _search.clear();
      _txn = askodoxNewTxnId();
      _step = 1;
    });
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    final id = widget.businessId;
    return [
      AskodoxStepMore('askodoxBillStepsCalc', askodoxWords(te, 'కాలిక్యులేటర్ బిల్లు (సంఖ్య × రేటు)', 'Calculator bill (qty × rate)'),
          Icons.calculate_rounded, _calculator),
      AskodoxStepMore('askodoxBillStepsHistory', askodoxWords(te, 'బిల్లుల చరిత్ర', 'Bill history'), Icons.history_rounded,
          () => context.push('/biz/$id/money/history')),
      AskodoxStepMore('askodoxBillStepsItems', askodoxWords(te, 'ఐటమ్స్ చేర్చు / మార్చు', 'Add / change items'), Icons.list_alt_rounded,
          () => context.push('/desk/$id/menu')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'బిల్లు చేయి', 'Make a bill');
    return switch (_step) {
      2 => AskodoxStepScaffold(
          key: const Key('askodoxBillSteps2'),
          title: title,
          sub: _shopName,
          step: 2,
          question: askodoxWords(te, 'ఎలా కట్టారు?', 'How did they pay?'),
          onBack: () => setState(() => _step = 1),
          more: _more(),
          body: _payStep(te),
        ),
      3 => AskodoxStepScaffold(
          key: const Key('askodoxBillSteps3'),
          title: title,
          sub: _shopName,
          step: 3,
          more: _more(),
          body: _doneStep(te),
          bottom: AskodoxStepBottom(
              buttonKey: const Key('askodoxBillStepsNew'), label: askodoxWords(te, 'తర్వాతి బిల్లు', 'Next bill'), icon: Icons.add_rounded, onPressed: _newBill),
        ),
      _ => AskodoxStepScaffold(
          key: const Key('askodoxBillSteps1'),
          title: title,
          sub: _shopName,
          step: 1,
          // With items, the line above the number pad asks: the tiles get the room.
          question: _items.isEmpty && _menu != null ? (askodoxWords(te, 'ఎంత?', 'How much?')) : null,
          more: _more(),
          body: _reviseFrom == null
              ? LayoutBuilder(
                  builder: (context, box) => Column(children: [
                    ConstrainedBox(
                      // A small phone: the card scrolls, the page never overflows.
                      constraints: BoxConstraints(maxHeight: box.maxHeight * 0.85),
                      child: SingleChildScrollView(
                        child: Column(children: [
                          if (_again != null) _againCard(te),
                          if (_again == null && _asked == null && _doubts.isEmpty && !_listening)
                            AskodoxFastBillCard(businessId: widget.businessId, onChange: _takeBack, onChangeSaved: _changeSaved),
                          if (_asked != null || _doubts.isNotEmpty) _askCard(te),
                        ]),
                      ),
                    ),
                    Expanded(child: _itemsStep(te)),
                  ]),
                )
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: AskodoxStepPill(
                        te
                            ? 'బిల్లు ${_reviseFrom!['number'] ?? ''} మారుస్తున్నారు — సరిచేసి "తర్వాత" నొక్కండి'
                            : askodoxFill('Changing bill {0} — fix it and tap "Next"', [_reviseFrom!['number'] ?? '']),
                        key: const Key('askodoxBillStepsRevising'),
                        kind: 'warn'),
                  ),
                  Expanded(child: _itemsStep(te)),
                ]),
          bottom: _fastBottom(te),
        ),
    };
  }

  Widget _againCard(bool te) => Container(
        key: const Key('askodoxBillAgain'),
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.accent, width: 2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('${_again!.summary} · ${askodoxStepRupees(_again!.totalPaise)}',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('askodoxBillAgainNew'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => _againIs(newCustomer: true),
            child: Text(askodoxWords(te, 'కొత్త కస్టమర్', 'A new customer'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          OutlinedButton(
            key: const Key('askodoxBillAgainFix'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => _againIs(newCustomer: false),
            child: Text(askodoxWords(te, 'ముందు బిల్లు సరిచేస్తున్నా', 'I am correcting the last bill'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ]),
      );

  /// What the phone was not sure of, one question at a time: two readings, or which item; "leave it" drops the part.
  Widget _askCard(bool te) {
    final readings = _asked?.readings ?? const <List<AskodoxHeardLine>>[];
    final doubt = _doubts.firstOrNull;
    // Owner 2026-12-20 ("2 ఛాయ్" = Tea): a word the phone does not know is ASKED -- one item = "టీ నా?" with
    // అవును / సరిచెయ్యి / కాదు, nothing found = the shop's items; never "not understood" alone.
    String itemName(AskodoxPosItemRef c) => te && c.nameTe.isNotEmpty ? c.nameTe : c.name;
    final words = readings.isEmpty && doubt!.seen < 0;
    final offered = !words
        ? const <AskodoxPosItemRef>[]
        : (_pickAll || (doubt.ask && doubt.candidates.isEmpty)) ? _shopList() : doubt.candidates;
    final oneYes = words && !_pickAll && !doubt.ask && offered.length == 1;
    final waiting = words && doubt.ask && doubt.candidates.isEmpty && !_pickAll;
    final question = readings.isNotEmpty
        ? (askodoxWords(te, 'ఇందులో ఏది?', 'Which one is it?'))
        : doubt!.seen >= 0
            ? (doubt.seen > 0
                ? (te ? '${doubt.seen} కనిపించాయి — ఇవి ఏవి?' : askodoxFill('I see {0} — which item?', [doubt.seen]))
                : (te ? '"${doubt.phrase}" — ఏ ఐటమ్?' : askodoxFill('"{0}" — which item?', [doubt.phrase])))
            : oneYes
                ? (te ? '"${doubt.phrase}" — ${itemName(offered.single)} నా?' : '"${doubt.phrase}" — ${itemName(offered.single)}?')
                : waiting
                    ? (te ? '"${doubt.phrase}" — ఏ ఐటమో చూస్తున్నాను…' : askodoxFill('"{0}" — finding the item…', [doubt.phrase]))
                    : (doubt.ask || _pickAll || offered.isEmpty)
                        ? (te ? '"${doubt.phrase}" — ఇందులో ఏది?' : askodoxFill('"{0}" — which of these?', [doubt.phrase]))
                        : (te ? '"${doubt.phrase}" — ఏ ఐటమ్?' : askodoxFill('"{0}" — which item?', [doubt.phrase]));
    Widget choice(String key, String label, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(
            key: Key(key),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: onTap,
            child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
        );
    void next() {
      setState(() {
        _doubts = _doubts.skip(1).toList();
        _pickAll = false;
      });
      if (_doubts.isEmpty) _settled();
    }

    return Container(
      key: const Key('askodoxBillAsk'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.accent, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(question, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
        for (final (i, lines) in readings.indexed)
          choice('askodoxBillAskReading-$i', '${_saidLines(lines)} · ${askodoxStepRupees(_linesPaise(lines))}', () {
            setState(() {
              _put(lines);
              _asked = null;
            });
            _settled();
          }),
        if (oneYes) ...[
          choice('askodoxBillAskYes', askodoxWords(te, 'అవును', 'Yes'), () {
            final c = offered.single;
            final picked = askodoxParsePosCommand(doubt.phrase, _refs(), pick: c);
            setState(() => _put([(item: c, qtyMilli: picked.qtyMilli ?? 1000)]));
            _learn(doubt.phrase, c);
            next();
          }),
          TextButton(
            key: const Key('askodoxBillAskFix'),
            onPressed: () => setState(() => _pickAll = true),
            child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ],
        if (readings.isEmpty && !oneYes && doubt!.seen < 0)
          for (final c in offered.take(_pickAll || doubt.ask ? 8 : 4))
            choice('askodoxBillAskItem-${c.id}', itemName(c), () {
              final picked = askodoxParsePosCommand(doubt.phrase, _refs(), pick: c);
              setState(() => _put([(item: c, qtyMilli: picked.qtyMilli ?? 1000)]));
              _learn(doubt.phrase, c);
              next();
            }),
        if (readings.isEmpty && doubt!.seen >= 0)
          for (final c in doubt.candidates.take(4))
            choice('askodoxBillAskItem-${c.id}', _te && c.nameTe.isNotEmpty ? c.nameTe : c.name, () {
              if (doubt.seen >= 0 && askodoxAsksPrice(_item(c.id)!)) {
                _tap(_item(c.id)!);
              } else if (doubt.seen >= 0) {
                // Seen by the camera: that many; a weight or an unseen count is typed on the pad.
                setState(() {
                  if (doubt.seen > 0 && !askodoxWeighable(c.unit)) {
                    _qty[c.id] = (_qty[c.id] ?? 0) + doubt.seen * 1000;
                  } else {
                    _sel = c.id;
                    _padText = '';
                  }
                  _txn = askodoxNewTxnId();
                });
              } else {
                final picked = askodoxParsePosCommand(doubt.phrase, _refs(), pick: c);
                setState(() => _put([(item: c, qtyMilli: picked.qtyMilli ?? 1000)]));
              }
              next();
            }),
        TextButton(
          key: const Key('askodoxBillAskSkip'),
          onPressed: () {
            if (readings.isNotEmpty) {
              setState(() {
                _asked = null;
                _doubtPay = null;
              });
              return;
            }
            // A part left out is looked at before the bill goes: the way of paying waits for a tap.
            _doubtUnsure = true;
            next();
          },
          child: Text(oneYes ? (askodoxWords(te, 'కాదు', 'No')) : (askodoxWords(te, 'ఇది వదిలేయి', 'Leave it'))),
        ),
      ]),
    );
  }

  /// The bills made most often on this phone: one tap = that cash bill.
  Widget _usual(bool te) {
    final desk = ref.watch(askodoxFastBillDeskProvider(widget.businessId));
    final sigs = askodoxFastUsual(desk.usual, (id) => _item(id) != null && _plainPrice(_item(id)!));
    if (sigs.isEmpty || _totalPaise > 0 || _reviseFrom != null) return const SizedBox.shrink();
    final refs = {for (final r in _refs()) r.id: r};
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(askodoxWords(te, 'ఎక్కువగా వచ్చే బిల్లులు · నొక్కితే క్యాష్ బిల్లు', 'Usual bills · a tap = a cash bill'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (i, sig) in sigs.indexed)
            () {
              final lines = <AskodoxHeardLine>[
                for (final e in askodoxFastFromSig(sig).entries) (item: refs[e.key]!, qtyMilli: e.value),
              ];
              return ActionChip(
                key: Key('askodoxBillUsual-$i'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                label: Text('${_saidLines(lines)} · ${askodoxStepRupees(_linesPaise(lines))}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                onPressed: () {
                  setState(() => _put(lines));
                  _cashNow();
                },
              );
            }(),
        ]),
      ]),
    );
  }

  /// Step 1's bottom: hold to talk; with items on the bill also Cash / UPI / Due right here (no step 2 for them).
  Widget _fastBottom(bool te) {
    final has = _totalPaise > 0;
    final live = _live;
    final asking = _again != null || _asked != null || _doubts.isNotEmpty;
    Widget pay(String key, String label, VoidCallback? onTap, {bool main = false}) {
      final text = FittedBox(
          fit: BoxFit.scaleDown, child: Text(label, style: TextStyle(fontSize: main ? 20 : 17, fontWeight: FontWeight.w900)));
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
      return SizedBox(
        height: main ? 56 : 46,
        child: main
            ? FilledButton(key: Key(key), style: FilledButton.styleFrom(shape: shape), onPressed: onTap, child: text)
            : OutlinedButton(
                key: Key(key),
                style: OutlinedButton.styleFrom(
                    shape: shape, padding: const EdgeInsets.symmetric(horizontal: 6), foregroundColor: askodoxStepInk),
                onPressed: onTap,
                child: text),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      // The new look: no white strip, the mic stands on the page itself.
        decoration: AskodoxLook.fresh ? null : BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.line))),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_items.isNotEmpty && !asking) _padPart(te),
        if (_listening && live != null && live.understood)
          Padding(
            key: const Key('askodoxBillLive'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
                '${_saidLines(live.readings.isEmpty ? live.lines : live.readings.last)} · '
                '${askodoxStepRupees(_linesPaise(live.readings.isEmpty ? live.lines : live.readings.last))}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
          ),
        Row(children: [
          SizedBox(
            key: const Key('askodoxStepMic'),
            width: 84,
            height: 84,
            child: AskodoxHoldMic(
              businessId: widget.businessId,
              onWords: _heard,
              onLive: (words) {
                if (_items.isNotEmpty && mounted) setState(() => _live = askodoxHearBill(words, _refs()));
              },
              onListening: (on) {
                // The last bill waits while the person speaks: the words may change it.
                if (on) _desk.pause();
                setState(() {
                  _listening = on;
                  if (!on) _live = null;
                });
                if (!on) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _again == null) _desk.resume();
                  });
                }
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: has && !asking && !_listening
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    pay('askodoxBillFastCash', '${askodoxWords(te, 'క్యాష్', 'Cash')} · ${askodoxStepRupees(_totalPaise)}',
                        _busy ? null : () => _payTap('cash'), main: true),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(child: pay('askodoxBillFastUpi', 'UPI', _busy ? null : () => _payTap('online'))),
                      const SizedBox(width: 6),
                      Expanded(child: pay('askodoxBillFastDue', askodoxWords(te, 'బాకీ', 'Due'), _busy ? null : () => _payTap('due'))),
                      const SizedBox(width: 6),
                      Expanded(child: pay('askodoxBillStepsNext', askodoxWords(te, 'ఇంకా', 'More'), _busy ? null : _toPay)),
                    ]),
                  ])
                : Text(
                    _listening
                        ? (askodoxWords(te, 'వేలు తీస్తే బిల్లు అవుతుంది', 'Lift your finger and the bill is made'))
                        : _items.isEmpty
                            ? (askodoxWords(te, 'పట్టుకుని చెప్పండి: "55 క్యాష్"', 'Hold and say: "55 cash"'))
                            : (te ? 'పట్టుకుని చెప్పండి:\n"${_sayLike()}, క్యాష్"' : askodoxFill('Hold and say:\n"{0}, cash"', [_sayLike()])),
                    style: TextStyle(fontSize: 17, height: 1.45, fontWeight: FontWeight.w800, color: askodoxStepInk)),
          ),
        ]),
      ]),
    );
  }

  /// The line that says what the numbers are for + "Show" (camera) + clear, and the page's own number pad under it.
  Widget _padPart(bool te) {
    final id = _sel;
    final m = id == null ? null : _item(id);
    final qty = id == null ? 0 : (_qty[id] ?? 0);
    final line = _seeing
        ? (askodoxWords(te, 'చూస్తున్నాను...', 'Looking...'))
        : m != null
            ? (qty > 0 ? '${_name(m)} · ${_amountOf(m, qty)}' : (te ? '${_name(m)} — ఎంత?' : askodoxFill('{0} — how much?', [_name(m)])))
            : _typed.isNotEmpty
                ? (te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} · లేదా ఐటమ్ నొక్కండి' : askodoxFill('{0} · or tap an item', [askodoxStepRupees(askodoxKeypadPaise(_typed))]))
                : _totalPaise > 0
                    ? (te ? '${askodoxStepRupees(_totalPaise)} · ${askodoxHowMany(_lineCount, 'ఐటమ్', 'ఐటమ్స్')}' : askodoxFill('{0} · {1} items', [askodoxStepRupees(_totalPaise), _lineCount]))
                    : (askodoxWords(te, 'ఏం ఇచ్చారు?', 'What did they take?'));
    final size = MediaQuery.sizeOf(context);
    // The keyboard (item search) or a very short screen: the tiles keep the room.
    final pad = MediaQuery.viewInsetsOf(context).bottom < 80 && size.height >= 560;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Text(line,
              key: const Key('askodoxBillStepsTotal'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: askodoxStepInk)),
        ),
        TextButton.icon(
          key: const Key('askodoxBillShow'),
          onPressed: _busy ? null : _show,
          icon: const Icon(Icons.photo_camera_outlined, size: 22),
          label: Text(askodoxWords(te, 'చూపించు', 'Show'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        if (_totalPaise > 0)
          IconButton(
            key: const Key('askodoxBillStepsClear'),
            tooltip: askodoxWords(te, 'ఖాళీ చేయి', 'Clear'),
            onPressed: () => setState(() {
              _qty.clear();
              _extras.clear();
              _typed = '';
              _sel = null;
              _padText = '';
              _txn = askodoxNewTxnId();
            }),
            icon: Icon(Icons.delete_sweep_outlined, color: askodoxStepMuted),
          ),
      ]),
      if (_seeing) const LinearProgressIndicator(minHeight: 3),
      if (pad) ...[
        AskodoxBillPad(
            dot: m != null && askodoxPadDot('${m['unit'] ?? 'pcs'}'), keyHeight: size.height < 700 ? 40 : 46, onKey: _padKey),
        const SizedBox(height: 8),
      ],
    ]);
  }

  /// An example from this shop's own items.
  String _sayLike() {
    final names = [for (final m in _items.take(2)) _name(m)];
    return [for (final (i, n) in names.indexed) '${2 - i} $n'].join(', ');
  }

  /// A way of paying tapped on step 1. Typed lines of a GST shop still pick their GST % on step 2.
  void _payTap(String way) {
    if (_gstShop && _hasTypedLines) {
      _toPay();
      return;
    }
    switch (way) {
      case 'cash':
        _cashNow();
      case 'online':
        unawaited(_make('online'));
      default:
        unawaited(_due());
    }
  }

  Widget _itemsStep(bool te) {
    if (_menu == null) return const AskodoxPageLoading();
    if (_items.isEmpty) {
      return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        if (_menuError != null)
          TextButton.icon(
            key: const Key('askodoxBillStepsRetry'),
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(askodoxWords(te, 'ఐటమ్స్ రాలేదు — మళ్ళీ ప్రయత్నించు', 'Items did not load — try again')),
          )
        else
          TextButton.icon(
            key: const Key('askodoxBillStepsAddItems'),
            onPressed: () => context.push('/desk/${widget.businessId}/menu${(_menu ?? const []).isEmpty ? '?add=1' : ''}'),
            icon: const Icon(Icons.add_box_rounded),
            // Items exist but every one is out of stock / switched off: say that, not "add items".
            label: Text((_menu ?? const []).isNotEmpty
                ? (te
                    ? '${askodoxHowMany(_menu!.length, 'ఐటమ్', 'ఐటమ్స్')} స్టాక్ అయిపోయాయి / ఆఫ్‌లో ఉన్నాయి — ఇక్కడ సరిచేయి'
                    : askodoxFill('{0} items are out of stock / switched off — fix here', [_menu!.length]))
                : (askodoxWords(te, 'ఐటమ్స్ చేర్చితే ఇక్కడ బొమ్మలుగా వస్తాయి', 'Add items and they show here as tiles'))),
          ),
        if (_extras.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (var i = 0; i < _extras.length; i++)
              InputChip(
                key: Key('askodoxBillExtraChip-$i'),
                label: Text('${_extras[i].name} ${askodoxStepRupees(_extras[i].paise)}'),
                onDeleted: () => setState(() {
                  _extras.removeAt(i);
                  _txn = askodoxNewTxnId();
                }),
              ),
          ]),
        AskodoxStepAmountPad(value: _typed, onChanged: (v) => setState(() {
              _typed = v;
              _txn = askodoxNewTxnId();
            })),
      ]);
    }
    final q = _q.trim().toLowerCase();
    final shown = q.isEmpty
        ? _items
        : _items
            .where((m) =>
                '${m['name']} ${m['name_te'] ?? ''}'.toLowerCase().contains(q) || '${m['item_no'] ?? ''}' == q)
            .toList();
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.6);
    return CustomScrollView(controller: _tiles, slivers: [
      SliverToBoxAdapter(child: _usual(te)),
      if (_items.length > 12)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: AskodoxStepSearch(
              fieldKey: const Key('askodoxBillStepsSearch'),
              controller: _search,
              hint: askodoxWords(te, 'నంబర్ / పేరు', 'Number / name'),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 240, mainAxisSpacing: 8, crossAxisSpacing: 8, mainAxisExtent: 58 * scale),
          itemCount: shown.length + 1 + _extras.length,
          itemBuilder: (context, i) {
            if (i < shown.length) return _tile(shown[i], te);
            final x = i - shown.length;
            if (x < _extras.length) return _extraTile(x, te);
            return _otherTile(te);
          },
        ),
      ),
    ]);
  }

  Widget _tile(AskodoxJson m, bool te) {
    final id = '${m['id']}';
    final qty = _qty[id] ?? 0;
    final unit = '${m['unit'] ?? 'pcs'}';
    final no = askodoxPosInt(m['item_no']);
    final bg = _tileColors[(no > 0 ? no : id.hashCode.abs()) % _tileColors.length];
    final price = askodoxAsksPrice(m) && _priceOf(m) <= 0
        ? (askodoxWords(te, 'ధర అడగండి', 'Ask the price'))
        : '${askodoxStepRupees(_priceOf(m))}/${_unitTe(unit)}';
    return Material(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('askodoxBillTile-$id'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => _tap(m),
        onLongPress: () => _hold(m),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: _sel == id ? AskodoxLook.accent : (qty > 0 ? askodoxStepDone : askodoxStepLine), width: _sel == id || qty > 0 ? 2.5 : 1.5),
          ),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(11)),
              child: Text(askodoxItemIcon('${m['name']}', nameTe: '${m['name_te'] ?? ''}'), style: const TextStyle(fontSize: 19)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Flexible(
                  child: Text(_name(m),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.15, fontWeight: FontWeight.w800, color: askodoxStepInk)),
                ),
                Text('${no > 0 ? '#$no · ' : ''}$price',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
              ]),
            ),
            if (qty > 0)
              Container(
                key: Key('askodoxBillTileQty-$id'),
                constraints: const BoxConstraints(minWidth: 30),
                height: 30,
                margin: const EdgeInsets.only(left: 4),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: askodoxStepDone, borderRadius: BorderRadius.circular(15)),
                child: Text(askodoxQtyShort(qty),
                    style: TextStyle(color: AskodoxLook.sheet, fontSize: 16, fontWeight: FontWeight.w900)),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _extraTile(int index, bool te) {
    final x = _extras[index];
    return Material(
      color: askodoxStepGreenSoft,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        key: Key('askodoxBillExtra-$index'),
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() {
          _extras.removeAt(index);
          _txn = askodoxNewTxnId();
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Icon(Icons.close_rounded, size: 18, color: askodoxStepMuted),
            const SizedBox(width: 4),
            Expanded(
              child: Text(x.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, height: 1.15, fontWeight: FontWeight.w800, color: askodoxStepInk)),
            ),
            Text(askodoxStepRupees(x.paise), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: askodoxStepGreenDark)),
          ]),
        ),
      ),
    );
  }

  Widget _otherTile(bool te) => Material(
        color: AskodoxLook.sheet,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          key: const Key('askodoxBillOther'),
          borderRadius: BorderRadius.circular(20),
          onTap: _other,
          child: Container(
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.adapt(const Color(0xFF7A5E42)), width: 1.5)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_rounded, size: 24, color: AskodoxLook.adapt(const Color(0xFF473626))),
              const SizedBox(width: 4),
              Text(askodoxWords(te, 'వేరేది', 'Other'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF473626)))),
            ]),
          ),
        ),
      );

  Widget _payStep(bool te) {
    final total = _totalPaise;
    final said = askodoxWords(te, 'మీరు చెప్పింది', 'You said');
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 20), children: [
      AskodoxStepBigNumber(askodoxStepRupees(total), label: _summary().isEmpty ? null : _summary(), size: 46),
      const SizedBox(height: 14),
      if (_busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: LinearProgressIndicator()),
      if (_sound != null) ...[_soundCard(te), const SizedBox(height: 12)],
      if (_gstShop && _hasTypedLines) ...[_gstRow(te), const SizedBox(height: 12)],
      AskodoxStepChoice(
        key: const Key('askodoxBillPayCash'),
        icon: Icons.payments_rounded,
        color: AskodoxLook.adapt(const Color(0xFF29843E)),
        title: askodoxWords(te, 'క్యాష్', 'Cash'),
        sub: askodoxWords(te, 'చేతికి డబ్బు ఇచ్చారు', 'Paid in cash'),
        selected: _said == 'cash',
        badge: _said == 'cash' ? said : null,
        onTap: _busy ? null : () => _make('cash'),
      ),
      const SizedBox(height: 12),
      AskodoxStepChoice(
        key: const Key('askodoxBillPayOnline'),
        icon: Icons.qr_code_2_rounded,
        color: AskodoxLook.adapt(const Color(0xFF0F5E63)),
        title: askodoxWords(te, 'ఆన్‌లైన్ / UPI', 'Online / UPI'),
        sub: askodoxWords(te, 'QR చూపిస్తాం · వచ్చినప్పుడు ఫోన్ చెప్తుంది', 'We show the QR · the phone speaks when the money comes'),
        selected: _said == 'online',
        badge: _said == 'online' ? said : null,
        onTap: _busy ? null : () => _make('online'),
      ),
      const SizedBox(height: 6),
      _appRow(te),
      const SizedBox(height: 12),
      AskodoxStepChoice(
        key: const Key('askodoxBillPayDue'),
        icon: Icons.menu_book_rounded,
        color: AskodoxLook.adapt(const Color(0xFFCF4417)),
        title: askodoxWords(te, 'బాకీ', 'Due'),
        sub: askodoxWords(te, 'తర్వాత కడతారు — పేరు అడుగుతాం', 'They pay later — we ask the name'),
        selected: _said == 'due',
        badge: _said == 'due' ? said : null,
        onTap: _busy ? null : _due,
      ),
      const SizedBox(height: 6),
      TextButton(
        key: const Key('askodoxBillPaySplit'),
        onPressed: _busy ? null : _split,
        child: Text(askodoxWords(te, 'కొంత క్యాష్, కొంత ఆన్‌లైన్?', 'Part cash, part online?')),
      ),
    ]);
  }

  /// "₹X came on PhonePe a minute ago -- this one?": yes = the online bill with that app, no = not offered again.
  Widget _soundCard(bool te) {
    final ev = _sound!;
    final amount = askodoxStepRupees(askodoxPosInt(ev['amount_paise']));
    final where = '${ev['source_label'] ?? ''}'.trim();
    return Container(
      key: const Key('askodoxBillStepsSound'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(color: askodoxStepGreenSoft, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            te
                ? '🔔 ${where.isEmpty ? '' : '$where లో '}$amount వచ్చినట్టు సౌండ్ వచ్చింది — ఈ బిల్లుదేనా?'
                : askodoxFill('🔔 A {0} payment sound came{1} — is it this bill?', [amount, where.isEmpty ? '' : ' on $where']),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: askodoxStepInk)),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: FilledButton(
              key: const Key('askodoxBillStepsSoundYes'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _app = _appOf(ev));
                      unawaited(_make('online'));
                    },
              child: Text(askodoxWords(te, 'అవును, ఆన్‌లైన్ బిల్లు', 'Yes, online bill')),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('askodoxBillStepsSoundNo'),
            onPressed: () => setState(() {
              _soundNo.add('${ev['id']}');
              _sound = null;
            }),
            child: Text(askodoxWords(te, 'కాదు', 'No')),
          ),
        ]),
      ]),
    );
  }

  /// The UPI app / card the money came on (optional): picked before tapping Online or "part cash, part online".
  Widget _appRow(bool te) => Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(askodoxWords(te, 'ఏ యాప్? (అవసరమైతే)', 'Which app? (if you like)'),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
        for (final a in askodoxBillStepsApps)
          ChoiceChip(
            key: Key('askodoxBillStepsApp-${a.$1}'),
            visualDensity: VisualDensity.compact,
            label: Text(te ? a.$3 : askodoxInWords(a.$2)),
            selected: _app == a.$1,
            onSelected: (on) => setState(() {
              _app = on ? a.$1 : '';
              _txn = askodoxNewTxnId();
            }),
          ),
      ]);

  /// GST for the typed lines of a registered shop: the shop's own rate (already inside the price). Items keep theirs.
  Widget _gstRow(bool te) => Wrap(
        key: const Key('askodoxBillStepsGst'),
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(askodoxWords(te, 'టైప్ చేసిన లైన్లకు GST % (ధరలో కలిసి)', 'GST % on typed lines (inside the price)'),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: askodoxStepInk)),
          for (final bp in const [0, 500, 1200, 1800])
            ChoiceChip(
              key: Key('askodoxBillStepsGst-$bp'),
              visualDensity: VisualDensity.compact,
              label: Text('${bp ~/ 100}%'),
              selected: _rateBp == bp,
              onSelected: (_) => setState(() {
                _rateBp = bp;
                _txn = askodoxNewTxnId();
              }),
            ),
        ],
      );

  Future<void> _pdf() async {
    final te = _te;
    final ok = await askodoxShareInvoicePdf(_saved!);
    if (!ok && mounted) askodoxPosSnack(context, askodoxWords(te, 'PDF పంపలేకపోయాను (యాప్ అప్‌డేట్ చేయండి).', 'Could not share the PDF (update the app).'));
  }

  Widget _doneStep(bool te) {
    final saved = _saved ?? const <String, Object?>{};
    final total = askodoxPosInt(askodoxPosMap(saved['totals'])['grand_total_paise']);
    final shown = total > 0 ? total : _totalPaise;
    final pending = askodoxPosInt(saved['pending_paise']);
    final how = switch (_paidHow) {
      'online' => te ? 'ఆన్‌లైన్' : 'online',
      'due' => te ? 'బాకీ' : 'due',
      'split' => askodoxWords(te, 'క్యాష్ + ఆన్‌లైన్', 'cash + online'),
      _ => te ? 'క్యాష్' : 'cash',
    };
    final number = '${saved['number'] ?? ''}';
    final calm = AskodoxLook.fresh;
    // The new look: money to come on UPI = the teal "scan and pay" card; anything else = the gold "bill made" card.
    final scan = calm && (_paidHow == 'online' || _paidHow == 'split') && _upi.isNotEmpty;
    final due = _onlinePart > 0 ? _onlinePart : shown;
    final link = 'upi://pay?pa=${Uri.encodeComponent(_upi)}${_payee.isEmpty ? '' : '&pn=${Uri.encodeComponent(_payee)}'}'
        '&am=${(due / 100).toStringAsFixed(2)}&cu=INR';
    return ListView(padding: EdgeInsets.fromLTRB(16, calm ? 8 : 24, 16, 16), children: [
      if (scan)
        AskodoxStepScanFace(
          qrKey: const Key('askodoxBillStepsQr'),
          data: link,
          who: [
            if (number.isNotEmpty) askodoxCalmWords(number, te),
            '${askodoxPosMap(saved['customer_snapshot'])['name'] ?? ''}',
          ].where((p) => p.trim().isNotEmpty).join(' · '),
          amount: askodoxStepRupees(due),
          shop: _payee,
          note: askodoxWords(te, 'డబ్బు రాగానే నేనే పైకి చెబుతాను', 'I say it aloud the moment the money comes'),
        )
      else if (calm)
        AskodoxStepMoneyFace(
          amount: askodoxStepRupees(shown),
          word: _paidHow == 'due' ? askodoxWords(te, 'బాకీగా రాశాను', 'Written as a due') : askodoxWords(te, 'బిల్లు అయింది', 'Bill made'),
          sub: [if (number.isNotEmpty) askodoxCalmWords(number, te), how].join(' · '),
        )
      else ...[
        const Center(child: AskodoxStepDoneMark()),
        const SizedBox(height: 26),
        AskodoxStepBigNumber(askodoxStepRupees(shown),
            label: [if (number.isNotEmpty) (te ? 'బిల్లు నం. $number' : askodoxFill('Bill {0}', [number])), how].join(' · '), size: 40),
      ],
      SizedBox(height: calm ? 14 : 8),
      if ('${saved['revised_from'] ?? ''}'.isNotEmpty)
        Center(
          child: AskodoxStepPill(te ? '${saved['revised_from']} బదులు — పాతది రద్దు' : askodoxFill('Replaces {0} — old one cancelled', [saved['revised_from']]),
              key: const Key('askodoxBillStepsRevised')),
        ),
      if (!scan && (_paidHow == 'online' || _paidHow == 'split'))
        Center(
          child: AskodoxStepPill(askodoxWords(te, 'డబ్బు వచ్చినప్పుడు ఫోన్ చెప్తుంది', 'The phone speaks when the money comes')),
        ),
      if (pending > 0)
        Center(
          child: AskodoxStepPill(
              te
                  ? 'బాకీ ${askodoxStepRupees(pending)}${_dueOn.isEmpty ? '' : ' · ${_dueOn.substring(8)}/${_dueOn.substring(5, 7)} కి గుర్తు'}'
                  : askodoxFill('Due {0}{1}', [askodoxStepRupees(pending), _dueOn.isEmpty ? '' : askodoxFill(' · reminder for {0}/{1}', [_dueOn.substring(8), _dueOn.substring(5, 7)])]),
              kind: 'warn'),
        ),
      if (!scan && (_paidHow == 'online' || _paidHow == 'split') && _upi.isNotEmpty) ...[
        const SizedBox(height: 14),
        Center(
          child: AskodoxQrPoster(
            qrKey: const Key('askodoxBillStepsQr'),
            data: link,
            te: te,
            title: _payee,
            size: 170,
            actions: false,
            fileName: 'askodox-bill-qr',
            footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
            footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
          ),
        ),
      ],
      if ((_paidHow == 'online' || _paidHow == 'split') && _upi.isEmpty)
        TextButton(
          key: const Key('askodoxBillStepsAddUpi'),
          onPressed: () => context.push('/me/payment-methods'),
          child: Text(askodoxWords(te, 'QR చూపడానికి మీ UPI జోడించండి', 'Add your UPI to show a QR')),
        ),
      const SizedBox(height: 18),
      Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 8, children: [
        AskodoxStepRoundAction(
            key: const Key('askodoxBillStepsSend'),
            icon: Icons.send_rounded,
            label: askodoxWords(te, 'WhatsApp కి', 'WhatsApp'),
            color: AskodoxLook.adapt(const Color(0xFF29843E)),
            onTap: _saved == null ? null : _send),
        AskodoxStepRoundAction(
            key: const Key('askodoxBillStepsPrint'),
            icon: Icons.print_rounded,
            label: askodoxWords(te, 'ప్రింట్', 'Print'),
            color: AskodoxLook.adapt(const Color(0xFF463626)),
            onTap: _saved == null ? null : () => askodoxPrintInvoice(context, ref, _saved!, businessId: widget.businessId)),
        AskodoxStepRoundAction(
            key: const Key('askodoxBillStepsPdf'),
            icon: Icons.picture_as_pdf_outlined,
            label: askodoxWords(te, 'PDF షేర్', 'PDF'),
            color: AskodoxLook.accentText,
            onTap: _saved == null ? null : _pdf),
        AskodoxStepRoundAction(
            key: const Key('askodoxBillStepsEdit'),
            icon: Icons.edit_outlined,
            label: askodoxWords(te, 'బిల్లు మార్చు', 'Change'),
            color: askodoxStepWarn,
            onTap: _saved == null ? null : _edit),
      ]),
      if (_paper != null) ...[
        const SizedBox(height: 16),
        AskodoxPaperBill(paper: _paper!, te: te),
      ],
    ]);
  }
}
