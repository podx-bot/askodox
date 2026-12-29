part of 'skill_cards.dart';

/// Owner 2026-12-24 ("are the seller's histories and reports shown when asked?"): old bills and the GST on sales as
/// cards in the chat. They only read: nothing is saved, so there is nothing to say yes to.

const _monthWords = [
  'jan(?:uary)?|జనవరి|जनवरी', 'feb(?:ruary)?|ఫిబ్రవరి|फरवरी', 'march|మార్చి|मार्च', 'april|ఏప్రిల్|अप्रैल',
  'may month|మే నెల|मई', 'june|జూన్|जून', 'july|జూలై|జులై|जुलाई', 'aug(?:ust)?|ఆగస్టు|ఆగస్ట్|अगस्त',
  'sept(?:ember)?|సెప్టెంబర్|सितंबर', 'oct(?:ober)?|అక్టోబర్|अक्टूबर', 'nov(?:ember)?|నవంబర్|नवंबर', 'dec(?:ember)?|డిసెంబర్|दिसंबर',
];

/// The days a sentence names, as `YYYY-MM-DD`; null when it names none. A month or date still to come means the last one.
({String from, String to})? askodoxSaidPeriod(String words, DateTime today) {
  final t = ' ${askodoxLatinDigits(words).toLowerCase().replaceAll(RegExp(r'[,.?!।]'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
  bool has(String re) => RegExp(re).hasMatch(t);
  ({String from, String to}) span(DateTime a, DateTime b) => (from: askodoxPosToday(a), to: askodoxPosToday(b));
  final now = DateTime(today.year, today.month, today.day);
  DateTime back(int days) => DateTime(now.year, now.month, now.day - days);

  for (var m = 1; m <= 12; m++) {
    final name = '(?:${_monthWords[m - 1]})(?![a-z])';
    if (!has(' $name')) continue;
    final said = int.tryParse(RegExp(r' (20\d\d) ').firstMatch(t)?.group(1) ?? '');
    final year = said ?? (m > now.month ? now.year - 1 : now.year);
    final d = RegExp(' (\\d{1,2}) ?(?:st|nd|rd|th|వ|న)? $name').firstMatch(t) ?? RegExp(' $name (\\d{1,2})(?!\\d)').firstMatch(t);
    final day = int.tryParse(d?.group(1) ?? '') ?? 0;
    if (day >= 1 && day <= DateTime(year, m + 1, 0).day) {
      final at = DateTime(year, m, day);
      final past = at.isAfter(now) ? DateTime(year - 1, m, day) : at;
      return span(past, past);
    }
    return span(DateTime(year, m), DateTime(year, m + 1, 0));
  }
  final date = RegExp(r' (\d{1,2}) ?(?:st|nd|rd|th|వ|న)? ?(?:తేదీ|తారీఖు|తారీకు|date|tareekhu|tariku|तारीख)').firstMatch(t);
  final day = int.tryParse(date?.group(1) ?? '') ?? 0;
  if (day >= 1 && day <= 31) {
    var month = DateTime(now.year, day > now.day ? now.month - 1 : now.month);
    while (day > DateTime(month.year, month.month + 1, 0).day) {
      month = DateTime(month.year, month.month - 1); // no 31st that month
    }
    final at = DateTime(month.year, month.month, day);
    return span(at, at);
  }
  const last = '(?:గత|పోయిన|కిందటి|క్రితం|last|previous|gata|poyina|पिछले|पिछला|पिछली)';
  if (has('$last (?:నెల|month|nela|महीने|महीना)')) return span(DateTime(now.year, now.month - 1), DateTime(now.year, now.month, 0));
  if (has('$last (?:వారం|week|vaaram|varam|हफ्ते|हफ्ता)')) {
    final monday = back(now.weekday - 1);
    return span(DateTime(monday.year, monday.month, monday.day - 7), DateTime(monday.year, monday.month, monday.day - 1));
  }
  if (has('(?:మొన్న|monna|day before yesterday|परसों)')) return span(back(2), back(2));
  if (has('(?:నిన్న|ninna|yesterday| कल )')) return span(back(1), back(1));
  final days = RegExp(r' (\d{1,3}) ?(?:రోజు|days?|rojulu|दिन)').firstMatch(t);
  final n = int.tryParse(days?.group(1) ?? '') ?? 0;
  if (n > 0) return span(back(n - 1), now);
  if (has('(?:ఈ ?రోజు|ఇవాళ|ఇవ్వాళ|నేటి|today|ee ?roju|ivala|आज)')) return span(now, now);
  if (has('(?:వారం|this week| week|vaaram|varam|हफ्ते)')) return span(back(now.weekday - 1), now);
  if (has('(?:ఈ నెల|నెల |this month| month|ee nela|महीने)')) return span(DateTime(now.year, now.month), now);
  if (has('(?:ఈ ఏడాది|ఈ సంవత్సరం|this year|is saal|इस साल)')) return span(DateTime(now.year), now);
  return null;
}

