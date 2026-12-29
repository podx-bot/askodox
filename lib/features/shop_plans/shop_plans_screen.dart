import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/askodox_release_phase.dart' show askodoxPlayStoreBuild;
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/more_note.dart';
import '../plans/data/plans_repository.dart';
import '../plans/presentation/ai_credits_screen.dart' show askodoxCredits;
import '../plans/presentation/plans_screen.dart' show AskodoxPaymentStatusDialog;
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart' show askodoxPosTe;
import 'shop_plan_data.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/talk_lines.dart';

/// The four plans of 2026-12-16. Owner 2026-12-29 put them away: the server sends them to nobody (`PUT_AWAY`, shop_plans.py), so
/// their cards never show; a shop that has one still sees it on top ([_Term]).
const askodoxPlanOrder = ['shop_gold', 'shop_silver', 'shop_platinum', 'shop_diamond'];

/// Month plans counted in online orders (owner 2026-12-26): shown first, they are what keeps orders coming.
const askodoxOnlinePlanOrder = ['online_300', 'online_100', 'camera_addon', 'online_1000'];

const _metal = {
  'online_100': AskodoxLook.planSilver,
  'camera_addon': AskodoxLook.planSilver,
  'online_300': AskodoxLook.planGold,
  'online_1000': AskodoxLook.planPlatinum,
  'shop_silver': AskodoxLook.planSilver,
  'shop_gold': AskodoxLook.planGold,
  'shop_platinum': AskodoxLook.planPlatinum,
  'shop_diamond': AskodoxLook.planDiamond,
};

/// What a plan holds, in a shop owner's words.
List<String> askodoxPlanLines(AskodoxJson plan, bool te) {
  final limits = askodoxPosMap(plan['limits']);
  if ('${plan['family'] ?? 'shop'}' != 'shop') {
    final orders = askodoxPosInt(plan['orders']), over = askodoxPosInt(plan['over_paise']);
    final minutes = askodoxPosInt(askodoxPosMap(plan['a_day'])['camera']);
    return [
      if (orders > 0) te ? 'కస్టమర్ ఫోన్ నుంచి వచ్చే ఆన్‌లైన్ ఆర్డర్లు: నెలకి $orders' : askodoxFill("Online orders from customers' phones: {0} a month", [orders]),
      if (orders > 0) te ? 'దాటితే ఒక్కో ఆర్డర్‌కి ${_rs(over)} + GST, మీ రీఛార్జ్ నుంచి' : askodoxFill('After that {0} + GST for each order, from your recharge', [_rs(over)]),
      if (limits.containsKey('camera'))
        minutes > 0
            ? (te ? 'కెమెరా కళ్ళు: రోజుకి ${minutes ~/ 60} గంటలు' : askodoxFill('Camera eyes: {0} hours a day', [minutes ~/ 60]))
            : askodoxWords(te, 'కెమెరా కళ్ళు, రాత్రి కాపలా', 'Camera eyes, night watch'),
    ];
  }
  final voice = askodoxPosInt(limits['voice']), photo = askodoxPosInt(limits['photo']);
  return [
    te ? 'గొంతుతో బిల్లు, బాకీ: నెలకి $voice' : askodoxFill('Bills and dues by voice: {0} a month', [voice]),
    te ? 'ఫోటో తీస్తే నింపడం: నెలకి $photo' : askodoxFill('Filled from a photo: {0} a month', [photo]),
    if (limits.containsKey('video_catalogue'))
      askodoxWords(te, 'షాప్ వీడియో నుంచి కేటలాగ్, ఆటో రీల్స్', 'Item list from a shop video, auto reels'),
    if (limits.containsKey('camera'))
      askodoxWords(te, 'కెమెరా కళ్ళు, రాత్రి కాపలా, ASKODOX డెస్క్, సెల్ఫ్ షాపింగ్', 'Camera eyes, night watch, ASKODOX Desk, self-shopping'),
    if (askodoxPosInt(plan['shops']) > 1) te ? '${plan['shops']} షాపుల వరకు' : askodoxFill('Up to {0} shops', [plan['shops']]),
  ];
}

