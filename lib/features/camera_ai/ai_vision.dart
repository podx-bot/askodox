import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_files/askodox_app_files.dart';
import 'ai_detect.dart';
import 'ai_frames.dart';

// CAMERA AI: the app side of the on-phone object finder and sound finder (native: AskodoxVision.kt).
// - The two model files are fetched ONCE from the backend's /api/app-files and kept in the app's own folder; each is
//   checked against the sha256 pinned here (backend/tests/test_app_files.py checks the same numbers), written as
//   .part and renamed, so a cut download is never used.
// - Apps whose native part is older than the camera AI answer MissingPluginException: every call then says
//   "old_app" and the pages keep their motion-only modes (Shorebird patches reach phones on the older release).

const askodoxAiVisionChannel = MethodChannel('com.askodox.app/vision');

/// The kinds the native side loads.
enum AskodoxAiKind { detect, sound }

/// A model file: name on the server, sha256, size (bytes, shown before a download on mobile data).
class AskodoxAiModel {
  const AskodoxAiModel(this.name, this.sha256, this.bytes);
  final String name, sha256;
  final int bytes;

  String get megabytes => (bytes / (1024 * 1024)).toStringAsFixed(1);
}

const askodoxAiModels = <AskodoxAiKind, AskodoxAiModel>{
  AskodoxAiKind.detect: AskodoxAiModel(
      'askodox-detect-v1.tflite', '0720bf247bd76e6594ea28fa9c6f7c5242be774818997dbbeffc4da460c723bb', 4602795),
  AskodoxAiKind.sound: AskodoxAiModel(
      'askodox-sound-v1.tflite', '4d8b4a53282dc83ef04e3e7dbc4fbc98082e34e44ed798e16c3a0cdd4c584faf', 4126810),
};

/// Why the camera AI is not ready (null = ready).
enum AskodoxAiProblem { oldApp, noRuntime, noFile, download, load, permission, noMic, micBusy }

/// What one look found.
class AskodoxAiLook {
  const AskodoxAiLook(this.things, this.ms, {this.busy = false});
  final List<AskodoxAiThing> things;
  final int ms; // the model's own time on the phone
  final bool busy; // the model was still on the last look: this look was skipped
}

/// What one listen heard (scores 0..1 by YAMNet class index) and how loud it was (0..1 RMS).
class AskodoxAiHeard {
  const AskodoxAiHeard(this.scores, this.loudness);
  final Map<int, double> scores;
  final double loudness;

  double of(int label) => scores[label] ?? 0;
}

String askodoxAiSha256(Uint8List bytes) => crypto.sha256.convert(bytes).toString();

class AskodoxAiVision {
  AskodoxAiVision({
    MethodChannel channel = askodoxAiVisionChannel,
    Future<Directory?> Function()? folder,
    Future<Uint8List?> Function(String name)? fetch,
  })  : _channel = channel,
        _folder = folder ?? _defaultFolder,
        _fetch = fetch ?? ((name) => askodoxFetchAppFile(name, timeout: const Duration(minutes: 3)));

  static final instance = AskodoxAiVision();

  final MethodChannel _channel;
  final Future<Directory?> Function() _folder;
  final Future<Uint8List?> Function(String name) _fetch;
  final _loaded = <AskodoxAiKind>{};
  final _inFlight = <AskodoxAiKind, Future<AskodoxAiProblem?>>{};

  bool loaded(AskodoxAiKind kind) => _loaded.contains(kind);

  static Future<Directory?> _defaultFolder() async {
    if (kIsWeb) return null;
    try {
      return Directory('${(await getApplicationSupportDirectory()).path}/askodox_models');
    } catch (_) {
      return null;
    }
  }

  Future<File?> _file(AskodoxAiKind kind) async {
    final dir = await _folder();
    if (dir == null) return null;
    return File('${dir.path}/${askodoxAiModels[kind]!.name}');
  }

  /// Whether the model file is already on the phone (no download needed). Checked by size only here (fast); the
  /// sha256 was checked when it was written.
  Future<bool> hasFile(AskodoxAiKind kind) async {
    final f = await _file(kind);
    return f != null && await f.exists() && await f.length() == askodoxAiModels[kind]!.bytes;
  }

