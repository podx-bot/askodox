import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../camera_eyes/eyes_recorder.dart' show askodoxEyesRecordDir;

// ONE SCREEN, what happened (owner 2026-12-28): "a moment is what I told you to catch". A line, its time and a small picture,
// ON THIS PHONE only: the list moves with the account (sign-out), the pictures are shown only through that list, a week long.

/// {shop: [moments, newest first]}. On `askodoxAccountScopedKeys`.
const askodoxLiveMomentsPrefs = 'askodox.live.moments.v1';

/// {shop: {kind, te, en, what}}: what he told the camera last. On `askodoxAccountScopedKeys`.
const askodoxLiveOrdersPrefs = 'askodox.live.orders.v1';
const askodoxLiveMomentsMost = 400; // weighings too: a busy counter's day
const askodoxLiveMomentsDays = Duration(days: 7);

class AskodoxLiveMoment {
  const AskodoxLiveMoment(this.at, this.te, this.en, {this.order = '', this.sure = true, this.count = 1, this.picture = '', this.grams = 0});
  final DateTime at;
  final String te, en;

  /// The order it belongs to, in his words.
  final String order;

  /// False = only likely: apps before 2026-12-28 wrote such rows, and his list was full of things that never were. Not shown.
  final bool sure;
  final int count;

  /// A weighing (0 = something else that happened).
  final int grams;

  /// The file's name in the moments folder ('' = none).
  final String picture;
  String line(bool t) => t ? te : en;

  AskodoxLiveMoment withPicture(String name) => AskodoxLiveMoment(at, te, en, order: order, sure: sure, count: count, picture: name, grams: grams);

  Map<String, Object?> toJson() => {
        'at': at.toIso8601String(), 'te': te, 'en': en, if (order.isNotEmpty) 'order': order, if (!sure) 'sure': false, if (count != 1) 'count': count,
        if (picture.isNotEmpty) 'picture': picture, if (grams > 0) 'grams': grams, //
      };

  static AskodoxLiveMoment? from(Object? raw) {
    if (raw is! Map) return null;
    final at = DateTime.tryParse('${raw['at'] ?? ''}'), te = '${raw['te'] ?? ''}';
    if (at == null || te.isEmpty) return null;
    return AskodoxLiveMoment(at, te, '${raw['en'] ?? te}',
        order: '${raw['order'] ?? ''}', sure: raw['sure'] != false, count: raw['count'] is int ? raw['count'] as int : 1, picture: '${raw['picture'] ?? ''}', grams: raw['grams'] is int ? raw['grams'] as int : 0);
  }
}

/// The moments of one shop out of the stored text, a week old at most, only what was surely seen.
List<AskodoxLiveMoment> askodoxLiveMomentsOf(String? raw, String shop, DateTime now) {
  try {
    final all = jsonDecode(raw ?? '{}');
    if (all is! Map || all[shop] is! List) return [];
    return [
      for (final m in all[shop] as List)
        if (AskodoxLiveMoment.from(m) case final x? when x.sure && now.difference(x.at) < askodoxLiveMomentsDays) x
    ];
  } catch (_) {
    return [];
  }
}

class AskodoxLiveMomentStore {
  const AskodoxLiveMomentStore({this.folder = _folder});
  final Future<Directory> Function() folder;

  static Future<Directory> _folder() async {
    // beside the camera recordings: Android copies nothing from there to a cloud backup or a new phone
    final dir = Directory('${(await askodoxEyesRecordDir()).parent.path}/askodox_live_moments');
    await dir.create(recursive: true);
    return dir;
  }

  Future<List<AskodoxLiveMoment>> load(String shop, DateTime now) async {
    try {
      return askodoxLiveMomentsOf((await SharedPreferences.getInstance()).getString(askodoxLiveMomentsPrefs), shop, now);
    } catch (_) {
      return [];
    }
  }

  Future<File?> picture(AskodoxLiveMoment m) async {
    if (m.picture.isEmpty) return null;
    try {
      final f = File('${(await folder()).path}/${m.picture}');
      return await f.exists() ? f : null;
    } catch (_) {
      return null;
    }
  }

  /// Keeps [m] with its picture; the oldest go, with theirs.
  Future<AskodoxLiveMoment> add(String shop, AskodoxLiveMoment m, Uint8List? jpeg) async {
    var kept = m;
    try {
      final dir = await folder();
      if (jpeg != null) {
        final name = '${m.at.millisecondsSinceEpoch}_${m.te.hashCode.toUnsigned(20)}.jpg';
        await File('${dir.path}/$name').writeAsBytes(jpeg);
        kept = m.withPicture(name);
      }
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(askodoxLiveMomentsPrefs);
      Map<String, Object?> all;
      try {
        all = Map<String, Object?>.from(jsonDecode(raw ?? '{}') as Map);
      } catch (_) {
        all = {};
      }
      final rows = [kept, ...askodoxLiveMomentsOf(raw, shop, m.at)];
      for (final old in rows.skip(askodoxLiveMomentsMost)) {
        await _drop(dir, old.picture);
      }
      all[shop] = [for (final r in rows.take(askodoxLiveMomentsMost)) r.toJson()];
      await prefs.setString(askodoxLiveMomentsPrefs, jsonEncode(all));
    } catch (_) {}
    return kept;
  }

  /// The weighing written down at [at] goes again, with its picture; with [te] the happening of that name ("this was not so").
  Future<void> remove(String shop, DateTime at, {String te = ''}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = Map<String, Object?>.from(jsonDecode(prefs.getString(askodoxLiveMomentsPrefs) ?? '{}') as Map);
      final rows = [if (all[shop] is List) for (final r in all[shop] as List) if (AskodoxLiveMoment.from(r) case final m?) m];
      bool it(AskodoxLiveMoment m) => m.at == at && (te.isEmpty ? m.grams > 0 : m.te == te);
      all[shop] = [for (final r in rows) if (!it(r)) r.toJson()];
      await prefs.setString(askodoxLiveMomentsPrefs, jsonEncode(all));
      for (final r in rows.where(it)) {
        await _drop(await folder(), r.picture);
      }
    } catch (_) {}
  }

  static Future<void> _drop(Directory dir, String name) async {
    if (name.isEmpty) return;
    try {
      await File('${dir.path}/$name').delete();
    } catch (_) {}
  }

  /// Pictures older than a week go, whoever was signed in when they were taken; asked for when the app starts, so also when the
  /// camera page is never opened again.
  Future<void> tidy(DateTime now) async {
    try {
      await for (final f in (await folder()).list()) {
        final at = int.tryParse(f.uri.pathSegments.last.split('_').first);
        if (f is File && (at == null || now.difference(DateTime.fromMillisecondsSinceEpoch(at)) >= askodoxLiveMomentsDays)) await f.delete();
      }
    } catch (_) {}
  }

  /// The account is deleted on this phone.
  Future<void> forget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(askodoxLiveMomentsPrefs);
      await prefs.remove(askodoxLiveOrdersPrefs);
      await (await folder()).delete(recursive: true);
    } catch (_) {}
  }
}

final askodoxLiveMomentStoreProvider = Provider<AskodoxLiveMomentStore>((ref) => const AskodoxLiveMomentStore());
