part of 'skill_cards.dart';

// Camera agent (design agents-chat-first section 13.15): where is an item, count from a photo, what the cameras saw today,
// and who gets which camera job. Setting a camera up stays a full page: it needs the live picture on the whole screen.

/// The shop's items the words name, best fit first (at most [most]); equal fits stay together, nothing is guessed.
List<AskodoxJson> askodoxItemsNamed(List<AskodoxJson> menu, String said, {int most = 3}) {
  if (said.trim().isEmpty) return const [];
  final hits = [
    for (final m in menu)
      (m, [askodoxNameHits('${m['name'] ?? ''}', said), askodoxNameHits('${m['name_te'] ?? ''}', said)].reduce((a, b) => a > b ? a : b)),
  ];
  final best = hits.fold(0, (m, h) => h.$2 > m ? h.$2 : m);
  if (best == 0) return const [];
  return [for (final h in hits) if (h.$2 == best) h.$1].take(most).toList();
}

// ============================================================================================ where is it

/// "ఆయిల్ ఎంత ఉంది / ఎక్కడ ఉంది": the stock from the shop's own books and the camera rack that carries the name. Changes nothing.
class AskodoxFindSkillCard extends ConsumerStatefulWidget {
  const AskodoxFindSkillCard({super.key, required this.businessId, this.said = '', this.canCount = false});
  final String businessId;
  final String said;
  final bool canCount;

  @override
  ConsumerState<AskodoxFindSkillCard> createState() => _FindCardState();
}

class _FindCardState extends ConsumerState<AskodoxFindSkillCard> with AutomaticKeepAliveClientMixin {
  final _words = TextEditingController();
  List<AskodoxJson> _menu = const [];
  List<String> _found = const [];
  String _name = '';
  String _line = '';
  bool _busy = true;
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      _menu = [for (final m in askodoxPosList((await _repo.deskMenu(widget.businessId))['items'])) m];
    } catch (_) {
      _menu = const [];
    }
    if (!mounted) return;
    await _ask(widget.said, first: true);
  }

  Future<void> _ask(String words, {bool first = false}) async {
    final te = _te;
    final items = askodoxItemsNamed(_menu, words);
    // The first words may name nothing ("స్టాక్ చూడు"): then the card asks which item.
    if (words.trim().isEmpty || (first && items.isEmpty)) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _busy = true;
      _line = '';
      _found = const [];
    });
    try {
      final asked = items.isEmpty ? [words.trim()] : [for (final i in items) '${i['name']}'];
      final lines = <String>[];
      var none = '';
      for (final name in asked) {
        final out = await _repo.cameraJobsWhere(widget.businessId, name.length > 60 ? name.substring(0, 60) : name);
        final rows = askodoxPosList(out['found']);
        // An item the menu names is read alone; free words show every fit.
        final mine = items.isEmpty ? rows : rows.where((r) => '${r['name']}' == name).toList();
        for (final r in mine.isEmpty ? rows.take(1) : mine) {
          final line = '${te ? r['te'] : askodoxInWords(r['en'])}';
          if (!lines.contains(line)) lines.add(line);
        }
        none = '${te ? out['none_te'] : askodoxInWords(out['none_en'])}';
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _found = lines;
        _name = items.length == 1 ? '${items.single['name']}' : '';
        _line = lines.isEmpty ? none : '';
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    return _marketingBox('askodoxSkillFind', [
      if (_busy) const LinearProgressIndicator(),
      for (final f in _found)
        Padding(padding: const EdgeInsets.only(bottom: 6), child: Semantics(container: true, child: Text(f, style: _askStyle))),
      if (!_busy && _found.isEmpty && _line.isEmpty)
        Text(askodoxWords(te, 'ఏ సరుకు గురించి? పేరు చెప్పండి.', 'Which item? Say its name.'), style: _askStyle),
      _lineText('askodoxSkillFindLine', _line),
      TextField(
        key: const Key('askodoxSkillFindWords'),
        controller: _words,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(hintText: askodoxWords(te, 'ఉదా: సన్‌ఫ్లవర్ ఆయిల్', 'e.g. sunflower oil')),
        onSubmitted: (w) => unawaited(_ask(w)),
      ),
      if (_name.isNotEmpty && widget.canCount)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            key: const Key('askodoxSkillFindCount'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => ref.read(askodoxSkillCardRequestProvider.notifier).state = AskodoxSkillCardRequest('shop_count', said: _name),
            child: Text(askodoxWords(te, 'ఫోటో తీసి లెక్క సరిచూడు', 'Check the count with a photo')),
          ),
        ),
    ]);
  }
}

