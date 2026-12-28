import '../../../config/theme/askodox_look.dart';
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../creator_camera/camera_frames.dart';
import '../../creator_camera/frame_guide.dart' show askodoxFrameRotation;
import '../domain/live_face.dart';
import 'live_move_face.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import '../../../core/i18n/app_words.dart';

// The camera page is dark in both looks: these are its colours, once.
const _night = Color(0xFF0F172A);
const _dusk = Color(0xFF1E293B);
const _mist = Color(0xFFCBD5E1);
const _smoke = Color(0xFF94A3B8);
const _slate = Color(0xFF64748B);
const _ringColour = Color(0xFF334155);
const _gold = Color(0xFFE7BE57);
const _green = Color(0xFF22C55E);

/// Owner 2026-11-23: the live face check of attendance. The camera's live picture is read several times a second by
/// Google ML Kit (free, on this phone, no internet needed) and [AskodoxLiveCheck] decides; a phone whose live picture
/// cannot be read takes small photos instead, as before. Nothing is kept: only the last straight picture is returned (the
/// still the owner sees, max ~150 KB). Returns null when the person goes back, the camera is not allowed, or time is up.
///
/// [someoneElse] (owner 2026-12-28): the one who holds the phone marks another person -- the BACK camera points at them.
/// A phone standing on the counter, where people look at the screen themselves, turns it once with the button; kept.
Future<List<int>?> askodoxLiveFaceCheck(BuildContext context, {required bool te, bool someoneElse = false}) =>
    Navigator.of(context).push<List<int>>(
        MaterialPageRoute(builder: (_) => AskodoxLiveFaceScreen(te: te, someoneElse: someoneElse)));

const askodoxLiveFaceFrontKey = 'askodox.livecheck.others.front.v1';

class AskodoxLiveFaceScreen extends StatefulWidget {
  const AskodoxLiveFaceScreen({super.key, required this.te, this.someoneElse = false});
  final bool te, someoneElse;

  @override
  State<AskodoxLiveFaceScreen> createState() => _AskodoxLiveFaceScreenState();
}

class _AskodoxLiveFaceScreenState extends State<AskodoxLiveFaceScreen> {
  CameraController? _camera;
  final _detector = FaceDetector(
      options: FaceDetectorOptions(enableClassification: true, enableTracking: true, performanceMode: FaceDetectorMode.fast));
  AskodoxLiveCheck _check = AskodoxLiveCheck(askodoxLiveMoves());
  String? _error;
  bool _running = false;
  late bool _front = !widget.someoneElse;
  bool _canTurn = false;
  bool _turning = false;

  bool _reading = false;
  int _lastRead = 0;

  /// The live picture gave no reading on this phone: small photos from here on.
  bool _photos = false;

  /// Face reads that failed in a row. The face model lives in Google Play services (app size, owner 2026-11-23); right
  /// after install it may still be downloading -- then every read fails and the person is told so, not "time is up".
  int _failedReads = 0;

  /// The green tick shown for a moment when a move was seen.
  Timer? _tick;
  bool get _justSeen => _tick?.isActive ?? false;

