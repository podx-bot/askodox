import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../glasses/glasses_mode.dart';
import '../native_video/native_video.dart';
import 'auto_dub_screen.dart';
import 'creator_library.dart';
import 'creator_upload.dart';
import 'frame_guide.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import 'package:podx/features/camera_eyes/screen_rest.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Noise filter (owner 2026-12-03): the sound is recorded through the phone's own voice path (its noise suppressor),
/// then joined under the video on the phone (`AskodoxCleanAudio.kt`).
const _cleanAudio = MethodChannel('com.askodox.app/clean_audio');

/// Creator Camera (owner 2026-12-03, "no motor tripod"): record a video while the phone watches the frame.
/// * Before recording: the face is found on the phone (Google ML Kit, free, no internet) and a voice says where to
///   move; the light is checked.
/// * While recording: going out of the frame PAUSES the recording (so that part is never in the video) and the voice
///   speaks only while paused (never into the clip); coming back goes on by itself. The pause button and the play /
///   pause key of Bluetooth earbuds / glasses (Glasses Mode) pause and go on too. Small drifts = a vibration only.
/// * Zoom (owner 2026-12-04): pinch with two fingers or the 1x / 2x / 5x chips; too much zoom or a soft picture is
///   said before recording ("put the phone closer, zoom out") and shown while recording. Upright or sideways phone:
///   the face is read in the upright picture either way, and the video keeps the way the phone was held at Record.
/// * After (owner 2026-12-04, "gallery lo kaadu, ASKODOX lo ki"): the take is kept INSIDE ASKODOX by itself -- in the
///   app's own folder on the phone (never the gallery) and copied to the person's ASKODOX account as a private draft.
///   "My videos" lists them; "Post in ASKODOX" sends one to staff review; Share sends it out.
class AskodoxCreatorCameraScreen extends ConsumerStatefulWidget {
  const AskodoxCreatorCameraScreen({super.key});

  @override
  ConsumerState<AskodoxCreatorCameraScreen> createState() => _CreatorCameraState();
}

enum _Stage { check, recording, done }

class _CreatorCameraState extends ConsumerState<AskodoxCreatorCameraScreen> {
  CameraController? _camera;
  List<CameraDescription> _cameras = const [];
  bool _back = true;
  String? _error;
  _Stage _stage = _Stage.check;

  final _detector = FaceDetector(
      options: FaceDetectorOptions(performanceMode: FaceDetectorMode.fast, minFaceSize: 0.05));
  bool _busy = false;
  int _lastRead = 0;
  AskodoxFrameHint _hint = AskodoxFrameHint.out;
  AskodoxFrameBox? _face;
  AskodoxLight _light = AskodoxLight.ok;
  int _failedReads = 0;

  // Voice
  bool _voiceOn = true;
  bool _autoPause = true;

  // Noise filter (owner 2026-12-04: "noise cancellation avaledu"): ON by itself on phones that can pause a sound
  // recording; `_noiseOnPhone` = the phone also has its own noise suppressor (ASKODOX's own filter runs everywhere).
  bool _clean = false;
  bool? _noiseOnPhone;
  bool _cleanChosen = false;

  // Zoom
  double _zoom = 1, _minZoom = 1, _maxZoom = 1, _pinchFrom = 1;
  int _zoomSentAt = 0;
  AskodoxClarity _clarity = AskodoxClarity.fine;

  // Kept in ASKODOX
  late final AskodoxCreatorLibrary _library;
  AskodoxCreatorClip? _clip;
  String _saveState = ''; // '' | saving | saved | local | failed | posting | posted
  String _saveNote = '';
  bool _cleanRecording = false;
  String _spoken = '';
  int _spokenAt = 0;
  int _buzzAt = 0;

