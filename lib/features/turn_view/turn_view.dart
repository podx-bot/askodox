import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../shopkeeper_talk/cloth_view.dart' show AskodoxPageWeb;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// A thing turned by the finger and zoomed, true pictures out of a short video round it (owner 2026-12-31, docs/designs/turn-view/).
/// The page itself comes from the server (`/api/turn-view/{id}`); [onEvent] = 'ready' or 'failed'.
typedef AskodoxTurnCanvas = Widget Function(String turn, void Function(String event) onEvent);

final askodoxTurnCanvasProvider = Provider<AskodoxTurnCanvas>((ref) {
  final base = ref.watch(appConfigProvider).apiBaseUrl ?? Uri.parse('https://admin.askodox.com');
  return (turn, onEvent) => AskodoxPageWeb(key: ValueKey('turn-$turn'), url: base.resolve('/api/turn-view/$turn'), onEvent: (event, _) => onEvent(event));
});

/// The buyer's (and the seller's) look: over the whole screen, also over the tabs.
Future<void> askodoxOpenTurn(BuildContext context, String turn, String name) => Navigator.of(context, rootNavigator: true)
    .push(MaterialPageRoute<void>(builder: (_) => AskodoxTurnScreen(turn: turn, name: name)));

/// Shows a view; with [ask] the seller decides under it: true = yes, 'again' = another video, false = no.
class AskodoxTurnScreen extends ConsumerStatefulWidget {
  const AskodoxTurnScreen({super.key, required this.turn, required this.name, this.ask = false, this.oneSide = false});
  final String turn, name;
  final bool ask, oneSide;

  @override
  ConsumerState<AskodoxTurnScreen> createState() => _AskodoxTurnScreenState();
}

class _AskodoxTurnScreenState extends ConsumerState<AskodoxTurnScreen> {
  bool _failed = false;
  int _try = 0;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      key: const Key('askodoxTurnScreen'),
      appBar: AskodoxAppBar(title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _failed
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(askodoxWords(te, 'ఇప్పుడు తెరుచుకోలేదు.', 'It did not open now.'), style: const TextStyle(fontSize: 17)),
                      const SizedBox(height: 10),
                      OutlinedButton(
                          key: const Key('askodoxTurnRetry'),
                          onPressed: () => setState(() {
                                _failed = false;
                                _try++;
                              }),
                          child: Text(askodoxWords(te, 'మళ్ళీ చూడు', 'Try again'))),
                    ]),
                  )
                : KeyedSubtree(
                    key: ValueKey(_try),
                    child: ref.watch(askodoxTurnCanvasProvider)(widget.turn, (event) {
                      if (event == 'failed' && mounted) setState(() => _failed = true);
                    })),
          ),
          if (widget.ask)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, 'కస్టమర్లకి ఇలా చూపించనా?', 'Shall I show it to customers like this?'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                Text(askodoxWords(te, 'షాప్ చూసే అందరికీ కనిపిస్తుంది. ఎవరి ముఖమూ పడలేదు కదా, ఒకసారి తిప్పి చూడండి.',
                    'Everyone who sees the shop can see it. Turn it once and check that nobody\'s face is in it.')),
                if (widget.oneSide)
                  Text(askodoxWords(te, 'వీడియో పూర్తి చుట్టు తిరగలేదు. అందుకే తీసిన వైపులు మాత్రమే కనిపిస్తాయి.',
                      'The video did not go all the way round, so only the sides you filmed are seen.')),
                const SizedBox(height: 10),
                AskodoxYesNoStop(
                  keyPrefix: 'askodoxTurn',
                  editLabel: askodoxWords(te, 'మళ్ళీ తీస్తా', 'Film again'),
                  onYes: () => Navigator.pop(context, 'yes'),
                  onEdit: () => Navigator.pop(context, 'again'),
                  onNo: () => Navigator.pop(context, 'no'),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// How to film it, drawn: somebody with a phone walks round the thing.
class _WalkRound extends StatefulWidget {
  const _WalkRound();

  @override
  State<_WalkRound> createState() => _WalkRoundState();
}

class _WalkRoundState extends State<_WalkRound> with SingleTickerProviderStateMixin {
  late final AnimationController _way = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A phone (or a test) that wants no moving pictures gets the still one.
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.valuesOf(context).enabled) {
      _way.stop();
    } else if (!_way.isAnimating) {
      _way.forward(from: 0); // once: it only teaches
    }
  }

  @override
  void dispose() {
    _way.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => _way.forward(from: 0),
        child: SizedBox(
            width: 96,
            height: 64,
            child: AnimatedBuilder(animation: _way, builder: (_, __) => CustomPaint(painter: _WalkPainter(_way.value, AskodoxLook.brandInk, AskodoxLook.brandViolet)))),
      );
}

