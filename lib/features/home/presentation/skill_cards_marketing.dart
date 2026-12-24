part of 'skill_cards.dart';

// Marketing agent (design agents-chat-first section 13): an offer to the people around, the shop link, today's post and
// the customer list. ASKODOX fills everything; nothing leaves the phone before అవును.

/// The person's words without the asking part ("దీపావళి శుభాకాంక్షలు పోస్ట్ పెట్టు" -> "దీపావళి శుభాకాంక్షలు"). Only fills a box
/// the person sees before their yes; '' = they named nothing.
String askodoxCardSubject(String said) {
  final kept = [
    for (final w in said.split(RegExp(r'\s+')))
      if (w.isNotEmpty && !_askWord.hasMatch(w.toLowerCase())) w,
  ];
  while (kept.isNotEmpty && RegExp(r'^(up|a|an|the|my|for|about|on)$').hasMatch(kept.first.toLowerCase())) {
    kept.removeAt(0);
  }
  final left = kept.where((w) => !_dayWord.hasMatch(w.toLowerCase())).join();
  return left.length < 3 ? '' : kept.join(' ');
}

final _askWord = RegExp(
    r'^(పోస్ట్|పోస్టు|పోస్ట్‌|పెట్టు|పెట్టండి|పెట్టాలి|చేయి|చెయ్యి|చేయండి|చూపించు|చూపించండి|పంపు|పంపండి|post|make|put|create|show|please|karo|पोस्ट|डालो|बनाओ|करो|दिखाओ)[.,!?]*$');
final _dayWord = RegExp(r"^(ఈ|రోజు|ఈరోజు|నేటి|today|todays|today's|आज|का|की)[.,!?]*$");

/// A customer said in one line: the 10-digit number and the name left beside it. '' = not said.
({String name, String phone}) askodoxSaidCustomer(String said) {
  final latin = askodoxLatinDigits(said);
  final hit = RegExp(r'(?:\+?91[\s-]?)?([6-9](?:[\s-]?\d){9})(?!\d)').firstMatch(latin);
  if (hit == null) return (name: '', phone: '');
  final rest = latin.replaceRange(hit.start, hit.end, ' ').split(RegExp(r'[\s,.;:]+'));
  final name = [for (final w in rest) if (w.isNotEmpty && !_customerWord.hasMatch(w.toLowerCase())) w].join(' ');
  return (name: name, phone: hit.group(1)!.replaceAll(RegExp(r'\D'), ''));
}

final _customerWord = RegExp(
    r'^(కస్టమర్.*|కస్టమర్లు?|లిస్ట్.*|చేర్చు|చేర్చండి|పెట్టు|పెట్టండి|యాడ్|చేయి|చెయ్యి|సేవ్|కొత్త|చూపించు|చెప్పు|ఎంత|నంబర్|నెంబర్|ఫోన్|పేరు|గా|ని|కి|నా|add|save|new|customers?|list|number|phone|name|to|in|as|my|the|is|ग्राहक|जोड़ो|नंबर|नाम|नया|में)$');

Widget _marketingBox(String key, List<Widget> children) => Container(
      key: Key(key),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
    );

const _askStyle = TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.35);

Widget _lineText(String key, String line) => line.isEmpty
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(line, key: Key(key), style: TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.accentText)));

// ============================================================================================ offer

/// "ఆఫర్ పంపు": the offer ASKODOX made from the shop's own records (or the owner's words), its picture, how many people get
/// it and the price. అవును sends it once; సరిచెయ్యి opens the words; కాదు sends nothing.
class AskodoxOfferSkillCard extends ConsumerStatefulWidget {
  const AskodoxOfferSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxOfferSkillCard> createState() => _OfferCardState();
}

class _OfferCardState extends ConsumerState<AskodoxOfferSkillCard> with AutomaticKeepAliveClientMixin {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _words = TextEditingController();
  AskodoxJson _made = const {};
  Uint8List? _picture;
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  bool _closed = false;
  String _line = '';

