import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:podx/app.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/app_restart.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/i18n/app_words.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/share/small_photo.dart';
import 'package:podx/core/share/too_big.dart';
import 'package:podx/core/storage/own_files.dart';
import 'package:podx/features/catalog/application/conversation_turn_store.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/application/history_files.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/data/seen_before.dart';
import 'package:podx/features/steps/presentation/dues_steps_screen.dart';
import 'package:podx/features/steps/presentation/report_steps_screens.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:podx/services/reply_speech_service.dart';
import 'package:podx/shared/widgets/net_picture.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Full audit 2026-12-28: what a person sees while waiting, and the big things on the phone.

const _old = 'askodox.conversation_archive.v1';
const _me = 'app-phone-one', _other = 'app-phone-two';

AskodoxConversationSnapshot _chat(String id, DateTime at, {String? words, Map<String, Object?>? data}) => AskodoxConversationSnapshot(
    id: id,
    title: words ?? 'chat $id',
    updatedAt: at,
    status: AskodoxConversationStatus.active,
    data: data ?? {'turns': [{'text': words ?? 'words of $id', 'isUser': true}]});

final _day = DateTime(2026, 12, 1, 10);

class _Server implements AskodoxHistoryBackup {
  _Server([Iterable<AskodoxConversationSnapshot> chats = const []]) : there = {for (final c in chats) c.id: c};
  final Map<String, AskodoxConversationSnapshot> there;
  final pushed = <String>[], pulled = <String>[];
  bool net = true;
  Future<void>? slow;

  @override
  bool get canSend => true;
  @override
  Future<bool> push(AskodoxConversationSnapshot s) async {
    if (!net) return false;
    await slow;
    pushed.add(s.id);
    there[s.id] = s;
    return true;
  }

  @override
  Future<({Map<String, DateTime> known, List<AskodoxConversationSnapshot> all})?> known() async =>
      net ? (known: {for (final c in there.values) c.id: c.updatedAt}, all: const <AskodoxConversationSnapshot>[]) : null;
  @override
  Future<List<AskodoxConversationSnapshot>?> pull(List<String> ids) async {
    pulled.addAll(ids);
    return [for (final id in ids) there[id]!];
  }
}

/// Answers every GET of [at] when it is let go; everything else is refused.
class _Net implements ApiClient {
  _Net([this.at = '/dues']);
  final String at;
  final answers = <Object?>[];
  final waiting = <Completer<void>>[];
  bool wait = false;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (wait) {
      final c = Completer<void>();
      waiting.add(c);
      await c.future;
    }
    if (!path.split('?').first.endsWith(at)) return ApiError<T>(const ApiFailure(ApiFailureType.notFound, statusCode: 404));
    final a = answers.length > 1 ? answers.removeAt(0) : answers.first;
    if (a is ApiFailure) return ApiError<T>(a);
    return ApiSuccess<T>(a as T);
  }

  int posted = 0;
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    posted++;
    return ApiSuccess<T>(<String, Object?>{} as T);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// `/api/me/conversations` as the server answers it; not [today] = the one that does not know `known` and `ids` yet.
class _Chats implements ApiClient {
  _Chats(this.chats, {required this.today});
  final List<AskodoxConversationSnapshot> chats;
  final bool today;
  final asked = <String>[];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add(path.split('?').last);
    final ids = Uri.parse(path).queryParameters['ids']?.split(',');
    final Map<String, Object?> out = today && path.contains('known=1')
        ? {'known': [for (final c in chats) {'id': c.id, 'updated_at': c.updatedAt.toIso8601String()}]}
        : {'conversations': [for (final c in chats) if (!today || ids!.contains(c.id)) c.toJson()]};
    return ApiSuccess<T>(out as T);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Picks implements AskodoxMediaPicker {
  _Picks(this.files);
  final List<ChatAttachment> files;
  @override
  Future<List<ChatAttachment>> pick(String source) async => files;
}

class _In extends AuthController {
  _In(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: _me, role: UserRole.buyer, displayName: 'Test'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

/// The phone's own file chooser: always this one file.
class _Files extends FilePickerPlatform {
  _Files(this.file);
  final File file;
  @override
  Future<List<PlatformFile>> pickFiles(
          {String? dialogTitle,
          String? initialDirectory,
          FileType type = FileType.any,
          List<String>? allowedExtensions,
          Function(FilePickerStatus)? onFileLoading,
          int compressionQuality = 0,
          AndroidOptions androidOptions = const AndroidOptions(),
          DarwinOptions darwinOptions = const DarwinOptions(),
          WindowsOptions windowsOptions = const WindowsOptions(),
          LinuxOptions linuxOptions = const LinuxOptions(),
          WebOptions webOptions = const WebOptions()}) async =>
      [_OneFile(file)];
}

final class _OneFile extends PlatformFile {
  _OneFile(this.file);
  final File file;
  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  int? lengthSync() => null;
  @override
  Future<int> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Set<State> _statesUnder(Element top) {
  final out = <State>{};
  void look(Element e) {
    if (e is StatefulElement) out.add(e.state);
    e.visitChildren(look);
  }

  look(top);
  return out;
}

/// No server at all.
class _NoNet implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation i) => Future.value(const ApiError<Map<String, Object?>>(ApiFailure(ApiFailureType.network)));
}

void main() {
  late Directory phone;
  final files = AskodoxHistoryFiles.instance;
  final made = <AskodoxConversationArchive>[];
  AskodoxConversationArchive archive([AskodoxHistoryBackup? server]) {
    final a = AskodoxConversationArchive(backup: server);
    made.add(a);
    return a;
  }

  List<String> disk() => !phone.existsSync()
      ? []
      : ([
          for (final f in phone.listSync(recursive: true))
            if (f is File) f.path.substring(phone.path.length + 1),
        ]..sort());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    phone = Directory.systemTemp.createTempSync('askodox_look');
    askodoxFilesForTest = phone;
    AskodoxPictures.kept.forgetFolder();
    AskodoxKeptLines.kept.forgetFolder();
  });
  tearDown(() async {
    for (final a in made) {
      a.dispose();
    }
    made.clear();
    askodoxFilesForTest = null;
    phone.deleteSync(recursive: true);
  });

