import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/media_picker.dart';
import '../data/pos_hardware.dart';
import '../data/pos_payment_alerts.dart';
import '../data/pos_repository.dart';
import 'pos_common.dart';
import '../../../shared/widgets/qr_poster.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// Reads the text inside a QR from a photo (camera or gallery). Injectable for tests.
abstract interface class AskodoxQrReader {
  /// The QR text; null when cancelled. Throws [AskodoxScanException] when no QR was found.
  Future<String?> read(String source);
}

class PhotoQrReader implements AskodoxQrReader {
  const PhotoQrReader(this._picker);
  final AskodoxMediaPicker _picker;

  @override
  Future<String?> read(String source) async {
    final picked = await _picker.pick(source);
    final photo = picked.where((p) => p.isImage).firstOrNull;
    if (photo == null) return null;
    final image = await askodoxDecodeForScan(photo.bytes, maxSide: 2000);
    final code = await compute(askodoxDecodeQrPixels, image);
    if (code == null) throw const AskodoxScanException('not_found');
    return code;
  }
}

final askodoxQrReaderProvider = Provider<AskodoxQrReader>((ref) => PhotoQrReader(ref.watch(askodoxMediaPickerProvider)));

/// POS -> Collect payment: an amount QR to the shop's OWN UPI; a matching payment notification flags it,
/// the cashier confirms (never automatic).
class AskodoxPosCollectScreen extends ConsumerStatefulWidget {
  const AskodoxPosCollectScreen({super.key, required this.businessId, this.pollEvery = const Duration(seconds: 4)});
  final String businessId;
  final Duration pollEvery;

  @override
  ConsumerState<AskodoxPosCollectScreen> createState() => _AskodoxPosCollectScreenState();
}

