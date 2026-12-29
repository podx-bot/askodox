import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/domain/pos_money.dart' show askodoxLocalDay;
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/filled_address_ask.dart';
import '../../shared/maps/place_row.dart';
import '../../core/share/own_copies.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../shared/widgets/guess_chips.dart';
import '../../shared/widgets/teach_card.dart';

/// Returns at ANY hour (owner 2026-12-05): "working people cannot return outside business hours". The customer asks
/// from a bill a shop sent them -- tick items, why, when to pick up (or "I'll bring it") -- and that is all. The shop's
/// own rules accept / decline by themselves; otherwise the owner says yes / no. Pickup goes to the shop's own people;
/// the refund is the shop's own credit note.

String _rupees(Object? paise) {
  final p = paise is num ? paise.toInt() : 0;
  final r = p / 100;
  return '₹${r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(2)}';
}

const _reasons = <String, (String, String)>{
  'damaged': ('Damaged', 'పాడైంది'),
  'wrong_item': ('Wrong item', 'వేరే వస్తువు వచ్చింది'),
  'looks_different': ('Not like the photo', 'ఫోటోలో ఉన్నట్లు లేదు'),
  'size': ('Wrong size', 'సైజు సరిపోలేదు'),
  'fit': ("Doesn't fit", 'ఫిట్ కాలేదు'),
  'quality': ('Quality', 'నాణ్యత బాగోలేదు'),
  'not_needed': ('Not needed', 'అవసరం లేదు'),
  'other': ('Other', 'వేరే కారణం'),
};

const _whens = <String, (String, String)>{
  'now': ('Now', 'ఇప్పుడే'),
  'evening': ('Evening 6 pm', 'సాయంత్రం 6'),
  'night': ('Night 9 pm', 'రాత్రి 9'),
  'morning': ('Morning 8 am', 'ఉదయం 8'),
  'tomorrow_evening': ('Tomorrow 6 pm', 'రేపు సాయంత్రం'),
};

/// Picks ONE return photo (camera or gallery), shrunk; base64, or null when cancelled. Tests replace it.
typedef AskodoxReturnPhotoPicker = Future<String?> Function(bool camera);

AskodoxReturnPhotoPicker askodoxReturnPhotoPicker = (camera) async {
  final file = await ImagePicker().pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery, maxWidth: 1280, maxHeight: 1280, imageQuality: 70);
  if (file == null) return null;
  return base64Encode(await askodoxReadPicked(file));
};

const askodoxReturnPhotoMax = 3;

/// What the photo look said, in a few words (the AI never declines: a doubt only waits for the owner).
String askodoxReturnPhotoWord(String verdict, bool te) => switch (verdict) {
      'matches' => askodoxWords(te, '📷 ఫోటోలో సమస్య కనిపిస్తోంది', '📷 Photo shows the problem'),
      'not_seen' => askodoxWords(te, '📷 ఫోటోలో సమస్య కనిపించలేదు — మీరు చూడండి', '📷 Photo does not show it -- please check'),
      'unclear' => askodoxWords(te, '📷 ఫోటో స్పష్టంగా లేదు', '📷 Photo not clear'),
      _ => '',
    };

/// Status word for both sides.
String askodoxReturnStatus(String status, bool te) => switch (status) {
      'asked' => askodoxWords(te, 'షాపు నిర్ణయం కోసం', 'Waiting for the shop'),
      'accepted' => askodoxWords(te, 'ఒప్పుకున్నారు', 'Accepted'),
      'declined' => askodoxWords(te, 'తీసుకోలేము', 'Declined'),
      'pickup' => askodoxWords(te, 'పికప్ వస్తోంది', 'Pickup on the way'),
      'received' => askodoxWords(te, 'షాపుకు చేరింది', 'At the shop'),
      'refunded' => askodoxWords(te, 'డబ్బు తిరిగి ఇచ్చారు', 'Refunded'),
      'cancelled' => askodoxWords(te, 'రద్దు చేశారు', 'Cancelled'),
      _ => status,
    };

