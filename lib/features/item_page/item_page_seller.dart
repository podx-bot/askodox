import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart' show appConfigProvider;
import '../../shared/widgets/net_picture.dart';
import '../../shared/widgets/page_loading.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart' show askodoxParsePaise;
import '../pos/presentation/pos_common.dart';
import '../pos/presentation/pos_tiles.dart' show askodoxPosPhotoUrl, askodoxPosPickPhoto;
import '../steps/presentation/step_kit.dart';
import 'item_math.dart';
import 'item_page.dart';
import 'neat_photo.dart';

/// On an item of the shop: "how buyers see it" (owner 2026-12-31): its photos, two lines about it, size / cut / extras.
class AskodoxItemPageRow extends StatelessWidget {
  const AskodoxItemPageRow({super.key, required this.businessId, required this.product, required this.onSaved});
  final String businessId;
  final AskodoxJson product;
  final VoidCallback onSaved;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return ListTile(
      key: const Key('askodoxItemPageRow'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.storefront_outlined, color: AskodoxLook.accentText),
      title: Text(askodoxWords(te, 'కొనేవాళ్ళకి కనిపించే పేజీ', 'The page buyers see'), style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(askodoxWords(te, 'మరిన్ని ఫోటోలు, సైజు, ఎక్స్‌ట్రాలు', 'More photos, size, extras')),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        await Navigator.of(context, rootNavigator: true)
            .push(MaterialPageRoute<void>(builder: (_) => AskodoxItemPageEditor(businessId: businessId, product: product)));
        onSaved();
      },
    );
  }
}

class _Answer {
  _Answer(AskodoxJson o, String lang)
      : raw = o,
        name = TextEditingController(text: askodoxShopWord(o, lang)),
        add = TextEditingController(text: askodoxPosInt(o['add_paise']) > 0 ? _rupees(askodoxPosInt(o['add_paise'])) : '');
  final AskodoxJson raw;
  final TextEditingController name, add;

  static String _rupees(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);
  void dispose() {
    name.dispose();
    add.dispose();
  }
}

class _Question {
  _Question(this.raw, String lang)
      : many = raw['many'] == true,
        name = TextEditingController(text: askodoxShopWord(raw, lang)),
        answers = [for (final o in askodoxGroupAnswers(raw)) _Answer(o, lang)];
  final AskodoxJson raw;
  final TextEditingController name;
  final List<_Answer> answers;
  bool many;

  void dispose() {
    name.dispose();
    for (final a in answers) {
      a.dispose();
    }
  }
}

/// What the owner sets for the page. The ready questions of his kind of shop come from the server (kit_choices.txt), without a
/// price: he keeps the answers he has and says what each costs more.
class AskodoxItemPageEditor extends ConsumerStatefulWidget {
  const AskodoxItemPageEditor({super.key, required this.businessId, required this.product});
  final String businessId;
  final AskodoxJson product;

  @override
  ConsumerState<AskodoxItemPageEditor> createState() => _AskodoxItemPageEditorState();
}