/// "బిల్లు నంబర్ 45", "bill no 45", "బిల్లు #A/45": the bill number asked for ('' = none).
String askodoxSaidBillNo(String words) {
  final t = askodoxLatinDigits(words).toLowerCase();
  final m = RegExp(r'(?:నంబర్|నెంబర్|నెంబరు|number|bill no\.?|బిల్లు no\.?|#|नंबर)\s*([a-z0-9]*[/\-]?[a-z0-9/\-]*\d)').firstMatch(t);
  return m?.group(1) ?? '';
}

String _dayLabel(String day) => day.length == 10 ? '${day.substring(8)}/${day.substring(5, 7)}/${day.substring(2, 4)}' : day;

/// Old bills: a day, a month, one number, or what one customer bought. A tap on a bill opens its items under it.
class AskodoxBillsSkillCard extends ConsumerStatefulWidget {
  const AskodoxBillsSkillCard({super.key, required this.businessId, this.said = '', this.customer, this.onSay});
  final String businessId;
  final String said;

  /// Set by the customer card: only this person's bills.
  final AskodoxJson? customer;
  final ValueChanged<String>? onSay;

  @override
  ConsumerState<AskodoxBillsSkillCard> createState() => _BillsCardState();
}

class _BillsCardState extends ConsumerState<AskodoxBillsSkillCard> with AutomaticKeepAliveClientMixin {
  AskodoxJson? _who;
  List<AskodoxJson> _same = const []; // two people the said name fits
  String _from = '', _to = '', _no = '';
  bool _due = false;
  bool _loading = true;
  int _ask = 0; // only the newest question's answer is shown
  AskodoxJson _data = const {};
  int _shown = 6;
  String _openId = '';
  AskodoxJson? _open;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final said = widget.said;
    final period = askodoxSaidPeriod(said, DateTime.now());
    _who = widget.customer;
    _no = askodoxSaidBillNo(said);
    if (_who == null && _no.isEmpty && said.trim().isNotEmpty) {
      try {
        final people = await _repo.customers(widget.businessId);
        final hits = [for (final c in people) (c, askodoxNameHits('${c['name']}', said))];
        final best = hits.fold(0, (m, h) => h.$2 > m ? h.$2 : m);
        final found = best == 0 ? const <AskodoxJson>[] : [for (final h in hits) if (h.$2 == best) h.$1];
        if (found.length == 1) _who = found.first;
        if (found.length > 1) _same = found.take(5).toList();
      } on AskodoxPosException catch (_) {} // the bills themselves still show
    }
    if (!mounted) return;
    if (period != null) {
      _from = period.from;
      _to = period.to;
    } else if (_who == null && _no.isEmpty) {
      final now = DateTime.now();
      _from = askodoxPosToday(DateTime(now.year, now.month, now.day - 29));
      _to = askodoxPosToday(now);
    }
    await _load();
    if (mounted && said.trim().isNotEmpty && _line.isEmpty) widget.onSay?.call(_summary());
  }

  Future<void> _load() async {
    final ask = ++_ask;
    setState(() {
      _loading = true;
      _line = '';
      _shown = 6;
      _openId = '';
      _open = null;
    });
    try {
      final d = await _repo.billHistory(widget.businessId, from: _from, to: _to, due: _due, q: _no, customer: '${_who?['id'] ?? ''}', sums: true);
      if (!mounted || ask != _ask) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } on AskodoxPosException catch (e) {
      if (!mounted || ask != _ask) return;
      setState(() {
        _loading = false;
        _line = e.message(_te);
      });
    }
  }

  List<AskodoxJson> get _bills => askodoxPosList(_data['bills']);
  List<AskodoxJson> get _good => [for (final b in _bills) if (b['status'] == 'issued') b];
  bool get _more => _data['more'] == true;

  String _period() {
    if (_from.isEmpty) return askodoxWords(_te, 'మొత్తం', 'All days');
    return _from == _to ? _dayLabel(_from) : '${_dayLabel(_from)} – ${_dayLabel(_to)}';
  }

  String _summary() {
    final te = _te;
    // The sums over all the bills that fit, also the ones that are not on the phone; an older server does not send them.
    final kinds = askodoxPosMap(askodoxPosMap(_data['sums'])['kinds']);
    int whole(String kind, String what) => askodoxPosInt(askodoxPosMap(kinds[kind])[what]);
    final all = kinds.isNotEmpty;
    final sum = all ? whole('all', 'total_paise') : _good.fold(0, (a, b) => a + askodoxPosInt(b['total_paise']));
    final due = all ? whole('due', 'total_paise') : _good.fold(0, (a, b) => a + askodoxPosInt(b['due_paise']));
    final who = _who == null ? '' : '${_who!['name']}: ';
    if (_bills.isEmpty) return '$who${askodoxWords(te, 'బిల్లులు లేవు.', 'No bills.')}';
    final count = all ? '${whole('all', 'count') - whole('cancelled', 'count')}' : _more ? '${_good.length}+' : '${_good.length}';
    final head = '$who${askodoxWords(te, 'బిల్లులు', 'Bills')} $count, ${askodoxWords(te, 'మొత్తం', 'total')} ${askodoxStepRupees(sum)}.';
    return due > 0 ? '$head ${askodoxWords(te, 'ఇంకా రావాల్సింది', 'Still due')} ${askodoxStepRupees(due)}.' : head;
  }

  void _set(String from, String to) {
    _from = from;
    _to = to;
    _no = '';
    unawaited(_load());
  }

  Future<void> _tap(AskodoxJson b) async {
    final id = '${b['id']}';
    if (_openId == id) return setState(() => _openId = '');
    setState(() {
      _openId = id;
      _open = null;
    });
    try {
      final inv = await _repo.invoice(widget.businessId, id);
      if (mounted && _openId == id) setState(() => _open = inv);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _openId = '';
          _line = e.message(_te);
        });
      }
    }
  }

  Widget _bill(AskodoxJson b) {
    final te = _te;
    final id = '${b['id']}';
    final due = askodoxPosInt(b['due_paise']);
    final name = '${b['customer_name'] ?? ''}'.trim();
    final off = b['status'] != 'issued';
    final labels = askodoxPosMap(_data['labels']);
    final ways = [
      for (final m in (b['modes'] as List? ?? const []))
        m == 'cash' ? askodoxWords(te, 'క్యాష్', 'Cash') : m == 'card' ? askodoxWords(te, 'కార్డ్', 'Card') : '${labels['$m'] ?? m}',
    ].join(' + ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: Key('askodoxSkillBillsRow-$id'),
        onTap: () => unawaited(_tap(b)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(['${b['number']}', if (name.isNotEmpty && _who == null) name].join(' · '),
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, decoration: off ? TextDecoration.lineThrough : null)),
                Text([_dayLabel('${b['local_date']}'), if (off) askodoxWords(te, 'రద్దు', 'Cancelled') else if (ways.isNotEmpty) ways].join(' · '),
                    style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(askodoxStepRupees(askodoxPosInt(b['total_paise'])), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
              if (due > 0 && !off)
                Text('${askodoxWords(te, 'బాకీ', 'Due')} ${askodoxStepRupees(due)}',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AskodoxLook.warnText)),
            ]),
          ]),
        ),
      ),
      if (_openId == id)
        Container(
          key: const Key('askodoxSkillBillsItems'),
          padding: const EdgeInsets.fromLTRB(12, 4, 0, 8),
          child: _open == null
              ? const LinearProgressIndicator()
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final l in askodoxPosList(_open!['lines']))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Expanded(child: Text('${l['name']} × ${askodoxQtyShort(askodoxPosInt(l['qty_milli']))}', style: const TextStyle(fontSize: 14))),
                        Text(askodoxStepRupees(askodoxPosInt(l['total_paise'])), style: const TextStyle(fontSize: 14)),
                      ]),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('askodoxSkillBillsPrint'),
                      onPressed: () => unawaited(context.push('/pos/${widget.businessId}/invoice/$id')),
                      child: Text(askodoxWords(te, 'ప్రింట్ / పంపు', 'Print / send')),
                    ),
                  ),
                ]),
        ),
      Divider(height: 1, color: AskodoxLook.line),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    final now = DateTime.now();
    String day(int back) => askodoxPosToday(DateTime(now.year, now.month, now.day - back));
    final today = day(0);
    final spans = [
      ('today', askodoxWords(te, 'ఈ రోజు', 'Today'), today, today),
      ('yesterday', askodoxWords(te, 'నిన్న', 'Yesterday'), day(1), day(1)),
      ('week', askodoxWords(te, '7 రోజులు', '7 days'), day(6), today),
      ('month', askodoxWords(te, 'ఈ నెల', 'This month'), askodoxPosToday(DateTime(now.year, now.month)), today),
      ('last', askodoxWords(te, 'పోయిన నెల', 'Last month'), askodoxPosToday(DateTime(now.year, now.month - 1)),
          askodoxPosToday(DateTime(now.year, now.month, 0))),
      ('all', askodoxWords(te, 'అన్నీ', 'All'), '', ''),
    ];
    final bills = _bills;
    return _marketingBox('askodoxSkillBills', [
      for (final c in _same)
        if (_who == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton(
              key: Key('askodoxSkillBillsWho-${c['id']}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () {
                _who = c;
                _same = const [];
                if (askodoxSaidPeriod(widget.said, DateTime.now()) == null) _from = _to = '';
                unawaited(_load());
              },
              child: Text(['${c['name']}', '${c['phone'] ?? ''}'].where((s) => s.trim().isNotEmpty).join(' · ')),
            ),
          ),
      Wrap(spacing: 6, runSpacing: 2, children: [
        for (final (id, label, from, to) in spans)
          ChoiceChip(
              key: Key('askodoxSkillBillsSpan-$id'),
              showCheckmark: false,
              label: Text(label),
              selected: _no.isEmpty && _from == from && _to == to,
              onSelected: (_) => _set(from, to)),
        ChoiceChip(
            key: const Key('askodoxSkillBillsDue'),
            showCheckmark: false,
            label: Text(askodoxWords(te, 'బాకీ ఉన్నవి', 'Not fully paid')),
            selected: _due,
            onSelected: (on) {
              _due = on;
              unawaited(_load());
            }),
      ]),
      const SizedBox(height: 8),
      if (_loading)
        const LinearProgressIndicator()
      else ...[
        if (_line.isEmpty) ...[
          Text(_summary(), key: const Key('askodoxSkillBillsSum'), style: _askStyle),
          Text(_no.isNotEmpty ? '${askodoxWords(te, 'బిల్లు నంబర్', 'Bill number')} ${_no.toUpperCase()}' : _period(), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          if (_more)
            Text(askodoxWords(te, 'కొత్త బిల్లులు మాత్రమే చూపించాను. పాతవాటికి నెల పేరు చెప్పండి.', 'Only the newest bills are shown. For older ones, say the month.'),
                key: const Key('askodoxSkillBillsMoreNote'), style: TextStyle(fontSize: 13, color: AskodoxLook.warnText)),
          for (final b in bills.take(_shown)) _bill(b),
          if (bills.length > _shown)
            TextButton(
                key: const Key('askodoxSkillBillsNext'),
                onPressed: () => setState(() => _shown += 20),
                child: Text('${askodoxWords(te, 'ఇంకా చూపించు', 'Show more')} (${bills.length - _shown})')),
        ],
      ],
      _lineText('askodoxSkillBillsLine', _line),
    ]);
  }
}

