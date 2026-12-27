import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show FontLoader;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../core/app_files/askodox_app_files.dart';
import 'askodox_fonts.dart';

/// Loads the eight script fonts that are NOT inside the app (speed fix 7, 2026-12-11; see askodox_fonts.dart).
///
/// * Start: every family already kept on the phone is registered from disk (no network).
/// * The family for the app language (and the phone's own languages) is fetched once if missing, checked, saved,
///   registered. Choosing another language fetches its family the same way.
/// * Web keeps no files, so it fetches all eight (the browser caches them for 30 days).
/// Nothing here can break a screen: until a family is registered, Flutter skips its name in the fallback list and
/// the phone's own font draws those letters.
class AskodoxFontLoader {
  AskodoxFontLoader({
    http.Client Function()? client,
    Future<Directory?> Function()? folder,
    Future<void> Function(String family, List<Uint8List> fonts)? register,
    bool? web,
    bool? enabled,
    Duration fetchDelay = const Duration(seconds: 4),
  })  : _fetchDelay = fetchDelay,
        _client = client ?? http.Client.new,
        _folder = folder ?? _defaultFolder,
        _register = register ?? _defaultRegister,
        _web = web ?? kIsWeb,
        _enabled = enabled ?? _downloadsAllowed();

  static final instance = AskodoxFontLoader();

  final http.Client Function() _client;
  final Future<Directory?> Function() _folder;
  final Future<void> Function(String family, List<Uint8List> fonts) _register;
  final bool _web;
  final bool _enabled;
  final Duration _fetchDelay;

  /// Families registered in this run.
  final Set<String> loaded = <String>{};
  final Map<String, Future<bool>> _inFlight = <String, Future<bool>>{};

  static const _weights = ['Regular', 'Bold'];

  /// Called once after the first frame. [languageCode] = the saved app language.
  Future<void> start({String? languageCode, Iterable<String>? deviceLanguages}) async {
    if (!_enabled) return;
    try {
      final wanted = <String>{};
      if (_web) {
        wanted.addAll(askodoxDownloadedFontFamilies);
      } else {
        for (final code in [languageCode, ...(deviceLanguages ?? _phoneLanguages())]) {
          final family = askodoxFontFamilyForLanguage(code);
          if (family != null) wanted.add(family);
        }
      }
      // 1. The families this person reads, from the phone's disk (no network).
      for (final family in wanted) {
        if (await _hasKept(family)) await ensure(family);
      }
      // 2. The first screen's own calls go first; a missing family is drawn by the phone's font meanwhile.
      if (_fetchDelay > Duration.zero) await Future<void>.delayed(_fetchDelay);
      for (final family in wanted.difference(loaded)) {
        await ensure(family);
      }
      // 3. Other families kept from an earlier language choice: from disk, after the first screen.
      for (final family in askodoxDownloadedFontFamilies) {
        if (!loaded.contains(family) && await _hasKept(family)) await ensure(family);
      }
    } catch (_) {}
  }

  /// The app language changed: make sure its letters are here.
  Future<void> ensureForLanguage(String? languageCode) async {
    final family = askodoxFontFamilyForLanguage(languageCode);
    if (family != null) await ensure(family);
  }

  /// True once [family] is registered (from disk or freshly fetched).
  Future<bool> ensure(String family) {
    if (!_enabled || !(askodoxDownloadedFontFamilies.contains(family) || askodoxLookFontFamilies.contains(family))) {
      return Future.value(false);
    }
    if (loaded.contains(family)) return Future.value(true);
    // A block body: `=> _inFlight.remove(family)` would hand whenComplete this very future to wait on (deadlock).
    return _inFlight[family] ??= _ensure(family).whenComplete(() {
      _inFlight.remove(family);
    });
  }

  Future<bool> _ensure(String family) async {
    try {
      final kept = _web ? null : await _readKept(family);
      if (kept != null) return await _registerOnce(family, kept);
      final client = _client();
      final fonts = <Uint8List>[];
      try {
        for (final w in _weights) {
          final bytes = await askodoxFetchAppFile('$family-$w.ttf', client: client);
          if (bytes == null || !askodoxLooksLikeFont(bytes)) return false;
          fonts.add(bytes);
        }
      } finally {
        client.close();
      }
      if (!_web) await _keep(family, fonts);
      return await _registerOnce(family, fonts);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _registerOnce(String family, List<Uint8List> fonts) async {
    if (loaded.contains(family)) return true;
    await _register(family, fonts);
    loaded.add(family);
    return true;
  }

  Future<bool> _hasKept(String family) async {
    if (_web) return false;
    final dir = await _folder();
    return dir != null && _weights.every((w) => File('${dir.path}/$family-$w.ttf').existsSync());
  }

  Future<List<Uint8List>?> _readKept(String family) async {
    final dir = await _folder();
    if (dir == null) return null;
    final fonts = <Uint8List>[];
    for (final w in _weights) {
      final file = File('${dir.path}/$family-$w.ttf');
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      if (!askodoxLooksLikeFont(bytes)) return null;
      fonts.add(bytes);
    }
    return fonts;
  }

  /// Written to a side file first, then renamed, so a half-written font is never read back.
  Future<void> _keep(String family, List<Uint8List> fonts) async {
    final dir = await _folder();
    if (dir == null) return;
    await dir.create(recursive: true);
    for (var i = 0; i < _weights.length; i++) {
      final target = File('${dir.path}/$family-${_weights[i]}.ttf');
      final part = File('${target.path}.part');
      await part.writeAsBytes(fonts[i], flush: true);
      await part.rename(target.path);
    }
  }

  static Future<Directory?> _defaultFolder() async {
    if (kIsWeb) return null;
    try {
      return Directory('${(await getApplicationSupportDirectory()).path}/askodox_fonts');
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultRegister(String family, List<Uint8List> fonts) async {
    final loader = FontLoader(family);
    for (final f in fonts) {
      loader.addFont(Future.value(ByteData.sublistView(f)));
    }
    await loader.load();
  }

  static Iterable<String> _phoneLanguages() => PlatformDispatcher.instance.locales.map((l) => l.languageCode);

  static bool _downloadsAllowed() {
    if (kIsWeb) return true;
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }
}

/// A TrueType / OpenType file starts with one of these four bytes; anything else (an error page, a cut-off answer)
/// is never kept or registered.
@visibleForTesting
bool askodoxLooksLikeFont(Uint8List bytes) {
  if (bytes.length < 1024) return false;
  final head = String.fromCharCodes(bytes.sublist(0, 4));
  return (bytes[0] == 0 && bytes[1] == 1 && bytes[2] == 0 && bytes[3] == 0) || head == 'OTTO' || head == 'true';
}