String askodoxPlanWho(String code, bool te) => switch (code) {
      'online_100' => askodoxWords(te, 'రోజుకి 3, 4 ఆన్‌లైన్ ఆర్డర్లు వచ్చే షాపుకి', 'For 3 or 4 online orders a day'),
      'online_300' => askodoxWords(te, 'రోజుకి 10 ఆన్‌లైన్ ఆర్డర్లు వచ్చే షాపుకి', 'For 10 online orders a day'),
      'online_1000' => askodoxWords(te, 'రోజుకి 30 పైన ఆన్‌లైన్ ఆర్డర్లు వచ్చే షాపుకి', 'For more than 30 online orders a day'),
      'camera_addon' => askodoxWords(te, 'Online 100 ప్లాన్‌కి కెమెరా కలపడానికి', 'To add the camera to Online 100'),
      'shop_silver' => askodoxWords(te, 'చిన్న షాపుకి', 'For a small shop'),
      'shop_gold' => askodoxWords(te, 'రోజూ బిజీగా ఉండే షాపుకి', 'For a shop that is busy every day'),
      'shop_platinum' => askodoxWords(te, 'కెమెరాతో షాపు నడపడానికి', 'To run the shop with cameras'),
      _ => askodoxWords(te, 'ఒకటి కంటే ఎక్కువ షాపులు ఉన్నవారికి', 'For more than one shop'),
    };

/// Why it cannot be bought now, in plain words ('' = nothing to say).
String askodoxPlanWhyNot(String? why, bool te) => switch (why) {
      null || '' => '',
      'TRIAL_TAKEN' => askodoxWords(te, 'ఈ ట్రయల్ వాడేశారు', 'This trial is used'),
      'ADDON_NEEDS_PLAN' => askodoxWords(te, 'ముందు Online 100 తీసుకోండి', 'Get the Online 100 plan first'),
      'PLAN_SOON' => askodoxWords(te, 'త్వరలో', 'Soon'),
      _ => askodoxWords(te, 'ఇంకా అమ్మకానికి రాలేదు', 'Not on sale yet'),
    };

String _rs(Object? paise) => '₹${askodoxRupeeText(askodoxPosInt(paise))}';

String askodoxRupeeText(int paise) {
  final text = askodoxCredits(paise ~/ 100 * 10); // the same Indian commas, whole rupees
  final rest = paise % 100;
  return rest == 0 ? text : '$text.${rest.toString().padLeft(2, '0')}';
}

String _day(Object? iso) {
  final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  return at == null ? '' : '${at.day}/${at.month}';
}

class AskodoxShopPlansScreen extends ConsumerStatefulWidget {
  const AskodoxShopPlansScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopPlansScreen> createState() => _AskodoxShopPlansScreenState();
}

