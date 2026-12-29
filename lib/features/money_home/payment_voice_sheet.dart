import '../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/backend_providers.dart';
import '../business/presentation/biz_hub.dart' show askodoxBizRoute;
import '../pos/data/pos_payment_alerts.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// One kind of money message the phone can say (owner 2026-11-22: "bill paid / loan instalment" too, plus refunds,
/// cashback, cancelled, generated, autopay -- and a fake message is never read as money, the phone warns instead).
class AskodoxVoiceKind {
  const AskodoxVoiceKind(this.id, this.en, this.te, this.sampleEn, this.sampleTe, {this.locked = false});
  final String id;
  final String en, te;

  /// What the phone says (example words).
  final String sampleEn, sampleTe;

  /// Always on (the fake-message warning).
  final bool locked;

  String label(bool te) => te ? this.te : askodoxInWords(en);
  String sample(bool te) => te ? sampleTe : askodoxInWords(sampleEn);
}

const _in = AskodoxVoiceKind('in', 'Money received', 'డబ్బు వచ్చింది', '"200 rupees received from Ramesh"',
    '"రమేష్ నుంచి 200 రూపాయలు అందాయి"');
const _out = AskodoxVoiceKind('out', 'Money sent', 'డబ్బు పంపారు', '"500 rupees sent to Suresh"', '"సురేష్‌కి 500 రూపాయలు పంపారు"');
const _bill = AskodoxVoiceKind('bill', 'Bill / EMI paid', 'బిల్లు / EMI కట్టారు', '"Bajaj Finance loan instalment of 4133 rupees paid"',
    '"Bajaj Finance లోన్ వాయిదా 4133 రూపాయలు కట్టారు"');
const _refund = AskodoxVoiceKind('refund', 'Refund received', 'రీఫండ్ వచ్చింది', '"Refund of 499 rupees came"', '"499 రూపాయలు రీఫండ్ వచ్చింది"');
const _cashback = AskodoxVoiceKind('cashback', 'Cashback / interest', 'క్యాష్‌బ్యాక్ / వడ్డీ', '"Cashback of 50 rupees came"',
    '"50 రూపాయలు క్యాష్‌బ్యాక్ వచ్చింది"');
const _pending = AskodoxVoiceKind('pending', 'Pending / processing', 'పెండింగ్ / ప్రాసెస్', '"Refund of 499 started -- not here yet"',
    '"499 రూపాయల రీఫండ్ మొదలైంది — ఇంకా రాలేదు"');
const _failed = AskodoxVoiceKind('failed', 'Failed / cancelled', 'ఫెయిల్ / క్యాన్సిల్', '"Payment of 300 rupees failed"',
    '"300 రూపాయల పేమెంట్ ఫెయిల్ అయింది"');
const _due = AskodoxVoiceKind('due', 'Bill generated / due', 'బిల్లు వచ్చింది / కట్టాలి',
    '"Electricity bill of 962 rupees, due in 5 days -- if you have already paid, ignore this"',
    '"కరెంట్ బిల్లు 962 రూపాయలు, ఇంకా 5 రోజుల్లో కట్టాలి — కట్టేసి ఉంటే పట్టించుకోకండి"');
const _autopay = AskodoxVoiceKind('autopay', 'Autopay set / stopped', 'ఆటోపే', '"Autopay of 499 rupees set for Netflix"',
    '"Netflix కి 499 రూపాయల ఆటోపే పెట్టారు"');
const _balance = AskodoxVoiceKind('balance', 'Bank balance SMS', 'బ్యాంక్ బ్యాలెన్స్ SMS', '"Axis Bank account balance is 10000 rupees"',
    '"Axis Bank ఖాతాలో 10000 రూపాయలు బ్యాలెన్స్ ఉంది"');
const _request = AskodoxVoiceKind('request', 'Money requested (collect)', 'డబ్బు అడిగారు', '"Someone asked for 2000 rupees -- check before you pay"',
    '"ఎవరో 2000 రూపాయలు అడిగారు — చూసి కట్టండి"');