class _AskodoxPosCollectScreenState extends ConsumerState<AskodoxPosCollectScreen> {
  AskodoxJson? _settings;
  AskodoxJson? _current;
  List<AskodoxJson> _requests = const [];
  String? _error;
  bool _busy = false;
  Timer? _timer;
  final _amount = TextEditingController();
  final _label = TextEditingController();
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  String get _id => widget.businessId;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.pollEvery != Duration.zero) _timer = Timer.periodic(widget.pollEvery, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _amount.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await _repo.collectSettings(_id);
      final r = await _repo.collectRequests(_id);
      if (mounted) {
        setState(() {
          _settings = s;
          _requests = r;
          _error = null;
        });
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(askodoxPosTe(context)));
    }
  }

  Future<void> _poll() async {
    if (_busy || _current == null || _current!['status'] != 'pending') return;
    try {
      final r = await _repo.collectRequests(_id);
      if (!mounted) return;
      setState(() {
        _requests = r;
        _current = r.where((x) => x['id'] == _current!['id']).firstOrNull ?? _current;
      });
    } on AskodoxPosException {
      // offline: next tick
    }
  }

  Future<void> _create() async {
    final te = askodoxPosTe(context);
    final rupees = double.tryParse(_amount.text.trim());
    if (rupees == null || rupees <= 0) {
      askodoxPosSnack(context, te ? 'మొత్తం టైప్ చేయండి.' : 'Type the amount.');
      return;
    }
    setState(() => _busy = true);
    try {
      final req = await _repo.createCollectRequest(_id, (rupees * 100).round(), _label.text.trim());
      if (mounted) setState(() => _current = req);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(String requestId, String action, {String? status}) async {
    final te = askodoxPosTe(context);
    var checkedBank = false;
    if (action == 'confirm' && status != 'matched') {
      // No payment notification matched this amount: a tap alone must never confirm (pressed by mistake / too early).
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                key: const Key('askodoxPosCollectCheckBank'),
                title: Text(te ? 'డబ్బు నిజంగా వచ్చిందా?' : 'Did the money really arrive?'),
                content: Text(te
                    ? 'ఈ మొత్తానికి ఇంకా పేమెంట్ నోటిఫికేషన్ రాలేదు. మీ UPI / బ్యాంక్ యాప్ తెరిచి ఈ మొత్తం వచ్చినట్టు చూశాకే "అందింది" నొక్కండి.'
                    : 'No payment notification for this amount yet. Open your UPI / bank app and mark it received only after you SEE this amount.'),
                actions: [
                  TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(te ? 'ఇంకా లేదు' : 'Not yet')),
                  FilledButton(
                      key: const Key('askodoxPosCollectCheckBankYes'),
                      onPressed: () => Navigator.of(c).pop(true),
                      child: Text(te ? 'అవును, బ్యాంక్ యాప్‌లో చూశాను' : 'Yes, I saw it in my bank app')),
                ],
              ));
      if (ok != true) return;
      checkedBank = true;
    }
    try {
      final out = await _repo.decideCollectRequest(_id, requestId, action, checkedBank: checkedBank);
      if (!mounted) return;
      setState(() => _current = _current?['id'] == requestId ? out : _current);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    }
  }

  (String, String) _statusText(String status) => switch (status) {
        'matched' => ('A notification says this amount was received — check your bank app, then mark it received',
            'ఈ మొత్తం అందినట్టు నోటిఫికేషన్ వచ్చింది — బ్యాంక్ యాప్‌లో చూసి "అందింది" నొక్కండి'),
        'confirmed_checked' => ('Marked received by the shop (checked bank app — no notification matched)',
            'అందింది — షాపు బ్యాంక్ యాప్‌లో చూసి గుర్తించింది (నోటిఫికేషన్ రాలేదు)'),
        'confirmed' => ('Marked received by the shop (payment notification matched)', 'అందింది — షాపు గుర్తించింది (పేమెంట్ నోటిఫికేషన్ వచ్చింది)'),
        'cancelled' => ('Cancelled', 'రద్దు'),
        _ => ('Waiting for the customer to pay…', 'కస్టమర్ కట్టే వరకు వేచి ఉంది…'),
      };

  static String _statusKey(AskodoxJson r) =>
      r['status'] == 'confirmed' && r['confirm_basis'] == 'shop_checked' ? 'confirmed_checked' : '${r['status']}';

  Future<void> _sendToCustomer(String url, int? amountPaise) async {
    final te = askodoxPosTe(context);
    final phone = TextEditingController();
    final channel = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(te ? 'కస్టమర్‌కి పేమెంట్ లింక్ పంపండి' : 'Send the payment link to the customer'),
              content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(
                    key: const Key('askodoxPosCollectPhone'),
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                        labelText: te ? 'కస్టమర్ మొబైల్ నంబర్' : 'Customer mobile number', border: const OutlineInputBorder())),
                const SizedBox(height: 8),
                Text(
                    te
                        ? 'కస్టమర్ లింక్ నొక్కితే వాళ్ళ UPI యాప్ ఈ మొత్తంతో తెరుచుకుంటుంది. డబ్బు నేరుగా మీ UPI కి వస్తుంది.'
                        : 'When the customer taps the link, their UPI app opens with this amount. Money comes straight to your UPI.',
                    style: const TextStyle(fontSize: 12.5)),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.of(c).pop('sms'), child: const Text('SMS')),
                FilledButton(
                    key: const Key('askodoxPosCollectWhatsApp'),
                    onPressed: () => Navigator.of(c).pop('wa'),
                    child: const Text('WhatsApp')),
              ],
            ));
    final digits = phone.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (channel == null || !mounted) return;
    if (digits.length < 10) {
      askodoxPosSnack(context, te ? '10 అంకెల నంబర్ టైప్ చేయండి.' : 'Type a 10-digit number.');
      return;
    }
    final number = digits.length == 10 ? '91$digits' : digits;
    final amount = amountPaise == null ? '' : '${askodoxRupees(amountPaise)} ';
    final text = te ? '$amount కట్టడానికి ఈ లింక్ నొక్కండి: $url' : 'Tap to pay $amount by UPI: $url';
    final uri = channel == 'wa'
        ? Uri.parse('https://wa.me/$number?text=${Uri.encodeComponent(text)}')
        : Uri.parse('sms:+$number?body=${Uri.encodeComponent(text)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) askodoxPosSnack(context, te ? 'యాప్ తెరవలేదు — లింక్ కాపీ చేశాను.' : 'Could not open the app — link copied.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final s = _settings;
    final method = s == null ? null : askodoxPosMap(s['method']);
    final current = _current;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'UPI తో కట్టించుకోండి' : 'Collect by UPI')),
      body: s == null
          ? (_error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : ListView(key: const Key('askodoxPosCollect'), padding: const EdgeInsets.all(12), children: [
              Card(
                child: ListTile(
                  key: const Key('askodoxPosCollectTo'),
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(method == null || method.isEmpty
                      ? (te ? 'UPI ID ఇంకా లేదు' : 'No UPI ID yet')
                      : '${method['upi_id']}'),
                  subtitle: Text(method == null || method.isEmpty
                      ? (te ? 'యజమాని Profile → నా పేమెంట్ పద్ధతులు లో తన QR / UPI ID జోడించాలి.'
                          : 'The owner adds their QR / UPI ID in Profile → My payment methods.')
                      : (te ? 'డబ్బు నేరుగా ఈ UPI కి వెళ్తుంది. ASKODOX పట్టుకోదు.' : 'Money goes straight to this UPI. ASKODOX never holds it.')),
                  trailing: s['can_edit'] == true
                      ? PopupMenuButton<String>(
                          key: const Key('askodoxPosCollectChange'),
                          icon: const Icon(Icons.swap_horiz),
                          onSelected: (v) async {
                            if (v == '_add') {
                              await context.push('/me/payment-methods');
                              await _load();
                              return;
                            }
                            try {
                              final out = await _repo.setCollectMethod(_id, v);
                              if (mounted) setState(() => _settings = out);
                            } on AskodoxPosException catch (e) {
                              if (context.mounted) askodoxPosSnack(context, e.message(te));
                            }
                          },
                          itemBuilder: (_) => [
                            for (final o in askodoxPosList(s['options']))
                              PopupMenuItem(value: '${o['id']}', child: Text('${o['upi_id']}${'${o['app'] ?? ''}'.isEmpty ? '' : ' · ${o['app']}'}')),
                            PopupMenuItem(value: '_add', child: Text(te ? '+ కొత్తది జోడించు' : '+ Add another')),
                          ],
                        )
                      : null,
                ),
              ),
              if (method != null && method.isNotEmpty) ...[
                const SizedBox(height: 8),
                AskodoxPosField(controller: _amount, label: te ? 'మొత్తం ₹' : 'Amount ₹', number: true),
                AskodoxPosField(controller: _label, label: te ? 'నోట్ (ఐచ్ఛికం, ఉదా. బిల్లు నంబర్)' : 'Note (optional, e.g. bill number)', maxLength: 60),
                FilledButton.icon(
                    key: const Key('askodoxPosCollectShow'),
                    onPressed: _busy ? null : _create,
                    icon: const Icon(Icons.qr_code_2),
                    label: Text(te ? 'QR చూపించు' : 'Show QR')),
              ],
              if (current != null) ...[
                const SizedBox(height: 12),
                Card(
                  key: const Key('askodoxPosCollectCurrent'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      Text(askodoxRupees(current['amount_paise']), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                      Text('${current['payee']} · ${current['upi_id']}', style: const TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 8),
                      if ('${current['upi_link'] ?? ''}'.isNotEmpty)
                        AskodoxQrPoster(
                          qrKey: const Key('askodoxPosCollectQr'),
                          data: '${current['upi_link']}',
                          te: te,
                          title: '${current['payee'] ?? ''}',
                          size: 230,
                          actions: false,
                          fileName: 'askodox-collect-qr',
                          footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
                          footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
                        ),
                      Text(te ? 'ఏ UPI యాప్‌తో అయినా స్కాన్ చేయండి' : 'Scan with any UPI app', style: const TextStyle(fontSize: 12)),
                      const SizedBox(height: 8),
                      Text(te ? _statusText(_statusKey(current)).$2 : _statusText(_statusKey(current)).$1,
                          key: const Key('askodoxPosCollectStatus'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: switch ('${current['status']}') {
                                'matched' => const Color(0xFFC15315),
                                'confirmed' => const Color(0xFF29843E),
                                _ => const Color(0xFF0F5E63),
                              })),
                      if (current['status'] == 'pending' || current['status'] == 'matched')
                        Wrap(spacing: 8, children: [
                          FilledButton(
                              key: const Key('askodoxPosCollectConfirm'),
                              onPressed: () => _decide('${current['id']}', 'confirm', status: '${current['status']}'),
                              child: Text(te ? 'డబ్బు అందింది' : 'Money received')),
                          TextButton(
                              onPressed: () => _decide('${current['id']}', 'cancel'), child: Text(te ? 'రద్దు' : 'Cancel')),
                        ]),
                      if (current['can_reopen'] == true)
                        TextButton.icon(
                            key: const Key('askodoxPosCollectUndo'),
                            onPressed: () => _decide('${current['id']}', 'reopen'),
                            icon: const Icon(Icons.undo, size: 16),
                            label: Text(te ? 'పొరపాటున నొక్కాను — వెనక్కి (15 నిమిషాల్లో)' : 'Pressed by mistake — undo (within 15 min)')),
                      if ('${current['share_url'] ?? ''}'.isNotEmpty)
                        OutlinedButton.icon(
                            key: const Key('askodoxPosCollectSend'),
                            onPressed: () => _sendToCustomer('${current['share_url']}', (current['amount_paise'] as num?)?.toInt()),
                            icon: const Icon(Icons.send_to_mobile_outlined, size: 18),
                            label: Text(te ? 'కస్టమర్ ఫోన్‌కి పంపండి' : 'Send to customer\'s phone')),
                      TextButton.icon(
                          onPressed: () => Clipboard.setData(
                              ClipboardData(text: '${current['share_url'] ?? current['upi_link']}')),
                          icon: const Icon(Icons.copy, size: 16),
                          label: Text(te ? 'పేమెంట్ లింక్ కాపీ' : 'Copy payment link')),
                    ]),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (_requests.isNotEmpty) Text(te ? 'ఇటీవలివి' : 'Recent', style: const TextStyle(fontWeight: FontWeight.w800)),
              for (final r in _requests.take(15))
                ListTile(
                  key: ValueKey('askodoxPosCollectReq-${r['id']}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${askodoxRupees(r['amount_paise'])}${'${r['label'] ?? ''}'.isEmpty ? '' : ' · ${r['label']}'}'),
                  subtitle: Text(te ? _statusText(_statusKey(r)).$2 : _statusText(_statusKey(r)).$1),
                  onTap: () => setState(() => _current = r),
                ),
            ]),
    );
  }
}

