import '../../steps/domain/step_logic.dart' show askodoxSplitDuePayment;
import 'pos_repository.dart';

/// What came of one payment. [failed] null = all of it is in the books and [got] is what the person gave. Else [got] of this try is
/// in, and when the books could be read again ([read]) [now] is the person as they stand there (null = owes nothing more).
typedef AskodoxDuePaid = ({int got, int left, AskodoxPosException? failed, bool read, AskodoxJson? now});

/// ONE PAYMENT OVER A PERSON'S UNPAID BILLS, OLDEST FIRST (full audit 2026-12-28), for every place that takes a due (the dues page, the
/// chat card). A bill, an amount and a way of paying keep their id until the whole payment is in. When a part fails, the books
/// are read again: the part that is saved is never typed, counted or saved a second time, and a payment whose answer
/// was lost is told as received.
class AskodoxDuePayment {
  final _once = AskodoxSaveOnce();
  int _before = 0; // in the books from the tries before, for the same payment

  /// A part of this payment is in the books, the rest is not.
  bool get begun => _before > 0;

  /// Another person or a new payment: what was received before is not part of it.
  void fresh() => _before = 0;

  /// This person in a freshly read `dues` answer.
  static AskodoxJson? personIn(AskodoxJson? dues, AskodoxJson person) => askodoxPosList(dues?['people'])
      .where((p) => '${p['name']}' == '${person['name']}' && '${p['last4']}' == '${person['last4']}')
      .firstOrNull;

  /// [again] reads the shop's dues once more; null = they could not be read.
  Future<AskodoxDuePaid> take(AskodoxPosRepository repo, String shop, AskodoxJson person, int amount, String pay,
      {required Future<AskodoxJson?> Function() again}) async {
    final due = askodoxPosInt(person['due_paise']);
    final bills = [...askodoxPosList(person['bills'])]
      ..sort((a, b) => '${a['local_date']} ${a['number']}'.compareTo('${b['local_date']} ${b['number']}'));
    var got = 0;
    AskodoxDuePaid allIn(int left) {
      final all = _before + amount;
      _before = 0;
      _once.startOver();
      return (got: all, left: left, failed: null, read: false, now: null);
    }

    try {
      for (final (id, paise) in askodoxSplitDuePayment([for (final b in bills) ('${b['id']}', askodoxPosInt(b['due_paise']))], amount)) {
        await repo.billSettle(shop, id, pay, _once.idFor([id, paise, pay]), amountPaise: paise);
        got += paise;
      }
      return allIn(due - amount);
    } on AskodoxPosException catch (e) {
      final books = await again();
      if (books == null) return (got: got, left: due - got, failed: e, read: false, now: null);
      final now = personIn(books, person);
      final left = askodoxPosInt(now?['due_paise']);
      if (due - left == amount) return allIn(left); // it was saved, only the answer was lost
      got = due - left > 0 && due - left < amount ? due - left : 0;
      _before += got;
      return (got: got, left: left, failed: e, read: true, now: now);
    }
  }
}
