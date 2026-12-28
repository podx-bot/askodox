import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/own_copies.dart';

/// Packing photo + the customer's yes / no BEFORE the order leaves (owner 2026-12-05, problem 1 of the e-commerce
/// list: damaged fruits / vegetables found only at the door). The shop taps one camera button; ONE AI look says what it
/// sees; the customer answers అవును / కాదు. A "no" holds the order until a new photo; the AI never decides.

/// Stages where an order is being made / packed (the server keeps the same list: `PACK_STAGES`).
const askodoxPackStages = {'accepted', 'preparing', 'ready', 'packed'};

/// The shop's camera button shows only on orders that are packed and handed over (takeaway / delivery).
bool askodoxPackPhotoFits(AskodoxJson order) =>
    const {'takeaway', 'delivery'}.contains('${order['kind']}') && askodoxPackStages.contains('${order['stage']}');

/// What the AI look said, in a few words.
String askodoxPackWord(String verdict, bool te) => switch (verdict) {
      'looks_ok' => askodoxWords(te, '📷 ఫోటోలో సరుకు బాగానే కనిపిస్తోంది', '📷 The order looks fine in the photo'),
      'issue' => askodoxWords(te, '📷 ఫోటోలో ఏదో సమస్య కనిపిస్తోంది — చూడండి', '📷 Something looks off in the photo -- please look'),
      _ => askodoxWords(te, '📷 షాపు పంపిన ఫోటో', '📷 Photo from the shop'),
    };

/// Takes ONE packing photo (camera), shrunk; base64 or null. Tests replace it.
typedef AskodoxPackPhotoPicker = Future<String?> Function();

AskodoxPackPhotoPicker askodoxPackPhotoPicker = () async {
  final file =
      await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, maxHeight: 1280, imageQuality: 70);
  if (file == null) return null;
  return base64Encode(await askodoxReadPicked(file));
};

/// Shop side: take the photo, send it, tell the person what the AI saw. Returns the AI line, or null.
Future<String?> askodoxSendPackPhoto(WidgetRef ref, String businessId, String orderId, {required bool te}) async {
  final b64 = await askodoxPackPhotoPicker();
  if (b64 == null || b64.isEmpty) return null;
  final out = await ref.read(askodoxPosRepositoryProvider).deskPackPhoto(businessId, orderId, [b64]);
  final pack = out['pack'] is Map ? Map<String, dynamic>.from(out['pack'] as Map) : const <String, dynamic>{};
  final seen = te ? '${pack['seen_te'] ?? ''}' : '${pack['seen_en'] ?? ''}';
  final word = askodoxPackWord('${pack['verdict'] ?? ''}', te);
  final sent = askodoxWords(te, 'కస్టమర్‌కి పంపాను.', 'Sent to the customer.');
  return [word, if (seen.isNotEmpty) seen, sent].join(' ');
}

/// Customer side (order page): the shop's packing photo with అవును / కాదు.
class AskodoxPackCheckCard extends ConsumerStatefulWidget {
  const AskodoxPackCheckCard({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<AskodoxPackCheckCard> createState() => _PackCheckCardState();
}

class _PackCheckCardState extends ConsumerState<AskodoxPackCheckCard> {
  AskodoxJson? _pack;
  final _photos = <String, String>{};
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.myPack(widget.orderId);
      final pack = out['pack'] is Map ? Map<String, dynamic>.from(out['pack'] as Map) : null;
      if (!mounted) return;
      setState(() => _pack = pack);
      for (final pid in (pack?['photos'] as List? ?? const []).map((e) => '$e')) {
        if (_photos.containsKey(pid)) continue;
        final img = await _repo.myPackPhoto(widget.orderId, pid);
        if (mounted) setState(() => _photos[pid] = '${img['image_base64'] ?? ''}');
      }
    } catch (_) {}
  }

  Future<void> _answer(bool yes) async {
    setState(() => _busy = true);
    try {
      await _repo.myPackAnswer(widget.orderId, yes);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = _pack;
    if (pack == null || (pack['photos'] as List? ?? const []).isEmpty) return const SizedBox.shrink();
    final te = askodoxPosTe(context);
    final answer = '${pack['answer'] ?? ''}';
    final seen = te ? '${pack['seen_te'] ?? ''}' : '${pack['seen_en'] ?? ''}';
    return Card(
      key: const Key('askodoxPackCheckCard'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxPackWord('${pack['verdict'] ?? ''}', te),
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: '${pack['verdict']}' == 'issue' ? AskodoxLook.warnText : AskodoxLook.accentText)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final b64 in _photos.values.where((v) => v.isNotEmpty))
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(base64Decode(b64), width: 96, height: 96, fit: BoxFit.cover)),
          ]),
          if (seen.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(seen)),
          const SizedBox(height: 10),
          if (answer == 'yes')
            Text(askodoxWords(te, 'మీరు అవును అన్నారు ✓', 'You said yes ✓'), style: TextStyle(color: AskodoxLook.good))
          else if (answer == 'no')
            Text(askodoxWords(te, 'మీరు కాదు అన్నారు — షాపు మార్చి కొత్త ఫోటో పంపుతుంది.', 'You said no -- the shop will change it and send a new photo.'),
                style: TextStyle(color: AskodoxLook.warnText))
          else
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxPackYes'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : () => _answer(true),
                  child: Text(askodoxWords(te, 'అవును, బాగుంది', 'Yes, fine')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxPackNo'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : () => _answer(false),
                  child: Text(askodoxWords(te, 'కాదు', 'No')),
                ),
              ),
            ]),
        ]),
      ),
    );
  }
}
