import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zxing_lib/common.dart';
import 'package:zxing_lib/multi.dart';
import 'package:zxing_lib/qrcode.dart';
import 'package:zxing_lib/zxing.dart';

import '../../../services/chat_attachment_service.dart';
import '../../../services/media_picker.dart';
import '../../devices/data/ble_gateway.dart';
import '../domain/pos_scale.dart';
import '../presentation/live_scan_screen.dart';
import '../../../core/i18n/app_words.dart';

/// Barcode scanning from a camera PHOTO, decoded on the phone in pure Dart
/// (zxing_lib: EAN / UPC / Code 128 / QR ...). A live camera-preview scanner
/// (mobile_scanner) was tried and dropped: adding it broke the OTP SMS-consent
/// flow when the app returns from the background (emulator A/B, 2026-10-24).
/// Injectable so the counter is tested without a camera.
abstract interface class AskodoxBarcodeScanner {
  /// The barcode text, or null if the person cancelled. Throws
  /// [AskodoxScanException] when a photo was taken but no barcode was found.
  Future<String?> scan(BuildContext context);
}

class AskodoxScanException implements Exception {
  const AskodoxScanException(this.code);

  /// not_found | camera_failed
  final String code;

  String message(bool te) => code == 'not_found'
      ? (askodoxWords(te, 'ఫోటోలో బార్‌కోడ్ కనబడలేదు. దగ్గరగా, వెలుతురులో, నేరుగా తీయండి — లేదా నంబర్ టైప్ చేయండి.', 'No barcode found in the photo. Shoot closer, in good light, straight on — or type the number.'))
      : (askodoxWords(te, 'కెమెరా తెరవలేకపోయాను.', 'Could not open the camera.'));
}

class PhotoBarcodeScanner implements AskodoxBarcodeScanner {
  const PhotoBarcodeScanner(this._picker);
  final AskodoxMediaPicker _picker;

  @override
  Future<String?> scan(BuildContext context) async {
    List<ChatAttachment> picked;
    try {
      picked = await _picker.pick('camera');
    } catch (_) {
      throw const AskodoxScanException('camera_failed');
    }
    final photo = picked.where((p) => p.isImage).firstOrNull;
    if (photo == null) return null;
    final image = await askodoxDecodeForScan(photo.bytes);
    final code = await compute(askodoxDecodeBarcodePixels, image);
    if (code == null) throw const AskodoxScanException('not_found');
    return code;
  }
}

/// Every barcode in ONE photo (the exit check of a self-shopping list).
abstract interface class AskodoxMultiBarcodeScanner {
  /// The distinct barcodes seen; null when cancelled; empty when none was found.
  Future<List<String>?> scanAll(BuildContext context);
}

class PhotoMultiBarcodeScanner implements AskodoxMultiBarcodeScanner {
  const PhotoMultiBarcodeScanner(this._picker);
  final AskodoxMediaPicker _picker;

  @override
  Future<List<String>?> scanAll(BuildContext context) async {
    List<ChatAttachment> picked;
    try {
      picked = await _picker.pick('camera');
    } catch (_) {
      throw const AskodoxScanException('camera_failed');
    }
    final photo = picked.where((p) => p.isImage).firstOrNull;
    if (photo == null) return null;
    // Bigger than a single scan: many small barcodes in one picture.
    final image = await askodoxDecodeForScan(photo.bytes, maxSide: 2400);
    return compute(askodoxDecodeAllBarcodesPixels, image);
  }
}

final askodoxMultiBarcodeScannerProvider =
    Provider<AskodoxMultiBarcodeScanner>((ref) => PhotoMultiBarcodeScanner(ref.watch(askodoxMediaPickerProvider)));

/// All DIFFERENT barcodes in the pixels (as taken, then turned 90° for codes lying the other way).
/// The same barcode on two packets is reported once -- quantities are counted by hand.
List<String> askodoxDecodeAllBarcodesPixels(AskodoxScanImage image) {
  final found = <String>[];
  void attempt(int w, int h, List<int> px) {
    try {
      final bitmap = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(w, h, px)));
      final results = GenericMultipleBarcodeReader(MultiFormatReader()).decodeMultiple(bitmap, const DecodeHint(tryHarder: true));
      for (final r in results) {
        final text = r.text.trim();
        if (text.isNotEmpty && !found.contains(text)) found.add(text);
      }
    } catch (_) {
      // nothing readable in this orientation
    }
  }

  attempt(image.width, image.height, image.argb);
  final w = image.width, h = image.height;
  final turned = Int32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      turned[x * h + (h - 1 - y)] = image.argb[y * w + x];
    }
  }
  attempt(h, w, turned);
  return found;
}

final askodoxBarcodeScannerProvider = Provider<AskodoxBarcodeScanner>(
    (ref) => LiveBarcodeScanner(PhotoBarcodeScanner(ref.watch(askodoxMediaPickerProvider))));