LatLng? _pinOf(Object? place) {
  final lat = place is Map ? place['lat'] : null, lng = place is Map ? place['lng'] : null;
  return lat is num && lng is num && (lat != 0 || lng != 0) ? LatLng(lat.toDouble(), lng.toDouble()) : null;
}

class _ReturnTile extends StatelessWidget {
  const _ReturnTile({required this.r, required this.te, this.actions = const [], this.photo, this.place});
  final AskodoxJson r;
  final bool te;
  final List<Widget> actions;

  /// Shop side only: the way to the customer's door.
  final Widget? place;
  /// Shop side only: loads one of the customer's photos (base64).
  final Future<String?> Function(String pid)? photo;

  @override
  Widget build(BuildContext context) {
    final lines = askodoxPosList(r['lines']);
    final why = te ? '${r['why_te'] ?? ''}' : '${r['why_en'] ?? ''}';
    final reason = _reasons['${r['reason']}'];
    final status = '${r['status']}';
    final pickup = '${r['pickup_at'] ?? ''}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text('${r['shop'] ?? ''} · ${r['number'] ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.w800))),
            Text(askodoxReturnStatus(status, te),
                style: TextStyle(
                    color: status == 'declined' ? AskodoxLook.warnStrong : AskodoxLook.accentText,
                    fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 4),
          Text([for (final l in lines) '${l['name']} × ${((l['qty_milli'] as num? ?? 0) / 1000).toStringAsFixed(0)}'].join(', ')),
          if (reason != null) Text(te ? reason.$2 : askodoxInWords(reason.$1), style: TextStyle(color: AskodoxLook.muted)),
          if (r['bring_self'] == true)
            Text(askodoxWords(te, 'కస్టమర్ స్వయంగా తెస్తారు', 'Customer brings it'), style: TextStyle(color: AskodoxLook.muted))
          else if (pickup.length >= 16)
            Text('${askodoxWords(te, 'పికప్', 'Pickup')} ${pickup.substring(0, 10)} ${pickup.substring(11, 16)} · ${r['address'] ?? ''}',
                style: TextStyle(color: AskodoxLook.muted)),
          if (place != null) place!,
          if (why.isNotEmpty) Text(why, style: TextStyle(color: AskodoxLook.warnText)),
          if (askodoxReturnPhotoWord('${r['photo_verdict'] ?? ''}', te).isNotEmpty)
            Text(askodoxReturnPhotoWord('${r['photo_verdict']}', te),
                key: Key('askodoxReturnPhotoWord-${r['id']}'),
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: '${r['photo_verdict']}' == 'not_seen' ? AskodoxLook.warnText : AskodoxLook.accentText)),
          if ('${r['photo_note'] ?? ''}'.isNotEmpty)
            Text('${r['photo_note']}', style: TextStyle(color: AskodoxLook.muted)),
          if (r['from_bill_link'] == true)
            Text(askodoxWords(te, 'వాట్సాప్ బిల్లు లింక్ నుంచి అడిగారు', 'Asked from the WhatsApp bill link'),
                style: TextStyle(color: AskodoxLook.muted)),
          if (photo != null && r['photos'] is List && (r['photos'] as List).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 6, children: [
                for (final pid in (r['photos'] as List).map((e) => '$e'))
                  _ReturnPhotoThumb(key: Key('askodoxShopReturnPhoto-$pid'), load: () => photo!(pid)),
              ]),
            ),
          if (status == 'refunded')
            Text('${_rupees(r['refund_paise'])} · ${'${r['refund_method'] ?? ''}'.toUpperCase()}',
                style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.good)),
          if (actions.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 8, runSpacing: 8, children: actions)],
        ]),
      ),
    );
  }
}

class _ReturnPhotoThumb extends StatefulWidget {
  const _ReturnPhotoThumb({super.key, required this.load});
  final Future<String?> Function() load;

  @override
  State<_ReturnPhotoThumb> createState() => _ReturnPhotoThumbState();
}

