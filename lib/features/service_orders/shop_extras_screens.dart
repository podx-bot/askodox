import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../pos/data/pos_repository.dart';
import '../pos/domain/shop_forms.dart';
import '../pos/presentation/pos_common.dart';
import '../returns/returns_screens.dart' show askodoxReturnPhotoPicker;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'domain/service_view.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/guess_chips.dart';

/// Marketplace wave 2 (owner 2026-12-11): category extras for every shop that sells clothes, shoes, phones,
/// electronics, appliances or vehicles.
/// `/biz/:id/size-charts`               the shop types its size chart once.
/// `/shops/:id/products/:pid/size`      the buyer's own measurements -> "మీకు M సరిపోతుంది. ఇదేనా? అవును / కాదు".
/// `/shops/:id/compare`                 2-3 items side by side (specs from the listing).
/// `/shops/:id/exchange`, `/me/exchange` old phone / item exchange: photos + 4 answers -> the shop's price -> yes / no.
/// `/biz/:id/exchange`                  the shop's exchange asks and its own price table.
/// No money moves: an exchange price is only taken off the new bill at the shop.

String _err(Object e, bool te) => e is AskodoxPosException ? e.message(te) : (askodoxWords(te, 'కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work.'));

Widget _choiceButton({required Key key, required bool on, required VoidCallback onPressed, required String text}) => on
    ? FilledButton(key: key, onPressed: onPressed, child: Text(text))
    : OutlinedButton(key: key, onPressed: onPressed, child: Text(text));

// ------------------------------------------------------------------------------------------- size charts --
class AskodoxSizeChartsScreen extends ConsumerStatefulWidget {
  const AskodoxSizeChartsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxSizeChartsScreen> createState() => _ChartsState();
}