class _AskodoxShopPlansScreenState extends ConsumerState<AskodoxShopPlansScreen> {
  AskodoxShopPlanView? _view;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final view = AskodoxShopPlanView(await ref.read(askodoxPosRepositoryProvider).shopPlan(widget.businessId));
      if (mounted) {
        setState(() {
          _view = view;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _buy(AskodoxJson item, bool te) async {
    if (_busy) return;
    setState(() => _busy = true);
    String t(String en, String tel) => te ? tel : askodoxInWords(en);
    try {
      final repo = ref.read(plansRepositoryProvider);
      final started = await repo.startCheckout('${item['code']}', businessId: widget.businessId);
      if (!mounted) return;
      final url = started.payUrl == null ? null : Uri.tryParse(started.payUrl!);
      if (started.purchaseId == null || url == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(t('Payment could not start. Nothing was paid.', askodoxTalk('చెల్లింపు మొదలవలేదు. డబ్బు కట్ అవ్వలేదు.')))));
        return;
      }
      await ref.read(askodoxPayLauncherProvider)(url);
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (_) => AskodoxPaymentStatusDialog(purchaseId: started.purchaseId!, repo: repo, t: t, shopPlan: true));
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _goOn(bool on, bool te) async {
    try {
      await ref.read(askodoxPosRepositoryProvider).shopPlanGoOn(widget.businessId, on);
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final view = _view;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షాప్ ప్లాన్‌లు', 'Shop plans'))),
      body: view == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(askodoxWords(te, 'ప్లాన్‌లు తెరవలేదు. నెట్ చూసి మళ్ళీ నొక్కండి.', 'The plans did not open. Check the internet and try again.'),
                            textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
                      ])))
          : RefreshIndicator(onRefresh: _load, child: _list(view, te)),
    );
  }

  Widget _list(AskodoxShopPlanView view, bool te) {
    final codes = {for (final p in view.plans) '${p['code']}': p};
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      if (!view.show)
        _card(Text(askodoxWords(te, 'షాప్ ప్లాన్‌లు త్వరలో వస్తున్నాయి. ఇప్పుడు అన్నీ ఫ్రీ.', 'Shop plans are coming soon. Everything is free now.'),
            key: const Key('askodoxPlansSoon'), style: const TextStyle(fontSize: 18)))
      else ...[
        if (!view.on)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(askodoxWords(te, 'ఇప్పుడు అన్నీ ఫ్రీ. ఏ లిమిట్ నడవడం లేదు.', 'Everything is free now. There is no limit now.'),
                key: const Key('askodoxPlansOff'), style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
          ),
        if (view.online.isNotEmpty) _Online(online: view.online, te: te),
        for (final term in view.terms) _Term(term: term, te: te),
        if (view.bills.isNotEmpty)
          _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'మీ GST బిల్లులు', 'Your GST bills'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            for (final bill in view.bills)
              TextButton(
                key: ValueKey('askodoxPlanBill-${bill['number']}'),
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), alignment: AlignmentDirectional.centerStart),
                onPressed: () {
                  final url = Uri.tryParse('${bill['url']}');
                  if (url != null) unawaited(ref.read(askodoxPayLauncherProvider)(url));
                },
                child: Text(
                    '${bill['credit'] == true ? askodoxWords(te, 'డబ్బు తిరిగి ఇచ్చిన బిల్', 'Money returned') : askodoxWords(te, 'బిల్', 'Bill')} ${bill['number']} · ${_rs(bill['total_paise'])}'),
              ),
          ])),
        if (view.on && view.terms.isEmpty) _Taste(view: view, te: te),
        if (view.on && view.owner)
          _card(Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
            key: const Key('askodoxPlanGoOn'),
            contentPadding: EdgeInsets.zero,
            value: view.goOn,
            onChanged: (v) => _goOn(v, te),
            title: Text(askodoxWords(te, 'అయిపోతే క్రెడిట్స్‌తో కొనసాగించు', 'When it runs out, go on with credits'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            subtitle: Text(askodoxWords(te, 'గొంతు బిల్లుకి 5, ఫోటోకి 2 క్రెడిట్స్. ఆఫ్ చేస్తే టైప్ ఫ్రీ.', '5 credits a voice bill, 2 a photo. Off = type, free.')),
          ))),
        if (askodoxPlayStoreBuild && view.owner)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(askodoxWords(te, 'ఈ వెర్షన్‌లో కొనడం ఇంకా రాలేదు.', 'Buying is not in this version yet.'),
                key: const Key('askodoxPlansNoPlay'), style: TextStyle(fontSize: 16, color: AskodoxLook.warnText)),
          ),
        for (final code in [...askodoxOnlinePlanOrder, ...askodoxPlanOrder])
          if (codes[code] != null)
            _Plan(
              plan: codes[code]!,
              trial: view.trialOf(code),
              te: te,
              owner: view.owner,
              running: view.terms.any((t) => t['kind'] == 'plan' && t['running'] == true && '${t['code']}' == code),
              onBuy: _busy || askodoxPlayStoreBuild ? null : (item) => _buy(item, te),
            ),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'ప్లాన్ లేకపోయినా ఫ్రీ', 'Free without any plan'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(
              askodoxWords(te, 'పేమెంట్ వాయిస్, టైప్ చేసే బిల్లు, బాకీ, రిపోర్టులు, స్టాక్, ఆర్డర్లు, టైప్ చాట్. ఎప్పటికీ.', 'Payment voice, typed bills, dues, reports, stock, orders and typed chat. For ever.'),
              style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
          const SizedBox(height: 8),
          Text(
              askodoxWords(te, 'ప్లాన్ 30 రోజులకి. దాని క్రెడిట్స్ ఆ నెలతో ముగుస్తాయి. రీఛార్జ్ క్రెడిట్స్ మిగిలితే అలాగే ఉంటాయి. దానంతట అదే డబ్బు కట్ అవ్వదు.', 'A plan is for 30 days. Its credits end with it. Recharge credits stay. Nothing is taken by itself.'),
              key: const Key('askodoxPlansTerms'),
              style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
        ])),
        TextButton(
          key: const Key('askodoxPlansRecharge'),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => context.push('/me/ai-credits'),
          child: Text(askodoxWords(te, 'క్రెడిట్స్ మాత్రమే కావాలా?', 'Only credits?')),
        ),
      ],
    ]);
  }

  Widget _card(Widget child) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.line)),
        child: child,
      );
}

