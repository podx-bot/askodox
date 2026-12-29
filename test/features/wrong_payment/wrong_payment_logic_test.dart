import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/wrong_payment/wrong_payment_logic.dart';

// Made-up names and numbers only.
Map<String, Object?> row(String text, {String party = '', String from = 'VM-HDFCBK-S', DateTime? at, String app = 'com.google.android.apps.messaging', List<String> also = const [], Map<String, Object?> more = const {}}) => {
      'local_id': 'r1',
      'direction': 'out',
      'amount_paise': 10000,
      'at_ms': (at ?? DateTime(2026, 11, 15, 14, 3)).millisecondsSinceEpoch,
      'party': party,
      'raw_text': text,
      'raw_also': also,
      'bank_sms_from': from,
      'source_app': app,
      'source_label': 'X',
      ...more,
    };

void main() {
  test('reads only what each bank message really says', () {
    final hdfc = askodoxWrongPayRead(row(
        'Sent Rs.100.00 From HDFC Bank A/C *1234 To RAMESH STORES On 15/11/26 Ref 532012345678 Not You? Call 18002586161/SMS BLOCK UPI to 7308080808',
        party: 'RAMESH STORES', more: {'account': '1234'}));
    expect([hdfc.paidTo, hdfc.upiId, hdfc.reference, hdfc.bank, hdfc.account, hdfc.time], ['RAMESH STORES', '', '532012345678', 'HDFC Bank', '1234', '14:03']);
    expect(hdfc.day, DateTime(2026, 11, 15));
    expect(hdfc.appPackage, '', reason: 'the SMS app is not the app they paid with');

    final kotak = askodoxWrongPayRead(row('Sent Rs.100.00 from Kotak Bank AC X1234 to shop@ybl on 15-11-26.UPI Ref 532012345678. Not you, https://kotak.com/KBANKT/Fraud',
        party: 'shop', from: 'AD-KOTAKB-S'));
    expect([kotak.paidTo, kotak.upiId, kotak.bank], ['', 'shop@ybl', 'Kotak Mahindra Bank'], reason: 'a piece of the id is not a name');

    final icici = askodoxWrongPayRead(row('ICICI Bank Acct XX123 debited for Rs 100.00 on 15-Nov-26; RAMESH credited. UPI:532012345678. Call 18002662 for dispute.', party: 'RAMESH'));
    expect([icici.reference, icici.upiId, icici.paidTo], ['532012345678', '', 'RAMESH']);
    final sbi = askodoxWrongPayRead(row('Dear UPI user A/C X1234 debited by 20.0 on date 15Nov26 trf to RAMESH Refno 532012345678. If not u? call 1800111109. -SBI', party: 'RAMESH', from: 'JD-SBIUPI'));
    expect([sbi.reference, sbi.bank, sbi.day], ['532012345678', 'State Bank of India', DateTime(2026, 11, 15)]);
    final axis = askodoxWrongPayRead(row('INR 100.00 debited A/c no. XX1234 15-11-26 10:20:30 UPI/P2M/532012345678/SHOP NAME', party: 'SHOP NAME'));
    expect(axis.reference, '532012345678');
  });

  test('two ids, an e-mail, my own id, a phone number: never taken for the receiver or the reference', () {
    expect(askodoxWrongPayRead(row('Paid to a@ybl. Earlier paid to b@ybl')).upiId, '');
    expect(askodoxWrongPayRead(row('Debited from me@okaxis Rs 100. Write to help@bank.com')).upiId, '');
    expect(askodoxWrongPayRead(row('Rs 100 debited. Call 919951860002')).reference, '');
    expect(askodoxWrongPayRead(row('Ref 532012345678 and Ref 532012345679')).reference, '', reason: 'two = not sure = empty');
    expect(askodoxWrongPayRead(row('Paid 100', also: ['Sent Rs.100 to ravi@ybl Ref 532012345678'])).upiId, 'ravi@ybl', reason: 'the message that joined later');
  });

  test('a late message keeps the printed day and no time; a due date in the text is not the day', () {
    final late = askodoxWrongPayRead(row('Sent Rs.100 On 14/11/26', at: DateTime(2026, 11, 15, 0, 20)));
    expect([late.day, late.time], [DateTime(2026, 11, 14), '']);
    expect(askodoxWrongPayRead(row('Paid. Due date 25/12/26')).day, DateTime(2026, 11, 15));
    expect(askodoxWrongPayPrintedDay('31/02/26'), isNull);
  });

  test('letters: a slip is never called a cheat, nothing unknown is written', () {
    const f = AskodoxWrongPayFacts(amountPaise: 12505000);
    for (final w in AskodoxWrongPay.values) {
      final l = askodoxWrongPayLetter(w, f);
      expect(l, contains('₹1,25,050'));
      expect(l, contains('[your bank and branch]'));
      for (final word in ['reference number:', 'UPI ID paid', 'Paid to:', 'Date:', 'null']) {
        expect(l, isNot(contains(word)));
      }
      if (!askodoxWrongPayUrgent(w)) expect(l.toLowerCase(), isNot(matches(RegExp('fraud|cheat|deceiv'))));
    }
    expect(askodoxWrongPayLetter(AskodoxWrongPay.notMe, f), contains('did not make or approve'));
    expect(askodoxWrongPayLetter(AskodoxWrongPay.slip, f.copyWith(wrongAmount: true)), contains('wrong amount'));
  });

  test('order: 1930 first for a cheat, a theft, not sure; never in a slip or a stuck payment', () {
    const f = AskodoxWrongPayFacts();
    for (final w in AskodoxWrongPay.values) {
      final first = askodoxWrongPayFirst(w, false).act;
      final next = askodoxWrongPayNext(w, f, false).map((s) => s.act);
      expect(first == AskodoxWrongPayDo.call1930, askodoxWrongPayUrgent(w));
      expect(next.last, AskodoxWrongPayDo.rbi);
      expect(next.contains(AskodoxWrongPayDo.askThem), w == AskodoxWrongPay.slip, reason: 'never sent to talk to a cheat');
    }
  });

  test('30 days count from the day the bank was told; a no opens RBI at once', () {
    final c = AskodoxWrongPayCase(id: '1', what: AskodoxWrongPay.slip, facts: const AskodoxWrongPayFacts(amountPaise: 100), made: DateTime(2026, 11, 1), told: DateTime(2026, 11, 5));
    expect(askodoxWrongPayRbiOpen(c, DateTime(2026, 12, 4)), isFalse);
    expect(askodoxWrongPayRbiOpen(c, DateTime(2026, 12, 5)), isTrue);
    expect(askodoxWrongPayRbiOpen(c.copyWith(refused: true), DateTime(2026, 11, 6)), isTrue);
    expect(askodoxWrongPayAskNext(c, DateTime(2026, 11, 10)), DateTime(2026, 11, 13));
    expect(askodoxWrongPayAskNext(c, DateTime(2026, 12, 3)), DateTime(2026, 12, 5), reason: 'not past the 30th day');
    final back = AskodoxWrongPayCase.fromJson(c.copyWith(askOn: DateTime(2026, 11, 8), number: 'A1', done: {'npci'}).toJson())!;
    expect(back.toJson(), c.copyWith(askOn: DateTime(2026, 11, 8), number: 'A1', done: {'npci'}).toJson());
    expect(askodoxWrongPayDue([back], DateTime(2026, 11, 7, 23)), isEmpty);
    expect(askodoxWrongPayDue([back], DateTime(2026, 11, 8, 1)), hasLength(1));
    expect(askodoxWrongPayTrim([back], DateTime(2027, 4, 1)), isEmpty);
  });

  test('typed amounts', () {
    expect(['1,250.50', '₹ 500', '0', 'abc', '12 34', '5.'].map(askodoxWrongPayAmount), [125050, 50000, 0, 0, 0, 500]);
  });
}