class _ReturnPhotoThumbState extends State<_ReturnPhotoThumb> {
  late final Future<String?> _data = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _data,
        builder: (context, snap) {
          final b64 = snap.data;
          if (b64 == null || b64.isEmpty) {
            return SizedBox(
                width: 72, height: 72, child: Center(child: Icon(Icons.photo_outlined, color: AskodoxLook.muted)));
          }
          final bytes = base64Decode(b64);
          return GestureDetector(
            onTap: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)))),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(bytes, width: 72, height: 72, fit: BoxFit.cover)),
          );
        },
      );
}

// ============================================================================ customer
class AskodoxMyReturnsScreen extends ConsumerStatefulWidget {
  const AskodoxMyReturnsScreen({super.key, this.bill});

  /// Open straight on one bill's return form (from the bill page / the chat).
  final String? bill;

  @override
  ConsumerState<AskodoxMyReturnsScreen> createState() => _MyReturnsState();
}

class _MyReturnsState extends ConsumerState<AskodoxMyReturnsScreen> {
  List<AskodoxJson> _rows = const [];
  bool _loading = true;
  String _note = '';

  @override
  void initState() {
    super.initState();
    _load();
    final bill = widget.bill;
    if (bill != null && bill.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _newReturn(bill);
      });
    }
  }

  Future<void> _load() async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).myReturns();
      if (mounted) setState(() => _rows = askodoxPosList(out['returns']));
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickBill() async {
    final te = askodoxPosTe(context);
    List<AskodoxJson> bills = const [];
    try {
      bills = (await ref.read(askodoxPosRepositoryProvider).myBills())
          .where((b) => '${b['status']}' != 'cancelled')
          .toList();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
      return;
    }
    if (!mounted) return;
    if (bills.isEmpty) {
      setState(() => _note = askodoxWords(te, 'షాపులు మీకు పంపిన బిల్లు ఏదీ లేదు. షాపు ASKODOX బిల్లు మీ నంబర్‌కి పంపితే, ఇక్కడ రిటర్న్ అడగొచ్చు.', 'No bill from a shop yet. When a shop sends an ASKODOX bill to your number, you can ask for a return here.'));
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(12), children: [
          Text(askodoxWords(te, 'ఏ బిల్లు?', 'Which bill?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          for (final b in bills.take(30))
            ListTile(
              key: Key('askodoxReturnBill-${b['invoice_id']}'),
              title: Text('${b['shop']} · ${b['number']}'),
              subtitle: Text('${askodoxLocalDay(b['issued_at'])} · ${_rupees(b['total_paise'])}'),
              onTap: () => Navigator.of(context).pop('${b['invoice_id']}'),
            ),
        ]),
      ),
    );
    if (picked != null && mounted) await _newReturn(picked);
  }

  Future<void> _newReturn(String invoiceId) async {
    final te = askodoxPosTe(context);
    AskodoxJson opts;
    try {
      opts = await ref.read(askodoxPosRepositoryProvider).returnOptions(invoiceId);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
      return;
    }
    if (!mounted) return;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ReturnForm(opts: opts, te: te),
    );
    if (sent == true && mounted) await _load();
  }

  Future<void> _cancel(String id) async {
    try {
      await ref.read(askodoxPosRepositoryProvider).cancelReturn(id);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      key: const Key('askodoxMyReturns'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా రిటర్న్స్', 'My returns'))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('askodoxReturnNew'),
        onPressed: _pickBill,
        icon: const Icon(Icons.assignment_return_rounded),
        label: Text(askodoxWords(te, 'రిటర్న్ అడగండి', 'Ask for a return')),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
          AskodoxTeach(
            id: 'my-returns',
            te: te,
            child: Text(
                askodoxWords(te, 'ఏ సమయంలో అయినా అడగండి — రాత్రి కూడా. షాపు నియమాలు ఉంటే వెంటనే జవాబు; పికప్ మీరు చెప్పిన సమయానికి.', 'Ask any time, even at night. Shop rules answer at once; pickup comes at the time you choose.'),
                style: TextStyle(color: AskodoxLook.muted)),
          ),
          const SizedBox(height: 12),
          if (_note.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_note, key: const Key('askodoxReturnNote'), style: TextStyle(color: AskodoxLook.warnText))),
          if (_loading) const AskodoxPageLoading(),
          if (!_loading && _rows.isEmpty)
            Text(askodoxWords(te, 'ఇంకా రిటర్న్స్ లేవు.', 'No returns yet.'), style: TextStyle(color: AskodoxLook.muted)),
          for (final r in _rows)
            _ReturnTile(r: r, te: te, actions: [
              if ('${r['status']}' == 'asked' || '${r['status']}' == 'accepted')
                OutlinedButton(
                    key: Key('askodoxReturnCancel-${r['id']}'),
                    onPressed: () => _cancel('${r['id']}'),
                    child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
            ]),
        ]),
      ),
    );
  }
}

