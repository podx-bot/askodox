part of 'skill_cards.dart';

// Staff agent (design agents-chat-first section 13): today's attendance said in one line, and salary / advance given.

/// The people whose name fits [words] best (every one of them when several fit as well).
List<AskodoxJson> _bestNamed(List<AskodoxJson> people, String words) {
  final hits = [for (final p in people) (p, askodoxNameHits('${p['name']}', words))];
  final best = hits.fold(0, (m, h) => h.$2 > m ? h.$2 : m);
  return best == 0 ? const [] : [for (final h in hits) if (h.$2 == best) h.$1];
}

/// What one said word means for attendance: P / A / half / leave, 'all', 'except', or ''.
String _attendanceWord(String w) {
  bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(w);
  if (has(r'^(తప్ప|మినహా|except|but|छोड़कर|सिवाय)')) return 'except';
  if (has(r'^(అందరూ|అందరు|అంతా|all$|everyone|everybody|सब|सभी)')) return 'all';
  if (has(r'^(సెలవు|లీవ్|leave|holiday|छुट्टी)')) return 'leave';
  if (has(r'^(సగం|హాఫ్|half|आधा|आधे)')) return 'half';
  if (has(r'^(రాలే|రాలా|ఆబ్సెంట్|అబ్సెంట్|absent|not$|didn|hasn|नहीं|raledu|raaledu)')) return 'A';
  if (has(r'^(వచ్చ|వచ్చే|ప్రజెంట్|came|come$|present|here$|आए|आया|आयी|आई|vachch|vacch)')) return 'P';
  return '';
}

/// Attendance said in one line -> staff ref: status. "రవి, సుజాత వచ్చారు, కిరణ్ రాలేదు", "అందరూ వచ్చారు కిరణ్ తప్ప",
/// "mark Sujatha's attendance". A name that fits two people marks neither.
Map<String, String> askodoxSaidAttendance(List<AskodoxJson> people, String said) {
  final out = <String, String>{};
  final pending = <String>[];
  var all = false, except = false, allStatus = '', last = '';
  final excepted = <String>[];
  final words = said.toLowerCase().split(RegExp(r'[\s,.;:!?|]+')).where((w) => w.isNotEmpty).toList();
  // Two names of one person ("Ravi Kumar") pick them over another Ravi.
  final clear = {for (final p in _clearlyNamed(people, said)) '${p['ref']}'};
  for (final w in words) {
    final status = _attendanceWord(w);
    if (status == 'all') {
      all = true;
    } else if (status == 'except') {
      if (pending.isEmpty) {
        except = true;
      } else {
        excepted.addAll(pending);
        pending.clear();
      }
    } else if (status.isNotEmpty) {
      if (all && allStatus.isEmpty && pending.isEmpty) {
        allStatus = status;
      } else {
        for (final r in pending) {
          out[r] = status;
        }
        // "half day వచ్చాడు" / "did not come": the first word already said it.
        if (pending.isNotEmpty || last.isEmpty) last = status;
        pending.clear();
      }
    } else {
      for (final p in _bestNamed(people, w)) {
        final r = '${p['ref']}';
        if (clear.contains(r) && !pending.contains(r)) pending.add(r);
      }
    }
  }
  if (except) {
    excepted.addAll(pending);
  } else {
    // "absent: Ravi, Kiran" / "mark Sujatha's attendance".
    for (final r in pending) {
      out[r] = last.isEmpty ? 'P' : last;
    }
  }
  if (all) {
    final status = allStatus.isEmpty ? 'P' : allStatus;
    for (final p in people) {
      out.putIfAbsent('${p['ref']}', () => status);
    }
  }
  for (final r in excepted) {
    out[r] = 'A';
  }
  return out;
}

/// Everyone named in [said] without a doubt: of the people sharing a said word, only the one named most fully.
List<AskodoxJson> _clearlyNamed(List<AskodoxJson> people, String said) {
  final score = {for (final p in people) p: askodoxNameHits('${p['name']}', said)};
  return [
    for (final p in people)
      if (score[p]! > 0 &&
          !people.any((o) =>
              !identical(o, p) &&
              score[o]! >= score[p]! &&
              // o and p share a said word when p's name is found inside o's name.
              askodoxNameHits('${p['name']}', '${o['name']}') > 0))
        p,
  ];
}