class _ChartsState extends ConsumerState<AskodoxSizeChartsScreen> {
  List<AskodoxJson>? _charts;
  Object? _error;
  int _step = 0; // 0 list, 1 name + measures, 2 rows
  bool _busy = false;
  String _unit = 'in';
  final _name = TextEditingController();
  final _measures = TextEditingController(text: 'chest, length');
  final _rows = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _measures.dispose();
    _rows.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await _repo.sizeCharts(widget.businessId);
      if (mounted) {
        setState(() {
          _charts = c;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    final measures = askodoxParseMeasureNames(_measures.text);
    setState(() => _busy = true);
    try {
      final out = await _repo.saveSizeChart(widget.businessId, {
        'name': _name.text.trim(),
        'unit': _unit,
        'measures': measures,
        'rows': askodoxParseChartRows(_rows.text, measures),
      });
      if (mounted) {
        askodoxPosSnack(context, '${out['reply'] ?? ''}');
        setState(() {
          _step = 0;
          _name.clear();
          _rows.clear();
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  void _useReady(Map<String, Object?> c) {
    final measures = [for (final m in (c['measures'] as List? ?? const [])) '$m'];
    String number(Object? v) => v is num && v == v.roundToDouble() ? '${v.round()}' : '$v';
    setState(() {
      _name.text = _te ? '${c['te']}' : askodoxInWords('${c['en']}');
      _unit = '${c['unit'] ?? 'in'}';
      _measures.text = measures.join(', ');
      _rows.text = [
        for (final r in askodoxPosList(c['rows'])) ['${r['size']}', for (final m in measures) number(askodoxPosMap(r['values'])[m])].join(' '),
      ].join('\n');
      _step = 2;
    });
  }

  Future<void> _delete(AskodoxJson c) async {
    try {
      await _repo.deleteSizeChart(widget.businessId, '${c['id']}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'సైజు చార్ట్‌లు', 'Size charts');
    final measures = askodoxParseMeasureNames(_measures.text);
    // Ready charts of THIS kind of shop (shirts, pants, kids, footwear), one tap each; the owner checks the numbers on
    // the next step. A shop whose goods have no sizes gets none (owner 2026-12-29).
    final forms = AskodoxShopForms.of(ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
    final kept = {for (final c in _charts ?? const <AskodoxJson>[]) '${c['name']}'};
    final ready = [for (final c in forms?.charts ?? const <Map<String, Object?>>[]) if (!kept.contains('${c['te']}') && !kept.contains('${c['en']}')) c];
    if (_step == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxSizeChart1'),
        title: title,
        step: 1,
        total: 2,
        question: askodoxWords(te, 'చార్ట్ పేరు, ఏ కొలతలు?', 'Chart name and which measures?'),
        onBack: () => setState(() => _step = 0),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          TextField(
            key: const Key('askodoxSizeChartName'),
            controller: _name,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు (మగవారి చొక్కాలు)', "Name (Men's shirts)")),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('askodoxSizeChartMeasures'),
            controller: _measures,
            decoration: InputDecoration(
                border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఏ కొలతలు? కింద నొక్కండి', 'Which measures? Tap below')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final m in askodoxMeasureWords.keys)
              FilterChip(
                key: ValueKey('askodoxSizeChartMeasure-$m'),
                label: Text(askodoxMeasureWord(m, te)),
                selected: measures.contains(m),
                onSelected: (on) => setState(() => _measures.text = [...measures.where((x) => x != m), if (on) m].join(', ')),
              ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            for (final u in const ['in', 'cm'])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _choiceButton(
                    key: Key('askodoxSizeChartUnit-$u'),
                    on: _unit == u,
                    onPressed: () => setState(() => _unit = u),
                    text: u == 'in' ? (askodoxWords(te, 'అంగుళాలు', 'Inches')) : (te ? 'సెం.మీ.' : 'cm')),
              ),
          ]),
          const SizedBox(height: 10),
          Text(askodoxWords(te, 'మెనూలో ప్రతి వస్తువుకీ ఈ చార్ట్ చూపిస్తాం.', 'Buyers see this chart on every item.'),
              style: TextStyle(color: askodoxStepMuted)),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxSizeChartNext'),
          label: askodoxWords(te, 'తర్వాత', 'Next'),
          icon: Icons.arrow_forward,
          onPressed: _name.text.trim().isNotEmpty && measures.isNotEmpty ? () => setState(() => _step = 2) : null,
        ),
      );
    }
    if (_step == 2) {
      final rows = askodoxParseChartRows(_rows.text, measures);
      return AskodoxStepScaffold(
        key: const Key('askodoxSizeChart2'),
        title: title,
        sub: _name.text.trim(),
        step: 2,
        total: 2,
        question: askodoxWords(te, 'ఒక్కో సైజుకి ఒక లైన్', 'One line per size'),
        hint: te
            ? 'సైజు, తర్వాత ${measures.map((m) => askodoxMeasureWord(m, te)).join(', ')}. మీ సరుకుతో సరిచూడండి.'
            : askodoxFill('Size, then {0}. Check with your own goods.', [measures.map((m) => askodoxMeasureWord(m, te)).join(', ')]),
        onBack: () => setState(() => _step = 1),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          TextField(
            key: const Key('askodoxSizeChartRows'),
            controller: _rows,
            maxLines: 8,
            decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'S 38 27\nM 40 28\nL 42 29'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          AskodoxStepPill(te ? '${rows.length} సైజులు అర్థమయ్యాయి' : askodoxFill('{0} sizes read', [rows.length]), kind: rows.isEmpty ? 'warn' : 'good'),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxSizeChartSave'),
          label: askodoxWords(te, 'ఉంచు', 'Save'),
          icon: Icons.save_outlined,
          busy: _busy,
          onPressed: rows.isEmpty ? null : () => unawaited(_save()),
        ),
      );
    }
    final charts = _charts;
    return AskodoxStepScaffold(
      key: const Key('askodoxSizeCharts'),
      title: title,
      body: _error != null && charts == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : charts == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                  if (ready.isNotEmpty) ...[
                    Text(askodoxWords(te, 'రెడీగా ఉన్న చార్ట్‌లు. నొక్కి, మీ సరుకుతో సరిచూసి ఉంచండి.', 'Ready charts. Tap one, check it with your goods, save it.'),
                        style: TextStyle(color: askodoxStepMuted)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final c in ready)
                        ActionChip(
                          key: ValueKey('askodoxSizeChartReady-${c['key']}'),
                          label: Text(te ? '${c['te']}' : askodoxInWords('${c['en']}'), style: const TextStyle(fontSize: 16)),
                          onPressed: () => _useReady(c),
                        ),
                    ]),
                    const SizedBox(height: 14),
                  ],
                  if (charts.isEmpty && ready.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(askodoxWords(te, 'బట్టలు / చెప్పులకు సైజు చార్ట్ పెట్టండి — కొనేవారికి సైజు సరిగ్గా వస్తుంది.', 'Add a size chart for clothes or footwear so buyers pick the right size.'),
                          textAlign: TextAlign.center),
                    ),
                  for (final c in charts)
                    Card(
                      key: Key('askodoxSizeChart-${c['id']}'),
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: const Icon(Icons.straighten_rounded),
                        title: Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text(askodoxPosList(c['rows']).map((r) => '${r['size']}').join(' · ')),
                        trailing: IconButton(
                          key: Key('askodoxSizeChartDelete-${c['id']}'),
                          tooltip: askodoxWords(te, 'తీసేయి', 'Delete'),
                          icon: const Icon(Icons.delete_forever_outlined),
                          onPressed: () => unawaited(_delete(c)),
                        ),
                      ),
                    ),
                ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxSizeChartAdd'),
        label: askodoxWords(te, 'కొత్త చార్ట్', 'New chart'),
        icon: Icons.straighten_rounded,
        onPressed: () => setState(() => _step = 1),
      ),
    );
  }
}

// -------------------------------------------------------------------------------------- the buyer's size --
class AskodoxBuyerSizeScreen extends ConsumerStatefulWidget {
  const AskodoxBuyerSizeScreen({super.key, required this.businessId, required this.productId});
  final String businessId;
  final String productId;

  @override
  ConsumerState<AskodoxBuyerSizeScreen> createState() => _BuyerSizeState();
}

class _BuyerSizeState extends ConsumerState<AskodoxBuyerSizeScreen> {
  AskodoxJson? _out;
  List<AskodoxJson> _sets = const [];
  Object? _error;
  String _measureId = '';
  bool _showChart = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final out = await _repo.buyerSize(widget.businessId, widget.productId, measurementId: _measureId);
      List<AskodoxJson> sets = _sets;
      try {
        sets = await _repo.myMeasurements();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _out = out;
          _sets = sets;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final out = _out;
    if (out == null) {
      return AskodoxStepScaffold(
        title: askodoxWords(te, 'నా సైజు', 'My size'),
        body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()),
      );
    }
    final chart = askodoxPosMap(out['chart']);
    final size = '${out['size'] ?? ''}';
    final measures = [for (final m in (chart['measures'] is List ? chart['measures'] as List : const [])) '$m'];
    return AskodoxStepScaffold(
      key: const Key('askodoxBuyerSize'),
      title: askodoxWords(te, 'నా సైజు', 'My size'),
      sub: '${chart['name'] ?? ''}',
      more: [
        AskodoxStepMore('askodoxBuyerSizeMeasures', askodoxWords(te, 'నా కొలతలు', 'My measurements'), Icons.straighten_rounded, () async {
          await context.push('/me/measurements');
          if (mounted) await _load();
        }),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        if (chart.isEmpty)
          Text(askodoxWords(te, 'ఈ షాపు ఇంకా సైజు చార్ట్ పెట్టలేదు. షాపుని అడగండి.', 'This shop has no size chart yet. Ask the shop.'),
              key: const Key('askodoxBuyerSizeNone'), style: const TextStyle(fontSize: 17)),
        if (chart.isNotEmpty && _sets.isEmpty) ...[
          Text(askodoxWords(te, 'మీ కొలతలు రాస్తే సైజు నేనే చెబుతాను.', 'Write your measurements and I will tell you the size.'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('askodoxBuyerSizeAddMeasure'),
            onPressed: () async {
              await context.push('/me/measurements');
              if (mounted) await _load();
            },
            icon: const Icon(Icons.straighten_rounded),
            label: Text(askodoxWords(te, 'కొలతలు రాయండి', 'Write measurements')),
          ),
        ],
        if (chart.isNotEmpty && _sets.length > 1)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in _sets)
              _choiceButton(
                key: Key('askodoxBuyerSizeSet-${s['id']}'),
                on: '${askodoxPosMap(out['measurement'])['id']}' == '${s['id']}',
                onPressed: () {
                  _measureId = '${s['id']}';
                  unawaited(_load());
                },
                text: '${s['label']}',
              ),
          ]),
        if (size.isNotEmpty && !_showChart) ...[
          const SizedBox(height: 12),
          AskodoxStepBigNumber(size, label: askodoxWords(te, 'మీ సైజు', 'Your size')),
          const SizedBox(height: 8),
          Text('${out['reply'] ?? ''}', key: const Key('askodoxBuyerSizeReply'), textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxBuyerSize',
            onYes: () {
              askodoxPosSnack(context, te ? 'ఆర్డర్‌లో $size ఎంచుకోండి.' : askodoxFill('Pick {0} when you order.', [size]));
              context.pop();
            },
            // అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు): సరిచెయ్యి = the full chart to pick another size.
            onEdit: () => setState(() => _showChart = true),
            onNo: () => context.pop(),
          ),
        ] else if (chart.isNotEmpty && _sets.isNotEmpty && size.isEmpty) ...[
          const SizedBox(height: 10),
          Text('${out['reply'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
        if (chart.isNotEmpty && (_showChart || size.isEmpty)) ...[
          const SizedBox(height: 14),
          Text('${askodoxWords(te, 'చార్ట్', 'Chart')} (${chart['unit']})', style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final r in askodoxPosList(chart['rows']))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                  '${r['size']}:  ${measures.map((m) => '${askodoxMeasureWord(m, te)} ${askodoxPosMap(r['values'])[m] ?? '-'}').join(' · ')}',
                  style: TextStyle(fontSize: 16, fontWeight: '${r['size']}' == size ? FontWeight.w900 : FontWeight.w500)),
            ),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------- compare --
class AskodoxCompareScreen extends ConsumerStatefulWidget {
  const AskodoxCompareScreen({super.key, required this.businessId, this.code = ''});
  final String businessId;
  final String code;

  @override
  ConsumerState<AskodoxCompareScreen> createState() => _CompareState();
}

class _CompareState extends ConsumerState<AskodoxCompareScreen> {
  List<AskodoxJson>? _menu;
  Object? _error;
  final _picked = <String>[];
  AskodoxJson? _result;
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      var code = widget.code;
      if (code.isEmpty) code = '${(await _repo.shopPage(widget.businessId))['code'] ?? ''}';
      final desk = await _repo.deskResolve(code);
      if (mounted) {
        setState(() {
          _menu = askodoxPosList(desk['menu']);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _compare() async {
    setState(() => _busy = true);
    try {
      final out = await _repo.compareItems(widget.businessId, List.of(_picked));
      if (mounted) setState(() => _result = out);
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final result = _result;
    if (result != null) {
      final items = askodoxPosList(result['items']);
      return AskodoxStepScaffold(
        key: const Key('askodoxCompareResult'),
        title: askodoxWords(te, 'పోల్చి చూడండి', 'Compare'),
        step: 2,
        total: 2,
        onBack: () => setState(() => _result = null),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          Text('${result['reply'] ?? ''}', key: const Key('askodoxCompareReply'), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Row(children: [
            for (final i in items)
              Expanded(
                child: Column(children: [
                  Text('${i['name']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900)),
                  Text(askodoxRupeesText(askodoxPosInt(i['price_paise'])), style: TextStyle(color: askodoxStepDone)),
                ]),
              ),
          ]),
          const Divider(),
          for (final l in askodoxPosList(result['lines'])) ...[
            Text(te ? '${askodoxPosMap(l['label'])['te'] ?? l['key']}' : askodoxInWords('${askodoxPosMap(l['label'])['en'] ?? l['key']}'),
                style: TextStyle(color: l['same'] == true ? askodoxStepMuted : askodoxStepWarn, fontWeight: FontWeight.w700)),
            Row(children: [
              for (final v in (l['values'] is List ? l['values'] as List : const []))
                Expanded(child: Text(v == null ? '—' : askodoxValueWords(l, '$v', te), textAlign: TextAlign.center)),
            ]),
            const SizedBox(height: 8),
          ],
          if (askodoxPosList(result['lines']).isEmpty)
            Text(askodoxWords(te, 'షాపు వివరాలు (specs) ఇంకా రాయలేదు; ధర మాత్రమే.', 'The shop has not written specs yet; only the price.')),
        ]),
      );
    }
    final menu = _menu;
    return AskodoxStepScaffold(
      key: const Key('askodoxCompare'),
      title: askodoxWords(te, 'పోల్చి చూడండి', 'Compare'),
      step: 1,
      total: 2,
      question: askodoxWords(te, '2 లేదా 3 వస్తువులు ఎంచుకోండి', 'Pick 2 or 3 items'),
      body: _error != null && menu == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : menu == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  for (final m in menu)
                    ListTile(
                      key: Key('askodoxCompareItem-${m['id']}'),
                      leading: Icon(_picked.contains('${m['id']}') ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded),
                      title: Text('${m['name']}'),
                      subtitle: Text(askodoxRupeesText(askodoxPosInt(m['price_paise']))),
                      trailing: IconButton(
                        key: Key('askodoxCompareSize-${m['id']}'),
                        tooltip: askodoxWords(te, 'నా సైజు', 'My size'),
                        icon: const Icon(Icons.straighten_rounded),
                        onPressed: () => context.push('/shops/${widget.businessId}/products/${m['id']}/size'),
                      ),
                      onTap: () => setState(() {
                        final id = '${m['id']}';
                        if (_picked.contains(id)) {
                          _picked.remove(id);
                        } else if (_picked.length < 3) {
                          _picked.add(id);
                        }
                      }),
                    ),
                ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxCompareGo'),
        label: te ? 'పోల్చు (${_picked.length})' : askodoxFill('Compare ({0})', [_picked.length]),
        icon: Icons.compare_arrows,
        busy: _busy,
        onPressed: _picked.length >= 2 ? () => unawaited(_compare()) : null,
      ),
    );
  }
}

// ------------------------------------------------------------------------------------- exchange (buyer) --
class AskodoxExchangeAskScreen extends ConsumerStatefulWidget {
  const AskodoxExchangeAskScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxExchangeAskScreen> createState() => _ExchangeAskState();
}

class _ExchangeAskState extends ConsumerState<AskodoxExchangeAskScreen> {
  int _step = 1;
  final _model = TextEditingController();
  final _photos = <String>[];
  AskodoxJson _questions = const {};
  final _answers = <String, String>{};
  bool _busy = false;
  AskodoxJson? _sent;
  final String _txn = askodoxNewTxnId();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(() async {
      try {
        final q = askodoxPosMap((await _repo.exchangeQuestions())['questions']);
        if (mounted) setState(() => _questions = q);
      } catch (_) {}
    }());
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _photo(bool camera) async {
    if (_photos.length >= 4) return;
    final p = await askodoxReturnPhotoPicker(camera);
    if (p != null && mounted) setState(() => _photos.add(p));
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final out = await _repo.askExchange(widget.businessId,
          {'model': _model.text.trim(), 'answers': _answers, 'photos': _photos, 'client_txn_id': _txn});
      if (mounted) {
        setState(() {
          _sent = out;
          _step = 3;
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
  }

  String _qTitle(String q, bool te) => switch (q) {
        'switches_on' => askodoxWords(te, 'ఆన్ అవుతుందా?', 'Does it switch on?'),
        'screen' => askodoxWords(te, 'స్క్రీన్?', 'Screen?'),
        'body' => askodoxWords(te, 'బాడీ?', 'Body?'),
        'battery' => askodoxWords(te, 'బ్యాటరీ?', 'Battery?'),
        _ => q,
      };

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'పాతది ఇచ్చి కొత్తది', 'Exchange old item');
    if (_step == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxExchange1'),
        title: title,
        step: 1,
        question: askodoxWords(te, 'ఏ ఫోన్ / వస్తువు? ఫోటోలు తీయండి', 'Which phone / item? Add photos'),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          TextField(
            key: const Key('askodoxExchangeModel'),
            controller: _model,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            decoration: InputDecoration(border: const OutlineInputBorder(), hintText: askodoxWords(te, 'Redmi Note 9, 32 అంగుళాల LG TV', 'Redmi Note 9, 32 inch LG TV')),
            onChanged: (_) => setState(() {}),
          ),
          AskodoxGuessChips(box: _model, te: te, guesses: const [
            ('ఫోన్', 'Phone'),
            ('టీవీ', 'TV'),
            ('ఫ్రిజ్', 'Fridge'),
            ('వాషింగ్ మెషీన్', 'Washing machine'),
          ], onPick: (_) => setState(() {})),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const Key('askodoxExchangePhoto'),
              onPressed: _photos.length >= 4 ? null : () => unawaited(_photo(true)),
              icon: const Icon(Icons.photo_camera),
              label: Text(te ? 'ఫోటో (${_photos.length}/4)' : askodoxFill('Photo ({0}/4)', [_photos.length])),
            ),
            OutlinedButton.icon(
              key: const Key('askodoxExchangeGallery'),
              onPressed: _photos.length >= 4 ? null : () => unawaited(_photo(false)),
              icon: const Icon(Icons.image_rounded),
              label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')),
            ),
          ]),
          const SizedBox(height: 8),
          Text(askodoxWords(te, 'ముందు, వెనక, స్క్రీన్ ఆన్ చేసి — 3 ఫోటోలు చాలు.', 'Front, back and the screen switched on: 3 photos are enough.'),
              style: TextStyle(color: askodoxStepMuted)),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxExchangeNext'),
          label: askodoxWords(te, 'తర్వాత', 'Next'),
          icon: Icons.arrow_forward,
          onPressed: _model.text.trim().isNotEmpty && _photos.isNotEmpty ? () => setState(() => _step = 2) : null,
        ),
      );
    }
    if (_step == 2) {
      final done = _questions.isNotEmpty && _questions.keys.every(_answers.containsKey);
      return AskodoxStepScaffold(
        key: const Key('askodoxExchange2'),
        title: title,
        sub: _model.text.trim(),
        step: 2,
        question: askodoxWords(te, 'ఇది ఎలా ఉంది?', 'How is it?'),
        onBack: () => setState(() => _step = 1),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          for (final q in _questions.entries) ...[
            Text(_qTitle(q.key, te), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final o in askodoxPosList(q.value))
                _choiceButton(
                  key: Key('askodoxExchangeAnswer-${q.key}-${o['key']}'),
                  on: _answers[q.key] == '${o['key']}',
                  onPressed: () => setState(() => _answers[q.key] = '${o['key']}'),
                  text: '${o[te ? 'te' : 'en']}',
                ),
            ]),
            const SizedBox(height: 12),
          ],
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxExchangeSend'),
          label: askodoxWords(te, 'షాపుకి పంపు', 'Send to the shop'),
          icon: Icons.done_all_rounded,
          busy: _busy,
          onPressed: done ? () => unawaited(_send()) : null,
        ),
      );
    }
    final s = _sent ?? const {};
    return AskodoxStepScaffold(
      key: const Key('askodoxExchangeDone'),
      title: title,
      step: 3,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
        const Center(child: AskodoxStepDoneMark()),
        const SizedBox(height: 14),
        Text(askodoxExchangeRange(askodoxPosInt(s['low_paise']), askodoxPosInt(s['high_paise']), te),
            key: const Key('askodoxExchangeRange'), textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        Text(askodoxWords(te, 'అసలు ధర షాపు చెబుతుంది; అప్పుడు అవును / కాదు చెప్పండి.', 'The shop gives the real price; then you say yes or no.'),
            textAlign: TextAlign.center),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxExchangeMine'),
        label: askodoxWords(te, 'నా మార్పిడులు', 'My exchanges'),
        icon: Icons.arrow_forward,
        onPressed: () => context.push('/me/exchange'),
      ),
    );
  }
}

class AskodoxMyExchangesScreen extends ConsumerStatefulWidget {
  const AskodoxMyExchangesScreen({super.key});

