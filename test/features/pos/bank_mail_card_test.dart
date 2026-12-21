import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/picture_guide_steps.dart';
import 'package:podx/features/pos/presentation/bank_mail_card.dart';

void main() {
  final now = DateTime(2026, 12, 16, 18);
  AskodoxBankMailState at({bool on = true, bool access = true, bool heard = false, Duration? ago}) => askodoxBankMailState(
      on: on, access: access, heard: heard, lastSeenMs: ago == null ? 0 : now.subtract(ago).millisecondsSinceEpoch, now: now);

  test('what the card says: off, no access, quiet, waiting, heard', () {
    expect(at(on: false, heard: true, ago: Duration.zero), AskodoxBankMailState.off);
    expect(at(access: false), AskodoxBankMailState.noAccess);
    expect(at(), AskodoxBankMailState.quiet);
    expect(at(heard: true, ago: const Duration(days: 8)), AskodoxBankMailState.quiet, reason: 'it stopped coming');
    expect(at(ago: const Duration(hours: 1)), AskodoxBankMailState.waiting);
    expect(at(heard: true, ago: const Duration(hours: 1)), AskodoxBankMailState.heard);
  });

  test('only a real payment row that a mail made or joined counts', () {
    expect(askodoxRowFromMail({'direction': 'in', 'kind': 'email'}), isTrue);
    expect(askodoxRowFromMail({'direction': 'out', 'kind': 'sms', 'merged_kinds': ['sms', 'email']}), isTrue);
    expect(askodoxRowFromMail({'direction': 'in', 'kind': 'sms'}), isFalse);
    expect(askodoxRowFromMail({'direction': 'in', 'kind': 'email', 'test': true}), isFalse);
    expect(askodoxRowFromMail({'direction': 'info', 'kind': 'email'}), isFalse);
  });

  test('a bank mail that came but was not read is said, until a newer one is read', () {
    final at = now.millisecondsSinceEpoch;
    expect(askodoxMissedMail({'at': at, 'result': 'ignored', 'title': 'alerts', 'text': 'x'}, null)?['title'], 'alerts');
    expect(askodoxMissedMail({'at': at, 'result': 'ignored'}, now.add(const Duration(minutes: 1))), isNull);
    expect(askodoxMissedMail({'at': at, 'result': 'merged'}, null), isNull);
    final before = now.subtract(const Duration(hours: 1));
    expect(askodoxMissedMail({'at': at, 'result': 'ignored'}, before), isNull, reason: 'an advert after mails were read');
    expect(askodoxMissedMail({'at': at, 'result': 'account_off'}, before), isNotNull);
    expect(askodoxMissedMail(null, null), isNull, reason: 'an older app build tells nothing');
  });

  test('the Gmail app pictures: the taps in order; another Gmail is added first', () {
    final all = askodoxGmailAppSteps(1);
    expect(all.first.action, AskodoxPicAction.openGmailApp);
    final words = all.map((s) => s.en).join('\n');
    for (final w in ['"All"', 'Manage labels', 'Updates', 'Label notifications', 'Notify for every message', 'Primary']) {
      expect(words, contains(w));
    }
    final add = askodoxGmailAppSteps(2);
    expect(add.length, all.length + 3);
    expect(add.map((s) => s.en).join(), contains('ASKODOX never sees'));
    for (final s in add) {
      expect(s.shot.hl >= 0 || s.shot.hlTop || s.shot.dialogHl >= 0, isTrue, reason: s.en);
    }
  });

  testWidgets('quiet asks yes / no and never says it is off; fits 320 px with big letters', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var opened = 0, no = 0;
    await tester.pumpWidget(MaterialApp(
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!),
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxBankMailCard(
            state: AskodoxBankMailState.quiet,
            app: 'Gmail',
            gmail: true,
            lang: 'te',
            askQuiet: true,
            onSwitch: (_) {},
            onNotifications: () => opened++,
            onNotNow: () => no++,
            onHow: () {},
            onAddAnother: () {},
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('askodoxMineMailNotifyYes')));
    await tester.tap(find.byKey(const Key('askodoxMineMailNotifyNo')));
    expect((opened, no), (1, 1));
    expect(find.textContaining('forwarding'), findsNothing);
  });
}
