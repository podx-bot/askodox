import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Backup implements AskodoxHistoryBackup {
  _Backup(this.remote);
  final List<AskodoxConversationSnapshot> remote;
  final pushed = <String>[];
  @override
  bool get canSend => true;
  @override
  Future<bool> push(AskodoxConversationSnapshot snapshot) async {
    pushed.add(snapshot.id);
    return true;
  }

  @override
  Future<({Map<String, DateTime> known, List<AskodoxConversationSnapshot> all})?> known() async =>
      (known: {for (final c in remote) c.id: c.updatedAt}, all: const <AskodoxConversationSnapshot>[]);
  @override
  Future<List<AskodoxConversationSnapshot>?> pull(List<String> ids) async => [for (final c in remote) if (ids.contains(c.id)) c];
}

AskodoxConversationSnapshot _s(String id, String title, String at) => AskodoxConversationSnapshot(
    id: id, title: title, updatedAt: DateTime.parse(at), status: AskodoxConversationStatus.active, data: {'t': title});

void main() {
  test('after a reinstall History comes back from the account; the newer copy wins; nothing local is lost', () async {
    SharedPreferences.setMockInitialValues({});
    final backup = _Backup([_s('a', 'TV 43 inch', '2026-10-20T10:00:00'), _s('b', 'Chicken (server)', '2026-10-22T10:00:00')]);
    final archive = AskodoxConversationArchive(backup: backup);
    await archive.save(_s('b', 'Chicken (phone, older)', '2026-10-21T10:00:00'));
    await archive.save(_s('c', 'Only on this phone', '2026-10-23T10:00:00'));
    expect(backup.pushed, isEmpty, reason: 'full audit 2026-12-28: several turns go up once, not the whole chat each time');
    await archive.sendNow();
    expect(backup.pushed, ['b', 'c'], reason: 'every save is mirrored to the account');
    final added = await archive.restore();
    expect(added, 1);
    expect([for (final s in archive.state) s.title], ['Only on this phone', 'Chicken (server)', 'TV 43 inch']);
    expect(backup.pushed.last, 'c', reason: 'phone-only conversations go up too');
    archive.dispose();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('askodox.conversation_archive.v1'), contains('TV 43 inch'), reason: 'kept on the phone too');
  });

  test('not signed in: nothing is sent and nothing is pulled', () async {
    SharedPreferences.setMockInitialValues({});
    var called = false;
    final backup = ApiHistoryBackup(() => throw StateError('no client'), () {
      called = true;
      return 'OTP_VERIFIED';
    });
    expect(backup.canSend, isFalse);
    expect(await backup.known(), isNull);
    expect(await backup.pull(['x']), isNull);
    expect(await backup.push(_s('x', 'x', '2026-10-23T10:00:00')), isFalse);
    expect(called, isTrue);
  });
}
