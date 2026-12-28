import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxPaise, askodoxParsePaise;
import '../../pos/presentation/pos_common.dart';
import 'biz_hub.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/how_many.dart';

/// Menu & items group (owner 2026-11-18): sections as buttons -> one section's items (photo, price, sold today,
/// on / off) -> one item as buttons. "AI తో సర్దు" reads the names in parts at once and shows a preview first.

final askodoxBizMenuProvider = FutureProvider.autoDispose.family<List<AskodoxJson>, String>(
    (ref, id) async => askodoxPosList((await ref.watch(askodoxPosRepositoryProvider).deskMenu(id))['items']));

String askodoxSectionOf(AskodoxJson item) => '${item['menu_group'] ?? ''}'.trim();

/// Sections in menu order; items without one come last as ''.
List<String> askodoxMenuSections(List<AskodoxJson> items) {
  final out = <String>[];
  for (final it in items) {
    final s = askodoxSectionOf(it);
    if (s.isNotEmpty && !out.contains(s)) out.add(s);
  }
  if (items.any((it) => askodoxSectionOf(it).isEmpty)) out.add('');
  return out;
}

String _sectionName(String s, bool te) => s.isEmpty ? (askodoxWords(te, 'విభాగం లేనివి', 'No section')) : s;

/// The veg / non-veg / egg square printed on Indian menus.
class AskodoxFoodMark extends StatelessWidget {
  const AskodoxFoodMark(this.type, {super.key});
  final String type;

  @override
  Widget build(BuildContext context) {
    final color = switch (type) {
      'veg' => AskodoxLook.adapt(const Color(0xFF2B8251)),
      'egg' => AskodoxLook.adapt(const Color(0xFFC15315)),
      'nonveg' => AskodoxLook.adapt(const Color(0xFFCF2C17)),
      _ => null,
    };
    if (color == null) return const SizedBox(width: 0);
    return Container(
      width: 14,
      height: 14,
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(3)),
      alignment: Alignment.center,
      child: Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    );
  }
}

/// The item's photo (fetched only when it has one), else a plain square.
class AskodoxProductThumb extends ConsumerStatefulWidget {
  const AskodoxProductThumb(
      {super.key, required this.businessId, required this.productId, required this.hasPhoto, this.size = 52});
  final String businessId;
  final String productId;
  final bool hasPhoto;
  final double size;

  @override
  ConsumerState<AskodoxProductThumb> createState() => _AskodoxProductThumbState();
}

final _thumbCache = <String, Uint8List>{};

class _AskodoxProductThumbState extends ConsumerState<AskodoxProductThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _thumbCache[widget.productId];
    if (_bytes == null && widget.hasPhoto) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).photo(widget.businessId, widget.productId);
      final bytes = base64Decode('${out['image_base64'] ?? ''}');
      if (bytes.isEmpty) return;
      _thumbCache[widget.productId] = bytes;
      if (mounted) setState(() => _bytes = bytes);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: widget.size,
          height: widget.size,
          color: AskodoxLook.adapt(const Color(0xFFF7EADA)),
          child: _bytes == null
              ? Icon(Icons.image_outlined, color: AskodoxLook.adapt(const Color(0xFFC15315)))
              : Image.memory(_bytes!, fit: BoxFit.cover),
        ),
      );
}

/// `/biz/:id/menu/item/:pid` -- one item as buttons: price, on / off, veg mark, section, GST & details.
class AskodoxBizItemScreen extends ConsumerStatefulWidget {
  const AskodoxBizItemScreen({super.key, required this.businessId, required this.productId});
  final String businessId;
  final String productId;

  @override
  ConsumerState<AskodoxBizItemScreen> createState() => _AskodoxBizItemScreenState();
}

class _AskodoxBizItemScreenState extends ConsumerState<AskodoxBizItemScreen> {
  bool _busy = false;