const _fake = AskodoxVoiceKind('fake', 'Looks fake (warning)', 'ఫేక్‌లా ఉంది (హెచ్చరిక)', '"Careful -- this message looks fake. Not counted."',
    '"జాగ్రత్త — ఈ మెసేజ్ ఫేక్‌లా ఉంది. లెక్కలో వేయలేదు."',
    locked: true);

/// The person's own phone: every kind. A shop phone only says money that came in, refunds, collect requests and the
/// fake warning (a shop's own debits are the owner's business, not the counter's).
const askodoxPersonalVoiceKinds = [_in, _out, _bill, _refund, _cashback, _pending, _failed, _due, _autopay, _balance, _request, _fake];
const askodoxShopVoiceKinds = [_in, _refund, _request, _fake];

/// Pilot finding 2026-11-26: fifteen lines on one sheet was too many for a first look. These four are shown first (every
/// kind stays reachable under "More"); a list of four or fewer (a shop counter) is shown whole.
const askodoxPrimaryVoiceIds = {'in', 'out', 'request', 'fake'};

/// ASKODOX lines (owner 2026-11-23, all ON by default; each can be switched off): the ASKODOX tune before every voice,
/// a hello before the day's first payment, the night count (only on a day with payments -- no payment = nothing) and a
/// short line for customers (at most twice a day). ASKODOX is named as the voice, never as where the money went.
const _tune = AskodoxVoiceKind('tune', 'ASKODOX tune', 'ASKODOX ట్యూన్', 'A short ASKODOX tune before every payment voice',
    'ప్రతి పేమెంట్ వాయిస్ ముందు చిన్న ASKODOX ట్యూన్');
const _hello = AskodoxVoiceKind('hello', 'Morning hello', 'ఉదయం నమస్తే',
    '"Hello! ASKODOX will tell you about today\'s payments." -- before the day\'s first payment',
    '"నమస్తే! ఈరోజు మీ పేమెంట్స్ ASKODOX చెప్తుంది." — రోజు మొదటి పేమెంట్ ముందు');
const _night = AskodoxVoiceKind('night', 'Night ASKODOX count', 'రాత్రి ASKODOX లెక్క',
    '"ASKODOX count: 45 payments came today, 12400 rupees in total." -- at 9 pm, only on a day with payments',
    '"ASKODOX లెక్క: ఈరోజు 45 పేమెంట్స్ వచ్చాయి, మొత్తం 12400 రూపాయలు." — రాత్రి 9కి, పేమెంట్ వచ్చిన రోజే');
const _customer = AskodoxVoiceKind('customer', 'ASKODOX line for customers', 'కస్టమర్లకి ASKODOX మాట',
    '"The app that tells you money came is ASKODOX. Free for you too." -- at most once an hour',
    '"డబ్బు వచ్చిందని చెప్పే ఈ యాప్ పేరు ASKODOX. మీకు కూడా ఫ్రీ." — గంటకు ఒకసారి మాత్రమే');

/// The ASKODOX lines, the same on my phone and on a shop counter.
const askodoxBrandVoiceKinds = [_tune, _hello, _night, _customer];

/// On / off for each kind: a saved choice wins; otherwise everything is on except "out", which follows the older
/// "say money sent" switch. The fake warning is always on (same rule as the phone's native `voiceOn`).
Map<String, bool> askodoxVoiceKindsWithDefaults(Map<String, bool> saved, List<AskodoxVoiceKind> kinds, {bool announceDebits = false}) => {
      for (final k in kinds) k.id: k.locked ? true : (saved[k.id] ?? (k.id == 'out' ? announceDebits : true)),
    };

/// The Payment voice folder: what this phone says out loud, one line per kind (✓ on / − off), the words it says and ▶ to
/// hear them. [businessId] null = the person's own phone (Buyer side); a shop id = that shop's counter sound.
Future<void> askodoxOpenPaymentVoice(BuildContext context, {String? businessId}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AskodoxPaymentVoiceSheet(businessId: businessId),
    );

