import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/async/shown_at_once.dart';
import '../../../core/flags/askodox_release_phase.dart' show askodoxRouteShownNow;
import '../../business/presentation/biz_menu.dart' show askodoxBizMenuProvider, askodoxMenuSections, askodoxSectionOf;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/shop_forms.dart';
import '../../pos/presentation/pos_common.dart';
import '../../shop_ready/no_price.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

String _sectionLabel(String s, bool te) => s.isEmpty ? (askodoxWords(te, 'విభాగం లేనివి', 'No section')) : s;

/// Owner 2026-11-24 (3-step design, batch 18): the menu by sections `/biz/:id/menu`. Top = how many items, middle = ONE
/// list of sections (tap = open it), bottom = ONE big button (add items). Search finds an item in every section. Sort with
/// AI, the menu photo and stock & barcodes are in the menu ⋮; the old group page is gone (owner 2026-12-11, tester
/// advice 25).
class AskodoxBizMenuStepsScreen extends ConsumerStatefulWidget {
  const AskodoxBizMenuStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBizMenuStepsScreen> createState() => _BizMenuState();
}

class _BizMenuState extends ConsumerState<AskodoxBizMenuStepsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final id = widget.businessId;
    final title = askodoxWords(te, 'ఐటమ్స్ లిస్ట్', 'Items list'); // its button's name: one page, one name
    final menu = ref.watch(askodoxBizMenuProvider(id));
    // Size charts and old-item exchange only where the shop's kit has such goods (owner 2026-12-29).
    final forms = AskodoxShopForms.of(ref.watch(askodoxPosBusinessProvider(id)).valueOrNull);
    final more = [
      AskodoxStepMore('askodoxBizMenuStepsReady', askodoxWords(te, 'ఖాళీలు అన్నీ నింపు', 'Fill everything empty'), Icons.auto_awesome, () => context.push('/pos/$id/ready')),
      AskodoxStepMore('askodoxBizMenuStepsSort', askodoxWords(te, 'AI తో సర్దు', 'Sort with AI'), Icons.auto_awesome, () => context.push('/biz/$id/menu/sort')),
      AskodoxStepMore('askodoxBizMenuStepsPhoto', askodoxWords(te, 'మెనూ ఫోటో', 'Menu photo'), Icons.photo_camera_outlined, () => context.push('/desk/$id/menu?photo=1')),
      if (askodoxRouteShownNow('/pos/$id/items'))
        AskodoxStepMore('askodoxBizMenuStepsStock', askodoxWords(te, 'స్టాక్ & బార్‌కోడ్', 'Stock & barcodes'), Icons.inventory_2_outlined,
            () => context.push('/pos/$id/items')),
      // Marketplace wave 2 (owner 2026-12-11): clothes / footwear size charts and old phone / item exchange.
      if (forms?.charts.isNotEmpty ?? true)
        AskodoxStepMore('askodoxBizMenuStepsSizes', askodoxWords(te, 'సైజు చార్ట్‌లు', 'Size charts'), Icons.straighten_rounded,
          () => context.push('/biz/$id/size-charts')),
      if (forms?.exchange ?? true)
        AskodoxStepMore('askodoxBizMenuStepsExchange', askodoxWords(te, 'పాత వస్తువు మార్పిడి', 'Old item exchange'), Icons.smartphone_rounded,
          () => context.push('/biz/$id/exchange')),
    ];
    if (menu.hasError && !menu.hasValue) {
      return AskodoxStepScaffold(
          title: title, more: more, body: AskodoxPosError(error: menu.error!, onRetry: () => ref.invalidate(askodoxBizMenuProvider(id))));
    }
    final items = menu.valueOrNull;
    if (items == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final q = _search.text.trim().toLowerCase();
    final found = q.isEmpty
        ? const <AskodoxJson>[]
        : items.where((it) => '${it['name']}'.toLowerCase().contains(q) || '${it['item_no'] ?? ''}' == q).take(30).toList();
    final sections = askodoxMenuSections(items);
    final unpriced = items.where(askodoxNeedsPrice).length;
    return AskodoxStepScaffold(
      key: const Key('askodoxBizMenuSteps'),
      title: title,
      more: more,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: AskodoxStepBigNumber('${items.length}', label: te ? 'ఐటమ్స్ · ${askodoxHowMany(sections.length, 'విభాగం', 'విభాగాలు')}' : askodoxFill('items · {0} sections', [sections.length])),
        ),
        if (items.length > 6)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AskodoxStepSearch(
              controller: _search,
              fieldKey: const Key('askodoxBizMenuStepsSearch'),
              hint: askodoxWords(te, 'ఐటమ్ పేరు / నంబర్', 'Item name / number'),
              onChanged: (_) => setState(() {}),
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? SingleChildScrollView(
                  child: AskodoxStepEmpty(
                  title: askodoxWords(te, 'ఇంకా ఐటమ్స్ లేవు', 'No items yet'),
                  why: askodoxWords(te, 'మీ షాపుకి కావలసిన ఐటమ్స్, రేట్లు, వివరాలు నేనే నింపుతాను.', 'I will fill the items, rates and details your shop needs.'),
                  actionLabel: askodoxWords(te, 'అన్నీ నింపు', 'Fill everything'),
                  actionKey: const Key('askodoxBizMenuStepsFill'),
                  onAction: () => context.push('/pos/$id/ready'),
                ))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  if (q.isNotEmpty) ...[
                    if (found.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(askodoxWords(te, 'ఏమీ దొరకలేదు.', 'Nothing found.'))),
                    for (final it in found)
                      AskodoxStepPersonRow(
                        key: Key('askodoxBizMenuStepsFound-${it['id']}'),
                        name: '${it['name']}',
                        sub: _sectionLabel(askodoxSectionOf(it), te),
                        amount: askodoxItemRate(it, te),
                        onTap: () => context.push('/biz/$id/menu/item/${it['id']}'),
                      ),
                  ] else ...[
                    if (unpriced > 0)
                      AskodoxStepPersonRow(
                        key: const Key('askodoxBizMenuStepsUnpriced'),
                        name: te
                            ? '${askodoxHowMany(unpriced, 'ఐటమ్‌కి', 'ఐటమ్స్‌కి')} ధర లేదు'
                            : askodoxFill('Items without a price: {0}', [unpriced]),
                        sub: askodoxWords(te, 'నొక్కండి, నేనే నింపుతాను', 'Tap, I will fill them in'),
                        amount: '›',
                        amountColor: askodoxStepWarn,
                        onTap: () => context.push('/pos/$id/ready'),
                      ),
                    for (final s in sections)
                      AskodoxStepPersonRow(
                        key: Key('askodoxBizMenuStepsSection-$s'),
                        name: _sectionLabel(s, te),
                        sub: () {
                          final n = items.where((it) => askodoxSectionOf(it) == s && it['available'] != true).length;
                          return n > 0 ? (te ? '$n ఈ రోజు లేవు' : askodoxFill('{0} out today', [n])) : '';
                        }(),
                        amount: '${items.where((it) => askodoxSectionOf(it) == s).length}',
                        onTap: () => context.push('/biz/$id/menu/section/${Uri.encodeComponent(s.isEmpty ? '-' : s)}'),
                      ),
                  ],
                ]),
        ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxBizMenuStepsAdd'),
        label: askodoxWords(te, 'ఐటమ్స్ చేర్చు', 'Add items'),
        icon: Icons.add_rounded,
        onPressed: () => context.push('/desk/$id/menu?add=1'),
      ),
    );
  }
}

