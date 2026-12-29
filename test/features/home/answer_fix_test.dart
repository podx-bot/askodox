import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/home/domain/answer_fix.dart';
import 'package:podx/services/in_app_assistant_service.dart';

/// Owner 2026-12-29: a wrong answer is put right in the same chat, by itself.
class _Api implements ApiClient {
  _Api(this.answers);
  final List<Map<String, Object?>?> answers;
  final List<String> paths = [];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    paths.add(path);
    final out = answers.length > 1 ? answers.removeAt(0) : answers.first;
    if (out == null) throw Exception('no net');
    return ApiSuccess<T>(out as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  Future<String?> ask(_Api api, {bool Function()? wanted}) =>
      askodoxAnswerFix(api, 'abc', wanted: wanted ?? () => true, every: Duration.zero, times: 4);

  test('waits, survives a moment without net, then gives the right words', () async {
    final api = _Api([{'state': 'wait'}, null, {'state': 'fixed', 'text': 'సరైనది 552'}]);
    expect(await ask(api), 'సరైనది 552');
    expect(api.paths, List.filled(3, '/api/in-app/answer-check/abc'));
  });

  test('a right answer, a look that never ends and a chat that was left add nothing', () async {
    expect(await ask(_Api([{'state': 'ok'}])), isNull);
    final slow = _Api([{'state': 'wait'}]);
    expect(await ask(slow), isNull);
    expect(slow.paths.length, 4);
    final left = _Api([{'state': 'fixed', 'text': 'x'}]);
    expect(await ask(left, wanted: () => false), isNull);
    expect(left.paths, isEmpty);
  });

  test('the decision carries the id only when the server sent one', () {
    expect(InAppAssistantDecision.fromJson({'reply': 'x', 'check_id': ' a1 '}).checkId, 'a1');
    expect(InAppAssistantDecision.fromJson({'reply': 'x'}).checkId, '');
  });
}