  /// One id for this card: a second yes after a broken network can never send the offer twice.
  late final String _txn = 'ntc-card-${DateTime.now().microsecondsSinceEpoch}';
  late final AskodoxNoticeRepository _repo = ref.read(askodoxNoticeRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang => Localizations.localeOf(context).languageCode;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_make(widget.said));
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _words.dispose();
    super.dispose();
  }

  Future<void> _make(String say) async {
    setState(() {
      _loading = true;
      _line = '';
    });
    var answer = await _repo.draft(widget.businessId, say: say, lang: _lang);
    if (!mounted) return;
    // "ఆఫర్ పంపు" names no offer: the best one from the shop's own records.
    if (answer.ok && '${answer.data['want'] ?? ''}'.isNotEmpty) {
      answer = await _repo.draft(widget.businessId, lang: _lang);
      if (!mounted) return;
    }
    final d = answer.data;
    Uint8List? picture;
    try {
      final raw = '${d['image_base64'] ?? ''}';
      if (raw.isNotEmpty) picture = base64Decode(raw);
    } on FormatException {
      picture = null;
    }
    setState(() {
      _loading = false;
      if (!answer.ok) {
        _line = askodoxNoticeReason(answer.code, _te);
        return;
      }
      _made = d['empty'] == true ? const {} : AskodoxJson.from(d);
      _title.text = '${d['title'] ?? ''}';
      _body.text = '${d['body'] ?? ''}';
      _picture = picture;
    });
  }

  int _n(String key) => askodoxPosInt(_made[key]);

  Future<void> _send() async {
    final te = _te;
    if (_title.text.trim().isEmpty) {
      setState(() => _line = askodoxWords(te, 'ఆఫర్ ఏమిటో రాయండి.', 'Write what the offer is.'));
      return;
    }
    setState(() => _busy = true);
    final answer = await _repo.send(
      title: _title.text.trim(),
      body: _body.text.trim(),
      audience: '${_made['audience'] ?? 'followers'}',
      shopId: widget.businessId,
      km: (_made['radius_km'] as num?)?.toDouble() ?? 3,
      image: _picture,
      imageMime: _picture == null ? '' : '${_made['image_mime'] ?? ''}',
      clientTxnId: _txn,
      ref: '${_made['ref'] ?? ''}',
      auto: _made['auto'] == true && _title.text.trim() == '${_made['title']}' && _body.text.trim() == '${_made['body']}',
      lang: '${_made['ref'] ?? ''}'.isEmpty ? '' : _lang,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!answer.ok) {
        _line = askodoxNoticeReason(answer.code, te);
        return;
      }
      final people = askodoxPosInt(answer.data['people'] ?? _made['people']);
      _closed = true;
      _line = askodoxWords(te, '$people మందికి ఆఫర్ పంపుతున్నాను. ఎంతమంది చూశారో 3 గంటల తర్వాత చెప్తాను.',
          'Sending the offer to $people people. I will tell you in 3 hours how many saw it.');
    });
    if (answer.ok) {
      ref.invalidate(askodoxOfferHomeProvider);
      widget.onDone?.call(_line);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (_loading) return _marketingBox('askodoxSkillOffer', [const LinearProgressIndicator()]);
    if (_closed) {
      return _marketingBox('askodoxSkillOfferDone', [Text(_line, style: _askStyle)]);
    }
    final stop = _made.isEmpty ? '' : askodoxNoticeStop(_made);
    final cost = _made['charging'] == true
        ? askodoxWords(te, 'మొత్తం ${askodoxNoticeRupees(_n('cost_paise'))}', 'Total ${askodoxNoticeRupees(_n('cost_paise'))}')
        : askodoxWords(te, 'ఇప్పుడు ఉచితం', 'Free for now');
    return _marketingBox('askodoxSkillOffer', [
      if (_made.isEmpty) ...[
        Text(askodoxWords(te, 'ఏ ఆఫర్ చెప్పాలి? ఉదా: "ఆదివారం చికెన్ కిలో ₹20 తగ్గింపు".', 'Which offer? E.g. "₹20 off a kg of chicken on Sunday".'),
            style: _askStyle),
        const SizedBox(height: 8),
        TextField(key: const Key('askodoxSkillOfferWords'), controller: _words, maxLines: 2, minLines: 1),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('askodoxSkillOfferMake'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => _words.text.trim().length < 3 ? null : unawaited(_make(_words.text.trim())),
          child: Text(askodoxWords(te, 'ఆఫర్ తయారు చేయి', 'Make the offer')),
        ),
      ] else ...[
        if (_picture != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.memory(_picture!, key: const Key('askodoxSkillOfferPicture'), height: 190, fit: BoxFit.contain, excludeFromSemantics: true),
          ),
        const SizedBox(height: 8),
        if (_editing) ...[
          TextField(
              key: const Key('askodoxSkillOfferTitle'),
              controller: _title,
              maxLength: 60,
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఆఫర్', 'Offer'))),
          TextField(
              key: const Key('askodoxSkillOfferBody'),
              controller: _body,
              maxLength: 200,
              minLines: 1,
              maxLines: 2,
              decoration: InputDecoration(labelText: askodoxWords(te, 'వివరాలు', 'Details'))),
        ] else ...[
          Text(_title.text, style: _askStyle),
          if (_body.text.isNotEmpty) Text(_body.text, style: const TextStyle(fontSize: 15, height: 1.4)),
        ],
        const SizedBox(height: 10),
        if (stop.isEmpty) ...[
          Text(askodoxWords(te, '${_n('people')} మందికి పంపనా? $cost.', 'Send it to ${_n('people')} people? $cost.'),
              key: const Key('askodoxSkillOfferAsk'), style: _askStyle),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillOffer',
            busy: _busy,
            onYes: () => unawaited(_send()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _closed = true;
              _line = askodoxWords(te, 'సరే, ఆఫర్ పంపలేదు.', 'Okay, the offer was not sent.');
            }),
          ),
        ] else
          Text(askodoxNoticeReason(stop, te), key: const Key('askodoxSkillOfferStop'), style: const TextStyle(fontSize: 15, height: 1.4)),
        if (stop == 'nobody')
          OutlinedButton(
            key: const Key('askodoxSkillOfferLink'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => unawaited(context.push('/pos/${widget.businessId}/link')),
            child: Text(askodoxWords(te, 'నా షాప్ లింక్ పంపు', 'Share my shop link')),
          ),
      ],
      _lineText('askodoxSkillOfferLine', _line),
      TextButton(
        key: const Key('askodoxSkillOfferBig'),
        onPressed: () => unawaited(context.push('/notices/new?shop=${Uri.encodeQueryComponent(widget.businessId)}')),
        child: Text(askodoxWords(te, 'పెద్దగా చూడు (ఆఫర్ పేజీ)', 'See it big (offer page)')),
      ),
    ]);
  }
}