  Future<SharedPreferences> settings() => SharedPreferences.getInstance();

  group('History: one file per chat (APPSPEED-6, SPACE-13)', () {
    test('the settings hold nothing of a chat; a save writes that chat only', () async {
      final a = archive();
      await a.save(_chat('one', _day));
      await a.save(_chat('two', _day.add(const Duration(hours: 1))));
      final one = File('${phone.path}/askodox_chats/now/one.json');
      final before = one.lastModifiedSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await a.save(_chat('two', _day.add(const Duration(hours: 2)), words: 'changed'));
      expect((await settings()).getKeys(), {'askodox.conversation_current.v1'}, reason: 'the settings file stays small');
      expect(one.lastModifiedSync(), before, reason: 'the other chat was not written again');
      expect(disk(), ['askodox_chats/now/list.json', 'askodox_chats/now/one.json', 'askodox_chats/now/two.json']);

      final next = archive();
      await next.ready();
      expect([for (final c in next.state) c.title], ['changed', 'chat one']);
      expect(next.byId('two')!.data, isEmpty, reason: 'the list is light, a chat is read when it is opened');
      expect((await next.open('two'))!.data['turns'], [
        {'text': 'changed', 'isUser': true}
      ]);
      expect(await next.open('nobody'), isNull);
    });

    test('the one old text is moved over once and no chat is lost', () async {
      final old = [for (var i = 0; i < 50; i++) _chat('c$i', _day.subtract(Duration(hours: i)), words: 'పాత చాట్ $i')];
      SharedPreferences.setMockInitialValues({_old: jsonEncode([for (final c in old) c.toJson()]), 'askodox.locale': 'te'});
      final a = archive();
      await a.ready();
      expect(a.state.length, 50, reason: 'seen at once, before the files are written');
      expect((await a.open('c49'))!.data, old.last.data, reason: 'and can be opened at once');
      await a.moved;
      final prefs = await settings();
      expect(prefs.containsKey(_old), isFalse);
      expect(prefs.getString('askodox.locale'), 'te');
      final next = archive();
      await next.ready();
      expect([for (final c in next.state) c.title], [for (final c in old) c.title]);
      for (final c in old) {
        expect((await next.open(c.id))!.toJson(), c.toJson());
      }
    });

    test('the disk refuses: the old text stays and the chats are still there at the next start', () async {
      final text = jsonEncode([_chat('a', _day).toJson(), _chat('b', _day).toJson()]);
      SharedPreferences.setMockInitialValues({_old: text});
      File('${phone.path}/askodox_chats').writeAsStringSync('in the way'); // no folder can be made here
      final a = archive();
      await a.ready();
      await a.moved;
      expect(a.state.length, 2);
      expect((await a.open('b'))!.data, isNotEmpty);
      expect((await settings()).getString(_old), text, reason: 'never taken away before the files are written');
      File('${phone.path}/askodox_chats').deleteSync();
      final next = archive();
      await next.ready();
      await next.moved;
      expect(next.state.length, 2);
      expect((await settings()).containsKey(_old), isFalse);
    });

    test('killed between the chat and the list: the chat is found again; more than 50: the oldest file goes', () async {
      final a = archive();
      for (var i = 0; i < 52; i++) {
        await a.save(_chat('c$i', _day.add(Duration(minutes: i))));
      }
      expect(a.state.length, 50);
      expect(disk().where((f) => RegExp(r'/c\d+\.json$').hasMatch(f)).length, 50);
      File('${phone.path}/askodox_chats/now/list.json').writeAsStringSync('[{"id":"c51","title":"chat c51","upd');
      final next = archive();
      await next.ready();
      expect(next.state.first.id, 'c51');
      expect(next.state.length, 50);
    });

    test('sign-out puts the chats away, the next number sees none, the same number gets them back', () async {
      final prefs = await settings();
      final a = archive();
      await a.save(_chat('mine', _day));
      await askodoxStashAccountData(prefs, _me);
      await a.save(_chat('late', _day.add(const Duration(hours: 1)))); // an answer that came after the sign-out
      expect(disk().where((f) => f.startsWith('askodox_chats/now')), isEmpty);

      final guest = archive();
      await guest.ready();
      expect(guest.state, isEmpty);
      expect(await askodoxRestoreAccountData(prefs, _other), isFalse);
      await guest.save(_chat('theirs', _day));
      await askodoxStashAccountData(prefs, _other);

      expect(await askodoxRestoreAccountData(prefs, _me), isTrue);
      final back = archive();
      await back.ready();
      expect([for (final c in back.state) c.id], ['mine']);
      expect((await back.open('mine'))!.data, isNotEmpty);

      await files.putAway(null);
      expect(disk().where((f) => f.endsWith('.json')), isEmpty, reason: 'delete account: nothing stays, of nobody');
    });

    test('a guest leaves nothing; only the last three numbers are kept; old texts of other numbers leave the settings', () async {
      SharedPreferences.setMockInitialValues({
        'askodox.stash.$_other.$_old': jsonEncode([_chat('theirs', _day).toJson()]),
        'askodox.stash.accounts': [_other],
      });
      final prefs = await settings();
      final a = archive();
      await a.ready();
      await a.moved;
      expect(prefs.getKeys().where((k) => k.contains(_old)), isEmpty);
      expect(a.state, isEmpty, reason: 'another number: never shown');
      await a.save(_chat('guest', _day));
      await askodoxStashAccountData(prefs, null);
      expect(disk().where((f) => f.contains('guest')), isEmpty);
      expect(await askodoxRestoreAccountData(prefs, _other), isTrue);
      final back = archive();
      await back.ready();
      expect(back.state.single.id, 'theirs');
      for (final id in [_other, 'a2', 'a3', 'a4']) {
        await askodoxStashAccountData(prefs, id);
        await archive().save(_chat('of-$id', _day));
      }
      expect(disk().where((f) => f.contains('theirs')), isEmpty, reason: 'the fourth number pushed the first one out');
    });

    test('an old text of a number that signed out never goes over the newer words that were laid aside since', () async {
      final prefs = await settings();
      await archive().save(_chat('a', _day.add(const Duration(hours: 1)), words: 'the newer words'));
      await askodoxStashAccountData(prefs, _me);
      await prefs.setString('askodox.stash.$_me.$_old', jsonEncode([_chat('a', _day, words: 'the older words').toJson()]));
      final guest = archive();
      await guest.ready();
      await guest.moved;
      await askodoxRestoreAccountData(prefs, _me);
      final back = archive();
      await back.ready();
      expect('${(await back.open('a'))!.data}', contains('the newer words'));
    });

    test('somebody signs in while the chat page is alive: their chats appear', () async {
      final prefs = await settings();
      await archive().save(_chat('mine', _day));
      await askodoxStashAccountData(prefs, _me);
      final a = archive(_Server([_chat('far', _day.add(const Duration(hours: 1)))]));
      await a.save(_chat('asked-as-guest', _day.add(const Duration(hours: 2))));
      await askodoxRestoreAccountData(prefs, _me);
      await a.signedIn();
      expect([for (final c in a.state) c.id], ['asked-as-guest', 'far', 'mine']);
    });

    test('the turns of the chat on the screen are a file too, and an answer after a sign-out writes nothing', () async {
      final store = ConversationTurnStore(time: files.time);
      SharedPreferences.setMockInitialValues({
        'askodox.active_conversation_turns.v1': '[{"text":"old","isUser":true}]',
      });
      expect((await store.load()).single.text, 'old');
      await store.save(const [ConversationTurnRecord(text: 'new', isUser: true)]);
      expect((await settings()).getKeys(), isEmpty);
      expect((await store.load()).single.text, 'new');
      await askodoxStashAccountData(await settings(), _me);
      await store.save(const [ConversationTurnRecord(text: 'late', isUser: false)]);
      expect(await ConversationTurnStore(time: files.time).load(), isEmpty);
      expect((await settings()).containsKey('askodox.active_conversation_turns.v1'), isFalse);
    });
  });

