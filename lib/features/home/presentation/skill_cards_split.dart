part of 'skill_cards.dart';

// Orders of several customers, said in one go, separated and given to one worker (owner 2026-12-24, his restaurants'
// chicken orders came out as one mixed PDF). Design docs/designs/order-split-card/.

/// What the card may ask about: the item at [item] of [order] has no name, or no quantity.
class AskodoxSplitDoubt {
  const AskodoxSplitDoubt(this.order, this.item, {required this.name});
  final int order;
  final int item;
  final bool name;
}

/// The first thing that is not clear, or null when every item has a name and a quantity.
AskodoxSplitDoubt? askodoxSplitDoubt(List<AskodoxJson> orders) {
  for (final (o, order) in orders.indexed) {
    for (final (i, item) in askodoxPosList(order['items']).indexed) {
      if ('${item['name'] ?? ''}'.trim().isEmpty) return AskodoxSplitDoubt(o, i, name: true);
      final q = item['qty'];
      if (q is! num || q <= 0) return AskodoxSplitDoubt(o, i, name: false);
    }
  }
  return null;
}

String askodoxSplitNum(Object? q) =>
    q is num ? (q == q.roundToDouble() ? '${q.round()}' : q.toString()) : '?';

/// "13 kg" / "13 kg + 2 packet": the total of one customer, unit by unit.
String askodoxSplitTotal(AskodoxJson order) {
  final sums = <String, num>{};
  for (final i in askodoxPosList(order['items'])) {
    final q = i['qty'];
    if (q is num) sums['${i['unit'] ?? ''}'] = (sums['${i['unit'] ?? ''}'] ?? 0) + q;
  }
  String round(num n) => askodoxSplitNum(num.parse(n.toStringAsFixed(3)));
  return [for (final e in sums.entries) '${round(e.value)} ${e.key}'.trim()].join(' + ');
}

/// The words for the bill card: this order's items with their quantities.
String askodoxSplitBillWords(AskodoxJson order) => [
      for (final i in askodoxPosList(order['items'])) '${i['name']} ${askodoxSplitNum(i['qty'])} ${i['unit'] ?? ''}'.trim(),
    ].join(', ');

/// The whole list as a message (a worker without the app).
String askodoxSplitMessage(List<AskodoxJson> orders) => [
      for (final o in orders)
        [
          if ('${o['who'] ?? ''}'.isNotEmpty) '*${o['who']}*',
          for (final i in askodoxPosList(o['items'])) '${i['name']} - ${askodoxSplitNum(i['qty'])} ${i['unit'] ?? ''}'.trim(),
        ].join('\n'),
    ].join('\n\n');

class AskodoxSplitSkillCard extends ConsumerStatefulWidget {
  const AskodoxSplitSkillCard({super.key, required this.businessId, this.said = '', this.before = const [], this.onDone});
  final String businessId;
  final String said;

  /// The person's own messages just before this one ("separate them" speaks of the orders said there).
  final List<String> before;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxSplitSkillCard> createState() => _SplitCardState();
}