class _WalkPainter extends CustomPainter {
  const _WalkPainter(this.at, this.ink, this.gold);
  final double at;
  final Color ink, gold;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = Offset(size.width / 2, size.height / 2 + 2), line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final ring = Rect.fromCenter(center: mid, width: size.width - 16, height: size.height - 16);
    for (var i = 0; i < 24; i += 2) {
      canvas.drawArc(ring, i * math.pi / 12, math.pi / 18, false, line..color = ink.withValues(alpha: 0.45));
    }
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: mid, width: 30, height: 20), const Radius.circular(4)), Paint()..color = gold);
    final a = math.pi / 2 + at * 2 * math.pi, p = mid + Offset(math.cos(a) * ring.width / 2, math.sin(a) * ring.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: p, width: 11, height: 17), const Radius.circular(3)), Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_WalkPainter old) => old.at != at || old.ink != ink || old.gold != gold;
}

/// The seller's row on the item's photo card, the same for every kind of shop.
class AskodoxTurnRow extends ConsumerStatefulWidget {
  const AskodoxTurnRow({super.key, required this.businessId, required this.product});
  final String businessId;
  final AskodoxJson product;

  @override
  ConsumerState<AskodoxTurnRow> createState() => _AskodoxTurnRowState();
}

class _AskodoxTurnRowState extends ConsumerState<AskodoxTurnRow> {
  String? _turn; // null = not known (no answer, or an older server): the row is not drawn
  bool _busy = false;
  String _says = '';