// ============================================================================================ count from a photo

/// "గుడ్లు లెక్కపెట్టు": photos of the shelf -> a dot on each thing -> "స్టాక్ 48 గా పెట్టనా?". The count is the dots, so a
/// wrong one is fixed by a tap; nothing is written before అవును. A thing sold by weight is only counted.
class AskodoxCountSkillCard extends ConsumerStatefulWidget {
  const AskodoxCountSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxCountSkillCard> createState() => _CountCardState();
}

class _CountPicture {
  _CountPicture(this.bytes, this.dots);
  final Uint8List bytes;
  double ratio = 1;
  List<AskodoxCountDot> dots;
}

class _CountCardState extends ConsumerState<AskodoxCountSkillCard> with AutomaticKeepAliveClientMixin {
  List<AskodoxJson> _menu = const [];
  List<AskodoxJson> _fits = const [];
  AskodoxJson? _item;
  final List<_CountPicture> _photos = [];
  AskodoxJson _plan = const {};
  final _words = TextEditingController();
  bool _loading = true, _busy = false, _editing = false, _closed = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  int get _total => _photos.fold(0, (a, p) => a + p.dots.length);
  bool get _byWeight => _item != null && (askodoxWeighable('${_item!['unit'] ?? ''}') || const {'g', 'ml'}.contains('${_item!['unit'] ?? ''}'.toLowerCase()));

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      _menu = [for (final m in askodoxPosList((await _repo.deskMenu(widget.businessId))['items'])) m];
    } catch (_) {
      _menu = const [];
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _name(widget.said);
    });
  }

  void _name(String words) {
    final hits = askodoxItemsNamed(_menu, words, most: 6);
    _item = hits.length == 1 ? hits.single : null;
    _fits = hits.length > 1 ? hits : const [];
  }

  Future<void> _photo(String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _line = '';
    });
    final photo = picked.first;
    try {
      final bytes = Uint8List.fromList(photo.bytes);
      final out = await _repo.photoCountRead({'data': base64Encode(bytes), 'mime': photo.mimeType, 'what': '${_item?['name'] ?? ''}'});
      final dots = askodoxCountDotsFrom(out['points']);
      final hints = [for (final h in (out['hints'] is List ? out['hints'] as List : const [])) '$h'];
      if (!mounted) return;
      if (dots.isEmpty) {
        _line = askodoxWords(te, 'ఏమీ లెక్కపెట్టలేకపోయాను. దగ్గరగా, వెలుతురులో మళ్ళీ తీయండి.', 'I could not count anything. Take it closer, in good light.');
      } else {
        final shown = _CountPicture(bytes, dots);
        _photos.add(shown);
        unawaited(_shape(shown));
        if (hints.contains('stacked')) {
          _line = askodoxWords(te, 'పైన కనిపించేవి మాత్రమే లెక్కపెట్టాను. వెనక, కింద ఉన్నవి కలపండి.', 'I counted only what can be seen. Add the ones behind and below.');
        }
      }
      await _ask();
    } on AskodoxPosException catch (e) {
      if (mounted) {
        _line = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
            ? askodoxWords(te, 'AI Credits అయిపోయాయి.', 'AI Credits are used up.')
            : e.message(te);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  /// The photo's own shape, so a dot sits on its thing.
  Future<void> _shape(_CountPicture p) async {
    try {
      final img = await decodeImageFromList(p.bytes);
      if (img.height > 0) p.ratio = img.width / img.height;
      img.dispose();
    } catch (_) {
      return;
    }
    if (mounted) setState(() {});
  }

  /// What the stock would become (goods billed but not handed over come off the shelf count). Writes nothing.
  Future<void> _ask() async {
    _plan = const {};
    if (_item == null || _byWeight || _photos.isEmpty) return;
    try {
      _plan = await _repo.stockFromCount(widget.businessId, '${_item!['id']}', _total.toDouble());
    } on AskodoxPosException catch (e) {
      if (mounted) _line = e.message(_te);
    }
  }

  Future<void> _tapPhoto(_CountPicture p, Offset at, Size size) async {
    setState(() {
      p.dots = askodoxCountTap(p.dots, (at.dx / size.width * 1000).round(), (at.dy / size.height * 1000).round());
      _busy = true;
    });
    await _ask();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    final te = _te;
    setState(() => _busy = true);
    try {
      final out = await _repo.stockFromCount(widget.businessId, '${_item!['id']}', _total.toDouble(), save: true);
      if (!mounted) return;
      final said = askodoxWords(te, '${_item!['name']} స్టాక్ ${_num(out['stock_new'])} గా పెట్టాను.', 'Set the stock of ${_item!['name']} to ${_num(out['stock_new'])}.');
      setState(() {
        _busy = false;
        _closed = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(te);
        });
      }
    }
  }

  String _num(Object? v) {
    final n = num.tryParse('$v') ?? 0;
    return n == n.roundToDouble() ? '${n.round()}' : '$n';
  }

  Widget _picture(_CountPicture p) => AspectRatio(
        aspectRatio: p.ratio <= 0 ? 1 : p.ratio,
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            key: Key('askodoxSkillCountPicture-${_photos.indexOf(p)}'),
            onTapUp: _editing && !_busy ? (d) => unawaited(_tapPhoto(p, d.localPosition, box.biggest)) : null,
            child: Stack(fit: StackFit.expand, children: [
              Image.memory(p.bytes, fit: BoxFit.fill, excludeFromSemantics: true, errorBuilder: (_, __, ___) => ColoredBox(color: AskodoxLook.cardB)),
              for (final d in p.dots)
                Positioned(
                  left: d.x / 1000 * box.maxWidth - 6,
                  top: d.y / 1000 * box.maxHeight - 6,
                  child: const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: AskodoxLook.camMint, shape: BoxShape.circle, border: Border.fromBorderSide(BorderSide(width: 2))),
                      child: SizedBox(width: 12, height: 12),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (_loading) return _marketingBox('askodoxSkillCount', [const LinearProgressIndicator()]);
    if (_closed) return _marketingBox('askodoxSkillCountDone', [Text(_line, style: _askStyle)]);
    final name = '${_item?['name'] ?? ''}';
    final now = _plan['stock_now'], waiting = num.tryParse('${_plan['billed_waiting'] ?? 0}') ?? 0;
    return _marketingBox('askodoxSkillCount', [
      if (_photos.isEmpty)
        Text(
            name.isEmpty
                ? askodoxWords(te, 'ఏ వస్తువు లెక్కపెట్టాలి?', 'What shall I count?')
                : askodoxWords(te, '$name అన్నీ కనిపించేలా ఫోటో తీయండి.', 'Take a photo that shows every $name.'),
            style: _askStyle),
      if (_item == null) ...[
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final f in _fits)
            ActionChip(
              key: Key('askodoxSkillCountFit-${f['id']}'),
              label: Text('${f['name']}'),
              onPressed: () async {
                setState(() => _item = f);
                await _ask();
                if (mounted) setState(() {});
              },
            ),
        ]),
        TextField(
          key: const Key('askodoxSkillCountWords'),
          controller: _words,
          decoration: InputDecoration(hintText: askodoxWords(te, 'వస్తువు పేరు', 'Name of the item')),
          onSubmitted: (w) async {
            setState(() {
              _name(w);
              _line = _item == null && _fits.isEmpty ? askodoxWords(te, 'ఈ పేరు మీ ఐటమ్స్‌లో లేదు.', 'This name is not one of your items.') : '';
            });
            await _ask();
            if (mounted) setState(() {});
          },
        ),
      ],
      for (final p in _photos)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Center(
            // Small while asking, so the question and అవును stay on the screen; big while the dots are being fixed.
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: _editing ? double.infinity : 200),
              child: ClipRRect(borderRadius: BorderRadius.circular(12), child: _picture(p)),
            ),
          )),
      if (_editing && _photos.isNotEmpty)
        Text(askodoxWords(te, 'తప్పు చుక్కను నొక్కితే పోతుంది. వదిలేసిన దాని మీద నొక్కితే కలుస్తుంది.', 'Tap a wrong dot to remove it. Tap a missed one to add it.'),
            style: const TextStyle(fontSize: 14, height: 1.4)),
      if (_busy) const LinearProgressIndicator(),
      if (_photos.isNotEmpty && _plan.isEmpty)
        Text(askodoxWords(te, 'మొత్తం $_total', 'Total $_total'), key: const Key('askodoxSkillCountTotal'), style: _askStyle),
      if (_photos.isNotEmpty && _byWeight)
        Text(askodoxWords(te, '$name తూకంతో అమ్మేది. అందుకే స్టాక్ మార్చను, లెక్క మాత్రమే చెప్పాను.', '$name is sold by weight, so I only tell the count and leave the stock.'),
            style: const TextStyle(fontSize: 14, height: 1.4)),
      if (_plan.isNotEmpty) ...[
        Text(
            now == null
                ? askodoxWords(te, 'లెక్క $_total.', 'Counted $_total.')
                : askodoxWords(te, 'లెక్క $_total. పుస్తకంలో ${_num(now)}.', 'Counted $_total. The book says ${_num(now)}.'),
            key: const Key('askodoxSkillCountTotal'),
            style: const TextStyle(fontSize: 15, height: 1.4)),
        if (now != null && _total * 2 < (num.tryParse('$now') ?? 0))
          Text(askodoxWords(te, 'పుస్తకం కంటే చాలా తక్కువ. ఇంకో చోట ఉన్నవి ఉంటే ఇంకో ఫోటో తీయండి.', 'Far less than your stock book shows. If some are kept elsewhere, take one more photo.'),
              key: const Key('askodoxSkillCountLow'), style: TextStyle(fontSize: 14, height: 1.4, color: AskodoxLook.bad)),
        if (waiting > 0)
          Text(askodoxWords(te, 'బిల్లు అయి ఇంకా ఇవ్వనివి ${_num(waiting)}, అవి తీసేశాను.', '${_num(waiting)} are billed but not handed over, so I took them off.'),
              style: const TextStyle(fontSize: 14, height: 1.4)),
        const SizedBox(height: 6),
        Text(askodoxWords(te, '$name స్టాక్ ${_num(_plan['stock_new'])} గా పెట్టనా?', 'Set the stock of $name to ${_num(_plan['stock_new'])}?'),
            key: const Key('askodoxSkillCountAsk'), style: _askStyle),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillCount',
          busy: _busy,
          onYes: () => unawaited(_save()),
          editing: _editing,
          onEdit: () => setState(() => _editing = !_editing),
          onNo: () => setState(() {
            _closed = true;
            _line = askodoxWords(te, 'సరే, స్టాక్ మారలేదు.', 'Okay, the stock was not changed.');
          }),
        ),
      ],
      _lineText('askodoxSkillCountLine', _line),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxSkillCountCamera'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy ? null : () => unawaited(_photo('camera')),
            child: Text(_photos.isEmpty ? askodoxWords(te, 'ఫోటో తీయి', 'Take a photo') : askodoxWords(te, 'ఇంకో ఫోటో', 'One more photo'), textAlign: TextAlign.center),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxSkillCountGallery'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy ? null : () => unawaited(_photo('gallery')),
            child: Text(askodoxWords(te, 'గ్యాలరీ నుండి', 'From the gallery'), textAlign: TextAlign.center),
          ),
        ),
      ]),
    ]);
  }
}

