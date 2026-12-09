import '../../../config/theme/askodox_look.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/share/askodox_image_share.dart';
import '../../../services/media_picker.dart';
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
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

Widget _dialogField(TextEditingController c, String label, {String? hint, bool digits = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: c,
        keyboardType: digits ? TextInputType.number : TextInputType.text,
        decoration: InputDecoration(labelText: label, hintText: hint, isDense: true, border: const OutlineInputBorder()),
      ),
    );

/// Profile -> Payment methods: the person's OWN UPI IDs (from ANY app's / bank's QR) and bank accounts.
class AskodoxMyPaymentMethodsScreen extends ConsumerStatefulWidget {
  const AskodoxMyPaymentMethodsScreen({super.key});

  @override
  ConsumerState<AskodoxMyPaymentMethodsScreen> createState() => _AskodoxMyPaymentMethodsScreenState();
}

class _AskodoxMyPaymentMethodsScreenState extends ConsumerState<AskodoxMyPaymentMethodsScreen> {
  final _qrKey = GlobalKey();
  List<AskodoxJson>? _methods;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _run(Future<List<AskodoxJson>> Function(AskodoxPosRepository repo) call) async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final list = await call(repo);
      if (mounted) setState(() => _methods = list);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run((repo) => repo.myPaymentMethods());

