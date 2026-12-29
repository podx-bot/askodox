import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../returns/returns_screens.dart' show askodoxReturnPhotoPicker;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'domain/service_view.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/place_row.dart';
import '../../core/share/too_big.dart' show askodoxSayTooBig;
import '../../services/media_picker.dart' show askodoxReadWithin;
import 'package:podx/shared/widgets/page_loading.dart';

/// Marketplace wave 2 (owner 2026-12-11): pickup -> work -> drop for every shop that takes things in -- laundry,
/// ironing, tailoring, printing, phone / TV / AC / appliance repair, bike / car service. ONE flow on the job card.
/// `/shops/:id/service`   the customer asks with a photo (or the file to print) -> pickup or bring it.
/// `/me/service-orders`   the customer's asks: the shop's price -> అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు);
///                        where the work is.
/// `/biz/:id/jobs/:job`   the shop: give the price, before / after photos, laundry count, move it on.
/// `/me/measurements`     the customer's own measurements (tailoring, size charts); delete any time.

/// Picks the file to print (PDF or a photo, up to 8 MB) -> (name, base64); null when cancelled. Tests replace it.
typedef AskodoxPrintFilePicker = Future<(String, String)?> Function();

AskodoxPrintFilePicker askodoxPrintFilePicker = () async {
  final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png']);
  if (file == null) return null;
  final bytes = await askodoxReadWithin(file.path, file.length, file.readAsBytes, 8 << 20, askodoxSayTooBig, video: false);
  if (bytes == null || bytes.isEmpty) return null;
  return (file.name, base64Encode(bytes));
};

String _err(Object e, bool te) => e is AskodoxPosException ? e.message(te) : (askodoxWords(te, 'కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work.'));

// ------------------------------------------------------------------------------------------- customer asks --
class AskodoxServiceAskStepsScreen extends ConsumerStatefulWidget {
  const AskodoxServiceAskStepsScreen({super.key, required this.businessId, this.kind = ''});
  final String businessId;
  final String kind;

  @override
  ConsumerState<AskodoxServiceAskStepsScreen> createState() => _AskState();
}