class _ReturnForm extends ConsumerStatefulWidget {
  const _ReturnForm({required this.opts, required this.te});
  final AskodoxJson opts;
  final bool te;

  @override
  ConsumerState<_ReturnForm> createState() => _ReturnFormState();
}

class _ReturnFormState extends ConsumerState<_ReturnForm> {
  final _picked = <int>{};
  String _reason = '';
  String _when = 'now';
  bool _bring = false;
  final _address = TextEditingController();
  LatLng? _at;

  /// The place this bill was delivered to, as the form filled it.
  String _filled = '';
  bool _busy = false;
  String _note = '';
  final _photos = <String>[];

  @override
  void initState() {
    super.initState();
    final place = widget.opts['place'];
    if (place is! Map) return;
    _filled = _address.text = '${place['address'] ?? ''}'.trim();
    _at = _pinOf(place);
  }

  Future<void> _pointed(LatLng? at) async {
    if (at != null && askodoxMaybeOtherPlace(filled: _filled, words: _address.text, before: _at, at: at)) {
      final got = await askodoxAskFilledAddress(context, words: _address.text, at: at, te: widget.te, title: _mapTitle);
      if (got == null || !mounted) return;
      setState(() {
        _address.text = got.$1;
        _at = got.$2;
      });
      return;
    }
    setState(() => _at = at);
  }

  String get _mapTitle => askodoxWords(widget.te, 'ఎక్కడికి వచ్చి తీసుకోవాలి?', 'Where to pick it up?');

