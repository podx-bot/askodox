import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../pos/data/pos_repository.dart';
import 'cash_count_logic.dart';
import 'cash_count_store.dart';

/// Cash count (owner 2026-12-01, design canvas "ASKODOX క్యాష్ లెక్క"): a photo of notes / coins spread out -> how many
/// of each value and the total -> fix by hand with - / + -> share the slip on WhatsApp or keep it on this phone.
/// More money? Take another photo: it is ADDED to the count. The photo is never kept.
class AskodoxCashCountScreen extends ConsumerStatefulWidget {
  const AskodoxCashCountScreen({super.key, this.startPhoto = ''});

  /// 'camera' / 'gallery': open straight on the photo picker (from the chat).
  final String startPhoto;

  @override
  ConsumerState<AskodoxCashCountScreen> createState() => _AskodoxCashCountScreenState();
}

class _AskodoxCashCountScreenState extends ConsumerState<AskodoxCashCountScreen> {
  List<AskodoxCashLine> _lines = const [];
  List<String> _hints = const [];
  bool _reading = false;
  String _note = '';
  String _slipId = '';

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    final first = widget.startPhoto;
    if (first == 'camera' || first == 'gallery') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fromPhoto(first);
      });
    }
  }

  Future<void> _fromPhoto(String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    final photo = picked.first;
    if (photo.bytes.length > 4400000) {
      setState(() => _note = te ? 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.' : 'That photo is too large. Use a smaller one.');
      return;
    }
    setState(() {
      _reading = true;
      _note = '';
    });
    var note = '';
    var hints = <String>[];
    var added = <AskodoxCashLine>[];
    try {
      final out = await ref
          .read(askodoxPosRepositoryProvider)
          .cashCountRead({'data': base64Encode(photo.bytes), 'mime': photo.mimeType});
      added = askodoxCashLinesFrom(out['lines']);
      hints = [for (final h in (out['hints'] is List ? out['hints'] as List : const [])) '$h'];
      if (added.isEmpty && !hints.contains('not_money')) {
        note = te ? 'లెక్క చదవలేకపోయాను. నోట్లు విడివిడిగా పరిచి మళ్ళీ తీయండి.' : 'Could not count that. Spread the notes apart and try again.';
      }
    } on AskodoxPosException catch (e) {
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (te ? 'AI Credits అయిపోయాయి. - / + తో చేత్తో లెక్క వేయండి.' : 'AI Credits are used up. Count by hand with - / +.')
          : (te ? 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.' : 'Network problem. Try again.');
    } catch (_) {
      note = te ? 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.' : 'Network problem. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _note = note;
      _hints = hints;
      _lines = askodoxCashMerge(_lines, added);
      if (added.isNotEmpty) _slipId = '';
    });
    if (added.isNotEmpty) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxCashSpoken(_lines, te), te ? 'te' : 'en'));
    }
  }

  void _set(String kind, int value, int count) => setState(() {
        _lines = askodoxCashSet(_lines, kind, value, count < 0 ? 0 : count);
        _slipId = '';
      });

  Future<void> _addByHand() async {
    final te = _te;
    final picked = await showModalBottomSheet<AskodoxCashLine>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(te ? 'నోట్లు' : 'Notes', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final v in askodoxCashNoteValues)
                  ActionChip(
                      key: Key('askodoxCashAdd-note-$v'),
                      label: Text(askodoxCashRupees(v * 100)),
                      onPressed: () => Navigator.of(context).pop(AskodoxCashLine(kind: 'note', value: v, count: 1))),
              ]),
              const SizedBox(height: 14),
              Text(te ? 'నాణేలు' : 'Coins', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final v in askodoxCashCoinValues)
                  ActionChip(
                      key: Key('askodoxCashAdd-coin-$v'),
                      label: Text(askodoxCashRupees(v * 100)),
                      onPressed: () => Navigator.of(context).pop(AskodoxCashLine(kind: 'coin', value: v, count: 1))),
              ]),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lines = askodoxCashMerge(_lines, [picked]);
      _slipId = '';
    });
  }

  Future<void> _share() async {
    final te = _te;
    final now = ref.read(askodoxCashClockProvider)();
    await ref.read(askodoxShareTextProvider)(askodoxCashSlipText(_lines, te, now), subject: te ? 'క్యాష్ లెక్క' : 'Cash count');
  }

  Future<void> _save() async {
    final te = _te;
    final now = ref.read(askodoxCashClockProvider)();
    final id = _slipId.isNotEmpty ? _slipId : 'c${now.microsecondsSinceEpoch}';
    await ref.read(askodoxCashSlipsProvider.notifier).save(AskodoxCashSlip(id: id, at: now.toIso8601String(), lines: _lines));
    if (!mounted) return;
    setState(() {
      _slipId = id;
      _note = te ? 'ఈ ఫోన్‌లో సేవ్ అయింది.' : 'Saved on this phone.';
    });
  }

  Future<void> _openSaved() async {
    final te = _te;
    final slip = await showModalBottomSheet<AskodoxCashSlip>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Consumer(builder: (context, ref, _) {
        final slips = ref.watch(askodoxCashSlipsProvider);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
            child: slips.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(te ? 'ఇంకా ఏదీ సేవ్ చేయలేదు.' : 'Nothing saved yet.', style: const TextStyle(color: AskodoxLook.muted)))
                : ListView(shrinkWrap: true, children: [
                    for (final s in slips)
                      ListTile(
                        key: Key('askodoxCashSlip-${s.id}'),
                        title: Text(askodoxCashRupees(askodoxCashTotalPaise(s.lines)),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures)),
                        subtitle: Text(
                            '${askodoxCashWhen(DateTime.tryParse(s.at) ?? DateTime(2000))} · ${askodoxCashPieces(s.lines)} ${te ? 'పీసులు' : 'pieces'}'),
                        trailing: IconButton(
                          tooltip: te ? 'తీసేయి' : 'Remove',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => ref.read(askodoxCashSlipsProvider.notifier).remove(s.id),
                        ),
                        onTap: () => Navigator.of(context).pop(s),
                      ),
                  ]),
          ),
        );
      }),
    );
    if (slip == null || !mounted) return;
    setState(() {
      _lines = slip.lines;
      _slipId = slip.id;
      _hints = const [];
      _note = '';
    });
  }

  Widget _line(AskodoxCashLine l, bool te) {
    final name = '${askodoxCashRupees(l.value * 100)}${l.kind == 'coin' ? (te ? ' నాణెం' : ' coin') : ''}';
    return Container(
      key: Key('askodoxCashLine-${l.kind}-${l.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Row(children: [
        Expanded(
            child: Text(name,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures))),
        IconButton(
            key: Key('askodoxCashMinus-${l.kind}-${l.value}'),
            tooltip: te ? 'ఒకటి తక్కువ' : 'One less',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () => _set(l.kind, l.value, l.count - 1)),
        SizedBox(
            width: 40,
            child: Text('${l.count}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures))),
        IconButton(
            key: Key('askodoxCashPlus-${l.kind}-${l.value}'),
            tooltip: te ? 'ఒకటి ఎక్కువ' : 'One more',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _set(l.kind, l.value, l.count + 1)),
        SizedBox(
            width: 86,
            child: Text(askodoxCashRupees(l.amountPaise),
                textAlign: TextAlign.right,
                style: const TextStyle(color: AskodoxLook.muted, fontFeatures: AskodoxLook.figures))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final total = askodoxCashTotalPaise(_lines);
    final pieces = askodoxCashPieces(_lines);
    final hasCount = _lines.isNotEmpty;
    final saved = ref.watch(askodoxCashSlipsProvider).length;
    return Scaffold(
      key: const Key('askodoxCashCount'),
      appBar: AppBar(
        title: Text(te ? 'క్యాష్ లెక్క' : 'Cash count'),
        actions: [
          IconButton(
            key: const Key('askodoxCashNoteCheck'),
            tooltip: te ? 'నోటు చెక్' : 'Note check',
            onPressed: () => context.push('/me/note-check'),
            icon: const Icon(Icons.verified_outlined),
          ),
          TextButton.icon(
            key: const Key('askodoxCashSaved'),
            onPressed: _openSaved,
            icon: const Icon(Icons.history),
            label: Text(te ? 'సేవ్ ($saved)' : 'Saved ($saved)'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: AskodoxLook.cardA,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AskodoxLook.line)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Text(
                        hasCount
                            ? '$pieces ${te ? 'పీసులు' : 'pieces'}'
                            : (te ? 'నోట్లు టేబుల్ మీద విడివిడిగా పరిచి ఫోటో తీయండి.' : 'Spread the notes apart on a table and take a photo.'),
                        style: const TextStyle(color: AskodoxLook.muted)),
                  ),
                  Text(askodoxCashRupees(total),
                      key: const Key('askodoxCashTotal'),
                      style: const TextStyle(
                          fontSize: 30, fontWeight: FontWeight.w900, color: AskodoxLook.accentText, fontFeatures: AskodoxLook.figures)),
                ]),
              ),
              if (_reading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(children: [
                    const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    const SizedBox(width: 12),
                    Text(te ? 'లెక్క పెడుతోంది…' : 'Counting…'),
                  ]),
                ),
              for (final h in _hints)
                if (askodoxCashHintText(h, te).isNotEmpty)
                  Container(
                    key: Key('askodoxCashHint-$h'),
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(14)),
                    child: Text(askodoxCashHintText(h, te)),
                  ),
              if (_note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_note, key: const Key('askodoxCashNote'), style: const TextStyle(color: AskodoxLook.accentText)),
                ),
              const SizedBox(height: 12),
              for (final l in _lines) _line(l, te),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('askodoxCashAddByHand'),
                  onPressed: _addByHand,
                  icon: const Icon(Icons.add),
                  label: Text(te ? 'చేత్తో కలపండి' : 'Add by hand'),
                ),
              ),
              Text(
                  te
                      ? 'ఫోటో ఎక్కడా సేవ్ అవ్వదు. ఫోన్ నకిలీ నోటును నిర్ధారించలేదు; పెద్ద మొత్తాలకు బ్యాంక్ లెక్కే ఫైనల్.'
                      : 'The photo is never kept. A phone cannot confirm a fake note; for large amounts the bank\'s count is final.',
                  style: const TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('askodoxCashCamera'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    onPressed: _reading ? null : () => _fromPhoto('camera'),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(hasCount ? (te ? 'ఇంకా కలపండి' : 'Add more') : (te ? 'ఫోటో తీయండి' : 'Take a photo')),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.outlined(
                  key: const Key('askodoxCashGallery'),
                  tooltip: te ? 'గ్యాలరీ' : 'Gallery',
                  onPressed: _reading ? null : () => _fromPhoto('gallery'),
                  icon: const Icon(Icons.photo_library_outlined),
                ),
              ]),
              if (hasCount) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          key: const Key('askodoxCashShare'),
                          onPressed: _share,
                          icon: const Icon(Icons.share_outlined),
                          label: Text(te ? 'వాట్సాప్' : 'WhatsApp'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          key: const Key('askodoxCashSave'),
                          onPressed: _save,
                          icon: const Icon(Icons.bookmark_add_outlined),
                          label: Text(te ? 'సేవ్' : 'Save'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: TextButton(
                          key: const Key('askodoxCashClear'),
                          onPressed: () => setState(() {
                                _lines = const [];
                                _hints = const [];
                                _note = '';
                                _slipId = '';
                              }),
                          child: Text(te ? 'కొత్త లెక్క' : 'New count'))),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
