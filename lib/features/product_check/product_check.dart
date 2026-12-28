import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Product check (owner 2026-12-05, problem 2 of the e-commerce list: "original or duplicate?"). 2-3 photos of a packed
/// product -> what the label carries, warning signs, expiry from the printed date, how to verify with the brand. The
/// answer is "looks right" / "doubt" / "not clear" -- never genuine / fake. Photos are never kept.

const askodoxProductCheckKinds = ['front', 'back', 'barcode'];

String askodoxProductCheckVerdict(String verdict, bool te) => switch (verdict) {
      'looks_ok' => askodoxWords(te, '✓ చూసినంత వరకు సరిగ్గా ఉంది', '✓ Looks right as far as photos show'),
      'doubt' => askodoxWords(te, '⚠️ అనుమానం — వాడే ముందు చెక్ చేయండి', '⚠️ Doubt -- check before using'),
      _ => askodoxWords(te, 'ఫోటోలు స్పష్టంగా లేవు', 'Photos not clear enough'),
    };

String askodoxProductCheckName(String id, bool te) => switch (id) {
      'label_complete' => askodoxWords(te, 'లేబుల్‌లో అన్నీ ఉన్నాయా (తయారీదారు, బ్యాచ్, తేదీలు, MRP)', 'Label complete (maker, batch, dates, MRP)'),
      'print_quality' => askodoxWords(te, 'ప్రింట్ (స్పెల్లింగ్, మసక, లోగో)', 'Print (spelling, smudges, logo)'),
      'seal' => askodoxWords(te, 'సీల్ సరిగ్గా ఉందా', 'Seal intact'),
      'licence' => askodoxWords(te, 'లైసెన్స్ / FSSAI నంబర్', 'Licence / FSSAI number'),
      'barcode_match' => askodoxWords(te, 'బార్‌కోడ్', 'Barcode'),
      _ => id,
    };

class AskodoxProductCheckScreen extends ConsumerStatefulWidget {
  const AskodoxProductCheckScreen({super.key});

  @override
  ConsumerState<AskodoxProductCheckScreen> createState() => _ProductCheckState();
}

class _ProductCheckState extends ConsumerState<AskodoxProductCheckScreen> {
  final Map<String, ({Uint8List bytes, String mime})> _photos = {};
  bool _checking = false;
  String _note = '';
  Map<String, dynamic>? _result;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  Future<void> _take(String kind) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    if (picked.first.bytes.length > 4400000) {
      setState(() => _note = askodoxWords(te, 'ఫోటో చాలా పెద్దది.', 'That photo is too large.'));
      return;
    }
    setState(() {
      _photos[kind] = (bytes: picked.first.bytes, mime: picked.first.mimeType);
      _result = null;
      _note = '';
    });
  }

  Future<void> _check() async {
    final te = _te;
    setState(() => _checking = true);
    Map<String, dynamic>? result;
    var note = '';
    try {
      result = await ref.read(askodoxPosRepositoryProvider).productCheck([
        for (final kind in askodoxProductCheckKinds)
          if (_photos[kind] != null) {'kind': kind, 'data': base64Encode(_photos[kind]!.bytes), 'mime': _photos[kind]!.mime},
      ]);
    } on AskodoxPosException catch (e) {
      note = e.detail == 'AI_CREDITS_LOW' ? (askodoxWords(te, 'AI Credits అయిపోయాయి.', 'AI Credits are used up.')) : e.message(te);
    } catch (_) {
      note = askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.');
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = result;
      _note = note;
    });
  }

  Widget _slot(String kind, bool te) {
    final photo = _photos[kind];
    final label = switch (kind) {
      'front' => askodoxWords(te, 'ముందు వైపు', 'Front'),
      'back' => askodoxWords(te, 'వెనుక లేబుల్ (చిన్న అక్షరాలు) — తప్పనిసరి', 'Back label (small print) -- needed'),
      _ => askodoxWords(te, 'బార్‌కోడ్', 'Barcode'),
    };
    return Card(
      key: Key('askodoxProductCheckSlot-$kind'),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: photo == null
            ? Icon(Icons.photo_camera_rounded, color: AskodoxLook.accentText)
            : ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(photo.bytes, width: 48, height: 48, fit: BoxFit.cover)),
        title: Text(label),
        trailing: Icon(photo == null ? Icons.add_a_photo_outlined : Icons.check_circle, color: photo == null ? AskodoxLook.muted : AskodoxLook.good),
        onTap: () => _take(kind),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final r = _result;
    final exp = r?['expiry'] is Map ? Map<String, dynamic>.from(r!['expiry'] as Map) : const <String, dynamic>{};
    return Scaffold(
      key: const Key('askodoxProductCheck'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'వస్తువు చెక్', 'Product check'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(askodoxWords(te, 'అసలా నకిలీనా అని ఫోన్ ఖచ్చితంగా చెప్పలేదు. లేబుల్, సీల్, తేదీ చూసి అనుమానాలు చెబుతుంది.', 'A phone cannot prove a product is real. It reads the label, seal and dates and tells you what looks off.'),
            style: TextStyle(color: AskodoxLook.muted)),
        const SizedBox(height: 12),
        for (final kind in askodoxProductCheckKinds) _slot(kind, te),
        FilledButton(
          key: const Key('askodoxProductCheckGo'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: _checking || !_photos.containsKey('back') ? null : _check,
          child: Text(_checking ? (askodoxWords(te, 'చూస్తోంది…', 'Checking…')) : (askodoxWords(te, 'చెక్ చేయి', 'Check'))),
        ),
        if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_note, style: TextStyle(color: AskodoxLook.warnText))),
        if (r != null) ...[
          const SizedBox(height: 16),
          Text(askodoxProductCheckVerdict('${r['verdict']}', te),
              key: const Key('askodoxProductCheckVerdict'),
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w900, color: '${r['verdict']}' == 'doubt' ? AskodoxLook.warnStrong : AskodoxLook.accentText)),
          if ('${r['brand'] ?? ''}${r['product'] ?? ''}'.isNotEmpty) Text('${r['brand'] ?? ''} ${r['product'] ?? ''}'.trim()),
          if (exp['state'] == 'expired')
            Text(te ? '⛔ గడువు తీరింది (${exp['until']}) — వాడకండి' : askodoxFill('⛔ Expired ({0}) -- do not use', [exp['until']]),
                style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w800))
          else if (exp['state'] == 'ok')
            Text(te ? 'గడువు: ${exp['until']}' : askodoxFill('Use by: {0}', [exp['until']])),
          const SizedBox(height: 8),
          for (final c in (r['checks'] as List? ?? const []).whereType<Map>())
            Text('${c['state'] == 'pass' ? '✓' : c['state'] == 'fail' ? '✗' : '?'}  ${askodoxProductCheckName('${c['id']}', te)}'),
          for (final n in (r['notes'] as List? ?? const [])) Text('• $n', style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          Text(askodoxWords(te, 'ఇలా ఖచ్చితంగా చెక్ చేయండి', 'How to be sure'), style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final v in (r[te ? 'verify_te' : 'verify_en'] as List? ?? const [])) Text('• $v'),
        ],
      ]),
    );
  }
}