  group('History and the server (DT-06)', () {
    test('a start asks for the times and brings only what is missing or newer; only what is new goes up', () async {
      final server = _Server([
        for (var i = 0; i < 30; i++) _chat('c$i', _day.add(Duration(minutes: i))),
      ]);
      final first = archive(server);
      await first.restore();
      expect(first.state.length, 30);
      expect(server.pulled.length, 30);
      server.pulled.clear();
      server.pushed.clear();

      server.there['c3'] = _chat('c3', _day.add(const Duration(hours: 5)), words: 'changed on the other phone');
      final a = archive(server);
      await a.save(_chat('here', _day.add(const Duration(hours: 6))));
      expect(server.pushed, isEmpty, reason: 'several turns go up once');
      await a.restore();
      expect(server.pulled, ['c3']);
      expect(server.pushed, ['here']);
      expect((await a.open('c3'))!.title, 'changed on the other phone');
    });

    test('what is said while an earlier chat is still going up goes up right after it', () async {
      final line = Completer<void>();
      final server = _Server()..slow = line.future;
      final a = archive(server);
      await a.save(_chat('long', _day));
      final going = a.sendNow();
      await a.save(_chat('next', _day.add(const Duration(minutes: 1))));
      unawaited(a.sendNow()); // its own 20 seconds are over while the first one is still on its way
      line.complete();
      await going;
      expect(server.pushed, ['long', 'next']);
    });

    test('no net: it goes at the next start', () async {
      final server = _Server()..net = false;
      final a = archive(server);
      await a.save(_chat('one', _day));
      await a.sendNow();
      expect(server.pushed, isEmpty);
      server.net = true;
      await archive(server).restore();
      expect(server.pushed, ['one']);
    });

    test('the server of today gives the times first, the one before it all chats at once: both bring the same', () async {
      final chats = [_chat('a', _day), _chat('b', _day.add(const Duration(hours: 1)))];
      for (final today in [true, false]) {
        final net = _Chats(chats, today: today);
        final a = archive(ApiHistoryBackup(() => net, () => 'real-token'));
        await a.restore();
        expect([for (final c in a.state) c.id], ['b', 'a']);
        expect((await a.open('a'))!.data, isNotEmpty);
        expect(net.asked, today ? ['known=1', 'ids=b,a'] : ['known=1']);
        await files.putAway(null);
      }
    });

    test('a chat too big for the server goes without its oldest result cards; the phone keeps it whole', () {
      final card = {'dealId': 'd', 'matches': [for (var i = 0; i < 60; i++) {'title': 'మిక్సర్ గ్రైండర్ $i' * 20}]};
      final big = _chat('big', _day, data: {
        'turns': [{'text': 'first words', 'isUser': true}],
        'results': {for (var i = 1; i < 40; i += 2) '$i': card},
      }).toJson();
      expect(utf8.encode(jsonEncode(big)).length, greaterThan(400000));
      final sent = askodoxHistoryForServer(big)!;
      expect(utf8.encode(jsonEncode(sent)).length, lessThan(400000));
      final data = sent['data'] as Map;
      expect(data['turns'], (big['data'] as Map)['turns']);
      expect((data['results'] as Map).keys, contains('39'), reason: 'the newest cards stay');
      expect((data['results'] as Map).keys, isNot(contains('1')));
      expect(((big['data'] as Map)['results'] as Map).length, 20, reason: 'the copy on the phone is not touched');
      final words = _chat('w', _day, data: {'turns': [{'text': 'x' * 500000, 'isUser': true}]}).toJson();
      expect(askodoxHistoryForServer(words), isNull);
    });
  });

