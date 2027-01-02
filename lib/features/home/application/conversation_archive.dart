import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/backend_providers.dart';
import '../../companion/companion_hub.dart';
import '../domain/place.dart';
import 'history_files.dart';

/// History status filters.
enum AskodoxConversationStatus { active, matched, completed }

/// One ASKODOX conversation exactly as it was: turns, per-turn results and
/// deals, role notices, the deal-brain state, active role and which options
/// were already discussed or requested.
class AskodoxConversationSnapshot {
  const AskodoxConversationSnapshot({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.status,
    required this.data,
    this.side = '',
    this.shop = '',
  });

  final String id;
  final String title;
  final DateTime updatedAt;
  final AskodoxConversationStatus status;

  /// Opaque screen state (see AskodoxPrimaryHomeScreen._snapshotData).
  final Map<String, Object?> data;

  /// The side the talk was last on ('seller' / 'buyer'; '' = a chat from before this was kept).
  final String side;
  bool? get seller => switch (side) { 'seller' => true, 'buyer' => false, _ => null };

  /// The business it was last in (owner 2027-01-02); '' = not known, or the person's own side.
  final String shop;

  /// Whether this talk belongs to the place in view; an old one that does not say stands everywhere it may belong to.
  bool isOf({required bool seller, String shop = ''}) =>
      this.seller == null || (this.seller == seller && (!seller || this.shop.isEmpty || this.shop == shop));

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'updatedAt': updatedAt.toIso8601String(),
        'status': status.name,
        if (side.isNotEmpty) 'side': side,
        if (shop.isNotEmpty) 'shop': shop,
        'data': data,
      };

  static AskodoxConversationSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = raw.cast<String, Object?>();
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final status = AskodoxConversationStatus.values.firstWhere(
      (value) => value.name == json['status'],
      orElse: () => AskodoxConversationStatus.active,
    );
    return AskodoxConversationSnapshot(
      id: id,
      title: json['title']?.toString() ?? '',
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? DateTime.now(),
      status: status,
      side: json['side']?.toString() ?? '',
      shop: json['shop']?.toString() ?? '',
      data: json['data'] is Map ? (json['data'] as Map).cast<String, Object?>() : const {},
    );
  }
}

/// The account's copy of History on the server (`/api/me/conversations`), so
/// uninstalling, resetting or a new phone never loses it.
abstract interface class AskodoxHistoryBackup {
  /// False = nobody is signed in: nothing is sent or asked.
  bool get canSend;

  /// Puts one conversation there (best effort; never blocks the chat). False = it did not arrive, try again later.
  Future<bool> push(AskodoxConversationSnapshot snapshot);

  /// What the server has, only id and time (full audit 2026-12-28: every start brought 50 whole chats the phone already
  /// had). [all] = a server from before that answered with the chats themselves. Null when not signed in / offline.
  Future<({Map<String, DateTime> known, List<AskodoxConversationSnapshot> all})?> known();

  /// These conversations, whole.
  Future<List<AskodoxConversationSnapshot>?> pull(List<String> ids);
}

DateTime _time(Object? iso) => DateTime.tryParse('${iso ?? ''}') ?? DateTime(2000);

/// Token-proven calls only: without a real session token nothing is sent.
class ApiHistoryBackup implements AskodoxHistoryBackup {
  ApiHistoryBackup(this._client, this._token);
  final ApiClient Function() _client;
  final String? Function() _token;

  String? get _real {
    try {
      final t = _token();
      return t == null || t.isEmpty || t == 'OTP_VERIFIED' || t == 'DEMO_ONLY' ? null : t;
    } catch (_) {
      return null; // no session available (tests / early start)
    }
  }

  @override
  bool get canSend => _real != null;

  @override
  Future<bool> push(AskodoxConversationSnapshot snapshot) async {
    final token = _real;
    if (token == null) return false;
    final body = askodoxHistoryForServer(snapshot.toJson());
    if (body == null) return true; // larger than the server takes, words alone: sending it again and again helps nobody
    try {
      final out = await _client().put<Object?>('/api/me/conversations/${Uri.encodeComponent(snapshot.id)}',
          body: {'snapshot': body}, options: ApiRequestOptions(authToken: token));
      if (out is ApiSuccess<Object?>) return true;
      final code = out is ApiError<Object?> ? out.failure.statusCode ?? 0 : 0;
      return code == 400 || code == 413; // refused for good
    } catch (_) {
      return false;
    }
  }

