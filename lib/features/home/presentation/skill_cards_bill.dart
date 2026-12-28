part of 'skill_cards.dart';

/// What a bill needs from the shop, read once and kept 5 minutes: the next "2 coffee 3 tea bill" needs no wait (owner
/// 2026-12-23: a whole order in 10-20 seconds). A price changed meanwhile is caught by the saved bill's own total.
class AskodoxBillMenu {
  const AskodoxBillMenu({required this.menu, required this.full, required this.gstShop});
  final List<AskodoxJson> menu;
  final Map<String, AskodoxJson> full;
  final bool gstShop;

  List<AskodoxPosItemRef> get refs =>
      [for (final m in menu) AskodoxPosItemRef.fromJson(m, itemNo: askodoxPosInt(m['item_no']))];

  static final _kept = Expando<Map<String, (DateTime, Future<AskodoxBillMenu>)>>();

  static Future<AskodoxBillMenu> of(AskodoxPosRepository repo, String businessId) {
    final mine = _kept[repo] ??= {};
    final had = mine[businessId];
    if (had != null && DateTime.now().difference(had.$1) < const Duration(minutes: 5)) return had.$2;
    final now = _load(repo, businessId);
    mine[businessId] = (DateTime.now(), now);
    now.then((_) {}, onError: (Object _) {
      mine.remove(businessId);
    });
    return now;
  }

  static Future<AskodoxBillMenu> _load(AskodoxPosRepository repo, String businessId) async {
    // Together, not one after another; without the item details the counter page makes the bill.
    final details = () async {
      try {
        final got = await Future.wait<Object?>(
            [repo.sellableProducts(businessId), repo.combos(businessId), repo.business(businessId)]);
        return (askodoxPosList(got[0]), askodoxPosList(got[1]), askodoxPosMap(got[2]));
      } catch (_) {
        return (const <AskodoxJson>[], const <AskodoxJson>[], const <String, Object?>{});
      }
    }();
    final menu = [
      for (final m in askodoxPosList((await repo.deskMenu(businessId))['items']))
        if (m['buy_only'] != true && m['available'] != false) m,
    ];
    final (items, combos, biz) = await details;
    return AskodoxBillMenu(
      menu: menu,
      // A combo offer is worked out by the counter page: such a shop always goes there.
      full: combos.isEmpty ? {for (final p in items) '${p['id']}': p} : const {},
      gstShop: '${biz['registration_type'] ?? 'unregistered'}' != 'unregistered',
    );
  }
}

final _billWord = RegExp(r'\bbill?u?\b|బిల్|बिल', caseSensitive: false);

/// "బిల్" / a way of paying is in the words: worth reading as a bill on the phone before the AI is asked. [counted]:
/// things with a count ("2 coffee, 3 tea") are worth it too.
bool askodoxMayBeBill(String said, {bool counted = false}) =>
    said.length <= 300 &&
    !askodoxFastIsQuestion(said) &&
    (_billWord.hasMatch(said) || askodoxHearBill(said, const []).pay != null || (counted && askodoxPhraseHasQty(said)));

/// "బిల్లు వెయ్యాలి" and nothing else (maybe the way of paying): no item in the words.
bool askodoxOnlyBillWords(String said) {
  final heard = askodoxHearBill(said, const []);
  return _billWord.hasMatch(said) && heard.order.isEmpty && !heard.unsure;
}

/// Which of the person's shops (indexes, in the given order) get the bill, and the words it starts with. [clear] = the
/// phone is sure without the AI; [empty] = no item was said; [fresh] = the items were said now or just before.
typedef AskodoxBillPlan = ({List<int> shops, String said, bool clear, bool empty, bool fresh});