  Future<void> _addPhoto(bool camera) async {
    if (_photos.length >= askodoxReturnPhotoMax) return;
    final b64 = await askodoxReturnPhotoPicker(camera);
    if (b64 != null && b64.isNotEmpty && mounted) setState(() => _photos.add(b64));
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final te = widget.te;
    if (_picked.isEmpty || _reason.isEmpty || (!_bring && _address.text.trim().length < 6)) {
      setState(() => _note = askodoxWords(te, 'వస్తువు, కారణం, అడ్రస్ (లేదా "నేనే తెస్తాను") ఎంచుకోండి.', 'Choose the item, why, and the address (or "I will bring it").'));
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).askReturn({
        'invoice_id': widget.opts['invoice_id'],
        'lines': [for (final n in _picked) {'line_no': n}],
        'reason': _reason,
        'when': _when,
        'address': _address.text.trim().length > 200 ? _address.text.trim().substring(0, 200) : _address.text.trim(),
        if (!_bring && _at != null) ...{'lat': _at!.latitude, 'lng': _at!.longitude},
        'bring_self': _bring,
        if (_photos.isNotEmpty) 'photos': _photos,
      });
      if (mounted) Navigator.of(context).pop(true);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final lines = askodoxPosList(widget.opts['lines']);
    final likely = '${widget.opts['likely'] ?? ''}';
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(askodoxWords(te, 'ఏవి తిరిగి ఇవ్వాలి?', 'What goes back?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            for (final l in lines)
              CheckboxListTile(
                key: Key('askodoxReturnLine-${l['line_no']}'),
                value: _picked.contains((l['line_no'] as num?)?.toInt()),
                onChanged: l['never'] == true
                    ? null
                    : (v) => setState(() {
                          final n = (l['line_no'] as num).toInt();
                          if (v == true) {
                            _picked.add(n);
                          } else {
                            _picked.remove(n);
                          }
                        }),
                title: Text('${l['name']}'),
                subtitle: Text(l['never'] == true
                    ? (askodoxWords(te, 'ఈ షాపు ఇది తిరిగి తీసుకోదు', 'This shop does not take this back'))
                    : _rupees(l['amount_paise'])),
              ),
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'ఎందుకు?', 'Why?'), style: const TextStyle(fontWeight: FontWeight.w800)),
            Wrap(spacing: 8, children: [
              for (final e in _reasons.entries)
                ChoiceChip(
                    key: Key('askodoxReturnReason-${e.key}'),
                    label: Text(te ? e.value.$2 : askodoxInWords(e.value.$1)),
                    selected: _reason == e.key,
                    onSelected: (_) => setState(() => _reason = e.key)),
            ]),
            const SizedBox(height: 8),
            Text(askodoxWords(te, '📷 ఫోటో (ఉంటే షాపు త్వరగా నిర్ణయిస్తుంది)', '📷 Photo (helps the shop decide fast)'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (var i = 0; i < _photos.length; i++)
                Stack(children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(base64Decode(_photos[i]), width: 64, height: 64, fit: BoxFit.cover)),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: InkWell(
                      key: Key('askodoxReturnPhotoRemove-$i'),
                      onTap: () => setState(() => _photos.removeAt(i)),
                      child: Icon(Icons.cancel, size: 20, color: AskodoxLook.warnStrong),
                    ),
                  ),
                ]),
              if (_photos.length < askodoxReturnPhotoMax) ...[
                OutlinedButton.icon(
                    key: const Key('askodoxReturnPhotoCamera'),
                    onPressed: () => _addPhoto(true),
                    icon: const Icon(Icons.photo_camera_rounded),
                    label: Text(askodoxWords(te, 'కెమెరా', 'Camera'))),
                OutlinedButton.icon(
                    key: const Key('askodoxReturnPhotoGallery'),
                    onPressed: () => _addPhoto(false),
                    icon: const Icon(Icons.photo_library_rounded),
                    label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery'))),
              ],
            ]),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('askodoxReturnBringSelf'),
              contentPadding: EdgeInsets.zero,
              value: _bring,
              onChanged: (v) => setState(() => _bring = v),
              title: Text(askodoxWords(te, 'నేనే షాపుకి తెస్తాను', 'I will bring it to the shop')),
            ),
            if (!_bring) ...[
              Text(askodoxWords(te, 'ఎప్పుడు తీసుకెళ్ళాలి?', 'When to pick up?'), style: const TextStyle(fontWeight: FontWeight.w800)),
              Wrap(spacing: 8, children: [
                for (final e in _whens.entries)
                  ChoiceChip(
                      key: Key('askodoxReturnWhen-${e.key}'),
                      label: Text(te ? e.value.$2 : askodoxInWords(e.value.$1)),
                      selected: _when == e.key,
                      onSelected: (_) => setState(() => _when = e.key)),
              ]),
              const SizedBox(height: 8),
              AskodoxPlaceRow(
                boxKey: const Key('askodoxReturnAddress'),
                mapKey: const Key('askodoxReturnMap'),
                controller: _address,
                point: _at,
                onPoint: (at) => unawaited(_pointed(at)),
                te: te,
                label: askodoxWords(te, 'పికప్ అడ్రస్', 'Pickup address'),
                title: _mapTitle,
              ),
              const SizedBox(height: 8),
            ],
            if (likely == 'accepted' || likely == 'asked')
              Text(
                  likely == 'accepted'
                      ? (askodoxWords(te, 'షాపు నియమాల ప్రకారం వెంటనే అంగీకారం వస్తుంది.', 'The shop\'s rules will accept this at once.'))
                      : (askodoxWords(te, 'షాపు యజమాని అవును / కాదు చెబుతారు.', 'The shop owner will say yes or no.')),
                  style: TextStyle(color: AskodoxLook.muted)),
            if (_note.isNotEmpty) Text(_note, style: TextStyle(color: AskodoxLook.warnText)),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('askodoxReturnSend'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy ? null : _send,
              child: Text(askodoxWords(te, 'రిటర్న్ పంపు', 'Send return')),
            ),
          ]),
        ),
      ),
    );
  }
}

