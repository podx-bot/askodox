import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../home/application/history_files.dart';

class ConversationTurnRecord {
  const ConversationTurnRecord({
    required this.text,
    required this.isUser,
    this.attachments = const [],
    this.context = '',
  });

  /// What the person wrote (or ASKODOX replied) -- exactly as shown.
  final String text;
  final bool isUser;

  /// Attachments sent with this turn: {name, kind, id} (the backend's
  /// attachment reference; the bytes are not kept on the phone's history).
  final List<Map<String, String>> attachments;

  /// Facts the backend extracted from those attachments. Never shown as the
  /// person's words; used as conversation context for later turns.
  final String context;

  /// The turn as the reasoning sees it: words + attachment facts.
  String get reasoningText => context.isEmpty ? text : (text.isEmpty ? context : '$text\n$context');

  Map<String, Object?> toJson() => {
        'text': text,
        'isUser': isUser,
        if (attachments.isNotEmpty) 'attachments': attachments,
        if (context.isNotEmpty) 'context': context,
      };

  static ConversationTurnRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<Object?, Object?>();
    final text = map['text']?.toString().trim() ?? '';
    final isUser = map['isUser'];
    final attachments = [
      for (final item in (map['attachments'] is List ? map['attachments'] as List : const []))
        if (item is Map)
          {for (final e in item.entries) '${e.key}': '${e.value ?? ''}'},
    ];
    if ((text.isEmpty && attachments.isEmpty) || isUser is! bool) return null;
    return ConversationTurnRecord(
      text: text,
      isUser: isUser,
      attachments: attachments,
      context: map['context']?.toString() ?? '',
    );
  }
}

/// The chat on the screen, written after every turn and found again when the app was killed. A small file where files are
/// kept (full audit 2026-12-28: every turn rewrote the whole settings file), else the settings as before.
class ConversationTurnStore {
  const ConversationTurnStore({this.time});

  /// Whose chats these are ([AskodoxHistoryFiles.time] when this store was made): an answer that comes after a sign-out is not
  /// written into the next number's chats. Null = whoever is here now.
  final int? time;

  static const _storageKey = 'askodox.active_conversation_turns.v1';

  AskodoxHistoryFiles get _files => AskodoxHistoryFiles.instance;

  static List<ConversationTurnRecord> _read(Object? decoded) => decoded is! List
      ? const []
      : List<ConversationTurnRecord>.unmodifiable(
          decoded.map(ConversationTurnRecord.fromJson).whereType<ConversationTurnRecord>(),
        );

  Future<List<ConversationTurnRecord>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) return _read(jsonDecode(raw));
      return _files.used ? _read(await _files.read(AskodoxHistoryFiles.turns, chat: false)) : const [];
    } catch (_) {
      await clear();
      return const [];
    }
  }

  Future<void> save(List<ConversationTurnRecord> turns) async {
    if (turns.isEmpty) return clear();
    final json = turns.map((turn) => turn.toJson()).toList();
    final prefs = await SharedPreferences.getInstance();
    if (_files.used && await _files.write(time ?? _files.time, AskodoxHistoryFiles.turns, json, chat: false)) {
      if (prefs.containsKey(_storageKey)) await prefs.remove(_storageKey);
      return;
    }
    if (time != null && time != _files.time) return;
    await prefs.setString(_storageKey, jsonEncode(json));
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (_files.used) await _files.remove(time ?? _files.time, AskodoxHistoryFiles.turns, chat: false);
    if (prefs.containsKey(_storageKey)) await prefs.remove(_storageKey);
  }
}
