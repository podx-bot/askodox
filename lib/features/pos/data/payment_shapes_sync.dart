import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import 'pos_payment_alerts.dart';

/// Owner 2026-11-23 / 2026-12-14: a new bank-SMS wording one phone learns (the person said "came in" / "went out" /
/// "not a payment" once) is shared with EVERY phone. Only the shape travels (fixed words like "credited", ₹# for the
/// amount, the bank's SMS id): never the message, a name, a number or an amount. The server sends a shape back to
/// phones only after several people agreed; the phone uses it only for that bank's registered SMS, and the person's
/// own answers always win. Runs once at app start (sends what waits, fetches the agreed list at most every 6 h).
const askodoxShapesFetchedKey = 'askodox.payshapes.fetched.v1';
const askodoxShapesEvery = Duration(hours: 6);

Future<void> askodoxSyncPaymentShapes(ApiClient api, AskodoxPaymentAlertsBridge bridge, {DateTime? now}) async {
  final waiting = await bridge.pendingShapes();
  if (waiting == null) return; // this app version cannot learn shapes
  if (waiting.isNotEmpty) {
    try {
      final out = await api.post<Map<String, Object?>>('/api/me/payment-shapes', body: {'shapes': waiting.take(40).toList()});
      if (out is ApiSuccess<Map<String, Object?>>) {
        final taken = [for (final k in (out.data['taken'] as List? ?? const [])) '$k'];
        final refused = waiting.length - taken.length;
        // Shapes the server refused can never be shared: forget them too, so they are not sent again and again.
        await bridge.clearShapes(refused > 0 ? [for (final w in waiting) '${w['s']}|${w['k']}'] : taken);
      }
    } catch (_) {}
  }
  final at = now ?? DateTime.now();
  try {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(askodoxShapesFetchedKey) ?? 0;
    if (at.millisecondsSinceEpoch - last < askodoxShapesEvery.inMilliseconds) return;
    final got = await api.get<Map<String, Object?>>('/api/me/payment-shapes');
    if (got is! ApiSuccess<Map<String, Object?>>) return;
    final kept = await bridge.setSharedKinds([...(got.data['shapes'] as List? ?? const [])]);
    if (kept != null && kept >= 0) await prefs.setInt(askodoxShapesFetchedKey, at.millisecondsSinceEpoch);
  } catch (_) {}
}