  bool get _te => widget.te;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    askodoxCameraDone();
    _running = false;
    _tick?.cancel();
    unawaited(_camera?.dispose());
    unawaited(_detector.close());
    super.dispose();
  }

  Future<void> _start() async {
    // camera eyes may be using this phone's camera (phase 3 F): ask first; no = this screen closes
    if (!await askodoxCameraClaim(context)) {
      if (mounted) unawaited(Navigator.of(context).maybePop());
      return;
    }
    if (widget.someoneElse) {
      try {
        _front = (await SharedPreferences.getInstance()).getBool(askodoxLiveFaceFrontKey) ?? false;
      } catch (_) {}
    }
    await _open();
  }

  Future<void> _open() async {
    try {
      final cameras = await availableCameras();
      bool side(CameraLensDirection d) => cameras.any((c) => c.lensDirection == d);
      _canTurn = widget.someoneElse && side(CameraLensDirection.front) && side(CameraLensDirection.back);
      final want = _front ? CameraLensDirection.front : CameraLensDirection.back;
      final lens = cameras.where((c) => c.lensDirection == want).firstOrNull ?? cameras.firstOrNull;
      if (lens == null) throw StateError('no camera');
      final camera = CameraController(lens, ResolutionPreset.medium, enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await camera.initialize();
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() => _camera = camera);
      _running = true;
      await _watch();
    } catch (_) {
      if (mounted) {
        setState(() => _error = askodoxWords(_te, 'కెమెరా తెరవలేకపోయా. సెట్టింగ్స్ లో ASKODOX కి కెమెరా అనుమతి ఇవ్వండి.', 'Could not open the camera. Allow the camera for ASKODOX in Settings.'));
      }
    }
  }

  /// The live picture where the phone gives it, else a small photo about twice a second.
  Future<void> _watch() async {
    if (!_photos) {
      try {
        await _camera!.startImageStream(_onFrame);
        return;
      } catch (_) {
        _photos = true;
      }
    }
    unawaited(_loop());
  }

  Future<void> _stopStream() async {
    try {
      if (_camera?.value.isStreamingImages ?? false) await _camera!.stopImageStream();
    } catch (_) {}
  }

  void _onFrame(CameraImage image) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // About eight looks a second: a blink lasts a quarter of a second.
    if (!_running || _reading || now - _lastRead < 110) return;
    _reading = true;
    _lastRead = now;
    unawaited(_readFrame(image).whenComplete(() => _reading = false));
  }

  Future<void> _readFrame(CameraImage image) async {
    final camera = _camera;
    if (camera == null || !mounted) return;
    final List<Face> faces;
    try {
      final bytes = askodoxNv21(image);
      if (bytes == null) throw StateError('unknown picture');
      final turn = askodoxFrameRotation(
          sensor: camera.description.sensorOrientation,
          deviceTurn: askodoxDeviceTurn(camera.value.lockedCaptureOrientation ?? camera.value.deviceOrientation),
          front: camera.description.lensDirection == CameraLensDirection.front);
      faces = await _detector.processImage(InputImage.fromBytes(
          bytes: bytes,
          metadata: InputImageMetadata(
              size: Size(image.width.toDouble(), image.height.toDouble()),
              rotation: InputImageRotationValue.fromRawValue(turn) ?? InputImageRotation.rotation0deg,
              format: InputImageFormat.nv21,
              bytesPerRow: image.width)));
      _failedReads = 0;
    } catch (_) {
      // Six in a row: this phone's live picture cannot be read -- small photos, which also say when the model is not there.
      if (++_failedReads >= 6 && _running && !_photos) {
        _photos = true;
        _failedReads = 0;
        await _stopStream();
        if (_running && mounted) unawaited(_loop());
      }
      return;
    }
    if (!_running || !mounted) return;
    if (!_took(faces)) return;
    // The last straight look was seen: that picture is taken now, and must itself show one straight face.
    _running = false;
    await _stopStream();
    XFile? shot;
    try {
      shot = await camera.takePicture();
      final again = await _detector.processImage(InputImage.fromFilePath(shot.path));
      if (again.length == 1 && _sample(again).straight) {
        final bytes = await File(shot.path).readAsBytes();
        if (mounted) Navigator.of(context).pop(bytes);
        return;
      }
    } catch (_) {
      // below: once more
    } finally {
      await _drop(shot);
    }
    if (mounted) _again();
  }

  AskodoxFaceSample _sample(List<Face> faces) {
    final first = faces.firstOrNull;
    return AskodoxFaceSample(
      faces: faces.length,
      yaw: first?.headEulerAngleY ?? 0,
      pitch: first?.headEulerAngleX ?? 0,
      leftEyeOpen: first?.leftEyeOpenProbability,
      rightEyeOpen: first?.rightEyeOpenProbability,
      trackingId: first?.trackingId,
      widthPx: first?.boundingBox.width ?? 0,
    );
  }

  /// One look goes to the rule; true = the final straight look.
  bool _took(List<Face> faces) {
    final before = _check.done;
    final keep = _check.feed(_sample(faces), DateTime.now());
    if (_check.done > before) {
      // Seen: a tick on the screen, a click and a small shake.
      unawaited(HapticFeedback.mediumImpact());
      unawaited(SystemSound.play(SystemSoundType.click));
      _tick?.cancel();
      _tick = Timer(const Duration(milliseconds: 900), () {
        if (mounted) setState(() {});
      });
    }
    if (!keep && _check.state == AskodoxLiveState.failed) {
      _running = false;
      unawaited(_stopStream());
      _error = askodoxWords(_te, 'సమయం అయిపోయింది. మళ్ళీ ప్రయత్నించండి — చెప్పినట్టు తల కదపండి.', 'Time is up. Try again — move your head as asked.');
    }
    if (mounted) setState(() {});
    return keep;
  }

  Future<void> _drop(XFile? shot) async {
    if (shot == null) return;
    try {
      await File(shot.path).delete();
    } catch (_) {}
  }

  Future<void> _loop() async {
    while (_running && mounted) {
      final camera = _camera;
      if (camera == null || !camera.value.isInitialized) return;
      XFile? shot;
      try {
        shot = await camera.takePicture();
        final List<Face> faces;
        try {
          faces = await _detector.processImage(InputImage.fromFilePath(shot.path));
          _failedReads = 0;
        } catch (_) {
          if (++_failedReads >= 4) {
            _running = false;
            if (mounted) {
              setState(() => _error = askodoxWords(_te, 'ముఖం చెక్ ఈ ఫోన్‌లో ఇంకా సిద్ధం అవుతోంది (Google Play services). నెట్ ఆన్ చేసి ఒక నిమిషం తర్వాత మళ్ళీ నొక్కండి.', 'The face check is still getting ready on this phone (Google Play services). Turn on the internet and try again in a minute.'));
            }
            return;
          }
          continue;
        }
        if (!_running || !mounted) return;
        if (_took(faces)) {
          final bytes = await File(shot.path).readAsBytes();
          _running = false;
          if (mounted) Navigator.of(context).pop(bytes);
          return;
        }
      } catch (_) {
        // one bad frame is skipped
      } finally {
        await _drop(shot);
      }
    }
  }

  /// A new try on the same page (new random moves), so the still still goes back to whoever asked.
  void _again() {
    setState(() {
      _error = null;
      _failedReads = 0;
      _check = AskodoxLiveCheck(askodoxLiveMoves());
    });
    if (_camera == null) {
      unawaited(_open());
    } else {
      _running = true;
      unawaited(_watch());
    }
  }

  /// Front <-> back, kept for the next person (a phone standing on the counter stays on the front one).
  Future<void> _turnCamera() async {
    if (_turning) return;
    _turning = true;
    _running = false;
    final old = _camera;
    await _stopStream();
    if (!mounted) return;
    setState(() {
      _camera = null;
      _front = !_front;
      _check = AskodoxLiveCheck(askodoxLiveMoves());
      _failedReads = 0;
    });
    try {
      await (await SharedPreferences.getInstance()).setBool(askodoxLiveFaceFrontKey, _front);
    } catch (_) {}
    await old?.dispose();
    if (mounted) await _open();
    _turning = false;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        key: const Key('askodoxLiveFace'),
        backgroundColor: _night,
        appBar: AskodoxAppBar(
          backgroundColor: _night,
          foregroundColor: Colors.white,
          titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
          title: Text(askodoxWords(_te, 'ముఖం లైవ్ చెక్', 'Live face check')),
          actions: [
            if (_canTurn)
              IconButton(
                key: const Key('askodoxLiveFaceTurn'),
                tooltip: askodoxWords(_te, 'కెమెరా మార్చు', 'Switch the camera'),
                onPressed: () => unawaited(_turnCamera()),
                icon: const Icon(Icons.cameraswitch_rounded),
              ),
          ],
        ),
        body: SafeArea(
          child: _error != null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(_error!,
                        key: const Key('askodoxLiveFaceError'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _again, child: Text(askodoxWords(_te, 'మళ్ళీ', 'Try again'))),
                    TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(askodoxWords(_te, 'వెనక్కి', 'Back'), style: const TextStyle(color: _mist))),
                  ]),
                )
              : AskodoxLiveFaceBody(
                  te: _te,
                  check: _check,
                  justSeen: _justSeen,
                  tell: widget.someoneElse && !_front,
                  camera: _camera == null
                      ? const ColoredBox(color: _dusk, child: Center(child: CircularProgressIndicator()))
                      : CameraPreview(_camera!),
                ),
        ),
      );
}

