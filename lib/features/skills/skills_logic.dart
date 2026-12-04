import '../pos/data/pos_repository.dart' show AskodoxJson;

/// Skill Engine (owner 2026-12-04, after Meta's Muse agent; design canvas DwHvLtuB5V6t163ML8yo5G): ASKODOX makes the
/// tool the person asked for, the person only says అవును / కాదు / ఆపు. Pure helpers (tested without a screen).
class AskodoxSkill {
  const AskodoxSkill({
    required this.id,
    required this.kind,
    required this.status,
    required this.title,
    required this.lines,
    required this.notes,
    required this.chips,
    required this.at,
    required this.runsOnAsk,
    required this.canRedo,
    required this.lastMessage,
    required this.drafts,
    required this.nextRoute,
  });

  final String id;

  /// recipe | code | kit
  final String kind;

  /// draft | on | paused | paused_draft | done
  final String status;
  final String title;
  final List<String> lines;
  final List<String> notes;
  final List<String> chips;
  final String at;
  final bool runsOnAsk;
  final bool canRedo;
  final String lastMessage;
  final List<String> drafts;
  final String nextRoute;

  bool get isDraft => status == 'draft';
  bool get isOn => status == 'on';
  bool get isPaused => status == 'paused' || status == 'paused_draft' || status == 'done';
  bool get isKit => kind == 'kit';

  static List<String> _strings(Object? v) => v is List ? [for (final x in v) if ('$x'.trim().isNotEmpty) '$x'] : const [];

  factory AskodoxSkill.fromJson(AskodoxJson j) {
    final last = j['last'] is Map ? (j['last'] as Map).cast<String, Object?>() : const <String, Object?>{};
    final drafts = last['drafts'] is List
        ? [for (final d in last['drafts'] as List) if (d is Map && '${d['text'] ?? ''}'.isNotEmpty) '${d['text']}']
        : const <String>[];
    return AskodoxSkill(
      id: '${j['id'] ?? ''}',
      kind: '${j['kind'] ?? 'recipe'}',
      status: '${j['status'] ?? 'draft'}',
      title: '${j['title'] ?? ''}',
      lines: _strings(j['lines']),
      notes: _strings(j['notes']),
      chips: _strings(j['chips']),
      at: '${j['at'] ?? ''}',
      runsOnAsk: j['runs_on_ask'] == true,
      canRedo: j['can_redo'] != false,
      lastMessage: '${last['message'] ?? ''}',
      drafts: drafts,
      nextRoute: '${j['next_route'] ?? ''}',
    );
  }
}

/// The short words beside a skill's switch.
String askodoxSkillStatusText(String status, {required bool te}) => switch (status) {
      'on' => te ? 'పని చేస్తోంది' : 'Working',
      'draft' => te ? 'మీ అవును కోసం ఎదురుచూస్తోంది' : 'Waiting for your yes',
      'paused' || 'paused_draft' => te ? 'ఆపారు · ఏదీ పోలేదు' : 'Stopped · nothing lost',
      'done' => te ? 'అయిపోయింది' : 'Done',
      _ => status,
    };

/// A tag for the kind of skill (the person never needs to know how it is built; only where it runs for a code tool).
String askodoxSkillKindText(String kind, {required bool te}) => switch (kind) {
      'code' => te ? 'కొత్త tool · server లో' : 'New tool · on the server',
      'kit' => te ? 'బిజినెస్ kit' : 'Business kit',
      _ => 'Skill',
    };

/// The server's reason when a skill could not be made: the honest sentence, without the internal page marker.
String askodoxSkillReason(String message) => message.split('|page:').first.trim();