  Future<void> _change(AskodoxJson body) async {
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).updateProduct(widget.businessId, widget.productId, body);
      ref.invalidate(askodoxBizMenuProvider(widget.businessId));
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'సేవ్ అయింది ✓', 'Saved ✓'));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _price(AskodoxJson it) async {
    final te = askodoxPosTe(context);
    final c = TextEditingController(text: (askodoxPosInt(it['price_paise']) / 100).toStringAsFixed(0));
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'కొత్త ధర', 'New price')),
        content: TextField(
          key: const Key('askodoxItemPriceBox'),
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(prefixText: '₹ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    c.dispose();
    final paise = askodoxParsePaise(value ?? '');
    if (paise != null && paise > 0) await _change({'price_paise': paise});
  }

  Future<void> _food() async {
    final te = askodoxPosTe(context);
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (v, en, tel) in [
            ('veg', 'Veg', 'వెజ్'),
            ('nonveg', 'Non-veg', 'నాన్-వెజ్'),
            ('egg', 'Egg', 'ఎగ్'),
            ('', 'Not food / no mark', 'గుర్తు లేదు'),
          ])
            ListTile(leading: AskodoxFoodMark(v), title: Text(te ? tel : askodoxInWords(en)), onTap: () => Navigator.pop(ctx, v)),
        ]),
      ),
    );
    if (pick != null) await _change({'food_type': pick});
  }

  Future<void> _section(AskodoxJson it, List<String> sections) async {
    final te = askodoxPosTe(context);
    final c = TextEditingController(text: askodoxSectionOf(it));
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'ఏ విభాగం?', 'Which section?')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in sections.where((s) => s.isNotEmpty))
              ActionChip(label: Text(s), onPressed: () => Navigator.pop(ctx, s)),
          ]),
          const SizedBox(height: 8),
          TextField(controller: c, decoration: InputDecoration(labelText: askodoxWords(te, 'కొత్త విభాగం', 'New section'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    c.dispose();
    if (value != null) await _change({'menu_group': value});
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final id = widget.businessId;
    final menu = ref.watch(askodoxBizMenuProvider(id));
    final items = menu.valueOrNull ?? const <AskodoxJson>[];
    final it = items.where((m) => '${m['id']}' == widget.productId).firstOrNull;
    final section = it == null ? '' : askodoxSectionOf(it);
    return AskodoxBizScaffold(
      key: const Key('askodoxBizItemPage'),
      businessId: id,
      tone: askodoxBizTones['menu']!,
      icon: Icons.restaurant_menu,
      title: '${it?['name'] ?? ''}',
      trail: [askodoxWords(te, 'మెనూ & ఐటమ్స్', 'Menu & items'), _sectionName(section, te), if (it?['item_no'] != null) '#${it!['item_no']}'],
      page: 'menu',
      askHint: askodoxWords(te, '"హాఫ్ ప్లేట్ 130 పెట్టు" "ఫోటో మార్చు"', '"Make it 130"'),
      children: it == null
          ? [if (menu.isLoading) const Center(child: CircularProgressIndicator()) else Text(askodoxWords(te, 'ఐటమ్ దొరకలేదు.', 'Item not found.'))]
          : [
              Center(
                child: AskodoxProductThumb(
                    businessId: id, productId: widget.productId, hasPhoto: it['has_photo'] == true, size: 140),
              ),
              const SizedBox(height: 10),
              AskodoxBizStrip(cells: [
                (askodoxWords(te, 'ధర', 'Price'), askodoxPaise(askodoxPosInt(it['price_paise'])), AskodoxLook.adapt(const Color(0xFF2B1A0B))),
                (askodoxWords(te, 'ఈ రోజు', 'Today'), te ? '${askodoxPosInt(it['sold_today'])} అమ్మాం' : askodoxFill('{0} sold', [askodoxPosInt(it['sold_today'])]),
                    AskodoxLook.adapt(const Color(0xFF2B8251))),
                (askodoxWords(te, 'స్థితి', 'Status'), it['available'] == true ? (askodoxWords(te, 'ఉంది', 'On')) : (askodoxWords(te, 'లేదు', 'Off')),
                    it['available'] == true ? AskodoxLook.adapt(const Color(0xFF2B8251)) : AskodoxLook.adapt(const Color(0xFFCF2C17))),
              ]),
              AskodoxBizSection(askodoxWords(te, 'ఈ ఐటమ్ — బటన్లుగా', 'This item')),
              AbsorbPointer(
                absorbing: _busy,
                child: AskodoxBizGrid(children: [
                  AskodoxBizTile(
                    key: const Key('askodoxItemPrice'),
                    icon: Icons.sell_outlined,
                    title: askodoxWords(te, 'ధర', 'Price'),
                    sub: askodoxPaise(askodoxPosInt(it['price_paise'])),
                    tone: askodoxBizTones['orange']!,
                    minHeight: 78,
                    onTap: () => _price(it),
                  ),
                  AskodoxBizTile(
                    key: const Key('askodoxItemToday'),
                    icon: Icons.toggle_on_outlined,
                    title: askodoxWords(te, 'ఈ రోజు ఉందా', 'Available today'),
                    sub: it['available'] == true ? (askodoxWords(te, 'ఆన్ — నొక్కితే ఆఫ్', 'On — tap to turn off')) : (askodoxWords(te, 'ఆఫ్ — నొక్కితే ఆన్', 'Off — tap to turn on')),
                    tone: askodoxBizTones['green']!,
                    minHeight: 78,
                    onTap: () async {
                      await ref.read(askodoxPosRepositoryProvider).deskAvailability(id, widget.productId, it['available'] != true);
                      ref.invalidate(askodoxBizMenuProvider(id));
                    },
                  ),
                  AskodoxBizTile(
                    key: const Key('askodoxItemFood'),
                    icon: Icons.eco_outlined,
                    title: askodoxWords(te, 'వెజ్ / నాన్-వెజ్', 'Veg / non-veg'),
                    sub: switch ('${it['food_type'] ?? ''}') {
                      'veg' => askodoxWords(te, 'వెజ్', 'Veg'),
                      'nonveg' => askodoxWords(te, 'నాన్-వెజ్', 'Non-veg'),
                      'egg' => askodoxWords(te, 'ఎగ్', 'Egg'),
                      _ => askodoxWords(te, 'పెట్టలేదు', 'Not set'),
                    },
                    tone: askodoxBizTones['pink']!,
                    minHeight: 78,
                    onTap: _food,
                  ),
                  AskodoxBizTile(
                    key: const Key('askodoxItemSection'),
                    icon: Icons.folder_open_outlined,
                    title: askodoxWords(te, 'విభాగం', 'Section'),
                    sub: _sectionName(section, te),
                    tone: askodoxBizTones['blue']!,
                    minHeight: 78,
                    onTap: () => _section(it, askodoxMenuSections(items)),
                  ),
                  AskodoxBizTile(
                    key: const Key('askodoxItemDetails'),
                    icon: Icons.description_outlined,
                    title: askodoxWords(te, 'GST, ఫోటో & వివరాలు', 'GST, photo & details'),
                    sub: askodoxWords(te, 'HSN, స్టాక్, ఫోటో', 'HSN, stock, photo'),
                    tone: askodoxBizTones['gray']!,
                    minHeight: 78,
                    onTap: () => context.push('/pos/$id/item/${widget.productId}'),
                  ),
                ]),
              ),
            ],
    );
  }
}

/// `/biz/:id/menu/sort` -- AI reads the item names in parts AT THE SAME TIME, shows the sections with counts, the owner
/// opens any section to move an item, then saves. Nothing changes before "Save". The printed menu number ("68) ...")
/// is taken out of the name and becomes the item number.
class AskodoxBizMenuSortScreen extends ConsumerStatefulWidget {
  const AskodoxBizMenuSortScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBizMenuSortScreen> createState() => _AskodoxBizMenuSortScreenState();
}

class _AskodoxBizMenuSortScreenState extends ConsumerState<AskodoxBizMenuSortScreen> {
  List<Map<String, Object?>>? _rows;
  List<String> _groups = const [];
  Object? _error;
  bool _saving = false;
  int _seconds = 0;
  Timer? _tick;
  String? _open;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _read({bool fresh = false}) async {
    setState(() {
      _error = null;
      _rows = null;
      _seconds = 0;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      // Owner 2026-11-23: no "stay on this page". A reading already done (or running) is picked up; otherwise one is
      // started in the background and the page checks every 3 s -- leaving is fine, a notification says when ready.
      var out = fresh ? const <String, Object?>{} : await repo.menuSortState(widget.businessId);
      if (!mounted) return;
      if (fresh || out['status'] == 'none' || out['status'] == 'failed') {
        out = await repo.menuSortStart(widget.businessId, lang: askodoxPosTe(context) ? 'te' : 'en');
      }
      _seconds = askodoxPosInt(out['seconds']);
      while (mounted && out['status'] == 'running') {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        out = await repo.menuSortState(widget.businessId);
      }
      if (!mounted) return;
      if (out['status'] != 'done') {
        setState(() => _error = AskodoxPosException('failed',
            askodoxPosTe(context) ? askodoxTalk('మెనూ చదవలేకపోయా. ఒక నిమిషం తర్వాత మళ్ళీ ప్రయత్నించండి.') : 'Could not read the menu just now. Try again in a minute.'));
        return;
      }
      setState(() {
        _rows = [for (final r in askodoxPosList(out['items'])) Map<String, Object?>.of(r)];
        _groups = [for (final g in (out['groups'] as List? ?? const [])) '$g'];
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _tick?.cancel();
    }
  }

  Future<void> _save() async {
    final te = askodoxPosTe(context);
    final rows = _rows;
    if (rows == null) return;
    setState(() => _saving = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).menuSortApply(widget.businessId, [
        for (final r in rows)
          {
            'id': r['id'],
            'menu_group': r['menu_group'] ?? '',
            'food_type': r['food_type'] ?? '',
            if ('${r['name'] ?? ''}'.isNotEmpty) 'name': r['name'],
            if (r['item_no'] != null) 'item_no': r['item_no'],
          },
      ]);
      ref.invalidate(askodoxBizMenuProvider(widget.businessId));
      ref.invalidate(askodoxBizHubProvider(widget.businessId));
      if (!mounted) return;
      askodoxPosSnack(context, te ? '${askodoxHowMany(out['saved'], 'ఐటమ్', 'ఐటమ్స్')} సర్దాం ✓' : askodoxFill('Sorted {0} items ✓', [out['saved']]));
      context.pop();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final rows = _rows;
    final groups = [..._groups, if (rows != null && rows.any((r) => '${r['menu_group'] ?? ''}'.isEmpty)) ''];
    return AskodoxBizScaffold(
      key: const Key('askodoxBizMenuSort'),
      businessId: widget.businessId,
      tone: askodoxBizTones['menu']!,
      icon: Icons.auto_awesome,
      title: askodoxWords(te, 'AI తో సర్దు', 'Sort with AI'),
      trail: [askodoxWords(te, 'మెనూ & ఐటమ్స్', 'Menu & items'), askodoxWords(te, 'AI తో సర్దు', 'Sort with AI')],
      page: 'menu',
      bottom: rows == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                        onPressed: _saving ? null : () => context.pop(), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const Key('askodoxMenuSortSave'),
                      style: FilledButton.styleFrom(
                          backgroundColor: AskodoxLook.adapt(const Color(0xFF0F5E63)), foregroundColor: AskodoxLook.sheet, minimumSize: const Size.fromHeight(48)),
                      onPressed: _saving ? null : _save,
                      child: Text(te ? 'సేవ్ చేయి (${rows.length})' : askodoxFill('Save ({0})', [rows.length])),
                    ),
                  ),
                ]),
              ),
            ),
      children: [
        if (_error != null) ...[
          AskodoxPosError(error: _error!, onRetry: () => _read(fresh: true)),
        ] else if (rows == null) ...[
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'AI మీ మెనూ చదువుతోంది — భాగాలుగా, ఒకేసారి', 'AI is reading your menu — in parts, at the same time'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 4),
                Text(
                    te
                        ? 'మీరు వేరే పని చేసుకోవచ్చు — అయ్యాక నోటిఫికేషన్ వస్తుంది. ($_seconds సె.)'
                        : askodoxFill('You can do other work — a notification comes when it is ready. ({0}s)', [_seconds]),
                    key: const Key('askodoxMenuSortWaiting'), style: TextStyle(color: AskodoxLook.adapt(const Color(0xFF4F3D2B)))),
                const SizedBox(height: 10),
                LinearProgressIndicator(value: (_seconds / 90).clamp(0.05, 0.95), minHeight: 8, borderRadius: BorderRadius.circular(4)),
              ]),
            ),
          ),
        ] else ...[
          Text(
              te
                  ? '${askodoxHowMany(rows.where((r) => r['changed'] == true).length, 'ఐటమ్ మారుతుంది', 'ఐటమ్స్ మారుతాయి')}. విభాగం నొక్కితే లోపలి ఐటమ్స్ మార్చవచ్చు.'
                  : askodoxFill('{0} items change. Tap a section to move items.', [rows.where((r) => r['changed'] == true).length]),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final g in groups)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Column(children: [
                ListTile(
                  key: Key('askodoxSortGroup-$g'),
                  title: Text(_sectionName(g, te), style: const TextStyle(fontWeight: FontWeight.w900)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(te
                        ? askodoxHowMany(rows.where((r) => '${r['menu_group'] ?? ''}' == g).length, 'ఐటమ్', 'ఐటమ్స్')
                        : askodoxFill('{0} items', [rows.where((r) => '${r['menu_group'] ?? ''}' == g).length])),
                    Icon(_open == g ? Icons.expand_less : Icons.expand_more),
                  ]),
                  onTap: () => setState(() => _open = _open == g ? null : g),
                ),
                if (_open == g)
                  for (final r in rows.where((r) => '${r['menu_group'] ?? ''}' == g))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                      child: Row(children: [
                        AskodoxFoodMark('${r['food_type'] ?? ''}'),
                        Expanded(
                          child: Text('${r['item_no'] != null ? '#${r['item_no']} ' : ''}${r['name']}',
                              style: TextStyle(fontWeight: r['changed'] == true ? FontWeight.w800 : FontWeight.w500)),
                        ),
                        DropdownButton<String>(
                          value: '${r['menu_group'] ?? ''}',
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final x in {...groups, '${r['menu_group'] ?? ''}'})
                              DropdownMenuItem(value: x, child: Text(_sectionName(x, te), overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) => setState(() {
                            r['menu_group'] = v ?? '';
                            r['changed'] = true;
                          }),
                        ),
                      ]),
                    ),
              ]),
            ),
        ],
      ],
    );
  }
}