/// The shop whose own items explain the words best. "Make the bill" alone (phone test 2026-12-24) takes the items said
/// in the messages before it ([before], newest first). No item anywhere = the shops that HAVE items, never an empty one.
AskodoxBillPlan? askodoxBillPlan(String said, List<AskodoxBillMenu?> menus, {List<String> before = const []}) {
  (int, List<int>) fit(String words) {
    final fits = [for (final m in menus) m == null ? 0 : askodoxBillFit(words, m)];
    final best = fits.fold(0, (a, b) => a > b ? a : b);
    return (best, [for (var i = 0; i < fits.length; i++) if (best > 0 && fits[i] == best) i]);
  }

  final (now, shops) = fit(said);
  if (now > 0) return (shops: shops, said: said, clear: now >= askodoxBillFitClear, empty: false, fresh: true);
  final only = askodoxOnlyBillWords(said);
  if (only) {
    for (final (i, earlier) in before.indexed) {
      if (!askodoxMayBeBill(earlier, counted: true)) continue;
      final (best, where) = fit(earlier);
      if (best >= askodoxBillFitClear) {
        return (shops: where, said: '$earlier, $said', clear: true, empty: false, fresh: i == 0);
      }
    }
  }
  final stocked = [for (var i = 0; i < menus.length; i++) if (menus[i]?.menu.isNotEmpty ?? false) i];
  return stocked.isEmpty ? null : (shops: stocked, said: said, clear: only, empty: true, fresh: true);
}

/// Every word is explained by this shop's own items and a way of paying: the bill card opens with no AI call (the
/// shop's free core, before the AI). Any doubt = the AI reads it.
bool askodoxClearBill(String said, AskodoxBillMenu menu) => askodoxHearBill(said, menu.refs).clear;

const askodoxBillFitClear = 1000;

/// How well this shop's items explain the words: [askodoxBillFitClear] = completely, else how many items were heard.
int askodoxBillFit(String said, AskodoxBillMenu menu) {
  final heard = askodoxHearBill(said, menu.refs);
  if (heard.clear) return askodoxBillFitClear;
  return heard.lines.isNotEmpty ? heard.lines.length : (heard.readings.isEmpty ? 0 : heard.readings.first.length);
}

/// The bill open in the chat: "UPI" / "one more tea" / "cancel" said next goes to IT (null = not about the bill).
class AskodoxOpenBill {
  static String? Function(String words)? _hear;
  static Object? _owner;

  static String? hear(String words) => _hear?.call(words);
  static void open(Object owner, String? Function(String words) hear) {
    _owner = owner;
    _hear = hear;
  }

  static void close(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _hear = null;
  }
}

/// "ఏం అమ్మారు?": the items said / tapped and the total; then ONE question, how it is paid: క్యాష్ = the bill at once,
/// UPI = the shop's own QR with the amount here in the chat (అవును = the money came = the bill), బాకీ = the name here.
/// The held 5 seconds, change and cancel are the counter page's green card. Only what a card cannot bill by itself
/// (ask-the-price, rates by quantity, serials, offers) goes to the counter page with the words already in it.
class AskodoxBillSkillCard extends ConsumerStatefulWidget {
  const AskodoxBillSkillCard({super.key, required this.businessId, this.said = '', this.shops = const [], this.sure = true, this.onDone});
  final String businessId;
  final List<AskodoxJson> shops;
  final bool sure;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxBillSkillCard> createState() => _BillCardState();
}

enum _Stage { loading, open, qr, due, billed, closed }

