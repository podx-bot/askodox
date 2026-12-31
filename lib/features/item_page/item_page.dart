import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/net_picture.dart';
import '../fast_bill/fast_bill_logic.dart' show askodoxHearBill;
import '../guide/eye_bar.dart' show AskodoxEyeBarWords, AskodoxSideMic;
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_commands.dart' show AskodoxPosItemRef;
import '../pos/domain/pos_item_icons.dart';
import '../pos/domain/shop_forms.dart' show askodoxUnitWord;
import '../steps/presentation/step_kit.dart';
import 'item_math.dart';

/// What the buyer chose on an item's page; [qty] 0 = take it out again.
typedef AskodoxItemWay = ({List<String> picks, double qty, String note});

/// A button on the photo: only what this item really has (its video, turning it, seeing it on oneself, a better price).
class AskodoxItemDoor {
  const AskodoxItemDoor(this.id, this.icon, this.label, this.onTap);
  final String id;
  final IconData icon;
  final String label;
  final Future<void> Function(BuildContext context, double qty) onTap;
}

/// One of the small boxes under the name. A box without a true value is not made.
typedef AskodoxItemBox = ({IconData icon, String label, String value});

/// THE PAGE OF ONE ITEM (owner 2026-12-31, on two burger pages of a reel: "see how good it looks; ours must look like that",
/// then "the chat box and the side button must stay: on such pages a small mic in the side button"). Design
/// `docs/designs/item-page/`. It chooses; the page that opened it keeps the order. No route of its own: Back returns there.
class AskodoxItemPage extends StatefulWidget {
  const AskodoxItemPage({
    super.key,
    required this.item,
    required this.photos,
    required this.pattern,
    required this.shop,
    this.boxes = const [],
    this.doors = const [],
    this.start,
    this.agreed,
    this.liked = false,
    this.onLike,
    this.link = '',
    this.preview = false,
  });

  final AskodoxJson item;

  /// Addresses of its photos, the first one first.
  final List<String> photos;

  /// The route in front, whose bar waits behind the side mic while this page is there.
  final String pattern;
  final String shop;
  final List<AskodoxItemBox> boxes;
  final List<AskodoxItemDoor> doors;

  /// The way already in the order (then the button changes it).
  final AskodoxItemWay? start;

  /// The price agreed with the shop for this many, or null.
  final int? Function(double qty)? agreed;
  final bool liked;
  final ValueChanged<bool>? onLike;

  /// The shop's public page, to send the item to somebody.
  final String link;

  /// The shop looks at its own item: nothing can be added.
  final bool preview;

  static Future<AskodoxItemWay?> open(BuildContext context, AskodoxItemPage page) =>
      Navigator.of(context).push<AskodoxItemWay>(MaterialPageRoute(builder: (_) => page));

  @override
  State<AskodoxItemPage> createState() => _AskodoxItemPageState();
}

class _AskodoxItemPageState extends State<AskodoxItemPage> {
  static const _device = MethodChannel('com.askodox.app/device');

  late final Set<String> _picks = {...(widget.start?.picks ?? askodoxFirstPicks(widget.item))};
  late double _qty = widget.start?.qty ?? _least;
  late final _note = TextEditingController(text: widget.start?.note ?? '');
  late bool _liked = widget.liked;
  final _pages = PageController();
  final _question = GlobalKey();
  int _at = 0;
  String _told = '';
  bool _asked = false; // the open question was pointed at

