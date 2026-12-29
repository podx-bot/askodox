import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/net/kept_http.dart';

/// Result of handing a conversation to ASKODOX Support.
class AskodoxSupportCase {
  const AskodoxSupportCase({
    required this.caseId,
    this.whatsappUrl,
    this.callUri,
  });

  final String caseId;

  /// Present only when WhatsApp Support is configured on the backend.
  final String? whatsappUrl;

  /// Present only when phone Support is configured on the backend.
  final String? callUri;
}

/// Escalates to ASKODOX Support with the full context (issue, AI
/// conversation, requirement, deal id, counterpart, what was tried, status)
/// via `POST /api/in-app/support/escalate`, so the user never re-explains.
class SupportEscalationService {
  const SupportEscalationService({http.Client? client}) : _client = client;

  static const _baseUrl = String.fromEnvironment(
    'ASKODOX_API_BASE_URL',
    defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app',
  );

  final http.Client? _client;

  Future<AskodoxSupportCase?> escalate({
    required String issue,
    required String category,
    required bool critical,
    required List<Map<String, String>> conversation,
    Map<String, Object?> requirement = const {},
    String? dealId,
    String? counterpart,
    List<String> actionsTried = const [],
    String status = '',
    String activeRole = '',
    String locale = '',
    String? authToken,
  }) async {
    final client = _client ?? askodoxKeptHttp;
    try {
      final response = await client
          .post(
            Uri.parse('$_baseUrl/api/in-app/support/escalate'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              if (authToken != null && authToken.isNotEmpty) 'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'issue': issue,
              'category': category,
              'critical': critical,
              'conversation': conversation,
              'requirement': requirement,
              'deal_id': dealId,
              'counterpart': counterpart,
              'actions_tried': actionsTried,
              'status': status,
              'active_role': activeRole,
              'locale': locale,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['case_id'] == null) return null;
      final channels = decoded['channels'] is Map ? decoded['channels'] as Map : const {};
      return AskodoxSupportCase(
        caseId: '${decoded['case_id']}',
        whatsappUrl: channels['whatsapp_url']?.toString(),
        callUri: channels['call_uri']?.toString(),
      );
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }

  /// Customer Care's current status/resolution for this user's case (the
  /// reply returns into the same ASKODOX conversation). Null when
  /// unavailable -- never a guessed status.
  Future<Map<String, Object?>?> caseStatus(String caseId, {String? authToken}) async {
    if (authToken == null || authToken.isEmpty) return null;
    final client = _client ?? askodoxKeptHttp;
    try {
      final response = await client.get(
        Uri.parse('$_baseUrl/api/in-app/support/cases/$caseId'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $authToken'},
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }

  /// The customer's answer to ASKODOX Support on the same case (a resolved
  /// case reopens). Returns the updated case, or null when it failed.
  Future<Map<String, Object?>?> reply(String caseId, String message, {String? authToken}) async {
    if (authToken == null || authToken.isEmpty || message.trim().isEmpty) return null;
    final client = _client ?? askodoxKeptHttp;
    try {
      final response = await client.post(
        Uri.parse('$_baseUrl/api/in-app/support/cases/$caseId/reply'),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $authToken',
        },
        body: jsonEncode({'message': message.trim()}),
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }
}