class _Line extends StatelessWidget {
  const _Line(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('✓  ', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: AskodoxLook.accentText)),
          Expanded(child: Text(text, style: TextStyle(fontSize: 17, height: 1.35, color: AskodoxLook.text))),
        ]),
      );
}

class _Plan extends StatelessWidget {
  const _Plan({required this.plan, required this.trial, required this.te, required this.owner, required this.running, required this.onBuy});
  final AskodoxJson plan;
  final AskodoxJson? trial;
  final bool te, owner, running;
  final void Function(AskodoxJson item)? onBuy;

  @override
  Widget build(BuildContext context) {
    final code = '${plan['code']}';
    final advice = code == 'shop_gold' || code == 'online_300';
    final gst = askodoxPosInt(plan['gst_paise']), credits = askodoxPosInt(plan['credits_paise']);
    final soon = plan['soon'] == true;
    final off = askodoxPosInt(plan['full_price_paise']) - askodoxPosInt(plan['price_paise']);
    final why = askodoxPlanWhyNot(plan['can_buy'] == true ? null : plan['why_not'] as String?, te);
    final trialWhy = trial == null ? '' : askodoxPlanWhyNot(trial!['can_buy'] == true ? null : trial!['why_not'] as String?, te);
    final tag = soon ? (askodoxWords(te, 'త్వరలో', 'Soon')) : (advice ? (askodoxWords(te, 'మా సలహా', 'Our advice')) : '');
    return Container(
      key: ValueKey('askodoxPlan-$code'),
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: advice ? AskodoxLook.planGold : AskodoxLook.line, width: advice ? 3 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: _metal[code],
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            Expanded(
                child: Text('${plan['name']}',
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: AskodoxLook.inkOnLight))),
            if (tag.isNotEmpty)
              Container(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(16)),
                child: Text(tag, textAlign: TextAlign.center, style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (credits > 0) ...[
              Text(askodoxCredits(credits),
                  style: TextStyle(fontSize: 42, height: 1.1, fontWeight: FontWeight.w900, color: AskodoxLook.accentText)),
              Text(askodoxWords(te, 'క్రెడిట్స్, ప్రతి నెలా', 'credits every month'), style: const TextStyle(fontSize: 17)),
            ],
            const SizedBox(height: 10),
            Text('${_rs(plan['full_price_paise'])} / ${te ? 'నెల' : askodoxWordsFor('month')}',
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
            Text(askodoxPlanWho(code, te), style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
            const SizedBox(height: 8),
            for (final line in askodoxPlanLines(plan, te)) _Line(line),
            if (running)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(askodoxWords(te, 'ఇప్పుడు ఇదే నడుస్తోంది', 'This one runs now'),
                    style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.good)),
              ),
            const SizedBox(height: 12),
            if (!owner)
              Text(askodoxWords(te, 'షాపు ఓనర్ మాత్రమే తీసుకోగలరు.', 'Only the shop\'s owner can take it.'), style: TextStyle(color: AskodoxLook.muted))
            else ...[
              if (off > 0 && plan['can_buy'] == true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                      te ? 'ముందు కట్టినది తగ్గించాక: ${_rs(plan['price_paise'])}' : askodoxFill('After what you paid before: {0}', [_rs(plan['price_paise'])]),
                      key: ValueKey('askodoxPlanOff-$code'),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AskodoxLook.good)),
                ),
              if ('${plan['starts_after'] ?? ''}'.isNotEmpty && plan['can_buy'] == true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(te ? 'ఇప్పటి ప్లాన్ అయ్యాక, ${_day(plan['starts_after'])} న మొదలవుతుంది.' : askodoxFill('Begins on {0}, after the plan you have now.', [_day(plan['starts_after'])])),
                ),
              if (gst > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                      te
                          ? 'ప్లాన్ ${_rs(plan['price_paise'])} + GST ${_rs(gst)} = మొత్తం ${_rs(plan['total_paise'])}'
                          : askodoxFill('Plan {0} + GST {1} = {2} in all', [_rs(plan['price_paise']), _rs(gst), _rs(plan['total_paise'])]),
                      key: ValueKey('askodoxPlanGst-$code'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              FilledButton(
                key: ValueKey('askodoxPlanBuy-$code'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: plan['can_buy'] == true && onBuy != null ? () => onBuy!(plan) : null,
                child: Text(why.isNotEmpty ? why : (running ? (askodoxWords(te, 'ఇంకో నెల తీసుకోండి', 'Take one more month')) : (askodoxWords(te, 'తీసుకోండి', 'Take it')))),
              ),
              if (trial != null && !soon && trial!['taken'] != true && trialWhy != (askodoxWords(te, 'త్వరలో', 'Soon'))) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  key: ValueKey('askodoxTrialBuy-$code'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: trial!['can_buy'] == true && onBuy != null ? () => onBuy!(trial!) : null,
                  child: Text(
                      te
                          ? '${_rs(trial!['full_price_paise'])} తో అన్నీ ఒకసారి వాడి చూడండి'
                          : askodoxFill('Try everything in it once for {0}', [_rs(trial!['full_price_paise'])]),
                      textAlign: TextAlign.center),
                ),
              ],
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Online orders: how many came, how many the plan holds, and what is not counted.
class _Online extends StatelessWidget {
  const _Online({required this.online, required this.te});
  final AskodoxJson online;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final term = askodoxPosMap(online['term']);
    final orders = askodoxPosInt(term['orders']), used = askodoxPosInt(term['used']);
    final said = '${online[te ? 'te' : 'en'] ?? ''}', ok = online['ok'] != false;
    return Container(
      key: const Key('askodoxOnlineOrders'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ok ? AskodoxLook.line : AskodoxLook.warnStrong, width: ok ? 1 : 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(askodoxWords(te, 'ఆన్‌లైన్ ఆర్డర్లు', 'Online orders'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        if (online['on'] == true && orders > 0)
          _Bar(
              label: '${term['name']}',
              text: te ? '$orders లో $used అయ్యాయి, ${_day(term['ends_at'])} వరకు' : askodoxFill('{0} of {1} used, until {2}', [used, orders, _day(term['ends_at'])]),
              share: used / orders,
              near: used * 100 >= orders * 80)
        else
          Text(te ? 'ఈ నెల ${online['this_month']} వచ్చాయి' : askodoxFill('{0} came this month', [online['this_month']]), style: const TextStyle(fontSize: 17)),
        if (said.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(said, key: const Key('askodoxOnlineSaid'), style: TextStyle(fontSize: 16, color: ok ? AskodoxLook.text : AskodoxLook.warnStrong)),
        ],
        const SizedBox(height: 8),
        AskodoxMoreNote(te: te, title: askodoxWords(te, 'ఏ ఆర్డర్లు లెక్కలోకి వస్తాయి?', 'Which orders are counted?'), lines: [
          askodoxWords(te, 'కస్టమర్ తన ఫోన్ నుంచి పెట్టిన పార్సెల్, డెలివరీ ఆర్డర్లే.', 'Only parcel and delivery orders a customer sends from their own phone.'),
          askodoxWords(te, 'టేబుల్, కౌంటర్, బుకింగ్‌లు, టోకెన్లు, జాబ్ కార్డులు లెక్కపెట్టం.', 'Tables, the counter, bookings, tokens and job cards are not counted.'),
        ]),
      ]),
    );
  }
}

/// A plan or trial the shop has: what is left, feature by feature.
class _Term extends StatelessWidget {
  const _Term({required this.term, required this.te});
  final AskodoxJson term;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final trial = term['kind'] == 'trial';
    final running = term['running'] == true;
    final kinds = askodoxPosList(term['kinds']).where((k) => askodoxPosInt(k['limit']) != askodoxPlanAny).toList();
    final left = askodoxPosInt(term['credits_left_paise']), given = askodoxPosInt(term['credits_paise']);
    return Container(
      key: ValueKey('askodoxPlanTerm-${term['code']}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.accentText, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${askodoxWords(te, 'మీ', 'Your')} ${term['name']}${trial ? (te ? ' ట్రయల్' : ' trial') : ''}${term['mode'] == 'test' ? ' · TEST' : ''}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        if (!trial)
          Text(
              running
                  ? (te ? '${_day(term['ends_at'])} వరకు' : askodoxFill('Until {0}', [_day(term['ends_at'])]))
                  : (te ? '${_day(term['starts_at'])} న మొదలవుతుంది' : askodoxFill('Begins on {0}', [_day(term['starts_at'])])),
              style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
        if (running) ...[
          if (given > 0)
            _Bar(
                label: 'credits',
                text: te
                    ? '${askodoxCredits(given)} లో ${askodoxCredits(left)} మిగిలాయి'
                    : askodoxFill('{0} of {1} left', [askodoxCredits(left), askodoxCredits(given)]),
                share: left / given),
          for (final k in kinds)
            _Bar(
              key: ValueKey('askodoxPlanBar-${k['kind']}'),
              label: '${te ? k['label_te'] : askodoxInWords(k['label'])}',
              text: [
                k['kind'] == 'camera'
                    ? (te ? '${askodoxPosInt(k['left']) ~/ 60} గంటలు మిగిలాయి' : askodoxFill('{0} hours left', [askodoxPosInt(k['left']) ~/ 60]))
                    : (te ? '${k['limit']} లో ${k['left']} మిగిలాయి' : askodoxFill('{0} of {1} left', [k['left'], k['limit']])),
                if ('${k['ends_on'] ?? ''}'.isNotEmpty)
                  te ? 'ఇలా వాడితే ${_day(k['ends_on'])} కి అయిపోతాయి' : askodoxFill('at this pace they end on {0}', [_day(k['ends_on'])]),
              ].join(' · '),
              share: askodoxPosInt(k['limit']) == 0 ? 0 : askodoxPosInt(k['left']) / askodoxPosInt(k['limit']),
              near: k['near'] == true,
            ),
        ],
      ]),
    );
  }
}

class _Taste extends StatelessWidget {
  const _Taste({required this.view, required this.te});
  final AskodoxShopPlanView view;
  final bool te;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('askodoxPlanTaste'),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration:
            BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'ఫ్రీగా వాడి చూడండి', 'Try it free'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          for (final k in view.taste)
            _Bar(
              label: '${te ? k['label_te'] : askodoxInWords(k['label'])}',
              text: te ? '${k['limit']} లో ${k['left']} మిగిలాయి' : askodoxFill('{0} of {1} left', [k['left'], k['limit']]),
              share: askodoxPosInt(k['limit']) == 0 ? 0 : askodoxPosInt(k['left']) / askodoxPosInt(k['limit']),
            ),
        ]),
      );
}

class _Bar extends StatelessWidget {
  const _Bar({super.key, required this.label, required this.text, required this.share, this.near = false});
  final String label, text;
  final double share;
  final bool near;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                value: share.clamp(0.0, 1.0).toDouble(),
                minHeight: 10,
                backgroundColor: AskodoxLook.raised,
                color: near ? AskodoxLook.warnStrong : AskodoxLook.accentText),
          ),
          const SizedBox(height: 2),
          Text(text, style: TextStyle(fontSize: 15, color: near ? AskodoxLook.warnStrong : AskodoxLook.muted)),
        ]),
      );
}