/// Said BEFORE anyone relies on a payment: what each way of being paid can and cannot confirm.
class AskodoxPaymentOptionsNotice extends StatelessWidget {
  const AskodoxPaymentOptionsNotice({super.key, this.forBuyer = false});

  /// true = the payer's view (online order), false = the receiver's view (seller / shop / provider).
  final bool forBuyer;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final rows = forBuyer
        ? <(IconData, String, String)>[
            (Icons.qr_code_2, 'Direct UPI / bank: you pay the seller or provider directly. ASKODOX does not hold, refund or guarantee this money — pay only after you trust the deal, and keep the UTR.',
                'నేరుగా UPI / బ్యాంక్: మీరు విక్రేత / సర్వీస్ ప్రొవైడర్‌కి నేరుగా కడతారు. ఈ డబ్బుని ASKODOX పట్టుకోదు, తిరిగి ఇవ్వదు, హామీ ఇవ్వదు — నమ్మకం ఉన్నప్పుడే కట్టండి, UTR దాచుకోండి.'),
            (Icons.shield_outlined, 'Extra safety (coming): pay through a licensed third-party escrow partner — the money is released to the seller only on the terms you both accept (e.g. after delivery). Not available yet.',
                'అదనపు భద్రత (త్వరలో): లైసెన్స్ ఉన్న third-party escrow ద్వారా కట్టవచ్చు — మీరు ఇద్దరూ ఒప్పుకున్న షరతుల ప్రకారమే (ఉదా. డెలివరీ తర్వాత) డబ్బు విక్రేతకు విడుదల అవుతుంది. ఇంకా అందుబాటులో లేదు.'),
          ]
        : <(IconData, String, String)>[
            (Icons.notifications_none, 'Your own QR (PhonePe, Google Pay, Paytm, any bank): ASKODOX can only read the payment NOTIFICATION on your phone and say "received". Check your bank app before handing over goods.',
                'మీ సొంత QR (PhonePe, Google Pay, Paytm, ఏ బ్యాంక్ అయినా): మీ ఫోన్‌లో వచ్చే పేమెంట్ నోటిఫికేషన్‌ని మాత్రమే ASKODOX చదివి "అందింది" అని చెబుతుంది. సరుకు ఇచ్చే ముందు బ్యాంక్ యాప్‌లో చూసుకోండి.'),
            (Icons.verified_outlined, 'ASKODOX payment profile (optional): payments to its QR are reported by Razorpay before phones say "you received ₹…". Money still goes straight to your account.',
                'ASKODOX పేమెంట్ ప్రొఫైల్ (ఐచ్ఛికం): దాని QR కి వచ్చే పేమెంట్‌ని Razorpay "అందింది" అని చెప్పాకే ఫోన్ "మీకు ₹… అందాయి" అని చెబుతుంది. డబ్బు నేరుగా మీ ఖాతాకే.'),
            (Icons.shield_outlined, 'Escrow (coming, optional): for online deals where the buyer wants extra safety — a licensed third-party partner holds the money and releases it to you on the agreed terms. ASKODOX never holds it.',
                'Escrow (త్వరలో, ఐచ్ఛికం): online డీల్స్‌లో కొనేవారికి అదనపు భద్రత కావాలంటే — లైసెన్స్ ఉన్న third-party భాగస్వామి డబ్బు పట్టుకుని, ఒప్పుకున్న షరతుల ప్రకారం మీకు విడుదల చేస్తుంది. ASKODOX ఎప్పుడూ పట్టుకోదు.'),
          ];
    final title = Text(te ? 'ముందుగా తెలుసుకోండి' : 'Know this first', style: const TextStyle(fontWeight: FontWeight.w800));
    final lines = [
      for (final (icon, en, tel) in rows)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: const Color(0xFFC54F16)),
            const SizedBox(width: 8),
            Expanded(child: Text(te ? tel : en, style: const TextStyle(fontSize: 12))),
          ]),
        ),
    ];
    // The payer reads all of it before paying. The receiver always sees the first (safety) line;
    // the optional ways stay folded under "More" so the page stays neat.
    return Material(
      key: Key(forBuyer ? 'askodoxPayOptionsNoticeBuyer' : 'askodoxPayOptionsNotice'),
      color: const Color(0xFFF5F0DD),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(forBuyer ? 10 : 16)),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        if (forBuyer) ...lines,
        if (!forBuyer) ...[
          lines.first,
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('askodoxPayOptionsNoticeMore'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(te ? 'మరిన్ని' : 'More', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              children: lines.skip(1).toList(),
            ),
          ),
        ],
      ]),
      ),
    );
  }
}