/// One section of the menu `/biz/:id/menu/section/:name`: how many items, filter chips (all / veg / non-veg for food
/// shops / out today / most sold), ONE list (tap = that item's page, the switch = on / off today), bottom = add. The old
/// page is gone (owner 2026-12-11, tester advice 25).
class AskodoxBizSectionStepsScreen extends ConsumerStatefulWidget {
  const AskodoxBizSectionStepsScreen({super.key, required this.businessId, required this.section});
  final String businessId;

  /// '-' = items without a section.
  final String section;

  @override
  ConsumerState<AskodoxBizSectionStepsScreen> createState() => _BizSectionState();
}

class _BizSectionState extends ConsumerState<AskodoxBizSectionStepsScreen> {
  String _filter = 'all';

  /// Switched on / off: seen at once, saved behind, back again when it was refused.
  late final _now = AskodoxShownAtOnce<bool>(() {
    if (mounted) setState(() {});
  });

  bool _isOn(AskodoxJson it) => _now.of('${it['id']}') ?? it['available'] == true;

  void _toggle(AskodoxJson it, bool on) {
    final pid = '${it['id']}';
    final repo = ref.read(askodoxPosRepositoryProvider);
    unawaited(_now.tap(pid, on, () async {
      await repo.deskAvailability(widget.businessId, pid, on);
      if (!mounted) return;
      ref.invalidate(askodoxBizMenuProvider(widget.businessId));
      try {
        await ref.read(askodoxBizMenuProvider(widget.businessId).future);
      } catch (_) {} // it is saved; the list comes with the next look
    }, refused: (e) {
      if (mounted) {
        askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(askodoxPosTe(context)));
      }
    }, lane: pid));
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final id = widget.businessId;
    final section = widget.section == '-' ? '' : widget.section;
    final title = _sectionLabel(section, te);
    final menu = ref.watch(askodoxBizMenuProvider(id));
    final more = [
      AskodoxStepMore('askodoxBizSectionStepsSort', askodoxWords(te, 'AI తో సర్దు', 'Sort with AI'), Icons.auto_awesome, () => context.push('/biz/$id/menu/sort')),
    ];
    if (menu.hasError && !menu.hasValue) {
      return AskodoxStepScaffold(
          title: title, more: more, body: AskodoxPosError(error: menu.error!, onRetry: () => ref.invalidate(askodoxBizMenuProvider(id))));
    }
    final items = menu.valueOrNull;
    if (items == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final all = [for (final it in items) if (askodoxSectionOf(it) == section) it];
    // Veg / non-veg chips only where the shop marks food (a food shop).
    final food = all.any((it) => '${it['food_type'] ?? ''}'.isNotEmpty);
    final shown = all.where((it) => switch (_filter) {
          'veg' => it['food_type'] == 'veg',
          'nonveg' => it['food_type'] == 'nonveg' || it['food_type'] == 'egg',
          'off' => !_isOn(it),
          'top' => askodoxPosInt(it['sold_today']) > 0,
          _ => true,
        }).toList();
    if (_filter == 'top') shown.sort((a, b) => askodoxPosInt(b['sold_today']).compareTo(askodoxPosInt(a['sold_today'])));
    final out = all.where((it) => !_isOn(it)).length;
    return AskodoxStepScaffold(
      key: const Key('askodoxBizSectionSteps'),
      title: title,
      onBack: () => context.pop(),
      more: more,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: AskodoxStepBigNumber('${all.length}', label: out > 0 ? (te ? 'ఐటమ్స్ · $out ఈ రోజు లేవు' : askodoxFill('items · {0} out today', [out])) : (te ? 'ఐటమ్స్' : askodoxWordsFor('items'))),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Icon(Icons.filter_alt_outlined, size: 18, color: askodoxStepMuted),
            for (final (key, en, tel) in [
              ('all', askodoxFill('All {0}', [all.length]), 'అన్నీ ${all.length}'),
              if (food) ('veg', 'Veg', 'వెజ్'),
              if (food) ('nonveg', 'Non-veg', 'నాన్-వెజ్'),
              ('off', 'Off today', 'లేనివి'),
              ('top', 'Most sold', 'ఎక్కువ అమ్మినవి'),
            ])
              ChoiceChip(
                key: Key('askodoxSectionFilter-$key'),
                label: Text(te ? tel : askodoxInWords(en)),
                selected: _filter == key,
                onSelected: (_) => setState(() => _filter = key),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(askodoxWords(te, 'ఇక్కడ ఏమీ లేవు.', 'Nothing here.'), key: const Key('askodoxBizSectionStepsNone'), textAlign: TextAlign.center),
              ),
            for (final it in shown)
              AskodoxStepPersonRow(
                key: Key('askodoxBizSectionStepsItem-${it['id']}'),
                name: '${it['name']}',
                sub: [
                  if (askodoxPosInt(it['item_no']) > 0) '#${it['item_no']}',
                  if (food)
                    switch ('${it['food_type'] ?? ''}') {
                      'veg' => askodoxWords(te, 'వెజ్', 'Veg'),
                      'nonveg' => askodoxWords(te, 'నాన్-వెజ్', 'Non-veg'),
                      'egg' => askodoxWords(te, 'ఎగ్', 'Egg'),
                      _ => '',
                    },
                  if (askodoxPosInt(it['sold_today']) > 0)
                    te ? 'ఈ రోజు ${askodoxPosInt(it['sold_today'])} అమ్మాం' : askodoxFill('{0} sold today', [askodoxPosInt(it['sold_today'])]),
                  if (!_isOn(it)) askodoxWords(te, 'ఈ రోజు లేదు', 'Not available today'),
                ].where((x) => x.isNotEmpty).join(' · '),
                amount: askodoxItemRate(it, te),
                amountColor: _isOn(it) ? askodoxStepInk : askodoxStepMuted,
                action: Switch(
                  key: Key('askodoxMenuItemOn-${it['id']}'),
                  value: _isOn(it),
                  onChanged: (v) => _toggle(it, v),
                ),
                onTap: () => context.push('/biz/$id/menu/item/${it['id']}'),
              ),
          ]),
        ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxBizSectionStepsAdd'),
        label: askodoxWords(te, 'ఇక్కడ చేర్చు', 'Add here'),
        icon: Icons.add_rounded,
        onPressed: () => context.push('/desk/$id/menu?add=1'),
      ),
    );
  }
}
