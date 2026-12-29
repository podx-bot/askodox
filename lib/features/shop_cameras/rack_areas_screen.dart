import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../camera_eyes/eyes_vision.dart';
import 'shop_cameras_logic.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// Where each rack is on a rack camera's picture (owner 2026-12-20, after the camera demo: an empty rack was read as
/// "half / full" because the camera did not know which part of the picture is which rack).
///
/// ASKODOX looks at the picture first and marks the racks it finds; the owner only says అవును / సరిచెయ్యి / కాదు
/// (owner 2026-12-20: no ఆపు). "సరిచెయ్యి" lets them draw a rack with one finger drag (while drawing: ASKODOX looks
/// again). The picture is sent once to find the racks and is not kept.
/// Pops the camera with its racks + areas on అవును, null on కాదు.
typedef AskodoxFindRacks = Future<Map<String, Object?>> Function(List<int> picture, String mime, List<String> names);

class AskodoxRackAreasScreen extends ConsumerStatefulWidget {
  const AskodoxRackAreasScreen(
      {super.key,
      required this.businessId,
      required this.cam,
      required this.picture,
      this.mime = 'image/jpeg',
      this.find});
  final String businessId;
  final AskodoxShopCam cam;
  final List<int> picture;
  final String mime;
  final AskodoxFindRacks? find;

  @override
  ConsumerState<AskodoxRackAreasScreen> createState() => _AskodoxRackAreasScreenState();
}

/// Colour of the n-th rack box (same order as the chips under the picture).
List<Color> get askodoxRackPalette => const [
      AskodoxLook.guideGold,
      AskodoxLook.planDiamond,
      AskodoxLook.tileOrange,
      AskodoxLook.tileGreen,
      AskodoxLook.brandLight,
      AskodoxLook.planSilver,
      AskodoxLook.tileRust,
      AskodoxLook.planGold,
    ];

class _AskodoxRackAreasScreenState extends ConsumerState<AskodoxRackAreasScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  late List<String> _names = [...widget.cam.racks];
  late Map<String, List<double>> _areas = {...widget.cam.areas};
  bool _finding = false, _drawing = false;
  String? _selected;
  Offset? _start;
  List<double>? _live;
  double _aspect = 16 / 9;
  String _note = '';

  @override
  void initState() {
    super.initState();
    _measure();
    if (_areas.isEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _find());
  }

  Future<void> _measure() async {
    try {
      final codec = await ui.instantiateImageCodec(Uint8List.fromList(widget.picture));
      final frame = await codec.getNextFrame();
      if (mounted && frame.image.height > 0) setState(() => _aspect = frame.image.width / frame.image.height);
    } catch (_) {
      // Keep 16:9; the boxes are fractions either way.
    }
  }

  Future<void> _find() async {
    setState(() {
      _finding = true;
      _note = '';
    });
    final find = widget.find ??
        (List<int> p, String m, List<String> n) async {
          // faces blurred on this phone first; a failed blur = nothing is sent, the owner draws the racks by finger
          final safe = await askodoxCamSafePicture(p, (b) => askodoxEyesBlurForGuess(b, maxW: 1280));
          if (safe == null) throw StateError('blur');
          return ref.read(askodoxPosRepositoryProvider).findCameraRacks(widget.businessId, safe, 'image/jpeg', n);
        };
    try {
      final out = await find(widget.picture, widget.mime, _names);
      final found = askodoxCamFoundAreas(out['racks']);
      if (!mounted) return;
      setState(() {
        if (_names.isEmpty) _names = found.keys.take(8).toList();
        _areas = {
          for (final n in _names)
            if (found[n] != null) n: found[n]!
        };
        final missing = [
          for (final n in _names)
            if (!_areas.containsKey(n)) n
        ];
        if (_areas.isEmpty) {
          _drawing = true;
          _selected = _names.isEmpty ? null : _names.first;
          _note = askodoxWords(_te, 'ASKODOX కి ర్యాక్‌లు కనిపించలేదు. ర్యాక్ పేరు నొక్కి, ఫోటో మీద వేలితో ఆ ర్యాక్ చుట్టూ లాగండి.', 'ASKODOX could not find the racks. Tap a rack name, then drag a finger around that rack.');
        } else if (missing.isNotEmpty) {
          _note = _te
              ? 'కనిపించనివి: ${missing.join(', ')}. సరిచెయ్యి నొక్కి గీయవచ్చు.'
              : askodoxFill('Not found: {0}. Tap Change to draw them.', [missing.join(', ')]);
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _drawing = true;
        _selected = _names.isEmpty ? null : _names.first;
        _note =
            askodoxWords(_te, 'నెట్ / AI Credits చూడండి. వేలితో గీయవచ్చు.', 'Check the internet / AI Credits. You can draw with your finger.');
      });
    }
    if (mounted) setState(() => _finding = false);
  }

  Offset _frac(Offset local, Size size) =>
      Offset((local.dx / size.width).clamp(0.0, 1.0), (local.dy / size.height).clamp(0.0, 1.0));

  void _nextEmpty() {
    final left = [
      for (final n in _names)
        if (!_areas.containsKey(n)) n
    ];
    _selected = left.isEmpty ? _selected : left.first;
  }

  Future<void> _addName() async {
    final te = _te;
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'ర్యాక్ పేరు', 'Rack name')),
        content: TextField(
            key: const ValueKey('askodoxRackNewName'),
            controller: c,
            autofocus: true,
            decoration: InputDecoration(hintText: askodoxWords(te, 'ఉదా: బియ్యం', 'e.g. Rice'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const ValueKey('askodoxRackNewNameOk'),
              onPressed: () => Navigator.pop(ctx, c.text),
              child: Text(askodoxWords(te, 'కలుపు', 'Add'))),
        ],
      ),
    );
    c.dispose();
    final clean = askodoxCamRackNames(name ?? '');
    if (clean.isEmpty || !mounted) return;
    setState(() {
      if (_names.length < 8 && !_names.any((n) => n.toLowerCase() == clean.first.toLowerCase())) {
        _names = [..._names, clean.first];
      }
      _selected = _names.firstWhere((n) => n.toLowerCase() == clean.first.toLowerCase());
      _drawing = true;
    });
  }

  void _yes() => Navigator.pop(
      context,
      widget.cam.copyWith(racks: _names, areas: {
        for (final n in _names)
          if (_areas[n] != null) n: _areas[n]!
      }));

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final picture = AspectRatio(
      aspectRatio: _aspect,
      child: LayoutBuilder(
        builder: (ctx, box) => GestureDetector(
          key: const ValueKey('askodoxRackPicture'),
          onPanStart: !_drawing || _selected == null
              ? null
              : (d) => setState(() {
                    _start = _frac(d.localPosition, box.biggest);
                    _live = null;
                  }),
          onPanUpdate: !_drawing || _selected == null
              ? null
              : (d) {
                  final start = _start;
                  if (start == null) return;
                  final p = _frac(d.localPosition, box.biggest);
                  setState(() => _live = [start.dx, start.dy, p.dx, p.dy]);
                },
          onPanEnd: !_drawing || _selected == null
              ? null
              : (_) => setState(() {
                    final b = askodoxCamBox(_live);
                    if (b != null) {
                      _areas = {..._areas, _selected!: b};
                      _nextEmpty();
                    }
                    _start = null;
                    _live = null;
                  }),
          child: Stack(fit: StackFit.expand, children: [
            Image.memory(Uint8List.fromList(widget.picture), fit: BoxFit.fill, gaplessPlayback: true),
            CustomPaint(painter: _RackPainter(_names, _areas, _drawing ? _selected : null, _live)),
          ]),
        ),
      ),
    );
    final chips = Wrap(spacing: 8, runSpacing: 6, children: [
      for (final (i, n) in _names.indexed)
        ChoiceChip(
          key: ValueKey('askodoxRackChip-$n'),
          avatar: CircleAvatar(backgroundColor: askodoxRackPalette[i % askodoxRackPalette.length], radius: 8),
          label: Text(_areas.containsKey(n) ? n : '$n ?'),
          selected: _drawing && _selected == n,
          onSelected: _drawing ? (_) => setState(() => _selected = n) : null,
        ),
      if (_drawing && _names.length < 8)
        ActionChip(
            key: const ValueKey('askodoxRackAdd'),
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: Text(askodoxWords(te, 'ర్యాక్ కలుపు', 'Add rack')),
            onPressed: _addName),
    ]);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ర్యాక్‌లు ఎక్కడ ఉన్నాయి', 'Where the racks are'))),
      // While drawing, a finger drag draws a rack: the page must not scroll under it.
      body: ListView(
          padding: const EdgeInsets.all(16),
          physics: _drawing ? const NeverScrollableScrollPhysics() : null,
          children: [
            ClipRRect(borderRadius: BorderRadius.circular(12), child: picture),
            const SizedBox(height: 12),
            if (_finding)
              Row(key: const ValueKey('askodoxRackFinding'), children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Expanded(child: Text(askodoxWords(te, 'ASKODOX ర్యాక్‌లు వెతుకుతోంది...', 'ASKODOX is finding the racks...'))),
              ])
            else ...[
              Text(
                _drawing
                    ? (askodoxWords(te, 'ర్యాక్ పేరు నొక్కి, ఫోటో మీద వేలితో ఆ ర్యాక్ చుట్టూ లాగండి.', 'Tap a rack name, then drag a finger around that rack on the picture.'))
                    : (askodoxWords(te, 'ASKODOX ఈ ర్యాక్‌లు చూసింది. సరిగ్గా ఉన్నాయా?', 'ASKODOX marked these racks. Are they right?')),
                key: const ValueKey('askodoxRackAsk'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              chips,
              if (_note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(_note, key: const ValueKey('askodoxRackNote'), style: TextStyle(color: AskodoxLook.muted)),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 52,
                child: FilledButton(
                  key: const ValueKey('askodoxRackYes'),
                  onPressed: _areas.isEmpty ? null : _yes,
                  child: Text(_drawing ? askodoxWords(te, 'గీయడం అయింది', 'Done drawing') : askodoxWords(te, 'అవును', 'Yes')),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('askodoxRackEdit'),
                    onPressed: () {
                      if (_drawing) {
                        // సరిచెయ్యి while drawing: let ASKODOX look again.
                        setState(() => _drawing = false);
                        _find();
                      } else {
                        setState(() {
                          _drawing = true;
                          _selected ??= _names.isEmpty ? null : _names.first;
                        });
                      }
                    },
                    child: Text(_drawing
                        ? (askodoxWords(te, 'ASKODOX మళ్ళీ చూడాలి', 'Let ASKODOX look again'))
                        : (askodoxWords(te, 'సరిచెయ్యి, నేను గీస్తాను', 'Change, I will draw'))),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('askodoxRackStop'),
                    onPressed: () => Navigator.pop(context),
                    child: Text(_drawing ? askodoxWords(te, 'వదిలేయి', 'Leave it') : askodoxWords(te, 'కాదు', 'No')),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              Text(
                askodoxWords(te, 'ఫోటో ఒక్కసారి ర్యాక్‌లు వెతకడానికి మాత్రమే పంపుతాం, దాచం.', 'The picture is sent once to find the racks and not kept.'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12),
              ),
              AskodoxTeach(
                id: 'rack-areas',
                te: te,
                child: Text(
                  askodoxWords(te, 'తర్వాత ప్రతి ర్యాక్ తన భాగం నుంచే నిండుగా / సగం / ఖాళీ అని చదువుతాం.', 'After this each rack is read from its own part of the picture.'),
                  style: TextStyle(color: AskodoxLook.muted, fontSize: 12),
                ),
              ),
            ],
          ]),
    );
  }
}

