// A video goes up as the file it is (audit 2026-12-28, DT-05): it was text inside JSON, a third larger, and three times in the
// phone's memory. Pushed through the real client, the real repository and the real chat service; only the wire is a fake.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/api/file_upload.dart';
import 'package:podx/features/creator_camera/auto_dub_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/services/chat_attachment_service.dart';

class _Sent {
  _Sent(this.request, this.body, this.biggestPiece);
  final http.BaseRequest request;
  final Uint8List body;
  final int biggestPiece;
  String get path => request.url.path;
  bool get isForm => '${request.headers['content-type']}'.startsWith('multipart/form-data');
  String get letters => latin1.decode(body);
}

class _Wire extends http.BaseClient {
  _Wire(this.answer);
  final (int, Object?) Function(_Sent sent) answer;
  final sent = <_Sent>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final all = BytesBuilder();
    var biggest = 0;
    await for (final piece in request.finalize()) {
      if (piece.length > biggest) biggest = piece.length;
      all.add(piece);
    }
    final it = _Sent(request, all.takeBytes(), biggest);
    sent.add(it);
    final (status, body) = answer(it);
    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
        headers: {'content-type': 'application/json; charset=utf-8'});
  }
}

final _video = Uint8List.fromList([for (var i = 0; i < 300000; i++) (i * 7) % 251]);

bool _holdsVideo(_Sent s) {
  final at = s.letters.indexOf('\r\n\r\n', s.letters.indexOf('name="file"')) + 4;
  for (var i = 0; i < _video.length; i++) {
    if (s.body[at + i] != _video[i]) return false;
  }
  return true;
}

RestApiClient _client(_Wire wire) => RestApiClient(baseUrl: Uri.parse('https://api.test'), httpClient: wire);
const _notThere = (404, {'detail': 'Not Found'});