  /// Written behind the caller's back: a moment later it is there (a busy test machine needed more than 60 ms, 2026-12-29).
  Future<void> soon() => Future<void>.delayed(const Duration(milliseconds: 800));

  group('Pictures stay on the phone (APPSPEED-7, DT-04, DT-12)', () {
    const at = 'https://x.test/api/pos/shops/s1/photo/p1?v=1';
    late List<Uri> asked;
    Uint8List? answer;
    final real = AskodoxPictures.fetch;
    setUp(() {
      asked = [];
      answer = Uint8List.fromList(List.filled(2000, 7));
      AskodoxPictures.fetch = (uri, _) async {
        asked.add(uri);
        return answer;
      };
    });
    tearDown(() => AskodoxPictures.fetch = real);

    test('downloaded once, there after the app was closed and without net; two tiles of one photo ask once', () async {
      final both = await Future.wait([AskodoxPictures.bytes(at), AskodoxPictures.bytes(at)]);
      expect(both.first, answer);
      await soon();
      AskodoxPictures.kept.forgetFolder(); // the app was closed
      answer = null; // no net
      expect((await AskodoxPictures.bytes(at)).length, 2000);
      expect(asked, hasLength(1));
      expect(() => AskodoxPictures.bytes('$at&v=2'), throwsStateError, reason: 'a new photo has a new address');
    });

    test('a photo that did not come is not remembered as "no photo"', () async {
      final came = answer;
      answer = null;
      await expectLater(AskodoxPictures.bytes(at), throwsStateError);
      answer = came;
      expect(await AskodoxPictures.bytes(at), came);
    });

    test('never more than its room; what was not seen for the longest goes; a sign-out takes all of them', () async {
      final small = AskodoxKeptFiles('askodox_try', most: 10000);
      for (var i = 0; i < 6; i++) {
        await small.write('p$i', Uint8List(2000));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await small.read('p0'), isNull);
      expect(await small.read('p5'), isNotNull);
      final size = Directory('${phone.path}/askodox_try').listSync().fold<int>(0, (n, f) => n + f.statSync().size);
      expect(size, lessThanOrEqualTo(10000));

      await AskodoxPictures.bytes(at);
      await soon();
      expect(disk().where((f) => f.startsWith('askodox_pictures/')), hasLength(1));
      await askodoxStashAccountData(await settings(), _me);
      await soon();
      expect(disk().where((f) => f.startsWith('askodox_pictures/')), isEmpty);
    });

    test('a photo taken again is seen: only an address with its own number is kept for ever', () {
      expect(AskodoxPictures.fresh(at), isNull);
      expect(AskodoxPictures.fresh('https://x.test/api/catalog/photos/7'), const Duration(hours: 1));
      expect(AskodoxPictures.fresh('https://x.test/api/pos/shops/s1/photo/product/p1?v='), const Duration(hours: 1));
      expect(AskodoxPictures.fresh('https://store.test/big.jpg'), const Duration(days: 1));
    });

    test('a page of words that came instead of the picture is not kept as one', () async {
      AskodoxPictures.fetch = real;
      addTearDown(() => AskodoxPictures.client = null);
      AskodoxPictures.client = MockClient((_) async => http.Response('<html>sign in</html>', 200, headers: {'content-type': 'text/html'}));
      await expectLater(AskodoxPictures.bytes(at), throwsStateError);
      AskodoxPictures.client =
          MockClient((_) async => http.Response.bytes(List.filled(2000, 7), 200, headers: {'content-type': 'image/jpeg'}));
      expect((await AskodoxPictures.bytes(at)).length, 2000);
    });

    test('our small tiles ask for the small copy; others and large ones are asked as they are', () {
      expect(askodoxSmallPicture(at, 160, 160), contains('w=240'));
      expect(askodoxSmallPicture(at, 160, 160), contains('v=1'));
      expect(askodoxSmallPicture(at, 1080, null), at);
      expect(askodoxSmallPicture('https://store.test/big.jpg', 160, 160), 'https://store.test/big.jpg');
    });

    test('opened at the size of its box, never larger than it is', () {
      final box = const AskodoxKeptPicture(at, w: 160, h: 160).size(1600, 1200);
      expect((box.width, box.height), (213, 160));
      final tiny = const AskodoxKeptPicture(at, w: 160, h: 160).size(100, 80);
      expect((tiny.width, tiny.height), (100, 80));
    });
  });