  @override
  ConsumerState<AskodoxMyExchangesScreen> createState() => _MyExchangesState();
}

class _MyExchangesState extends ConsumerState<AskodoxMyExchangesScreen> {
  List<AskodoxJson>? _rows;
  Object? _error;
  String _busy = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await _repo.myExchanges();
      if (mounted) {
        setState(() {
          _rows = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(AskodoxJson r, String answer) async {
    setState(() => _busy = '${r['id']}');
    try {
      final out = await _repo.answerExchange('${r['id']}', answer);
      if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = '');
    await _load();
  }

  Future<void> _change(AskodoxJson r) async {
    final biz = '${r['business_id'] ?? ''}';
    if (biz.isEmpty) return;
    await context.push('/shops/$biz/exchange');
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final rows = _rows;
    return AskodoxStepScaffold(
      key: const Key('askodoxMyExchanges'),
      title: askodoxWords(te, 'నా మార్పిడులు', 'My exchanges'),
      body: _error != null && rows == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : rows == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా ఏ మార్పిడీ అడగలేదు.', 'No exchange requests yet.'), textAlign: TextAlign.center),
                      ),
                    for (final r in rows)
                      Card(
                        key: Key('askodoxMyExchange-${r['id']}'),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${r['shop'] ?? ''}', style: TextStyle(color: askodoxStepMuted)),
                            Text('${r['model']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                            AskodoxStepPill(askodoxExchangeStatus('${r['status']}', te),
                                kind: '${r['status']}' == 'offered' ? 'warn' : ('${r['status']}' == 'accepted' ? 'good' : 'info')),
                            const SizedBox(height: 4),
                            Text(askodoxExchangeRange(askodoxPosInt(r['low_paise']), askodoxPosInt(r['high_paise']), te)),
                            if ('${r['status']}' == 'offered') ...[
                              const SizedBox(height: 6),
                              Text('${r['reply'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              AskodoxYesNoStop(
                                keyPrefix: 'askodoxMyExchange-${r['id']}',
                                busy: _busy == '${r['id']}',
                                onYes: () => unawaited(_answer(r, 'yes')),
                                // సరిచెయ్యి: ask this shop again with the change (model, condition, photos; the
                                // offer stays open); కాదు: not at this price (the server's 'no', the shop is told).
                                onEdit: () => unawaited(_change(r)),
                                onNo: () => unawaited(_answer(r, 'no')),
                              ),
                            ] else if ('${r['status']}' == 'asked')
                              TextButton.icon(
                                key: Key('askodoxMyExchangeCancel-${r['id']}'),
                                onPressed: _busy.isNotEmpty ? null : () => unawaited(_answer(r, 'cancel')),
                                icon: const Icon(Icons.cancel),
                                label: Text(askodoxWords(te, 'రద్దు చేయి', 'Cancel it')),
                              ),
                          ]),
                        ),
                      ),
                  ]),
                ),
    );
  }
}