/// The GST on a month's sales: what the shop's own bills say, and one tap to send it to the accountant (their own
/// WhatsApp, they press send). Never tax advice, never a filing.
class AskodoxGstSkillCard extends ConsumerStatefulWidget {
  const AskodoxGstSkillCard({super.key, required this.businessId, this.shopName = '', this.said = '', this.onSay});
  final String businessId;
  final String shopName;
  final String said;
  final ValueChanged<String>? onSay;

  @override
  ConsumerState<AskodoxGstSkillCard> createState() => _GstCardState();
}

class _GstCardState extends ConsumerState<AskodoxGstSkillCard> with AutomaticKeepAliveClientMixin {
  late DateTime _month;
  AskodoxJson _data = const {};
  bool _loading = true;
  int _ask = 0;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final said = askodoxSaidPeriod(widget.said, now);
    final day = said == null ? now : DateTime.parse(said.from);
    _month = DateTime(day.year, day.month);
    unawaited(_load().then((_) {
      if (mounted && widget.said.trim().isNotEmpty && _line.isEmpty) widget.onSay?.call(_summary());
    }));
  }

  Future<void> _load() async {
    final ask = ++_ask;
    setState(() {
      _loading = true;
      _line = '';
    });
    try {
      final d = await _repo.gstReport(widget.businessId, askodoxPosToday(_month), askodoxPosToday(DateTime(_month.year, _month.month + 1, 0)));
      if (!mounted || ask != _ask) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } on AskodoxPosException catch (e) {
      if (!mounted || ask != _ask) return;
      setState(() {
        _loading = false;
        _line = e.message(_te);
      });
    }
  }

  static String _name(DateTime m) => '${m.month.toString().padLeft(2, '0')}/${m.year}';
  int _of(String key) => askodoxPosInt(askodoxPosMap(_data['b2b'])[key]) + askodoxPosInt(askodoxPosMap(_data['b2c'])[key]);
  static int _taxOf(AskodoxJson r) => ['cgst_paise', 'sgst_paise', 'igst_paise', 'cess_paise'].fold(0, (a, k) => a + askodoxPosInt(r[k]));
  int get _tax => _of('cgst_paise') + _of('sgst_paise') + _of('igst_paise') + _of('cess_paise');

  String _summary() => _tax == 0
      ? '${_name(_month)}: ${askodoxWords(_te, 'GST పడిన బిల్లులు లేవు.', 'no bills with GST.')}'
      : '${_name(_month)}: ${askodoxWords(_te, 'అమ్మకాల మీద GST', 'GST on sales')} ${askodoxStepRupees(_tax)}.';

  List<(String, int)> get _rows => [
        (askodoxWords(_te, 'పన్ను లేకుండా అమ్మకాలు', 'Sales before tax'), _of('taxable_paise')),
        ('CGST', _of('cgst_paise')),
        ('SGST', _of('sgst_paise')),
        if (_of('igst_paise') != 0) ('IGST', _of('igst_paise')),
        if (_of('cess_paise') != 0) ('Cess', _of('cess_paise')),
        (askodoxWords(_te, 'GST నంబర్ ఉన్నవాళ్ళకి (B2B) పన్ను', 'Tax to buyers with a GST number (B2B)'), _taxOf(askodoxPosMap(_data['b2b']))),
        (askodoxWords(_te, 'మిగతా కస్టమర్లకి (B2C) పన్ను', 'Tax to other buyers (B2C)'), _taxOf(askodoxPosMap(_data['b2c']))),
      ];

  Future<void> _send() async {
    final text = [
      if (widget.shopName.isNotEmpty) widget.shopName,
      '${askodoxWords(_te, 'అమ్మకాల GST', 'GST on sales')} ${_name(_month)}',
      for (final (label, paise) in _rows) '$label: ${askodoxStepRupees(paise)}',
      for (final r in askodoxPosList(_data['by_rate']))
        '${askodoxPosInt(r['rate_bp']) / 100}%: ${askodoxStepRupees(askodoxPosInt(r['taxable_paise']))} → ${askodoxStepRupees(_taxOf(r))}',
    ].join('\n');
    if (!await askodoxOpenOutside(null, Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), source: 'skill_card')) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _line = askodoxWords(_te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    final now = DateTime.now();
    final notice = '${_data[te ? 'disclaimer_te' : 'disclaimer'] ?? ''}';
    return _marketingBox('askodoxSkillGst', [
      Wrap(spacing: 6, children: [
        for (var i = 0; i < 4; i++)
          if (DateTime(now.year, now.month - i) case final m)
            ChoiceChip(
                key: Key('askodoxSkillGstMonth-$i'),
                showCheckmark: false,
                label: Text(_name(m)),
                selected: m == _month,
                onSelected: (_) {
                  _month = m;
                  unawaited(_load());
                }),
      ]),
      const SizedBox(height: 8),
      if (_loading)
        const LinearProgressIndicator()
      else if (_data.isNotEmpty) ...[
        Text(_summary(), key: const Key('askodoxSkillGstSum'), style: _askStyle),
        if (_of('taxable_paise') != 0) ...[
          for (final (label, paise) in _rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
                Text(askodoxStepRupees(paise), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ]),
            ),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('askodoxSkillGstSend'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => unawaited(_send()),
              child: Text(askodoxWords(te, 'లెక్కల మనిషికి పంపు', 'Send to my accountant'))),
        ],
        if (notice.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(notice, style: TextStyle(fontSize: 12, color: AskodoxLook.muted))),
        TextButton(
            key: const Key('askodoxSkillGstBig'),
            onPressed: () => unawaited(context.push('/pos/${widget.businessId}/gst')),
            child: Text(askodoxWords(te, 'HSN వారీగా చూడు', 'See it by HSN'))),
      ],
      _lineText('askodoxSkillGstLine', _line),
    ]);
  }
}