  group('The app\'s own spoken lines are heard again without the net', () {
    late int asked;
    var id = 'voice-one', model = 'eleven_v4';
    ReplySpeechService speech() => ReplySpeechService(client: MockClient((r) async {
          asked++;
          return http.Response.bytes(Uint8List.fromList(List.filled(900, asked)), 200,
              headers: {'x-askodox-tts-model': model, 'x-askodox-tts-voice': 'automatic', 'x-askodox-tts-voice-id': id});
        }));
    Future<Uint8List?> say(String text, {String purpose = 'guide'}) async {
      final out = await speech().sarvamAudio(text, locale: 'te', purpose: purpose);
      await soon();
      return out;
    }

    setUp(() async {
      asked = 0;
      id = 'voice-one';
      model = 'eleven_v4';
      await AskodoxKeptLines.forget();
    });

    test('a guide line comes down once; a free answer is never kept', () async {
      final first = await say('ఇక్కడ పేరు రాయండి');
      expect(await say('ఇక్కడ పేరు రాయండి'), first);
      expect(asked, 1);
      await say('మీ ప్రశ్నకు జవాబు', purpose: '');
      await say('మీ ప్రశ్నకు జవాబు', purpose: '');
      expect(asked, 3);
    });

    test('another voice at the server: the old lines are not played any more', () async {
      await say('ఇక్కడ పేరు రాయండి');
      id = 'voice-two';
      await say('ఏదో ఒక జవాబు', purpose: '');
      await say('ఇక్కడ పేరు రాయండి');
      expect(asked, 3);
    });

    test('a stand-in voice is not kept; a sign-out takes the lines away', () async {
      model = 'bulbul:v3';
      await say('ఇక్కడ పేరు రాయండి');
      model = 'eleven_v4';
      await say('ఇక్కడ పేరు రాయండి');
      expect(asked, 2);
      askodoxForgetKept();
      await soon();
      await say('ఇక్కడ పేరు రాయండి');
      expect(asked, 3);
    });
  });

  group('The words of the screen language live in one file, not in the settings (SPACE-13)', () {
    late Directory folder;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('askodox_words');
      askodoxFilesForTest = folder;
      askodoxAppWordsOn = true;
      askodoxSetWordsForTest('', const {});
    });
    tearDown(() {
      askodoxFilesForTest = null;
      askodoxAppWordsOn = false;
      askodoxSetWordsForTest('', const {});
      folder.deleteSync(recursive: true);
    });
    Map<String, Object?> body(Map<String, String> words) => {'words': words, 'done': 1, 'total': 1};
    List<String> files() => [for (final f in folder.listSync(recursive: true).whereType<File>()) f.uri.pathSegments.last]..sort();

    test('what an older build left in the settings moves out, all languages, and is read without the net', () async {
      SharedPreferences.setMockInitialValues({
        'askodox.appwords.v1.hi': jsonEncode({'Yes': 'हाँ'}),
        'askodox.appwords.v1.ta': jsonEncode({'Yes': 'ஆம்'}),
        'askodox.other': 'stays',
      });
      await askodoxLoadAppWords('hi', (_) async => null);
      expect(askodoxWordsFor('Yes'), 'हाँ');
      expect(files(), ['hi.json']);
      expect((await SharedPreferences.getInstance()).getKeys(), {'askodox.other'});
      askodoxSetWordsForTest('', const {});
      await askodoxLoadAppWords('hi', (_) async => null);
      expect(askodoxWordsFor('Yes'), 'हाँ', reason: 'from the file, no net');
    });

    test('a Telugu or an English screen takes them out of the settings too; they are there when that language comes back', () async {
      SharedPreferences.setMockInitialValues({
        'askodox.appwords.v1.hi': jsonEncode({'Yes': 'हाँ'}),
      });
      await askodoxLoadAppWords('te', (_) async => null);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      await askodoxLoadAppWords('hi', (_) async => null);
      expect(askodoxWordsFor('Yes'), 'हाँ');
    });