class AskodoxPaymentVoiceSheet extends ConsumerStatefulWidget {
  const AskodoxPaymentVoiceSheet({super.key, this.businessId, this.inSheet = true, this.embedded = false, this.onSaved});
  final String? businessId;

  /// False when shown as its own page (`/payment-voice`, e.g. from a Home chat shortcut).
  final bool inSheet;

  /// Only the lines, inside another page (My phone payments, owner 2026-12-22: one page, not three).
  final bool embedded;

  /// Told after a choice was kept, so the page around it reads its own copy again.
  final VoidCallback? onSaved;

  @override
  ConsumerState<AskodoxPaymentVoiceSheet> createState() => _AskodoxPaymentVoiceSheetState();
}

class _AskodoxPaymentVoiceSheetState extends ConsumerState<AskodoxPaymentVoiceSheet> {
  bool get _personal => widget.businessId == null;
  List<AskodoxVoiceKind> get _kinds => _personal ? askodoxPersonalVoiceKinds : askodoxShopVoiceKinds;

  List<AskodoxVoiceKind> get _primaryKinds =>
      _kinds.length <= 4 ? _kinds : [for (final k in _kinds) if (askodoxPrimaryVoiceIds.contains(k.id)) k];
  List<AskodoxVoiceKind> get _moreKinds => [for (final k in _kinds) if (!_primaryKinds.contains(k)) k];

  /// Money kinds + the ASKODOX lines: one on / off map, saved together.
  List<AskodoxVoiceKind> get _allKinds => [..._kinds, ...askodoxBrandVoiceKinds];
  Map<String, bool>? _on;
  AskodoxMyPhoneAlerts? _mine;
  String? _playing;

  /// Pilot finding 2026-11-26: the phone could not read / keep the choice -> say so, never show defaults as saved.
  bool _loadFailed = false;

  /// Owner 2026-12-11: how soft the voice is on a call (this phone); null = not on a phone / older build.
  int? _callLevel;

