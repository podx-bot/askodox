import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Files the app fetches once instead of carrying them in the Play bundle (speed fix 7, 2026-12-11): letters for
/// the 8 scripts beyond Telugu / Devanagari / Ol Chiki / Meetei Mayek and the Human HD companion page. Served by the backend's
/// `/api/app-files/<name>` (backend/app/api/routes/app_files.py, a fixed list). Every caller has a plain fallback
/// (the phone's own font, the light companion), so a failed fetch only means "not yet".
const askodoxAppFilesBase =
    String.fromEnvironment('ASKODOX_API_BASE_URL', defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app');

Uri askodoxAppFileUri(String name) => Uri.parse('$askodoxAppFilesBase/api/app-files/$name');

/// The file's bytes, or null (offline, server error, timeout, empty answer).
Future<Uint8List?> askodoxFetchAppFile(String name,
    {http.Client? client, Duration timeout = const Duration(seconds: 30)}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final response = await c.get(askodoxAppFileUri(name)).timeout(timeout);
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
    return response.bodyBytes;
  } catch (_) {
    return null;
  } finally {
    if (own) c.close();
  }
}