  Future<Map<Object?, Object?>?> _ask(String path) async {
    final token = _real;
    if (token == null) return null;
    try {
      final out = await _client().get<Object?>(path, options: ApiRequestOptions(authToken: token));
      final data = out is ApiSuccess<Object?> ? out.data : null;
      return data is Map ? data : null;
    } catch (_) {
      return null;
    }
  }

  static List<AskodoxConversationSnapshot>? _whole(Map<Object?, Object?>? data) => switch (data?['conversations']) {
        final List list => list.map(AskodoxConversationSnapshot.fromJson).whereType<AskodoxConversationSnapshot>().toList(),
        _ => null,
      };

  @override
  Future<({Map<String, DateTime> known, List<AskodoxConversationSnapshot> all})?> known() async {
    final data = await _ask('/api/me/conversations?known=1');
    if (data == null) return null;
    if (data['known'] case final List list) {
      return (
        known: {for (final row in list) if (row is Map && row['id'] != null) '${row['id']}': _time(row['updated_at'])},
        all: const <AskodoxConversationSnapshot>[],
      );
    }
    final all = _whole(data);
    return all == null ? null : (known: {for (final c in all) c.id: c.updatedAt}, all: all);
  }

  @override
  Future<List<AskodoxConversationSnapshot>?> pull(List<String> ids) async =>
      _whole(await _ask('/api/me/conversations?ids=${ids.map(Uri.encodeQueryComponent).join(',')}'));
}

/// One chat as the server takes it: it refuses more than 400,000 bytes, so the longest chats had no copy there at all and
/// went up in vain after every turn. The oldest result cards stay behind first, then the oldest deals; the words always go.
/// Null = even the words alone are too much. The copy on the phone stays whole.
Map<String, Object?>? askodoxHistoryForServer(Map<String, Object?> chat, {int most = 390000}) {
  int size(Object? json) => utf8.encode(jsonEncode(json)).length;
  if (size(chat) <= most) return chat;
  final data = Map<String, Object?>.from(chat['data'] is Map ? (chat['data'] as Map).cast<String, Object?>() : const {});
  final small = {...chat, 'data': data};
  for (final part in const ['results', 'deals']) {
    final rows = data[part];
    if (rows is! Map) continue;
    final left = Map<Object?, Object?>.from(rows);
    data[part] = left;
    var now = size(small);
    final oldest = left.keys.toList()..sort((a, b) => (int.tryParse('$a') ?? 0).compareTo(int.tryParse('$b') ?? 0));
    for (final turn in oldest) {
      if (now <= most) break;
      now -= size({'$turn': left.remove(turn)}) - 2;
    }
    if (size(small) <= most) return small;
  }
  return null;
}

/// Newest-first list of saved conversations: on the phone (one file each,
/// fast + offline) AND backed up to the account, restored after a reinstall.
///
/// [state] is the short list: where files are kept its [AskodoxConversationSnapshot.data] is empty and [open] brings a
/// chat whole. The web app (and older widget tests) keeps all of it in the settings, as before.
class AskodoxConversationArchive extends StateNotifier<List<AskodoxConversationSnapshot>> {
  AskodoxConversationArchive({this.backup, this.sendAfter = const Duration(seconds: 20)})
      : _mine = AskodoxHistoryFiles.instance.time,
        super(const []) {
    if (_files.used) _files.unwritten = _write;
    _load();
  }

  final AskodoxHistoryBackup? backup;

  /// Several turns and answers in a row go up once, not the whole chat each time.
  final Duration sendAfter;

  static const _key = AskodoxHistoryFiles.oldKey;
  static const _currentKey = 'askodox.conversation_current.v1';
  static const _limit = 50;

  AskodoxHistoryFiles get _files => AskodoxHistoryFiles.instance;

  /// The number whose chats these are (see [AskodoxHistoryFiles.time]).
  final int _mine;

  /// Whole chats not yet on the disk; the newest words of a chat are here until they are written.
  final Map<String, AskodoxConversationSnapshot> _unwritten = {};
  final Set<String> _toDelete = {};
  bool _listChanged = false;
  Future<void>? _writing;

  /// Chats the server does not have yet, or has older.
  final Set<String> _toSend = {};
  Timer? _sendTimer;
  Future<void>? _sending;

  Future<void>? _loading;

  /// The move of the older versions' text into files (runs once, behind the chat).
  @visibleForTesting
  Future<void> moved = Future<void>.value();

  Future<void> ready() => _loading ?? Future<void>.value();

