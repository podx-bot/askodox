import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';

import 'chat_attachment_service.dart';
import 'multimodal_capture_service.dart';
import '../core/share/own_copies.dart';
import '../core/share/small_photo.dart';
import '../core/share/too_big.dart';

/// Camera / Photos / Video / Files -> real attachments (bytes + MIME).
/// Injectable so tests drive the same chat flow with real bytes.
abstract interface class AskodoxMediaPicker {
  /// [source]: camera | scan | photos | video | livecam | cashvideo | turnvideo | files. `scan` = the document scanner (papers: edges found, straightened,
  /// cleaned like a real scan); when it cannot open it falls back to the plain camera. Empty when cancelled.
  Future<List<ChatAttachment>> pick(String source);
}

/// The most the server takes: a video (what a page takes less of, it says itself: [AskodoxPickWithin]) and a paper. A video that
/// has to go up as text (a server without the file door, file_upload.dart) is a third larger there, and the server stops at 82
/// million letters: 58 MB, never the round 60 it was refused with.
const askodoxVideoMost = 58 << 20, askodoxPaperMost = 20 << 20;

extension AskodoxPickWithin on AskodoxMediaPicker {
  /// The same with this page's own limit for a video or a [paper]; [tooBig] = the page says it in its own place. [asItIs] = a
  /// photo keeps every point it has (it is going to be printed).
  Future<List<ChatAttachment>> pickWithin(String source,
      {int video = askodoxVideoMost, int paper = askodoxPaperMost, bool asItIs = false, void Function(AskodoxTooBig big)? tooBig}) async {
    final me = this, say = tooBig ?? askodoxSayTooBig;
    if (me is DeviceMediaPicker) return me._pick(source, video, say, paper: paper, asItIs: asItIs);
    final out = <ChatAttachment>[];
    for (final a in await me.pick(source)) {
      if (a.isVideo && a.bytes.length > video) {
        say(AskodoxTooBig(a.bytes.length, video));
      } else {
        out.add(a);
      }
    }
    return out;
  }
}

/// A picked file, looked at before one byte of it is read: larger than [most] = told ([say]), its copy removed, null.
Future<Uint8List?> askodoxReadWithin(String? path, Future<int> Function() length, Future<Uint8List> Function() read, int most,
    void Function(AskodoxTooBig big) say, {bool video = true}) async {
  int size;
  try {
    size = await length();
  } catch (_) {
    size = 0; // it cannot tell: read as before
  }
  if (size > most) {
    say(AskodoxTooBig(size, most, video: video));
    await askodoxDropPicked(path);
    return null;
  }
  return askodoxTakePicked(path, read);
}

class DeviceMediaPicker implements AskodoxMediaPicker {
  const DeviceMediaPicker();

  /// A page of the scanner or a photo out of the files comes at full size (the camera and the gallery give 1600 points, but
  /// a screenshot stays a big PNG): made light, the small letters stay readable.
  static Future<ChatAttachment> _light(String name, Uint8List bytes, String? mime, bool asItIs) async {
    final came = ChatAttachment(name: name, bytes: bytes, mimeType: mime);
    if (asItIs || !came.isImage || came.mimeType == 'image/gif') return came;
    final small = await askodoxLightPhoto(bytes);
    if (identical(small, bytes)) return came;
    return ChatAttachment(name: '${name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '')}.jpg', bytes: small, mimeType: 'image/jpeg');
  }

  /// True when the last scan could not open at all (no Google Play services, web) -- the caller then uses the camera.
  static bool _scanFailed = false;

  Future<List<ChatAttachment>> _scanPages(bool asItIs) async {
    _scanFailed = false;
    if (kIsWeb) {
      _scanFailed = true;
      return const [];
    }
    DocumentScanner? scanner;
    try {
      scanner = DocumentScanner(
          options: DocumentScannerOptions(documentFormats: {DocumentFormat.jpeg}, mode: ScannerMode.full, pageLimit: 3, isGalleryImport: true));
      final result = await scanner.scanDocument();
      final out = <ChatAttachment>[];
      final List<String>? images = result.images;
      for (final (i, path) in (images ?? const <String>[]).indexed) {
        out.add(await _light('scan-${i + 1}.jpg', await askodoxTakePicked(path, File(path).readAsBytes), 'image/jpeg', asItIs));
      }
      return out;
    } catch (e) {
      // Closed by the person = no pages; a real failure = use the camera instead.
      _scanFailed = !'$e'.toLowerCase().contains('cancel');
      return const [];
    } finally {
      try {
        await scanner?.close();
      } catch (_) {}
    }
  }

  @override
  Future<List<ChatAttachment>> pick(String source) => _pick(source, askodoxVideoMost, askodoxSayTooBig);

  Future<List<ChatAttachment>> _pick(String source, int videoMost, void Function(AskodoxTooBig) say,
      {int paper = askodoxPaperMost, bool asItIs = false}) async {
    if (source == 'files') {
      final picked = await FilePicker.pickFiles();
      final out = <ChatAttachment>[];
      for (final file in picked) {
        final kind = askodoxAttachmentKind(askodoxResolveMimeType(file.name, null));
        final most = switch (kind) { 'video' => videoMost, 'image' when !asItIs => askodoxVideoMost, _ => paper };
        final bytes = await askodoxReadWithin(file.path, file.length, file.readAsBytes, most, say, video: kind == 'video');
        if (bytes != null) out.add(await _light(file.name, bytes, null, asItIs));
      }
      return out;
    }
    var way = source;
    if (way == 'scan') {
      final pages = await _scanPages(asItIs);
      if (pages.isNotEmpty || !_scanFailed) return pages;
      way = 'camera';
    }
    final capture = MultimodalCaptureService();
    if (way == 'photos') {
      // Multi-select: every chosen photo becomes its own attachment.
      return [
        for (final file in await capture.chooseGalleryMulti())
          await _light(file.name, await askodoxReadPicked(file), file.mimeType, asItIs),
      ];
    }
    final file = switch (way) {
      'camera' => await capture.captureCamera(),
      'video' => await capture.chooseVideo(),
      'livecam' => await capture.recordLive(),
      'cashvideo' => await capture.recordCashVideo(),
      'turnvideo' => await capture.recordTurn(),
      _ => await capture.chooseGallery(),
    };
    if (file == null) return const [];
    if (const {'video', 'livecam', 'cashvideo', 'turnvideo'}.contains(way)) {
      final bytes = await askodoxReadWithin(file.path, file.length, file.readAsBytes, videoMost, say);
      return [if (bytes != null) ChatAttachment(name: file.name, bytes: bytes, mimeType: file.mimeType)];
    }
    return [await _light(file.name, await askodoxReadPicked(file), file.mimeType, asItIs)];
  }
}

final askodoxMediaPickerProvider = Provider<AskodoxMediaPicker>((ref) => const DeviceMediaPicker());