  String get _id => '${widget.product['id'] ?? ''}';
  String get _name => '${widget.product['name'] ?? ''}';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    try {
      final turn = await _repo.itemTurn(widget.businessId, _id);
      if (mounted) setState(() => _turn = turn);
    } catch (_) {}
  }

  static String _why(String problem, bool te) => switch (problem) {
        'short' => askodoxWords(te, 'వీడియో చాలా చిన్నది. వస్తువు చుట్టూ నెమ్మదిగా ఒక చుట్టు తిరుగుతూ 10 సెకన్లు తీయండి.',
            'The video is too short. Walk slowly once round the thing for 10 seconds.'),
        'still' => askodoxWords(te, 'వస్తువు తిరగలేదు. మీరు దాని చుట్టూ నడవండి, లేదా ఫోన్‌ని కదపకుండా వస్తువుని తిప్పండి.',
            'Nothing turned. Walk round the thing, or keep the phone still and turn the thing.'),
        _ => askodoxWords(te, 'ఈ వీడియో తెరుచుకోలేదు. మళ్ళీ తీయండి.', 'This video could not be opened. Film it again.'),
      };

  Future<void> _film(String source) async {
    final te = askodoxPosTe(context);
    final video = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isVideo).firstOrNull;
    if (video == null || !mounted) return;
    setState(() {
      _busy = true;
      _says = '';
    });
    String? answer;
    try {
      final made = await _repo.itemTurnMake(widget.businessId, _id, video.upload);
      if (!mounted) return;
      final turn = '${made['turn'] ?? ''}';
      if (turn.isEmpty) {
        setState(() => _says = _why('${made['problem']}', te));
        return;
      }
      answer = await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<String>(
          builder: (_) => AskodoxTurnScreen(turn: turn, name: _name, ask: true, oneSide: made['closed'] == false)));
      if (!mounted) return;
      if (answer == 'yes') {
        await _repo.itemTurnKeep(widget.businessId, _id, turn);
        if (!mounted) return;
        setState(() {
          _turn = turn;
          _says = askodoxWords(te, 'పెట్టాను. కస్టమర్లు ఇప్పుడు తిప్పి చూడొచ్చు.', 'Done. Customers can turn it now.');
        });
      } else {
        unawaited(_repo.itemTurnDrop(widget.businessId, _id, turn).then((_) {}, onError: (_) {})); // goes by itself after 3 hours too
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _says = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (answer == 'again' && mounted) await _film(source);
  }

  Future<void> _takeOff() async {
    final te = askodoxPosTe(context), turn = _turn ?? '';
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(askodoxWords(te, 'తిప్పి చూసే ఫోటోలు తీసేయనా?', 'Take the turning pictures off?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(askodoxWords(te, 'ఉంచు', 'Keep'))),
          FilledButton(key: const Key('askodoxTurnOffYes'), onPressed: () => Navigator.pop(dialog, true), child: Text(askodoxWords(te, 'తీసేయి', 'Take off'))),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _repo.itemTurnDrop(widget.businessId, _id, turn);
      if (mounted) setState(() => _turn = '');
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _says = e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context), turn = _turn;
    if (turn == null) return const SizedBox.shrink();
    return Column(key: const Key('askodoxTurnRow'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(height: 22),
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'తిప్పి చూసే వీడియో', 'A video they can turn'), style: const TextStyle(fontWeight: FontWeight.w800)),
            Text(askodoxWords(te, 'వస్తువు చుట్టూ నెమ్మదిగా ఒక చుట్టు తిరుగుతూ తీయండి. కస్టమర్ వేలితో తిప్పి, దగ్గరగా చూస్తారు.',
                'Walk slowly once round the thing while filming. Customers turn it with a finger and look closer.')),
          ]),
        ),
        const SizedBox(width: 8),
        const _WalkRound(),
      ]),
      const SizedBox(height: 6),
      if (_busy)
        Row(children: [
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: Text(askodoxWords(te, 'వీడియో వెళ్తోంది, ఫోటోలు తయారవుతున్నాయి. ఒక నిమిషం పట్టొచ్చు.', 'The video is going up and the pictures are being made. It may take a minute.'))),
        ])
      else
        Wrap(spacing: 6, runSpacing: 4, children: [
          OutlinedButton.icon(
              key: const Key('askodoxTurnFilm'),
              onPressed: () => _film('turnvideo'),
              icon: const Icon(Icons.photo_camera_outlined, size: 18),
              label: Text(turn.isEmpty ? askodoxWords(te, 'వీడియో తీయండి', 'Take the video') : askodoxWords(te, 'కొత్తది తీయండి', 'Film a new one'))),
          OutlinedButton.icon(
              key: const Key('askodoxTurnGallery'),
              onPressed: () => _film('video'),
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery'))),
          if (turn.isNotEmpty) ...[
            FilledButton(key: const Key('askodoxTurnSee'), onPressed: () => askodoxOpenTurn(context, turn, _name), child: Text(askodoxWords(te, 'తిప్పి చూడు', 'Turn and see'))),
            TextButton(key: const Key('askodoxTurnOff'), onPressed: _takeOff, child: Text(askodoxWords(te, 'తీసేయి', 'Take off'))),
          ],
        ]),
      if (_says.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_says, key: const Key('askodoxTurnSays'), style: const TextStyle(fontWeight: FontWeight.w600))),
    ]);
  }
}