  AskodoxJson get _item => widget.item;
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang => Localizations.localeOf(context).languageCode;
  List<double> get _amounts => askodoxItemAmounts(_item);
  double get _step => askodoxQtyStep(_item);
  double get _least => _amounts.isEmpty ? 1 : (_amounts.contains(1) ? 1 : _amounts.first);
  int get _total => askodoxLinePaise(_item, _picks, _qty, agreedPaise: widget.agreed?.call(_qty));
  String get _name => askodoxShopWord(_item, _lang);

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.takeQuick(widget.pattern, _heard);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_told == _lang) return;
    _told = _lang;
    final te = _te;
    String box(IconData icon) => widget.boxes.where((b) => b.icon == icon).map((b) => '${b.label}: ${b.value}').join(', ');
    if (widget.preview) return;
    AskodoxSideMic.on(this, widget.pattern,
        about: askodoxItemFacts(_item,
            shop: widget.shop,
            price: askodoxStepPaise(askodoxPosInt(_item['price_paise'])),
            comes: box(Icons.schedule_rounded),
            fee: box(Icons.delivery_dining_rounded)),
        asks: [
          askodoxWords(te, 'ఇది ఎలా ఉంటుంది?', 'What is this like?'),
          if (widget.boxes.any((b) => b.icon == Icons.schedule_rounded)) askodoxWords(te, 'ఎప్పటికి వస్తుంది?', 'When will it come?'),
          askodoxWords(te, 'ఎంత మందికి సరిపోతుంది?', 'For how many is it enough?'),
        ]);
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseQuick(widget.pattern, _heard);
    AskodoxSideMic.off(this);
    _pages.dispose();
    _note.dispose();
    super.dispose();
  }

  /// "ఫుల్ ప్లేట్, ఎగ్, రెండు": taken here only when every word is one of this item's own answers, its name or a number. Anything
  /// else is a question for the AI.
  bool _heard(String words) {
    if (!mounted || widget.preview) return false;
    final answers = askodoxItemAnswers(_item).toList();
    final heard = askodoxHearBill(words, [
      AskodoxPosItemRef(id: '*', name: '${_item['name'] ?? ''}', nameTe: '${_item['name_te'] ?? ''}', unit: '${_item['unit'] ?? 'pcs'}'),
      for (final (key, o, _) in answers)
        AskodoxPosItemRef(id: key, name: '${o['name'] ?? ''}', nameTe: '${o['name_te'] ?? ''}', unit: 'pcs'),
    ]);
    if (!heard.clear || heard.lines.isEmpty) return false;
    setState(() {
      for (final l in heard.lines) {
        if (l.item.id != '*') _take(l.item.id, on: true);
        if (l.item.id == '*' || l.qtyMilli != 1000) _qty = (l.qtyMilli / 1000).clamp(_step, 50).toDouble();
      }
    });
    return true;
  }

  void _take(String key, {bool? on}) {
    for (final g in askodoxItemGroups(_item)) {
      final mine = [for (final o in askodoxGroupAnswers(g)) '${g['id']}.${o['id']}'];
      if (!mine.contains(key)) continue;
      if (g['many'] == true) {
        (on ?? !_picks.contains(key)) ? _picks.add(key) : _picks.remove(key);
      } else {
        _picks
          ..removeAll(mine)
          ..add(key);
      }
    }
    _asked = false;
  }

  void _more(double by) {
    final least = widget.start == null ? (_amounts.isEmpty ? 1.0 : math.min(_least, _amounts.first)) : 0.0;
    setState(() => _qty = (_qty + by).clamp(least, 50).toDouble());
  }

  void _done() {
    if (_qty > 0 && askodoxOpenQuestion(_item, _picks) != null) {
      setState(() => _asked = true);
      final at = _question.currentContext;
      if (at != null) unawaited(Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 250), alignment: .3));
      return;
    }
    Navigator.of(context).pop<AskodoxItemWay>((
      picks: [for (final a in askodoxPickedAnswers(_item, _picks)) a.$1],
      qty: _qty,
      note: _note.text.trim(),
    ));
  }

  Future<void> _share() async {
    final text = [
      '$_name · ${askodoxPerUnit(askodoxStepPaise(askodoxPosInt(_item['price_paise'])), '${_item['unit'] ?? ''}', _te)}',
      widget.shop,
      widget.link,
    ].where((l) => l.trim().isNotEmpty).join('\n');
    try {
      await _device.invokeMethod<bool>('shareText', <String, Object?>{'text': text, 'title': _name});
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(askodoxWords(_te, 'కాపీ అయ్యింది. ఎక్కడైనా పేస్ట్ చేయండి.', 'Copied. Paste it anywhere.'))));
      }
    }
  }

  // ------------------------------------------------------------------------------------------------------ pieces --
  Widget _round(Key key, IconData icon, String says, VoidCallback onTap, {Color? color}) => Semantics(
        button: true,
        label: says,
        excludeSemantics: true,
        child: Material(
          color: AskodoxLook.sheet,
          elevation: 2,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              key: key, onTap: onTap, child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 24, color: color ?? AskodoxLook.text))),
        ),
      );

  Widget _picture(double height, bool te) {
    final icon = Center(
        child: Text(askodoxItemIcon('${_item['name'] ?? ''}', nameTe: '${_item['name_te'] ?? ''}'), style: TextStyle(fontSize: height * .4)));
    return SizedBox(
      height: height,
      child: Stack(fit: StackFit.expand, children: [
        ClipRRect(
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
          child: ColoredBox(
            color: AskodoxLook.raised,
            child: widget.photos.isEmpty
                ? icon
                : PageView(
                    key: const Key('askodoxItemPhotos'),
                    controller: _pages,
                    onPageChanged: (i) => setState(() => _at = i),
                    children: [
                      for (final url in widget.photos)
                        AskodoxNetPicture(url, height: height, fallback: icon, waiting: icon, semanticLabel: _name),
                    ],
                  ),
          ),
        ),
        PositionedDirectional(
          top: MediaQuery.paddingOf(context).top + 8,
          start: 12,
          child: _round(const Key('askodoxItemBack'), Icons.arrow_back_rounded, askodoxWords(te, 'వెనక్కి', 'Back'), () => Navigator.of(context).maybePop()),
        ),
        PositionedDirectional(
          top: MediaQuery.paddingOf(context).top + 8,
          end: 12,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _round(const Key('askodoxItemShare'), Icons.share_outlined, askodoxWords(te, 'పంపు', 'Share'), () => unawaited(_share())),
            if (widget.onLike != null) ...[
              const SizedBox(width: 10),
              _round(const Key('askodoxItemLike'), _liked ? Icons.favorite : Icons.favorite_border,
                  _liked ? askodoxWords(te, 'నచ్చినవాటిలోంచి తీసేయి', 'Take out of liked') : askodoxWords(te, 'నచ్చింది', 'I like it'), () {
                setState(() => _liked = !_liked);
                widget.onLike!(_liked);
              }, color: _liked ? AskodoxLook.bad : null),
            ],
          ]),
        ),
        if (widget.photos.length > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: 14,
            child: Row(key: const Key('askodoxItemDots'), mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < widget.photos.length; i++)
                Container(
                  width: i == _at ? 20 : 8,
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                      color: i == _at ? AskodoxLook.accent : AskodoxLook.paperWhite,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: AskodoxLook.brandInk.withValues(alpha: .25))),
                ),
            ]),
          ),
      ]),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Text(text, style: TextStyle(fontSize: 19, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
      );

  Widget _pill(Key key, String label, bool on, VoidCallback onTap, {String sub = ''}) => Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? AskodoxLook.accent : AskodoxLook.sheet,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18), side: BorderSide(color: on ? AskodoxLook.accent : AskodoxLook.line, width: 1.2)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52, minWidth: 76),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(label,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w700, color: on ? AskodoxLook.onAccent : AskodoxLook.text)),
                  if (sub.isNotEmpty)
                    Text(sub, style: TextStyle(fontSize: 14, height: 1.3, color: on ? AskodoxLook.onAccent : AskodoxLook.muted)),
                ]),
              ),
            ),
          ),
        ),
      );

  /// An extra: its picture, its name, what it adds, a tick when it is taken.
  Widget _extra(String key, AskodoxJson o, bool te) {
    final on = _picks.contains(key);
    final add = askodoxPosInt(o['add_paise']);
    final icon = askodoxItemIcon('${o['name'] ?? ''}', nameTe: '${o['name_te'] ?? ''}');
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? AskodoxLook.warnBg : AskodoxLook.sheet,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18), side: BorderSide(color: on ? AskodoxLook.accent : AskodoxLook.line, width: on ? 2 : 1.2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('askodoxItemPick-$key'),
          onTap: () => setState(() => _take(key)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != askodoxItemIcon('')) ...[Text(icon, style: const TextStyle(fontSize: 26)), const SizedBox(width: 8)],
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(askodoxShopWord(o, _lang),
                      style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                  Text(add > 0 ? '+ ${askodoxStepPaise(add)}' : askodoxWords(te, 'ఉచితం', 'Free'),
                      style: TextStyle(fontSize: 15, height: 1.3, color: AskodoxLook.muted)),
                ]),
              ),
              const SizedBox(width: 10),
              Icon(on ? Icons.check_circle_rounded : Icons.add_rounded, size: 24, color: on ? AskodoxLook.good : AskodoxLook.accentInk),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _choices(bool te) {
    final open = askodoxOpenQuestion(_item, _picks);
    return [
      for (final g in askodoxItemGroups(_item)) ...[
        KeyedSubtree(
          key: open != null && '${g['id']}' == '${open['id']}' ? _question : null,
          child: _title(askodoxShopWord(g, _lang)),
        ),
        if (_asked && '${g['id']}' == '${open?['id']}')
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(askodoxWords(te, 'ఒకటి ఎంచుకోండి.', 'Choose one.'),
                key: const Key('askodoxItemChoose'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.bad)),
          ),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final o in askodoxGroupAnswers(g))
            if (g['many'] == true)
              _extra('${g['id']}.${o['id']}', o, te)
            else
              _pill(Key('askodoxItemPick-${g['id']}.${o['id']}'), askodoxShopWord(o, _lang), _picks.contains('${g['id']}.${o['id']}'),
                  () => setState(() => _take('${g['id']}.${o['id']}')),
                  sub: askodoxPosInt(o['add_paise']) > 0 ? '+ ${askodoxStepPaise(askodoxPosInt(o['add_paise']))}' : ''),
        ]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final size = MediaQuery.sizeOf(context);
    final unit = '${_item['unit'] ?? ''}';
    final mark = '${_item['food_type'] ?? ''}';
    final about = '${_item['about'] ?? ''}'.trim();
    final rating = _item['rating'] is Map ? _item['rating'] as Map : const {};
    final stars = rating['average'] is num && rating['count'] is num && (rating['count'] as num) > 0
        ? '★ ${(rating['average'] as num).toStringAsFixed(1)} (${rating['count']})'
        : '';
    final price = askodoxPosInt(_item['price_paise']);
    final agreed = widget.agreed?.call(_qty);
    final notes = mark.isEmpty && unit != 'plate'
        ? const <String>[]
        : [
            askodoxWords(te, 'తక్కువ కారం', 'Less spicy'),
            askodoxWords(te, 'ఎక్కువ కారం', 'More spicy'),
            askodoxWords(te, 'ఉల్లిపాయ వద్దు', 'No onion'),
          ];
    // A phone on its side, or a small one: the photo leaves room for the name and the button.
    final tall = math.min(size.width * .8, size.height * (widget.photos.isEmpty ? .26 : .4));
    final gone = _qty <= 0;
    return Scaffold(
      key: const Key('askodoxItemPage'),
      backgroundColor: AskodoxLook.bg,
      body: Column(children: [
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            _picture(tall, te),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (widget.doors.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final d in widget.doors)
                        ActionChip(
                          key: Key('askodoxItemDoor-${d.id}'),
                          avatar: Icon(d.icon, size: 20, color: AskodoxLook.accentText),
                          label: Text(d.label, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                          backgroundColor: AskodoxLook.sheet,
                          side: BorderSide(color: AskodoxLook.line),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                          onPressed: () async {
                            await d.onTap(context, _qty <= 0 ? 1 : _qty);
                            if (mounted) setState(() {});
                          },
                        ),
                    ]),
                  ),
                Text(_name,
                    key: const Key('askodoxItemName'),
                    style: TextStyle(fontSize: 26, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                const SizedBox(height: 4),
                Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(askodoxPerUnit(askodoxStepPaise(agreed ?? price), unit, te),
                      key: const Key('askodoxItemPrice'),
                      style: TextStyle(fontSize: 20, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
                  if (agreed != null)
                    Text(askodoxStepPaise(price),
                        style: TextStyle(fontSize: 16, color: AskodoxLook.muted, decoration: TextDecoration.lineThrough)),
                  if (mark.isNotEmpty)
                    Text(mark == 'veg' ? askodoxWords(te, 'వెజ్', 'veg') : askodoxWords(te, 'నాన్-వెజ్', 'non-veg'),
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: mark == 'veg' ? AskodoxLook.good : AskodoxLook.bad)),
                  if (stars.isNotEmpty) Text(stars, style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
                ]),
                if (about.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(about,
                        key: const Key('askodoxItemAbout'), style: TextStyle(fontSize: 17, height: 1.5, color: AskodoxLook.muted)),
                  ),
                if (widget.boxes.length > 1) // the shop's name alone says nothing new
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final (i, b) in widget.boxes.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                              decoration: BoxDecoration(color: AskodoxLook.saidTint, borderRadius: BorderRadius.circular(18)),
                              child: Column(children: [
                                Icon(b.icon, size: 24, color: AskodoxLook.accentText),
                                const SizedBox(height: 4),
                                Text(b.value,
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 15, height: 1.3, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                                Text(b.label,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, height: 1.3, color: AskodoxLook.muted)),
                              ]),
                            ),
                          ),
                        ],
                      ]),
                    ),
                  ),
                if (_amounts.isNotEmpty) ...[
                  _title(askodoxWords(te, 'ఎంత కావాలి?', 'How much?')),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    for (final a in _amounts)
                      _pill(Key('askodoxItemAmount-$a'), '${askodoxHowMuch(a)} ${askodoxUnitWord(unit, te)}', (_qty - a).abs() < .001,
                          () => setState(() => _qty = a),
                          sub: askodoxStepPaise((price * a).round())),
                  ]),
                ],
                ..._choices(te),
                if (!widget.preview) ...[
                  _title(askodoxWords(te, 'షాపుకి ఏమైనా చెప్పాలా?', 'Anything to tell the shop?')),
                  if (notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final n in notes)
                          ActionChip(
                              label: Text(n, style: TextStyle(fontSize: 16, color: AskodoxLook.text)),
                              backgroundColor: AskodoxLook.sheet,
                              side: BorderSide(color: AskodoxLook.line),
                              onPressed: () => setState(() => _note.text = n)),
                      ]),
                    ),
                  TextField(
                    key: const Key('askodoxItemNote'),
                    controller: _note,
                    maxLength: 120,
                    decoration: InputDecoration(
                        counterText: '',
                        hintText: askodoxWords(te, 'ఇష్టమైతే రాయండి', 'Optional'),
                        filled: true,
                        fillColor: AskodoxLook.sheet,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: AskodoxLook.line))),
                  ),
                  const SizedBox(height: 72), // the side tab never stands on the last box
                ],
              ]),
            ),
          ]),
        ),
        if (!widget.preview)
          Container(
            decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                border: Border(top: BorderSide(color: AskodoxLook.line))),
            padding: EdgeInsets.fromLTRB(14, 12, 14, 12 + MediaQuery.paddingOf(context).bottom),
            child: Row(children: [
              AskodoxStepCount(
                count: askodoxHowMuch(_qty),
                lessKey: const Key('askodoxItemLess'),
                moreKey: const Key('askodoxItemMore'),
                onLess: () => _more(-_step),
                onMore: () => _more(_step),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxItemAdd'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AskodoxLook.accent,
                      foregroundColor: AskodoxLook.onAccent,
                      minimumSize: const Size(0, 60),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                  onPressed: _done,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                        gone
                            ? askodoxWords(te, 'తీసేయి', 'Take it out')
                            : '${widget.start == null ? askodoxWords(te, 'చేర్చు', 'Add') : askodoxWords(te, 'సరే', 'Done')} · ${askodoxStepPaise(_total)}',
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
