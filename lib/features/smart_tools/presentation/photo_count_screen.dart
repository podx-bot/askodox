import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../services/media_picker.dart';
import '../../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../../pos/data/pos_repository.dart';
import '../domain/photo_count.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/guess_chips.dart';
import '../../../shared/widgets/teach_card.dart';

class _CountPhoto {
  _CountPhoto(this.bytes, this.ratio, this.dots);
  final Uint8List bytes;
  final double ratio;
  List<AskodoxCountDot> dots;
}

/// Count ANY thing from a phone photo (owner 2026-12-01): bricks, bottles, sacks, eggs, pipes, items on a counter /
/// shelf / in a basket. A dot on each one; tap a wrong dot to remove it, tap a missed one to add it. More photos add
/// up. [expect] (self-shopping list, stock book) shows match / difference. The photo is never kept.
class AskodoxPhotoCountScreen extends ConsumerStatefulWidget {
  const AskodoxPhotoCountScreen({super.key, this.what = '', this.expect, this.startPhoto = ''});
  final String what;
  final int? expect;
  final String startPhoto;

  @override
  ConsumerState<AskodoxPhotoCountScreen> createState() => _AskodoxPhotoCountScreenState();
}

class _AskodoxPhotoCountScreenState extends ConsumerState<AskodoxPhotoCountScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  late final TextEditingController _what = TextEditingController(text: widget.what);
  final List<_CountPhoto> _photos = [];
  int _shown = 0;
  bool _reading = false;
  String _note = '';
  List<String> _hints = const [];

  int get _total => _photos.fold<int>(0, (a, p) => a + p.dots.length);

  @override
  void initState() {
    super.initState();
    final first = widget.startPhoto;
    if (first == 'camera' || first == 'gallery') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _add(first);
      });
    }
  }

  @override
  void dispose() {
    _what.dispose();
    super.dispose();
  }

  Future<double> _ratio(Uint8List bytes) async {
    try {
      final img = await decodeImageFromList(bytes);
      final r = img.height == 0 ? 1.0 : img.width / img.height;
      img.dispose();
      return r;
    } catch (_) {
      return 1;
    }
  }

  Future<void> _add(String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    final photo = picked.first;
    if (photo.bytes.length > 4400000) {
      setState(() => _note = askodoxWords(te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() {
      _reading = true;
      _note = '';
    });
    final bytes = Uint8List.fromList(photo.bytes);
    final ratio = await _ratio(bytes);
    var dots = <AskodoxCountDot>[];
    var hints = <String>[];
    var note = '';
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).photoCountRead(
          {'data': base64Encode(bytes), 'mime': photo.mimeType, 'what': _what.text.trim()});
      dots = askodoxCountDotsFrom(out['points']);
      hints = [for (final h in (out['hints'] is List ? out['hints'] as List : const [])) '$h'];
      if (_what.text.trim().isEmpty && '${out['what'] ?? ''}'.isNotEmpty) _what.text = '${out['what']}';
      if (dots.isEmpty) {
        note = askodoxWords(te, 'ఏమీ లెక్కపెట్టలేకపోయాను. దగ్గరగా, వెలుతురులో మళ్ళీ తీయండి, లేదా టచ్ చేసి చుక్కలు పెట్టండి.', 'Could not count anything. Try closer, in good light, or tap to add dots yourself.');
      }
    } on AskodoxPosException catch (e) {
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి. ఫోటో మీద టచ్ చేసి మీరే లెక్కపెట్టొచ్చు.', 'AI Credits are used up. Tap on the photo to count by hand.'))
          : (askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.'));
    } catch (_) {
      note = askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.');
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _note = note;
      _hints = hints;
      _photos.add(_CountPhoto(bytes, ratio, dots));
      _shown = _photos.length - 1;
    });
    if (dots.isNotEmpty) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxCountSpoken(_what.text, _total, te), te ? 'te' : 'en'));
    }
  }

  String _hintText(String h, bool te) => switch (h) {
        'stacked' => askodoxWords(te, 'లోపల ఉన్నవి కనిపించవు -- పైన కనిపించేవి మాత్రమే లెక్క.', 'Stacked: only the ones you can see are counted.'),
        'blurry' => askodoxWords(te, 'ఫోటో మసకగా ఉంది.', 'The photo is blurry.'),
        'too_many' => askodoxWords(te, 'చాలా ఎక్కువ ఉన్నాయి -- భాగాలుగా ఫోటోలు తీయండి.', 'Too many in one photo -- take it in parts.'),
        _ => '',
      };

  Widget _photoView(_CountPhoto p) => LayoutBuilder(builder: (context, box) {
        return AspectRatio(
          aspectRatio: p.ratio,
          child: LayoutBuilder(builder: (context, size) {
            return GestureDetector(
              key: const ValueKey('askodoxPhotoCountImage'),
              onTapUp: (d) => setState(() {
                final x = (d.localPosition.dx / size.maxWidth * 1000).round();
                final y = (d.localPosition.dy / size.maxHeight * 1000).round();
                p.dots = askodoxCountTap(p.dots, x, y);
              }),
              child: Stack(fit: StackFit.expand, children: [
                Image.memory(p.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                CustomPaint(painter: _DotsPainter(p.dots)),
              ]),
            );
          }),
        );
      });

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final compare = askodoxCountCompare(_total, widget.expect, te);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఫోటోతో లెక్క', 'Count from a photo'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          key: const ValueKey('askodoxPhotoCountWhat'),
          controller: _what,
          decoration: InputDecoration(
            labelText: askodoxWords(te, 'ఏం లెక్కపెట్టాలి? (ఉదా: ఇటుకలు, బాటిల్స్, బస్తాలు)', 'What to count? (e.g. bricks, bottles, sacks)'),
          ),
        ),
        AskodoxTeach(
          id: 'photo-count',
          te: te,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(askodoxWords(te, 'ఖాళీగా ఉంచితే ఫోటోలో ఎక్కువగా ఉన్నవి లెక్కపెడతాం.', 'Leave empty to count what repeats most.'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ),
        ),
        AskodoxGuessChips(box: _what, te: te, guesses: const [
          ('ఇటుకలు', 'Bricks'),
          ('బాటిల్స్', 'Bottles'),
          ('బస్తాలు', 'Sacks'),
          ('ట్రేలు', 'Trays'),
        ], onPick: (_) => setState(() {})),
        const SizedBox(height: 12),
        Container(
          key: const ValueKey('askodoxPhotoCountTotal'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20)),
          child: Column(children: [
            Text('$_total', style: Theme.of(context).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(_what.text.trim().isEmpty ? (te ? 'మొత్తం' : 'total') : _what.text.trim()),
            if (compare.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(compare, key: const ValueKey('askodoxPhotoCountCompare'),
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: _total == widget.expect ? AskodoxLook.good : AskodoxLook.accentText)),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        if (_reading) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
        if (_note.isNotEmpty) Text(_note, key: const ValueKey('askodoxPhotoCountNote')),
        for (final h in _hints)
          if (_hintText(h, te).isNotEmpty) Text('• ${_hintText(h, te)}', style: TextStyle(color: AskodoxLook.muted)),
        if (_photos.isNotEmpty) ...[
          if (_photos.length > 1)
            Wrap(spacing: 8, children: [
              for (var i = 0; i < _photos.length; i++)
                ChoiceChip(
                  key: ValueKey('askodoxPhotoCountPhoto-$i'),
                  label: Text(te ? 'ఫోటో ${i + 1}: ${_photos[i].dots.length}' : askodoxFill('Photo {0}: {1}', [i + 1, _photos[i].dots.length])),
                  selected: _shown == i,
                  onSelected: (_) => setState(() => _shown = i),
                ),
            ]),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(16), child: _photoView(_photos[_shown])),
          const SizedBox(height: 6),
          AskodoxTeach(
            id: 'photo-count',
            te: te,
            ask: false,
            child: Text(askodoxWords(te, 'తప్పు చుక్క మీద టచ్ = తీసేయి. మిస్ అయిన దాని మీద టచ్ = కలుపు.', 'Tap a wrong dot to remove it; tap a missed one to add it.'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const ValueKey('askodoxPhotoCountCamera'),
                onPressed: _reading ? null : () => _add('camera'),
                icon: const Icon(Icons.photo_camera_rounded),
                label: Text(_photos.isEmpty ? (askodoxWords(te, 'ఫోటో తీయి', 'Take photo')) : (askodoxWords(te, 'ఇంకో ఫోటో కలుపు', 'Add another photo'))),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.outlined(tooltip: askodoxIconTip(Icons.photo_library_outlined), 
            key: const ValueKey('askodoxPhotoCountGallery'),
            onPressed: _reading ? null : () => _add('gallery'),
            icon: const Icon(Icons.photo_library_outlined),
          ),
        ]),
        if (_photos.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(children: [
            TextButton.icon(
              key: const ValueKey('askodoxPhotoCountShare'),
              onPressed: () => ref.read(askodoxShareTextProvider)(
                  askodoxCountShareText(_what.text, [for (final p in _photos) p.dots.length], te),
                  subject: askodoxWords(te, 'ఫోటో లెక్క', 'Photo count')),
              icon: const Icon(Icons.share_rounded),
              label: Text(askodoxWords(te, 'షేర్', 'Share')),
            ),
            const Spacer(),
            TextButton(
              key: const ValueKey('askodoxPhotoCountClear'),
              onPressed: () => setState(() {
                _photos.clear();
                _shown = 0;
                _hints = const [];
                _note = '';
              }),
              child: Text(askodoxWords(te, 'కొత్తగా మొదలు', 'Start again')),
            ),
          ]),
        ],
        const SizedBox(height: 8),
        AskodoxTeach(
          id: 'photo-count',
          te: te,
          ask: false,
          child: Text(askodoxWords(te, 'పొడవు కొలవాలంటే: టూల్స్ → ఫోటోతో కొలత.', 'To measure lengths: Tools → Measure from a photo.'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
        ),
      ]),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.dots);
  final List<AskodoxCountDot> dots;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = AskodoxLook.accent;
    final ring = Paint()
      ..color = AskodoxLook.sheet
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final r = (size.shortestSide / 60).clamp(5.0, 11.0);
    for (final d in dots) {
      final c = Offset(d.x / 1000 * size.width, d.y / 1000 * size.height);
      canvas.drawCircle(c, r, fill);
      canvas.drawCircle(c, r, ring);
    }
  }

  @override
  bool shouldRepaint(covariant _DotsPainter old) => old.dots != dots;
}