void main() {
  tearDown(() => askodoxSessionRenewer = null);

  test('from the disk, piece by piece, with its fields; the server\'s JSON comes back', () async {
    final dir = Directory.systemTemp.createTempSync('askodox-upload-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/v.mp4')..writeAsBytesSync(_video);
    final wire = _Wire((_) => (200, {'total': 5}));
    final out = await _client(wire).sendFile<Object?>('/api/x/file',
        file: AskodoxUpload.path(file.path), fields: {'mime': 'video/mp4'}, options: const ApiRequestOptions(authToken: 't'));
    expect((out as ApiSuccess<Object?>).data, {'total': 5});
    final one = wire.sent.single;
    expect(one.isForm, isTrue);
    expect(one.request.headers['Authorization'], 'Bearer t');
    expect(one.letters, contains('name="mime"'));
    expect(_holdsVideo(one), isTrue);
    expect(one.biggestPiece, lessThanOrEqualTo(64 * 1024), reason: 'never the whole video at once');
    expect(one.body.length, lessThan(_video.length + 1000), reason: 'no text form of it');
  });

  test('a session that ran out is renewed and the whole file goes once more', () async {
    askodoxSessionRenewer = (old) async => 'new';
    final wire = _Wire((s) => s.request.headers['Authorization'] == 'Bearer new' ? (200, {'ok': true}) : (401, {'detail': 'expired'}));
    final out = await _client(wire).sendFile<Object?>('/api/x/file',
        file: AskodoxUpload.bytes(_video), options: const ApiRequestOptions(authToken: 'old'));
    expect(out, isA<ApiSuccess<Object?>>());
    expect(wire.sent.length, 2);
    expect(wire.sent.every(_holdsVideo), isTrue);
  });

  test('the shop video, the cash video and the camera study go as files, with what the pages read back', () async {
    final wire = _Wire((s) => (200, {'path': s.path}));
    final repo = AskodoxPosRepository(_client(wire), authToken: 't');
    final clip = ChatAttachment(name: 'v.mp4', bytes: _video, mimeType: 'video/mp4').upload;
    for (final (ask, path) in [
      (() => repo.deskMenuVideo('b1', clip), '/api/pos/businesses/b1/desk/menu/video/file'),
      (() => repo.cashCountVideo(clip), '/api/me/cash-count/video/file'),
      (() => repo.cameraStudyClip('b1', 's1', clip), '/api/pos/businesses/b1/camera-study/s1/clip'),
    ]) {
      expect((await ask())['path'], path);
      expect(wire.sent.last.isForm && _holdsVideo(wire.sent.last), isTrue);
    }
    expect(wire.sent.length, 3);
  });

  test('an older server without the door: asked there once, then the old way, now and for the rest of the day', () async {
    final wire = _Wire((s) => s.isForm ? _notThere : (200, {'items': <Object?>[]}));
    final repo = AskodoxPosRepository(_client(wire), authToken: 't');
    final clip = AskodoxUpload.bytes(_video, mime: 'video/webm');
    await repo.deskMenuVideo('older', clip);
    await repo.deskMenuVideo('older', clip);
    expect([for (final s in wire.sent) s.path.split('/older').last],
        ['/desk/menu/video/file', '/desk/menu/video', '/desk/menu/video']);
    final old = jsonDecode(utf8.decode(wire.sent.last.body)) as Map;
    expect(old['mime'], 'video/webm');
    expect(base64Decode(old['data'] as String), _video);
  });

  test('"this shop is not there" and "too big" are answers, never a reason to send it a second time', () async {
    for (final (status, body, code) in [
      (404, {'detail': {'code': 'not_found', 'message': 'No such business.'}}, 'not_found'),
      (413, {'detail': 'VIDEO_TOO_LARGE'}, ''),
    ]) {
      final wire = _Wire((_) => (status, body));
      final repo = AskodoxPosRepository(_client(wire), authToken: 't');
      await expectLater(repo.deskMenuVideo('b$status', AskodoxUpload.bytes(_video)),
          throwsA(isA<AskodoxPosException>().having((e) => e.code, 'code', code)));
      expect(wire.sent.length, 1);
    }
  });

  test('chat: a video goes as a file, a small photo inside the question', () async {
    final wire = _Wire((s) => (200, {'attachment': {'id': 'a1', 'kind': 'video'}, 'facts': 'a flat tyre', 'analysis': {}}));
    final chat = ApiChatAttachmentService(_client(wire));
    final video = await chat.analyze(ChatAttachment(name: 'టైర్.mp4', bytes: _video), userText: 'ఇది చూడు', language: 'te');
    expect(video.facts, 'a flat tyre');
    expect(wire.sent.single.path, '/api/attachments/analyze/file');
    expect(_holdsVideo(wire.sent.single), isTrue);
    for (final field in ['filename', 'mime_type', 'user_text', 'language', 'conversation_id']) {
      expect(wire.sent.single.letters, contains('name="$field"'));
    }
    await chat.analyze(ChatAttachment(name: 'p.jpg', bytes: Uint8List(2000)), userText: '', language: 'te');
    expect(wire.sent.last.path, '/api/attachments/analyze');
    expect(wire.sent.last.isForm, isFalse);
  });

  test('auto dub: the draft is asked with the file from the disk; what went wrong keeps its own words', () async {
    final dir = Directory.systemTemp.createTempSync('askodox-dub-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = (File('${dir.path}/v.mp4')..writeAsBytesSync(_video)).path;
    var answer = (200, {'job': 'j1', 'lines': <Object?>[]} as Object?);
    final wire = _Wire((_) => answer);
    final api = SignedApiClient(_client(wire), 't');
    final (draft, _) = await askodoxDubDraft(api, path, 'te');
    expect(draft?['job'], 'j1');
    expect(wire.sent.single.path, '/api/me/auto-dub/draft/file');
    expect(wire.sent.single.request.headers['Authorization'], 'Bearer t');
    expect(_holdsVideo(wire.sent.single), isTrue);
    answer = (402, {'detail': {'code': 'AI_CREDITS_LOW'}});
    expect(await askodoxDubDraft(api, path, 'te'), (null, 'AI_CREDITS_LOW'));
    answer = (413, {'detail': 'TOO_LARGE'});
    final (_, code) = await askodoxDubDraft(api, path, 'te');
    expect(askodoxDubProblem(code, false), contains('too big'));
  });
}
