import '../camera_eyes/eyes_clips.dart';

// ONE CAMERA PAGE (owner 2026-12-25, docs/designs/one-camera-page). Pure logic, no Flutter.

/// One thing a camera can do in this shop (the server's plan options / the answer to the owner's own words).
class AskodoxCameraJob {
  const AskodoxCameraJob({required this.key, required this.te, required this.en, required this.runs, this.rings = false});

  /// eyes = a fixed camera watches it, rack = the shelves page, ai_page = the camera AI page, hand = a photo he takes.
  final String key, te, en, runs;

  /// It rings the owner's phone when it happens (owner 2026-12-27: "which alert do you want?"); the others are reports.
  final bool rings;

  static AskodoxCameraJob? from(Object? raw) {
    if (raw is! Map || '${raw['key'] ?? ''}'.isEmpty) return null;
    final en = '${raw['en'] ?? raw['key']}';
    return AskodoxCameraJob(key: '${raw['key']}', te: '${raw['te'] ?? en}', en: en, runs: '${raw['runs'] ?? 'eyes'}', rings: raw['rings'] == true);
  }

  static List<AskodoxCameraJob> list(Object? raw) => [
        if (raw is List)
          for (final r in raw)
            if (from(r) case final j?) j
      ];
}

/// Every job of this shop, a fixed camera's first, then the ones done with a photo.
List<AskodoxCameraJob> askodoxCameraJobs(Map<String, Object?> plan) {
  final out = AskodoxCameraJob.list(plan['plan_options']);
  final seen = {for (final j in out) j.key};
  for (final raw in plan['tasks'] is List ? plan['tasks'] as List : const []) {
    if (raw is! Map || raw['runs'] != 'hand' || raw['ready'] == 'no') continue;
    if (AskodoxCameraJob.from(raw) case final j? when seen.add(j.key)) out.add(j);
  }
  return out;
}

/// Where the picture comes from, for a job a fixed camera does.
enum AskodoxCameraFrom { phone, oldPhone, dvr }

/// The page that does [job]. A fixed camera's job opens the setup on the chosen camera with the job already given.
String askodoxCameraJobRoute(String businessId, AskodoxCameraJob job, [AskodoxCameraFrom from = AskodoxCameraFrom.phone]) =>
    switch (job.runs) {
      'rack' => '/pos/$businessId/cameras',
      'ai_page' => '/pos/$businessId/camera-ai',
      'hand' => '/pos/$businessId/camera-work',
      _ => '/pos/$businessId/camera-eyes?on=${from.name}&job=${Uri.encodeQueryComponent(job.key)}',
    };

/// What step 1 shows for the trial's state.
enum AskodoxCameraLook { start, watching, report, done }

AskodoxCameraLook askodoxCameraLook(Object? state) => switch ('${state ?? ''}') {
      'watching' => AskodoxCameraLook.watching,
      'report' => AskodoxCameraLook.report,
      'yes' => AskodoxCameraLook.done,
      _ => AskodoxCameraLook.start,
    };

/// The picture that stands for a moment: the one just after the first movement, else the last one there is.
T? askodoxMomentPicture<T>(List<(DateTime, T)> frames, AskodoxEyesClip clip) {
  final at = clip.start.add(askodoxEyesClipAiAt);
  for (final f in frames) {
    if (!f.$1.isBefore(at)) return f.$2;
  }
  return frames.isEmpty ? null : frames.last.$2;
}

/// The moments of the work the owner gave the camera: the AI looked and said yes. Nobody looked = not one of these, it
/// stays under "all" (never passed off as his work).
List<AskodoxEyesClip> askodoxMomentsAsked(List<AskodoxEyesClip> clips) => [for (final c in clips) if (c.job == 'yes') c];

/// "4:05" for today, "24/12 4:05" for another day.
String askodoxMomentTime(DateTime at, DateTime now) {
  final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final clock = '$h:${at.minute.toString().padLeft(2, '0')}';
  return at.year == now.year && at.month == now.month && at.day == now.day ? clock : '${at.day}/${at.month} $clock';
}