class _RackPainter extends CustomPainter {
  _RackPainter(this.names, this.areas, this.selected, this.live);
  final List<String> names;
  final Map<String, List<double>> areas;
  final String? selected;
  final List<double>? live;

  @override
  void paint(Canvas canvas, Size size) {
    Rect r(List<double> b) =>
        Rect.fromLTRB(b[0] * size.width, b[1] * size.height, b[2] * size.width, b[3] * size.height);
    for (final (i, n) in names.indexed) {
      final b = areas[n];
      if (b == null) continue;
      final color = askodoxRackPalette[i % askodoxRackPalette.length];
      final rect = r(b);
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: n == selected ? 0.28 : 0.14));
      canvas.drawRect(
          rect,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = n == selected ? 4 : 3);
      final tp = TextPainter(
        text: TextSpan(
            text: ' $n ',
            style: const TextStyle(color: AskodoxLook.inkOnLight, fontSize: 13, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      final at = Offset(rect.left + 2, rect.top + 2);
      canvas.drawRect(at & tp.size, Paint()..color = color);
      tp.paint(canvas, at);
    }
    final l = live;
    if (l != null) {
      final x1 = l[0] < l[2] ? l[0] : l[2], x2 = l[0] < l[2] ? l[2] : l[0];
      final y1 = l[1] < l[3] ? l[1] : l[3], y2 = l[1] < l[3] ? l[3] : l[1];
      canvas.drawRect(
          r([x1, y1, x2, y2]),
          Paint()
            ..color = AskodoxLook.headerInk
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(covariant _RackPainter old) =>
      old.areas != areas || old.selected != selected || old.live != live || old.names != names;
}