/// Pixels of a photo, scaled so the long side is at most [maxSide] (speed), as ARGB ints.
Future<AskodoxScanImage> askodoxDecodeForScan(Uint8List bytes, {int maxSide = 1400}) async {
  final probe = await ui.instantiateImageCodec(bytes);
  final first = (await probe.getNextFrame()).image;
  final w = first.width, h = first.height;
  first.dispose();
  final scale = math.max(w, h) > maxSide ? maxSide / math.max(w, h) : 1.0;
  final codec = await ui.instantiateImageCodec(bytes,
      targetWidth: (w * scale).round(), targetHeight: (h * scale).round());
  final image = (await codec.getNextFrame()).image;
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  final out = AskodoxScanImage(image.width, image.height, askodoxRgbaToArgb(data));
  image.dispose();
  return out;
}

class AskodoxScanImage {
  const AskodoxScanImage(this.width, this.height, this.argb);
  final int width;
  final int height;
  final Int32List argb;
}

Int32List askodoxRgbaToArgb(Uint8List rgba) {
  final out = Int32List(rgba.length ~/ 4);
  for (var i = 0, j = 0; i < out.length; i++, j += 4) {
    out[i] = (rgba[j + 3] << 24) | (rgba[j] << 16) | (rgba[j + 1] << 8) | rgba[j + 2];
  }
  return out;
}

/// Decodes one barcode from ARGB pixels (tries the photo as taken, then turned 90°).
/// Top-level so it can run in a background isolate.
String? askodoxDecodeBarcodePixels(AskodoxScanImage image) {
  String? attempt(int w, int h, List<int> px) {
    try {
      final bitmap = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(w, h, px)));
      final text = MultiFormatReader().decode(bitmap, const DecodeHint(tryHarder: true)).text.trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null; // NotFound / Checksum / Format: no barcode here
    }
  }

  final direct = attempt(image.width, image.height, image.argb);
  if (direct != null) return direct;
  // Rotate 90° clockwise: new (x, y) = old (y, h - 1 - x).
  final w = image.width, h = image.height;
  final turned = Int32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      turned[x * h + (h - 1 - y)] = image.argb[y * w + x];
    }
  }
  return attempt(h, w, turned);
}

/// Reads a payment QR (UPI) from a photo or a SCREENSHOT. Screenshots of PhonePe / Google Pay / Paytm / bank QR
/// cards are large, carry text around the code and a logo in the middle; photos of standees are often small or
/// dark. Tries, in order: the plain decoder, then QR-only decoding over smaller copies, centre crops, a second
/// binarizer and the inverted image (dark-mode QR). Top-level so it can run in a background isolate.
String? askodoxDecodeQrPixels(AskodoxScanImage image) {
  final plain = askodoxDecodeBarcodePixels(image);
  if (plain != null) return plain;
  const hint = DecodeHint(tryHarder: true, possibleFormats: [BarcodeFormat.qrCode], alsoInverted: true);
  String? read(AskodoxScanImage im) {
    final source = RGBLuminanceSource(im.width, im.height, im.argb);
    for (final LuminanceSource lum in [source, InvertedLuminanceSource(source)]) {
      for (final bin in [HybridBinarizer(lum), GlobalHistogramBinarizer(lum)]) {
        try {
          final text = QRCodeReader().decode(BinaryBitmap(bin), hint).text.trim();
          if (text.isNotEmpty) return text;
        } catch (_) {
          // not readable in this variant
        }
      }
    }
    return null;
  }

  final variants = <AskodoxScanImage>[image];
  for (final f in [0.8, 0.6, 0.45]) {
    variants.add(askodoxCropCentre(image, f));
  }
  final longSide = math.max(image.width, image.height);
  for (final target in [1000, 700, 480]) {
    if (longSide > target) variants.add(askodoxShrink(image, target / longSide));
  }
  for (final v in variants) {
    final text = read(v);
    if (text != null) return text;
  }
  return null;
}

/// The middle [fraction] of the picture (QR cards put the code in the centre).
AskodoxScanImage askodoxCropCentre(AskodoxScanImage image, double fraction) {
  final w = math.max(1, (image.width * fraction).round()), h = math.max(1, (image.height * fraction).round());
  final x0 = (image.width - w) ~/ 2, y0 = (image.height - h) ~/ 2;
  final out = Int32List(w * h);
  for (var y = 0; y < h; y++) {
    out.setRange(y * w, y * w + w, image.argb, (y0 + y) * image.width + x0);
  }
  return AskodoxScanImage(w, h, out);
}