  /// Gets the model ready: runtime, file (downloaded and checked if missing), loaded. Null = ready.
  Future<AskodoxAiProblem?> ready(AskodoxAiKind kind) {
    if (_loaded.contains(kind)) return Future.value(null);
    return _inFlight[kind] ??= _ready(kind).whenComplete(() {
      _inFlight.remove(kind); // a block, not `=>`: the removed future would be awaited by itself
    });
  }

  Future<AskodoxAiProblem?> _ready(AskodoxAiKind kind) async {
    final String runtime;
    try {
      runtime = await _channel.invokeMethod<String>('runtime') ?? 'no_runtime';
    } on MissingPluginException {
      return AskodoxAiProblem.oldApp;
    } catch (_) {
      return AskodoxAiProblem.noRuntime;
    }
    if (runtime != 'ok') return AskodoxAiProblem.noRuntime;
    final file = await _file(kind);
    if (file == null) return AskodoxAiProblem.noFile;
    final model = askodoxAiModels[kind]!;
    if (!await hasFile(kind)) {
      final bytes = await _fetch(model.name);
      if (bytes == null || bytes.length != model.bytes) return AskodoxAiProblem.download;
      if (await compute(askodoxAiSha256, bytes) != model.sha256) return AskodoxAiProblem.download;
      try {
        await file.parent.create(recursive: true);
        final part = File('${file.path}.part');
        await part.writeAsBytes(bytes, flush: true);
        await part.rename(file.path);
      } catch (_) {
        return AskodoxAiProblem.noFile;
      }
    }
    try {
      final r = await _channel.invokeMethod<Object?>('load', {'kind': kind.name, 'path': file.path});
      if (r is Map && r['ok'] == true) {
        _loaded.add(kind);
        return null;
      }
      if (r is Map && r['error'] == 'no_runtime') return AskodoxAiProblem.noRuntime;
      return AskodoxAiProblem.load;
    } on MissingPluginException {
      return AskodoxAiProblem.oldApp;
    } catch (_) {
      return AskodoxAiProblem.load;
    }
  }

  /// One look at a square picture. Null = not loaded / failed (the caller keeps its motion-only rule for the look).
  Future<AskodoxAiLook?> detect(AskodoxAiSquare square, {double minScore = 0.3}) async {
    if (!_loaded.contains(AskodoxAiKind.detect)) return null;
    try {
      final r = await _channel.invokeMethod<Object?>('detect', {'rgb': square.rgb, 'minScore': minScore});
      if (r == 'busy') return const AskodoxAiLook([], 0, busy: true);
      if (r is! Map || r['ok'] != true) return null;
      final rows = r['rows'];
      final ms = r['ms'] is num ? (r['ms'] as num).toInt() : 0;
      return AskodoxAiLook(askodoxAiDecode(rows is List ? rows : const [], minScore: minScore, box: square.box), ms);
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Opens the microphone (asks Android's permission the first time). Null = listening.
  Future<AskodoxAiProblem?> listenStart() async {
    try {
      final r = await _channel.invokeMethod<String>('listenStart');
      return switch (r) {
        'ok' => null,
        'permission' => AskodoxAiProblem.permission,
        'mic_busy' => AskodoxAiProblem.micBusy,
        _ => AskodoxAiProblem.noMic,
      };
    } on MissingPluginException {
      return AskodoxAiProblem.oldApp;
    } catch (_) {
      return AskodoxAiProblem.noMic;
    }
  }

  /// The newest ~1 s of sound, scored. Null = not ready yet / not listening.
  Future<AskodoxAiHeard?> hear({List<int> labels = AskodoxAiSound.all}) async {
    if (!_loaded.contains(AskodoxAiKind.sound)) return null;
    try {
      final r = await _channel.invokeMethod<Object?>('hear', {'labels': labels});
      if (r is! Map || r['ok'] != true) return null;
      final raw = r['scores'];
      final scores = <int, double>{
        if (raw is Map)
          for (final e in raw.entries)
            if (int.tryParse('${e.key}') != null && e.value is num) int.parse('${e.key}'): (e.value as num).toDouble(),
      };
      return AskodoxAiHeard(scores, r['rms'] is num ? (r['rms'] as num).toDouble() : 0);
    } catch (_) {
      return null;
    }
  }

  Future<void> listenStop() async {
    try {
      await _channel.invokeMethod<bool>('listenStop');
    } catch (_) {}
  }
}

