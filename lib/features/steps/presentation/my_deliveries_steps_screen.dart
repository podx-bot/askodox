import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/delivery_jobs_screens.dart' show askodoxRupee, askodoxWorkColours;
import '../../pos/presentation/pos_common.dart';
import '../../change_money/change_money.dart';
import '../../fair_deal/fair_deal.dart';
import '../../shops/domain/shop_pin.dart' show askodoxPinOf;
import 'step_kit.dart';
import '../../../shared/maps/place_row.dart' show AskodoxStillMap;
import '../../../core/i18n/app_words.dart';
import '../../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-11-24 (3-step design, batch 22): a delivery person's own work `/me/deliveries`. Top = my colour (free / on a
/// job / off), middle = ONE list (the job I am on, then the ones I am asked), bottom = ONE big button (open the first job).
/// Tap a row = directions / picked up / UPI QR / done (cash, UPI, prepaid) or my answer. The old page was removed 2026-12-11.
/// Money: the QR is the OWNER's own UPI; ASKODOX only records.
class AskodoxMyDeliveriesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxMyDeliveriesStepsScreen({super.key});

  @override
  ConsumerState<AskodoxMyDeliveriesStepsScreen> createState() => _MyDeliveriesStepsState();
}

class _MyDeliveriesStepsState extends ConsumerState<AskodoxMyDeliveriesStepsScreen> {
  AskodoxJson? _data;
  Object? _error;
  AskodoxWhileInFront? _poll;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _poll = AskodoxWhileInFront(const Duration(seconds: 10), _load, page: this)..start();
  }

  @override
  void dispose() {
    _poll?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await _repo.myDeliveryJobs();
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _do(Future<Object?> Function() call) async {
    try {
      await call();
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  /// Asked once, at the first "I will come": the shop and the customer see where they are, only during a delivery.
  Future<bool> _agree() async {
    if (!mounted) return false;
    final te = _te;
    final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              key: const Key('askodoxMyDeliveriesStepsConsent'),
              title: Text(askodoxWords(te, 'డెలివరీ సమయంలో లొకేషన్ చూపించనా?', 'Show your location during a delivery?')),
              content: Text(askodoxWords(te, 'ఒప్పుకున్నప్పటి నుంచి డెలివరీ అయ్యే వరకు మాత్రమే మీరు ఎక్కడ ఉన్నారో షాప్‌కి, కస్టమర్‌కి కనబడుతుంది. ఖాళీగా ఉన్నప్పుడు తీసుకోదు. 24 గంటల్లో తీసేస్తుంది. ఇది ఒప్పుకుంటేనే డెలివరీ వస్తుంది.', 'The shop and the customer see where you are only from when you accept until it is delivered. Never while you are free. Deleted within 24 hours. You get deliveries only if you agree to this.')),
              actions: [
                TextButton(
                    key: const Key('askodoxMyDeliveriesStepsConsentNo'),
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(askodoxWords(te, 'కాదు', 'No'))),
                FilledButton(
                    key: const Key('askodoxMyDeliveriesStepsConsentYes'),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(askodoxWords(te, 'అవును', 'Yes'))),
              ],
            ));
    if (yes != true) return false;
    await _repo.dispatchConsent();
    return true;
  }

  String _answerWords(String a) => switch (a) {
        'now' => askodoxWords(_te, 'వెంటనే వస్తా', "I'll come now"),
        'no' => askodoxWords(_te, 'కుదరదు', "Can't"),
        _ => _te ? '$a నిమిషాల్లో' : askodoxFill('In {0} min', [a]),
      };

  Future<void> _showQr(String id) async {
    final te = _te;
    try {
      final r = await _repo.collectDeliveryJob(id);
      if (!mounted) return;
      final link = '${r['upi_link'] ?? ''}';
      if (link.isEmpty) return;
      await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: Text(askodoxRupee(r['amount_paise'])),
                content: SizedBox(
                    width: 240,
                    height: 240,
                    child: QrImageView(key: ValueKey('askodoxMyDeliveriesStepsQr-$id'), data: link, size: 220, backgroundColor: Colors.white)),
                actions: [TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(askodoxWords(te, 'సరే', 'OK')))],
              ));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  Future<void> _running(AskodoxJson job) async {
    final te = _te;
    final id = '${job['id']}';
    final collect = askodoxPosInt(job['collect_paise']);
    final given = '${job['status']}' == 'given';
    // The server gives the place to go NOW: where it is picked up, then where it goes. The map and the way are that one.
    final point = askodoxPosMap(job['point']);
    final pin = askodoxPinOf(point['lat'], point['lng']);
    final now = '${(given ? job['from'] : job['to']) ?? ''}';
    // '' = an older server: its link is always the customer's, so nothing is said about it.
    final wayTo = '${job['way_to'] ?? ''}';
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${job['label']} · ${job['shop']}', style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepMuted)),
            Text('${job['from']} → ${job['to']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            if (collect > 0) Text('${askodoxWords(te, 'కట్టించుకోవాలి', 'Collect')} ${askodoxRupee(collect)}', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 10),
            if (job['change'] is Map) AskodoxRiderChange(jobId: id, change: askodoxPosMap(job['change']), te: te),
            if (pin != null || wayTo.isNotEmpty) ...[
              Text(
                  '${given ? askodoxWords(te, 'ఇప్పుడు ఇక్కడ తీసుకోవాలి', 'Pick it up here now') : askodoxWords(te, 'ఇప్పుడు ఇక్కడికి తీసుకెళ్ళాలి', 'Take it to this place now')}: $now'
                  '${point['exact'] == false ? ' (${askodoxWords(te, 'సుమారుగా', 'about here')})' : ''}',
                  key: ValueKey('askodoxMyDeliveriesStepsNow-$id'),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
            ],
            if (pin != null) ...[
              AskodoxStillMap(
                  key: ValueKey('askodoxMyDeliveriesStepsPlace-$id'),
                  at: pin,
                  onTap: () => Navigator.pop(ctx, 'maps'),
                  semantics: askodoxWords(te, 'మ్యాప్‌లో చోటు', 'The place on the map')),
              const SizedBox(height: 8),
            ],
            if ('${job['maps_url'] ?? ''}'.isNotEmpty)
              OutlinedButton.icon(
                  key: ValueKey('askodoxMyDeliveriesStepsMaps-$id'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.pop(ctx, 'maps'),
                  icon: const Icon(Icons.directions_rounded),
                  label: Text(switch (wayTo) {
                    'shop' => askodoxWords(te, 'షాప్‌కి దారి', 'Way to the shop'),
                    'customer' => askodoxWords(te, 'కస్టమర్ దగ్గరికి దారి', 'Way to the customer'),
                    _ => askodoxWords(te, 'దారి చూపించు', 'Directions'),
                  })),
            if (given && wayTo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                    '${job['desk_order_id'] ?? ''}'.isNotEmpty
                        ? askodoxWords(te, 'సరుకు చేతికి వచ్చాక "తీసుకున్నా" నొక్కండి. అప్పుడు కస్టమర్ దగ్గరికి దారి వస్తుంది', 'Tap "Picked up" when the parcel is with you. Then you will see the way to the customer')
                        : askodoxWords(te, 'సరుకు చేతికి వచ్చాక "తీసుకున్నా" నొక్కండి. అప్పుడు ఇవ్వాల్సిన చోటికి దారి వస్తుంది', 'Tap "Picked up" when the parcel is with you. Then you will see the way to the drop place'),
                    key: ValueKey('askodoxMyDeliveriesStepsNext-$id'),
                    style: TextStyle(fontSize: 14, color: askodoxStepMuted)),
              ),
            if ('${job['customer_phone'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                  key: ValueKey('askodoxMyDeliveriesStepsCall-$id'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.pop(ctx, 'call'),
                  icon: const Icon(Icons.call),
                  label: Text('${askodoxWords(te, 'కస్టమర్‌కి కాల్', 'Call the customer')} · ${job['customer_phone']}')),
            ],
            if (given) ...[
              const SizedBox(height: 8),
              FilledButton(
                  key: ValueKey('askodoxMyDeliveriesStepsPicked-$id'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => Navigator.pop(ctx, 'picked'),
                  child: Text(askodoxWords(te, 'తీసుకున్నా', 'Picked up'))),
            ],
            if (collect > 0) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                  key: ValueKey('askodoxMyDeliveriesStepsUpi-$id'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.pop(ctx, 'qr'),
                  child: const Text('UPI / QR')),
            ],
            if (!given && '${job['desk_order_id'] ?? ''}'.isNotEmpty) AskodoxRiderRefused(jobId: id, te: te),
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'డబ్బు ఎలా?', 'How was it paid?'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            for (final m in (collect > 0 ? const ['cash', 'upi'] : const ['prepaid'])) ...[
              FilledButton(
                key: ValueKey('askodoxMyDeliveriesStepsDone-$id-$m'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(52)),
                onPressed: () => Navigator.pop(ctx, 'done-$m'),
                child: Text(switch (m) {
                  'cash' => askodoxWords(te, 'క్యాష్ – అయింది', 'Cash – done'),
                  'upi' => askodoxWords(te, 'UPI – అయింది', 'UPI – done'),
                  _ => askodoxWords(te, 'అయింది', 'Done'),
                }),
              ),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'maps') {
      try {
        await launchUrl(Uri.parse('${job['way_url'] ?? job['maps_url']}'), mode: LaunchMode.externalApplication);
      } catch (_) {}
    } else if (action == 'call') {
      try {
        await launchUrl(Uri.parse('tel:${job['customer_phone']}'));
      } catch (_) {}
    } else if (action == 'picked') {
      await _do(() => _repo.stepDeliveryJob(id, 'picked'));
    } else if (action == 'qr') {
      await _showQr(id);
    } else if (action.startsWith('done-')) {
      final money = action.substring(5);
      if (money == 'cash' && job['change'] is Map) {
        final go = await askodoxCashAtDoor(context, jobId: id, change: askodoxPosMap(job['change']), te: te);
        if (!go || !mounted) return;
      }
      if (job['code_needed'] != true) {
        await _do(() => _repo.stepDeliveryJob(id, 'done', money: money));
        return;
      }
      final proof = await _askDropCode(id);
      if (proof == null || !mounted) return;
      await _do(() => _repo.stepDeliveryJob(id, 'done', money: money, code: proof.$1, noCode: proof.$2));
    }
  }

  /// The customer's 4-digit delivery code (they got it from the shop), or why it could not be had. Returns
  /// (code, reason) -- one of them is empty -- or null when the person went back.
  Future<(String, String)?> _askDropCode(String id) async {
    final te = _te;
    final code = TextEditingController();
    final reason = TextEditingController();
    var noCode = false;
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'కస్టమర్ దగ్గర డెలివరీ కోడ్ అడగండి', 'Ask the customer for the delivery code'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            if (!noCode)
              TextField(
                key: ValueKey('askodoxDropCode-$id'),
                controller: code,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, letterSpacing: 12, fontWeight: FontWeight.w900),
                decoration: const InputDecoration(hintText: '0000', counterText: ''),
              )
            else
              TextField(
                key: ValueKey('askodoxDropNoCodeReason-$id'),
                controller: reason,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                    hintText: askodoxWords(te, 'ఎందుకు? (ఉదా: ఇంట్లో లేరు, పక్కింట్లో ఇచ్చా)', 'Why? (e.g. not home, gave to neighbour)')),
              ),
            const SizedBox(height: 8),
            FilledButton(
              key: ValueKey('askodoxDropCodeDone-$id'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(52)),
              onPressed: () {
                final c = code.text.trim();
                final r = reason.text.trim();
                if (!noCode && c.length == 4) Navigator.pop(ctx, (c, ''));
                if (noCode && r.isNotEmpty) Navigator.pop(ctx, ('', r));
              },
              child: Text(askodoxWords(te, 'అయింది', 'Done')),
            ),
            TextButton(
              key: ValueKey('askodoxDropNoCode-$id'),
              onPressed: () => setSheet(() => noCode = !noCode),
              child: Text(noCode
                  ? (askodoxWords(te, 'కోడ్ ఉంది', 'I have the code'))
                  : (askodoxWords(te, 'కోడ్ దొరకలేదు (ఓనర్‌కు తెలుస్తుంది)', "Couldn't get the code (the owner is told)"))),
            ),
          ]),
        ),
      ),
    );
    code.dispose();
    reason.dispose();
    return result;
  }

  Future<void> _offer(AskodoxJson job) async {
    final te = _te;
    final id = '${job['id']}';
    final mine = '${job['my_answer'] ?? 'waiting'}';
    final answer = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${job['shop']} · ${job['label']}', style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepMuted)),
            Text('${job['from']} → ${job['to']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text([
              if (job['km'] != null) '≈ ${(job['km'] as num).toStringAsFixed(1)} km',
              if (askodoxPosInt(job['fee_paise']) > 0) '${askodoxWords(te, 'మీకు', 'You get')} ${askodoxRupee(job['fee_paise'])}',
              if ('${job['item'] ?? ''}'.isNotEmpty) '${job['item']}',
            ].join(' · ')),
            const SizedBox(height: 12),
            for (final a in const ['now', '10', '20', '30', 'no']) ...[
              FilledButton(
                key: ValueKey('askodoxMyDeliveriesStepsAnswer-$id-$a'),
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: mine == a ? askodoxStepGreen : AskodoxLook.adapt(const Color(0xFFFFF6E8)),
                    foregroundColor: mine == a ? AskodoxLook.sheet : AskodoxLook.adapt(const Color(0xFF463626))),
                onPressed: () => Navigator.pop(ctx, a),
                child: Text(_answerWords(a), style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );
    if (answer == null || !mounted) return;
    await _do(() async {
      try {
        return await _repo.answerDeliveryJob(id, answer);
      } on AskodoxPosException catch (e) {
        if (e.code != 'location_consent' || !await _agree()) rethrow;
        return await _repo.answerDeliveryJob(id, answer);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'నా డెలివరీ పని', 'My delivery work');
    const more = <AskodoxStepMore>[];
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    final data = _data;
    if (data == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final colour = '${askodoxPosMap(data['status'])['colour'] ?? 'unknown'}';
    final offers = askodoxPosList(data['offers']);
    final running = askodoxPosList(data['running']);
    final cash = askodoxPosList(data['cash_today']);
    final first = running.isNotEmpty ? running.first : (offers.isNotEmpty ? offers.first : null);
    return AskodoxStepScaffold(
      key: const Key('askodoxMyDeliveriesSteps'),
      title: title,
      sub: '',
      question: colour == 'unknown' ? (askodoxWords(te, 'ఇప్పుడు ఏ రంగు?', 'What is your status now?')) : null,
      more: more,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepToggle(
            options: [for (final c in const ['free', 'busy', 'off']) (c, te ? askodoxWorkColours[c]!.$3 : askodoxInWords(askodoxWorkColours[c]!.$2))],
            value: colour,
            onChanged: (c) => _do(() => _repo.setWorkStatus(c)),
          ),
          for (final c in cash)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('${askodoxWords(te, 'ఈ రోజు నా దగ్గర క్యాష్', 'Cash with me today')}: ${askodoxRupee(c['paise'])}',
                  key: const Key('askodoxMyDeliveriesStepsCash'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          const SizedBox(height: 10),
          if (first == null)
            Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(askodoxWords(te, 'ఇప్పుడు ఏ పనీ లేదు', 'No work right now')))),
          for (final j in askodoxPosList(data['change_open']))
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyDeliveriesStepsChange-${j['id']}'),
              name: '${j['label']} · ${askodoxWords(te, 'చిల్లర లెక్క చూడండి', 'Check the change')}',
              sub: askodoxWords(te, 'కస్టమర్‌కి ఇంకా చేతికి రాలేదు', 'Not in the customer\'s hand yet'),
              amount: askodoxRupee(askodoxPosMap(j['change'])['back_paise']),
              amountColor: askodoxStepWarn,
              onTap: () async {
                await askodoxCashAtDoor(context, jobId: '${j['id']}', change: askodoxPosMap(j['change']), te: te);
                await _load();
              },
            ),
          for (final j in running)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyDeliveriesStepsJob-${j['id']}'),
              name: '${j['from']} → ${j['to']}',
              sub: '${j['label']} · ${j['shop']}',
              amount: askodoxPosInt(j['collect_paise']) > 0 ? askodoxRupee(j['collect_paise']) : '✓',
              amountColor: askodoxStepWarn,
              onTap: () => _running(j),
            ),
          if (offers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 4),
              child: Text(askodoxWords(te, 'మిమ్మల్ని అడుగుతున్నారు', 'Requests for you'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ),
          for (final j in offers)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyDeliveriesStepsOffer-${j['id']}'),
              name: '${j['from']} → ${j['to']}',
              sub: '${j['shop']} · ${j['label']}',
              amount: askodoxPosInt(j['fee_paise']) > 0 ? askodoxRupee(j['fee_paise']) : '?',
              amountColor: askodoxStepGreen,
              onTap: () => _offer(j),
            ),
        ]),
      ),
      bottom: first == null
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxMyDeliveriesStepsOpen'),
              label: running.isNotEmpty ? (askodoxWords(te, 'ఈ పని తెరువు', 'Open this job')) : (askodoxWords(te, 'జవాబు చెప్పు', 'Answer')),
              icon: Icons.local_shipping_outlined,
              onPressed: () => running.isNotEmpty ? _running(running.first) : _offer(offers.first),
            ),
    );
  }
}