// -------------------------------------------------------------------------------------- exchange (shop) --
class AskodoxShopExchangeScreen extends ConsumerStatefulWidget {
  const AskodoxShopExchangeScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopExchangeScreen> createState() => _ShopExchangeState();
}

class _ShopExchangeState extends ConsumerState<AskodoxShopExchangeScreen> {
  AskodoxJson? _data;
  Object? _error;
  bool _busy = false;
  bool _table = false;
  final _offers = <String, TextEditingController>{};
  final _model = TextEditingController();
  final _base = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in _offers.values) {
      c.dispose();
    }
    _model.dispose();
    _base.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.shopExchange(widget.businessId);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<AskodoxJson> Function() call) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final out = await call();
      final reply = '${out['reply'] ?? ''}';
      if (mounted && reply.isNotEmpty) askodoxPosSnack(context, reply);
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  int _paise(String text) => ((double.tryParse(text.trim()) ?? 0) * 100).round();

  Future<void> _view(AskodoxJson p) async {
    try {
      final out = await _repo.shopServicePhoto(widget.businessId, '${p['id']}');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(base64Decode('${out['image_base64']}')))),
      );
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
  }

  String _answerWords(AskodoxJson answers, AskodoxJson questions, bool te) => [
        for (final q in questions.entries)
          for (final o in askodoxPosList(q.value))
            if ('${answers[q.key]}' == '${o['key']}') '${o[te ? 'te' : 'en']}',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    if (d == null) {
      return AskodoxStepScaffold(
        title: askodoxWords(te, 'పాత వస్తువు మార్పిడి', 'Old item exchange'),
        body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()),
      );
    }
    final asks = askodoxPosList(d['asks']);
    final prices = askodoxPosList(d['prices']);
    final questions = askodoxPosMap(d['questions']);
    if (_table) {
      return AskodoxStepScaffold(
        key: const Key('askodoxShopExchangeTable'),
        title: askodoxWords(te, 'మార్పిడి ధరల పట్టిక', 'Exchange price table'),
        question: askodoxWords(te, 'మంచి స్థితిలో ఉంటే ఎంత ఇస్తారు?', 'How much do you pay for one in good condition?'),
        hint: askodoxWords(te, 'స్క్రీన్ / బాడీ / బ్యాటరీ బాగాలేకపోతే యాప్ తగ్గించి సుమారు ధర చూపిస్తుంది.', 'The app lowers the price if the screen / body / battery is not good, and shows a rough price.'),
        onBack: () => setState(() => _table = false),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          TextField(
            key: const Key('askodoxExchangePriceModel'),
            controller: _model,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'మోడల్ (Redmi Note 9)', 'Model (Redmi Note 9)')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxExchangePriceBase'),
            controller: _base,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(border: const OutlineInputBorder(), prefixText: '₹ ', labelText: askodoxWords(te, 'మంచిదానికి', 'For a good one')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          for (final p in prices)
            ListTile(
              key: Key('askodoxExchangePrice-${p['id']}'),
              leading: const Icon(Icons.smartphone_rounded),
              title: Text('${p['model']}'),
              subtitle: Text(askodoxRupeesText(askodoxPosInt(p['base_paise']))),
              trailing: IconButton(
                key: Key('askodoxExchangePriceDelete-${p['id']}'),
                tooltip: askodoxWords(te, 'తీసేయి', 'Delete'),
                icon: const Icon(Icons.delete_forever_outlined),
                onPressed: () => unawaited(_run(() => _repo.deleteExchangePrice(widget.businessId, '${p['id']}'))),
              ),
            ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxExchangePriceSave'),
          label: askodoxWords(te, 'పట్టికలో ఉంచు', 'Save to the table'),
          icon: Icons.save_outlined,
          busy: _busy,
          onPressed: _model.text.trim().isNotEmpty && _paise(_base.text) > 0
              ? () {
                  final model = _model.text.trim();
                  final base = _paise(_base.text);
                  _model.clear();
                  _base.clear();
                  unawaited(_run(() => _repo.saveExchangePrice(widget.businessId, model, base)));
                }
              : null,
        ),
      );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxShopExchange'),
      title: askodoxWords(te, 'పాత వస్తువు మార్పిడి', 'Old item exchange'),
      more: [
        AskodoxStepMore('askodoxShopExchangeTableOpen', askodoxWords(te, 'ధరల పట్టిక', 'Price table'), Icons.price_change_rounded,
            () => setState(() => _table = true)),
      ],
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          if (prices.isEmpty)
            TextButton.icon(
              key: const Key('askodoxShopExchangeTableHint'),
              onPressed: () => setState(() => _table = true),
              icon: const Icon(Icons.price_change_rounded),
              label: Text(askodoxWords(te, 'ధరల పట్టిక పెడితే కొనేవారికి సుమారు ధర వెంటనే కనిపిస్తుంది', 'Add a price table so buyers see a rough price at once')),
            ),
          if (asks.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(askodoxWords(te, 'ఇంకా ఎవరూ అడగలేదు.', 'No exchange requests yet.'), textAlign: TextAlign.center),
            ),
          for (final a in asks)
            Card(
              key: Key('askodoxShopExchange-${a['id']}'),
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a['model']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  Text(_answerWords(askodoxPosMap(a['answers']), questions, te)),
                  if ('${a['look_note'] ?? ''}'.isNotEmpty)
                    Text('${a['look_note']}', style: TextStyle(color: askodoxStepWarn, fontWeight: FontWeight.w700)),
                  Text(askodoxExchangeRange(askodoxPosInt(a['low_paise']), askodoxPosInt(a['high_paise']), te),
                      style: TextStyle(color: askodoxStepMuted)),
                  Wrap(spacing: 6, children: [
                    for (final p in askodoxPosList(a['photos']))
                      ActionChip(
                        key: Key('askodoxShopExchangePhoto-${p['id']}'),
                        avatar: const Icon(Icons.image_rounded, size: 18),
                        label: Text(askodoxWords(te, 'ఫోటో', 'Photo')),
                        onPressed: () => unawaited(_view(p)),
                      ),
                  ]),
                  AskodoxStepPill(askodoxExchangeStatus('${a['status']}', te),
                      kind: '${a['status']}' == 'asked' ? 'warn' : ('${a['status']}' == 'accepted' ? 'good' : 'info')),
                  if ('${a['status']}' == 'asked' || '${a['status']}' == 'offered') ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          key: Key('askodoxShopExchangeOffer-${a['id']}'),
                          controller: _offers.putIfAbsent('${a['id']}', TextEditingController.new),
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                              border: const OutlineInputBorder(), prefixText: '₹ ', labelText: askodoxWords(te, 'మీ ధర', 'Your price')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: Key('askodoxShopExchangeSend-${a['id']}'),
                        onPressed: _busy
                            ? null
                            : () {
                                final paise = _paise(_offers['${a['id']}']?.text ?? '');
                                if (paise <= 0) return;
                                unawaited(_run(() => _repo.offerExchange(widget.businessId, '${a['id']}', paise)));
                              },
                        child: Text(askodoxWords(te, 'పంపు', 'Send')),
                      ),
                    ]),
                  ],
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