  /// "More" (the less used kinds + the ASKODOX lines) is folded until asked for: four lines first, not fifteen.
  bool _showMore = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    var saved = <String, bool>{};
    var failed = false;
    try {
      final read = await bridge.readVoiceKinds(personal: _personal);
      if (read == null) {
        failed = true;
      } else {
        saved = read;
      }
    } catch (_) {
      failed = true;
    }
    int? callLevel;
    try {
      callLevel = await bridge.callLevel();
    } catch (_) {}
    AskodoxMyPhoneAlerts? mine;
    if (_personal) {
      try {
        mine = await AskodoxMyPhoneAlerts.load();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _mine = mine;
      _callLevel = callLevel;
      _loadFailed = failed;
      _on = askodoxVoiceKindsWithDefaults(saved, _allKinds, announceDebits: mine?.announceDebits ?? false);
    });
  }

  Future<void> _toggle(AskodoxVoiceKind kind) async {
    final on = _on;
    if (on == null || kind.locked) return;
    final next = {...on, kind.id: !(on[kind.id] ?? true)};
    setState(() => _on = next);
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    var kept = false;
    try {
      kept = await bridge.saveVoiceKinds({for (final e in next.entries) if (e.key != 'fake') e.key: e.value}, personal: _personal);
    } catch (_) {}
    if (!kept) {
      // Not kept by the phone: put the switch back and say so (it used to stay changed while the phone kept the old choice).
      if (!mounted) return;
      setState(() => _on = on);
      final te = Localizations.localeOf(context).languageCode == 'te';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        key: const Key('askodoxVoiceSaveFailed'),
        content: Text(askodoxWords(te, 'సేవ్ కాలేదు, మళ్ళీ ప్రయత్నించండి', 'Not saved - please try again')),
      ));
      return;
    }
    // "Money sent" is also the older switch on My phone payments: keep both the same.
    if (kind.id == 'out' && _mine != null) {
      // Read again first: the page around this list may have added apps or switched things on since it opened.
      final mine = _mine = await AskodoxMyPhoneAlerts.load();
      mine.announceDebits = next['out'] ?? false;
      await mine.save();
      try {
        final base = ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '';
        final session = ref.read(authSessionProvider);
        final token = session.user == null ? '' : (session.tokenPlaceholder ?? '');
        await bridge.configurePersonal(mine.nativeConfig(baseUrl: base, token: token));
      } catch (_) {}
    }
    if (mounted) widget.onSaved?.call();
  }

  Future<void> _play(AskodoxVoiceKind kind, String language) async {
    setState(() => _playing = kind.id);
    try {
      await ref.read(askodoxPaymentAlertsBridgeProvider).speakKind(kind.id, personal: _personal, language: language);
    } catch (_) {}
    if (mounted) setState(() => _playing = null);
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final language = _mine?.language ?? Localizations.localeOf(context).languageCode;
    final on = _on;
    if (widget.embedded) {
      if (on == null) return const Padding(padding: EdgeInsets.all(20), child: AskodoxPageLoading());
      return Column(key: const Key('askodoxPaymentVoiceLines'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loadFailed)
          Text(askodoxWords(te, 'ఫోన్‌లో సేవ్ చేసినది చదవలేకపోయాను. ఇక్కడ చూపేవి మామూలు సెట్టింగ్స్ మాత్రమే.',
              "Couldn't read what this phone saved. These are the usual settings only."), key: const Key('askodoxVoiceLoadFailed')),
        for (final k in _primaryKinds) _line(k, on[k.id] ?? true, te, language),
        if (_showMore) for (final k in [..._moreKinds, ...askodoxBrandVoiceKinds]) _line(k, on[k.id] ?? true, te, language),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('askodoxVoiceMoreKinds'),
            onPressed: () => setState(() => _showMore = !_showMore),
            icon: Icon(_showMore ? Icons.expand_less_rounded : Icons.expand_more_rounded),
            label: Text(_showMore
                ? askodoxWords(te, 'తక్కువ చూపు', 'Show less')
                : '${askodoxWords(te, 'ఇంకా', 'More')} (${_moreKinds.length + askodoxBrandVoiceKinds.length})'),
          ),
        ),
        if (_callLevel != null) ...[
          Text(askodoxWords(te, 'కాల్‌లో ఉన్నప్పుడు సౌండ్', 'Sound while on a call'),
              style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          const SizedBox(height: 6),
          _callChips(te),
        ],
      ]);
    }
    final count = on == null ? 0 : _kinds.where((k) => on[k.id] ?? true).length;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .86),
        child: ListView(
          key: const Key('askodoxPaymentVoiceSheet'),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFF297F74)), borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.volume_up_rounded, color: AskodoxLook.sheet),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(askodoxWords(te, 'పేమెంట్ వాయిస్', 'Payment voice'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                  Text(
                      on == null
                          ? (askodoxWords(te, 'చదువుతోంది…', 'Loading…'))
                          : te
                              ? '${_kinds.length} లో $count ఆన్ · ${_personal ? 'నా ఫోన్' : 'షాప్ కౌంటర్'}'
                              : askodoxFill('{0} of {1} on · {2}', [count, _kinds.length, _personal ? askodoxWordsFor('my phone') : askodoxWordsFor('shop counter')]),
                      style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            Text(
                askodoxWords(te, 'ఏది వచ్చినప్పుడు ఫోన్ చెప్పాలో నొక్కి ఆన్ / ఆఫ్ చేయండి. ▶ నొక్కితే ఎలా చెబుతుందో వినిపిస్తుంది. ఫేక్ మెసేజ్ హెచ్చరిక ఎప్పుడూ ఆన్.', 'Tap a line to switch it on / off. ▶ plays the words. The fake-message warning is always on.'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
            const SizedBox(height: 10),
            if (_loadFailed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    askodoxWords(te, 'ఫోన్‌లో సేవ్ చేసినది చదవలేకపోయాను. ఇక్కడ చూపేవి మామూలు సెట్టింగ్స్ మాత్రమే.', "Couldn't read what this phone saved. These are the usual settings only."),
                    key: const Key('askodoxVoiceLoadFailed'),
                    style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFFC15315)), fontWeight: FontWeight.w700)),
              ),
            if (on == null)
              const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading())
            else ...[
              for (final k in _primaryKinds) _row(k, on[k.id] ?? true, te, language),
              if (_callLevel != null) _callCard(te),
              if (_moreKinds.isNotEmpty || askodoxBrandVoiceKinds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextButton.icon(
                    key: const Key('askodoxVoiceMoreKinds'),
                    onPressed: () => setState(() => _showMore = !_showMore),
                    icon: Icon(_showMore ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                    label: Text(_showMore
                        ? (askodoxWords(te, 'తక్కువ చూపు', 'Show less'))
                        : (te ? 'ఇంకా (${_moreKinds.length + askodoxBrandVoiceKinds.length})' : askodoxFill('More ({0})', [_moreKinds.length + askodoxBrandVoiceKinds.length]))),
                  ),
                ),
              if (_showMore) ...[
                for (final k in _moreKinds) _row(k, on[k.id] ?? true, te, language),
                const SizedBox(height: 6),
                Text(askodoxWords(te, 'ASKODOX మాటలు', 'ASKODOX lines'),
                    key: const Key('askodoxPaymentVoiceBrand'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(
                    askodoxWords(te, 'అన్నీ ఆన్. పేమెంట్ రాని రోజు ఏ మాటా రాదు. ఏదైనా వద్దంటే నొక్కి ఆఫ్ చేయండి.', 'All are on. If a day has no payment, nothing is said. Tap one to switch it off.'),
                    style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                const SizedBox(height: 8),
                for (final k in askodoxBrandVoiceKinds) _row(k, on[k.id] ?? true, te, language),
              ],
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('askodoxPaymentVoiceMore'),
              onPressed: () {
                if (widget.inSheet) Navigator.of(context).pop();
                final id = widget.businessId;
                context.push(id == null ? '/me/payments/phone?open=voice' : askodoxBizRoute(id, 'money.sound'));
              },
              icon: const Icon(Icons.tune_rounded),
              label: Text(_personal
                  ? (askodoxWords(te, 'భాష, పేరు, ఖాతా పేరు చెప్పాలా', 'Language, say names, account names'))
                  : (askodoxWords(te, 'సిబ్బంది ఫోన్లు, ఎవరికి ఏ సౌండ్', 'Staff phones, who hears what'))),
            ),
          ],
        ),
      ),
    );
  }

  /// Owner 2026-12-11 ("on a call the payment sound blasts in the ear"): on a SIM / WhatsApp call the voice still
  /// comes, but softly. Already on (soft) by default; the person only picks how soft, if they want.
  static const _callLevels = <(int, String, String)>[
    (10, 'చాలా మెల్లగా', 'Very soft'),
    (25, 'మెల్లగా', 'Soft'),
    (50, 'కొంచెం గట్టిగా', 'A bit louder'),
  ];

  Future<void> _setCallLevel(int pct) async {
    final before = _callLevel;
    setState(() => _callLevel = pct);
    final kept = await ref.read(askodoxPaymentAlertsBridgeProvider).setCallLevel(pct);
    if (!mounted || kept == pct) return;
    setState(() => _callLevel = before);
    final te = Localizations.localeOf(context).languageCode == 'te';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      key: const Key('askodoxCallLevelSaveFailed'),
      content: Text(askodoxWords(te, 'సేవ్ కాలేదు, మళ్ళీ ప్రయత్నించండి', 'Not saved - please try again')),
    ));
  }

  /// One thin line: name, hear it, on / off. The fake warning has no switch (always on).
  Widget _line(AskodoxVoiceKind k, bool active, bool te, String language) => SizedBox(
        height: 52,
        child: Row(children: [
          Expanded(
              child: Text(k.label(te),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: AskodoxLook.text))),
          IconButton(
            key: ValueKey('askodoxVoiceKindPlay-${k.id}'),
            tooltip: askodoxWords(te, 'వినండి', 'Listen'),
            onPressed: _playing == null ? () => _play(k, language) : null,
            icon: _playing == k.id
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.play_circle_fill_rounded, color: AskodoxLook.accentText),
          ),
          if (k.locked)
            SizedBox(
                width: 60,
                child: Text(askodoxWords(te, 'ఎప్పుడూ ఆన్', 'Always on'),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AskodoxLook.muted)))
          else
            Switch(key: ValueKey('askodoxVoiceKindDot-${k.id}-${active ? 'on' : 'off'}'), value: active, onChanged: (_) => _toggle(k)),
        ]),
      );

  Widget _callChips(bool te) => Wrap(spacing: 6, runSpacing: 4, children: [
        for (final (pct, teLabel, enLabel) in _callLevels)
          ChoiceChip(
            key: ValueKey('askodoxCallLevel-$pct'),
            label: Text(te ? teLabel : askodoxInWords(enLabel)),
            selected: (_callLevel ?? 25) == pct,
            onSelected: (_) => _setCallLevel(pct),
          ),
      ]);

  Widget _callCard(bool te) {
    return Card(
      key: const Key('askodoxPaymentVoiceCallLevel'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.phone_in_talk_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(askodoxWords(te, 'కాల్‌లో ఉన్నప్పుడు', 'While on a call'),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5)),
            ),
          ]),
          const SizedBox(height: 4),
          Text(
              askodoxWords(te, 'ఫోన్ లేదా WhatsApp కాల్‌లో ఉన్నప్పుడు పేమెంట్ వాయిస్ వస్తుంది, కానీ మెల్లగా — చెవికి ఇబ్బంది లేకుండా. కాల్ అయిపోగానే మామూలుగా.', 'On a phone or WhatsApp call the payment voice still comes, but softly. Back to normal after the call.'),
              style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 6),
          _callChips(te),
        ]),
      ),
    );
  }

  Widget _row(AskodoxVoiceKind k, bool active, bool te, String language) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: active ? AskodoxLook.adapt(const Color(0xFFE2EFEB)) : AskodoxLook.adapt(const Color(0xFFFFF6E8)),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: ValueKey('askodoxVoiceKind-${k.id}'),
            borderRadius: BorderRadius.circular(14),
            onTap: k.locked ? null : () => _toggle(k),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Row(children: [
                Semantics(
                  toggled: active,
                  label: k.label(te),
                  child: Switch(
                    key: ValueKey('askodoxVoiceKindDot-${k.id}-${active ? 'on' : 'off'}'),
                    value: active,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    activeThumbColor: AskodoxLook.sheet,
                    activeTrackColor: k.locked ? AskodoxLook.adapt(const Color(0xFFC15315)) : AskodoxLook.adapt(const Color(0xFF2B8244)),
                    inactiveThumbColor: AskodoxLook.sheet,
                    inactiveTrackColor: AskodoxLook.adapt(const Color(0xFF7B5E42)),
                    onChanged: k.locked ? null : (_) => _toggle(k),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(k.label(te), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                    if (k.locked)
                      Text(askodoxWords(te, 'ఎప్పుడూ ఆన్ (మార్చలేరు)', 'Always on (cannot be changed)'),
                          key: ValueKey('askodoxVoiceKindLocked-${k.id}'),
                          style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFFC15315)), fontWeight: FontWeight.w800)),
                    Text(k.sample(te),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: active ? AskodoxLook.adapt(const Color(0xFF2B8267)) : AskodoxLook.adapt(const Color(0xFF5F4933)))),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(active ? (askodoxWords(te, 'ఆన్', 'ON')) : (askodoxWords(te, 'ఆఫ్', 'OFF')),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: active ? AskodoxLook.adapt(const Color(0xFF2B8244)) : AskodoxLook.adapt(const Color(0xFF5F4933)))),
                IconButton(
                  key: ValueKey('askodoxVoiceKindPlay-${k.id}'),
                  tooltip: askodoxWords(te, 'వినండి', 'Listen'),
                  onPressed: _playing == null ? () => _play(k, language) : null,
                  icon: _playing == k.id
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(Icons.play_circle_fill_rounded, color: AskodoxLook.adapt(const Color(0xFF297F74))),
                ),
              ]),
            ),
          ),
        ),
      );
}