  /// The line of a chat; its words are in [open].
  AskodoxConversationSnapshot? byId(String id) {
    for (final item in state) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// A chat with everything that was in it, or null.
  Future<AskodoxConversationSnapshot?> open(String id) async {
    await ready();
    if (!_files.used) return byId(id);
    final waiting = _unwritten[id];
    if (waiting != null) return waiting;
    if (byId(id) == null) return null;
    return AskodoxConversationSnapshot.fromJson(await _files.read(id));
  }

  static AskodoxConversationSnapshot _line(AskodoxConversationSnapshot chat) => AskodoxConversationSnapshot(
      id: chat.id, title: chat.title, updatedAt: chat.updatedAt, status: chat.status, side: chat.side, shop: chat.shop, data: const {});

  Future<void> save(AskodoxConversationSnapshot snapshot) async {
    await ready();
    if (!mounted) return;
    _put([snapshot, ...state.where((item) => item.id != snapshot.id)], [snapshot]);
    _sendSoon(snapshot.id);
    await Future.wait([_write(), setCurrent(snapshot.id)]);
  }

  /// [next] = the list, newest first; [whole] = the chats in it whose words are new.
  void _put(List<AskodoxConversationSnapshot> next, Iterable<AskodoxConversationSnapshot> whole) {
    final stays = next.take(_limit).toList();
    if (!_files.used) {
      state = stays;
      return;
    }
    final ids = {for (final c in stays) c.id};
    for (final c in whole) {
      if (ids.contains(c.id)) _unwritten[c.id] = c;
    }
    for (final c in [...state, ...next]) {
      if (ids.contains(c.id)) continue;
      _unwritten.remove(c.id);
      _toSend.remove(c.id);
      _toDelete.add(c.id);
    }
    _toDelete.removeAll(ids);
    _listChanged = true;
    state = [for (final c in stays) _line(c)];
  }

  /// Writes what is waiting, one chat after another; what comes while it writes goes with it. A chat the disk refused stays
  /// in memory and is tried again with the next change.
  Future<void> _write() {
    if (!_files.used) return _persist();
    return _writing ??= _writeAll();
  }

  Future<void> _writeAll() async {
    await null; // [_writing] is known from here on
    final refused = <String>{};
    var listRefused = false;
    try {
      while (true) {
        final next = _unwritten.values.where((c) => !refused.contains(c.id)).firstOrNull;
        if (next != null) {
          if (!await _files.write(_mine, next.id, next.toJson())) {
            refused.add(next.id);
          } else if (identical(_unwritten[next.id], next)) {
            _unwritten.remove(next.id);
          }
        } else if (_listChanged && mounted && !listRefused) {
          _listChanged = false;
          final lines = [for (final c in state) if (!refused.contains(c.id)) c.toJson()..remove('data')];
          listRefused = !await _files.writeList(_mine, lines);
          if (listRefused) _listChanged = true;
        } else if (_toDelete.isNotEmpty) {
          final id = _toDelete.first;
          _toDelete.remove(id);
          await _files.remove(_mine, id);
        } else {
          return;
        }
      }
    } finally {
      _writing = null; // together with the last look: a chat saved in between would have waited for the next change
    }
  }

  void _sendSoon(String id) {
    final b = backup;
    if (b == null || !b.canSend) return;
    _toSend.add(id);
    _sendTimer ??= Timer(sendAfter, () => unawaited(sendNow()));
  }

  /// What the server does not have yet goes up now: 20 seconds after a change, when the app is left, after a start.
  Future<void> sendNow() {
    _sendTimer?.cancel();
    _sendTimer = null;
    return _sending ??= _send().whenComplete(() {
      _sending = null;
    });
  }

  /// One after another, also what was said while an earlier one was still going up.
  Future<void> _send() async {
    final b = backup;
    if (b == null) return;
    while (mounted && _toSend.isNotEmpty) {
      final id = _toSend.first;
      final chat = await open(id);
      _toSend.remove(id);
      if (chat == null) continue;
      if (!await b.push(chat)) {
        _toSend.add(id); // no net: with the next change, or the next start
        return;
      }
    }
  }

  /// Brings back the account's History (after a reinstall / on a new phone)
  /// and merges it with what is on this phone: per conversation the newer
  /// copy wins; nothing on the phone is dropped. Only what differs travels.
  Future<int> restore() async {
    final b = backup;
    if (b == null || !b.canSend) return 0;
    await ready();
    final there = await b.known();
    if (there == null || !mounted) return 0;
    bool newer(String id, DateTime at) => switch (byId(id)) { null => true, final mine => at.isAfter(mine.updatedAt) };

    // The newest that fit beside what is here: an older one would only be thrown away again.
    final wanted = [for (final e in there.known.entries) if (newer(e.key, e.value)) e]
      ..sort((a, b) => b.value.compareTo(a.value));
    final times = [...state.map((c) => c.updatedAt), ...wanted.where((e) => byId(e.key) == null).map((e) => e.value)]
      ..sort((a, b) => b.compareTo(a));
    final last = times.length > _limit ? times[_limit - 1] : DateTime(1900);
    final ids = [for (final e in wanted) if (!e.value.isBefore(last)) e.key];
    var added = 0;
    if (there.all.isNotEmpty) {
      added = await _take([for (final c in there.all) if (ids.contains(c.id)) c]);
    } else {
      for (var i = 0; i < ids.length && mounted; i += 10) {
        final some = await b.pull(ids.sublist(i, i + 10 > ids.length ? ids.length : i + 10));
        if (some == null) break;
        added += await _take(some);
      }
    }
    if (!mounted) return added;
    // Conversations only on this phone (made before signing in, or the app was closed before they went) go up too.
    for (final item in state) {
      final at = there.known[item.id];
      if (at == null || item.updatedAt.isAfter(at)) _toSend.add(item.id);
    }
    if (_toSend.isNotEmpty) await sendNow();
    return added;
  }

  /// Somebody signed in: the chats this number left on this phone are back ([AskodoxHistoryFiles.bringBack]), then the server's.
  Future<int> signedIn() async {
    await ready();
    _load();
    return restore();
  }

  Future<int> _take(List<AskodoxConversationSnapshot> chats) async {
    if (!mounted) return 0;
    final mine = {for (final item in state) item.id: item};
    final came = [for (final c in chats) if (mine[c.id] == null || c.updatedAt.isAfter(mine[c.id]!.updatedAt)) c];
    if (came.isEmpty) return 0;
    final added = came.where((c) => !mine.containsKey(c.id)).length;
    _put({...mine, for (final c in came) c.id: c}.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)), came);
    await _write();
    return added;
  }

  Future<String?> currentId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_currentKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> setCurrent(String? id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(_currentKey);
      } else if (prefs.getString(_currentKey) != id) {
        await prefs.setString(_currentKey, id);
      }
    } catch (_) {}
  }

  static List<AskodoxConversationSnapshot> _read(String? raw) {
    try {
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.map(AskodoxConversationSnapshot.fromJson).whereType<AskodoxConversationSnapshot>().toList();
    } catch (_) {
      return const []; // A corrupt archive starts empty rather than crashing History.
    }
  }

  void _load() {
    _loading = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final old = _read(prefs.getString(_key));
        if (!_files.used) {
          if (mounted && old.isNotEmpty) state = old;
          return;
        }
        final kept = await _files.readList((whole) => AskodoxConversationSnapshot.fromJson(whole)?.toJson()?..remove('data'));
        if (!mounted) return;
        final mine = {for (final c in state) c.id: c};
        for (final row in kept) {
          final line = AskodoxConversationSnapshot.fromJson(row);
          if (line != null && (mine[line.id] == null || line.updatedAt.isAfter(mine[line.id]!.updatedAt))) mine[line.id] = line;
        }
        // The one text of the versions before: each chat becomes a file, once. The text goes only when all are written.
        final fromOld = [for (final c in old) if (mine[c.id] == null || c.updatedAt.isAfter(mine[c.id]!.updatedAt)) c];
        final all = {...mine, for (final c in fromOld) c.id: c}.values.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        if (fromOld.isEmpty) {
          state = all;
        } else {
          _put(all, fromOld);
        }
        moved = _moveOld(prefs);
      } catch (_) {
        // A corrupt archive starts empty rather than crashing History.
      }
    }();
  }

  Future<void> _moveOld(SharedPreferences prefs) async {
    try {
      if (prefs.containsKey(_key)) {
        final ids = {..._unwritten.keys};
        await _write();
        if (_mine == _files.time && !ids.any(_unwritten.containsKey) && !_listChanged) await prefs.remove(_key);
      }
      await _files.moveOldKept(prefs);
    } catch (_) {}
  }

  /// The settings way (web): everything in one text.
  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode([for (final item in state) item.toJson()]));
    } catch (_) {}
  }

  @override
  void dispose() {
    _sendTimer?.cancel();
    if (_files.unwritten == _write) _files.unwritten = null;
    super.dispose();
  }
}

