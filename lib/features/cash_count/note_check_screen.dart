import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../pos/data/pos_repository.dart';
import 'note_check_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// Note check (owner 2026-12-01): ONE note in 3 photos (flat, tilted, against light) + an optional UV torch photo ->
/// which RBI security marks were seen. The answer is "looks right" / "doubt" / "not clear" -- never genuine / fake.
/// Photos are never kept.
class AskodoxNoteCheckScreen extends ConsumerStatefulWidget {
  const AskodoxNoteCheckScreen({super.key});

  @override
  ConsumerState<AskodoxNoteCheckScreen> createState() => _AskodoxNoteCheckScreenState();
}

class _AskodoxNoteCheckScreenState extends ConsumerState<AskodoxNoteCheckScreen> {
  final Map<String, ({Uint8List bytes, String mime})> _photos = {};
  bool _checking = false;
  String _note = '';
  Map<String, dynamic>? _result;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  bool get _ready => _photos.containsKey('flat') && _photos.length >= 2;

  Future<void> _take(String kind) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    final photo = picked.first;
    if (photo.bytes.length > 4400000) {
      setState(() => _note = askodoxWords(te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() {
      _photos[kind] = (bytes: photo.bytes, mime: photo.mimeType);
      _result = null;
      _note = '';
    });
  }

  Future<void> _check() async {
    final te = _te;
    setState(() {
      _checking = true;
      _note = '';
    });
    Map<String, dynamic>? result;
    var note = '';
    try {
      result = await ref.read(askodoxPosRepositoryProvider).noteCheck([
        for (final kind in askodoxNoteCheckKinds)
          if (_photos[kind] != null) {'kind': kind, 'data': base64Encode(_photos[kind]!.bytes), 'mime': _photos[kind]!.mime},
      ]);
    } on AskodoxPosException catch (e) {
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి.', 'AI Credits are used up.'))
          : (askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.'));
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

  Widget _step(String kind, bool te) {
    final photo = _photos[kind];
    return Container(
      key: Key('askodoxNoteStep-$kind'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 56,
            height: 56,
            child: photo == null
                ? ColoredBox(color: AskodoxLook.raised, child: Icon(Icons.photo_camera_outlined, color: AskodoxLook.muted))
                : Image.memory(photo.bytes, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxNoteStepTitle(kind, te), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(askodoxNoteStepText(kind, te), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          ]),
        ),
        IconButton(
          key: Key('askodoxNoteTake-$kind'),
          tooltip: askodoxWords(te, 'ఫోటో తీయండి', 'Take photo'),
          onPressed: _checking ? null : () => _take(kind),
          icon: Icon(photo == null ? Icons.add_a_photo_outlined : Icons.refresh),
        ),
      ]),
    );
  }

  Widget _resultCard(Map<String, dynamic> out, bool te) {
    final verdict = '${out['verdict'] ?? 'unclear'}';
    final value = out['value'] is num ? (out['value'] as num).toInt() : 0;
    final checks = [for (final c in (out['checks'] is List ? out['checks'] as List : const [])) if (c is Map) c];
    final bg = verdict == 'doubt' ? AskodoxLook.raised : AskodoxLook.cardA;
    return Container(
      key: const Key('askodoxNoteResult'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18), border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (value > 0) Text('₹$value', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        Text(askodoxNoteVerdictText(verdict, te),
            key: Key('askodoxNoteVerdict-$verdict'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final c in checks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(
                  width: 24,
                  child: Text(askodoxNoteStateMark('${c['state']}'),
                      style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: c['state'] == 'pass' ? AskodoxLook.good : AskodoxLook.accentText))),
              Expanded(child: Text(askodoxNoteCheckName('${c['id']}', te))),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final result = _result;
    return Scaffold(
      key: const Key('askodoxNoteCheck'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నోటు చెక్', 'Currency note check'))),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), children: [
              AskodoxTeach(
                id: 'note-check',
                te: te,
                child: Text(
                    askodoxWords(te, 'ఒక్క నోటు, 3 ఫోటోలు. RBI చెప్పిన గుర్తులు కనిపిస్తున్నాయో చూస్తాను.', 'One note, 3 photos. I look for the marks the RBI lists.'),
                    style: TextStyle(color: AskodoxLook.muted)),
              ),
              const SizedBox(height: 12),
              for (final kind in askodoxNoteCheckKinds) _step(kind, te),
              if (_note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_note, key: const Key('askodoxNoteNote'), style: TextStyle(color: AskodoxLook.accentText)),
                ),
              if (result != null) _resultCard(result, te),
              const SizedBox(height: 10),
              Text(
                  askodoxWords(te, 'ఫోటోలు ఎక్కడా సేవ్ అవ్వవు. ఫోన్ మాగ్నెటిక్ / ఇన్‌ఫ్రారెడ్ గుర్తులు చదవలేదు — అనుమానం ఉంటే బ్యాంక్ మెషిన్ లెక్కే ఫైనల్.', 'Photos are never kept. A phone cannot read magnetic / infra-red marks; when in doubt, the bank machine decides.'),
                  style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: FilledButton.icon(
              key: const Key('askodoxNoteCheckRun'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _ready && !_checking ? _check : null,
              icon: _checking
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Icon(Icons.verified_outlined),
              label: Text(_checking ? (askodoxWords(te, 'చూస్తోంది…', 'Checking…')) : (askodoxWords(te, 'చెక్ చేయి', 'Check'))),
            ),
          ),
        ]),
      ),
    );
  }
}