  Future<void> _addUpiFromQr(String source) async {
    final te = askodoxPosTe(context);
    String? text;
    try {
      text = await ref.read(askodoxQrReaderProvider).read(source);
    } on AskodoxScanException catch (e) {
      if (mounted) {
        askodoxPosSnack(
            context,
            e.code == 'not_found'
                ? (te
                    ? 'ఫోటోలో QR చదవలేకపోయాను. UPI app లో "Share QR" / "Download QR" image వాడండి, లేదా "Type UPI ID" నొక్కండి.'
                    : 'Could not read a QR in this photo. Use the QR image from your UPI app ("Share QR" / "Download QR"), or tap "Type UPI ID".')
                : e.message(te));
      }
      return;
    } catch (_) {
      if (mounted) askodoxPosSnack(context, te ? 'ఫోటో తెరవలేకపోయాను.' : 'Could not open the photo.');
      return;
    }
    if (text == null || !mounted) return;
    AskodoxJson preview;
    try {
      preview = await ref.read(askodoxPosRepositoryProvider).readUpiQr(text);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (!mounted) return;
    final saved = await _confirmUpi('${preview['upi_id']}', '${preview['payee_name'] ?? ''}');
    if (saved == null) return;
    await _run((repo) => repo.addPaymentMethod({'kind': 'upi', 'qr_text': text, ...saved}));
  }

  /// Shows what was read; the person names the app / bank (label only) before saving.
  Future<AskodoxJson?> _confirmUpi(String upiId, String payee) async {
    final te = askodoxPosTe(context);
    final app = TextEditingController();
    final name = TextEditingController(text: payee);
    final out = await showDialog<AskodoxJson>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('askodoxPayMethodConfirm'),
        title: Text(te ? 'ఈ UPI ID సేవ్ చేయాలా?' : 'Save this UPI ID?'),
        content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(upiId, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          _dialogField(name, te ? 'పేరు (కస్టమర్‌కి కనిపించేది)' : 'Name customers see'),
          _dialogField(app, te ? 'ఏ యాప్ / బ్యాంక్ (ఉదా. PhonePe, HDFC)' : 'Which app / bank (e.g. PhonePe, HDFC)'),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(te ? 'వద్దు' : 'Cancel')),
          FilledButton(
              key: const Key('askodoxPayMethodSave'),
              onPressed: () => Navigator.pop(ctx, {'payee_name': name.text.trim(), 'app': app.text.trim()}),
              child: Text(te ? 'సేవ్' : 'Save')),
        ],
      ),
    );
    return out; // dialog fields are not disposed: the closing animation still draws them
  }

  Future<void> _addUpiTyped() async {
    final te = askodoxPosTe(context);
    final id = TextEditingController();
    final typed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(te ? 'UPI ID టైప్ చేయండి' : 'Type your UPI ID'),
        content: _dialogField(id, 'UPI ID', hint: 'name@okhdfcbank'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(te ? 'వద్దు' : 'Cancel')),
          FilledButton(
              key: const Key('askodoxPayMethodTypedNext'),
              onPressed: () => Navigator.pop(ctx, id.text.trim()),
              child: Text(te ? 'తర్వాత' : 'Next')),
        ],
      ),
    );
    if (typed == null || typed.isEmpty || !mounted) return;
    final saved = await _confirmUpi(typed, '');
    if (saved == null) return;
    await _run((repo) => repo.addPaymentMethod({'kind': 'upi', 'upi_id': typed, ...saved}));
  }

  Future<void> _addBank() async {
    final te = askodoxPosTe(context);
    final holder = TextEditingController();
    final number = TextEditingController();
    final ifsc = TextEditingController();
    final bank = TextEditingController();
    final body = await showDialog<AskodoxJson>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(te ? 'బ్యాంక్ ఖాతా' : 'Bank account'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _dialogField(holder, te ? 'ఖాతాదారు పేరు' : 'Account holder name'),
            _dialogField(number, te ? 'ఖాతా నంబర్' : 'Account number', digits: true),
            _dialogField(ifsc, 'IFSC', hint: 'HDFC0001234'),
            _dialogField(bank, te ? 'బ్యాంక్ పేరు' : 'Bank name'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(te ? 'వద్దు' : 'Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, {
                    'kind': 'bank',
                    'account_holder': holder.text.trim(),
                    'account_number': number.text.trim(),
                    'ifsc': ifsc.text.trim().toUpperCase(),
                    'bank_name': bank.text.trim(),
                  }),
              child: Text(te ? 'సేవ్' : 'Save')),
        ],
      ),
    );
    if (body == null) return;
    await _run((repo) => repo.addPaymentMethod(body));
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final methods = _methods;
    return Scaffold(
      backgroundColor: _payBg,
      appBar: AskodoxAppBar(
          backgroundColor: _payBg,
          scrolledUnderElevation: 0,
          title: Text(te ? 'నా ఖాతాలు' : 'My accounts', style: const TextStyle(fontWeight: FontWeight.w800, color: _payInk))),
      body: methods == null
          ? (_error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : ListView(key: const Key('askodoxPayMethods'), padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
              _qrCard(te, methods),
              _sectionLabel(te ? 'డబ్బు వచ్చే మార్గాలు' : 'Ways money comes in'),
              _methodsCard(te, methods),
              const SizedBox(height: 8),
              Text(
                  te
                      ? 'డబ్బు నేరుగా మీ బ్యాంక్‌కే. ASKODOX మధ్యలో పట్టుకోదు. బ్యాంక్ నంబర్ దాచి (encrypted) ఉంచుతాం.'
                      : 'Money goes straight to your bank. ASKODOX never holds it. Bank numbers are kept encrypted.',
                  style: const TextStyle(fontSize: 12, color: _payMuted, height: 1.4)),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, key: const Key('askodoxPayMethodError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              _sectionLabel(te ? '+ కొత్త QR / UPI చేర్చండి' : '+ Add a new QR / UPI'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.tonalIcon(
                    key: const Key('askodoxPayMethodQrPhoto'),
                    onPressed: _busy ? null : () => _addUpiFromQr('photos'),
                    icon: const Icon(Icons.image_outlined),
                    label: Text(te ? 'QR ఫోటో ఎంచుకోండి' : 'Pick QR photo')),
                OutlinedButton.icon(
                    key: const Key('askodoxPayMethodQrCamera'),
                    onPressed: _busy ? null : () => _addUpiFromQr('camera'),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(te ? 'QR ఫోటో తీయండి' : 'Photograph QR')),
                OutlinedButton.icon(
                    key: const Key('askodoxPayMethodTyped'),
                    onPressed: _busy ? null : _addUpiTyped,
                    icon: const Icon(Icons.keyboard),
                    label: Text(te ? 'UPI ID టైప్' : 'Type UPI ID')),
              ]),
              const SizedBox(height: 16),
              // Payment sound alerts (also for staff phones) -- owner 2026-11-10.
              _payPaper(
                child: ListTile(
                  key: const Key('askodoxPayMethodsAlerts'),
                  leading: const Icon(Icons.volume_up_rounded, color: _payBlue),
                  title: Text(te ? 'పేమెంట్ సౌండ్ అలర్ట్' : 'Payment sound alerts',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: _payInk)),
                  subtitle: Text(te ? 'డబ్బు పడగానే వినిపిస్తుంది — సిబ్బంది ఫోన్‌లలో కూడా' : 'Hear it when money arrives — on staff phones too'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/me/payment-alerts'),
                ),
              ),
              const SizedBox(height: 12),
              const AskodoxPaymentOptionsNotice(),
            ]),
    );
  }

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _payMuted, letterSpacing: .4)),
      );

  /// The QR customers scan: the default UPI (or the first one), drawn from the saved UPI ID.
  /// The QR card as a PNG into the share sheet (WhatsApp shows it as a photo the customer can scan).
  Future<bool> _shareQrPicture(String name, String upi) async {
    try {
      final boundary = _qrKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return false;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return false;
      return await askodoxShareImage(data.buffer.asUint8List(),
          name: 'askodox-upi-qr', text: '${name.isEmpty ? '' : '$name — '}UPI: $upi');
    } catch (_) {
      return false;
    }
  }

  Widget _qrCard(bool te, List<AskodoxJson> methods) {
    final upis = methods.where((m) => m['kind'] != 'bank' && '${m['upi_id'] ?? ''}'.isNotEmpty).toList();
    if (upis.isEmpty) {
      return Container(
        key: const Key('askodoxPayMethodsQrEmpty'),
        decoration: _payCard,
        padding: const EdgeInsets.all(16),
        child: Text(
            te
                ? 'మీ UPI QR ఇంకా లేదు. కింద "QR ఫోటో ఎంచుకోండి" తో మీ PhonePe / Google Pay / బ్యాంక్ QR జోడించండి — కస్టమర్ స్కాన్ చేసే QR ఇక్కడ కనిపిస్తుంది.'
                : 'No UPI QR yet. Add your PhonePe / Google Pay / bank QR below with "Pick QR photo" — the QR customers scan shows here.',
            style: const TextStyle(fontSize: 13, color: _payInk, height: 1.4)),
      );
    }
    final m = upis.firstWhere((u) => u['is_default'] == true, orElse: () => upis.first);
    final upi = '${m['upi_id']}';
    final name = '${m['payee_name'] ?? ''}';
    final link = 'upi://pay?pa=${Uri.encodeComponent(upi)}${name.isEmpty ? '' : '&pn=${Uri.encodeComponent(name)}'}&cu=INR';
    return Container(
      key: const Key('askodoxPayMethodsQrCard'),
      decoration: _payCard,
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        Text(te ? 'కస్టమర్ స్కాన్ చేసే QR' : 'The QR customers scan',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _payMuted)),
        const SizedBox(height: 10),
        // The part shared as a PICTURE (owner 2026-11-15, pani A: a QR must reach WhatsApp as a QR, not a text link).
        RepaintBoundary(
          key: _qrKey,
          child: AskodoxPaper(child: Container(
            color: AskodoxLook.cardA,
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AskodoxQrPoster(
                qrKey: const Key('askodoxPayMethodsQr'),
                data: link,
                te: te,
                title: name,
                size: 200,
                actions: false,
                fileName: 'askodox-upi-qr',
                instructionEn: 'Scan & pay with any UPI app',
                instructionTe: 'ఏ UPI యాప్‌తో అయినా స్కాన్ చేసి చెల్లించండి',
                footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
                footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
              ),
              SelectableText(upi, style: const TextStyle(fontSize: 13, color: _payMuted)),
            ]),
          ),
        )),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              key: const Key('askodoxPayMethodsShare'),
              style: FilledButton.styleFrom(backgroundColor: _payInk, minimumSize: const Size.fromHeight(44)),
              onPressed: () async {
                var shared = await _shareQrPicture(name, upi);
                if (!shared) shared = await ref.read(askodoxShareTextProvider)('$name — UPI: $upi\n$link', subject: 'UPI');
                if (!shared) {
                  await Clipboard.setData(ClipboardData(text: upi));
                  if (mounted) askodoxPosSnack(context, te ? 'UPI ID కాపీ అయింది.' : 'UPI ID copied.');
                }
              },
              icon: const Icon(Icons.share_outlined, size: 18),
              label: Text(te ? 'షేర్' : 'Share'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('askodoxPayMethodsCopy'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: upi));
                if (mounted) askodoxPosSnack(context, te ? 'UPI ID కాపీ అయింది.' : 'UPI ID copied.');
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(te ? 'కాపీ' : 'Copy'),
            ),
          ),
        ]),
      ]),
    );
  }

  /// Every saved way to be paid in one card; a bank row offers "Add" when there is none.
  Widget _methodsCard(bool te, List<AskodoxJson> methods) {
    final hasBank = methods.any((m) => m['kind'] == 'bank');
    final rows = <Widget>[
      if (methods.isEmpty)
        Padding(
          padding: const EdgeInsets.all(14),
          child: Text(te ? 'ఇంకా ఏదీ లేదు.' : 'Nothing saved yet.', key: const Key('askodoxPayMethodsEmpty')),
        ),
      for (final m in methods)
        ListTile(
          key: ValueKey('askodoxPayMethod-${m['id']}'),
          leading: CircleAvatar(
            backgroundColor: const Color(0xFF2F6457),
            child: Icon(m['kind'] == 'bank' ? Icons.account_balance : Icons.qr_code_2, color: _payBlue, size: 20),
          ),
          title: Text(
              m['kind'] == 'bank' ? '${m['bank_name'] ?? ''} ••${m['account_last4']} · ${m['ifsc']}' : '${m['upi_id']}',
              style: const TextStyle(fontWeight: FontWeight.w700, color: _payInk)),
          subtitle: Text([
            if ('${m['payee_name'] ?? m['account_holder'] ?? ''}'.isNotEmpty) '${m['payee_name'] ?? m['account_holder']}',
            if ('${m['app'] ?? ''}'.isNotEmpty) '${m['app']}',
            if (m['is_default'] == true) te ? 'ముఖ్యమైనది' : 'Default',
          ].join(' · ')),
          trailing: PopupMenuButton<String>(
            onSelected: (v) => v == 'default'
                ? _run((repo) => repo.defaultPaymentMethod('${m['id']}'))
                : _run((repo) => repo.removePaymentMethod('${m['id']}')),
            itemBuilder: (_) => [
              if (m['is_default'] != true) PopupMenuItem(value: 'default', child: Text(te ? 'ముఖ్యమైనదిగా చేయి' : 'Make default')),
              PopupMenuItem(value: 'remove', child: Text(te ? 'తీసివేయి' : 'Remove')),
            ],
          ),
        ),
      ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0xFF06302F),
          child: Icon(Icons.account_balance_outlined, color: _payMuted, size: 20),
        ),
        title: Text(hasBank ? (te ? 'మరో బ్యాంక్ ఖాతా' : 'Another bank account') : (te ? 'బ్యాంక్ ఖాతా' : 'Bank account'),
            style: const TextStyle(fontWeight: FontWeight.w700, color: _payInk)),
        subtitle: hasBank ? null : Text(te ? 'ఇంకా చేర్చలేదు' : 'Not added yet'),
        trailing: TextButton(
          key: const Key('askodoxPayMethodBank'),
          onPressed: _busy ? null : _addBank,
          child: Text(te ? 'చేర్చండి' : 'Add'),
        ),
      ),
    ];
    return _payPaper(
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: Color(0xFF06302F)),
          rows[i],
        ],
      ]),
    );
  }
}

const _payBg = Color(0xFF06302F);
const _payInk = Color(0xFFFDF6E3);
const _payMuted = Color(0xFFCDB8A2);
const _payBlue = Color(0xFFF0C75E);
/// A white card that is also a Material, so list rows inside keep their ink.
Widget _payPaper({required Widget child}) => Material(
      color: AskodoxLook.cardA,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFF2F6457))),
      child: child,
    );

final _payCard = BoxDecoration(
  color: AskodoxLook.cardA,
  border: Border.all(color: const Color(0xFF2F6457)),
  borderRadius: BorderRadius.circular(20),
);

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
                                'confirmed' => const Color(0xFF92DDA3),
                                _ => const Color(0xFFF0C75E),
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
      color: const Color(0xFF125650),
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