// ============================================================================================ shop link

/// "నా షాప్ లింక్": made with one yes (name filled in), then sent on WhatsApp with one yes. సరిచెయ్యి = another name.
class AskodoxLinkSkillCard extends ConsumerStatefulWidget {
  const AskodoxLinkSkillCard({super.key, required this.businessId, this.onDone});
  final String businessId;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxLinkSkillCard> createState() => _LinkCardState();
}

class _LinkCardState extends ConsumerState<AskodoxLinkSkillCard> with AutomaticKeepAliveClientMixin {
  final _slug = TextEditingController();
  AskodoxJson _data = const {};
  bool _loaded = false;
  bool _editing = false;
  bool _busy = false;
  bool _closed = false;
  bool _emptyIsFine = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxJson get _link => askodoxPosMap(_data['link']);
  bool get _isMade => _link.isNotEmpty;
  bool get _isOff => _isMade && _link['enabled'] == false;
  /// The page is made but the shop has no items yet: customers would open an empty page. Older servers send no count.
  bool get _isEmpty => _isMade && !_isOff && !_emptyIsFine && _data['items_count'] == 0;
  String get _url => '${_link['url'] ?? ''}';
  String get _shop => '${askodoxPosMap(_data['shop'])['name'] ?? ''}';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _slug.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.shopLink(widget.businessId);
      if (!mounted) return;
      setState(() {
        _data = d;
        _loaded = true;
        _slug.text = '${_link['slug'] ?? d['suggested_slug'] ?? ''}';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _line = e.message(_te);
        });
      }
    }
  }

  Future<void> _save() async {
    final te = _te;
    final slug = askodoxCleanSlug(_slug.text);
    final problem = askodoxSlugProblem(slug);
    if (problem.isNotEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxSlugProblemText(problem, te) ?? '';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      // Everything else keeps the shop's own settings (a new link gets the server's: menu, prices, call, map, own UPI).
      final out = await _repo.saveShopLink(widget.businessId, {'slug': slug, if (_isOff) 'enabled': true});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _editing = false;
        _data = {..._data, 'link': out['link']};
        _line = askodoxWords(te, 'మీ షాప్ లింక్ సిద్ధం.', 'Your shop link is ready.');
      });
      widget.onDone?.call(_line);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.code.startsWith('slug_')) _editing = true;
        _line = e.code == 'slug_taken' ? askodoxSlugProblemText('taken', te)! : e.message(te);
      });
    }
  }

  Future<void> _share() async {
    final te = _te;
    final text = askodoxShopLinkShareText(_shop, _url, te);
    final opened = await askodoxOpenOutside(null, Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), source: 'skill_card');
    if (!opened) await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _line = opened
        ? askodoxWords(te, 'WhatsApp తెరిచాను. ఎవరికి పంపాలో అక్కడ ఎంచుకోండి.', 'WhatsApp is open. Choose there who to send it to.')
        : askodoxWords(te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
  }

  Future<void> _addItems() async {
    await context.push('/desk/${widget.businessId}/menu');
    if (mounted) await _load();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _url));
    if (mounted) setState(() => _line = askodoxWords(_te, 'లింక్ కాపీ అయింది.', 'Link copied.'));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (!_loaded) return _marketingBox('askodoxSkillLink', [const LinearProgressIndicator()]);
    final owner = _data['can_change'] == true;
    final ask = _data.isEmpty || (!owner && (!_isMade || _isOff))
        ? ''
        : _editing
            ? askodoxWords(te, 'ఈ పేరుతో ఉంచనా?', 'Keep it with this name?')
            : !_isMade
                ? askodoxWords(te, 'కస్టమర్లు మెనూ చూసి ఆర్డర్ చేసే పేజీ. ఈ పేరుతో తయారు చేయనా?',
                    'A page where customers see the menu and order. Make it with this name?')
                : _isOff
                    ? askodoxWords(te, 'మీ లింక్ ఆఫ్‌లో ఉంది. ఆన్ చేయనా?', 'Your link is off. Turn it on?')
                    : _isEmpty && owner
                        ? askodoxWords(te, 'ఈ షాప్‌లో ఇంకా ఐటమ్స్ లేవు, పేజీ ఖాళీగా కనిపిస్తుంది. ముందు ఐటమ్స్ పెడదామా?',
                            'This shop has no items yet, so the page looks empty. Add the items first?')
                        : askodoxWords(te, 'WhatsApp లో కస్టమర్లకి పంపనా?', 'Send it to customers on WhatsApp?');
    final number = '${_link['whatsapp'] ?? _data['whatsapp_default'] ?? ''}';
    final views = askodoxLinkCount(askodoxPosMap(_data['stats']), 'week', const ['view']);
    return _marketingBox('askodoxSkillLink', [
      if (_data.isNotEmpty) ...[
        if (_editing)
          TextField(
              key: const Key('askodoxSkillLinkName'),
              controller: _slug,
              decoration: const InputDecoration(prefixText: 'askodox.com/s/'))
        else
          Text('askodox.com/s/${_slug.text}', key: const Key('askodoxSkillLinkUrl'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AskodoxLook.accentText)),
        if (number.isNotEmpty && !_isMade)
          Text(askodoxWords(te, 'ఆ పేజీలో కస్టమర్లకి కనిపించే WhatsApp నంబర్: $number', 'WhatsApp number customers will see there: $number'),
              key: const Key('askodoxSkillLinkNumber'), style: const TextStyle(fontSize: 14, height: 1.4)),
        if (_isMade && views > 0)
          Text(askodoxWords(te, 'ఈ వారం $views సార్లు చూశారు', 'Seen $views times this week'), style: const TextStyle(fontSize: 14)),
        const SizedBox(height: 10),
      ],
      if (_closed)
        const SizedBox.shrink()
      else if (ask.isEmpty && _data.isNotEmpty)
        Text(askodoxWords(te, 'షాప్ లింక్‌ని షాప్ ఓనర్ మాత్రమే తయారు చేయగలరు.', 'Only the shop owner can make the shop link.'), style: _askStyle)
      else if (ask.isNotEmpty) ...[
        Text(ask, style: _askStyle),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillLink',
          busy: _busy,
          onYes: () => unawaited(_editing || !_isMade || _isOff
              ? _save()
              : _isEmpty && owner
                  ? _addItems()
                  : _share()),
          editing: _editing,
          onEdit: owner ? () => setState(() => _editing = !_editing) : null,
          onNo: () => setState(() {
            if (_editing && _isMade) {
              _editing = false;
              _slug.text = '${_link['slug']}';
              _line = '';
            } else if (_isEmpty && owner) {
              _emptyIsFine = true; // not now: the page can still be sent
              _line = '';
            } else {
              _closed = true;
              _line = askodoxWords(te, 'సరే, ఏమీ పంపలేదు.', 'Okay, nothing was sent.');
            }
          }),
        ),
        if (_isMade && !_isOff && !_editing)
          TextButton(
              key: const Key('askodoxSkillLinkCopy'),
              onPressed: () => unawaited(_copy()),
              child: Text(askodoxWords(te, 'లింక్ కాపీ చేయి', 'Copy the link'))),
      ],
      _lineText('askodoxSkillLinkLine', _line),
      TextButton(
        key: const Key('askodoxSkillLinkBig'),
        onPressed: () => unawaited(context.push('/pos/${widget.businessId}/link')),
        child: Text(askodoxWords(te, 'పెద్దగా చూడు (QR పోస్టర్, రంగు)', 'See it big (QR poster, colour)')),
      ),
    ]);
  }
}