// ============================================================================================ what the cameras saw

/// "కెమెరా ఏం చూసింది": the work the cameras found, ONE at a time ("ర్యాక్ ఖాళీ. అయిందా?"), then the one open question, then the
/// day's count. A worker sees only their own work (the server decides). No face, no picture, no name.
class AskodoxCameraTodaySkillCard extends ConsumerStatefulWidget {
  const AskodoxCameraTodaySkillCard({super.key, required this.businessId, this.onDone});
  final String businessId;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxCameraTodaySkillCard> createState() => _CameraTodayState();
}

class _CameraTodayState extends ConsumerState<AskodoxCameraTodaySkillCard> with AutomaticKeepAliveClientMixin {
  AskodoxJson _view = const {};
  final Set<String> _left = {};
  bool _loading = true, _busy = false, _editing = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_act(() => _repo.cameraJobs(widget.businessId)));
  }

  /// '' = the server took it; else why not, already on the card.
  Future<bool> _act(Future<AskodoxJson> Function() call, {String done = ''}) async {
    if (!_loading) setState(() => _busy = true);
    var ok = true;
    try {
      _view = await call();
      _line = done;
    } on AskodoxPosException catch (e) {
      ok = false;
      if (mounted) _line = e.message(_te);
    }
    if (!mounted) return ok;
    setState(() {
      _busy = false;
      _loading = false;
      if (ok) _editing = false;
    });
    if (ok && done.isNotEmpty) widget.onDone?.call(done);
    return ok;
  }

  void _go(String page) => unawaited(context.push('/pos/${widget.businessId}/$page'));

  List<Widget> _workAsk(AskodoxJson i, bool te) {
    final id = '${i['id']}', red = i['red'] == true;
    final at = DateTime.tryParse('${i['opened_at']}')?.toUtc().add(const Duration(hours: 5, minutes: 30));
    final clock = at == null ? '' : '${at.hour % 12 == 0 ? 12 : at.hour % 12}:${'${at.minute}'.padLeft(2, '0')}';
    return [
      Text(clock.isEmpty ? '${te ? i['te'] : askodoxInWords(i['en'])}.' : askodoxWords(te, '$clock కి: ${i['te']}.', 'At $clock: ${i['en']}.'),
          key: Key('askodoxSkillCameraWork-$id'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.35, color: red ? AskodoxLook.bad : null)),
      if (i['kind'] == 'smoke')
        Text(askodoxWords(te, 'నిజమైన మంట అయితే 101 కి కాల్ చేయండి. ఇది ఫైర్ అలారం కాదు.', 'For a real fire call 101. This is not a fire alarm.'),
            style: const TextStyle(fontSize: 15, height: 1.4)),
      if (i['status'] == 'going')
        Text(askodoxWords(te, 'ఒకరు వెళ్తున్నారు.', 'Someone is going.'), style: const TextStyle(fontSize: 15, height: 1.4)),
      const SizedBox(height: 6),
      Text(red ? askodoxWords(te, 'చూశారా? అంతా బాగుందా?', 'Did you look? Is all well?') : askodoxWords(te, 'ఈ పని అయిందా?', 'Is this done?'), style: _askStyle),
      const SizedBox(height: 10),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxSkillCamera',
        busy: _busy,
        yesLabel: red ? askodoxWords(te, 'అంతా బాగుంది', 'All well') : askodoxWords(te, 'అయింది', 'Done'),
        editLabel: askodoxWords(te, 'వేరే జవాబు', 'Another answer'),
        noLabel: askodoxWords(te, 'ఇంకా లేదు', 'Not yet'),
        noEdit: i['status'] != 'open' && !red, // no other answer to unfold
        onYes: () => unawaited(_act(() => _repo.cameraJobsMark(widget.businessId, id, 'done'), done: askodoxWords(te, 'సరే, అయినట్టు రాశాను.', 'Okay, marked as done.'))),
        editing: _editing,
        onEdit: () => setState(() => _editing = !_editing),
        onNo: () => setState(() {
          _left.add(id);
          _editing = false;
          _line = askodoxWords(te, 'సరే, ఆ పని లిస్ట్‌లోనే ఉంచాను.', 'Okay, that work stays on the list.');
        }),
      ),
      if (_editing)
        Wrap(spacing: 8, children: [
          if (i['status'] == 'open')
            TextButton(
              key: const Key('askodoxSkillCameraGoing'),
              onPressed: _busy
                  ? null
                  : () => unawaited(_act(() => _repo.cameraJobsMark(widget.businessId, id, 'going'), done: askodoxWords(te, 'సరే, మీరు వెళ్తున్నట్టు రాశాను.', 'Okay, noted that you are going.')).then((ok) {
                        if (ok && mounted) setState(() => _left.add(id));
                      })),
              child: Text(askodoxWords(te, 'నేను వెళ్తున్నా', 'I am going')),
            ),
          if (red)
            TextButton(
              key: const Key('askodoxSkillCameraWrong'),
              onPressed: _busy
                  ? null
                  : () => unawaited(_act(() => _repo.cameraJobsRed(widget.businessId, id, 'no'), done: askodoxWords(te, 'సరే, ఈ కెమెరా చెక్ ఒక గంట ఆపాను.', 'Okay, this camera check is paused for an hour.'))),
              child: Text(askodoxWords(te, 'కెమెరా తప్పు చూసింది', 'The camera was wrong')),
            ),
        ]),
    ];
  }

  List<Widget> _question(AskodoxJson q, bool te) => [
        Text('${te ? q['te'] : askodoxInWords(q['en'])}', key: const Key('askodoxSkillCameraQuestion'), style: _askStyle),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillCameraQ',
          busy: _busy,
          yesLabel: askodoxWords(te, 'ఎంటర్ చేద్దాం', 'Enter it'),
          editLabel: askodoxWords(te, 'సప్లయర్ బిల్లులు చూడు', 'See supplier bills'),
          noLabel: askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'),
          onYes: () => unawaited(_act(() => _repo.cameraJobsTeam(widget.businessId, '${q['q']}', 'yes')).then((ok) {
            if (ok && mounted && '${q['route'] ?? ''}'.isNotEmpty) _go('${q['route']}');
          })),
          onEdit: () => _go('suppliers'),
          onNo: () => unawaited(_act(() => _repo.cameraJobsTeam(widget.businessId, '${q['q']}', 'no'), done: askodoxWords(te, 'సరే, రేపు మళ్ళీ అడుగుతాను.', 'Okay, I will ask again tomorrow.'))),
        ),
      ];

  List<Widget> _count(bool te) {
    final t = askodoxPosMap(_view['totals']);
    final team = askodoxPosMap(_view['team']);
    final made = askodoxPosInt(t['made']), open = askodoxPosInt(t['open']);
    final lines = <String>[
      if (made == 0) askodoxWords(te, 'ఈ రోజు కెమెరాలు పని ఏమీ చూపించలేదు.', 'The cameras found no work today.'),
      if (made > 0 && open == 0) askodoxWords(te, 'ఈ రోజు కెమెరాలు చూపించిన పనులు: $made. అన్నీ అయ్యాయి.', 'Work the cameras found today: $made. All done.'),
      if (made > 0 && open > 0) askodoxWords(te, 'ఈ రోజు కెమెరాలు చూపించిన పనులు: $made. ఇంకా మిగిలినవి: $open.', 'Work the cameras found today: $made. Still left: $open.'),
      for (final r in askodoxPosList(team['rows']))
        if (r['key'] == 'stock' && askodoxPosInt(r['racks']) > 0)
          askodoxWords(te, 'ర్యాక్‌లు: ${r['racks']} లో ${r['racks_empty']} ఖాళీ.', 'Racks: ${r['racks_empty']} of ${r['racks']} are empty.')
        else if (r['key'] == 'goods_age' && r['dates'] == true && askodoxPosInt(r['expired']) + askodoxPosInt(r['soon']) > 0)
          askodoxWords(te, 'గడువు దాటినవి ${r['expired']}, త్వరలో దాటేవి ${r['soon']}.', '${r['expired']} are past their date, ${r['soon']} will be soon.'),
    ];
    return [
      for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(l, style: _askStyle)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (_loading) return _marketingBox('askodoxSkillCameraToday', [const LinearProgressIndicator()]);
    final boss = _view['boss'] == true;
    final open = [
      for (final i in askodoxPosList(_view['items']))
        if ((i['status'] == 'open' || i['status'] == 'going') && !_left.contains('${i['id']}')) i,
    ]..sort((a, b) => (b['red'] == true ? 1 : 0) - (a['red'] == true ? 1 : 0));
    final questions = askodoxPosList(askodoxPosMap(_view['team'])['questions']);
    final noCamera = _view['has_camera'] == false;
    return _marketingBox('askodoxSkillCameraToday', [
      if (_view.isEmpty)
        OutlinedButton(
          key: const Key('askodoxSkillCameraAgain'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : () => unawaited(_act(() => _repo.cameraJobs(widget.businessId))),
          child: Text(askodoxWords(te, 'మళ్ళీ చూడు', 'Look again')),
        )
      else if (open.isNotEmpty) ...[
        ..._workAsk(open.first, te),
        if (open.length > 1)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(askodoxWords(te, 'ఇంకా ${askodoxHowMany(open.length - 1, 'పని ఉంది', 'పనులు ఉన్నాయి')}.', '${open.length - 1} more after this.'), style: const TextStyle(fontSize: 14))),
      ] else if (questions.isNotEmpty)
        ..._question(questions.first, te)
      else if (noCamera && boss) ...[
        Text(askodoxWords(te, 'మీ షాప్‌కి ఇంకా కెమెరా పెట్టలేదు. పాత ఫోన్ అయినా, CCTV అయినా చాలు.', 'Your shop has no camera yet. An old phone or your CCTV is enough.'),
            key: const Key('askodoxSkillCameraNone'), style: _askStyle),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('askodoxSkillCameraSetup'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => _go('camera-eyes'),
          child: Text(askodoxWords(te, 'కెమెరా పెట్టు', 'Set up a camera')),
        ),
      ] else ...[
        ..._count(te),
        if (boss && _view['on'] != true && _view['has_staff'] == true)
          OutlinedButton(
            key: const Key('askodoxSkillCameraGive'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => ref.read(askodoxSkillCardRequestProvider.notifier).state = const AskodoxSkillCardRequest('camera_people'),
            child: Text(askodoxWords(te, 'ఈ పనులు స్టాఫ్‌కి పంపు', 'Send this work to the staff')),
          ),
      ],
      _lineText('askodoxSkillCameraLine', _line),
      TextButton(
        key: const Key('askodoxSkillCameraBig'),
        onPressed: () => _go('camera-jobs'),
        child: Text(askodoxWords(te, 'పెద్దగా చూడు (కెమెరా పనుల పేజీ)', 'See it big (camera jobs page)')),
      ),
    ]);
  }
}

// ============================================================================================ who gets which camera job

/// "కెమెరా పనులు ఎవరికి": ASKODOX's own suggestion by each person's role, అవును gives the jobs, సరిచెయ్యి opens the chips, కాదు
/// changes nothing.
class AskodoxCameraPeopleSkillCard extends ConsumerStatefulWidget {
  const AskodoxCameraPeopleSkillCard({super.key, required this.businessId, this.onDone});
  final String businessId;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxCameraPeopleSkillCard> createState() => _CameraPeopleState();
}

class _CameraPeopleState extends ConsumerState<AskodoxCameraPeopleSkillCard> with AutomaticKeepAliveClientMixin {
  AskodoxJson _view = const {};
  final Map<String, Set<String>> _picks = {};
  bool _loading = true, _busy = false, _editing = false, _closed = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  List<String> _words(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];

  Future<void> _open() async {
    try {
      _view = await _repo.cameraJobs(widget.businessId);
      final people = askodoxPosList(_view['people']);
      // Nobody holds a job yet: the suggestion by role, never an empty list to say yes to.
      final decided = people.any((p) => _words(p['jobs']).isNotEmpty);
      for (final p in people) {
        _picks['${p['id']}'] = {..._words(decided ? p['jobs'] : p['suggest'])};
      }
    } on AskodoxPosException catch (e) {
      if (mounted) _line = e.message(_te);
    }
    if (mounted) setState(() => _loading = false);
  }

  String _job(String key, bool te) {
    for (final j in askodoxPosList(_view['jobs'])) {
      if ('${j['key']}' == key) return '${te ? j['te'] : askodoxInWords(j['en'])}';
    }
    return key;
  }

  Future<void> _give() async {
    final te = _te;
    setState(() => _busy = true);
    try {
      await _repo.cameraJobsAssign(widget.businessId, 'yes', {
        for (final p in askodoxPosList(_view['people']))
          if (p['can_change'] == true) '${p['id']}': [...?_picks['${p['id']}']],
      });
      if (!mounted) return;
      final said = askodoxWords(te, 'కెమెరా పనులు ఇచ్చాను. పని కనిపించగానే వాళ్ళ ఫోన్‌కి వెళ్తుంది.', 'The camera jobs are given to your people. New work goes to their phones.');
      setState(() {
        _busy = false;
        _closed = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(te);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (_loading) return _marketingBox('askodoxSkillCameraPeople', [const LinearProgressIndicator()]);
    if (_closed) return _marketingBox('askodoxSkillCameraPeopleDone', [Text(_line, style: _askStyle)]);
    final people = askodoxPosList(_view['people']);
    if (people.isEmpty) {
      return _marketingBox('askodoxSkillCameraPeople', [
        Text(_line.isEmpty ? askodoxWords(te, 'ఇంకా స్టాఫ్ లేరు. కెమెరా పనులు మీకే వస్తాయి.', 'No staff yet. The camera work comes to you.') : _line, style: _askStyle),
      ]);
    }
    return _marketingBox('askodoxSkillCameraPeople', [
      Text(askodoxWords(te, 'కెమెరా పనులు ఇలా ఇవ్వనా?', 'Give out the camera jobs like this?'), style: _askStyle),
      for (final p in people)
        Padding(
          key: Key('askodoxSkillCameraPerson-${p['id']}'),
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['label']}'.isEmpty ? '${askodoxJobsRoleWord('${p['role']}', te: te)} ...${p['last4']}' : '${p['label']}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (_editing && p['can_change'] == true)
              Wrap(spacing: 6, children: [
                for (final j in _words(_view['offered']))
                  ActionChip(
                    key: Key('askodoxSkillCameraChip-${p['id']}-$j'),
                    label: Text('${_picks['${p['id']}']!.contains(j) ? '✓ ' : ''}${_job(j, te)}'),
                    onPressed: () => setState(() {
                      final mine = _picks['${p['id']}']!;
                      if (!mine.remove(j)) mine.add(j);
                    }),
                  ),
              ])
            else
              Text(
                  (_picks['${p['id']}'] ?? const {}).isEmpty
                      ? askodoxWords(te, 'కెమెరా పని లేదు', 'No camera job')
                      : [for (final j in _picks['${p['id']}']!) _job(j, te)].join(', '),
                  style: const TextStyle(fontSize: 15, height: 1.4)),
            if (p['signed_in'] != true && (_picks['${p['id']}'] ?? const {}).isNotEmpty)
              Text(askodoxWords(te, 'ఇంకా ASKODOX తెరవలేదు. తెరిచాకే మెసేజ్ వెళ్తుంది.', 'Has not opened ASKODOX yet. Messages start after that.'),
                  style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          ]),
        ),
      const SizedBox(height: 12),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxSkillCameraPeople',
        busy: _busy,
        onYes: () => unawaited(_give()),
        editing: _editing,
        onEdit: () => setState(() => _editing = !_editing),
        onNo: () => setState(() {
          _closed = true;
          _line = askodoxWords(te, 'సరే, పనులు ఏమీ మార్చలేదు.', 'Okay, no job was changed.');
        }),
      ),
      _lineText('askodoxSkillCameraPeopleLine', _line),
    ]);
  }
}