class _AskState extends ConsumerState<AskodoxServiceAskStepsScreen> {
  int _step = 1;
  String _kind = '';
  final _item = TextEditingController();
  final _details = TextEditingController();
  final _addr = TextEditingController();
  LatLng? _at;
  final _photos = <String>[];
  (String, String)? _file;
  List<AskodoxJson> _measures = const [];
  String _measureId = '';
  bool _pickup = false;
  String _when = 'evening';
  bool _busy = false;
  AskodoxJson? _sent;
  String _txn = askodoxNewTxnId();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    if (askodoxServiceKinds.containsKey(widget.kind)) {
      _kind = widget.kind;
      _step = 2;
    }
  }

  @override
  void dispose() {
    _item.dispose();
    _details.dispose();
    _addr.dispose();
    super.dispose();
  }

  Future<void> _pickKind(String k) async {
    setState(() {
      _kind = k;
      _step = 2;
    });
    if (k == 'tailoring' && _measures.isEmpty) {
      try {
        final m = await _repo.myMeasurements();
        if (mounted) setState(() => _measures = m);
      } catch (_) {}
    }
  }

  Future<void> _photo(bool camera) async {
    if (_photos.length >= 4) return;
    final p = await askodoxReturnPhotoPicker(camera);
    if (p != null && mounted) setState(() => _photos.add(p));
  }

  Future<void> _pickFile() async {
    final f = await askodoxPrintFilePicker();
    if (!mounted) return;
    if (f == null) {
      askodoxPosSnack(context, askodoxWords(_te, 'PDF లేదా ఫోటో (8 MB లోపు) ఎంచుకోండి.', 'Pick a PDF or photo (up to 8 MB).'));
      return;
    }
    setState(() => _file = f);
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.askService(widget.businessId, {
        'kind': _kind,
        'item': _item.text.trim(),
        'details': _details.text.trim(),
        'pickup': _pickup,
        'pickup_addr': !_pickup ? '' : (_addr.text.trim().length > 200 ? _addr.text.trim().substring(0, 200) : _addr.text.trim()),
        if (_pickup && _at != null) ...{'pickup_lat': _at!.latitude, 'pickup_lng': _at!.longitude},
        'pickup_when': _pickup ? _when : '',
        'photos': _photos,
        if (_file != null) 'file': _file!.$2,
        if (_file != null) 'file_name': _file!.$1,
        if (_measureId.isNotEmpty) 'measurement_id': _measureId,
        'client_txn_id': _txn,
      });
      if (mounted) {
        setState(() {
          _sent = out;
          _step = 4;
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _whatOk =>
      _item.text.trim().isNotEmpty && (_kind != 'printing' || _file != null || _photos.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'పని పంపండి', 'Send work');
    switch (_step) {
      case 1:
        return AskodoxStepScaffold(
          key: const Key('askodoxServiceAsk1'),
          title: title,
          step: 1,
          question: askodoxWords(te, 'ఏం పని?', 'What work?'),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            for (final k in askodoxServiceKinds.keys)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AskodoxStepChoice(
                  key: Key('askodoxServiceKind-$k'),
                  icon: Icons.home_repair_service_rounded,
                  color: askodoxStepInfo,
                  title: askodoxServiceKindName(k, te),
                  sub: te ? askodoxServiceKinds[k]!.$1 : askodoxTeluguToo(askodoxServiceKinds[k]!.$2),
                  selected: _kind == k,
                  onTap: () => unawaited(_pickKind(k)),
                ),
              ),
          ]),
        );
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxServiceAsk2'),
          title: title,
          sub: askodoxServiceKindName(_kind, te),
          step: 2,
          question: askodoxWords(te, 'ఏమిటి? ఫోటో తీయండి', 'What is it? Add a photo'),
          onBack: () => setState(() => _step = 1),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            TextField(
              key: const Key('askodoxServiceItem'),
              controller: _item,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: askodoxWords(te, '2 చొక్కాలు, Redmi Note 9, 20 పేజీలు…', '2 shirts, Redmi Note 9, 20 pages…')),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('askodoxServiceDetails'),
              controller: _details,
              maxLines: 2,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఏం చేయాలి (కావాలంటే)', 'What to do (optional)')),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                key: const Key('askodoxServicePhoto'),
                onPressed: _photos.length >= 4 ? null : () => unawaited(_photo(true)),
                icon: const Icon(Icons.photo_camera),
                label: Text(te ? 'ఫోటో (${_photos.length}/4)' : askodoxFill('Photo ({0}/4)', [_photos.length])),
              ),
              OutlinedButton.icon(
                key: const Key('askodoxServiceGallery'),
                onPressed: _photos.length >= 4 ? null : () => unawaited(_photo(false)),
                icon: const Icon(Icons.image_rounded),
                label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')),
              ),
              if (_kind == 'printing')
                OutlinedButton.icon(
                  key: const Key('askodoxServiceFile'),
                  onPressed: () => unawaited(_pickFile()),
                  icon: const Icon(Icons.upload_file),
                  label: Text(_file == null ? (askodoxWords(te, 'ప్రింట్ ఫైల్', 'File to print')) : _file!.$1),
                ),
            ]),
            if (_kind == 'tailoring') ...[
              const SizedBox(height: 14),
              Text(askodoxWords(te, 'మీ కొలతలు', 'Your measurements'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              if (_measures.isEmpty)
                TextButton.icon(
                  key: const Key('askodoxServiceAddMeasure'),
                  onPressed: () async {
                    await context.push('/me/measurements');
                    if (!mounted) return;
                    try {
                      final m = await _repo.myMeasurements();
                      if (mounted) setState(() => _measures = m);
                    } catch (_) {}
                  },
                  icon: const Icon(Icons.straighten_rounded),
                  label: Text(askodoxWords(te, 'కొలతలు రాయండి', 'Write measurements')),
                ),
              for (final m in _measures)
                AskodoxStepChoice(
                  key: Key('askodoxServiceMeasure-${m['id']}'),
                  icon: Icons.straighten_rounded,
                  color: askodoxStepInfo,
                  title: '${m['label']}',
                  sub: askodoxPosMap(m['values']).entries.map((e) => '${askodoxMeasureWord(e.key, te)} ${e.value}').join(' · '),
                  selected: _measureId == '${m['id']}',
                  onTap: () => setState(() => _measureId = _measureId == '${m['id']}' ? '' : '${m['id']}'),
                ),
            ],
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxServiceNext2'),
            label: askodoxWords(te, 'తర్వాత', 'Next'),
            icon: Icons.arrow_forward,
            onPressed: _whatOk ? () => setState(() => _step = 3) : null,
          ),
        );
      case 3:
        return AskodoxStepScaffold(
          key: const Key('askodoxServiceAsk3'),
          title: title,
          sub: askodoxServiceKindName(_kind, te),
          step: 3,
          question: askodoxWords(te, 'షాపు తీసుకెళ్ళాలా, మీరు ఇస్తారా?', 'Shop collects, or you bring it?'),
          onBack: () => setState(() => _step = 2),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
            AskodoxStepChoice(
              key: const Key('askodoxServiceBring'),
              icon: Icons.storefront,
              color: askodoxStepInfo,
              title: askodoxWords(te, 'నేనే షాపుకి ఇస్తాను', 'I will bring it'),
              sub: askodoxWords(te, 'ధర సరేనంటే మీరు తీసుకెళ్ళండి', 'Take it to the shop once you agree to the price'),
              selected: !_pickup,
              onTap: () => setState(() => _pickup = false),
            ),
            const SizedBox(height: 8),
            AskodoxStepChoice(
              key: const Key('askodoxServicePickup'),
              icon: Icons.route_rounded,
              color: askodoxStepInfo,
              title: askodoxWords(te, 'షాపు వచ్చి తీసుకోవాలి', 'Shop collects it'),
              sub: askodoxWords(te, 'పని అయ్యాక తిరిగి తెస్తారు', 'They bring it back when done'),
              selected: _pickup,
              onTap: () => setState(() => _pickup = true),
            ),
            if (_pickup) ...[
              const SizedBox(height: 10),
              AskodoxPlaceRow(
                boxKey: const Key('askodoxServiceAddr'),
                mapKey: const Key('askodoxServiceMap'),
                controller: _addr,
                point: _at,
                onPoint: (at) => setState(() => _at = at),
                onWords: (_) => setState(() {}),
                te: te,
                label: askodoxWords(te, 'ఎక్కడ నుంచి', 'Collect from'),
                title: askodoxWords(te, 'ఎక్కడికి వచ్చి తీసుకోవాలి?', 'Where to pick it up?'),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final w in askodoxServiceWhens.entries)
                  w.key == _when
                      ? FilledButton(
                          key: Key('askodoxServiceWhen-${w.key}'),
                          onPressed: () => setState(() => _when = w.key),
                          child: Text(te ? w.value.$2 : askodoxInWords(w.value.$1)))
                      : OutlinedButton(
                          key: Key('askodoxServiceWhen-${w.key}'),
                          onPressed: () => setState(() => _when = w.key),
                          child: Text(te ? w.value.$2 : askodoxInWords(w.value.$1))),
              ]),
            ],
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'షాపు ధర చెప్పాకే పని మొదలు. డబ్బు నేరుగా షాపుకే.', 'Work starts only after you say yes to the price. Pay the shop directly.'),
                style: TextStyle(color: askodoxStepMuted)),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxServiceSend'),
            label: askodoxWords(te, 'షాపుకి పంపు', 'Send to the shop'),
            icon: Icons.done_all_rounded,
            busy: _busy,
            onPressed: (_pickup && _addr.text.trim().isEmpty) ? null : _send,
          ),
        );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxServiceAskDone'),
      title: title,
      step: 3,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
        const Center(child: AskodoxStepDoneMark()),
        const SizedBox(height: 18),
        AskodoxStepBigNumber('${askodoxWords(te, 'టోకెన్', 'Token')} ${_sent?['token'] ?? ''}', label: '${_sent?['item'] ?? ''}', size: 34),
        const SizedBox(height: 12),
        Text('${_sent?['reply'] ?? ''}', key: const Key('askodoxServiceReply'), textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxServiceMine'),
        label: askodoxWords(te, 'నా పనులు', 'My work'),
        icon: Icons.arrow_forward,
        onPressed: () {
          _txn = askodoxNewTxnId();
          context.push('/me/service-orders');
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------- customer's list --
class AskodoxMyServiceOrdersScreen extends ConsumerStatefulWidget {
  const AskodoxMyServiceOrdersScreen({super.key});

  @override
  ConsumerState<AskodoxMyServiceOrdersScreen> createState() => _MineState();
}

class _MineState extends ConsumerState<AskodoxMyServiceOrdersScreen> {
  List<AskodoxJson>? _orders;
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
      final o = await _repo.myServiceOrders();
      if (mounted) {
        setState(() {
          _orders = o;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(AskodoxJson o, String answer) async {
    setState(() => _busy = '${o['id']}');
    try {
      final out = await _repo.answerService('${o['id']}', answer);
      if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = '');
    await _load();
  }

  /// సరిచెయ్యి on a price: the shop's ask page opens to say what to change (what, how many, measurements).
  Future<void> _change(AskodoxJson o) async {
    final biz = '${o['business_id'] ?? ''}';
    if (biz.isEmpty) return;
    final kind = '${o['kind'] ?? ''}';
    await context.push('/shops/$biz/service${kind.isEmpty ? '' : '?kind=$kind'}');
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final orders = _orders;
    return AskodoxStepScaffold(
      key: const Key('askodoxMyServiceOrders'),
      title: askodoxWords(te, 'నా పనులు (షాపుల్లో)', 'My work at shops'),
      more: [
        AskodoxStepMore('askodoxMyServiceMeasures', askodoxWords(te, 'నా కొలతలు', 'My measurements'), Icons.straighten_rounded,
            () => context.push('/me/measurements')),
      ],
      body: _error != null && orders == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : orders == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (orders.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా ఏ పనీ పంపలేదు.', 'No work sent yet.'), textAlign: TextAlign.center),
                      ),
                    for (final o in orders)
                      Card(
                        key: Key('askodoxMyService-${o['id']}'),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${o['shop'] ?? ''} · #${o['token']}', style: TextStyle(color: askodoxStepMuted)),
                            Text('${o['item']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                            const SizedBox(height: 4),
                            AskodoxStepPill(askodoxServiceStatus('${o['status']}', te),
                                kind: '${o['status']}' == 'quoted' ? 'warn' : ('${o['status']}' == 'delivered' ? 'good' : 'info')),
                            if (askodoxPosInt(o['estimate_paise']) > 0) ...[
                              const SizedBox(height: 4),
                              Text('${askodoxWords(te, 'ధర', 'Price')} ${askodoxRupeesText(askodoxPosInt(o['estimate_paise']))}',
                                  style: const TextStyle(fontWeight: FontWeight.w800)),
                            ],
                            if (askodoxPosMap(o['proof'])['after'] == true)
                              Text(askodoxWords(te, 'పని తర్వాత ఫోటో ఉంది', 'After-work photo added'),
                                  style: TextStyle(color: askodoxStepDone)),
                            if ('${o['status']}' == 'quoted') ...[
                              const SizedBox(height: 8),
                              Text('${o['reply'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              AskodoxYesNoStop(
                                keyPrefix: 'askodoxMyService-${o['id']}',
                                busy: _busy == '${o['id']}',
                                onYes: () => unawaited(_answer(o, 'yes')),
                                // సరిచెయ్యి: send the work to this shop again with the change (the price stays
                                // open to answer); కాదు: not at this price (the server's 'no', the shop is told).
                                onEdit: () => unawaited(_change(o)),
                                onNo: () => unawaited(_answer(o, 'no')),
                              ),
                            ] else if (askodoxServiceCanCancel('${o['status']}'))
                              TextButton.icon(
                                key: Key('askodoxMyServiceCancel-${o['id']}'),
                                onPressed: _busy.isNotEmpty ? null : () => unawaited(_answer(o, 'cancel')),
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

// -------------------------------------------------------------------------------------------- shop's job --
class AskodoxShopServiceJobScreen extends ConsumerStatefulWidget {
  const AskodoxShopServiceJobScreen({super.key, required this.businessId, required this.jobId});
  final String businessId;
  final String jobId;

  @override
  ConsumerState<AskodoxShopServiceJobScreen> createState() => _ShopJobState();
}

class _ShopJobState extends ConsumerState<AskodoxShopServiceJobScreen> {
  AskodoxJson? _job;
  Object? _error;
  bool _busy = false;
  final _price = TextEditingController();
  final _warranty = TextEditingController();
  final _note = TextEditingController();
  int? _guess;
  String _guessLine = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _price.dispose();
    _warranty.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await _repo.shopJob(widget.businessId, widget.jobId);
      if (mounted) {
        setState(() {
          _job = j;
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

  Future<void> _quote() => _run(() => _repo.quoteJob(widget.businessId, widget.jobId, {
        'estimate_paise': ((double.tryParse(_price.text.trim()) ?? 0) * 100).round(),
        'warranty_days': int.tryParse(_warranty.text.trim()) ?? 0,
        'note': _note.text.trim(),
      }));

  Future<void> _photo(String stage) async {
    final p = await askodoxReturnPhotoPicker(true);
    if (p == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.jobPhoto(widget.businessId, widget.jobId, stage, p);
      if (mounted) {
        setState(() {
          _guess = out['count_guess'] is num ? (out['count_guess'] as num).toInt() : null;
          _guessLine = '${out['reply'] ?? ''}';
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Future<void> _typeCount() async {
    final te = _te;
    final c = TextEditingController();
    final n = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'ఎన్ని బట్టలు?', 'How many clothes?')),
        content: TextField(key: const Key('askodoxJobCountType'), controller: c, keyboardType: TextInputType.number, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(d, int.tryParse(c.text.trim())), child: Text(askodoxWords(te, 'సరే', 'OK'))),
        ],
      ),
    );
    c.dispose();
    if (n != null && n > 0 && mounted) {
      setState(() => _guess = null);
      await _run(() => _repo.jobCount(widget.businessId, widget.jobId, n));
    }
  }

  Future<void> _view(AskodoxJson p) async {
    try {
      final out = await _repo.shopServicePhoto(widget.businessId, '${p['id']}');
      if (!mounted) return;
      final mime = '${out['mime']}';
      if (!mime.startsWith('image/')) {
        askodoxPosSnack(context, askodoxWords(_te, 'ఇది PDF ఫైల్ — ప్రింట్ కోసం పంపారు.', 'This is a PDF sent for printing.'));
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(base64Decode('${out['image_base64']}')))),
      );
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
  }

  /// The customer's place, only while the shop has to go there (the server tells the exact point only then).
  List<Widget> _door(AskodoxJson j, String status, bool te) {
    final lat = j['pickup_lat'], lng = j['pickup_lng'], words = '${j['pickup_addr'] ?? ''}'.trim();
    final at = lat is num && lng is num && (lat != 0 || lng != 0) ? LatLng(lat.toDouble(), lng.toDouble()) : null;
    if (const {'delivered', 'cancelled', 'declined'}.contains(status) || (at == null && words.isEmpty)) return const [];
    return [
      const SizedBox(height: 6),
      AskodoxStillMap(key: const Key('askodoxJobPlace'), at: at, semantics: askodoxWords(te, 'కస్టమర్ ఇల్లు మ్యాప్‌లో', 'The customer\'s place on the map')),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const Key('askodoxJobWay'),
          onPressed: () => unawaited(askodoxOpenWay(context, lat: at?.latitude, lng: at?.longitude, words: words)),
          icon: const Icon(Icons.directions_rounded, size: 20),
          label: Text(askodoxWords(te, 'దారి చూపించు', 'Way there')),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final j = _job;
    if (j == null) {
      return AskodoxStepScaffold(
        title: askodoxWords(te, 'పని', 'Work'),
        body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const AskodoxPageLoading(),
      );
    }
    final status = '${j['status']}';
    final photos = askodoxPosList(j['photos']);
    final measures = askodoxPosMap(j['measurements']);
    const moves = <String, List<String>>{
      'pickup': ['received'],
      'received': ['working', 'ready'],
      'working': ['ready'],
      'ready': ['drop', 'delivered'],
      'drop': ['delivered'],
    };
    final quoting = status == 'asked' || status == 'quoted';
    return AskodoxStepScaffold(
      key: const Key('askodoxShopServiceJob'),
      title: '#${j['token']} ${j['item']}',
      sub: askodoxServiceKindName('${j['kind'] ?? ''}', te),
      question: quoting ? (askodoxWords(te, 'ఎంత అవుతుంది?', 'How much will it cost?')) : askodoxServiceStatus(status, te),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        if ('${j['details'] ?? ''}'.isNotEmpty) Text('${j['details']}', style: const TextStyle(fontSize: 16)),
        if (j['pickup'] == true) ...[
          Text('${askodoxWords(te, 'తీసుకోవాలి', 'Collect')}: ${j['pickup_addr'] ?? ''} · ${askodoxServiceWhens['${j['pickup_when']}']?.$2 ?? ''}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          ..._door(j, status, te),
        ],
        if (measures.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('${askodoxWords(te, 'కొలతలు', 'Measurements')} (${measures['unit'] ?? ''}): '
              '${askodoxPosMap(measures['values']).entries.map((e) => '${e.key} ${e.value}').join(' · ')}'),
        ],
        if (askodoxPosInt(j['item_count']) > 0) Text('${askodoxWords(te, 'లెక్క', 'Count')}: ${j['item_count']}'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in photos)
            ActionChip(
              key: Key('askodoxJobPhoto-${p['id']}'),
              avatar: Icon(p['mime'] == 'application/pdf' ? Icons.picture_as_pdf : Icons.image_rounded, size: 18),
              label: Text(switch ('${p['stage']}') {
                'before' => askodoxWords(te, 'ముందు', 'Before'),
                'after' => askodoxWords(te, 'తర్వాత', 'After'),
                'file' => askodoxWords(te, 'ప్రింట్ ఫైల్', 'Print file'),
                _ => askodoxWords(te, 'కస్టమర్ ఫోటో', 'Customer photo'),
              }),
              onPressed: () => unawaited(_view(p)),
            ),
        ]),
        if (quoting) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('askodoxJobQuotePrice'),
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            decoration: InputDecoration(border: const OutlineInputBorder(), prefixText: '₹ ', labelText: askodoxWords(te, 'ధర', 'Price')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxJobQuoteWarranty'),
            controller: _warranty,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
                border: const OutlineInputBorder(), labelText: askodoxWords(te, 'వారంటీ రోజులు (కావాలంటే)', 'Warranty days (optional)')),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxJobQuoteNote'),
            controller: _note,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఒక మాట (కావాలంటే)', 'Write a note (optional)')),
          ),
          if (status == 'quoted')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AskodoxStepPill(
                  '${askodoxWords(te, 'పంపిన ధర', 'Price sent')} ${askodoxRupeesText(askodoxPosInt(j['estimate_paise']))} — '
                  '${askodoxWords(te, 'కస్టమర్ జవాబు కోసం', 'waiting for the customer')}',
                  kind: 'info'),
            ),
        ],
        if (!quoting && moves.containsKey(status)) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const Key('askodoxJobBefore'),
              onPressed: _busy ? null : () => unawaited(_photo('before')),
              icon: const Icon(Icons.photo_camera),
              label: Text(askodoxWords(te, 'ముందు ఫోటో', 'Before photo')),
            ),
            OutlinedButton.icon(
              key: const Key('askodoxJobAfter'),
              onPressed: _busy ? null : () => unawaited(_photo('after')),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(askodoxWords(te, 'తర్వాత ఫోటో', 'After photo')),
            ),
          ]),
          if (_guessLine.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_guessLine, key: const Key('askodoxJobCountLine'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            if (_guess != null)
              AskodoxYesNoStop(
                keyPrefix: 'askodoxJobCount',
                busy: _busy,
                onYes: () {
                  final n = _guess!;
                  setState(() {
                    _guess = null;
                    _guessLine = '';
                  });
                  unawaited(_run(() => _repo.jobCount(widget.businessId, widget.jobId, n)));
                },
                // సరిచెయ్యి: type the right count; కాదు: drop the guess, nothing saved.
                onEdit: () => unawaited(_typeCount()),
                onNo: () => setState(() {
                  _guess = null;
                  _guessLine = '';
                }),
              )
            else
              TextButton(key: const Key('askodoxJobCountTypeOpen'), onPressed: () => unawaited(_typeCount()),
                  child: Text(askodoxWords(te, 'లెక్క రాయండి', 'Type the count'))),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final s in moves[status]!)
              FilledButton(
                key: Key('askodoxJobMove-$s'),
                style: FilledButton.styleFrom(minimumSize: const Size(140, 54)),
                onPressed: _busy ? null : () => unawaited(_run(() => _repo.updateJob(widget.businessId, widget.jobId, {'status': s}))),
                child: Text(askodoxServiceStatus(s, te)),
              ),
          ]),
        ],
      ]),
      bottom: quoting
          ? AskodoxStepBottom(
              buttonKey: const Key('askodoxJobQuoteSend'),
              label: askodoxWords(te, 'ధర పంపు', 'Send the price'),
              icon: Icons.request_quote_rounded,
              busy: _busy,
              onPressed: (double.tryParse(_price.text.trim()) ?? 0) > 0 ? () => unawaited(_quote()) : null,
            )
          : null,
    );
  }
}

// ------------------------------------------------------------------------------------------ measurements --
class AskodoxMeasurementsScreen extends ConsumerStatefulWidget {
  const AskodoxMeasurementsScreen({super.key});

  @override
  ConsumerState<AskodoxMeasurementsScreen> createState() => _MeasureState();
}

class _MeasureState extends ConsumerState<AskodoxMeasurementsScreen> {
  List<AskodoxJson>? _sets;
  Object? _error;
  bool _adding = false;
  bool _busy = false;
  String _unit = 'in';
  final _label = TextEditingController();
  final _values = TextEditingController();
  final _numberBox = FocusNode();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _label.dispose();
    _values.dispose();
    _numberBox.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await _repo.myMeasurements();
      if (mounted) {
        setState(() {
          _sets = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final out = await _repo.saveMeasurement(
          {'label': _label.text.trim(), 'unit': _unit, 'values': askodoxParseMeasures(_values.text)});
      if (mounted) {
        askodoxPosSnack(context, '${out['reply'] ?? ''}');
        setState(() {
          _adding = false;
          _label.clear();
          _values.clear();
        });
      }
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Future<void> _delete(AskodoxJson m) async {
    try {
      await _repo.deleteMeasurement('${m['id']}');
    } catch (e) {
      if (mounted) askodoxPosSnack(context, _err(e, _te));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final sets = _sets;
    final ready = _label.text.trim().isNotEmpty && askodoxParseMeasures(_values.text).isNotEmpty;
    return AskodoxStepScaffold(
      key: const Key('askodoxMeasurements'),
      title: askodoxWords(te, 'నా కొలతలు', 'My measurements'),
      question: _adding ? (askodoxWords(te, 'కొలతలు రాయండి', 'Write the measurements')) : null,
      hint: _adding ? (askodoxWords(te, 'కొలత పేరు నొక్కి, పక్కన సంఖ్య రాయండి', 'Tap a measure, then type its number')) : null,
      onBack: _adding ? () => setState(() => _adding = false) : null,
      body: _error != null && sets == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : sets == null
              ? const AskodoxPageLoading()
              : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                  if (_adding) ...[
                    TextField(
                      key: const Key('askodoxMeasureLabel'),
                      controller: _label,
                      decoration: InputDecoration(
                          border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు (నా జాకెట్, నాన్న చొక్కా)', 'Name (my blouse, father\'s shirt)')),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      for (final u in const ['in', 'cm'])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: u == _unit
                              ? FilledButton(
                                  key: Key('askodoxMeasureUnit-$u'),
                                  onPressed: () => setState(() => _unit = u),
                                  child: Text(u == 'in' ? (askodoxWords(te, 'అంగుళాలు', 'Inches')) : (te ? 'సెం.మీ.' : 'cm')))
                              : OutlinedButton(
                                  key: Key('askodoxMeasureUnit-$u'),
                                  onPressed: () => setState(() => _unit = u),
                                  child: Text(u == 'in' ? (askodoxWords(te, 'అంగుళాలు', 'Inches')) : (te ? 'సెం.మీ.' : 'cm'))),
                        ),
                    ]),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final m in askodoxMeasureWords.keys)
                        if (!askodoxParseMeasures(_values.text).containsKey(m))
                          ActionChip(
                            key: ValueKey('askodoxMeasureAdd-$m'),
                            label: Text(askodoxMeasureWord(m, te)),
                            onPressed: () => setState(() {
                              final before = _values.text.trimRight();
                              final text = '${before.isEmpty ? '' : '$before\n'}${askodoxMeasureWord(m, te)} ';
                              _values.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                              _numberBox.requestFocus();
                            }),
                          ),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('askodoxMeasureValues'),
                      focusNode: _numberBox,
                      controller: _values,
                      maxLines: 6,
                      decoration: InputDecoration(border: const OutlineInputBorder(), hintText: '${askodoxMeasureWord('chest', te)} 36\n${askodoxMeasureWord('waist', te)} 30'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Text(askodoxWords(te, 'ఇవి మీవే. ఎప్పుడైనా తీసేయొచ్చు; మీరు ఎంచుకున్న షాపుకే వెళ్తాయి.', 'These are yours. Delete any time; they go only to a shop you pick.'),
                        style: TextStyle(color: askodoxStepMuted)),
                  ] else ...[
                    if (sets.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(askodoxWords(te, 'ఇంకా కొలతలు లేవు.', 'No measurements yet.'), textAlign: TextAlign.center),
                      ),
                    for (final m in sets)
                      ListTile(
                        key: Key('askodoxMeasure-${m['id']}'),
                        leading: const Icon(Icons.straighten_rounded),
                        title: Text('${m['label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('${m['unit']}: ${askodoxPosMap(m['values']).entries.map((e) => '${e.key} ${e.value}').join(' · ')}'),
                        trailing: IconButton(
                          key: Key('askodoxMeasureDelete-${m['id']}'),
                          tooltip: askodoxWords(te, 'తీసేయి', 'Delete'),
                          icon: const Icon(Icons.delete_forever_outlined),
                          onPressed: () => unawaited(_delete(m)),
                        ),
                      ),
                  ],
                ]),
      bottom: AskodoxStepBottom(
        buttonKey: Key(_adding ? 'askodoxMeasureSave' : 'askodoxMeasureAdd'),
        label: _adding ? (askodoxWords(te, 'ఉంచు', 'Save')) : (askodoxWords(te, 'కొత్త కొలతలు', 'New measurements')),
        icon: _adding ? Icons.save_outlined : Icons.straighten_rounded,
        busy: _busy,
        onPressed: _adding ? (ready ? () => unawaited(_save()) : null) : () => setState(() => _adding = true),
      ),
    );
  }
}
