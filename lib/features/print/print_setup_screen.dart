import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/qr_poster.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart';
import '../steps/presentation/step_kit.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// The print QR poster text (design 15.10): what the customer does, in plain words.
const askodoxPrintPosterLabel = '📄 ప్రింట్ కోసం స్కాన్ చేయండి · Scan to print';
const askodoxPrintPosterTe = 'కెమెరా / Google Lens తో స్కాన్ చేయండి';
const askodoxPrintPosterEn = 'Scan with the camera / Google Lens';

/// The QR a print customer scans: the shop link's print page (opens the app when it is installed).
String askodoxPrintPosterUrl(String slug) => 'https://askodox.com/s/$slug/print';

/// "ప్రింట్ ఆర్డర్లు / Print orders" setup `/pos/:id/print` (owner / manager, design 15.10), 3 steps:
/// 1 rates (say / type -> preview -> yes / no / stop; GST % once when registered), 2 the QR stand (the owner's UPI,
/// the shop link, the payment voice), 3 the computer (code -> which computer -> yes). Auto print stays OFF: it waits
/// for the payment company's own confirmation (owner 2026-12-14).
class AskodoxPrintSetupScreen extends ConsumerStatefulWidget {
  const AskodoxPrintSetupScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPrintSetupScreen> createState() => _PrintSetupState();
}