/// What the check shows: the drawn face doing the asked move, the camera with a ring that fills as the move is seen, a big
/// tick the moment it is seen, and the three moves below with their ticks.
class AskodoxLiveFaceBody extends StatelessWidget {
  const AskodoxLiveFaceBody(
      {super.key, required this.te, required this.check, required this.camera, this.justSeen = false, this.tell = false, this.at});
  final bool te, justSeen;

  /// The one who reads the screen tells the other person what to do (back camera).
  final bool tell;
  final AskodoxLiveCheck check;
  final Widget camera;

  /// Fixed moment of the drawn face (pictures, tests).
  final double? at;

  
  @override
  Widget build(BuildContext context) {
    final move = check.current;
    final hint = askodoxLiveHintWords(check.hint);
    final words = move == null ? null : (tell ? askodoxLiveTellWords(move) : askodoxLiveMoveWords(move));
    final ask = justSeen
        ? (tell
            ? askodoxWords(te, 'చూశాను. ఇప్పుడు నేరుగా చూడమనండి', 'Seen. Now ask them to look straight')
            : askodoxWords(te, 'చూశాను. ఇప్పుడు నేరుగా చూడండి', 'Seen. Now look straight'))
        : check.state == AskodoxLiveState.lookStraight || words == null
            ? (tell
                ? askodoxWords(te, 'కెమెరా వాళ్ళ ముఖం వైపు పెట్టండి', 'Point the camera at their face')
                : askodoxWords(te, 'నేరుగా ఫోన్ వైపు చూడండి', 'Look straight at the phone'))
            : (te ? words.$2 : askodoxInWords(words.$1));
    final small = MediaQuery.sizeOf(context).height < 680;
    return Column(children: [
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(children: [
          AskodoxMoveFace(key: const Key('askodoxLiveFaceShow'), move: move, size: small ? 76 : 100, at: at),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ask,
                  key: const Key('askodoxLiveFaceAsk'),
                  style: TextStyle(
                      color: justSeen ? _green : Colors.white, fontSize: small ? 19 : 22, height: 1.35, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(
                  hint.$1.isEmpty
                      ? (te ? '${check.done} / ${check.moves.length} అయ్యాయి' : askodoxFill('{0} / {1} done', [check.done, check.moves.length]))
                      : (te ? hint.$2 : askodoxInWords(hint.$1)),
                  key: const Key('askodoxLiveFaceHint'),
                  style: const TextStyle(color: _mist, fontSize: 15)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: Center(
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: CustomPaint(
              foregroundPainter: _RingPainter(justSeen ? 1 : check.seen, justSeen),
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: Stack(fit: StackFit.expand, children: [
                  ClipOval(child: camera),
                  if (justSeen)
                    const Center(
                      child: CircleAvatar(
                          key: Key('askodoxLiveFaceSeen'),
                          radius: 44,
                          backgroundColor: _green,
                          child: Icon(Icons.check_rounded, color: Colors.white, size: 64)),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 10, 22, 6),
        child: Column(children: [
          for (var i = 0; i < check.moves.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Icon(i < check.done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    key: ValueKey('askodoxLiveFaceMove-$i-${i < check.done}'),
                    color: i < check.done ? _green : _slate,
                    size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(te ? askodoxLiveMoveWords(check.moves[i]).$2 : askodoxInWords(askodoxLiveMoveWords(check.moves[i]).$1),
                      style: TextStyle(
                          color: i < check.done
                              ? _green
                              : i == check.done
                                  ? Colors.white
                                  : _mist,
                          fontWeight: i <= check.done ? FontWeight.w800 : FontWeight.w600)),
                ),
              ]),
            ),
        ]),
      ),
      if (!small)
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
          child: Text(
              askodoxWords(te, 'ప్రతిసారీ కదలికలు వేరే వరుసలో — ఫోటో పెట్టి మోసం చేయలేరు. ఫోటో ఉంచం, చివరి ఒక్క చిత్రం ఓనర్‌కి మాత్రమే.', 'The order changes every time — a photo cannot do it. Only the last picture goes to the owner.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: _smoke, fontSize: 12)),
        ),
    ]);
  }
}

/// The ring round the face: gold while the move grows, green when it was seen.
class _RingPainter extends CustomPainter {
  _RingPainter(this.part, this.seen);
  final double part;
  final bool seen;

  @override
  void paint(Canvas canvas, Size size) {
    final box = (Offset.zero & size).deflate(4);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(box, pen..color = _ringColour);
    if (part > 0.02) {
      canvas.drawArc(box, -1.5707963, 6.2831853 * part, false, pen..color = seen ? _green : _gold);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.part != part || old.seen != seen;
}