/// Override in tests; production mirrors History to the signed-in account.
final askodoxHistoryBackupProvider = Provider<AskodoxHistoryBackup?>((ref) => ApiHistoryBackup(
      () => ref.read(apiClientProvider),
      () => ref.read(authSessionProvider).user == null ? null : ref.read(authSessionProvider).tokenPlaceholder,
    ));

final askodoxConversationArchiveProvider =
    StateNotifierProvider<AskodoxConversationArchive, List<AskodoxConversationSnapshot>>((ref) {
  final archive = AskodoxConversationArchive(backup: ref.watch(askodoxHistoryBackupProvider));
  // Restore once at start (a signed-in reinstall) and again whenever someone signs in.
  unawaited(archive.restore());
  ref.listen(authSessionProvider, (previous, next) {
    if (next.user != null && previous?.user == null) unawaited(archive.signedIn());
  });
  try {
    // Left (another app, the screen off): what still waits goes up now, Android may end the app at any time.
    final life = AppLifecycleListener(onHide: () => unawaited(archive.sendNow()));
    ref.onDispose(life.dispose);
  } catch (_) {
    // No screen (a plain test).
  }
  return archive;
});

/// Cross-screen requests into Main Chat: reopen a History conversation,
/// start a clean "New ask", or ask something chosen in Explore. Each value
/// carries a nonce so repeating the same request still fires.
class AskodoxChatRequest {
  AskodoxChatRequest.restore(this.conversationId)
      : prompt = null,
        newConversation = false,
        voice = false,
        hubAction = null,
        search = false,
        videoRef = null,
        edit = false,
        place = null;
  AskodoxChatRequest.newConversation()
      : conversationId = null,
        prompt = null,
        newConversation = true,
        voice = false,
        hubAction = null,
        search = false,
        videoRef = null,
        edit = false,
        place = null;

