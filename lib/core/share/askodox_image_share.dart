import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Writes the picture (PNG or JPEG) to the app cache (the folder the share provider exposes) and
/// opens the Android share sheet. Returns false on a build without sharing.
/// [text] goes with the picture (a caption with a link, where the target app takes it).
/// [packages]: open the first of these apps that is installed directly (e.g. [askodoxWhatsAppPackages]); none
/// installed -> the normal share sheet.
Future<bool> askodoxShareImage(Uint8List bytes,
    {String name = 'askodox-photo', String? text, List<String> packages = const []}) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/images');
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final jpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  final file = File('${dir.path}/${safe.isEmpty ? 'askodox-photo' : safe}.${jpeg ? 'jpg' : 'png'}');
  await file.writeAsBytes(bytes, flush: true);
  try {
    return await _device.invokeMethod<bool>('shareFile', <String, Object?>{
          'path': file.path,
          'mime': jpeg ? 'image/jpeg' : 'image/png',
          'title': name,
          if (text != null) 'text': text,
          if (packages.isNotEmpty) 'packages': packages,
        }) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// WhatsApp first, then WhatsApp Business (a shop owner often has only the business app).
const askodoxWhatsAppPackages = ['com.whatsapp', 'com.whatsapp.w4b'];

/// Saves a picture into the phone's gallery (Pictures/ASKODOX). Returns false when the phone
/// cannot (Android 9 or older, or a build without the method) -- then offer [askodoxShareImage].
Future<bool> askodoxSaveImageToGallery(Uint8List bytes, {String name = 'askodox-photo', String mime = 'image/png'}) async {
  // First the bytes straight into the gallery (no file path); older builds without it use the file route below.
  final cleanName = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  try {
    final saved = await _device.invokeMethod<bool>('saveImageBytes', <String, Object?>{
      'bytes': bytes,
      'mime': mime,
      'name': '${cleanName.isEmpty ? 'askodox-photo' : cleanName}-${DateTime.now().millisecondsSinceEpoch}'
          '.${mime == 'image/jpeg' ? 'jpg' : 'png'}',
    });
    if (saved == true) return true;
  } on MissingPluginException {
    // an older build: fall through to the file route
  } on PlatformException {
    // fall through to the file route
  }
  final dir = Directory('${(await getTemporaryDirectory()).path}/images');
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final ext = mime == 'image/jpeg' ? 'jpg' : 'png';
  final file = File('${dir.path}/${safe.isEmpty ? 'askodox-photo' : safe}.$ext');
  await file.writeAsBytes(bytes, flush: true);
  try {
    return await _device.invokeMethod<bool>('saveImageToGallery', <String, Object?>{
          'path': file.path,
          'mime': mime,
          'name': '${safe.isEmpty ? 'askodox-photo' : safe}.$ext',
        }) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