    test('another language takes the place of the one before, only when its words are here', () async {
      SharedPreferences.setMockInitialValues({});
      await askodoxLoadAppWords('hi', (_) async => body({'Yes': 'हाँ'}));
      await askodoxLoadAppWords('ta', (_) async => null);
      expect(files(), ['hi.json'], reason: 'nothing came: the words that are here stay');
      await askodoxLoadAppWords('ta', (_) async => body({'Yes': 'ஆம்'}));
      expect(askodoxWordsFor('Yes'), 'ஆம்');
      expect(files(), ['ta.json']);
    });

    test('a build without files keeps them in the settings as before', () async {
      askodoxFilesForTest = null;
      SharedPreferences.setMockInitialValues({'askodox.appwords.v1.ta': '{}'});
      await askodoxLoadAppWords('hi', (_) async => body({'Yes': 'हाँ'}));
      expect((await SharedPreferences.getInstance()).getKeys(), {'askodox.appwords.v1.hi'});
    });
  });

  testWidgets('a sign-out starts the app anew: nothing of the last account is carried over', (tester) async {
    askodoxFilesForTest = null; // a real disk never answers inside fake time
    await tester.pumpWidget(AskodoxAppRestart(overrides: [
      apiClientProvider.overrideWithValue(_NoNet()),
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      authSessionProvider.overrideWith((ref) => _In(ref.watch(sessionManagerProvider))),
    ], child: const PodxApp()));
    Future<void> frames() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await frames();
    Set<State> alive() => {for (final e in find.byType(MaterialApp).evaluate()) ..._statesUnder(e)};
    final before = alive();
    expect(before, isNotEmpty);
    expect(AskodoxAppRestart.restart(tester.element(find.byType(MaterialApp))), isTrue);
    await frames();
    expect(alive().intersection(before), isEmpty, reason: 'the bar with the last words, the open sheets, the pages');
    expect(askodoxMessengerKey.currentState, isNotNull, reason: 'the app can still say its line');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  group('A page that waits shows its shape (APPSPEED-8)', () {
    Widget at(Widget child) => MaterialApp(home: Scaffold(body: child));

    testWidgets('it fills a page, stands in a list, a dialog and a small place, and keeps still', (tester) async {
      await tester.pumpWidget(at(const AskodoxPageLoading()));
      expect(tester.getSize(find.byType(AskodoxPageLoading)).height, greaterThan(500));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(at(ListView(children: const [Text('above'), Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading())])));
      expect(tester.getSize(find.byType(AskodoxPageLoading)).height, 204);
      await tester.pumpWidget(at(const AlertDialog(content: AskodoxPageLoading())));
      await tester.pumpWidget(at(const Row(children: [SizedBox(width: 30, height: 20, child: AskodoxPageLoading())])));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a screen reader hears that the page is coming', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(at(const AskodoxPageLoading()));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      handle.dispose();
    });

    test('no page goes back to the bare wheel or to a picture that is not kept', () {
      const wheels = {
        // A hop, a camera, a video, a sensor, the sign-in gate: not a page of rows.
        'lib/config/router/old_shop_pages.dart', 'lib/features/auth/presentation/onboarding_screen.dart',
        'lib/features/home/presentation/chat_first_home_host.dart', 'lib/features/steps/presentation/live_face_screen.dart',
        'lib/features/cash_count/cash_live_screen.dart', 'lib/features/pos/presentation/live_scan_screen.dart',
        'lib/features/smart_tools/presentation/sensor_tools_screen.dart',
      };
      final works = RegExp(r'_busy|_reading|_asking|_connecting|\.busy|looking|isInitialized');
      final bare = <String>[], loose = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final path = f.path;
        for (final line in f.readAsLinesSync()) {
          if (line.contains('Center(child: CircularProgressIndicator())') && !wheels.contains(path) && !works.hasMatch(line)) bare.add('$path: ${line.trim()}');
          if (RegExp(r'Image\.network\(|NetworkImage\(').hasMatch(line) && path != 'lib/shared/widgets/net_picture.dart' && !line.trimLeft().startsWith('//')) {
            loose.add('$path: ${line.trim()}');
          }
        }
      }
      expect(bare, isEmpty, reason: 'use AskodoxPageLoading (shared/widgets/page_loading.dart)');
      expect(loose, isEmpty, reason: 'use AskodoxNetPicture (shared/widgets/net_picture.dart)');
    });
  });

  group('What was seen last time stands there at once (APPSPEED-8)', () {
    Map<String, Object?> dues(int paise) => {
          'total_paise': paise,
          'people': [
            {'name': 'Ravi', 'last4': '0001', 'due_paise': paise, 'bills': <Object?>[]}
          ]
        };
    test('the older list first, then the new one; never over a page that already shows something', () async {
      final repo = AskodoxPosRepository(_Net(), authToken: 't');
      final shown = <String>[];
      Future<bool> open(String answer, {bool empty = true, bool net = true}) => askodoxSeenBefore<String>(repo, 's1', 'bills',
          () async => net ? answer : throw const AskodoxPosException('network'),
          empty: empty, show: (a, {required old}) => shown.add(old ? '$a (old)' : a));
      expect(await open('one'), isTrue);
      expect(shown, ['one']);
      expect(await open('two'), isTrue);
      expect(shown, ['one', 'one (old)', 'two']);
      shown.clear();
      expect(await open('three', empty: false), isTrue);
      expect(shown, ['three']);
      shown.clear();
      expect(await open('', net: false), isFalse, reason: 'no net: the last list stays, marked as old');
      expect(shown, ['three (old)']);
      shown.clear();
      expect(await open('', net: false, empty: false), isFalse);
      expect(shown, isEmpty);
    });

    test('no right to it any more: the list of before is not kept for the next time', () async {
      final repo = AskodoxPosRepository(_Net(), authToken: 't');
      final shown = <String>[];
      Future<bool> open(Future<String> Function() ask) =>
          askodoxSeenBefore<String>(repo, 's1', 'bills', ask, empty: true, show: (a, {required old}) => shown.add(a));
      Future<String> no() async => throw const AskodoxPosException('permission');
      await open(() async => 'the bills');
      await expectLater(open(no), throwsA(isA<AskodoxPosException>()));
      shown.clear();
      await expectLater(open(no), throwsA(isA<AskodoxPosException>()));
      expect(shown, isEmpty);
    });

    test('a question from before a save is not the answer after it', () async {
      final net = _Net('/desk/orders')..wait = true;
      final repo = AskodoxPosRepository(net, authToken: 't');
      final shown = <String>[];
      Future<bool> look() => askodoxSeenBefore<AskodoxJson>(repo, 's1', 'orders', () => repo.deskOrders('s1'),
          empty: false, show: (a, {required old}) => shown.add('${a['stage']}'));
      net.answers.add({'stage': 'accepted'});
      final poll = look(); // the look of every six seconds is on its way
      await Future<void>.delayed(Duration.zero);
      await repo.deskAdvance('s1', 'o1', 'ready');
      final after = look();
      await Future<void>.delayed(Duration.zero);
      expect(net.waiting, hasLength(2), reason: 'asked anew');
      net.waiting.first.complete();
      await poll;
      net.answers
        ..clear()
        ..add({'stage': 'ready'});
      net.waiting.last.complete();
      await after;
      expect(shown.last, 'ready');
    });

    testWidgets('dues: paid, and the new list does not come: the same due is not taken again', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final list = dues(50000);
      ((list['people']! as List).single as Map)['bills'] = [
        {'id': 'b1', 'number': 'A1', 'local_date': '2026-12-01', 'due_paise': 50000, 'total_paise': 50000}
      ];
      final net = _Net()..answers.add(list);
      await tester.pumpWidget(ProviderScope(
          overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(net, authToken: 't'))],
          child: const MaterialApp(home: AskodoxDuesStepsScreen(businessId: 's1'))));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Ravi'));
      await tester.pump();
      net.answers
        ..clear()
        ..add(const ApiFailure(ApiFailureType.network));
      await tester.tap(find.byKey(const Key('askodoxDuesStepsGot')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(net.posted, 1);
      await tester.tap(find.byKey(const Key('askodoxDuesStepsNext')));
      await tester.pump();
      expect(find.byKey(const Key('askodoxSeenBefore')), findsOneWidget, reason: 'the list says that it is an old one');
      await tester.tap(find.text('Ravi'));
      await tester.pump();
      expect(find.byKey(const Key('askodoxDuesStepsGot')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('dues: seen before is said, no money is taken on it, the new amounts take its place', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final net = _Net()..answers.add(dues(50000));
      final repo = AskodoxPosRepository(net, authToken: 't');
      Widget page(Key key) => ProviderScope(
          overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(home: AskodoxDuesStepsScreen(key: key, businessId: 's1')));
      await tester.pumpWidget(page(const ValueKey(1)));
      await tester.pump();
      await tester.pump();
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.byKey(const Key('askodoxSeenBefore')), findsNothing);

      net
        ..wait = true
        ..answers.add(dues(20000));
      await tester.pumpWidget(page(const ValueKey(2)));
      await tester.pump();
      expect(find.byKey(const Key('askodoxSeenBefore')), findsOneWidget);
      await tester.tap(find.text('Ravi'));
      await tester.pump();
      expect(find.textContaining('one moment'), findsOneWidget, reason: 'the keypad waits for the amount as it is now');
      net.answers
        ..clear()
        ..add(dues(20000));
      for (final c in net.waiting) {
        c.complete();
      }
      net.wait = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('askodoxSeenBefore')), findsNothing);
      expect(find.textContaining('200'), findsWidgets);
    });
  });

  testWidgets('an empty page says why and what to do next, for the words and the kind that were asked (APPSPEED-11)', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final net = _Net('/bills')..answers.add(<String, Object?>{'bills': <Object?>[], 'totals': <String, Object?>{}, 'more': false});
    await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(net, authToken: 't'))],
        child: const MaterialApp(home: AskodoxBillHistoryStepsScreen(businessId: 's1'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistoryStepsNone')), findsOneWidget);
    expect(find.textContaining('Look at other days'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsKind-due')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nobody owes you'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxBillHistoryStepsSearch')), 'zzz');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nothing fits these words'), findsOneWidget);
  });

  group('Big photos are made small, big videos are told before they are read (DT-05, DT-13, DT-04)', () {
    Future<Uint8List> png(int w, int h, {bool noise = false}) async {
      final p = img.Image(width: w, height: h, numChannels: 4);
      var seed = 7;
      for (final x in p) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        x
          ..r = noise ? seed & 255 : 200
          ..g = noise ? (seed >> 8) & 255 : 120
          ..b = noise ? (seed >> 16) & 255 : 40
          ..a = x.y < 2 ? 0 : 255;
      }
      return img.encodePng(p);
    }

    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

    test('a paper keeps 2000 points, a tile 480; it is a JPEG; see-through is white', () async {
      final big = await png(3000, 1500);
      final small = (await askodoxSmallPhoto(big, side: askodoxPaperSide))!;
      final read = img.decodeJpg(small)!;
      expect((read.width, read.height), (2000, 1000));
      expect(read.getPixel(1000, 0).r, greaterThan(240), reason: 'white, not black');
      expect(img.decodeJpg((await askodoxSmallPhoto(big, side: 480))!)!.width, 480);
      expect(await askodoxSmallPhoto(Uint8List.fromList(utf8.encode('not a photo'))), isNull);
    });

    test('it goes on getting smaller until it fits what the server keeps', () async {
      final noisy = await png(900, 900, noise: true);
      expect(noisy.length, greaterThan(1 << 20));
      final small = (await askodoxSmallPhoto(noisy, side: 900, most: 300 * 1024))!;
      expect(small.length, lessThanOrEqualTo(300 * 1024));
      expect(await askodoxLightPhoto(Uint8List(10)), hasLength(10), reason: 'a light one is left as it is');
    });

    test('a video over the limit is not read at all', () async {
      var read = false;
      final told = <AskodoxTooBig>[];
      final out = await askodoxReadWithin(null, () async => 70 << 20, () async {
        read = true;
        return Uint8List(1);
      }, 50 << 20, told.add);
      expect((out, read), (null, false));
      expect(told.single.words(false), 'This video is too big. Send a shorter one. (70 / 50 MB)');
      expect(await askodoxReadWithin(null, () async => 5, () async => Uint8List(5), 50, told.add), hasLength(5));
    });

    test('the copy the picker made goes from the phone, read or refused', () async {
      final folder = Directory.systemTemp.createTempSync('askodox_pick');
      askodoxFilesForTest = folder;
      addTearDown(() {
        askodoxFilesForTest = null;
        folder.deleteSync(recursive: true);
      });
      for (final most in [10, 1000]) {
        final f = File('${folder.path}/0f8fad5b-d9cb-469f-a165-70867728950e/shop.mp4')
          ..createSync(recursive: true)
          ..writeAsBytesSync(Uint8List(100));
        final out = await askodoxReadWithin(f.path, f.length, f.readAsBytes, most, (_) {});
        expect(out?.length, most == 10 ? null : 100);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(f.existsSync(), isFalse);
      }
    });

    test('what is printed keeps every point it has; a photo for the chat is made light', () async {
      final before = FilePickerPlatform.instance;
      addTearDown(() => FilePickerPlatform.instance = before);
      final photo = img.encodePng(img.Image(width: 2400, height: 1200)..clear(img.ColorRgb8(200, 80, 10)), level: 0);
      final file = File('${phone.path}/pick/card.png')..createSync(recursive: true);
      FilePickerPlatform.instance = _Files(file);
      file.writeAsBytesSync(photo);
      expect((await const DeviceMediaPicker().pickWithin('files', asItIs: true)).single.bytes, photo);
      await Future<void>.delayed(const Duration(milliseconds: 100)); // the picker's copy goes from the phone
      file
        ..createSync(recursive: true)
        ..writeAsBytesSync(photo);
      final light = (await const DeviceMediaPicker().pick('files')).single;
      expect((light.name, light.mimeType, img.decodeJpg(light.bytes)!.width), ('card.jpg', 'image/jpeg', 2000));
    });

    test('what the app lets through is never refused by the server for its size', () {
      expect((askodoxVideoMost / 3).ceil() * 4, lessThanOrEqualTo(82000000), reason: 'cash count, item video, creator voice');
    });

    test('a page may say it in its own place', () async {
      final told = <AskodoxTooBig>[];
      final files = [ChatAttachment(name: 'a.mp4', bytes: Uint8List(2000)), ChatAttachment(name: 'b.jpg', bytes: Uint8List(2000))];
      final out = await _Picks(files).pickWithin('files', video: 1000, tooBig: told.add);
      expect(out.single.name, 'b.jpg');
      expect(told, hasLength(1));
    });

    testWidgets('without a place of its own the app says it on whatever page is open', (tester) async {
      await tester.pumpWidget(MaterialApp(scaffoldMessengerKey: askodoxMessengerKey, home: const Scaffold(body: Text('page'))));
      await _Picks([ChatAttachment(name: 'a.mp4', bytes: Uint8List(2 << 20))]).pickWithin('video', video: 1 << 20);
      await tester.pump();
      expect(find.byKey(const Key('askodoxTooBig')), findsOneWidget);
    });
  });
}
