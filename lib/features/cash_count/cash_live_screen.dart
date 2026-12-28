import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../pos/data/pos_repository.dart';
import 'cash_count_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import '../../core/i18n/app_words.dart';
import '../../core/share/own_copies.dart';
import '../../core/net/while_in_front.dart';
import '../../shared/widgets/teach_card.dart';

/// Live cash counter (owner 2026-12-02, design canvas "క్యాష్ లెక్క — Live"): like a counting machine -- hold one
/// note in the box, take it away, the next one. Each piece is spoken ("ఐదు వందలు") and added. "Done" closes with the
/// counted lines; the caller adds them to the count. Frames are read and dropped -- nothing is kept.
class AskodoxCashLiveScreen extends ConsumerStatefulWidget {
  const AskodoxCashLiveScreen({super.key});

  @override
  ConsumerState<AskodoxCashLiveScreen> createState() => _AskodoxCashLiveScreenState();
}

class _AskodoxCashLiveScreenState extends ConsumerState<AskodoxCashLiveScreen> {
  CameraController? _camera;
  final _tally = AskodoxCashLiveTally();
  Timer? _tick;
  bool _busy = false;
  bool _failed = false;
  String _flash = '';
  int _errors = 0;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    // camera eyes may be using this phone's camera (phase 3 F): ask first; no = this screen closes
    if (!await askodoxCameraClaim(context)) {
      if (mounted) unawaited(Navigator.of(context).maybePop());
      return;
    }
    try {
      final cameras = await availableCameras();
      final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? cameras.firstOrNull;
      if (back == null) throw StateError('no camera');
      final controller = CameraController(back, ResolutionPreset.medium, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _camera = controller;
      setState(() {});
      _tick = Timer.periodic(const Duration(milliseconds: 1200), (_) {
        if (AskodoxWhileInFront.appInFront) unawaited(_read()); // nothing is read behind another app
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _read() async {
    final camera = _camera;
    if (_busy || camera == null || !camera.value.isInitialized || camera.value.isTakingPicture) return;
    _busy = true;
    try {
      final shot = await camera.takePicture();
      final bytes = await askodoxReadPicked(shot);
      final out = await ref.read(askodoxPosRepositoryProvider).cashCountOne({'data': base64Encode(bytes), 'mime': 'image/jpeg'});
      _errors = 0;
      final value = out['value'] is num ? (out['value'] as num).toInt() : 0;
      final piece = _tally.see(kind: '${out['kind'] ?? ''}', value: value, clear: out['clear'] != false);
      if (piece != null && mounted) {
        final te = _te;
        setState(() => _flash = '${askodoxCashSpokenPiece(piece, te)} · +${askodoxCashRupees(piece.amountPaise)}');
        unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxCashSpokenPiece(piece, te), te ? 'te' : 'en'));
      }
    } on AskodoxPosException catch (e) {
      _errors++;
      if (mounted && (e.detail == 'AI_CREDITS_LOW' || e.code == 'AI_CREDITS_LOW')) {
        _tick?.cancel();
        setState(() => _flash = askodoxWords(_te, 'AI Credits అయిపోయాయి.', 'AI Credits are used up.'));
      }
    } catch (_) {
      _errors++;
    } finally {
      _busy = false;
      if (_errors >= 3 && mounted) setState(() => _flash = askodoxWords(_te, 'నెట్ నెమ్మదిగా ఉంది…', 'Slow network…'));
    }
  }

  void _undo() {
    final gone = _tally.undo();
    if (gone == null) return;
    setState(() => _flash = askodoxWords(_te, 'చివరిది తీసేశాను', 'Removed the last one'));
  }

  @override
  void dispose() {
    askodoxCameraDone();
    _tick?.cancel();
    final camera = _camera;
    _camera = null;
    if (camera != null) unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final camera = _camera;
    final lines = _tally.lines;
    return Scaffold(
      key: const Key('askodoxCashLive'),
      backgroundColor: AskodoxLook.camBg,
      appBar: AskodoxAppBar(
        backgroundColor: AskodoxLook.camBg,
        foregroundColor: AskodoxLook.camText,
        titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(askodoxWords(te, 'లైవ్ లెక్క', 'Live count')),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(fit: StackFit.expand, children: [
                  if (_failed)
                    Center(
                        child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(askodoxWords(te, 'కెమెరా తెరవలేకపోయాను. వీడియో లేదా ఫోటోతో లెక్కించండి.', 'Could not open the camera. Count with a video or a photo.'),
                          textAlign: TextAlign.center, style: const TextStyle(color: AskodoxLook.camText)),
                    ))
                  else if (camera != null && camera.value.isInitialized)
                    FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                            width: camera.value.previewSize?.height ?? 480,
                            height: camera.value.previewSize?.width ?? 640,
                            child: CameraPreview(camera)))
                  else
                    const Center(child: CircularProgressIndicator()),
                  Center(
                    child: FractionallySizedBox(
                      widthFactor: 0.8,
                      heightFactor: 0.55,
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              border: Border.all(color: AskodoxLook.camMint, width: 3), borderRadius: BorderRadius.circular(14))),
                    ),
                  ),
                  if (_flash.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 14,
                      child: Center(
                        child: Container(
                          key: const Key('askodoxCashLiveFlash'),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(12)),
                          child: Text(_flash, style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            // Its own light card on the dark camera page, so the answers under the words can be read. On a small phone it
            // scrolls inside itself: the camera and the total keep their room.
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.24),
              child: Material(
              color: AskodoxLook.cardA,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(child: AskodoxTeach(
                id: 'cash-live',
                te: te,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Text(
                      askodoxWords(te, 'ఒక్క నోటు డబ్బాలో పెట్టి తీయండి, తర్వాతది పెట్టండి. ఒకే విలువ నోట్లు వరుసగా అయితే మధ్యలో డబ్బా ఖాళీ చేయండి.', 'Hold one currency note in the box, take it away, then the next. For same-value notes in a row, empty the box in between.'),
                      style: TextStyle(color: AskodoxLook.text, fontSize: 13)),
                ),
              )),
            )),
          ),
          Expanded(
            flex: 3,
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AskodoxLook.camCard, borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Expanded(
                  child: ListView(children: [
                    for (final l in lines)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(children: [
                          Expanded(
                              child: Text('${askodoxCashRupees(l.value * 100)}${l.kind == 'coin' ? (te ? ' నాణెం' : ' coin') : ''} × ${l.count}',
                                  style: const TextStyle(color: AskodoxLook.camText, fontSize: 15))),
                          Text(askodoxCashRupees(l.amountPaise),
                              style: const TextStyle(color: AskodoxLook.camText, fontFeatures: AskodoxLook.figures)),
                        ]),
                      ),
                  ]),
                ),
                const Divider(color: AskodoxLook.camLine),
                Row(children: [
                  Expanded(
                      child: Text('${askodoxCashPieces(lines)} ${te ? 'పీసులు' : askodoxWordsFor('pieces')}',
                          style: const TextStyle(color: AskodoxLook.camMuted))),
                  Text(askodoxCashRupees(askodoxCashTotalPaise(lines)),
                      key: const Key('askodoxCashLiveTotal'),
                      style: const TextStyle(
                          color: AskodoxLook.camMint, fontSize: 26, fontWeight: FontWeight.w900, fontFeatures: AskodoxLook.figures)),
                ]),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxCashLiveUndo'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AskodoxLook.camText, side: const BorderSide(color: AskodoxLook.camEdge), minimumSize: const Size.fromHeight(52)),
                  onPressed: _tally.added.isEmpty ? null : _undo,
                  child: Text(askodoxWords(te, 'చివరిది తీసేయి', 'Remove last')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxCashLiveDone'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: () => Navigator.of(context).pop(_tally.lines),
                  child: Text(askodoxWords(te, 'అయిపోయింది', 'Done')),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
