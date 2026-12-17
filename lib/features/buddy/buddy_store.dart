import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_files/askodox_app_files.dart';
import 'buddy_logic.dart';

/// The friend on this phone, for the signed-in account (`askodoxAccountScopedKeys` holds the key, so the next person
/// who signs in never sees this friend or its payment-cheer mark).
const askodoxBuddyPrefsKey = 'askodox.buddy.v1';

class AskodoxBuddyState {
  const AskodoxBuddyState({
    this.loaded = false,
    this.animal = '',
    this.name = '',
    this.mode = 'fun',
    this.belly = askodoxBuddyBellyStart,
    this.bellyAt,
    this.full = false,
    this.cheeredMs = 0,
    this.helloDay = '',
    this.helloOff = false,
    this.pickerOff = false,
  });

  final bool loaded;
  final String animal; // '' = not picked yet
  final String name; // '' = the default name in the screen language
  final String mode;
  final int belly;
  final DateTime? bellyAt;
  final bool full;
  final int cheeredMs; // newest "came in" time already seen (0 = never looked)
  final String helloDay;
  final bool helloOff;
  final bool pickerOff; // "no thanks": no face in the header until the person opens the page themselves

  bool get picked => animal.isNotEmpty;

  String nameIn(String lang) => name.isNotEmpty ? name : askodoxBuddyDefaultName(animal.isEmpty ? 'chick' : animal, lang);

  AskodoxBuddyState copy({
    String? animal,
    String? name,
    String? mode,
    int? belly,
    DateTime? bellyAt,
    bool? full,
    int? cheeredMs,
    String? helloDay,
    bool? helloOff,
    bool? pickerOff,
  }) =>
      AskodoxBuddyState(
        loaded: true,
        animal: animal ?? this.animal,
        name: name ?? this.name,
        mode: mode ?? this.mode,
        belly: belly ?? this.belly,
        bellyAt: bellyAt ?? this.bellyAt,
        full: full ?? this.full,
        cheeredMs: cheeredMs ?? this.cheeredMs,
        helloDay: helloDay ?? this.helloDay,
        helloOff: helloOff ?? this.helloOff,
        pickerOff: pickerOff ?? this.pickerOff,
      );

  Map<String, Object?> toJson() => {
        'animal': animal,
        'name': name,
        'mode': mode,
        'belly': belly,
        'belly_at': bellyAt?.millisecondsSinceEpoch,
        'full': full,
        'cheered_ms': cheeredMs,
        'hello_day': helloDay,
        'hello_off': helloOff,
        'picker_off': pickerOff,
      };

  static AskodoxBuddyState fromJson(Map<String, Object?> json) {
    final animal = '${json['animal'] ?? ''}';
    final mode = '${json['mode'] ?? 'fun'}';
    final at = (json['belly_at'] as num?)?.toInt();
    return AskodoxBuddyState(
      loaded: true,
      animal: askodoxBuddyAnimals.contains(animal) ? animal : '',
      name: askodoxBuddyCleanName('${json['name'] ?? ''}'),
      mode: askodoxBuddyModes.contains(mode) ? mode : 'fun',
      belly: ((json['belly'] as num?)?.toInt() ?? askodoxBuddyBellyStart).clamp(0, 100),
      bellyAt: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
      full: json['full'] == true,
      cheeredMs: (json['cheered_ms'] as num?)?.toInt() ?? 0,
      helloDay: '${json['hello_day'] ?? ''}',
      helloOff: json['hello_off'] == true,
      pickerOff: json['picker_off'] == true,
    );
  }
}

class AskodoxBuddyNotifier extends StateNotifier<AskodoxBuddyState> {
  AskodoxBuddyNotifier() : super(const AskodoxBuddyState()) {
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(askodoxBuddyPrefsKey);
      if (!mounted) return;
      state = raw == null ? const AskodoxBuddyState(loaded: true) : AskodoxBuddyState.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {
      if (mounted) state = const AskodoxBuddyState(loaded: true);
    }
  }

  Future<void> update(AskodoxBuddyState next) async {
    state = next;
    try {
      await (await SharedPreferences.getInstance()).setString(askodoxBuddyPrefsKey, jsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> pick(String animal) => update(state.copy(animal: animal, name: '', pickerOff: false,
      belly: state.picked ? state.belly : askodoxBuddyBellyStart, bellyAt: DateTime.now()));

  Future<void> rename(String name) => update(state.copy(name: askodoxBuddyCleanName(name)));

  Future<void> setMode(String mode) => update(state.copy(mode: mode));

  /// Feeds one food; returns what happened (ate / already full).
  Future<AskodoxBuddyFeed> feed() async {
    final now = DateTime.now();
    final belly = askodoxBuddyBellyNow(state.belly, state.bellyAt, now);
    final out = askodoxBuddyFeed(belly, state.full);
    await update(state.copy(belly: out.belly, full: out.full, bellyAt: now));
    return out;
  }

  int bellyNow() => askodoxBuddyBellyNow(state.belly, state.bellyAt, DateTime.now());
}

final askodoxBuddyProvider =
    StateNotifierProvider<AskodoxBuddyNotifier, AskodoxBuddyState>((ref) => AskodoxBuddyNotifier());

/// The friend's pictures: fetched once from `/api/app-files`, kept in the app's own folder (never in the Play bundle,
/// so a Shorebird patch carries the feature). Null = not here yet (the emoji shows instead).
class AskodoxBuddyPictures {
  AskodoxBuddyPictures._();
  static final instance = AskodoxBuddyPictures._();

  /// Tests put bytes here (or a fake fetcher) so no network is used.
  Future<Uint8List?> Function(String name) fetch = askodoxFetchAppFile;
  final Map<String, Uint8List> _memory = {};
  final Map<String, Future<Uint8List?>> _running = {};

  Uint8List? now(String name) => _memory[name];

  Future<Uint8List?> get(String name) {
    final kept = _memory[name];
    if (kept != null) return Future.value(kept);
    // The block body matters: `=> _running.remove(name)` hands back this very future, whenComplete waits for it, and the
    // picture never comes.
    return _running[name] ??= _get(name).whenComplete(() {
      _running.remove(name);
    });
  }

  Future<Uint8List?> _get(String name) async {
    File? file;
    try {
      final dir = Directory('${(await getApplicationSupportDirectory()).path}/askodox_buddy');
      file = File('${dir.path}/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) return _memory[name] = bytes;
      }
      await dir.create(recursive: true);
    } catch (_) {
      file = null;
    }
    final bytes = await fetch(name);
    if (bytes == null || bytes.isEmpty) return null;
    _memory[name] = bytes;
    try {
      await file?.writeAsBytes(bytes, flush: true);
    } catch (_) {}
    return bytes;
  }

  /// Fetches every pose of one animal in the background (the page asks right after a pick).
  Future<void> warm(String animal) async {
    for (final pose in askodoxBuddyPoses) {
      await get(askodoxBuddyPicture(animal, pose));
    }
  }
}