  /// Another place was chosen by hand ([AskodoxMyPlace]): its own Home comes.
  AskodoxChatRequest.goTo(AskodoxMyPlace this.place)
      : conversationId = null,
        prompt = null,
        newConversation = false,
        voice = false,
        hubAction = null,
        search = false,
        videoRef = null,
        edit = false;
  AskodoxChatRequest.ask(this.prompt, {this.search = false})
      : conversationId = null,
        newConversation = false,
        voice = false,
        hubAction = null,
        videoRef = null,
        edit = false,
        place = null;

  /// [prompt] waits in the Home chat's box to be changed by the person; it is never sent by itself.
  AskodoxChatRequest.edit(this.prompt)
      : conversationId = null,
        newConversation = false,
        voice = false,
        hubAction = null,
        search = false,
        videoRef = null,
        edit = true,
        place = null;

  /// The centre ASKODOX button: open Main Chat and start listening at once.
  AskodoxChatRequest.voice()
      : conversationId = null,
        prompt = null,
        newConversation = false,
        voice = true,
        hubAction = null,
        search = false,
        videoRef = null,
        edit = false,
        place = null;

  /// A companion action (Voice, Chat, Camera, Photos, Video, Files,
  /// Location) chosen outside Main Chat -- nav avatar or floating companion
  /// -- carried into the SAME conversation.
  AskodoxChatRequest.action(AskodoxHubAction this.hubAction)
      : conversationId = null,
        prompt = null,
        newConversation = false,
        voice = false,
        search = false,
        videoRef = null,
        edit = false,
        place = null;

  /// "Ask about this video": Main Chat continues with THIS video as the
  /// context ([videoRef] `nv_<id>`, [prompt] = its title).
  AskodoxChatRequest.aboutVideo(String this.videoRef, String title)
      : conversationId = null,
        prompt = title,
        newConversation = false,
        voice = false,
        hubAction = null,
        search = false,
        edit = false,
        place = null;

  final String? videoRef;
  final AskodoxMyPlace? place;

  final AskodoxHubAction? hubAction;
  final String? conversationId;
  final String? prompt;
  final bool newConversation;
  final bool voice;

  /// A next step ASKODOX itself offered ("AC service near me" from a video):
  /// always a search with what is known, never routed as general chat.
  final bool search;
  final bool edit;
}

final askodoxChatRequestProvider = StateProvider<AskodoxChatRequest?>((ref) => null);

/// True until Main Chat has handled this app process's first mount. The
/// root ProviderScope lives exactly as long as the process, so a genuine
/// launch/relaunch (or a restart after a crash) starts a fresh ask, while
/// in-app navigation during the same session keeps the active chat.
final askodoxFreshLaunchProvider = Provider<AskodoxLaunchSession>((ref) => AskodoxLaunchSession());

class AskodoxLaunchSession {
  bool _fresh = true;

  /// True exactly once per app process: the first Main Chat mount.
  bool consumeFreshLaunch() {
    final fresh = _fresh;
    _fresh = false;
    return fresh;
  }
}
