import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/paymail/paymail_logic.dart';

void main() {
  const banks = [
    AskodoxPayMailBank('hdfc', 'HDFC Bank', ['HDFCBK']),
    AskodoxPayMailBank('icici', 'ICICI Bank', ['ICICIB', 'ICICIT']),
    AskodoxPayMailBank('sbi', 'SBI', ['SBIINB', 'ATMSBI']),
    AskodoxPayMailBank('axis', 'Axis Bank', ['AXISBK']),
  ];

  test('SMS sender ids give the bank code whatever the operator prefix / suffix', () {
    expect(askodoxSmsSenderCore('AX-HDFCBK-S'), 'HDFCBK');
    expect(askodoxSmsSenderCore('VM-ICICIT'), 'ICICIT');
    expect(askodoxSmsSenderCore('JD-SBIINB-T'), 'SBIINB');
  });

  test('the person\'s banks come from their OWN payment rows, most used first (screen 6)', () {
    final rows = <Map<String, Object?>>[
      {'bank_sms_from': 'AX-HDFCBK-S', 'source_label': 'Messages'},
      {'bank_sms_from': 'VM-HDFCBK-S', 'source_label': 'Messages'},
      {'bank_sms_from': 'JD-ICICIT-T'},
      {'source_label': 'PhonePe', 'also_from': 'Messages'},
      {'source_label': 'SBI YONO'},
    ];
    final found = askodoxBanksFromHistory(rows, banks);
    expect(found.first, 'hdfc');
    expect(found, containsAll(['hdfc', 'icici', 'sbi']));
    expect(found, isNot(contains('axis')), reason: 'never a bank the phone has not seen');
    expect(askodoxBanksFromHistory(const [], banks), isEmpty, reason: 'a new person picks from the common banks');
  });

  test('payment apps from the server are never offered as banks', () {
    expect(AskodoxPayMailBank.fromJson({'id': 'phonepe', 'name': 'PhonePe', 'kind': 'app', 'sms': []}), isNull);
    expect(AskodoxPayMailBank.fromJson({'id': 'hdfc', 'name': 'HDFC Bank', 'kind': 'bank', 'sms': ['hdfcbk']})!.sms, ['HDFCBK']);
  });

  test('every line has Telugu, English and Hindi; Telugu is the default words; other languages fall back to English', () {
    for (final key in ['title', 'why', 'askSetup', 'banksTitle', 'askForward', 'step1', 'step2', 'step3', 'step4',
        'fakeTitle', 'fakeWhy', 'askBlock', 'yes', 'edit', 'no', 'stop', 'done', 'card']) {
      for (final lang in ['te', 'en', 'hi']) {
        expect(askodoxPayMailWord(key, lang), isNot(key), reason: '$key/$lang');
      }
    }
    expect(askodoxPayMailWord('yes', 'te'), 'అవును');
    expect(askodoxPayMailWord('no', 'te'), 'కాదు');
    expect(askodoxPayMailWord('edit', 'te'), 'సరిచెయ్యి'); // owner 2026-12-20: అవును / సరిచెయ్యి / కాదు
    expect(askodoxPayMailWord('stop', 'te'), 'పూర్తిగా ముగించు'); // the off switch, not an answer
    expect(askodoxPayMailWord('yes', 'ta'), 'Yes');
    expect(askodoxPayMailSteps('te'), hasLength(4));
  });

  test('step 1 warns never to forward ALL mail; step 4 forwards bank senders only', () {
    expect(askodoxPayMailWord('step1', 'en'), contains('Do NOT pick "Forward a copy of incoming mail"'));
    expect(askodoxPayMailWord('step4', 'en'), contains('Filters'));
    expect(askodoxPayMailWord('onlyBanks', 'te'), contains('personal mails'));
  });

  test('no "change your e-mail at the bank" option anywhere (owner 2026-12-08)', () {
    for (final lang in ['te', 'en', 'hi']) {
      for (final key in ['why', 'wayNote', 'step1', 'step2', 'step3', 'step4', 'card']) {
        expect(askodoxPayMailWord(key, lang).toLowerCase(), isNot(contains('change your e-mail')));
      }
    }
  });

  test('forwarding states read plainly and rupees use Indian grouping', () {
    expect(askodoxForwardingLine('confirmed', 'en'), contains('confirmed'));
    expect(askodoxForwardingLine('code_waiting', 'en'), contains('Verify'));
    expect(askodoxForwardingLine('asked', 'te'), contains('ASKODOX'));
    expect(askodoxPayMailRupees(250000), '₹2,500');
    expect(askodoxPayMailRupees(150000000), '₹15,00,000');
  });
}