class _PrintSetupState extends ConsumerState<AskodoxPrintSetupScreen> {
  int _step = 1;
  AskodoxJson? _biz;
  AskodoxJson? _rates;
  Object? _error;
  bool _busy = false;
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  AskodoxJson? _preview;
  int? _gstBp;
  bool _withGst = true;
  int _todayCount = 0;
  int _todayPaise = 0;
  // step 2
  AskodoxJson? _link;
  String _voice = '';
  // step 3
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  AskodoxJson? _pc;
  List<AskodoxJson> _devices = const [];

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _id => widget.businessId;
  bool get _owner => '${_biz?['my_role'] ?? ''}' == 'owner';
  bool get _reports => _biz?['permissions'] is List && (_biz!['permissions'] as List).contains('reports');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    _code.dispose();
    _textFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final biz = await _repo.business(_id);
      final rates = await _repo.printRates(_id);
      if (!mounted) return;
      setState(() {
        _biz = biz;
        _rates = rates;
        _error = null;
      });
      unawaited(_today());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Today's print orders on this shop (₹ only for people who may see reports).
  Future<void> _today() async {
    try {
      final now = DateTime.now();
      var count = 0;
      var paise = 0;
      for (final lane in const ['active', 'done']) {
        for (final o in askodoxPosList((await _repo.deskOrders(_id, lane: lane))['orders'])) {
          if (o['print'] is! Map) continue;
          final at = DateTime.tryParse('${o['placed_at'] ?? ''}')?.toLocal();
          if (at == null || at.year != now.year || at.month != now.month || at.day != now.day) continue;
          count++;
          paise += askodoxPosInt(askodoxPosMap(o['print'])['total_paise']);
        }
      }
      if (mounted) {
        setState(() {
          _todayCount = count;
          _todayPaise = paise;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadStep2() async {
    try {
      final link = await _repo.shopLink(_id);
      if (mounted) setState(() => _link = link);
    } catch (_) {}
    try {
      final phones = askodoxPosList((await _repo.paymentAlertPhones(_id))['phones']);
      if (mounted) setState(() => _voice = phones.any((p) => p['state'] == 'working') ? 'on' : 'off');
    } catch (_) {
      if (mounted) setState(() => _voice = 'off');
    }
  }

  Future<void> _loadDevices() async {
    try {
      final d = await _repo.printDevices(_id);
      if (mounted) setState(() => _devices = askodoxPosList(d['devices']));
    } catch (_) {}
  }

  Future<void> _go(int step) async {
    setState(() => _step = step);
    if (step == 2) await _loadStep2();
    if (step == 3) await _loadDevices();
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    final te = _te;
    setState(() => _busy = true);
    try {
      await action();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ step 1: rates
  Future<void> _showPreview([String? said]) async {
    if (said != null && said.trim().isNotEmpty) _text.text = said.trim();
    final text = _text.text.trim();
    if (text.isEmpty) {
      askodoxPosSnack(context, askodoxWords(_te, 'రేట్లు చెప్పండి లేదా రాయండి. ఉదా: B&W 2, కలర్ 10', 'Say or type the rates. e.g. B&W 2, colour 10'));
      return;
    }
    await _guard(() async {
      final p = await _repo.printRatesPreview(_id, text);
      if (!mounted) return;
      setState(() {
        _preview = p;
        _withGst = p['with_gst'] == true || p['gst_needed'] != true;
      });
    });
  }

  /// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). సరిచెయ్యి = back to the rates words, kept, cursor in
  /// the box; కాదు = close and clear (what the old stop did).
  Future<void> _answer(String answer) async {
    final p = _preview;
    if (p == null) return;
    if (answer != 'yes') {
      setState(() => _preview = null);
      if (answer == 'no') _text.clear();
      if (answer == 'edit') _textFocus.requestFocus();
      return;
    }
    if (p['gst_needed'] == true && _gstBp == null) {
      askodoxPosSnack(context, askodoxWords(_te, 'ప్రింట్ మీద GST % ఎంచుకోండి (ఒక్కసారే).', 'Pick the GST % on prints (once).'));
      return;
    }
    await _guard(() async {
      final rows = [
        for (final r in askodoxPosList(p['rows']))
          {'colour': r['colour'], 'sides': r['sides'], 'size': r['size'], 'price_paise': r['price_paise']},
      ];
      await _repo.printRatesSave(_id, rows, answer: 'yes', gstBp: p['gst_needed'] == true ? _gstBp : null, withGst: _withGst);
      final rates = await _repo.printRates(_id);
      if (!mounted) return;
      setState(() {
        _rates = rates;
        _preview = null;
        _text.clear();
      });
      askodoxPosSnack(context, askodoxWords(_te, 'రేట్లు సేవ్ అయ్యాయి ✓', 'Rates saved ✓'));
    });
  }

  String _specWords(String colour, int sides, String size, bool te) =>
      '${colour == 'colour' ? (te ? 'కలర్' : 'colour') : 'B&W'} $size${sides == 2 ? (askodoxWords(te, ' రెండు వైపులా', ' both sides')) : ''}';

  Widget _ratesStep(bool te) {
    final saved = askodoxPosList(_rates?['rates']);
    final tips = askodoxPosMap(_rates?['suggestions']);
    final p = _preview;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      _todayLine(te),
      for (final r in saved)
        AskodoxStepPersonRow(
          key: Key('askodoxPrintSetupRate-${r['colour']}-${r['sides']}-${r['size']}'),
          name: '${te ? r['name_te'] : askodoxInWords(r['name'])}',
          sub: askodoxWords(te, 'ఒక పేజీ', 'one page'),
          amount: askodoxPaise(askodoxPosInt(r['price_paise'])),
          amountColor: askodoxStepInk,
          onTap: () {},
        ),
      if (tips.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(askodoxWords(te, 'అంచనా రేట్లు (తాకితే బాక్సులో పడుతుంది)', 'Estimated rates (tap to put it in the box)'),
            style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final e in tips.entries)
            ActionChip(
              key: Key('askodoxPrintSetupTip-${e.key}'),
              label: Text('${_tipWords(e.key, te)} · ${askodoxPaise(askodoxPosInt(e.value))}'),
              onPressed: () {
                final parts = e.key.split(':');
                final words = '${_specWords(parts[0], int.tryParse(parts[1]) ?? 1, parts[2], false)} '
                    '${(askodoxPosInt(e.value) / 100).toStringAsFixed(askodoxPosInt(e.value) % 100 == 0 ? 0 : 2)}';
                setState(() => _text.text = _text.text.trim().isEmpty ? words : '${_text.text.trim()}, $words');
              },
            ),
        ]),
      ],
      const SizedBox(height: 10),
      TextField(
        key: const Key('askodoxPrintSetupRatesText'),
        controller: _text,
        focusNode: _textFocus,
        minLines: 1,
        maxLines: 3,
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          labelText: askodoxWords(te, 'రేట్లు చెప్పండి / రాయండి', 'Say or type the rates'),
          hintText: askodoxWords(te, 'ఉదా: B&W 2, కలర్ 10, రెండు వైపులా 3', 'e.g. B&W 2, colour 10, both sides 3'),
        ),
      ),
      if (p != null) ...[
        const SizedBox(height: 12),
        Container(
          key: const Key('askodoxPrintSetupPreview'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: askodoxStepGreen, width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final r in askodoxPosList(p['rows']))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(child: Text('${te ? r['name_te'] : askodoxInWords(r['name'])}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text(askodoxPaise(askodoxPosInt(r['price_paise'])), style: const TextStyle(fontWeight: FontWeight.w900)),
                ]),
              ),
            for (final u in (p['unparsed'] is List ? p['unparsed'] as List : const []))
              Text('${askodoxWords(te, 'అర్థం కాలేదు', 'Not understood')}: $u', style: TextStyle(color: askodoxStepBad)),
            if (p['gst_needed'] == true) ...[
              const SizedBox(height: 8),
              Text(askodoxWords(te, 'మీ షాప్‌కి GST ఉంది. ప్రింట్ మీద GST % ఎంత?', 'Your shop has GST. GST % on prints?'),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              Wrap(spacing: 8, children: [
                for (final bp in const [0, 500, 1200, 1800])
                  ChoiceChip(
                    key: Key('askodoxPrintSetupGst-$bp'),
                    label: Text('${bp ~/ 100}%'),
                    selected: _gstBp == bp,
                    onSelected: (_) => setState(() => _gstBp = bp),
                  ),
              ]),
              SwitchListTile(
                key: const Key('askodoxPrintSetupWithGst'),
                contentPadding: EdgeInsets.zero,
                value: _withGst,
                onChanged: (v) => setState(() => _withGst = v),
                title: Text(askodoxWords(te, 'ఈ రేట్లలో GST కలిసే ఉంది', 'These rates include GST')),
              ),
            ],
            const SizedBox(height: 6),
            Text(askodoxWords(te, 'సేవ్ చేయనా?', 'Save these?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxPrintSetupRates',
              busy: _busy,
              onYes: askodoxPosList(p['rows']).isEmpty ? null : () => unawaited(_answer('yes')),
              onEdit: () => unawaited(_answer('edit')),
              onNo: () => unawaited(_answer('no')),
            ),
          ]),
        ),
      ],
      if (saved.isNotEmpty && p == null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton(
            key: const Key('askodoxPrintSetupToQr'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: () => unawaited(_go(2)),
            child: Text(askodoxWords(te, 'తర్వాత · QR స్టాండ్', 'Next · QR stand')),
          ),
        ),
    ]);
  }

  String _tipWords(String key, bool te) {
    final parts = key.split(':');
    if (parts.length != 3) return key;
    return _specWords(parts[0], int.tryParse(parts[1]) ?? 1, parts[2], te);
  }

  Widget _todayLine(bool te) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          te
              ? 'ఈ రోజు ప్రింట్ ఆర్డర్లు: $_todayCount${_reports ? ' · ${askodoxPaise(_todayPaise)}' : ''}'
              : askodoxFill('Print orders today: {0}{1}', [_todayCount, _reports ? ' · ${askodoxPaise(_todayPaise)}' : '']),
          key: const Key('askodoxPrintSetupToday'),
          style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInfo),
        ),
      );

  // ------------------------------------------------------------------ step 2: QR stand
  Future<void> _makeLink() async {
    final slug = '${_link?['suggested_slug'] ?? ''}';
    if (slug.isEmpty) {
      context.push('/pos/$_id/link');
      return;
    }
    await _guard(() async {
      final out = await _repo.saveShopLink(_id, {'slug': slug});
      if (mounted) setState(() => _link = out);
    });
  }

  Widget _qrStep(bool te) {
    final ready = _rates?['ready'] == true;
    final hasRates = askodoxPosList(_rates?['rates']).isNotEmpty;
    final link = _link?['link'] is Map ? askodoxPosMap(_link!['link']) : null;
    final slug = '${link?['slug'] ?? ''}';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      _todayLine(te),
      if (!hasRates)
        AskodoxStepPill(askodoxWords(te, 'ముందు రేట్లు పెట్టండి (స్టెప్ 1)', 'First set the rates (step 1)'), kind: 'warn'),
      if (hasRates && !ready)
        AskodoxStepPersonRow(
          key: const Key('askodoxPrintSetupUpi'),
          name: askodoxWords(te, 'ఓనర్ UPI జోడించండి', 'Add the owner\'s UPI'),
          sub: askodoxWords(te, 'కస్టమర్ డబ్బు నేరుగా ఓనర్ UPI కి వెళ్తుంది', 'Customers pay straight to the owner\'s UPI'),
          amount: '›',
          onTap: () => context.push('/me/payment-methods'),
        ),
      if (_link != null && link == null)
        _owner
            ? Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                    color: AskodoxLook.sheet,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: askodoxStepLine, width: 1.5)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(
                      te
                          ? 'QR కోసం షాప్ లింక్ కావాలి: askodox.com/s/${_link?['suggested_slug'] ?? ''} పెట్టనా?'
                          : askodoxFill('The QR needs a shop link. Shall I make askodox.com/s/{0}?', [_link?['suggested_slug'] ?? '']),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  AskodoxYesNoStop(
                    keyPrefix: 'askodoxPrintSetupLink',
                    busy: _busy,
                    onYes: () => unawaited(_makeLink()),
                    // సరిచెయ్యి: pick another link name on the shop-link page; కాదు: back to step 1.
                    onEdit: () => context.push('/pos/$_id/link'),
                    onNo: () => unawaited(_go(1)),
                  ),
                ]),
              )
            : AskodoxStepPill(askodoxWords(te, 'షాప్ లింక్ ఓనర్ పెట్టాలి', 'The owner makes the shop link'), kind: 'warn'),
      if (slug.isNotEmpty)
        Center(
          child: AskodoxQrPoster(
            key: const Key('askodoxPrintSetupPoster'),
            data: askodoxPrintPosterUrl(slug),
            te: te,
            title: '${_biz?['name'] ?? ''}',
            label: askodoxPrintPosterLabel,
            instructionTe: askodoxPrintPosterTe,
            instructionEn: askodoxPrintPosterEn,
            fileName: 'askodox-print-qr',
          ),
        ),
      const SizedBox(height: 10),
      if (_voice == 'off')
        AskodoxStepPersonRow(
          key: const Key('askodoxPrintSetupVoice'),
          name: askodoxWords(te, 'పేమెంట్ వాయిస్ ఆన్ చేస్తే డబ్బు రాగానే ప్రింట్‌కి వస్తుంది', 'Turn on payment voice: paid orders come ready to print'),
          sub: askodoxWords(te, 'ఒక్క నొక్కుతో ప్రింట్ · ఆటోగా కాదు', 'One tap to print · never by itself'),
          amount: '›',
          onTap: () => context.push('/pos/$_id/payment-alerts'),
        )
      else if (_voice == 'on')
        AskodoxStepPill(askodoxWords(te, 'పేమెంట్ వాయిస్ ఆన్ ✓', 'Payment voice on ✓'), kind: 'good'),
    ]);
  }

  // ------------------------------------------------------------------ step 3: the computer
  Future<void> _findPc() async {
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      askodoxPosSnack(context, askodoxWords(_te, 'కంప్యూటర్‌లో కనిపించే 6 అంకెలు రాయండి', 'Type the 6 digits shown on the computer'));
      return;
    }
    await _guard(() async {
      final p = await _repo.printDevicePreview(_id, code);
      if (mounted) setState(() => _pc = p);
    });
  }

  /// సరిచెయ్యి = the code stays in the box to correct; కాదు = close and clear (the old stop).
  Future<void> _pcAnswer(String answer) async {
    if (answer != 'yes') {
      setState(() {
        _pc = null;
        if (answer == 'no') _code.clear();
      });
      if (answer == 'edit') _codeFocus.requestFocus();
      return;
    }
    await _guard(() async {
      final out = await _repo.printDevicePair(_id, _code.text.replaceAll(RegExp(r'\D'), ''));
      if (!mounted) return;
      askodoxPosSnack(context, '${out['line'] ?? ''}');
      setState(() {
        _pc = null;
        _code.clear();
      });
      await _loadDevices();
    });
  }

  Future<void> _remove(AskodoxJson d) async {
    final te = _te;
    final sure = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxPrintSetupRemove',
        text: te ? 'ఈ కంప్యూటర్ తీసేయాలా? (${d['name'] ?? d['browser']})' : askodoxFill('Remove this computer? ({0})', [d['name'] ?? d['browser']]));
    if (sure == 'edit' && mounted) {
      // సరిచెయ్యి: put another computer in its place -- the cursor goes to the 6-digit code box.
      _codeFocus.requestFocus();
      askodoxPosSnack(context, askodoxWords(te, 'వేరే కంప్యూటర్ 6 అంకెలు ఇక్కడ రాయండి.', 'Type the other computer\'s 6 digits here.'));
      return;
    }
    if (sure != 'yes' || !mounted) return;
    await _guard(() async {
      await _repo.printDeviceRemove(_id, '${d['id']}');
      await _loadDevices();
    });
  }

  Widget _pcStep(bool te) {
    final pc = _pc;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      _todayLine(te),
      Text(
          askodoxWords(te, 'షాప్ కంప్యూటర్‌లో Chrome లో askodox.com/print తెరవండి. అక్కడ కనిపించే 6 అంకెలు ఇక్కడ రాయండి.', 'On the shop computer open askodox.com/print in Chrome. Type the 6 digits it shows here.'),
          style: TextStyle(fontSize: 15, color: askodoxStepInk)),
      const SizedBox(height: 10),
      TextField(
        key: const Key('askodoxPrintSetupCode'),
        controller: _code,
        focusNode: _codeFocus,
        keyboardType: TextInputType.number,
        maxLength: 7,
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, '6 అంకెల కోడ్', '6-digit code')),
      ),
      if (pc != null)
        Container(
          key: const Key('askodoxPrintSetupPc'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: askodoxStepGreen, width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                '${pc['browser'] ?? ''} · ${pc['os'] ?? ''} · '
                '${te ? '${askodoxPosInt(pc['seconds_ago'])} సెకన్ల క్రితం' : askodoxFill('{0} sec ago', [askodoxPosInt(pc['seconds_ago'])])}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            Text(askodoxWords(te, 'ఇదేనా మీ కంప్యూటర్?', 'Is this your computer?'), style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 8),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxPrintSetupPc',
              busy: _busy,
              onYes: () => unawaited(_pcAnswer('yes')),
              onEdit: () => unawaited(_pcAnswer('edit')),
              onNo: () => unawaited(_pcAnswer('no')),
            ),
          ]),
        ),
      const SizedBox(height: 12),
      for (final d in _devices)
        AskodoxStepPersonRow(
          key: Key('askodoxPrintSetupDeviceRow-${d['id']}'),
          name: '${'${d['name'] ?? ''}'.isEmpty ? '${d['browser']} · ${d['os']}' : d['name']}',
          sub: d['state'] == 'asked'
              ? (askodoxWords(te, 'కంప్యూటర్‌లో "అవును" నొక్కాలి', 'Press "Yes" on the computer'))
              : (te ? '${askodoxPosInt(d['prints'])} ప్రింట్లు' : askodoxFill('{0} prints', [askodoxPosInt(d['prints'])])),
          amount: '',
          onTap: () {},
          action: TextButton(
            key: Key('askodoxPrintSetupDeviceRemove-${d['id']}'),
            onPressed: () => unawaited(_remove(d)),
            child: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
          ),
        ),
      const SizedBox(height: 8),
      Text(
          askodoxWords(te, 'ఆటో ప్రింట్: పేమెంట్ కంపెనీ నిర్ధారించిన డబ్బుకే వస్తుంది — త్వరలో. ఇప్పుడు ప్రతి ప్రింట్‌కి మీరే ఒక్కసారి నొక్కాలి.', 'Auto print needs the payment company\'s own confirmation -- coming later. For now each print is one tap.'),
          key: const Key('askodoxPrintSetupAutoLater'),
          style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'ప్రింట్ ఆర్డర్లు', 'Print orders');
    final more = [
      AskodoxStepMore('askodoxPrintSetupLiveOrders', askodoxWords(te, 'వచ్చిన ఆర్డర్లు', 'Live orders'), Icons.receipt_long_rounded,
          () => context.push('/desk/$_id')),
    ];
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    if (_biz == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    return switch (_step) {
      1 => AskodoxStepScaffold(
          key: const Key('askodoxPrintSetup'),
          title: title,
          sub: '${_biz?['name'] ?? ''}',
          step: 1,
          question: askodoxWords(te, 'ఒక పేజీ ఎంత?', 'How much a page?'),
          hint: askodoxWords(te, 'B&W, కలర్, రెండు వైపులా, A3 — చెప్పిన వాటికే రేటు', 'B&W, colour, both sides, A3 -- only what you say'),
          more: more,
          body: _ratesStep(te),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintSetupRates'),
            label: askodoxWords(te, 'చూపించు', 'Show'),
            busy: _busy,
            onSpoken: (said) => unawaited(_showPreview(said)),
            onPressed: _busy ? null : () => unawaited(_showPreview()),
          ),
        ),
      2 => AskodoxStepScaffold(
          key: const Key('askodoxPrintSetup'),
          title: title,
          sub: '${_biz?['name'] ?? ''}',
          step: 2,
          question: askodoxWords(te, 'QR స్టాండ్', 'The QR stand'),
          hint: askodoxWords(te, 'ప్రింట్ చేసి కౌంటర్ దగ్గర పెట్టండి', 'Print it and keep it at the counter'),
          onBack: () => setState(() => _step = 1),
          more: more,
          body: _qrStep(te),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintSetupToPc'),
            label: askodoxWords(te, 'తర్వాత · కంప్యూటర్', 'Next · computer'),
            onPressed: () => unawaited(_go(3)),
          ),
        ),
      _ => AskodoxStepScaffold(
          key: const Key('askodoxPrintSetup'),
          title: title,
          sub: '${_biz?['name'] ?? ''}',
          step: 3,
          question: askodoxWords(te, 'షాప్ కంప్యూటర్ (ఉంటే)', 'The shop computer (if any)'),
          hint: askodoxWords(te, 'లేకపోతే ఫోన్ నుంచే ప్రింట్ చేయొచ్చు', 'No computer? Print from this phone'),
          onBack: () => setState(() => _step = 2),
          more: more,
          body: _pcStep(te),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxPrintSetupDevice'),
            label: askodoxWords(te, 'కంప్యూటర్ చూపించు', 'Find the computer'),
            busy: _busy,
            onPressed: _busy ? null : () => unawaited(_findPc()),
          ),
        ),
    };
  }
}