  // Recording
  AskodoxFrameWatch _watch = AskodoxFrameWatch();
  final Stopwatch _take = Stopwatch();
  Timer? _tick;
  bool _resuming = false;
  bool _starting = false;
  XFile? _video;
  VideoPlayerController? _player;
  int _glassesSeen = 0;
  late final AskodoxGlassesMode _glassesMode;

  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return code == 'te' || code == 'hi' ? code : 'en';
  }

  bool get _te => _lang == 'te';

  @override
  void initState() {
    super.initState();
    _library = AskodoxCreatorLibrary(account: ref.read(authSessionProvider).user?.id);
    // The earbuds / glasses key belongs to this screen while it is open (it never jumps to the chat from here).
    _glassesMode = ref.read(askodoxGlassesProvider.notifier);
    _glassesSeen = ref.read(askodoxGlassesProvider).testPresses;
    // After the first frame: changing a provider while the tree builds is an error (Screen Auditor 2026-12-05).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _glassesMode.testing(true);
    });
    unawaited(_keepScreenOn(true));
    unawaited(_boot());
  }

  @override
  void dispose() {
    askodoxCameraDone();
    _tick?.cancel();
    unawaited(_stopVoice());
    unawaited(_keepScreenOn(false));
    final mode = _glassesMode;
    Future.microtask(() {
      try {
        mode.testing(false);
      } catch (_) {}
    });
    if (_cleanRecording) unawaited(_cleanCall('cancel'));
    unawaited(_camera?.dispose());
    unawaited(_detector.close());
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _keepScreenOn(bool on) => on ? AskodoxScreenRest.instance.watch(this, dim: false) : AskodoxScreenRest.instance.stop(this);

  /// The filter is known first, so the camera opens once (with or without its own sound).
  Future<void> _boot() async {
    await _checkNoiseFilter();
    await _open();
  }

  Future<void> _checkNoiseFilter() async {
    try {
      final got = await _cleanAudio.invokeMapMethod<String, Object?>('available');
      // Android 6 cannot pause a sound recording: the sound would run ahead of the video, so no filter there.
      if (got == null || got['pause'] != true) return;
      if (!mounted) return;
      setState(() {
        _noiseOnPhone = got['noise'] == true || got['own'] == true;
        // On by itself (owner 2026-12-04); the person can still switch it off on the chip.
        if (!_cleanChosen) _clean = true;
      });
    } catch (_) {
      // An older build without the filter: the chip stays hidden.
    }
  }

  Future<Object?> _cleanCall(String method, [Map<String, Object?>? args]) async {
    try {
      return await _cleanAudio.invokeMethod<Object?>(method, args);
    } catch (_) {
      return null;
    }
  }

  /// The filter switch: the camera is opened again without (or with) its own sound.
  Future<void> _setClean(bool on, {bool byHand = false}) async {
    if (byHand) _cleanChosen = true;
    if (_stage != _Stage.check || on == _clean) return;
    final old = _camera;
    setState(() {
      _clean = on;
      _camera = null;
    });
    try {
      await old?.stopImageStream();
    } catch (_) {}
    await old?.dispose();
    await _open();
  }

  Future<void> _open() async {
    // camera eyes may be using this phone's camera (phase 3 F): ask first; no = this screen closes
    if (!await askodoxCameraClaim(context)) {
      if (mounted) unawaited(Navigator.of(context).maybePop());
      return;
    }
    try {
      if (_cameras.isEmpty) _cameras = await availableCameras();
      final want = _back ? CameraLensDirection.back : CameraLensDirection.front;
      final desc = _cameras.where((c) => c.lensDirection == want).firstOrNull ?? _cameras.firstOrNull;
      if (desc == null) throw StateError('no camera');
      CameraController camera;
      try {
        // 1080p at about 3.5 Mbit/s: a talking video stays clear and about 26 MB a minute (it goes up to ASKODOX).
        camera = CameraController(desc, ResolutionPreset.veryHigh,
            enableAudio: !_clean, videoBitrate: 3500000, imageFormatGroup: ImageFormatGroup.nv21);
        await camera.initialize();
      } catch (_) {
        // A smaller phone: one step down.
        camera = CameraController(desc, ResolutionPreset.high,
            enableAudio: !_clean, videoBitrate: 2500000, imageFormatGroup: ImageFormatGroup.nv21);
        await camera.initialize();
      }
      try {
        _minZoom = await camera.getMinZoomLevel();
        _maxZoom = await camera.getMaxZoomLevel();
      } catch (_) {
        _minZoom = _maxZoom = 1;
      }
      _zoom = _minZoom;
      if (!mounted) {
        await camera.dispose();
        return;
      }
      final old = _camera;
      setState(() {
        _camera = camera;
        _error = null;
      });
      await old?.dispose();
      await camera.startImageStream(_onFrame);
    } catch (_) {
      if (mounted) {
        setState(() => _error = askodoxWords(_te, 'కెమెరా / మైక్ తెరవలేకపోయా. సెట్టింగ్స్ లో ASKODOX కి కెమెరా, మైక్ అనుమతి ఇవ్వండి.', 'Could not open the camera / mic. Allow the camera and the microphone for ASKODOX in Settings.'));
      }
    }
  }

  Future<void> _switchCamera() async {
    if (_stage != _Stage.check) return;
    final old = _camera;
    setState(() {
      _back = !_back;
      _camera = null;
    });
    try {
      await old?.stopImageStream();
    } catch (_) {}
    await old?.dispose();
    await _open();
  }

  // ---------------------------------------------------------------------------------------------------- reading

  void _onFrame(CameraImage image) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_busy || now - _lastRead < 330) return;
    _busy = true;
    _lastRead = now;
    unawaited(_read(image).whenComplete(() => _busy = false));
  }

  Future<void> _read(CameraImage image) async {
    final camera = _camera;
    if (camera == null || !mounted) return;
    final nv21 = _nv21(image);
    if (nv21 == null) return;
    // The face is read in the upright picture whichever way the phone is held (owner 2026-12-04).
    final turn = askodoxFrameRotation(
        sensor: camera.description.sensorOrientation,
        deviceTurn: _deviceTurn(camera.value.lockedCaptureOrientation ?? camera.value.deviceOrientation),
        front: camera.description.lensDirection == CameraLensDirection.front);
    final rotation = InputImageRotationValue.fromRawValue(turn) ?? InputImageRotation.rotation0deg;
    final List<Face> faces;
    try {
      faces = await _detector.processImage(InputImage.fromBytes(
        bytes: nv21,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: image.width,
        ),
      ));
      _failedReads = 0;
    } catch (_) {
      if (++_failedReads == 6 && mounted) {
        setState(() => _error = askodoxWords(_te, 'ముఖం చూసే భాగం ఈ ఫోన్ లో ఇంకా సిద్ధం అవుతోంది (Google Play services). నెట్ ఆన్ చేసి ఒక నిమిషం తర్వాత మళ్ళీ తెరవండి.', 'The face finder is still getting ready on this phone (Google Play services). Turn on the internet and open again in a minute.'));
      }
      return;
    }
    // ML Kit gives boxes in the upright picture: turned 90 / 270 -> width and height swap.
    final turned = rotation == InputImageRotation.rotation90deg || rotation == InputImageRotation.rotation270deg;
    final w = (turned ? image.height : image.width).toDouble(), h = (turned ? image.width : image.height).toDouble();
    final boxes = [
      for (final f in faces)
        AskodoxFrameBox(f.boundingBox.left / w, f.boundingBox.top / h, f.boundingBox.right / w, f.boundingBox.bottom / h),
    ];
    final hint = askodoxFrameHint(boxes);
    final light = askodoxLightOf(askodoxAverageLuma(nv21, count: image.width * image.height));
    final sharp = askodoxSharpness(nv21, image.width, image.height);
    final clarity = askodoxClarityOf(zoom: _zoom, sharpness: sharp, lightOk: light == AskodoxLight.ok);
    if (!mounted) return;
    setState(() {
      _hint = hint;
      _light = light;
      _clarity = clarity;
      _face = boxes.isEmpty ? null : boxes.reduce((a, b) => a.width * a.height >= b.width * b.height ? a : b);
    });
    _afterReading(hint, light);
  }

  /// NV21 bytes of a frame (the camera gives NV21 when asked; some phones still give YUV 420 planes).
  Uint8List? _nv21(CameraImage image) {
    if (image.planes.length == 1) return image.planes.first.bytes;
    if (image.planes.length != 3) return null;
    final w = image.width, h = image.height;
    final out = Uint8List(w * h + 2 * (w ~/ 2) * (h ~/ 2));
    final y = image.planes[0];
    var o = 0;
    for (var row = 0; row < h; row++) {
      out.setRange(o, o + w, y.bytes, row * y.bytesPerRow);
      o += w;
    }
    final u = image.planes[1], v = image.planes[2];
    final px = u.bytesPerPixel ?? 1;
    for (var row = 0; row < h ~/ 2; row++) {
      for (var col = 0; col < w ~/ 2; col++) {
        final i = row * u.bytesPerRow + col * px;
        if (i >= v.bytes.length || i >= u.bytes.length) return out;
        out[o++] = v.bytes[i];
        out[o++] = u.bytes[i];
      }
    }
    return out;
  }

  void _afterReading(AskodoxFrameHint hint, AskodoxLight light) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_stage == _Stage.check) {
      if (_starting) return;
      // Before recording the voice may speak freely (nothing is being recorded).
      _say(_checkLine(hint, light), now, gapMs: 3500);
      return;
    }
    if (_stage != _Stage.recording || _resuming) return;
    final step = _watch.reading(hint, _take.elapsedMilliseconds);
    if (step == AskodoxRecordStep.pause) {
      unawaited(_pauseRecording(byHand: false));
    } else if (step == AskodoxRecordStep.resume) {
      unawaited(_resumeRecording());
    } else if (_watch.paused && _watch.pausedFor == AskodoxCutReason.out) {
      // Paused because they left: the voice guides them back (nothing is recorded now).
      _say(askodoxFrameLine(hint, _lang), now, gapMs: 3000);
    } else if (!_watch.paused && hint != AskodoxFrameHint.ok && hint != AskodoxFrameHint.out && now - _buzzAt > 4000) {
      // A small drift while recording: a vibration only -- a voice now would be in the video.
      _buzzAt = now;
      unawaited(HapticFeedback.heavyImpact());
    }
  }

  /// The one line that matters most now: out of the frame, then light, then zoom / clarity, then where to stand.
  String _checkLine(AskodoxFrameHint hint, AskodoxLight light) {
    if (hint == AskodoxFrameHint.out) return askodoxFrameLine(hint, _lang);
    if (light != AskodoxLight.ok) return askodoxCameraLine(light == AskodoxLight.dark ? 'dark' : 'bright', _lang);
    final clear = askodoxClarityLine(_clarity, _lang);
    return clear.isNotEmpty ? clear : askodoxFrameLine(hint, _lang);
  }

  static int _deviceTurn(DeviceOrientation o) => switch (o) {
        DeviceOrientation.portraitUp => 0,
        DeviceOrientation.landscapeLeft => 90,
        DeviceOrientation.portraitDown => 180,
        DeviceOrientation.landscapeRight => 270,
      };

  bool get _sideways {
    final o = _camera?.value.lockedCaptureOrientation ?? _camera?.value.deviceOrientation;
    return o == DeviceOrientation.landscapeLeft || o == DeviceOrientation.landscapeRight;
  }

  // ------------------------------------------------------------------------------------------------------- zoom

  Future<void> _setZoom(double value, {bool now = false}) async {
    final camera = _camera;
    if (camera == null) return;
    final z = value.clamp(_minZoom, _maxZoom).toDouble();
    if (mounted) setState(() => _zoom = z);
    final t = DateTime.now().millisecondsSinceEpoch;
    if (!now && t - _zoomSentAt < 40) return; // a pinch sends many steps: the camera gets ~25 a second
    _zoomSentAt = t;
    try {
      await camera.setZoomLevel(z);
    } catch (_) {}
  }

  List<double> get _zoomSteps => [
        for (final z in const [1.0, 2.0, 5.0])
          if (z >= _minZoom && z <= _maxZoom) z,
      ];

  // ------------------------------------------------------------------------------------------------------ voice

  void _say(String line, int now, {int gapMs = 3000}) {
    if (!_voiceOn || line.isEmpty) return;
    // The same line is not said again for a while (a person standing right is told once, not every few seconds).
    if (line == _spoken && now - _spokenAt < 12000) return;
    if (now - _spokenAt < gapMs) return;
    _spoken = line;
    _spokenAt = now;
    unawaited(_speak(line));
  }

  Future<void> _speak(String line) async {
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
      await _device.invokeMethod<bool>('speakReply', {'text': line, 'languageCode': _lang, 'voicePreference': 'female', 'allowPhoneVoice': true});
    } catch (_) {}
  }

  Future<void> _stopVoice() async {
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
  }

  /// About how long the phone voice needs for [line] (the recording goes on only after it).
  Duration _speechTime(String line) => Duration(milliseconds: (900 + line.length * 75).clamp(1200, 4500));

  // -------------------------------------------------------------------------------------------------- recording

  Future<void> _start() async {
    final camera = _camera;
    if (camera == null || _stage != _Stage.check) return;
    _starting = true;
    final startLine = askodoxCameraLine('start', _lang);
    if (_voiceOn) {
      await _speak(startLine);
      await Future<void>.delayed(_speechTime(startLine));
    }
    if (_clean) {
      // The clean sound starts first; without it the video would have no sound, so nothing starts.
      _cleanRecording = await _cleanCall('start') == true;
      if (!_cleanRecording) {
        _starting = false;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(askodoxWords(_te, 'నాయిస్ ఫిల్టర్ తో మైక్ తెరవలేకపోయా. ఫిల్టర్ ఆఫ్ చేసి రికార్డ్ చేయండి.', 'Could not open the mic with the noise filter. Turn the filter off and record.'))));
        }
        return;
      }
    }
    try {
      try {
        await camera.stopImageStream();
      } catch (_) {}
      // The video keeps the way the phone is held now (upright or sideways), even if it turns while recording.
      try {
        await camera.lockCaptureOrientation();
      } catch (_) {}
      await camera.startVideoRecording(onAvailable: _onFrame);
      // The clean sound is written from the moment the picture really started (never ahead of it).
      if (_cleanRecording) await _cleanCall('go');
    } catch (_) {
      if (_cleanRecording) {
        _cleanRecording = false;
        await _cleanCall('cancel');
      }
      _starting = false;
      if (mounted) {
        setState(() => _error = askodoxWords(_te, 'రికార్డ్ మొదలవ్వలేదు. మళ్ళీ ప్రయత్నించండి.', 'Recording did not start. Try again.'));
      }
      return;
    }
    _watch = AskodoxFrameWatch(autoPause: _autoPause);
    _take
      ..reset()
      ..start();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
    _starting = false;
    if (mounted) setState(() => _stage = _Stage.recording);
  }

  Future<void> _pauseRecording({required bool byHand}) async {
    final camera = _camera;
    if (camera == null || _stage != _Stage.recording) return;
    if (byHand) _watch.pauseByHand(_take.elapsedMilliseconds);
    try {
      await camera.pauseVideoRecording();
    } catch (_) {}
    if (_cleanRecording) await _cleanCall('pause');
    if (mounted) setState(() {});
    final line = askodoxCameraLine(byHand ? 'paused' : 'paused_out', _lang);
    _spokenAt = 0;
    _say(line, DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> _resumeRecording({bool byHand = false}) async {
    final camera = _camera;
    if (camera == null || _stage != _Stage.recording || _resuming) return;
    _resuming = true;
    if (byHand) _watch.resumeByHand(_take.elapsedMilliseconds);
    // Said while still paused, so the voice is never inside the video.
    final line = askodoxCameraLine('resumed', _lang);
    if (_voiceOn) {
      await _speak(line);
      await Future<void>.delayed(_speechTime(line));
    }
    try {
      await camera.resumeVideoRecording();
    } catch (_) {}
    if (_cleanRecording) await _cleanCall('resume');
    _resuming = false;
    if (mounted) setState(() {});
  }

  void _togglePause() {
    if (_stage != _Stage.recording) return;
    if (_watch.paused) {
      unawaited(_resumeRecording(byHand: true));
    } else {
      unawaited(_pauseRecording(byHand: true));
    }
  }

  Future<void> _stop() async {
    final camera = _camera;
    if (camera == null || _stage != _Stage.recording) return;
    _tick?.cancel();
    _watch.stop(_take.elapsedMilliseconds);
    _take.stop();
    XFile? file;
    try {
      file = await camera.stopVideoRecording();
    } catch (_) {}
    try {
      await camera.unlockCaptureOrientation();
    } catch (_) {}
    var mixNote = '';
    if (_cleanRecording) {
      _cleanRecording = false;
      final audio = '${await _cleanCall('stop') ?? ''}';
      if (file != null && audio.isNotEmpty) {
        final out = '${File(file.path).parent.path}/askodox-clean-${DateTime.now().millisecondsSinceEpoch}.mp4';
        if (await _cleanCall('mux', {'video': file.path, 'audio': audio, 'out': out}) == true) {
          file = XFile(out);
        } else {
          mixNote = askodoxWords(_te, 'శుభ్రమైన శబ్దం వీడియోతో కలవలేదు.', 'The clean sound could not be joined to the video.');
        }
      } else if (file != null) {
        mixNote = askodoxWords(_te, 'శబ్దం రికార్డ్ కాలేదు.', 'The sound was not recorded.');
      }
    }
    if (!mounted) return;
    if (mixNote.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mixNote)));
    }
    if (file == null) {
      setState(() => _error = askodoxWords(_te, 'వీడియో సేవ్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'The video was not saved. Try again.'));
      return;
    }
    // Kept INSIDE ASKODOX at once (the app's own folder, never the gallery), then copied to the person's account.
    var path = file.path;
    try {
      final clip = await _library.keep(file.path);
      _clip = clip;
      path = clip.path;
    } catch (_) {
      _clip = null;
    }
    if (!mounted) return;
    final player = VideoPlayerController.file(File(path));
    setState(() {
      _video = XFile(path);
      _player = player;
      _stage = _Stage.done;
    });
    unawaited(_toAskodox());
    try {
      await player.initialize();
      await player.setLooping(true);
      if (mounted) setState(() {});
    } catch (_) {}
    if (_voiceOn) unawaited(_speak(askodoxCameraLine('done', _lang, count: _watch.cuts.length)));
  }

  Future<void> _again() async {
    final old = _player;
    setState(() {
      _player = null;
      _video = null;
      _clip = null;
      _saveState = '';
      _saveNote = '';
      _stage = _Stage.check;
      _watch = AskodoxFrameWatch(autoPause: _autoPause);
    });
    await old?.dispose();
    try {
      await _camera?.startImageStream(_onFrame);
    } catch (_) {
      await _open();
    }
  }

  /// Copies the take to the person's ASKODOX account (a private draft) or, with [post], sends it to staff review.
  /// The video always stays in the app's own folder on the phone first, so nothing is lost without internet.
  Future<void> _toAskodox({bool post = false}) async {
    final start = _clip;
    if (start == null) {
      setState(() {
        _saveState = 'failed';
        _saveNote = askodoxWords(_te, 'వీడియో దాచలేకపోయా. "షేర్" తో పంపండి.', 'Could not keep the video. Use "Share".');
      });
      return;
    }
    final signedIn = ref.read(authSessionProvider).user != null;
    if (!signedIn) {
      setState(() {
        _saveState = 'local';
        _saveNote = askodoxWords(_te, 'ASKODOX లోపల ఈ ఫోన్ లో ఉంది. మీ ASKODOX ఖాతాలోకి వెళ్ళాలంటే సైన్ ఇన్ చేయండి.', 'Kept inside ASKODOX on this phone. Sign in to put it in your ASKODOX account.');
      });
      return;
    }
    setState(() {
      _saveState = post ? 'posting' : 'saving';
      _saveNote = '';
    });
    var clip = start;
    final error = await askodoxCreatorUpload(ref.read(nativeVideoRepositoryProvider), _library, start,
        post: post, onMarked: (c) => clip = c);
    if (!mounted) return;
    _clip = clip;
    setState(() {
      if (error == null) {
        _saveState = clip.posted ? 'posted' : 'saved';
        _saveNote = '';
      } else {
        _saveState = 'failed';
        _saveNote = askodoxCreatorUploadProblem(error, _lang);
      }
    });
  }

  Future<void> _share() async {
    final file = _video;
    if (file == null) return;
    await askodoxShareCreatorVideo(file.path, _te);
  }

  // ------------------------------------------------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    // Earbuds / glasses key: pause / go on while recording.
    ref.listen<int>(askodoxGlassesProvider.select((s) => s.testPresses), (previous, next) {
      if (next > _glassesSeen) {
        _glassesSeen = next;
        if (_stage == _Stage.recording) {
          _togglePause();
        } else if (_stage == _Stage.check) {
          unawaited(_start());
        }
      }
    });
    final te = _te;
    return Scaffold(
      key: const Key('askodoxCreatorCamera'),
      backgroundColor: AskodoxLook.camBg,
      appBar: AskodoxAppBar(
        backgroundColor: AskodoxLook.camBg,
        foregroundColor: AskodoxLook.camText,
        titleTextStyle: TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(askodoxWords(te, 'క్రియేటర్ కెమెరా', 'Creator Camera')),
        actions: [
          if (_stage == _Stage.recording) _recChip(te),
          if (_stage != _Stage.recording)
            TextButton.icon(
              key: const Key('askodoxCreatorCameraMine'),
              onPressed: () => askodoxOpenCreatorVideos(context, te: te),
              style: TextButton.styleFrom(foregroundColor: AskodoxLook.camText),
              icon: const Icon(Icons.video_library_rounded),
              label: Text(askodoxWords(te, 'నా వీడియోలు', 'My videos')),
            ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? _errorView(te)
            : (_stage == _Stage.done ? _doneView(te) : _cameraView(te)),
      ),
    );
  }

  Widget _errorView(bool te) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(_error!,
              key: const Key('askodoxCreatorCameraError'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AskodoxLook.camText, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: () {
                setState(() => _error = null);
                unawaited(_open());
              },
              child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );

  Widget _recChip(bool te) {
    final paused = _watch.paused;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Center(
        child: Container(
          key: const Key('askodoxCreatorCameraRec'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
              color: paused ? AskodoxLook.camGlass2 : AskodoxLook.camRec, borderRadius: BorderRadius.circular(99)),
          child: Text(
              paused ? (askodoxWords(te, 'పాజ్', 'Paused')) : 'REC ${askodoxClock(_take.elapsedMilliseconds - _cutSoFar())}',
              style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800, fontSize: 13)),
        ),
      ),
    );
  }

  /// Time not in the clip so far (closed parts + the pause now open).
  int _cutSoFar() => _watch.cuts.fold(0, (sum, c) => sum + c.ms);

  Widget _cameraView(bool te) {
    final camera = _camera;
    final good = _hint == AskodoxFrameHint.ok;
    final color = good ? AskodoxLook.camInPlace : AskodoxLook.accent;
    final glassesOn = ref.watch(askodoxGlassesProvider).on;
    final clear = askodoxClarityLine(_clarity, _lang);
    final line = _stage == _Stage.check
        ? _checkLine(_hint, _light)
        : (_watch.paused && _watch.pausedFor == AskodoxCutReason.paused
            ? askodoxCameraLine('paused', _lang)
            // While recording the voice stays quiet (it would be in the video): zoom / clarity is shown here.
            : (_hint != AskodoxFrameHint.out && clear.isNotEmpty ? clear : askodoxFrameLine(_hint, _lang)));
    return Column(children: [
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: camera == null || !camera.value.isInitialized
                ? const AskodoxPageLoading()
                : LayoutBuilder(builder: (context, box) {
                    final face = _face;
                    final size = camera.value.previewSize;
                    // The preview's long side follows the phone: upright = tall, sideways = wide.
                    final w = size == null ? box.maxWidth : (_sideways ? size.width : size.height);
                    final h = size == null ? box.maxHeight : (_sideways ? size.height : size.width);
                    return Stack(fit: StackFit.expand, children: [
                      // Zoom with two fingers (owner 2026-12-04: "camera ki zoom undi kani zoom avvatledu").
                      GestureDetector(
                        key: const Key('askodoxCreatorCameraPinch'),
                        onScaleStart: (_) => _pinchFrom = _zoom,
                        onScaleUpdate: (d) {
                          if (d.pointerCount >= 2) unawaited(_setZoom(_pinchFrom * d.scale));
                        },
                        onScaleEnd: (_) => unawaited(_setZoom(_zoom, now: true)),
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(width: w, height: h, child: CameraPreview(camera)),
                        ),
                      ),
                      // The good zone, green when the person is in place.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            margin: EdgeInsets.symmetric(horizontal: box.maxWidth * 0.2, vertical: box.maxHeight * 0.08),
                            decoration: BoxDecoration(
                                border: Border.all(color: color, width: 3), borderRadius: BorderRadius.circular(16)),
                          ),
                        ),
                      ),
                      if (_maxZoom > _minZoom + 0.05)
                        Positioned(
                          top: 10,
                          left: 0,
                          right: 0,
                          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            for (final z in _zoomSteps)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: ChoiceChip(
                                  key: Key('askodoxCreatorCameraZoom-${z.round()}'),
                                  selected: (_zoom - z).abs() < 0.15,
                                  label: Text('${z.round()}x'),
                                  onSelected: (_) => unawaited(_setZoom(z, now: true)),
                                ),
                              ),
                            if (_zoomSteps.every((z) => (_zoom - z).abs() >= 0.15))
                              Container(
                                key: const Key('askodoxCreatorCameraZoomNow'),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(color: AskodoxLook.camScrim, borderRadius: BorderRadius.circular(99)),
                                child: Text('${_zoom.toStringAsFixed(1)}x',
                                    style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800)),
                              ),
                          ]),
                        ),
                      if (face != null)
                        Positioned(
                          // The preview of the front camera is a mirror.
                          left: (_back ? face.cx : 1 - face.cx) * box.maxWidth - 9,
                          top: face.cy * box.maxHeight - 9,
                          child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                        ),
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 10,
                        child: Container(
                          key: const Key('askodoxCreatorCameraHint'),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(color: AskodoxLook.camScrim, borderRadius: BorderRadius.circular(14)),
                          child: Row(children: [
                            Icon(good && clear.isEmpty ? Icons.check_circle_rounded : Icons.info_rounded, color: color),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(line,
                                  style: const TextStyle(color: AskodoxLook.camText, fontSize: 15, fontWeight: FontWeight.w800)),
                            ),
                          ]),
                        ),
                      ),
                    ]);
                  }),
          ),
        ),
      ),
      if (_stage == _Stage.check)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            FilterChip(
              key: const Key('askodoxCreatorCameraVoice'),
              selected: _voiceOn,
              label: Text(askodoxWords(te, 'వాయిస్ గైడ్', 'Voice guide')),
              onSelected: (v) => setState(() => _voiceOn = v),
            ),
            Chip(
              key: const Key('askodoxCreatorCameraOrientation'),
              avatar: Icon(_sideways ? Icons.stay_current_landscape_rounded : Icons.stay_current_portrait_rounded, size: 18),
              label: Text(_sideways
                  ? (askodoxWords(te, 'అడ్డం వీడియో', 'Wide video'))
                  : (askodoxWords(te, 'నిలువు వీడియో', 'Tall video'))),
            ),
            if (_noiseOnPhone != null)
              FilterChip(
                key: const Key('askodoxCreatorCameraNoise'),
                selected: _clean,
                label: Text(_noiseOnPhone!
                    ? (askodoxWords(te, 'నాయిస్ ఫిల్టర్', 'Noise filter'))
                    : (askodoxWords(te, 'నాయిస్ ఫిల్టర్ (ఈ ఫోన్ లో తక్కువ)', 'Noise filter (weak on this phone)'))),
                onSelected: (v) => unawaited(_setClean(v, byHand: true)),
              ),
            FilterChip(
              key: const Key('askodoxCreatorCameraAutoPause'),
              selected: _autoPause,
              label: Text(askodoxWords(te, 'బయటికి వెళ్తే ఆటో పాజ్', 'Auto pause when I leave')),
              onSelected: (v) => setState(() => _autoPause = v),
            ),
            ActionChip(
              key: const Key('askodoxCreatorCameraGlasses'),
              avatar: Icon(Icons.headset_rounded, size: 18, color: glassesOn ? AskodoxLook.good : null),
              label: Text(glassesOn
                  ? (askodoxWords(te, 'ఇయర్‌బడ్స్ బటన్ = పాజ్', 'Earbuds button = pause'))
                  : (askodoxWords(te, 'ఇయర్‌బడ్స్ బటన్ ఆన్ చేయండి', 'Turn on the earbuds button'))),
              onPressed: glassesOn ? null : () => context.push('/glasses'),
            ),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _round(
            key: 'askodoxCreatorCameraSwitch',
            icon: _stage == _Stage.check ? Icons.cameraswitch_rounded : (_watch.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
            label: _stage == _Stage.check
                ? (askodoxWords(te, 'కెమెరా మార్చు', 'Switch camera'))
                : (_watch.paused ? (askodoxWords(te, 'మళ్ళీ మొదలు', 'Resume')) : (askodoxWords(te, 'పాజ్', 'Pause'))),
            onTap: _stage == _Stage.check ? _switchCamera : _togglePause,
          ),
          Semantics(
            button: true,
            // a running recording ends with ముగించు (owner 2026-12-20: no ఆపు)
            label: _stage == _Stage.check ? (askodoxWords(te, 'రికార్డ్', 'Record')) : (askodoxWords(te, 'ముగించు', 'Stop')),
            child: GestureDetector(
              key: const Key('askodoxCreatorCameraRecord'),
              onTap: _stage == _Stage.check ? _start : _stop,
              child: Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AskodoxLook.camText, width: 4)),
                alignment: Alignment.center,
                child: Container(
                  width: _stage == _Stage.check ? 58 : 30,
                  height: _stage == _Stage.check ? 58 : 30,
                  decoration: BoxDecoration(
                    color: AskodoxLook.camRecButton,
                    borderRadius: BorderRadius.circular(_stage == _Stage.check ? 29 : 6),
                  ),
                ),
              ),
            ),
          ),
          _round(
            key: 'askodoxCreatorCameraHelp',
            icon: Icons.help_outline_rounded,
            label: askodoxWords(te, 'ఎలా?', 'How?'),
            onTap: () => _howSheet(te),
          ),
        ]),
      ),
    ]);
  }

  Widget _round({required String key, required IconData icon, required String label, required VoidCallback onTap}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          key: Key(key),
          onPressed: onTap,
          iconSize: 28,
          style: IconButton.styleFrom(
              minimumSize: const Size(56, 56), side: const BorderSide(color: AskodoxLook.camText, width: 2), foregroundColor: AskodoxLook.camText),
          icon: Icon(icon),
          tooltip: label,
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: AskodoxLook.camMuted, fontSize: 12)),
      ]);

  void _howSheet(bool te) {
    unawaited(showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Text(
            askodoxWords(te, '• ఫోన్ ని ఒక చోట నిలబెట్టండి. వెనక కెమెరా quality ఎక్కువ.\n'
                    '• రికార్డ్ ముందు వాయిస్ ఎక్కడ నిలబడాలో చెప్తుంది.\n'
                    '• రికార్డ్ అవుతున్నప్పుడు మీరు బయటికి వెళ్తే రికార్డ్ ఆగుతుంది — ఆ భాగం వీడియోలో ఉండదు. మళ్ళీ వస్తే అదే మొదలవుతుంది.\n'
                    '• వాయిస్ పాజ్ లో ఉన్నప్పుడే మాట్లాడుతుంది, వీడియోలోకి రాదు. చిన్న మార్పులకు ఫోన్ వైబ్రేట్ అవుతుంది.\n'
                    '• Bluetooth ఇయర్‌బడ్స్ / గ్లాసెస్ బటన్ = పాజ్ / మళ్ళీ మొదలు (గ్లాసెస్ మోడ్ ఆన్ చేయాలి).\n'
                    '• రెండు వేళ్ళతో జూమ్ చేయండి, లేదా 1x / 2x నొక్కండి. జూమ్ ఎక్కువైతే బ్లర్ అవుతుంది — ఫోన్ దగ్గరికి పెట్టడం మంచిది.\n'
                    '• ముగించాక వీడియో ASKODOX లోపల "నా వీడియోలు" లో సేవ్ అవుతుంది (గ్యాలరీలో కాదు), మీ ఖాతాలో మీకు మాత్రమే. "పోస్ట్" చేస్తే స్టాఫ్ చూసాక అందరికీ.', '• Stand the phone somewhere steady. The back camera has better quality.\n'
                    '• Before recording, a voice tells you where to stand.\n'
                    '• While recording, leaving the frame pauses the recording -- that part is not in the video. Coming back goes on by itself.\n'
                    '• The voice speaks only while paused, never into the video. Small drifts = a vibration.\n'
                    '• Bluetooth earbuds / glasses button = pause / resume (turn on Glasses Mode).\n'
                    '• Zoom with two fingers, or tap 1x / 2x. Too much zoom gets blurry -- better put the phone closer.\n'
                    '• After Stop the video is saved in "My videos" inside ASKODOX (not the gallery), private in your account. "Post" = others see it after staff review.'),
            style: const TextStyle(fontSize: 15, height: 1.5),
          ),
        ),
      ),
    ));
  }

  /// Where the take is now: going up / in the account (private) / posted / kept on the phone with a retry.
  Widget _savedCard(bool te) {
    final busy = _saveState == 'saving' || _saveState == 'posting';
    final (IconData icon, String text) = switch (_saveState) {
      'saving' => (Icons.cloud_upload_rounded, askodoxWords(te, 'ASKODOX లో సేవ్ అవుతోంది…', 'Saving in ASKODOX…')),
      'posting' => (Icons.cloud_upload_rounded, askodoxWords(te, 'పోస్ట్ కి పంపుతున్నా…', 'Sending to post…')),
      'saved' => (
          Icons.check_circle_rounded,
          askodoxWords(te, 'ASKODOX లో సేవ్ అయింది ✓ మీకు మాత్రమే కనిపిస్తుంది.', 'Saved in ASKODOX ✓ Only you can see it.')
        ),
      'posted' => (
          Icons.check_circle_rounded,
          askodoxWords(te, 'పోస్ట్ కి పంపాను ✓ స్టాఫ్ చూసాక అందరికీ కనిపిస్తుంది.', 'Sent to post ✓ Others see it after staff review.')
        ),
      _ => (Icons.phone_android_rounded, _saveNote.isNotEmpty ? _saveNote : (askodoxWords(te, 'ASKODOX లోపల ఉంది.', 'Kept inside ASKODOX.'))),
    };
    return Container(
      key: const Key('askodoxCreatorCameraSaved'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AskodoxLook.camGlass, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, color: _saveState == 'failed' || _saveState == 'local' ? AskodoxLook.accent : AskodoxLook.camInPlace),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(color: AskodoxLook.camText, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
        if (_saveState == 'failed' && _clip != null)
          TextButton(
            key: const Key('askodoxCreatorCameraSave'),
            onPressed: () => unawaited(_toAskodox()),
            child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again')),
          ),
      ]),
    );
  }

  Widget _doneView(bool te) {
    final player = _player;
    final cuts = _watch.cuts;
    return ListView(padding: const EdgeInsets.all(14), children: [
      Text(askodoxWords(te, 'వీడియో సిద్ధం ✓', 'Video ready ✓'),
          style: const TextStyle(color: AskodoxLook.camText, fontSize: 20, fontWeight: FontWeight.w900)),
      const SizedBox(height: 10),
      AspectRatio(
        aspectRatio: player != null && player.value.isInitialized ? player.value.aspectRatio : 9 / 16,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: player != null && player.value.isInitialized
              ? GestureDetector(
                  onTap: () async {
                    if (player.value.isPlaying) {
                      await player.pause();
                    } else {
                      await player.play();
                    }
                    if (mounted) setState(() {});
                  },
                  child: Stack(alignment: Alignment.center, children: [
                    VideoPlayer(player),
                    if (!player.value.isPlaying) const Icon(Icons.play_circle_fill_rounded, color: AskodoxLook.camText, size: 64),
                  ]),
                )
              : const ColoredBox(color: AskodoxLook.camPanel),
        ),
      ),
      const SizedBox(height: 12),
      Container(
        key: const Key('askodoxCreatorCameraCuts'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AskodoxLook.camGlass, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              cuts.isEmpty
                  ? (askodoxWords(te, 'ఏ భాగమూ వదలలేదు', 'Nothing was left out'))
                  : (te ? 'రికార్డ్ కాకుండా వదిలిన భాగాలు (${cuts.length})' : 'Parts left out (${cuts.length})'),
              style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800, fontSize: 15)),
          for (final c in cuts)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  '${askodoxClock(c.fromMs)} – ${askodoxClock(c.toMs)} · '
                  '${c.reason == AskodoxCutReason.out ? (askodoxWords(te, 'ఫ్రేమ్ బయట', 'out of the frame')) : (askodoxWords(te, 'మీరు పాజ్ చేశారు', 'you paused'))}',
                  style: const TextStyle(color: AskodoxLook.camSoft, fontSize: 14)),
            ),
        ]),
      ),
      const SizedBox(height: 14),
      _savedCard(te),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: FilledButton.icon(
            key: const Key('askodoxCreatorCameraPost'),
            onPressed: _saveState == 'saving' || _saveState == 'posting' || _saveState == 'posted' || _clip == null
                ? null
                : () => unawaited(_toAskodox(post: true)),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            icon: const Icon(Icons.public_rounded),
            label: Text(askodoxWords(te, 'ASKODOX లో పోస్ట్', 'Post in ASKODOX')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('askodoxCreatorCameraShare'),
            onPressed: _share,
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 52), foregroundColor: AskodoxLook.camText, side: const BorderSide(color: AskodoxLook.camText)),
            icon: const Icon(Icons.share_rounded),
            label: Text(askodoxWords(te, 'షేర్', 'Share')),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        key: const Key('askodoxCreatorCameraAutoDub'),
        onPressed: _video == null
            ? null
            : () => unawaited(Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => AskodoxAutoDubScreen(videoPath: _video!.path, te: te)))),
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 52), foregroundColor: AskodoxLook.camMint, side: const BorderSide(color: AskodoxLook.camMint)),
        icon: const Icon(Icons.record_voice_over_rounded),
        label: Text(askodoxWords(te, 'ఆటో డబ్: నా గొంతుతో మాటలు', 'Auto dub: words in my voice')),
      ),
      TextButton(
        key: const Key('askodoxCreatorCameraAgain'),
        onPressed: _again,
        child: Text(askodoxWords(te, 'మళ్ళీ రికార్డ్', 'Record again'), style: const TextStyle(color: AskodoxLook.camMuted)),
      ),
      Text(
          askodoxWords(te, 'ఫోన్ గ్యాలరీలోకి వెళ్ళదు. ASKODOX లోపల "నా వీడియోలు" లో ఉంటుంది.', 'It does not go to the phone gallery. It is in "My videos" inside ASKODOX.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: AskodoxLook.camFaint, fontSize: 12)),
    ]);
  }
}