// ============================================================================ shop
class AskodoxShopReturnsScreen extends ConsumerStatefulWidget {
  const AskodoxShopReturnsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopReturnsScreen> createState() => _ShopReturnsState();
}

class _ShopReturnsState extends ConsumerState<AskodoxShopReturnsScreen> {
  List<AskodoxJson> _rows = const [];
  AskodoxJson? _rules;
  bool _loading = true;
  String _note = '';
  final _say = TextEditingController();

  /// The one return whose map is open (one map on a page).
  String _mapOf = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _say.dispose();
    super.dispose();
  }

  /// The customer's door, only while somebody of the shop still has to go there.
  Widget? _door(AskodoxJson r, bool te) {
    if (r['bring_self'] == true || !const {'asked', 'accepted', 'pickup'}.contains('${r['status']}')) return null;
    final id = '${r['id']}', words = '${r['address'] ?? ''}'.trim(), at = _pinOf(r), open = _mapOf == id;
    if (at == null && words.isEmpty) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (at != null && open) ...[
        const SizedBox(height: 6),
        AskodoxStillMap(key: Key('askodoxShopReturnMap-$id'), at: at, semantics: askodoxWords(te, 'కస్టమర్ ఇల్లు మ్యాప్‌లో', 'The customer\'s place on the map')),
      ],
      Wrap(spacing: 8, children: [
        if (at != null)
          TextButton.icon(
            key: Key('askodoxShopReturnPlace-$id'),
            onPressed: () => setState(() => _mapOf = open ? '' : id),
            icon: const Icon(Icons.map_outlined, size: 20),
            label: Text(open ? askodoxWords(te, 'మ్యాప్ మూసేయి', 'Close the map') : askodoxWords(te, 'మ్యాప్‌లో చూడు', 'See it on the map')),
          ),
        TextButton.icon(
          key: Key('askodoxShopReturnWay-$id'),
          onPressed: () => unawaited(askodoxOpenWay(context, lat: at?.latitude, lng: at?.longitude, words: words)),
          icon: const Icon(Icons.directions_rounded, size: 20),
          label: Text(askodoxWords(te, 'దారి చూపించు', 'Way there')),
        ),
      ]),
    ]);
  }

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Future<void> _load() async {
    try {
      final out = await _repo.shopReturns(widget.businessId);
      if (mounted) {
        setState(() {
          _rows = askodoxPosList(out['returns']);
          _rules = out['rules'] is Map ? askodoxPosMap(out['rules']) : null;
        });
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _act(Future<Object?> Function() call) async {
    try {
      await call();
      if (mounted) setState(() => _note = '');
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    }
  }

  Future<void> _received(String rid) async {
    final te = askodoxPosTe(context);
    final method = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
              padding: const EdgeInsets.all(16),
              child: Text(askodoxWords(te, 'డబ్బు ఎలా తిరిగి ఇచ్చారు?', 'How did the money go back?'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          for (final m in const [('cash', 'Cash', 'క్యాష్'), ('upi', 'UPI', 'UPI'), ('bank_transfer', 'Bank', 'బ్యాంక్')])
            ListTile(
                key: Key('askodoxShopReturnRefund-${m.$1}'),
                title: Text(te ? m.$3 : askodoxInWords(m.$2)),
                onTap: () => Navigator.of(context).pop(m.$1)),
        ]),
      ),
    );
    if (method != null) await _act(() => _repo.shopReturnReceived(widget.businessId, rid, method));
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final rules = _rules;
    final rulesLine = rules == null
        ? (askodoxWords(te, 'నియమాలు లేవు: ప్రతి రిటర్న్‌కి మీరే అవును / కాదు చెబుతారు.', 'No rules yet: you say yes / no to each return.'))
        : (rules['enabled'] == false
            ? (askodoxWords(te, 'రిటర్న్స్ ఆపారు.', 'Returns are off.'))
            : [
                if (rules['days'] != null) te ? '${rules['days']} రోజుల్లో రిటర్న్' : askodoxFill('Returns within {0} days', [rules['days']]),
                if ('${rules['never'] ?? ''}'.isNotEmpty) te ? 'తీసుకోనివి: ${rules['never']}' : askodoxFill('Never: {0}', [rules['never']]),
              ].join(' · '));
    return Scaffold(
      key: const Key('askodoxShopReturns'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'రిటర్న్స్', 'Returns'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'మీ రిటర్న్ నియమాలు', 'Your return rules'), style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(rulesLine, key: const Key('askodoxShopReturnRules'), style: TextStyle(color: AskodoxLook.muted)),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('askodoxShopReturnSay'),
                  controller: _say,
                  decoration: InputDecoration(
                    hintText: askodoxWords(te, 'ఉదా: 7 రోజుల్లో రిటర్న్ / కూరగాయలు రిటర్న్ లేదు', 'e.g. returns within 7 days / no returns on vegetables'),
                    suffixIcon: IconButton(
                      key: const Key('askodoxShopReturnSaySend'),
                      tooltip: askodoxIconTip(Icons.send_rounded),
                      icon: const Icon(Icons.send_rounded),
                      onPressed: () {
                        final text = _say.text.trim();
                        if (text.isEmpty) return;
                        _say.clear();
                        _act(() => _repo.shopReturnRulesSay(widget.businessId, text));
                      },
                    ),
                  ),
                ),
                AskodoxGuessChips(box: _say, te: te, guesses: const [
                  ('7 రోజుల్లో రిటర్న్', 'returns within 7 days'),
                  ('కూరగాయలు రిటర్న్ లేదు', 'no returns on vegetables'),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          if (_note.isNotEmpty) Text(_note, style: TextStyle(color: AskodoxLook.warnText)),
          if (_loading) const AskodoxPageLoading(),
          if (!_loading && _rows.isEmpty)
            Text(askodoxWords(te, 'రిటర్న్స్ ఏవీ లేవు.', 'No returns.'), style: TextStyle(color: AskodoxLook.muted)),
          for (final r in _rows)
            _ReturnTile(
                r: r,
                te: te,
                place: _door(r, te),
                photo: (pid) async {
                  try {
                    final out = await _repo.shopReturnPhoto(widget.businessId, '${r['id']}', pid);
                    return '${out['image_base64'] ?? ''}';
                  } catch (_) {
                    return null;
                  }
                },
                actions: [
              if ('${r['status']}' == 'asked') ...[
                FilledButton(
                    key: Key('askodoxShopReturnYes-${r['id']}'),
                    onPressed: () => _act(() => _repo.shopReturnDecide(widget.businessId, '${r['id']}', true)),
                    child: Text(askodoxWords(te, 'ఒప్పుకుంటాను', 'I accept'))),
                OutlinedButton(
                    key: Key('askodoxShopReturnNo-${r['id']}'),
                    onPressed: () => _act(() => _repo.shopReturnDecide(widget.businessId, '${r['id']}', false)),
                    child: Text(askodoxWords(te, 'తీసుకోలేము', 'We cannot take it'))),
              ],
              if ('${r['status']}' == 'accepted' && r['bring_self'] != true)
                FilledButton(
                    key: Key('askodoxShopReturnPickup-${r['id']}'),
                    onPressed: () => _act(() => _repo.shopReturnPickup(widget.businessId, '${r['id']}')),
                    child: Text(askodoxWords(te, 'పికప్ పంపు', 'Send pickup'))),
              if ('${r['status']}' == 'accepted' || '${r['status']}' == 'pickup')
                OutlinedButton(
                    key: Key('askodoxShopReturnReceived-${r['id']}'),
                    onPressed: () => _received('${r['id']}'),
                    child: Text(askodoxWords(te, 'అందింది, డబ్బు ఇచ్చాను', 'Received, refunded'))),
            ]),
        ]),
      ),
    );
  }
}
