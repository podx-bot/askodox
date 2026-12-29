import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';

/// The answer went out while it was still being read again (server `answer_checker.py`, staff and testers; owner 2026-12-29):
/// asks a few times how that ended. The words to add to the chat when the answer was wrong; null = it was right, the look
/// did not end in time, or [wanted] says nobody waits for it any more.
Future<String?> askodoxAnswerFix(ApiClient api, String checkId,
    {required bool Function() wanted, Duration every = const Duration(seconds: 3), int times = 14}) async {
  for (var n = 0; n < times; n++) {
    await Future<void>.delayed(every);
    if (!wanted()) return null;
    Map<String, Object?>? out;
    try {
      final got = await api.get<Map<String, Object?>>('/api/in-app/answer-check/$checkId',
              options: const ApiRequestOptions(timeout: Duration(seconds: 8), retryCount: 0));
      out = got is ApiSuccess<Map<String, Object?>> ? got.data : null;
    } catch (_) {
      out = null; // no net for a moment: asked again
    }
    final state = '${out?['state'] ?? 'wait'}';
    if (state == 'wait') continue;
    final words = '${out?['text'] ?? ''}'.trim();
    return state == 'fixed' && words.isNotEmpty ? words : null;
  }
  return null;
}