class _AskodoxItemPageEditorState extends ConsumerState<AskodoxItemPageEditor> {
  final _about = TextEditingController();
  final List<_Question> _asks = [];
  List<AskodoxJson> _ready = const [];
  List<String> _photos = const [];
  late final AskodoxJson _product = {...widget.product}; // its first photo may come here
  int _most = 4;
  bool _loaded = false, _busy = false;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  String get _lang => Localizations.localeOf(context).languageCode;
  String get _pid => '${_product['id']}';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _about.dispose();
    for (final q in _asks) {
      q.dispose();
    }
    super.dispose();
  }

  void _put(AskodoxJson d) {
    for (final q in _asks) {
      q.dispose();
    }
    _asks
      ..clear()
      ..addAll([for (final g in askodoxPosList(d['choices'])) _Question(g, _lang)]);
    _about.text = '${d['about'] ?? ''}';
    _ready = askodoxPosList(d['ready']);
    _photos = [for (final p in (d['photos'] as List?) ?? const []) '$p'];
    _most = askodoxPosInt(d['most_photos']) > 0 ? askodoxPosInt(d['most_photos']) : 4;
    _loaded = true;
  }

  Future<void> _load() async {
    try {
      final d = await _repo.itemPage(widget.businessId, _pid);
      if (mounted) setState(() => _put(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// The answers as they are sent. A name the owner did not touch keeps its other languages; a new one is his own word.
  List<AskodoxJson>? _choices() {
    final out = <AskodoxJson>[];
    AskodoxJson named(AskodoxJson raw, String typed) => typed == askodoxShopWord(raw, _lang)
        ? {'id': raw['id'], 'name': raw['name'], 'name_te': raw['name_te'], 'name_hi': raw['name_hi']}
        : {'name': typed, if (_te) 'name_te': typed};
    for (final q in _asks) {
      final options = <AskodoxJson>[];
      for (final a in q.answers) {
        final name = a.name.text.trim(), add = a.add.text.trim();
        if (name.isEmpty) continue;
        final paise = add.isEmpty ? 0 : askodoxParsePaise(add);
        if (paise == null || paise < 0) {
          askodoxPosSnack(context, _te ? '"$name" ధర సరిగ్గా రాయండి.' : askodoxFill('Type the price of "{0}" as a number.', [name]));
          return null;
        }
        options.add({...named(a.raw, name), 'add_paise': paise});
      }
      if (options.isEmpty) continue;
      final asked = q.name.text.trim();
      out.add({...named(q.raw, asked.isEmpty ? askodoxWords(_te, 'ఎంచుకోండి', 'Choose') : asked), 'many': q.many, 'options': options});
    }
    return out;
  }

  Future<void> _save() async {
    final choices = _choices();
    if (choices == null) return;
    setState(() => _busy = true);
    try {
      final d = await _repo.itemPageSave(widget.businessId, _pid, choices: choices, about: _about.text.trim());
      if (!mounted) return;
      setState(() => _put(d));
      askodoxPosSnack(context, askodoxWords(_te, 'సేవ్ అయ్యింది. కొనేవాళ్ళకి ఇలాగే కనిపిస్తుంది.', 'Saved. Buyers see it like this now.'));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto(String source) async {
    final data = await askodoxPosPickPhoto(ref, source);
    if (data == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final first = '${_product['photo_at'] ?? ''}'.isEmpty && _photos.isEmpty;
      final neat = await askodoxNeatPhoto(context, _repo, businessId: widget.businessId, productId: _pid, photo: data);
      if (!mounted) return;
      if (first) {
        await _repo.setPhoto(widget.businessId, _pid, neat ?? data);
        _product['photo_at'] = DateTime.now().toIso8601String();
      } else {
        final out = await _repo.itemPhotoAdd(widget.businessId, _pid, neat ?? data);
        _photos = [..._photos, '${out['id']}'];
      }
      if (mounted) askodoxPosSnack(context, askodoxWords(_te, 'ఫోటో సేవ్ అయింది.', 'Photo saved.'));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dropPhoto(String id) async {
    setState(() => _busy = true);
    try {
      await _repo.itemPhotoDrop(widget.businessId, _pid, id);
      _photos = [for (final p in _photos) if (p != id) p];
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _more(String id) {
    final base = ref.read(appConfigProvider).apiBaseUrl;
    final path = '/api/pos/shops/${widget.businessId}/photo/more/$id';
    return base == null ? path : base.resolve(path).toString();
  }

  void _preview() {
    final choices = _choices();
    if (choices == null) return;
    final first = askodoxPosPhotoUrl(ref, widget.businessId, _product);
    unawaited(AskodoxItemPage.open(
        context,
        AskodoxItemPage(
          // The ids are the server's; for looking, each answer only needs one of its own.
          item: {
            ..._product,
            'about': _about.text.trim(),
            'choices': [
              for (final (i, g) in choices.indexed)
                {
                  ...g,
                  'id': 'q$i',
                  'options': [for (final (n, o) in askodoxPosList(g['options']).indexed) {...o, 'id': '$n'}],
                },
            ],
          },
          photos: [if (first.isNotEmpty) first, for (final p in _photos) _more(p)],
          pattern: '',
          shop: '',
          preview: true,
        )));
  }

  Widget _heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(text, style: TextStyle(fontSize: 18, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)));

  Widget _photoRow(bool te) {
    final first = askodoxPosPhotoUrl(ref, widget.businessId, _product);
    Widget frame(Widget child) => ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(width: 104, height: 104, child: child));
    return Wrap(spacing: 10, runSpacing: 10, children: [
      if (first.isNotEmpty) frame(AskodoxNetPicture(first, width: 104, height: 104)),
      for (final p in _photos)
        Stack(children: [
          frame(AskodoxNetPicture(_more(p), width: 104, height: 104)),
          Positioned(
            right: 0,
            top: 0,
            child: IconButton(
              key: Key('askodoxItemEditDrop-$p'),
              tooltip: askodoxWords(te, 'ఈ ఫోటో తీసేయి', 'Take this photo away'),
              style: IconButton.styleFrom(backgroundColor: AskodoxLook.sheet, minimumSize: const Size(48, 48)),
              onPressed: _busy ? null : () => unawaited(_dropPhoto(p)),
              icon: Icon(Icons.close_rounded, size: 20, color: AskodoxLook.text),
            ),
          ),
        ]),
      if (_photos.length < _most) ...[
        OutlinedButton.icon(
            key: const Key('askodoxItemEditCamera'),
            onPressed: _busy ? null : () => unawaited(_addPhoto('camera')),
            icon: const Icon(Icons.photo_camera_outlined, size: 20),
            label: Text(askodoxWords(te, 'ఫోటో తీయండి', 'Take photo'))),
        OutlinedButton.icon(
            key: const Key('askodoxItemEditGallery'),
            onPressed: _busy ? null : () => unawaited(_addPhoto('gallery')),
            icon: const Icon(Icons.photo_library_outlined, size: 20),
            label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery'))),
      ],
    ]);
  }

  Widget _card(int i, bool te) {
    final q = _asks[i];
    return AskodoxStepCard(
      key: Key('askodoxItemEditAsk-$i'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: AskodoxPosField(
                  controller: q.name,
                  label: askodoxWords(te, 'ఏం అడగాలి?', 'What to ask?'),
                  hint: askodoxWords(te, 'ఏ సైజు?', 'Which size?'),
                  maxLength: 60)),
          IconButton(
              key: Key('askodoxItemEditAskGone-$i'),
              tooltip: askodoxWords(te, 'ఈ ప్రశ్న తీసేయి', 'Take this question away'),
              onPressed: () => setState(() => _asks.removeAt(i).dispose()),
              icon: Icon(Icons.close_rounded, color: AskodoxLook.muted)),
        ]),
        Wrap(spacing: 8, children: [
          for (final many in const [false, true])
            ChoiceChip(
              key: Key('askodoxItemEditMany-$i-$many'),
              label: Text(many ? askodoxWords(te, 'ఎన్నైనా తీసుకోవచ్చు', 'Any of them') : askodoxWords(te, 'ఒకటే ఎంచుకోవాలి', 'Only one')),
              selected: q.many == many,
              onSelected: (_) => setState(() => q.many = many),
            ),
        ]),
        for (final (n, a) in q.answers.indexed)
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(flex: 3, child: AskodoxPosField(controller: a.name, label: askodoxWords(te, 'పేరు', 'Name'), maxLength: 40)),
            const SizedBox(width: 8),
            Expanded(
                flex: 2,
                child: AskodoxPosField(
                    controller: a.add, label: askodoxWords(te, '+ ₹ ఎక్కువ', '+ ₹ more'), hint: '0', number: true)),
            IconButton(
                key: Key('askodoxItemEditAnswerGone-$i-$n'),
                tooltip: askodoxWords(te, 'మా దగ్గర లేదు', 'We do not have it'),
                onPressed: () => setState(() => q.answers.removeAt(n).dispose()),
                icon: Icon(Icons.close_rounded, color: AskodoxLook.muted)),
          ]),
        if (q.answers.length < 8)
          TextButton.icon(
              key: Key('askodoxItemEditAnswer-$i'),
              onPressed: () => setState(() => q.answers.add(_Answer(const {}, _lang))),
              icon: const Icon(Icons.add_rounded),
              label: Text(askodoxWords(te, 'ఇంకోటి', 'One more'))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final left = [for (final g in _ready) if (!_asks.any((q) => q.raw['id'] == g['id'])) g];
    return AskodoxStepScaffold(
      key: const Key('askodoxItemEditor'),
      title: '${te && '${_product['name_te'] ?? ''}'.isNotEmpty ? _product['name_te'] : _product['name'] ?? ''}',
      more: [
        if (_loaded && AskodoxLook.fresh)
          AskodoxStepMore('askodoxItemEditPreview', askodoxWords(te, 'కొనేవాళ్ళకి ఎలా ఉంటుంది?', 'How do buyers see it?'), Icons.visibility_outlined, _preview),
      ],
      body: _error != null
          ? AskodoxPosError(error: _error!, onRetry: () {
              setState(() => _error = null);
              unawaited(_load());
            })
          : !_loaded
              ? const AskodoxPageLoading()
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                  _heading(askodoxWords(te, 'ఫోటోలు', 'Photos')),
                  _photoRow(te),
                  _heading(askodoxWords(te, 'దీని గురించి రెండు మాటలు', 'Two lines about it')),
                  AskodoxPosField(
                      key: const Key('askodoxItemEditAbout'),
                      controller: _about,
                      label: askodoxWords(te, 'ఎందుకు బాగుంటుంది?', 'Why is it good?'),
                      maxLength: 200),
                  _heading(askodoxWords(te, 'కొనేవాళ్ళు ఏం ఎంచుకోవచ్చు?', 'What can buyers choose?')),
                  Text(
                      askodoxWords(te, 'ఐటమ్ ధర = మామూలుది. ఎక్కువ డబ్బు ఉన్న వాటికి మాత్రమే + ₹ రాయండి.',
                          'The item\'s price = the ordinary one. Write + ₹ only where it costs more.'),
                      style: TextStyle(fontSize: 15, height: 1.45, color: AskodoxLook.muted)),
                  const SizedBox(height: 10),
                  for (var i = 0; i < _asks.length; i++) _card(i, te),
                  if (_asks.length < 4)
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final g in left)
                        ActionChip(
                            key: Key('askodoxItemEditReady-${g['id']}'),
                            avatar: const Icon(Icons.add_rounded, size: 18),
                            label: Text(askodoxShopWord(g, _lang)),
                            onPressed: () => setState(() => _asks.add(_Question(g, _lang)))),
                      ActionChip(
                          key: const Key('askodoxItemEditOwn'),
                          avatar: const Icon(Icons.add_rounded, size: 18),
                          label: Text(askodoxWords(te, 'నా సొంత ప్రశ్న', 'My own question')),
                          onPressed: () => setState(() => _asks.add(_Question(const {
                                'options': [<String, Object?>{}, <String, Object?>{}]
                              }, _lang)))),
                    ]),
                ]),
      bottom: !_loaded
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxItemEditSave'),
              label: askodoxWords(te, 'సేవ్', 'Save'),
              icon: Icons.check_rounded,
              busy: _busy,
              onPressed: _busy ? null : () => unawaited(_save())),
    );
  }
}