class _SplitCardState extends ConsumerState<AskodoxSplitSkillCard> with AutomaticKeepAliveClientMixin {
  final _words = TextEditingController();
  final _answer = TextEditingController();
  List<AskodoxJson> _orders = []; // on the card, before the yes
  List<AskodoxJson> _sent = const []; // on the worker's phone today
  List<AskodoxJson> _workers = const [];
  List<String> _left = const [];
  String _ref = '';
  String _line = '';
  bool _busy = false;
  bool _editing = false;
  bool _again = false; // the same order was sent today: the next yes sends it once more
  bool _reached = true;
  int _version = 0; // the edit boxes are made again after every reading
  String _txn = '';
  Timer? _poll;
  int _looks = 0;
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  // Scrolled away and back it must stay the same list: read again, a changed or sent list would come back as new.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.said.trim().isEmpty) {
        unawaited(_look());
      } else {
        unawaited(_read(widget.said, before: widget.before));
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _words.dispose();
    _answer.dispose();
    super.dispose();
  }

  Future<void> _read(String words, {List<String> before = const []}) async {
    if (words.trim().isEmpty || _busy) return;
    final te = _te;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final d = await _repo.splitRead(widget.businessId, words.trim(),
          before: before, current: _orders, lang: Localizations.localeOf(context).languageCode);
      if (!mounted) return;
      final got = askodoxPosList(d['orders']);
      setState(() {
        _busy = false;
        _workers = askodoxPosList(d['workers']);
        if (d['read'] != true || got.isEmpty) {
          _line = _orders.isEmpty
              ? askodoxWords(te, 'ఆర్డర్ వివరాలు దొరకలేదు. ఎవరికి ఏం, ఎంత కావాలో ఇక్కడ చెప్పండి.',
                  'I could not find the orders. Say here who wants what, and how much.')
              : askodoxWords(te, 'ఆ మార్పు అర్థం కాలేదు. కింద పెట్టెల్లో మార్చండి.', 'I did not get that change. Change it in the boxes below.');
          _editing = _orders.isNotEmpty;
          return;
        }
        final picked = _ref.isNotEmpty && _orders.isNotEmpty; // a worker the person tapped stays
        _orders = _copy(got);
        _left = [for (final x in d['left'] as List? ?? const []) '$x'];
        if (!picked || _workers.every((w) => '${w['ref']}' != _ref)) _ref = '${d['ref'] ?? ''}';
        _editing = false;
        _again = false;
        _words.clear();
        _answer.clear();
        _version++;
        _txn = _newTxn();
        if (d['cut'] == true) {
          _line = askodoxWords(te, 'జాబితా చాలా పెద్దది, కొన్ని ఐటమ్స్ రాలేదు. మిగతావి తర్వాత విడిగా చెప్పండి.',
              'The list is very long and some items are missing. Say the rest separately afterwards.');
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(te);
        });
      }
    }
  }

  static List<AskodoxJson> _copy(List<AskodoxJson> from) => [
        for (final o in from)
          <String, Object?>{
            'who': '${o['who'] ?? ''}',
            'items': [
              for (final i in askodoxPosList(o['items']))
                <String, Object?>{'name': '${i['name'] ?? ''}', 'qty': i['qty'], 'unit': '${i['unit'] ?? ''}'},
            ],
          },
      ];

  /// The card's own rows (never copies: an answer or an edit is written into them).
  static List<AskodoxJson> _items(AskodoxJson order) => (order['items']! as List).cast<AskodoxJson>();

  String _newTxn() => 'split-${widget.businessId}-${DateTime.now().microsecondsSinceEpoch}';

  /// Changed content is a new list; the same content sent again after a broken network is the same list.
  void _change(VoidCallback fn) => setState(() {
        fn();
        _again = false;
        _txn = _newTxn();
      });

  Future<void> _send() async {
    final te = _te;
    if (askodoxSplitDoubt(_orders) != null) {
      setState(() => _line = askodoxWords(te, 'ముందు పైన అడిగింది చెప్పండి.', 'First answer the question above.'));
      return;
    }
    if (_ref.isEmpty) {
      setState(() => _line = askodoxWords(te, 'ఎవరికి పంపాలో నొక్కండి.', 'Tap who it goes to.'));
      return;
    }
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final d = await _repo.splitSend(widget.businessId, _txn, _orders, _ref, again: _again);
      if (!mounted) return;
      final who = '${d['worker'] ?? ''}';
      setState(() {
        _busy = false;
        _sent = askodoxPosList(d['orders']);
        _orders = [];
        _left = const [];
        _reached = d['reached'] == true;
        _line = _reached
            ? askodoxWords(te, '$who ఫోన్‌కి పంపాను.', "Sent to $who's phone.")
            : askodoxWords(te, '$who ఫోన్‌లో ASKODOX లేదు, కాబట్టి మోగదు. WhatsApp లో పంపండి.',
                "$who's phone has no ASKODOX, so it will not ring. Send it on WhatsApp.");
      });
      widget.onDone?.call(_line);
      _watch();
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.code == 'sent_today') {
          _again = true;
          final names = [for (final w in e.extra['who'] as List? ?? const []) if ('$w'.isNotEmpty) '$w'].join(', ');
          _line = askodoxWords(te, '$names ఇదే ఆర్డర్ ఈ రోజు ఇప్పటికే పంపారు. మళ్ళీ పంపాలంటే అవును నొక్కండి.',
              '$names: this same order was already sent today. Tap Yes to send it again.');
        } else {
          _line = e.message(te);
        }
      });
    }
  }

  void _watch() {
    _poll?.cancel();
    _looks = 0;
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(_look()));
  }

  /// Ready / not yet, looked at for 30 minutes; "ready" also comes as a notification.
  Future<void> _look() async {
    if (++_looks > 90) {
      _poll?.cancel();
      return;
    }
    try {
      final d = await _repo.splitToday(widget.businessId);
      if (!mounted) return;
      setState(() {
        _sent = askodoxPosList(d['orders']);
        _workers = askodoxPosList(d['workers']);
      });
      if (_sent.every((o) => o['status'] == 'ready')) {
        _poll?.cancel();
      } else if (_poll == null) {
        _watch();
      }
    } on AskodoxPosException {
      // the next look tries again
    }
  }

  Future<void> _bill(AskodoxJson order) async {
    ref.read(askodoxSkillCardRequestProvider.notifier).state =
        AskodoxSkillCardRequest('shop_new_bill', said: askodoxSplitBillWords(order));
    try {
      await _repo.splitBilled(widget.businessId, '${order['id']}');
      if (mounted) await _look();
    } on AskodoxPosException {
      // only the "already opened" mark is lost
    }
  }

  Future<void> _cancel(AskodoxJson order) async {
    final te = _te;
    final who = '${order['who']}';
    final sure = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxSkillSplitCancel',
        text: askodoxWords(te, '$who ఆర్డర్ వెనక్కి తీసుకోనా? సరిచెయ్యి నొక్కితే మార్చి మళ్ళీ పంపవచ్చు.',
            'Take back the order of $who? Change lets you correct it and send it again.'));
    if (sure != 'yes' && sure != 'edit') return;
    try {
      await _repo.splitCancel(widget.businessId, '${order['id']}');
      if (!mounted) return;
      _change(() {
        _line = askodoxWords(te, '$who ఆర్డర్ వెనక్కి తీసుకున్నాను.', 'Took back the order of $who.');
        if (sure == 'edit') {
          _orders = [..._orders, ..._copy([order])];
          if (_ref.isEmpty) _ref = '${order['ref'] ?? ''}';
          _editing = true;
          _version++;
        }
      });
      await _look();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _line = e.message(te));
    }
  }

  Future<void> _whatsapp() async {
    final te = _te;
    final text = askodoxSplitMessage(_sent);
    final opened = await askodoxOpenOutside(null, Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), source: 'skill_card');
    if (!opened) await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _line = opened
        ? askodoxWords(te, 'WhatsApp తెరిచాను. ఎవరికి పంపాలో అక్కడ ఎంచుకోండి.', 'WhatsApp is open. Choose there who to send it to.')
        : askodoxWords(te, 'WhatsApp తెరుచుకోలేదు. మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open. The message is copied.'));
  }

  Widget _head(String who, String side, {Color? color}) => Container(
        margin: const EdgeInsets.only(top: 10, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: AskodoxLook.accentText.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Expanded(
              child: Text(who.isEmpty ? askodoxWords(_te, 'ఆర్డర్', 'Order') : who,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.text))),
          const SizedBox(width: 8),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: Text(side, textAlign: TextAlign.end, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color ?? AskodoxLook.accentText))),
        ]),
      );

  Widget _box(String key, String value, ValueChanged<String> onChanged, {bool number = false}) => TextFormField(
        key: Key('$key-$_version'),
        initialValue: value,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 12)),
        onChanged: onChanged,
      );

  List<Widget> _orderRows(int o) {
    final order = _orders[o];
    final items = _items(order);
    return [
      if (_editing)
        Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: _box('askodoxSkillSplitWho-$o', '${order['who']}', (v) => _change(() => order['who'] = v.trim())))
      else
        _head('${order['who']}', askodoxSplitTotal(order)),
      for (final (i, item) in items.indexed)
        if (_editing)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Expanded(flex: 5, child: _box('askodoxSkillSplitName-$o-$i', '${item['name']}', (v) => _change(() => item['name'] = v.trim()))),
              const SizedBox(width: 6),
              Expanded(
                  flex: 2,
                  child: _box('askodoxSkillSplitQty-$o-$i', item['qty'] is num ? askodoxSplitNum(item['qty']) : '',
                      (v) => _change(() => item['qty'] = num.tryParse(askodoxLatinDigits(v.trim()))),
                      number: true)),
              const SizedBox(width: 6),
              Expanded(flex: 2, child: _box('askodoxSkillSplitUnit-$o-$i', '${item['unit']}', (v) => _change(() => item['unit'] = v.trim()))),
              IconButton(
                key: Key('askodoxSkillSplitDrop-$o-$i'),
                tooltip: askodoxWords(_te, 'తీసేయి', 'Remove'),
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _change(() {
                  final kept = [...items]..removeAt(i);
                  if (kept.isEmpty) {
                    _orders.removeAt(o);
                  } else {
                    order['items'] = kept;
                  }
                  _version++;
                }),
              ),
            ]),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text('${item['name']}'.isEmpty ? '?' : '${item['name']}', style: const TextStyle(fontSize: 16))),
              const SizedBox(width: 10),
              Text('${askodoxSplitNum(item['qty'])} ${item['unit']}'.trim(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ]),
          ),
    ];
  }

  /// The one thing that is not clear, with ready answers from the same list.
  Widget _question(AskodoxSplitDoubt d) {
    final te = _te;
    final order = _orders[d.order];
    final item = _items(order)[d.item];
    final who = '${order['who']}'.isEmpty ? '' : '${order['who']}: ';
    final names = <String>{
      for (final o in _orders)
        for (final i in askodoxPosList(o['items']))
          if ('${i['name']}'.isNotEmpty) '${i['name']}',
    }.take(6);
    void answer(String said) {
      final value = said.trim();
      if (value.isEmpty) return;
      final number = num.tryParse(askodoxLatinDigits(value));
      if (!d.name && (number == null || number <= 0)) {
        setState(() => _line = askodoxWords(te, 'ఎంతో అంకెల్లో రాయండి. ఉదా: 5', 'Write how much in digits. Example: 5'));
        return;
      }
      _change(() {
        if (d.name) {
          item['name'] = value;
        } else {
          item['qty'] = number;
        }
        _line = '';
        _answer.clear();
        _version++;
      });
    }

    return Container(
      key: const Key('askodoxSkillSplitAsk'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          border: Border.all(color: AskodoxLook.accentText, width: 1.5), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            d.name
                ? askodoxWords(te, '$who${askodoxSplitNum(item['qty'])} ${item['unit']}, ఇది ఏ ఐటమ్?', '$who${askodoxSplitNum(item['qty'])} ${item['unit']} of what?')
                : askodoxWords(te, '$who${item['name']} ఎంత?', '$who${item['name']}: how much?'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (d.name)
          Wrap(spacing: 8, children: [
            for (final n in names)
              ActionChip(
                key: Key('askodoxSkillSplitPick-$n'),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                label: Text(n),
                onPressed: () => answer(n),
              ),
          ]),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: TextField(
              key: const Key('askodoxSkillSplitAnswer'),
              controller: _answer,
              keyboardType: d.name ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(hintText: d.name ? askodoxWords(te, 'ఐటమ్ పేరు', 'Item name') : askodoxWords(te, 'ఉదా: 5', 'Example: 5')),
              onSubmitted: answer,
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('askodoxSkillSplitAnswerOk'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: () => answer(_answer.text),
            child: Text(askodoxWords(te, 'సరే', 'OK')),
          ),
        ]),
      ]),
    );
  }

  Widget _sayBox(String hint) => Row(children: [
        Expanded(
          child: TextField(
            key: const Key('askodoxSkillSplitWords'),
            controller: _words,
            minLines: 1,
            maxLines: 5,
            decoration: InputDecoration(hintText: hint, hintMaxLines: 3),
          ),
        ),
        AskodoxQuestionMic(
            lang: Localizations.localeOf(context).languageCode, followCentre: false, always: true, onText: (w) => unawaited(_read(w))),
        TextButton(
          key: const Key('askodoxSkillSplitRead'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _busy ? null : () => unawaited(_read(_words.text)),
          child: Text(askodoxWords(_te, 'సరే', 'OK')),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    final doubt = askodoxSplitDoubt(_orders);
    return _marketingBox('askodoxSkillSplit', [
      if (_busy) const LinearProgressIndicator(),
      if (_orders.isNotEmpty) ...[
        Text(askodoxWords(te, 'ఆర్డర్లు ఇలా విడదీశాను', 'The orders, separated'), style: _askStyle),
        for (var o = 0; o < _orders.length; o++) ..._orderRows(o),
        if (_left.isNotEmpty && !_editing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                askodoxWords(te, 'ఇవి ఎక్కడివో తెలియలేదు: ${_left.join(', ')}. ముఖ్యమైతే సరిచెయ్యి నొక్కండి.',
                    'I could not place: ${_left.join(', ')}. If it matters, tap Change.'),
                key: const Key('askodoxSkillSplitLeft'),
                style: TextStyle(fontSize: 15, color: AskodoxLook.accentText)),
          ),
        if (_editing) ...[
          const SizedBox(height: 8),
          _sayBox(askodoxWords(te, 'మార్పు చెప్పండి. ఉదా: సాయికి 2 కిలో ఎక్కువ', 'Say the change. Example: 2 kg more for Sai')),
        ],
        if (doubt != null && !_editing) _question(doubt),
        const SizedBox(height: 12),
        if (_workers.isEmpty) ...[
          Text(askodoxWords(te, 'ముందు పనివాళ్ళని షాప్‌లో చేర్చండి.', 'First add your workers to the shop.'), style: const TextStyle(fontSize: 15)),
          TextButton(
            key: const Key('askodoxSkillSplitAddWorker'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => unawaited(context.push('/biz/${widget.businessId}/staff')),
            child: Text(askodoxWords(te, 'పనివాడిని చేర్చు', 'Add a worker')),
          ),
        ] else ...[
          Text(askodoxWords(te, 'ఎవరికి పంపనా?', 'Who does it go to?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          Wrap(spacing: 8, children: [
            for (final w in _workers)
              ChoiceChip(
                key: Key('askodoxSkillSplitWorker-${w['ref']}'),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                showCheckmark: false,
                label: Text('${w['name']}'),
                selected: _ref == '${w['ref']}',
                onSelected: (_) => _change(() => _ref = '${w['ref']}'),
              ),
          ]),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillSplit',
            busy: _busy,
            onYes: () => unawaited(_send()),
            editing: _editing,
            onEdit: () => setState(() {
              _editing = !_editing;
              _version++;
            }),
            onNo: () => setState(() {
              _orders = [];
              _left = const [];
              _editing = false;
              _line = askodoxWords(te, 'సరే, ఏమీ పంపలేదు.', 'Okay, nothing was sent.');
            }),
          ),
        ],
      ],
      if (_sent.isNotEmpty) ...[
        if (_orders.isNotEmpty) const SizedBox(height: 14),
        Text(askodoxWords(te, 'ఈ రోజు పంపినవి', 'Sent today'), style: _askStyle),
        for (final o in _sent) ...[
          _head(
              '${o['who']}'.isEmpty ? askodoxSplitBillWords(o) : '${o['who']}',
              o['status'] == 'ready'
                  ? askodoxWords(te, 'రెడీ', 'Ready')
                  : askodoxWords(te, '${o['worker']} చేస్తున్నారు', '${o['worker']} is on it'),
              color: o['status'] == 'ready' ? AskodoxLook.good : null),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (o['status'] == 'ready')
              TextButton(
                key: Key('askodoxSkillSplitBill-${o['id']}'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => unawaited(_bill(o)),
                child: Text(o['billed'] == true ? askodoxWords(te, 'బిల్లు మళ్ళీ తెరువు', 'Open the bill again') : askodoxWords(te, 'బిల్లు వేయి', 'Make the bill')),
              )
            else
              TextButton(
                key: Key('askodoxSkillSplitTakeBack-${o['id']}'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => unawaited(_cancel(o)),
                child: Text(askodoxWords(te, 'మార్చు / వెనక్కి తీసుకో', 'Change / take back')),
              ),
          ]),
        ],
        if (!_reached)
          FilledButton(
              key: const Key('askodoxSkillSplitWhatsApp'),
              onPressed: () => unawaited(_whatsapp()),
              child: Text(askodoxWords(te, 'WhatsApp లో పంపు', 'Send on WhatsApp'))),
      ],
      if (_orders.isEmpty) ...[
        const SizedBox(height: 8),
        _sayBox(askodoxWords(te, 'ఆర్డర్లు చెప్పండి. ఉదా: సాయి హోటల్ చికెన్ 5 కిలో, రాజు హోటల్ 8 కిలో',
            'Say the orders. Example: Sai Hotel chicken 5 kg, Raju Hotel 8 kg')),
      ],
      _lineText('askodoxSkillSplitLine', _line),
    ]);
  }
}