/// Salary or advance said in one line. An amount without the word జీతం / salary is an advance.
({AskodoxJson person, bool advance, int? paise})? askodoxSaidPay(List<AskodoxJson> people, String said) {
  final named = _bestNamed(people, said);
  if (named.length != 1) return null;
  final paise = askodoxSpokenRupees(askodoxLatinDigits(said));
  final salary = RegExp(r'జీత|శాలరీ|salary|jeeth?am|वेतन|तनख|सैलरी', caseSensitive: false).hasMatch(said);
  final advance = RegExp(r'అడ్వాన్స్|advance|एडवांस|अग्रिम', caseSensitive: false).hasMatch(said) || (!salary && (paise ?? 0) > 0);
  return (person: named.single, advance: advance, paise: (paise ?? 0) > 0 ? paise : null);
}

String _staffName(AskodoxJson p) => '${p['name'] ?? ''}'.trim().isEmpty ? '••${p['ref']}' : '${p['name']}';

/// "రవి, సుజాత వచ్చారు, కిరణ్ రాలేదు": the said marks beside what is already marked; అవును writes only what is new, సరిచెయ్యి
/// = the four choices on every row, కాదు = nothing. Nobody is marked by a guess: an unsaid person stays unmarked.
class AskodoxAttendanceSkillCard extends ConsumerStatefulWidget {
  const AskodoxAttendanceSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxAttendanceSkillCard> createState() => _AttendanceCardState();
}

