part of 'skill_cards.dart';

// Orders & delivery agent (design agents-chat-first section 13): the shop's running orders one at a time, and a delivery
// sent from one spoken line.

/// What an order needs next: accept / ready / ride / out / served / money (it leaves, or has left, and money may be
/// due) / page (somebody must be chosen on the page, or a print order) / none. [stage] = where a yes moves it.
({String kind, String stage}) askodoxOrderStep(AskodoxJson o) {
  if (o['print'] is Map) return (kind: 'page', stage: '');
  final kind = '${o['kind']}', stage = '${o['stage']}';
  final due = askodoxOrderDue(o) > 0;
  final rider = '${o['assignee'] ?? ''}'.isNotEmpty;
  switch (stage) {
    case 'placed':
      return (kind: 'accept', stage: 'accepted');
    case 'accepted' || 'preparing':
      return kind == 'delivery' && !rider && o['track'] is! Map ? (kind: 'ride', stage: '') : (kind: 'ready', stage: 'ready');
    case 'ready' || 'packed':
      if (kind == 'takeaway') return (kind: 'money', stage: 'handed');
      if (kind == 'dine_in') return (kind: 'served', stage: 'served');
      if (rider) return (kind: 'out', stage: 'out_for_delivery');
      return o['track'] is Map ? (kind: 'page', stage: '') : (kind: 'ride', stage: '');
    case 'out_for_delivery':
      return (kind: 'money', stage: 'delivered');
    case 'handed' || 'served' || 'delivered':
      return due ? (kind: 'money', stage: '') : (kind: 'none', stage: '');
  }
  return (kind: 'none', stage: '');
}

/// The money still to come on an order (the bill's balance, else the estimate).
int askodoxOrderDue(AskodoxJson o) => o['due_paise'] is num
    ? askodoxPosInt(o['due_paise'])
    : o['invoice'] is Map
        ? askodoxPosInt((o['invoice'] as Map)['balance_paise'])
        : askodoxPosInt(o['estimate_paise']);

/// The token written on a counter order ("Token 5. ..."), or ''.
String askodoxOrderToken(AskodoxJson o) => RegExp(r'^Token (\d+)\.').firstMatch('${o['notes'] ?? ''}')?.group(1) ?? '';

/// The orders that need the shop, in the order they are asked: a said token first, then new ones, oldest first.
List<AskodoxJson> askodoxOrdersToAsk(List<AskodoxJson> orders, {String said = '', Set<String> skipped = const {}}) {
  final token = RegExp(r'(?:token|టోకెన్|टोकन)\D{0,6}(\d+)', caseSensitive: false).firstMatch(askodoxLatinDigits(said))?.group(1) ?? '';
  int rank(AskodoxJson o) => token.isNotEmpty && askodoxOrderToken(o) == token ? 0 : (o['stage'] == 'placed' ? 1 : 2);
  return [
    for (final o in orders)
      if (!skipped.contains('${o['id']}:${o['stage']}') && askodoxOrderStep(o).kind != 'none') o,
  ]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : '${a['placed_at']}'.compareTo('${b['placed_at']}');
    });
}

/// "వచ్చిన ఆర్డర్లు": one order at a time with its next step as ONE question. అవును does it, సరిచెయ్యి = the minutes, the items
/// that are finished, or how the money came; కాదు = not now (a new order is turned down only after a reason is picked).
class AskodoxOrdersSkillCard extends ConsumerStatefulWidget {
  const AskodoxOrdersSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxOrdersSkillCard> createState() => _OrdersCardState();
}