// ============================================================================================ today's post

/// "ఈ రోజు పోస్ట్": the picture followers will see, from the owner's words or the shop's best offer. అవును posts it.
class AskodoxPostSkillCard extends ConsumerStatefulWidget {
  const AskodoxPostSkillCard({super.key, required this.businessId, this.shopName = '', this.said = '', this.onDone});
  final String businessId;
  final String shopName;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxPostSkillCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<AskodoxPostSkillCard> with AutomaticKeepAliveClientMixin {
  final _picKey = GlobalKey();
  late final _caption = TextEditingController(text: askodoxCardSubject(widget.said));
  Uint8List? _picture;
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  bool _drawing = false;
  bool _closed = false;
  String _line = '';

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  /// Nothing said: the shop's own best offer is the post, picture included (its records only; nothing is sent).
  Future<void> _start() async {
    if (_caption.text.isEmpty) {
      final answer = await ref
          .read(askodoxNoticeRepositoryProvider)
          .draft(widget.businessId, lang: Localizations.localeOf(context).languageCode);
      if (!mounted) return;
      final d = answer.data;
      final title = '${d['title'] ?? ''}';
      if (answer.ok && title.isNotEmpty) {
        _caption.text = [title, '${d['body'] ?? ''}'].where((s) => s.isNotEmpty).join('\n');
        try {
          final raw = '${d['image_base64'] ?? ''}';
          if (raw.isNotEmpty) _picture = base64Decode(raw);
        } on FormatException {
          _picture = null;
        }
      }
    }
    setState(() {
      _loading = false;
      _editing = _caption.text.isEmpty;
    });
  }

  Future<void> _draw() async {
    final te = _te;
    final subject = _caption.text.trim();
    if (subject.length < 3 || _drawing) return;
    setState(() {
      _drawing = true;
      _line = '';
    });
    final result = await ref.read(imageStudioServiceProvider).edit(
          prompt: askodoxShopPostDesignPrompt(subject: subject, shop: widget.shopName, te: te),
          images: const [],
          language: te ? 'te' : 'en',
          authToken: ref.read(authSessionProvider).tokenPlaceholder,
        );
    if (!mounted) return;
    setState(() {
      _drawing = false;
      if (result.ok) {
        _picture = result.bytes;
      } else {
        _line = askodoxWords(te, 'బొమ్మ ఇప్పుడు రాలేదు. ఇలాగే పోస్ట్ చేయొచ్చు.', 'No picture this time. You can post it as it is.');
      }
    });
  }

  Future<void> _post() async {
    final te = _te;
    final text = _caption.text.trim();
    if (text.isEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxWords(te, 'దేని గురించో ఒక మాట రాయండి.', 'Write one line about what it is.');
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final boundary = _picKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: _picture == null ? 2 : 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await ref
          .read(askodoxPosRepositoryProvider)
          .createShopPost(widget.businessId, text, base64Encode(data!.buffer.asUint8List()));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _closed = true;
        _line = askodoxWords(te, 'పోస్ట్ అయింది. మీ షాప్‌ని ఫాలో చేసేవాళ్ళకి కనిపిస్తుంది.', 'Posted. People who follow your shop will see it.');
      });
      widget.onDone?.call(_line);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _line = e.message(te);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _line = askodoxWords(te, 'ఇప్పుడు పోస్ట్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not post now. Try again.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (_loading) return _marketingBox('askodoxSkillPost', [const LinearProgressIndicator()]);
    final caption = _caption.text.trim();
    return _marketingBox('askodoxSkillPost', [
      if (caption.isNotEmpty)
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: RepaintBoundary(
              key: _picKey,
              child: AskodoxBrandedPostCard(
                  shopName: widget.shopName.isEmpty ? 'ASKODOX' : widget.shopName, caption: caption, picture: _picture),
            ),
          ),
        ),
      if (_editing && !_closed) ...[
        const SizedBox(height: 8),
        TextField(
          key: const Key('askodoxSkillPostWords'),
          controller: _caption,
          maxLength: 300,
          minLines: 1,
          maxLines: 3,
          onChanged: (_) => setState(() => _picture = null), // the old picture carries the old words
          decoration: InputDecoration(
              labelText: askodoxWords(te, 'దేని గురించి? ఉదా: సంక్రాంతి శుభాకాంక్షలు', 'What about? E.g. Sankranti wishes')),
        ),
        OutlinedButton(
          key: const Key('askodoxSkillPostDraw'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _drawing || caption.length < 3 ? null : () => unawaited(_draw()),
          child: Text(_drawing ? askodoxWords(te, 'బొమ్మ వేస్తున్నాను…', 'Drawing…') : askodoxWords(te, 'బొమ్మ వేయి', 'Draw a picture')),
        ),
      ],
      const SizedBox(height: 10),
      if (!_closed) ...[
        Text(askodoxWords(te, 'మీ షాప్‌ని ఫాలో చేసేవాళ్ళకి పోస్ట్ చేయనా?', 'Post it for the people who follow your shop?'), style: _askStyle),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillPost',
          busy: _busy || _drawing,
          onYes: () => unawaited(_post()),
          editing: _editing,
          onEdit: () => setState(() => _editing = !_editing),
          onNo: () => setState(() {
            _closed = true;
            _line = askodoxWords(te, 'సరే, పోస్ట్ చేయలేదు.', 'Okay, nothing was posted.');
          }),
        ),
      ],
      _lineText('askodoxSkillPostLine', _line),
    ]);
  }
}