class _AttendanceCardState extends ConsumerState<AskodoxAttendanceSkillCard> {
  List<AskodoxJson> _people = const [];
  Map<String, String> _marks = {};
  String _date = '';
  bool _loaded = false;
  AskodoxPosException? _failed;
  bool _editing = false;
  bool _adding = false;
  bool _busy = false;
  bool _done = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load(first: true));
  }

  Future<void> _load({bool first = false}) async {
    try {
      final d = await _repo.attendanceToday(widget.businessId);
      if (!mounted) return;
      setState(() {
        _people = askodoxPosList(d['people']);
        _date = '${d['date'] ?? ''}'.isEmpty ? askodoxPosToday() : '${d['date']}';
        _loaded = true;
        _failed = null;
        if (first) {
          _marks = askodoxSaidAttendance(_people, widget.said);
          _editing = _marks.isEmpty;
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          if (!_loaded) _failed = e;
          _line = e.message(_te);
        });
      }
    }
  }

  static String _now(AskodoxJson p) => '${askodoxPosMap(p['today'])['status'] ?? ''}';

  /// Only what changes: a person already marked the same (their own check-in) is left alone.
  List<AskodoxJson> get _changes =>
      [for (final p in _people) if (_marks['${p['ref']}'] != null && _marks['${p['ref']}'] != _now(p)) p];

  String _word(String status) => switch (status) {
        'P' => askodoxWords(_te, 'వచ్చారు', 'Came'),
        'OT' => askodoxWords(_te, 'ఎక్కువ గంటలు', 'Overtime'),
        'A' => askodoxWords(_te, 'రాలేదు', 'Absent'),
        'half' => askodoxWords(_te, 'సగం రోజు', 'Half day'),
        'leave' => askodoxWords(_te, 'సెలవు', 'Leave'),
        _ => askodoxWords(_te, 'వేయలేదు', 'Not marked'),
      };

  Future<void> _save() async {
    final te = _te;
    final changes = _changes;
    if (changes.isEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxWords(te, 'ఎవరు వచ్చారో, రాలేదో ఎంచుకోండి.', 'Choose who came and who did not.');
      });
      return;
    }
    setState(() => _busy = true);
    var saved = 0;
    var line = '';
    try {
      for (final p in changes) {
        await _repo.attendanceMark(widget.businessId, '${p['ref']}', _date, _marks['${p['ref']}']!);
        saved++;
      }
    } on AskodoxPosException catch (e) {
      line = mounted ? askodoxWords(te, '$saved మందికి పడింది. మిగతావాళ్ళకి పడలేదు: ${e.message(te)}', '$saved saved. The rest failed: ${e.message(te)}') : '';
    }
    await _load();
    if (!mounted) return;
    if (line.isEmpty) {
      line = [
        for (final s in const ['P', 'OT', 'half', 'A', 'leave', ''])
          if (_people.any((p) => _now(p) == s))
            '${_word(s)}: ${_people.where((p) => _now(p) == s).map(_staffName).join(', ')}',
      ].join('\n');
      widget.onDone?.call(line);
      _done = true;
    }
    setState(() {
      _busy = false;
      _line = line;
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_failed case final e? when !_loaded) {
      return _notCome(te, e.message(te), () {
        setState(() {
          _failed = null;
          _line = '';
        });
        unawaited(_load(first: true));
      }, retry: e.retryable);
    }
    return Container(
      key: const Key('askodoxSkillAttendance'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!_loaded) const LinearProgressIndicator(),
        if (_done) ...[
          Text(askodoxWords(te, 'ఈ రోజు హాజరు', "Today's attendance"), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(_line, key: const Key('askodoxSkillAttendanceDone'), style: const TextStyle(fontSize: 16)),
          TextButton(
            key: const Key('askodoxSkillAttendanceAgain'),
            onPressed: () => setState(() {
              _done = false;
              _editing = true;
              _marks = {};
              _line = '';
            }),
            child: Text(askodoxWords(te, 'మళ్ళీ మార్చు', 'Change it')),
          ),
        ] else if (_loaded) ...[
          Text(
              _people.isEmpty
                  ? askodoxWords(te, 'మీ షాప్‌లో సిబ్బంది ఇంకా లేరు.', 'Your shop has no staff yet.')
                  : _editing
                      ? askodoxWords(te, 'ఈ రోజు ఎవరు వచ్చారు?', 'Who came today?')
                      : askodoxWords(te, 'హాజరు ఇలా వేయనా?', 'Mark it like this?'),
              key: const Key('askodoxSkillAttendanceAsk'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          if (_editing && _people.length > 1)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const Key('askodoxSkillAttendanceAll'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                // Fills only the ones nobody has marked: a check-in or an absence already there stays.
                onPressed: () => setState(() {
                  for (final p in _people) {
                    if (_now(p).isEmpty) _marks['${p['ref']}'] = 'P';
                  }
                }),
                child: Text(askodoxWords(te, 'అందరూ వచ్చారు', 'Everyone came')),
              ),
            ),
          const SizedBox(height: 6),
          for (final p in _people) _row(p),
          if (_people.isNotEmpty) ...[
            const SizedBox(height: 10),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxSkillAttendance',
              busy: _busy,
              onYes: () => unawaited(_save()),
              editing: _editing,
              onEdit: () => setState(() => _editing = !_editing),
              onNo: () => setState(() {
                _marks = {};
                _editing = false;
                _done = true;
                _line = askodoxWords(te, 'సరే, ఏమీ మార్చలేదు.', 'Okay, nothing was changed.');
              }),
            ),
          ],
          if (_line.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_line, key: const Key('askodoxSkillAttendanceLine'), style: const TextStyle(fontSize: 15))),
          if (_adding)
            AskodoxSaidAttendanceCard(
              businessId: widget.businessId,
              said: widget.said,
              people: _people,
              date: _date,
              onChanged: () => unawaited(_load()),
            )
          else
            TextButton(
              key: const Key('askodoxSkillAttendanceAdd'),
              onPressed: () => setState(() => _adding = true),
              child: Text(askodoxWords(te, 'లిస్ట్‌లో లేరా? కొత్త మనిషిని చేర్చు', 'Not in the list? Add a person')),
            ),
        ],
        TextButton(
          key: const Key('askodoxSkillAttendanceBig'),
          onPressed: () => unawaited(context.push('/biz/${widget.businessId}/staff/today')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (హాజరు పేజీ)', 'See it big (attendance page)')),
        ),
      ]),
    );
  }

  Widget _row(AskodoxJson p) {
    final id = '${p['ref']}';
    final now = _now(p);
    final mark = _marks[id] ?? now;
    final changed = _marks[id] != null && _marks[id] != now;
    return Padding(
      key: Key('askodoxSkillAttendanceRow-$id'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(_staffName(p), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          Text(changed && now.isNotEmpty ? '${_word(now)} > ${_word(mark)}' : _word(mark),
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: changed ? FontWeight.w900 : FontWeight.w400,
                  color: mark == 'A' ? AskodoxLook.bad : (mark.isEmpty ? AskodoxLook.muted : null))),
        ]),
        if (_editing)
          Wrap(spacing: 6, children: [
            for (final s in const ['P', 'A', 'half', 'leave'])
              ChoiceChip(
                key: Key('askodoxSkillAttendanceMark-$id-$s'),
                label: Text(_word(s)),
                selected: mark == s,
                onSelected: (_) => setState(() => _marks[id] = s),
              ),
          ]),
      ]),
    );
  }
}

