import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../api/api_models.dart';

/// Play Integrity in WATCH mode (owner 2026-12-01: hard to reverse engineer). At most once every 6 hours the app
/// asks the server for a one-time nonce, asks Google Play for an integrity token with it and sends the token back.
/// The server only COUNTS genuine / changed / emulator answers; nothing in the app waits for it or is blocked by it.
const askodoxIntegrityEvery = Duration(hours: 6);
const _lastKey = 'askodox.integrity.last.v1';
const _projectNumber = String.fromEnvironment('FIREBASE_SENDER_ID');
const _build = String.fromEnvironment('ASKODOX_BUILD_NUMBER');

/// Pure: is a new check due?
bool askodoxIntegrityDue(int? lastMillis, DateTime now) =>
    lastMillis == null || now.millisecondsSinceEpoch - lastMillis >= askodoxIntegrityEvery.inMilliseconds;

Future<void> askodoxReportAppIntegrity(
  ApiClient client, {
  MethodChannel channel = const MethodChannel('com.askodox.app/hardware'),
  Future<SharedPreferences> Function()? prefs,
  DateTime Function()? now,
  bool? android,
}) async {
  try {
    if (!(android ?? (!kIsWeb && Platform.isAndroid))) return;
    final store = await (prefs ?? SharedPreferences.getInstance)();
    final at = (now ?? DateTime.now)();
    if (!askodoxIntegrityDue(store.getInt(_lastKey), at)) return;
    await store.setInt(_lastKey, at.millisecondsSinceEpoch);
    final got = await client.post<Map<String, Object?>>('/api/app-integrity/nonce');
    if (got is! ApiSuccess<Map<String, Object?>>) return;
    final nonce = '${got.data['nonce'] ?? ''}';
    if (nonce.isEmpty) return;
    var token = '';
    var error = '';
    try {
      token = await channel.invokeMethod<String>('integrityToken', {
            'nonce': nonce,
            'project': int.tryParse(_projectNumber) ?? 0,
          }) ??
          '';
    } on PlatformException catch (e) {
      error = 'native_${e.code}_${e.message ?? ''}';
    } on MissingPluginException {
      error = 'no_native';
    }
    await client.post<Map<String, Object?>>('/api/app-integrity/report',
        body: {'token': token, 'nonce': nonce, 'build': _build, 'error': error.length > 110 ? error.substring(0, 110) : error});
  } catch (_) {
    // Watch mode: a failure here never matters to the person using the app.
  }
}