/// A smaller copy (box average, so thin QR modules do not vanish).
AskodoxScanImage askodoxShrink(AskodoxScanImage image, double scale) {
  final w = math.max(1, (image.width * scale).floor()), h = math.max(1, (image.height * scale).floor());
  final out = Int32List(w * h);
  for (var y = 0; y < h; y++) {
    final sy0 = (y * image.height) ~/ h, sy1 = math.max(sy0 + 1, ((y + 1) * image.height) ~/ h);
    for (var x = 0; x < w; x++) {
      final sx0 = (x * image.width) ~/ w, sx1 = math.max(sx0 + 1, ((x + 1) * image.width) ~/ w);
      var r = 0, g = 0, b = 0, n = 0;
      for (var sy = sy0; sy < sy1; sy++) {
        for (var sx = sx0; sx < sx1; sx++) {
          final p = image.argb[sy * image.width + sx];
          r += (p >> 16) & 0xFF;
          g += (p >> 8) & 0xFF;
          b += p & 0xFF;
          n++;
        }
      }
      out[y * w + x] = (0xFF << 24) | ((r ~/ n) << 16) | ((g ~/ n) << 8) | (b ~/ n);
    }
  }
  return AskodoxScanImage(w, h, out);
}

class AskodoxScaleException implements Exception {
  const AskodoxScaleException(this.code);

  /// connect_failed | no_reading | not_weighable
  final String code;

  String message(bool te) => switch (code) {
        'connect_failed' => askodoxWords(te, 'తూకం యంత్రానికి కనెక్ట్ కాలేదు.', 'Could not connect to the scale.'),
        'not_weighable' => askodoxWords(te, 'ఈ ఐటమ్ బరువుతో అమ్మేది కాదు.', 'This item is not sold by weight.'),
        _ => askodoxWords(te, 'స్థిరమైన బరువు రాలేదు. సరుకు పెట్టి కాసేపు ఆగండి, లేదా టైప్ చేయండి.', 'No settled weight came. Place the item and wait, or type the weight.'),
      };
}

/// Reads ONE settled weight from a standard Bluetooth LE weight scale (Weight
/// Scale Service 0x181D). Scales with a private protocol send nothing usable.
/// Never legal-for-trade proof: the cashier still sees and can change the number.
class AskodoxScaleReader {
  const AskodoxScaleReader(this._ble, {this.timeout = const Duration(seconds: 15)});
  final AskodoxBleGateway _ble;
  final Duration timeout;

  Future<int> readItemMilli(String deviceId, String itemUnit) async {
    try {
      await _ble.connect(deviceId);
    } catch (_) {
      throw const AskodoxScaleException('connect_failed');
    }
    final values = <double>[];
    var unit = 'kg';
    double? value;
    try {
      // Own timer + listen (no awaited cancel): a settled weight or the deadline ends the read.
      final done = Completer<double?>();
      final deadline = Timer(timeout, () {
        if (!done.isCompleted) done.complete(null);
      });
      final sub = _ble.readings(deviceId).where((r) => r.kind == 'weight').listen((r) {
        unit = r.unit;
        values.add(r.value);
        final settled = askodoxSettledWeight(values);
        if (settled != null && !done.isCompleted) done.complete(settled);
      }, onError: (Object _) {
        if (!done.isCompleted) done.complete(null);
      }, onDone: () {
        if (!done.isCompleted) done.complete(null);
      });
      value = await done.future;
      deadline.cancel();
      unawaited(sub.cancel());
      if (value == null) throw const AskodoxScaleException('no_reading');
      final milli = askodoxScaleToItemMilli(value, unit, itemUnit);
      if (milli == null) throw const AskodoxScaleException('not_weighable');
      if (milli <= 0) throw const AskodoxScaleException('no_reading');
      return milli;
    } on AskodoxScaleException {
      rethrow;
    } catch (_) {
      throw const AskodoxScaleException('no_reading');
    } finally {
      try {
        await _ble.disconnect(deviceId);
      } catch (_) {}
    }
  }
}

final askodoxScaleReaderProvider = Provider<AskodoxScaleReader>((ref) => AskodoxScaleReader(ref.watch(askodoxBleGatewayProvider)));

/// Live camera scan (owner 2026-11-19): point the camera, the code is read by itself. When the live camera cannot
/// start (no camera, permission refused) it falls back to the photo way, so a counter is never stuck.
class LiveBarcodeScanner implements AskodoxBarcodeScanner {
  const LiveBarcodeScanner(this._photo);
  final PhotoBarcodeScanner _photo;

  @override
  Future<String?> scan(BuildContext context) async {
    final result = await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => const AskodoxLiveScanScreen()));
    if (result is String) return result;
    if (result == AskodoxLiveScanScreen.usePhoto && context.mounted) return _photo.scan(context);
    return null; // closed without a code
  }
}

/// Luminance (Y plane, with its row padding) of a camera frame as ARGB grey pixels for zxing.
AskodoxScanImage askodoxScanImageFromLuma(Uint8List y, int width, int height, int bytesPerRow) {
  final out = Int32List(width * height);
  for (var row = 0; row < height; row++) {
    final base = row * bytesPerRow;
    for (var col = 0; col < width; col++) {
      final v = y[base + col];
      out[row * width + col] = 0xFF000000 | (v << 16) | (v << 8) | v;
    }
  }
  return AskodoxScanImage(width, height, out);
}