// ============================================================================================ customers

/// "రవి 9876543210 కస్టమర్ గా పెట్టు" -> one yes saves them. A name alone finds that customer. Nothing said = the people who
/// already ordered but are not in the list, one at a time.
class AskodoxCustomersSkillCard extends ConsumerStatefulWidget {
  const AskodoxCustomersSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxCustomersSkillCard> createState() => _CustomersCardState();
}

class _CustomersCardState extends ConsumerState<AskodoxCustomersSkillCard> with AutomaticKeepAliveClientMixin {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  List<AskodoxJson> _people = const [];
  List<AskodoxJson> _waiting = const [];
  List<AskodoxJson> _found = const [];
  bool _loaded = false;
  bool _asking = false;
  bool _suggested = false;
  bool _editing = false;
  bool _busy = false;
  String _bought = ''; // whose old bills are open under the name
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  static String _ten(Object? phone) {
    final d = '${phone ?? ''}'.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  AskodoxJson? _known(String phone) => phone.length != 10 ? null : _people.where((c) => _ten(c['phone']) == phone).firstOrNull;

  Future<void> _load() async {
    try {
      final people = await _repo.customers(widget.businessId);
      var waiting = const <AskodoxJson>[];
      try {
        waiting = await _repo.customerSuggestions(widget.businessId);
      } on AskodoxPosException catch (_) {} // the list itself still works
      if (!mounted) return;
      final said = askodoxSaidCustomer(widget.said);
      setState(() {
        _people = people;
        _waiting = waiting;
        _loaded = true;
        if (said.phone.isNotEmpty) {
          _name.text = said.name;
          _phone.text = said.phone;
          final known = _known(said.phone);
          if (known != null) {
            _found = [known];
          } else {
            _asking = true;
            _editing = said.name.isEmpty;
          }
          return;
        }
        final words = [for (final w in widget.said.split(RegExp(r'\s+'))) if (!_customerWord.hasMatch(w.toLowerCase())) w].join(' ');
        final hits = [for (final c in people) (c, askodoxNameHits('${c['name']}', words))];
        final best = hits.fold(0, (m, h) => h.$2 > m ? h.$2 : m);
        _found = best == 0 ? const [] : [for (final h in hits) if (h.$2 == best) h.$1].take(5).toList();
        if (_found.isEmpty) _next();
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _line = e.message(_te);
        });
      }
    }
  }

