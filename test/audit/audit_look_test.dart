import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/storage/own_files.dart';
import 'package:podx/features/catalog/application/conversation_turn_store.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/application/history_files.dart';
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

  @override
  bool get canSend => true;
  @override
  Future<bool> push(AskodoxConversationSnapshot s) async {
    if (!net) return false;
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

      await files.forget();
      expect(disk(), isEmpty, reason: 'delete account: nothing stays, of nobody');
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
}