/// "రవి జీతం ఇచ్చాను" / "రవికి 2000 అడ్వాన్స్": who, how much, అవును writes it in the staff book and the cashbook. ASKODOX
/// only writes it down; the owner gives the money himself.
class AskodoxSalarySkillCard extends ConsumerStatefulWidget {
  const AskodoxSalarySkillCard({super.key, required this.businessId, this.said = '', this.today, this.onDone});
  final String businessId;
  final String said;

  /// The day it is (tests); null = the phone's.
  final DateTime? today;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxSalarySkillCard> createState() => _SalaryCardState();
}

class _SalaryCardState extends ConsumerState<AskodoxSalarySkillCard> {
  List<AskodoxJson> _people = const [];
  AskodoxJson? _person;
  bool _advance = false;
  final _amount = TextEditingController();
  bool _loaded = false;
  AskodoxPosException? _failed;
  bool _editing = false;
  bool _busy = false;
  String _line = '';
  late final DateTime _today = widget.today ?? DateTime.now();

  /// Till the 10th the salary being given is last month's.
  late String _month = _today.day <= 10 ? _lastMonth : _thisMonth;
  late String _shownMonth = _month;
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  static String _ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  String get _thisMonth => _ym(_today);
  String get _lastMonth => _ym(DateTime(_today.year, _today.month - 1));

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load(first: true));
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load({bool first = false}) async {
    final month = _month;
    try {
      final d = await _repo.teamSalary(widget.businessId, month: month);
      if (!mounted || month != _month) return; // the other month was tapped meanwhile
      _shownMonth = month;
      final id = _person?['ref'];
      setState(() {
        _people = askodoxPosList(d['people']);
        _loaded = true;
        _failed = null;
        if (id != null) _person = _people.where((p) => p['ref'] == id).firstOrNull;
        if (first) {
          final said = askodoxSaidPay(_people, widget.said);
          if (said != null) {
            _person = said.person;
            _advance = said.advance;
            if (said.advance && said.paise != null) _amount.text = '${said.paise! ~/ 100}';
            _editing = said.advance && said.paise == null;
          }
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted && month == _month) {
        setState(() {
          if (!_loaded) _failed = e;
          _month = _shownMonth; // the salaries on the card are still that month's
          _line = e.message(_te);
        });
      }
    }
  }

  static AskodoxJson _salary(AskodoxJson p) => askodoxPosMap(p['salary']);
  static int _net(AskodoxJson p) => askodoxPosInt(_salary(p)['net_paise']);
  static bool _set(AskodoxJson p) => _salary(p)['set'] == true;
  int get _paise => ((num.tryParse(_amount.text.trim()) ?? 0) * 100).round();

  Future<void> _save(AskodoxJson p) async {
    final te = _te;
    if (_advance && _paise <= 0) {
      setState(() {
        _editing = true;
        _line = askodoxWords(te, 'ఎంత అడ్వాన్స్ ఇచ్చారో రాయండి.', 'Write how much advance you gave.');
      });
      return;
    }
    setState(() => _busy = true);
    try {
      String line;
      if (_advance) {
        await _repo.staffAdvance(widget.businessId, '${p['ref']}', _paise);
        line = askodoxWords(te, '${_staffName(p)}: అడ్వాన్స్ ${askodoxStepRupees(_paise)} రాశాను. జీతంలో తగ్గుతుంది.',
            '${_staffName(p)}: advance ${askodoxStepRupees(_paise)} written. It comes off the salary.');
      } else {
        await _repo.salaryPaid(widget.businessId, '${p['ref']}', _month);
        line = askodoxWords(te, '${_staffName(p)}: జీతం ${askodoxStepRupees(_net(p))} ఇచ్చినట్టు రాశాను.',
            '${_staffName(p)}: salary ${askodoxStepRupees(_net(p))} written as given.');
      }
      if (!mounted) return;
      widget.onDone?.call(line);
      setState(() {
        _busy = false;
        _person = null;
        _advance = false;
        _editing = false;
        _amount.clear();
        _line = line;
      });
      await _load();
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // An advance that was cut off may already be written: a second yes would write it twice.
        _line = _advance && e.retryable
            ? askodoxWords(te, 'నెట్ మధ్యలో ఆగింది. మళ్ళీ రాసే ముందు కింద "పెద్దగా చూడు" లో పడిందో లేదో చూడండి.',
                'The internet was cut off. Before writing it again, check in "See it big" whether it was saved.')
            : e.message(te);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final p = _person;
    final due = _people.where((x) => x['paid'] == null && _set(x));
    if (_failed case final e? when !_loaded) {
      return _notCome(te, e.message(te), () {
        setState(() {
          _failed = null;
          _line = '';
        });
        unawaited(_load(first: true));
      }, retry: e.retryable);
    }
    return Container(
      key: const Key('askodoxSkillSalary'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!_loaded) const LinearProgressIndicator(),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_line, key: const Key('askodoxSkillSalaryLine'), style: TextStyle(fontSize: 15, color: AskodoxLook.accentText))),
        if (_loaded) ...[
          Wrap(spacing: 8, children: [
            for (final (m, label) in [
              (_lastMonth, askodoxWords(te, 'పోయిన నెల', 'Last month')),
              (_thisMonth, askodoxWords(te, 'ఈ నెల', 'This month')),
            ])
              ChoiceChip(
                key: Key('askodoxSkillSalaryMonth-$m'),
                label: Text(label),
                selected: _month == m,
                onSelected: _busy
                    ? null
                    : (_) {
                        setState(() {
                          _month = m;
                          _loaded = false; // never the old month's salary under the new month's name
                          _line = '';
                        });
                        unawaited(_load());
                      },
              ),
          ]),
          const SizedBox(height: 6),
          if (_people.isEmpty)
            Text(askodoxWords(te, 'మీ షాప్‌లో సిబ్బంది ఇంకా లేరు.', 'Your shop has no staff yet.'),
                key: const Key('askodoxSkillSalaryNone'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))
          else if (p == null) ...[
            Text(
                askodoxWords(te, 'ఇవ్వాల్సిన జీతాలు ${askodoxStepRupees(due.fold(0, (s, x) => s + _net(x)))}. ఎవరికి ఇచ్చారు?',
                    'Salaries to give ${askodoxStepRupees(due.fold(0, (s, x) => s + _net(x)))}. Who did you pay?'),
                key: const Key('askodoxSkillSalaryTotal'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            for (final x in _people)
              InkWell(
                key: Key('askodoxSkillSalaryPerson-${x['ref']}'),
                onTap: () => setState(() {
                  _person = x;
                  _advance = x['paid'] != null || !_set(x);
                  _editing = _advance;
                  _amount.clear();
                  _line = '';
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(children: [
                    Expanded(child: Text(_staffName(x), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                    Text(
                        x['paid'] != null
                            ? askodoxWords(te, 'ఇచ్చేశారు', 'Given')
                            : (_set(x) ? askodoxStepRupees(_net(x)) : askodoxWords(te, 'జీతం పెట్టలేదు', 'Salary not set')),
                        style: const TextStyle(fontSize: 16)),
                  ]),
                ),
              ),
          ] else
            ..._pay(p, te),
        ],
        TextButton(
          key: const Key('askodoxSkillSalaryBig'),
          onPressed: () => unawaited(context.push('/biz/${widget.businessId}/staff/salary')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (జీతాల పేజీ)', 'See it big (salary page)')),
        ),
      ]),
    );
  }

  List<Widget> _pay(AskodoxJson p, bool te) {
    final s = _salary(p);
    final paid = p['paid'] != null;
    final canPay = !paid && _set(p);
    final lastDay = DateTime(_today.year, _today.month + 1, 0).day;
    Widget fact(String label, int paise, String sign) => paise == 0
        ? const SizedBox.shrink()
        : Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: AskodoxLook.muted))),
            Text('$sign${askodoxStepRupees(paise)}', style: const TextStyle(fontSize: 15)),
          ]);
    return [
      Text(
          _advance
              ? askodoxWords(te, '${_staffName(p)} కి ఇంత అడ్వాన్స్ ఇచ్చారా?', 'Did you give ${_staffName(p)} this advance?')
              : paid
                  ? askodoxWords(te, '${_staffName(p)} కి ఈ నెల జీతం ఇచ్చేశారు.', '${_staffName(p)} is already paid for this month.')
                  : canPay
                      ? askodoxWords(te, '${_staffName(p)} కి ఈ జీతం ఇచ్చారా?', 'Did you give ${_staffName(p)} this salary?')
                      : askodoxWords(te, '${_staffName(p)} జీతం ఎంతో ఇంకా పెట్టలేదు.', 'The salary of ${_staffName(p)} is not set yet.'),
          key: const Key('askodoxSkillSalaryAsk'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (_advance)
        _editing
            ? TextField(
                key: const Key('askodoxSkillSalaryAmount'),
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(prefixText: '₹'),
              )
            : Text(askodoxStepRupees(_paise), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900))
      else if (canPay) ...[
        Text(askodoxStepRupees(_net(p)), key: const Key('askodoxSkillSalaryNet'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
        fact(askodoxWords(te, askodoxHowMany(s['days'], 'రోజు', 'రోజులు'), '${s['days']} days'), askodoxPosInt(s['base_paise']), ''),
        fact(askodoxWords(te, 'ఎక్కువ గంటలు', 'Overtime'), askodoxPosInt(s['ot_paise']), '+ '),
        fact(askodoxWords(te, 'బోనస్', 'Bonus'), askodoxPosInt(s['bonus_paise']), '+ '),
        fact(askodoxWords(te, 'అడ్వాన్స్', 'Advance'), askodoxPosInt(s['advance_paise']), '- '),
        // A salary closes the month: days worked after it are not in it.
        if (_month == _thisMonth && _today.day < lastDay)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                askodoxWords(te, 'ఈ నెల ఇంకా అవ్వలేదు. ఇది ఈ రోజు వరకు లెక్క; ఇప్పుడు ఇస్తే ఈ నెల జీతం ముగిసినట్టే.',
                    "This month is not over. This is the count up to today; paying now closes this month's salary."),
                key: const Key('askodoxSkillSalaryEarly'),
                style: TextStyle(fontSize: 14, color: AskodoxLook.bad)),
          ),
      ],
      if (_editing || (!_advance && !canPay))
        Wrap(spacing: 8, children: [
          if (canPay)
            ChoiceChip(
              key: const Key('askodoxSkillSalaryKind-salary'),
              label: Text(askodoxWords(te, 'జీతం', 'Salary')),
              selected: !_advance,
              onSelected: (_) => setState(() => _advance = false),
            ),
          ChoiceChip(
            key: const Key('askodoxSkillSalaryKind-advance'),
            label: Text(askodoxWords(te, 'అడ్వాన్స్', 'Advance')),
            selected: _advance,
            onSelected: (_) => setState(() {
              _advance = true;
              _editing = true;
            }),
          ),
          if (!_set(p))
            ActionChip(
              key: const Key('askodoxSkillSalarySet'),
              label: Text(askodoxWords(te, 'జీతం పెట్టు', 'Set the salary')),
              onPressed: () => unawaited(context.push('/biz/${widget.businessId}/staff/person/${p['ref']}').then((_) {
                if (mounted) unawaited(_load());
              })),
            ),
        ]),
      const SizedBox(height: 10),
      if (_advance || canPay)
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillSalary',
          busy: _busy,
          onYes: () => unawaited(_save(p)),
          editing: _editing,
          onEdit: () => setState(() => _editing = !_editing),
          onNo: () => setState(() {
            _person = null;
            _advance = false;
            _editing = false;
            _amount.clear();
            _line = askodoxWords(te, 'సరే, ఏమీ రాయలేదు.', 'Okay, nothing was written.');
          }),
        )
      else
        TextButton(
          key: const Key('askodoxSkillSalaryBack'),
          onPressed: () => setState(() => _person = null),
          child: Text(askodoxWords(te, 'అందరి లిస్ట్', 'Everyone')),
        ),
    ];
  }
}