  /// The next person who ordered but is not in the list (inside setState).
  void _next() {
    _suggested = _waiting.isNotEmpty;
    _asking = _waiting.isNotEmpty;
    _name.text = _asking ? '${_waiting.first['name'] ?? ''}' : '';
    _phone.text = _asking ? _ten(_waiting.first['phone']) : '';
    _editing = _asking && _name.text.isEmpty;
  }

  Future<void> _save() async {
    final te = _te;
    final name = _name.text.trim(), phone = _ten(askodoxLatinDigits(_phone.text));
    final known = _known(phone);
    final problem = name.isEmpty
        ? askodoxWords(te, 'పేరు రాయండి.', 'Write the name.')
        : (phone.isNotEmpty && !RegExp(r'^[6-9]\d{9}$').hasMatch(phone))
            ? askodoxWords(te, 'ఫోన్ నంబర్ 10 అంకెలు ఉండాలి.', 'The phone number needs 10 digits.')
            : known != null
                ? askodoxWords(te, 'ఈ నంబర్ ఇప్పటికే ${known['name']} పేరుతో ఉంది.', 'This number is already saved as ${known['name']}.')
                : '';
    if (problem.isNotEmpty) {
      setState(() {
        _editing = true;
        _line = problem;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final saved = await _repo.addCustomer(widget.businessId, {'name': name, 'phone': phone});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _people = [..._people, {...saved, 'name': name, 'phone': phone}];
        _line = askodoxWords(te, '$name కస్టమర్ల లిస్ట్‌లో చేరారు.', '$name is in the customer list.');
        _waiting = [for (final w in _waiting) if (_ten(w['phone']) != phone) w];
        _next();
      });
      widget.onDone?.call(_line);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // Cut off: the first yes may already be saved, and a second one would add the person twice.
        _line = e.retryable
            ? askodoxWords(te, 'నెట్ మధ్యలో ఆగింది. మళ్ళీ పెట్టే ముందు కింద "పెద్దగా చూడు" లో ఉందో లేదో చూడండి.',
                'The network broke off. Before adding again, check in "See it big" whether it was saved.')
            : e.message(te);
      });
    }
  }

  Future<void> _no() async {
    final phone = _phone.text;
    final skip = _suggested;
    setState(() {
      _line = skip ? '' : askodoxWords(_te, 'సరే, ఎవరినీ చేర్చలేదు.', 'Okay, nobody was added.');
      if (skip) _waiting = _waiting.skip(1).toList();
      if (skip) {
        _next();
      } else {
        _asking = false;
      }
    });
    if (skip) {
      try {
        await _repo.skipCustomerSuggestion(widget.businessId, phone);
      } on AskodoxPosException catch (_) {} // asked again another day, nothing lost
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = _te;
    if (!_loaded) return _marketingBox('askodoxSkillCustomers', [const LinearProgressIndicator()]);
    final times = _suggested && _waiting.isNotEmpty ? askodoxPosInt(_waiting.first['times']) : 0;
    return _marketingBox('askodoxSkillCustomers', [
      if (_line.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_line, key: const Key('askodoxSkillCustomersLine'), style: TextStyle(fontSize: 15, color: AskodoxLook.accentText))),
      for (final c in _found) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
              [
                '${c['name']}',
                if (_ten(c['phone']).isNotEmpty) _ten(c['phone']),
                if (askodoxPosInt(c['balance_paise']) > 0)
                  askodoxWords(te, 'బాకీ ${askodoxStepRupees(askodoxPosInt(c['balance_paise']))}', 'owes ${askodoxStepRupees(askodoxPosInt(c['balance_paise']))}'),
              ].join('  ·  '),
              key: Key('askodoxSkillCustomersFound-${c['id']}'),
              style: _askStyle),
        ),
        if (_bought == '${c['id']}')
          AskodoxBillsSkillCard(businessId: widget.businessId, customer: c)
        else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: Key('askodoxSkillCustomersBought-${c['id']}'),
              onPressed: () => setState(() => _bought = '${c['id']}'),
              child: Text(askodoxWords(te, 'ఏం కొన్నారు?', 'What did they buy?')),
            ),
          ),
      ],
      if (_asking) ...[
        if (_editing) ...[
          TextField(
              key: const Key('askodoxSkillCustomersName'),
              controller: _name,
              decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'))),
          TextField(
              key: const Key('askodoxSkillCustomersPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ నంబర్', 'Phone number'))),
          const SizedBox(height: 8),
        ] else
          Text([_name.text, _phone.text].where((s) => s.isNotEmpty).join('  ·  '), key: const Key('askodoxSkillCustomersWho'), style: _askStyle),
        if (times > 0)
          Text(askodoxWords(te, 'ఇప్పటికి $times సార్లు కొన్నారు', 'Bought $times times so far'), style: const TextStyle(fontSize: 14)),
        const SizedBox(height: 6),
        Text(askodoxWords(te, 'కస్టమర్ల లిస్ట్‌లో చేర్చనా?', 'Add to the customer list?'), style: _askStyle),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxSkillCustomers',
          busy: _busy,
          onYes: () => unawaited(_save()),
          editing: _editing,
          onEdit: () => setState(() => _editing = !_editing),
          onNo: () => unawaited(_no()),
        ),
      ] else if (_found.isEmpty) ...[
        Text(
            _people.isEmpty
                ? askodoxWords(te, 'కస్టమర్ల లిస్ట్ ఇంకా ఖాళీ.', 'The customer list is still empty.')
                : askodoxWords(te, 'మీ లిస్ట్‌లో ${_people.length} మంది కస్టమర్లు.', '${_people.length} customers in your list.'),
            key: const Key('askodoxSkillCustomersCount'),
            style: _askStyle),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('askodoxSkillCustomersNew'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => setState(() {
            _asking = _editing = true;
            _suggested = false;
            _line = '';
          }),
          child: Text(askodoxWords(te, 'కొత్త కస్టమర్‌ని చేర్చు', 'Add a new customer')),
        ),
      ],
      TextButton(
        key: const Key('askodoxSkillCustomersBig'),
        onPressed: () => unawaited(context.push('/pos/${widget.businessId}/customers')),
        child: Text(askodoxWords(te, 'పెద్దగా చూడు (కస్టమర్ల పేజీ)', 'See it big (customers page)')),
      ),
    ]);
  }
}