class _OrdersCardState extends ConsumerState<AskodoxOrdersSkillCard> {
  List<AskodoxJson> _orders = const [];
  final Set<String> _skipped = {};
  final Set<String> _finished = {};
  bool _loaded = false;
  AskodoxPosException? _failed;
  bool _busy = false;
  bool _editing = false;
  bool _refusing = false;
  int _minutes = 10;
  String _way = '';
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool keepLine = false}) async {
    try {
      final d = await _repo.deskOrders(widget.businessId);
      if (!mounted) return;
      setState(() {
        _orders = askodoxPosList(d['orders']);
        _loaded = true;
        _failed = null;
        _editing = false;
        _refusing = false;
        _finished.clear();
        _minutes = 10;
        _way = '';
        if (!keepLine) _line = '';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          // Orders already on the card stay; a card that never got its answer says so.
          if (!_loaded) _failed = e;
          _line = e.message(_te);
        });
      }
    }
  }

  /// One change, then the orders are read again (somebody else may have moved them meanwhile).
  Future<void> _do(Future<String> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    var line = '';
    try {
      line = await action();
      if (mounted && line.isNotEmpty) widget.onDone?.call(line);
    } on AskodoxPosException catch (e) {
      line = mounted ? e.message(_te) : '';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _line = line;
    });
    await _load(keepLine: true);
  }

  String _who(AskodoxJson o) {
    final te = _te;
    final token = askodoxOrderToken(o);
    final table = '${o['table_name'] ?? ''}';
    final name = '${o['customer_name'] ?? ''}';
    return [
      switch ('${o['kind']}') {
        'dine_in' => table.isEmpty ? askodoxWords(te, 'టేబుల్', 'Table') : askodoxWords(te, 'టేబుల్ $table', 'Table $table'),
        'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
        _ => askodoxWords(te, 'పార్సిల్', 'Parcel'),
      },
      if (token.isNotEmpty) askodoxWords(te, 'టోకెన్ $token', 'Token $token'),
      if (name.isNotEmpty) name,
    ].join(' · ');
  }

  /// How the money came: what was tapped, else the customer's own choice, else cash.
  String _wayOf(AskodoxJson o) => _way.isNotEmpty ? _way : (o['pay_choice'] == 'online' ? 'upi' : 'cash');

  String _ask(AskodoxJson o, ({String kind, String stage}) step) {
    final te = _te;
    final due = askodoxStepRupees(askodoxOrderDue(o));
    final paid = askodoxOrderDue(o) <= 0;
    final way = switch (_wayOf(o)) { 'upi' => 'UPI', _ => askodoxWords(te, 'క్యాష్', 'cash') };
    final later = _wayOf(o) == 'later';
    return switch (step.kind) {
      'accept' => askodoxWords(te, 'ఈ ఆర్డర్ తీసుకోవాలా? $_minutes నిమిషాల్లో రెడీ అని కస్టమర్‌కి చెప్తాను.',
          'Take this order? I will tell the customer it is ready in $_minutes minutes.'),
      'ready' => askodoxWords(te, 'రెడీ అయిందా?', 'Is it ready?'),
      'ride' => askodoxWords(te, 'ఎవరు తీసుకెళ్తారో మన డెలివరీ వాళ్ళని అడగనా?', 'Shall I ask our delivery people who can take it?'),
      'out' => askodoxWords(te, '${o['assignee']} కి ఇచ్చారా?', 'Given to ${o['assignee']}?'),
      'served' => askodoxWords(te, 'వడ్డించారా?', 'Served?'),
      'money' when step.stage == 'handed' => paid || later
          ? askodoxWords(te, 'కస్టమర్‌కి ఇచ్చారా?', 'Given to the customer?')
          : askodoxWords(te, 'ఇచ్చి $due $way తీసుకున్నారా?', 'Given, and $due $way taken?'),
      'money' when step.stage == 'delivered' => paid || later
          ? askodoxWords(te, 'డెలివరీ అయిందా?', 'Delivered?')
          : askodoxWords(te, 'డెలివరీ అయి $due $way వచ్చిందా?', 'Delivered, and $due $way received?'),
      'money' => askodoxWords(te, '$due $way వచ్చిందా?', 'Was $due $way received?'),
      _ => o['print'] is Map
          ? askodoxWords(te, 'ఇది ప్రింట్ ఆర్డర్. ఆర్డర్ల పేజీలో ప్రింట్ చేయండి.', 'This is a print order. Print it from the orders page.')
          : askodoxWords(te, 'ఇంకా ఎవరూ ఒప్పుకోలేదు. ఆర్డర్ల పేజీలో మనిషిని ఎంచుకోండి.', 'Nobody has said yes so far. Choose a person on the orders page.'),
    };
  }

  Future<void> _yes(AskodoxJson o, ({String kind, String stage}) step) async {
    final te = _te;
    final id = '${o['id']}', biz = widget.businessId;
    final items = askodoxPosList(o['items']).where((i) => i['status'] != 'unavailable').toList();
    if (step.kind == 'accept' && items.every((i) => _finished.contains('${i['product_id']}'))) {
      setState(() => _refusing = true); // nothing left to give = turning it down, which needs its own answer
      return;
    }
    await _do(() async {
      switch (step.kind) {
        case 'accept':
          await _repo.deskConfirm(biz, id, {for (final i in items) '${i['product_id']}': !_finished.contains('${i['product_id']}')});
          await _repo.deskNotReady(biz, id, minutes: _minutes);
          return askodoxWords(te, '${_who(o)}: తీసుకున్నాం.', '${_who(o)}: taken.');
        case 'ride':
          await _repo.deskRide(biz, id);
          return askodoxWords(te, '${_who(o)}: డెలివరీ వాళ్ళని అడిగాను.', '${_who(o)}: asked our delivery people.');
        case 'money':
          final due = askodoxOrderDue(o);
          final way = _wayOf(o);
          final take = due > 0 && way != 'later';
          // A delivery whose money is taken is closed by the money itself (server `_money_in`), like the orders page.
          if (step.stage.isNotEmpty && !(step.stage == 'delivered' && take)) await _repo.deskAdvance(biz, id, step.stage);
          if (!take) return askodoxWords(te, '${_who(o)}: అయింది.', '${_who(o)}: done.');
          final billed = o['invoice'] is Map;
          final out = await _repo.deskBill(biz, id, [if (billed) {'method': way, 'amount_paise': due}], payFull: billed ? '' : way);
          final total = askodoxPosInt(askodoxPosMap(out['invoice'])['total_paise']);
          final got = !billed && total > 0 ? total : due; // tax may add to the estimate
          if (mounted) ref.read(askodoxMoneySaidProvider)(cash: way == 'cash' ? got : 0, online: way == 'cash' ? 0 : got);
          return askodoxWords(te, '${_who(o)}: ${askodoxStepRupees(got)} వచ్చింది.', '${_who(o)}: ${askodoxStepRupees(got)} received.');
        default:
          await _repo.deskAdvance(biz, id, step.stage);
          return askodoxWords(te, '${_who(o)}: అయింది.', '${_who(o)}: done.');
      }
    });
  }

  void _skip(AskodoxJson o) => setState(() {
        _skipped.add('${o['id']}:${o['stage']}');
        _editing = false;
        _refusing = false;
        _finished.clear();
        _way = '';
        _minutes = 10;
        _line = '';
      });

  Future<void> _refuse(AskodoxJson o, String reason) => _do(() async {
        await _repo.deskReject(widget.businessId, '${o['id']}', reason);
        return askodoxWords(_te, '${_who(o)}: తీసుకోలేదు, కస్టమర్‌కి చెప్పాను.', '${_who(o)}: turned down, the customer is told.');
      });

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final ask = askodoxOrdersToAsk(_orders, said: widget.said, skipped: _skipped);
    final o = ask.firstOrNull;
    final fresh = _orders.where((x) => x['stage'] == 'placed').length;
    if (_failed case final e? when !_loaded) {
      return _notCome(te, e.message(te), () {
        setState(() {
          _failed = null;
          _line = '';
        });
        unawaited(_load());
      }, retry: e.retryable);
    }
    return Container(
      key: const Key('askodoxSkillOrders'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!_loaded) const LinearProgressIndicator(),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_line, key: const Key('askodoxSkillOrdersLine'), style: TextStyle(fontSize: 15, color: AskodoxLook.accentText))),
        if (_loaded && o == null)
          Text(
              _skipped.isNotEmpty && _orders.isNotEmpty
                  ? askodoxWords(te, 'మిగతా ఆర్డర్లు అన్నీ చూశాం.', 'You have seen all the orders.')
                  : askodoxWords(te, 'ఇప్పుడు ఆర్డర్లు లేవు.', 'No orders right now.'),
              key: const Key('askodoxSkillOrdersNone'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (o != null) ..._order(o, te, fresh, ask.length),
        Row(children: [
          Expanded(
            child: TextButton(
              key: const Key('askodoxSkillOrdersAgain'),
              onPressed: _busy
                  ? null
                  : () {
                      _skipped.clear();
                      unawaited(_load());
                    },
              child: Text(askodoxWords(te, 'మళ్ళీ చూడు', 'Look again')),
            ),
          ),
          Expanded(
            child: TextButton(
              key: const Key('askodoxSkillOrdersBig'),
              onPressed: () => unawaited(context.push('/desk/${widget.businessId}')),
              child: Text(askodoxWords(te, 'పెద్దగా చూడు', 'See it big')),
            ),
          ),
        ]),
      ]),
    );
  }

  List<Widget> _order(AskodoxJson o, bool te, int fresh, int left) {
    final step = askodoxOrderStep(o);
    final due = askodoxOrderDue(o);
    final canEdit = step.kind == 'accept' || (step.kind == 'money' && due > 0);
    return [
      Text(
          fresh > 0
              ? askodoxWords(te, 'కొత్తవి $fresh · మొత్తం $left', '$fresh new · $left in all')
              : askodoxWords(te, 'నడుస్తున్న ఆర్డర్లు $left', '$left running orders'),
          style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      Text(_who(o), key: Key('askodoxSkillOrdersOrder-${o['id']}'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      const SizedBox(height: 4),
      for (final i in askodoxPosList(o['items']))
        if (step.kind == 'accept' && _editing)
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              key: Key('askodoxSkillOrdersItem-${i['product_id']}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: !_finished.contains('${i['product_id']}'),
              title: Text('${i['name']} × ${i['qty']}', style: const TextStyle(fontSize: 16)),
              onChanged: (v) => setState(() => v == true ? _finished.remove('${i['product_id']}') : _finished.add('${i['product_id']}')),
            ),
          )
        else
          Text('${i['name']} × ${i['qty']}${'${i['note'] ?? ''}'.isEmpty ? '' : ' (${i['note']})'}',
              style: TextStyle(
                  fontSize: 16,
                  decoration:
                      i['status'] == 'unavailable' || _finished.contains('${i['product_id']}') ? TextDecoration.lineThrough : null)),
      if (o['kind'] == 'delivery' && '${o['address'] ?? ''}'.isNotEmpty)
        Text('${o['address']}', style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
      Text(askodoxStepRupees(askodoxPosInt(o['estimate_paise'])), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
      const SizedBox(height: 6),
      if (_refusing) ...[
        Text(askodoxWords(te, 'ఎందుకు తీసుకోవడం లేదు? కస్టమర్‌కి ఇదే చెప్తాను.', 'Why not? I will tell the customer this.'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (key, label) in [
            ('finished', askodoxWords(te, 'ఐటమ్స్ అయిపోయాయి', 'Items are finished')),
            ('busy', askodoxWords(te, 'ఇప్పుడు చాలా రద్దీగా ఉంది', 'Too busy right now')),
            ('closed', askodoxWords(te, 'షాప్ మూసేశాం', 'The shop is closed')),
          ])
            OutlinedButton(
              key: Key('askodoxSkillOrdersWhy-$key'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _busy ? null : () => unawaited(_refuse(o, label)),
              child: Text(label),
            ),
          TextButton(
            key: const Key('askodoxSkillOrdersLater'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => _skip(o),
            child: Text(askodoxWords(te, 'తర్వాత చూస్తాను', 'I will see later')),
          ),
        ]),
      ] else ...[
        Text(_ask(o, step), key: const Key('askodoxSkillOrdersAsk'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (step.kind == 'accept' && _editing) ...[
          const SizedBox(height: 4),
          Text(askodoxWords(te, 'అయిపోయిన ఐటమ్ టిక్ తీసేయండి.', 'Untick the items that have run out.'), style: TextStyle(color: AskodoxLook.muted)),
          Wrap(spacing: 8, children: [
            for (final m in const [5, 10, 15, 20, 30, 45])
              ChoiceChip(
                key: Key('askodoxSkillOrdersMin-$m'),
                label: Text('$m'),
                selected: _minutes == m,
                onSelected: (_) => setState(() => _minutes = m),
              ),
          ]),
        ],
        if (step.kind == 'money' && due > 0 && _editing)
          Wrap(spacing: 8, children: [
            for (final (way, label) in [
              ('cash', askodoxWords(te, 'క్యాష్', 'Cash')),
              ('upi', 'UPI'),
              if (step.stage.isNotEmpty) ('later', askodoxWords(te, 'డబ్బు తర్వాత', 'Pay later')),
            ])
              ChoiceChip(
                key: Key('askodoxSkillOrdersWay-$way'),
                label: Text(label),
                selected: _wayOf(o) == way,
                onSelected: (_) => setState(() => _way = way),
              ),
          ]),
        const SizedBox(height: 10),
        if (step.kind == 'page')
          OutlinedButton(
            key: const Key('askodoxSkillOrdersNext'),
            onPressed: () => _skip(o),
            child: Text(askodoxWords(te, 'తర్వాతి ఆర్డర్', 'Next order')),
          )
        else
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillOrders',
            busy: _busy,
            // Taking an order and an amount are proposals (they may be changed); "is it ready?" is a plain question.
            yesLabel: canEdit ? null : askodoxWords(te, 'అవును', 'Yes'),
            editLabel: canEdit ? null : askodoxWords(te, 'ఆర్డర్ తెరువు', 'Open the order'),
            noLabel: step.kind == 'accept'
                ? askodoxWords(te, 'తీసుకోను', 'Refuse')
                : canEdit
                    ? null
                    : step.kind == 'ride'
                        ? askodoxWords(te, 'వద్దు', 'No')
                        : askodoxWords(te, 'ఇంకా లేదు', 'Not yet'),
            onYes: () => unawaited(_yes(o, step)),
            // Nothing to change on a plain step in the card = the order itself, on its page.
            editing: canEdit && _editing,
            onEdit: () => canEdit ? setState(() => _editing = !_editing) : unawaited(context.push('/desk/${widget.businessId}')),
            onNo: () => step.kind == 'accept' ? setState(() => _refusing = true) : _skip(o),
          ),
      ],
    ];
  }
}

/// "ఉయ్యూరు కి కేక్ పంపు, 250 తీసుకో": the one line read into what / where / how much; అవును = the shop's free delivery
/// people are asked one by one, and the card says who is going.
class AskodoxSendSkillCard extends ConsumerStatefulWidget {
  const AskodoxSendSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxSendSkillCard> createState() => _SendCardState();
}

class _SendCardState extends ConsumerState<AskodoxSendSkillCard> {
  final _words = TextEditingController();
  final _item = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _fee = TextEditingController();
  final _collect = TextEditingController();
  num? _km;
  num? _minutes;
  bool _read = false;
  bool _editing = false;
  bool _busy = false;
  bool _no = false;
  AskodoxJson? _job;
  String _line = '';
  Timer? _poll;
  int _looks = 0;
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    if (widget.said.trim().isNotEmpty) unawaited(_readLine(widget.said));
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_words, _item, _from, _to, _fee, _collect]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _money(Object? paise) {
    final p = askodoxPosInt(paise);
    return p <= 0 ? '' : (p % 100 == 0 ? '${p ~/ 100}' : (p / 100).toStringAsFixed(2));
  }

  static int _paise(TextEditingController c) => ((num.tryParse(c.text.trim()) ?? 0) * 100).round();

  Future<void> _readLine(String words) async {
    if (words.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final d = await _repo.deliveryDraft(widget.businessId, words.trim());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _item.text = '${d['item'] ?? ''}';
        _from.text = '${d['from'] ?? ''}';
        _to.text = '${d['to'] ?? ''}';
        _fee.text = _money(d['fee_paise']);
        _collect.text = _money(d['collect_paise']);
        _km = d['km'] as num?;
        _minutes = d['minutes'] as num?;
        _read = _to.text.trim().isNotEmpty;
        if (!_read) _line = askodoxWords(_te, 'ఎక్కడికి పంపాలో చెప్పండి. ఉదా: "ఉయ్యూరుకి కేక్ పంపు".', 'Say where it goes. Example: "send a cake to Uyyuru".');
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

  Future<void> _send() async {
    final te = _te;
    if (_to.text.trim().isEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxWords(te, 'ఎక్కడికి పంపాలో రాయండి.', 'Write where it goes.');
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final job = await _repo.deliveryCreate(widget.businessId, {
        'from': _from.text.trim(),
        'to': _to.text.trim(),
        'item': _item.text.trim(),
        'fee_paise': _paise(_fee),
        'collect_paise': _paise(_collect),
        if (_km != null) 'km': _km,
        if (_minutes != null) 'minutes': _minutes,
        'ask': 'auto',
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _job = job;
        _line = '';
      });
      widget.onDone?.call(_state(job));
      if (job['status'] == 'asking') _poll = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_look()));
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.code == 'nobody'
              ? askodoxWords(te, 'ఇప్పుడు ఎవరూ ఖాళీగా లేరు. డెలివరీ పేజీలో మనిషిని ఎంచుకోండి.', 'Nobody is free right now. Choose a person on the delivery page.')
              : e.message(te);
        });
      }
    }
  }

  /// Who said yes; looked at for 5 minutes only, the page shows the rest.
  Future<void> _look() async {
    if (++_looks > 60) {
      _poll?.cancel();
      return;
    }
    try {
      final job = (await _repo.deliveryJobs(widget.businessId)).where((j) => j['id'] == _job?['id']).firstOrNull;
      if (!mounted || job == null) return;
      setState(() => _job = job);
      if (job['status'] != 'asking') _poll?.cancel();
    } on AskodoxPosException {
      // the next look tries again
    }
  }

  String _state(AskodoxJson job) {
    final who = '${job['assignee_label'] ?? ''}';
    final label = '${job['label'] ?? ''}';
    return switch ('${job['status']}') {
      'given' => askodoxWords(_te, '$label: $who వెళ్తున్నారు.', '$label: $who is going.'),
      'picked' => askodoxWords(_te, '$label: $who తీసుకుని బయలుదేరారు.', '$label: $who has picked it up.'),
      'done' => askodoxWords(_te, '$label: డెలివరీ అయింది.', '$label: delivered.'),
      'cancelled' => askodoxWords(_te, '$label: రద్దు అయింది.', '$label: cancelled.'),
      _ => askodoxWords(_te, '$label: ఎవరు వెళ్తారో ఒక్కొక్కరిని అడుగుతున్నాను...', '$label: asking who can go, one by one...'),
    };
  }

  Widget _field(TextEditingController c, String key, String label, {bool money = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextField(
          key: Key(key),
          controller: c,
          keyboardType: money ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(labelText: label, prefixText: money ? '₹' : null),
          // A changed place makes the worked-out road distance wrong.
          onChanged: (_) => setState(() {
            if (c == _from || c == _to) _km = _minutes = null;
          }),
        ),
      );

  Widget _fact(String label, String value) => value.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
            const SizedBox(width: 12),
            Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          ]),
        );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_no) return _Note(askodoxWords(te, 'సరే, ఏమీ పంపలేదు.', 'Okay, nothing was sent.'), key: const Key('askodoxSkillSendNo-done'));
    final job = _job;
    String rs(TextEditingController c) => _paise(c) > 0 ? askodoxStepRupees(_paise(c)) : '';
    return Container(
      key: const Key('askodoxSkillSend'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (job != null)
          Text(_state(job), key: const Key('askodoxSkillSendState'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))
        else if (!_read) ...[
          Text(askodoxWords(te, 'ఏం, ఎక్కడికి పంపాలి?', 'What goes where?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxSkillSendWords'),
            controller: _words,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(hintText: askodoxWords(te, 'ఉయ్యూరుకి కేక్ పంపు, 250 రూపాయలు', 'cake to Uyyuru, 250 rupees')),
            onSubmitted: (w) => unawaited(_readLine(w)),
          ),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('askodoxSkillSendRead'),
              onPressed: _busy ? null : () => unawaited(_readLine(_words.text)),
              child: Text(askodoxWords(te, 'చూపించు', 'Show'))),
        ] else ...[
          Text(askodoxWords(te, 'ఇలా పంపనా?', 'Send it like this?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          if (_editing) ...[
            _field(_item, 'askodoxSkillSendItem', askodoxWords(te, 'ఏమిటి', 'What')),
            _field(_from, 'askodoxSkillSendFrom', askodoxWords(te, 'ఎక్కడి నుంచి (ఖాళీ = షాప్)', 'From (empty = shop)')),
            _field(_to, 'askodoxSkillSendTo', askodoxWords(te, 'ఎక్కడికి', 'To')),
            _field(_fee, 'askodoxSkillSendFee', askodoxWords(te, 'వెళ్ళేవాళ్ళకి', 'Fee for the rider'), money: true),
            _field(_collect, 'askodoxSkillSendCollect', askodoxWords(te, 'కస్టమర్ దగ్గర తీసుకోవాల్సింది', 'Collect from the customer'), money: true),
          ] else ...[
            _fact(askodoxWords(te, 'ఏమిటి', 'What'), _item.text),
            _fact(askodoxWords(te, 'ఎక్కడి నుంచి', 'From'), _from.text.trim().isEmpty ? askodoxWords(te, 'షాప్', 'Shop') : _from.text),
            _fact(askodoxWords(te, 'ఎక్కడికి', 'To'), _to.text),
            if (_km != null) _fact(askodoxWords(te, 'దూరం', 'Distance'), askodoxWords(te, '$_km కి.మీ', '$_km km')),
            _fact(askodoxWords(te, 'వెళ్ళేవాళ్ళకి', 'Fee for the rider'), rs(_fee)),
            _fact(askodoxWords(te, 'కస్టమర్ దగ్గర తీసుకోవాల్సింది', 'Collect from the customer'), rs(_collect)),
          ],
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillSend',
            busy: _busy,
            onYes: () => unawaited(_send()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() => _no = true),
          ),
        ],
        if (_busy && !_read) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillSendLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillSendBig'),
          onPressed: () => unawaited(context.push('/pos/${widget.businessId}/deliveries')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (డెలివరీ పేజీ)', 'See it big (delivery page)')),
        ),
      ]),
    );
  }
}