class _BillCardState extends ConsumerState<AskodoxBillSkillCard> with AutomaticKeepAliveClientMixin {
  _Stage _stage = _Stage.loading;
  late String _biz = widget.businessId;
  late bool _sure = widget.sure;
  AskodoxBillMenu? _shop;
  final Map<String, int> _qty = {};
  bool _editing = false;
  String _closedLine = '';
  String _txn = ''; // this card's own bill on the shop's desk
  String _missed = ''; // said, but not one of this shop's items
  List<List<AskodoxHeardLine>> _readings = const [];
  (String, String)? _upiId;
  bool _busy = false;
  bool _failed = false; // the shop's items did not come: never "add your items first"
  String _error = '';
  String _dueId = ''; // the due's bill: however often it is sent, it is one bill
  final _dueName = TextEditingController();
  final _duePhone = TextEditingController();
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    AskodoxOpenBill.close(this);
    _dueName.dispose();
    _duePhone.dispose();
    super.dispose();
  }

  // Scrolled away and back it must stay the same bill: read again, the words would make the bill a second time.
  @override
  bool get wantKeepAlive => true;

  Future<void> _load() async {
    try {
      final got = await AskodoxBillMenu.of(_repo, _biz);
      if (!mounted) return;
      setState(() {
        _shop = got;
        _stage = _Stage.open;
      });
      AskodoxOpenBill.open(this, _heardNext);
      _hear(widget.said);
      _sure = true; // from here the person has seen the shop's name
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _stage = _Stage.open;
        });
      }
    }
  }

  List<AskodoxPosItemRef> get _refs => _shop?.refs ?? const [];
  List<AskodoxJson> get _menu => _shop?.menu ?? const [];
  Map<String, AskodoxJson> get _full => _shop?.full ?? const {};
  bool get _gstShop => _shop?.gstShop ?? false;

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
      _take(heard);
      _readings = heard.readings;
      _missed = [for (final d in heard.doubts) d.phrase, ...heard.unknown].join(', ');
      if (_missed.isNotEmpty) _editing = true; // the shop's items stand ready to tap
    });
    _payWay(heard);
  }

  /// Another of the person's shops: its own items and prices, the same words.
  void _toShop(String id) {
    if (id == _biz) return;
    setState(() {
      _biz = id;
      _sure = false; // a shop just picked: the bill still waits for the way of paying
      _qty.clear();
      _readings = const [];
      _missed = '';
      _upiId = null;
      _stage = _Stage.loading;
    });
    unawaited(_load());
  }

  void _take(AskodoxHeardBill heard) {
    for (final l in heard.lines) {
      _qty[l.item.id] = (_qty[l.item.id] ?? 0) + l.qtyMilli;
    }
    for (final r in heard.removed) {
      _qty.remove(r.id);
    }
  }

  /// Owner 2026-12-16 (voice speed): a clear cash bill said in one go is made at once; 5 s to change it.
  void _payWay(AskodoxHeardBill heard) {
    if (!_sure || _qty.isEmpty || (!heard.clear && heard.lines.isNotEmpty)) return;
    if (heard.pay == 'cash') {
      _cash();
    } else if (heard.pay == 'online') {
      unawaited(_upi());
    } else if (heard.pay == 'due') {
      _due(heard.dueName);
    }
  }

  /// What was said next in the chat. Null = not about this bill.
  String? _heardNext(String words) {
    if (!mounted || _busy || ![_Stage.open, _Stage.qr, _Stage.due].contains(_stage)) return null;
    if (askodoxFastIsQuestion(words)) return null;
    if (askodoxFastIsCancel(words)) {
      _no();
      return _closedLine;
    }
    final te = _te;
    if (_stage == _Stage.qr && _cameWords.hasMatch(words.trim())) {
      _upiCame();
      return askodoxWords(te, 'UPI బిల్లు: $_saidLines', 'UPI bill: $_saidLines');
    }
    final heard = askodoxHearBill(words, _refs);
    final onlyPay = heard.lines.isEmpty && heard.removed.isEmpty && heard.doubts.isEmpty && !heard.unsure && heard.pay != null;
    if (_qty.isEmpty && onlyPay) return null;
    if (!onlyPay && !heard.clear && !(heard.removed.isNotEmpty && heard.doubts.isEmpty)) return null;
    setState(() {
      if (_stage != _Stage.open) _stage = _Stage.open;
      _take(heard);
    });
    final line = '$_saidLines · ${_rs(_total)}';
    _payWay(heard);
    return line;
  }

  static final _cameWords = RegExp(
      r'^(?:(?:డబ్బు|డబ్బులు|మనీ|money|paisa|पैसा|पैसे)\s+)?(?:అవును|వచ్చింది|వచ్చాయి|వచ్చేసింది|వచ్చినాయి|కట్టారు|yes|came|it came|received|avunu|vachindi|vachesindi|हाँ|हां|आ गया|आ गए)[.!]?$',
      caseSensitive: false);

  String get _saidLines => [
        for (final e in _qty.entries)
          if (_item(e.key) case final m?)
            '${askodoxQtyShort(e.value)}${askodoxWeighable('${m['unit'] ?? ''}') ? ' kg' : ''} ${_name(m)}',
      ].join(', ');

  void _cash() => _make('cash');

  void _make(String method) {
    if (!_plain) {
      _toCounter(method);
      return;
    }
    final bill = AskodoxFastBill(
      byVoice: widget.said.trim().isNotEmpty,
      summary: _saidLines,
      method: method,
      lines: [
        for (final e in _qty.entries)
          if (e.value > 0 && _item(e.key) != null)
            AskodoxFastLine(
                id: e.key, name: '${_item(e.key)!['name']}', qtyMilli: e.value, pricePaise: askodoxPosInt(_item(e.key)!['price_paise'])),
      ],
    );
    ref.read(askodoxFastBillDeskProvider(_biz)).make(bill);
    AskodoxOpenBill.close(this);
    setState(() {
      _txn = bill.txn;
      _stage = _Stage.billed;
    });
    widget.onDone?.call(method == 'upi'
        ? askodoxWords(_te, 'UPI బిల్లు: $_saidLines', 'UPI bill: $_saidLines')
        : askodoxWords(_te, 'క్యాష్ బిల్లు: $_saidLines', 'Cash bill: $_saidLines'));
  }

  /// The shop's own QR with this amount, here in the chat. A QR is not a payment: అవును (it came) makes the bill.
  Future<void> _upi() async {
    if (!_plain) {
      _toCounter('upi');
      return;
    }
    setState(() {
      _stage = _Stage.qr;
      _error = '';
      _busy = _upiId == null;
    });
    if (_upiId != null) return;
    (String, String)? found;
    try {
      found = askodoxDefaultUpi(await _repo.myPaymentMethods());
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _upiId = found;
      _busy = false;
    });
  }

  void _upiCame() => _make('upi');

  void _due(String name) {
    if (!_plain) {
      _toCounter('బాకీ $name'.trim());
      return;
    }
    setState(() {
      _stage = _Stage.due;
      _error = '';
      if (name.isNotEmpty) _dueName.text = name;
    });
  }

  Future<void> _dueYes() async {
    final te = _te;
    final name = _dueName.text.trim();
    final typed = askodoxLatinDigits(_duePhone.text).replaceAll(RegExp(r'\D'), '');
    final phone = typed.length > 10 ? typed.substring(typed.length - 10) : typed;
    if (name.isEmpty && phone.length != 10) {
      setState(() => _error = askodoxWords(te, 'ఎవరి బాకీ? పేరు చెప్పండి.', 'Whose due is it? Say the name.'));
      return;
    }
    if (typed.isNotEmpty && phone.length != 10) {
      setState(() => _error = askodoxWords(te, 'ఫోన్ నంబర్‌కి 10 అంకెలు ఉండాలి.', 'A phone number has 10 digits.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final who = await _dueCustomer(name, phone);
      if (who == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      _dueId = _dueId.isEmpty ? askodoxNewTxnId() : _dueId;
      final bill = await _repo.createInvoice(_biz, {
        'client_txn_id': _dueId,
        'customer_id': who.$1,
        'payments': const <AskodoxJson>[],
        'lines': [
          for (final e in _qty.entries) {'product_id': e.key, 'qty_milli': e.value},
        ],
      });
      if (!mounted) return;
      AskodoxOpenBill.close(this);
      final paise = askodoxPosInt(askodoxPosMap(bill['totals'])['grand_total_paise']);
      final line = askodoxWords(te, '${who.$2} బాకీ ${_rs(paise > 0 ? paise : _total)}: $_saidLines',
          '${who.$2} owes ${_rs(paise > 0 ? paise : _total)}: $_saidLines');
      setState(() {
        _busy = false;
        _stage = _Stage.closed;
        _closedLine = line;
      });
      widget.onDone?.call(line);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message(te);
        });
      }
    }
  }

  /// The shop's customer with that number, else the ONE with that name, else a new one: (id, name).
  Future<(String, String)?> _dueCustomer(String name, String phone) async {
    final found = await _repo.customers(_biz, q: phone);
    bool same(AskodoxJson c) {
      final his = '${c['phone'] ?? ''}'.replaceAll(RegExp(r'\D'), '');
      if (phone.isNotEmpty) return his.endsWith(phone);
      return askodoxSoundWords('${c['name'] ?? ''}').join(' ') == askodoxSoundWords(name).join(' ');
    }

    final fits = [for (final c in found) if (same(c)) c];
    if (fits.length == 1) return ('${fits.single['id']}', '${fits.single['name']}');
    if (fits.length > 1 && phone.isEmpty) {
      _error = askodoxWords(_te, 'ఈ పేరుతో ${fits.length} మంది ఉన్నారు. ఫోన్ నంబర్ పెట్టండి.',
          '${fits.length} people have this name. Give the phone number.');
      return null;
    }
    final made = await _repo.addCustomer(_biz, {'name': name.isEmpty ? phone : name, 'phone': phone});
    return ('${made['id']}', name.isEmpty ? phone : name);
  }

  /// The counter page does what a card cannot (QR, బాకీ, prices by quantity ...), with the same items in it.
  void _toCounter(String pay) {
    final say = [_saidLines, pay].where((s) => s.trim().isNotEmpty).join(' ');
    unawaited(context.push('/pos/$_biz/sale?say=${Uri.encodeQueryComponent(say)}'));
  }

  void _no() => setState(() {
        AskodoxOpenBill.close(this);
        _stage = _Stage.closed;
        _closedLine = askodoxWords(_te, 'సరే, ఏమీ మార్చలేదు.', 'Okay, nothing was changed.');
      });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    switch (_stage) {
      case _Stage.loading:
        return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
      case _Stage.closed:
        return _Note(_closedLine, key: const Key('askodoxSkillBillClosed'));
      case _Stage.qr:
        return _frame([_head(te), const SizedBox(height: 10), ..._qr(te)]);
      case _Stage.due:
        return _frame([_head(te), const SizedBox(height: 10), ..._dueRows(te)]);
      case _Stage.billed:
        final desk = ref.watch(askodoxFastBillDeskProvider(_biz));
        if (desk.current?.txn != _txn && !desk.refused.any((b) => b.txn == _txn)) {
          // The next customer's bill has the green card now; this one is only a line in the chat.
          return _Note('$_saidLines · ${_rs(_total)}', key: const Key('askodoxSkillBillDone'));
        }
        return AskodoxFastBillCard(
          key: const Key('askodoxSkillBillFast'),
          businessId: _biz,
          onChange: (bill) => setState(() {
            _qty
              ..clear()
              ..addAll(bill.qty);
            _editing = true;
            _stage = _Stage.open;
            AskodoxOpenBill.open(this, _heardNext);
          }),
        );
      case _Stage.open:
        break;
    }
    if (_failed) {
      return _notCome(te, const AskodoxPosException('network').message(te), () {
        setState(() {
          _failed = false;
          _stage = _Stage.loading;
        });
        unawaited(_load());
      });
    }
    if (_menu.isEmpty) {
      return _Note(
          askodoxWords(te, 'బిల్లుకి ముందు షాప్ ఐటమ్స్ పెట్టాలి. "ఐటమ్స్ పెట్టు" అని చెప్పండి.',
              'Add your shop items first. Say "add items".'),
          key: const Key('askodoxSkillBillNoItems'));
    }
    final big = FilledButton.styleFrom(minimumSize: const Size(48, 58), padding: const EdgeInsets.symmetric(horizontal: 6));
    Widget way(String key, String word, VoidCallback go) => Expanded(
        child: FilledButton(
            key: Key(key),
            style: big,
            onPressed: go,
            child: FittedBox(child: Text(word, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)))));
    return _frame([
      if (widget.shops.length > 1)
        Wrap(spacing: 8, children: [
          for (final s in widget.shops)
            ChoiceChip(
              key: Key('askodoxSkillBillShop-${s['id']}'),
              label: Text('${s['name']}'),
              showCheckmark: false,
              selected: '${s['id']}' == _biz,
              onSelected: (_) => _toShop('${s['id']}'),
            ),
        ])
      else if (widget.shops.length == 1)
        Text('${widget.shops.single['name']}',
            key: const Key('askodoxSkillBillShopName'), style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
      _head(te),
      if (_missed.isNotEmpty)
        Text(askodoxWords(te, 'ఇది మీ ఐటమ్స్‌లో లేదు: $_missed', 'Not in your items: $_missed'),
            key: const Key('askodoxSkillBillMissed'), style: TextStyle(fontSize: 15, color: AskodoxLook.warnText)),
      for (var i = 0; i < _readings.length; i++)
        OutlinedButton(
          key: Key('askodoxSkillBillReading-$i'),
          onPressed: () => setState(() {
            for (final l in _readings[i]) {
              _qty[l.item.id] = l.qtyMilli;
            }
            _readings = const [];
          }),
          child: Text([for (final l in _readings[i]) '${askodoxQtyShort(l.qtyMilli)} ${l.item.name}'].join(', ')),
        ),
      if (_editing || (_qty.isEmpty && _readings.isEmpty)) ...[const SizedBox(height: 10), _editor(te)],
      const SizedBox(height: 12),
      if (_qty.isNotEmpty) ...[
        // The one question of a bill: how is it paid. Each answer finishes it here.
        Row(children: [
          way('askodoxSkillBillYes', askodoxWords(te, 'క్యాష్', 'Cash'), _cash),
          const SizedBox(width: 8),
          way('askodoxSkillBillUpi', 'UPI', () => unawaited(_upi())),
          const SizedBox(width: 8),
          way('askodoxSkillBillDue', askodoxWords(te, 'బాకీ', 'Credit'), () => _due('')),
        ]),
        Row(children: [
          Expanded(
              child: TextButton(
                  key: const Key('askodoxSkillBillEdit'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => setState(() => _editing = !_editing),
                  child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')))),
          Expanded(
              child: TextButton(
                  key: const Key('askodoxSkillBillNo'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: _no,
                  child: Text(askodoxWords(te, 'కాదు', 'No')))),
        ]),
      ],
      if (_editing || _qty.isEmpty)
        TextButton(
          key: const Key('askodoxSkillBillBig'),
          onPressed: () => _toCounter(''),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (కౌంటర్ పేజీ)', 'See it big (counter page)')),
        ),
    ]);
  }

  Widget _frame(List<Widget> rows) => Container(
        key: const Key('askodoxSkillBill'),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: _box,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows),
      );

  Widget _head(bool te) => Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Text(
            _qty.isEmpty
                ? (_readings.isEmpty
                    ? askodoxWords(te, 'ఏం అమ్మారు? చెప్పండి లేదా కింద నొక్కండి.', 'What was sold? Say it or tap below.')
                    : askodoxWords(te, 'వీటిలో ఏది?', 'Which of these?'))
                : _saidLines,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
        if (_total > 0)
          Text(_rs(_total),
              key: const Key('askodoxSkillBillTotal'),
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: AskodoxLook.accentInk)),
      ]);

  List<Widget> _qr(bool te) {
    final upi = _upiId;
    void back() => setState(() => _stage = _Stage.open);
    if (_busy) return const [Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())];
    return [
      if (upi == null)
        OutlinedButton(
          key: const Key('askodoxSkillBillAddUpi'),
          onPressed: () => unawaited(context.push('/me/payment-methods')),
          child: Text(askodoxWords(te, 'QR చూపడానికి మీ UPI జోడించండి', 'Add your UPI to show a QR')),
        )
      else
        Center(
          child: AskodoxQrPoster(
            qrKey: const Key('askodoxSkillBillQr'),
            data: 'upi://pay?pa=${Uri.encodeComponent(upi.$1)}${upi.$2.isEmpty ? '' : '&pn=${Uri.encodeComponent(upi.$2)}'}'
                '&am=${(_total / 100).toStringAsFixed(2)}&cu=INR',
            te: te,
            title: upi.$2.isEmpty ? upi.$1 : upi.$2,
            size: 180,
            actions: false,
            fileName: 'askodox-chat-qr',
            footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
            footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
          ),
        ),
      const SizedBox(height: 10),
      Text(askodoxWords(te, 'డబ్బు వచ్చిందా?', 'Did the money come?'),
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxSkillBillQr',
        yesLabel: askodoxWords(te, 'వచ్చింది', 'It came'),
        editLabel: askodoxWords(te, 'బిల్లు మార్చు', 'Change the bill'),
        noLabel: askodoxWords(te, 'ఇంకా రాలేదు', 'Not yet'),
        onYes: _upiCame,
        onEdit: () => setState(() {
          _editing = true;
          _stage = _Stage.open;
        }),
        onNo: back,
      ),
    ];
  }

  List<Widget> _dueRows(bool te) => [
        TextField(
          key: const Key('askodoxSkillBillDueName'),
          controller: _dueName,
          decoration: InputDecoration(labelText: askodoxWords(te, 'ఎవరి బాకీ? (పేరు)', 'Whose due? (name)')),
        ),
        TextField(
          key: const Key('askodoxSkillBillDuePhone'),
          controller: _duePhone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ నంబర్ (కావాలంటే)', 'Phone number (if you want)')),
        ),
        if (_error.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error, key: const Key('askodoxSkillBillDueError'), style: TextStyle(fontSize: 15, color: AskodoxLook.warnText))),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillBillDue',
          yesLabel: askodoxWords(te, 'బాకీ రాయి', 'Write the credit'),
          editLabel: askodoxWords(te, 'బిల్లు మార్చు', 'Change the bill'),
          noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
          busy: _busy,
          onYes: () => unawaited(_dueYes()),
          onEdit: () => setState(() {
            _editing = true;
            _stage = _Stage.open;
          }),
          onNo: () => setState(() => _stage = _Stage.open),
        ),
      ];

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
