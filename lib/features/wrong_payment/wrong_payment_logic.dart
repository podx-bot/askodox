/// Money that went to a wrong number (owner 2026-12-28, docs/designs/four-videos/wrong_payment.md, V2 is binding).
///
/// Pure rules: what the phone's own row really says about the payment, the letter for the bank, the order of the steps and
/// when to ask again. Nothing here talks to a server. A value that is not in the message is left out, never guessed.
library;

import '../../core/i18n/app_words.dart';

/// What the person says happened. Never assumed by ASKODOX.
enum AskodoxWrongPay { slip, cheat, notMe, stuck, unsure }

/// A cheat, a payment they never made and "I do not know" start with 1930; a slip and a stuck payment start with the app.
bool askodoxWrongPayUrgent(AskodoxWrongPay w) => w == AskodoxWrongPay.cheat || w == AskodoxWrongPay.notMe || w == AskodoxWrongPay.unsure;

class AskodoxWrongPayFacts {
  const AskodoxWrongPayFacts({
    this.amountPaise = 0,
    this.day,
    this.time = '',
    this.paidTo = '',
    this.upiId = '',
    this.reference = '',
    this.bank = '',
    this.account = '',
    this.app = '',
    this.appPackage = '',
    this.wrongAmount = false,
  });

  final int amountPaise;
  final DateTime? day;

  /// The time the MESSAGE came ("14:03"); empty when it came on another day than the payment.
  final String time;
  final String paidTo, upiId, reference, bank, account, app, appPackage;

  /// A slip of the amount, not of the person.
  final bool wrongAmount;

  AskodoxWrongPayFacts copyWith({int? amountPaise, DateTime? day, String? paidTo, String? upiId, String? reference, String? bank, String? account, bool? wrongAmount}) =>
      AskodoxWrongPayFacts(
        amountPaise: amountPaise ?? this.amountPaise,
        day: day ?? this.day,
        time: day != null && !_sameDay(day, this.day) ? '' : time,
        paidTo: paidTo ?? this.paidTo,
        upiId: upiId ?? this.upiId,
        reference: reference ?? this.reference,
        bank: bank ?? this.bank,
        account: account ?? this.account,
        app: app,
        appPackage: appPackage,
        wrongAmount: wrongAmount ?? this.wrongAmount,
      );

  Map<String, Object?> toJson() => {
        'amount': amountPaise,
        'day': day == null ? '' : askodoxWrongPayIso(day!),
        'time': time,
        'to': paidTo,
        'upi': upiId,
        'ref': reference,
        'bank': bank,
        'account': account,
        'app': app,
        'pkg': appPackage,
        'wrong_amount': wrongAmount,
      };

  static AskodoxWrongPayFacts fromJson(Map<String, Object?> j) => AskodoxWrongPayFacts(
        amountPaise: j['amount'] is num ? (j['amount'] as num).toInt() : 0,
        day: DateTime.tryParse('${j['day'] ?? ''}'),
        time: '${j['time'] ?? ''}',
        paidTo: '${j['to'] ?? ''}',
        upiId: '${j['upi'] ?? ''}',
        reference: '${j['ref'] ?? ''}',
        bank: '${j['bank'] ?? ''}',
        account: '${j['account'] ?? ''}',
        app: '${j['app'] ?? ''}',
        appPackage: '${j['pkg'] ?? ''}',
        wrongAmount: j['wrong_amount'] == true,
      );
}

bool _sameDay(DateTime? a, DateTime? b) => a != null && b != null && a.year == b.year && a.month == b.month && a.day == b.day;
DateTime askodoxWrongPayDay(DateTime d) => DateTime(d.year, d.month, d.day);
String askodoxWrongPayIso(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _monthsTe = ['జనవరి', 'ఫిబ్రవరి', 'మార్చి', 'ఏప్రిల్', 'మే', 'జూన్', 'జులై', 'ఆగస్టు', 'సెప్టెంబర్', 'అక్టోబర్', 'నవంబర్', 'డిసెంబర్'];
String _dayEn(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
String askodoxWrongPayDayWords(DateTime d, bool te) => te ? '${d.day} ${_monthsTe[d.month - 1]} ${d.year}' : _dayEn(d);

String askodoxWrongPayRupees(int paise) {
  final whole = '${paise ~/ 100}';
  final head = whole.length > 3 ? whole.substring(0, whole.length - 3).replaceAllMapped(RegExp(r'\B(?=(\d\d)+$)'), (_) => ',') : '';
  final rupees = head.isEmpty ? whole : '$head,${whole.substring(whole.length - 3)}';
  return paise % 100 == 0 ? '₹$rupees' : '₹$rupees.${'${paise % 100}'.padLeft(2, '0')}';
}

/// "1,250.50" -> 125050; nothing readable -> 0.
int askodoxWrongPayAmount(String text) {
  final m = RegExp(r'^\D*(\d+)(?:\.(\d{1,2}))?\D*$').firstMatch(text.replaceAll(',', '').trim());
  if (m == null || m[1]!.length > 8) return 0;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '0').padRight(2, '0'));
}

// ---------------------------------------------------------------------------------------- what the row really says

// An id counts only where the words tie it to the one who was paid: "to shop@ybl", "towards VPA x@ybl", "Cr. to x@y".
final _paidId = RegExp(r'\b(?:to|towards)\s+(?:vpa\s+|upi\s+id\s+)?:?\s*([a-z0-9][a-z0-9._-]{1,60}@[a-z][a-z0-9]{1,20})(?![a-z0-9]|\.[a-z])', caseSensitive: false);
final _ref12 = RegExp(r'(?<![\dA-Za-z*])(\d{12})(?!\d)');
final _refWord = RegExp(r'(ref|rrn|utr|upi|p2[am]|imps|txn|transaction)[^\d]{0,24}$', caseSensitive: false);

const _banks = <String, String>{
  'HDFC': 'HDFC Bank', 'ICICI': 'ICICI Bank', 'SBI': 'State Bank of India', 'AXIS': 'Axis Bank', 'KOTAK': 'Kotak Mahindra Bank',
  'UNIONB': 'Union Bank of India', 'CANBNK': 'Canara Bank', 'CANARA': 'Canara Bank', 'PNB': 'Punjab National Bank', 'BOB': 'Bank of Baroda',
  'BOI': 'Bank of India', 'IDFC': 'IDFC FIRST Bank', 'INDUS': 'IndusInd Bank', 'YESB': 'Yes Bank', 'FEDB': 'Federal Bank', 'IDBI': 'IDBI Bank',
  'INDBNK': 'Indian Bank', 'CENTBK': 'Central Bank of India', 'IOB': 'Indian Overseas Bank', 'UCOB': 'UCO Bank', 'APGB': 'Andhra Pradesh Grameena Bank',
};

/// The bank from the SMS sender's registered name ("VM-HDFCBK-S"); unknown = '' (the letter then has a line to fill).
String askodoxWrongPayBank(String sender) {
  final parts = sender.toUpperCase().split('-');
  final name = parts.length > 1 ? parts[1] : parts.first;
  for (final e in _banks.entries) {
    if (name.startsWith(e.key)) return e.value;
  }
  return '';
}

/// The day printed in the bank's message ("15/11/26", "15-11-2026", "15Nov26", "15-Nov-26"), else null.
DateTime? askodoxWrongPayPrintedDay(String text) {
  final m = RegExp(r'(?<!\d)(\d{1,2})[-/ ]?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[-/ ]?(\d{4}|\d{2})(?!\d)', caseSensitive: false).firstMatch(text);
  final n = RegExp(r'(?<![\d/.-])(\d{1,2})[-/.](\d{1,2})[-/.](\d{4}|\d{2})(?![\d/-])').firstMatch(text);
  final int d, mo;
  final String y;
  if (m != null) {
    d = int.parse(m[1]!);
    mo = _months.indexWhere((x) => x.toLowerCase() == m[2]!.toLowerCase()) + 1;
    y = m[3]!;
  } else if (n != null) {
    d = int.parse(n[1]!);
    mo = int.parse(n[2]!);
    y = n[3]!;
  } else {
    return null;
  }
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  final day = DateTime(y.length == 2 ? 2000 + int.parse(y) : int.parse(y), mo, d);
  return day.month == mo ? day : null;
}

const _upiApps = <String>{
  'com.phonepe.app', 'com.phonepe.app.business', 'com.google.android.apps.nbu.paisa.user', 'com.google.android.apps.nbu.paisa.merchant',
  'net.one97.paytm', 'com.paytm.business', 'in.org.npci.upiapp', 'money.super.payments', 'com.dreamplug.androidapp', 'com.mobikwik_new',
  'com.freecharge.android', 'com.naviapp', 'com.fampay.in',
};

/// The row's own app when it is a UPI app. A bank SMS came through the SMS app: that is never "the app you paid with".
bool askodoxWrongPayIsUpiApp(String package) => _upiApps.contains(package);

/// Rows of money this person sent, newest first: never an ignored / unsure row, never money that came in.
List<Map<String, Object?>> askodoxWrongPaySent(Iterable<Map<String, Object?>> events, DateTime now, {int days = 30}) {
  final from = now.subtract(Duration(days: days)).millisecondsSinceEpoch;
  int at(Map<String, Object?> e) => e['at_ms'] is num ? (e['at_ms'] as num).toInt() : 0;
  return [
    for (final e in events)
      if (e['direction'] == 'out' && e['excluded'] != true && e['amount_paise'] is num && '${e['local_id'] ?? ''}'.isNotEmpty && at(e) >= from) e,
  ]..sort((a, b) => at(b).compareTo(at(a)));
}

AskodoxWrongPayFacts askodoxWrongPayRead(Map<String, Object?> e) {
  final also = e['raw_also'] is List ? [for (final x in e['raw_also'] as List) '$x'] : const <String>[];
  final texts = ['${e['raw_title'] ?? ''}', '${e['raw_text'] ?? ''}', ...also].where((t) => t.trim().isNotEmpty).toList();
  final ids = <String>{}, refs = <String>{};
  DateTime? printed;
  for (final t in texts) {
    for (final m in _paidId.allMatches(t)) {
      ids.add(m[1]!.toLowerCase());
    }
    for (final m in _ref12.allMatches(t)) {
      if (_refWord.hasMatch(t.substring(0, m.start))) refs.add(m[1]!);
    }
    printed ??= askodoxWrongPayPrintedDay(t);
  }
  final kept = '${e['reference'] ?? ''}';
  final reference = RegExp(r'^\d{12}$').hasMatch(kept) ? kept : (refs.length == 1 ? refs.first : '');
  final upi = ids.length == 1 ? ids.first : '';
  var name = '${e['party'] ?? ''}'.trim();
  // "shop" out of "to shop@ybl" is a piece of the id, not somebody's name.
  if (ids.any((id) => id.split('@').first.replaceAll(RegExp(r'[._-]+'), ' ') == name.toLowerCase())) name = '';
  final at = e['at_ms'] is num ? DateTime.fromMillisecondsSinceEpoch((e['at_ms'] as num).toInt()) : null;
  // A printed day after the message, or long before it, is something else in the text (a due date): the row's day stays.
  final gap = at == null || printed == null ? -1 : askodoxWrongPayDay(at).difference(printed).inDays;
  final day = gap >= 0 && gap <= 40 ? printed : (at == null ? printed : askodoxWrongPayDay(at));
  final package = '${e['source_app'] ?? ''}';
  return AskodoxWrongPayFacts(
    amountPaise: e['amount_paise'] is num ? (e['amount_paise'] as num).toInt() : 0,
    day: day,
    time: at != null && _sameDay(day, at) ? '${'${at.hour}'.padLeft(2, '0')}:${'${at.minute}'.padLeft(2, '0')}' : '',
    paidTo: name,
    upiId: upi,
    reference: reference,
    bank: askodoxWrongPayBank('${e['bank_sms_from'] ?? ''}'),
    account: RegExp(r'^\d{3,4}$').hasMatch('${e['account'] ?? ''}') ? '${e['account']}' : '',
    app: askodoxWrongPayIsUpiApp(package) ? '${e['source_label'] ?? ''}' : '',
    appPackage: askodoxWrongPayIsUpiApp(package) ? package : '',
  );
}

// ---------------------------------------------------------------------------------------- the letter

/// The English letter: the one a bank anywhere in India reads. Only what is known; name and mobile are theirs to fill.
String askodoxWrongPayLetter(AskodoxWrongPay w, AskodoxWrongPayFacts f) {
  final (subject, ask) = switch (w) {
    AskodoxWrongPay.slip when f.wrongAmount => (
        'UPI payment of a wrong amount, request for help to get it back',
        'I entered a wrong amount by mistake in this payment. Please raise this with the receiver\'s bank and help me get the extra amount back.'
      ),
    AskodoxWrongPay.slip => (
        'UPI payment sent to a wrong person, request for help to get it back',
        'I sent this payment to a wrong person by mistake. Please raise this with the receiver\'s bank and help me get the money back.'
      ),
    AskodoxWrongPay.cheat => (
        'I was deceived into making a UPI payment, urgent',
        'I was deceived into making this payment. Please ask the receiver\'s bank at once to hold this amount, and protect my account from more payments.'
      ),
    AskodoxWrongPay.notMe => (
        'Payment that I did not make, urgent',
        'I did not make or approve this payment. Please block UPI and cards on my account at once, ask the receiver\'s bank to hold this amount, and investigate.'
      ),
    AskodoxWrongPay.stuck => (
        'Money taken from my account but not received',
        'This amount was taken from my account, but the receiver has not received it. Please check it, and credit the receiver or return the money to me.'
      ),
    AskodoxWrongPay.unsure => (
        'Payment that I do not recognise',
        'I do not recognise this payment. Please check it, protect my account, and tell me what this payment was.'
      ),
  };
  return [
    'To',
    'The Branch Manager',
    f.bank.isEmpty ? '[your bank and branch]' : f.bank,
    '',
    'Subject: $subject',
    '',
    ask,
    '',
    if (f.amountPaise > 0) 'Amount: ${askodoxWrongPayRupees(f.amountPaise)}',
    if (f.day != null) 'Date: ${_dayEn(f.day!)}',
    if (f.time.isNotEmpty) 'Time of the message: ${f.time}',
    if (f.account.isNotEmpty) 'My account ending: ${f.account}',
    if (f.app.isNotEmpty) 'App: ${f.app}',
    if (f.paidTo.isNotEmpty) 'Paid to: ${f.paidTo}',
    if (f.upiId.isNotEmpty) 'UPI ID paid to: ${f.upiId}',
    if (f.reference.isNotEmpty) 'UPI reference number: ${f.reference}',
    '',
    'Please register this complaint and give me the complaint number in writing.',
    '',
    'Name: [your name]',
    'Mobile number: [number linked to the account]',
  ].join('\n');
}

/// The same letter in the person's own language, so that they know what they are sending.
String askodoxWrongPayLetterOwn(AskodoxWrongPay w, AskodoxWrongPayFacts f, bool te) {
  final ask = switch (w) {
    AskodoxWrongPay.slip when f.wrongAmount => askodoxWords(te,
        'ఈ పేమెంట్‌లో పొరపాటున తప్పు మొత్తం పంపాను. అవతలి వాళ్ల బ్యాంక్‌తో మాట్లాడి, ఎక్కువగా వెళ్ళిన డబ్బు తిరిగి రావడానికి సహాయం చేయండి.',
        'I sent a wrong amount by mistake in this payment. Please talk to the receiver\'s bank and help me get the extra money back.'),
    AskodoxWrongPay.slip => askodoxWords(te,
        'ఈ పేమెంట్ పొరపాటున వేరేవాళ్లకి పంపాను. వాళ్ల బ్యాంక్‌తో మాట్లాడి, డబ్బు తిరిగి రావడానికి సహాయం చేయండి.',
        'I sent this payment to a wrong person by mistake. Please talk to their bank and help me get the money back.'),
    AskodoxWrongPay.cheat => askodoxWords(te,
        'నన్ను మోసం చేసి ఈ పేమెంట్ చేయించారు. ఈ డబ్బు ఆపమని అవతలి వాళ్ల బ్యాంక్‌ని వెంటనే అడగండి. నా ఖాతా నుంచి ఇంకా డబ్బు పోకుండా చూడండి.',
        'I was deceived into making this payment. Please ask the receiver\'s bank at once to hold the money, and keep my account safe.'),
    AskodoxWrongPay.notMe => askodoxWords(te,
        'ఈ పేమెంట్ నేను చేయలేదు, ఒప్పుకోలేదు. నా ఖాతా UPI, కార్డులు వెంటనే బ్లాక్ చేయండి. ఈ డబ్బు ఆపమని అవతలి బ్యాంక్‌ని అడిగి, విచారించండి.',
        'I did not make or approve this payment. Please block UPI and cards on my account at once, ask the other bank to hold the money, and look into it.'),
    AskodoxWrongPay.stuck => askodoxWords(te,
        'నా ఖాతా నుంచి డబ్బు కట్ అయింది, కానీ వాళ్లకి అందలేదు. చూసి, వాళ్లకి జమ చేయండి లేదా నాకు తిరిగి ఇవ్వండి.',
        'The money was cut from my account but they did not get it. Please check it, and send it to them or return it to me.'),
    AskodoxWrongPay.unsure => askodoxWords(te,
        'ఈ పేమెంట్ ఏమిటో నాకు తెలియదు. చూసి, నా ఖాతా భద్రంగా ఉంచి, ఇది ఏమిటో చెప్పండి.',
        'I do not know what this payment is. Please check it, keep my account safe, and tell me what it was.'),
  };
  return [
    ask,
    '',
    ...askodoxWrongPayLines(f, te),
    '',
    askodoxWords(te, 'ఈ ఫిర్యాదు నమోదు చేసి, ఫిర్యాదు నంబర్ రాసి ఇవ్వండి.', 'Please register this complaint and give me the complaint number in writing.'),
  ].join('\n');
}

/// The facts one below the other; what is not known is not there.
List<String> askodoxWrongPayLines(AskodoxWrongPayFacts f, bool te) => [
      if (f.amountPaise > 0) te ? 'మొత్తం: ${askodoxWrongPayRupees(f.amountPaise)}' : askodoxFill('Amount: {0}', [askodoxWrongPayRupees(f.amountPaise)]),
      if (f.day != null) te ? 'తేదీ: ${askodoxWrongPayDayWords(f.day!, true)}' : askodoxFill('Date: {0}', [askodoxWrongPayDayWords(f.day!, false)]),
      if (f.time.isNotEmpty) te ? 'మెసేజ్ వచ్చిన సమయం: ${f.time}' : askodoxFill('Time of the message: {0}', [f.time]),
      if (f.bank.isNotEmpty) te ? 'నా బ్యాంక్: ${f.bank}' : askodoxFill('My bank: {0}', [f.bank]),
      if (f.account.isNotEmpty) te ? 'నా ఖాతా చివరి అంకెలు: ${f.account}' : askodoxFill('My account ending: {0}', [f.account]),
      if (f.app.isNotEmpty) te ? 'యాప్: ${f.app}' : askodoxFill('App: {0}', [f.app]),
      if (f.paidTo.isNotEmpty) te ? 'ఎవరికి వెళ్ళింది: ${f.paidTo}' : askodoxFill('Paid to: {0}', [f.paidTo]),
      if (f.upiId.isNotEmpty) te ? 'వాళ్ల UPI ID: ${f.upiId}' : askodoxFill('Their UPI ID: {0}', [f.upiId]),
      if (f.reference.isNotEmpty) te ? 'UPI రిఫరెన్స్ నంబర్: ${f.reference}' : askodoxFill('UPI reference number: {0}', [f.reference]),
    ];

// ---------------------------------------------------------------------------------------- the steps, in order

enum AskodoxWrongPayDo { none, call1930, openUpi, dialer, cybercrime, npci, rbi, askThem }

class AskodoxWrongPayStep {
  const AskodoxWrongPayStep(this.id, this.text, [this.act = AskodoxWrongPayDo.none]);
  final String id, text;
  final AskodoxWrongPayDo act;
}

/// The ONE thing to do now.
AskodoxWrongPayStep askodoxWrongPayFirst(AskodoxWrongPay w, bool te) => switch (w) {
      AskodoxWrongPay.slip => AskodoxWrongPayStep(
          'app',
          askodoxWords(te, 'డబ్బు పంపిన యాప్ తెరిచి, హిస్టరీలో ఈ పేమెంట్ నొక్కి, Help లేదా Report నొక్కండి.',
              'Open the app you paid with, tap this payment in its history, then tap Help or Report.'),
          AskodoxWrongPayDo.openUpi),
      AskodoxWrongPay.stuck => AskodoxWrongPayStep(
          'app',
          askodoxWords(te, 'డబ్బు పంపిన యాప్‌లో ఈ పేమెంట్ ఏ స్థితిలో ఉందో చూడండి. ఆగిన డబ్బు చాలాసార్లు దానంతట అదే తిరిగి వస్తుంది. Failed అని ఉన్నా రాకపోతే Help నొక్కండి.',
              'See in the app you paid with what it says about this payment. A stuck payment often comes back by itself. If it says failed and the money is not back, tap Help.'),
          AskodoxWrongPayDo.openUpi),
      _ => AskodoxWrongPayStep(
          '1930',
          askodoxWords(te, 'ముందు 1930 కి కాల్ చేయండి. ఎంత త్వరగా చెబితే డబ్బు ఆపే అవకాశం అంత ఎక్కువ.',
              'Call 1930 first. The sooner you tell them, the better the chance of stopping the money.'),
          AskodoxWrongPayDo.call1930),
    };

/// What comes after the first step and the letter.
List<AskodoxWrongPayStep> askodoxWrongPayNext(AskodoxWrongPay w, AskodoxWrongPayFacts f, bool te) => [
      AskodoxWrongPayStep(
          'bank',
          askodoxWrongPayUrgent(w)
              ? askodoxWords(te, 'మీ బ్యాంక్‌కి కాల్ చేసి UPI, కార్డ్ బ్లాక్ చేయించండి. నంబర్ మీ కార్డ్ వెనుక ఉంటుంది. ఆ ఫిర్యాదు రాసి ఇవ్వండి.',
                  'Call your bank and have UPI and the card blocked. The number is on the back of your card. Give them the letter.')
              : askodoxWords(te, 'ఈ ఫిర్యాదు మీ బ్యాంక్‌కి ఇవ్వండి: బ్రాంచ్‌లో, వాళ్ల యాప్‌లో లేదా మెయిల్‌లో. ఫిర్యాదు నంబర్ రాయించుకోండి.',
                  'Give the letter to your bank: at the branch, in its app or by mail. Get the complaint number in writing.'),
          AskodoxWrongPayDo.dialer),
      if (askodoxWrongPayUrgent(w)) ...[
        AskodoxWrongPayStep('cyber', askodoxWords(te, 'cybercrime.gov.in లో కూడా ఫిర్యాదు రాయండి.', 'Write the complaint on cybercrime.gov.in too.'),
            AskodoxWrongPayDo.cybercrime),
        AskodoxWrongPayStep('app2', askodoxWords(te, 'డబ్బు వెళ్ళిన యాప్‌లో కూడా ఈ పేమెంట్‌ని Report చేయండి.', 'Report this payment in the app it went from too.'),
            AskodoxWrongPayDo.openUpi),
      ] else ...[
        if (w == AskodoxWrongPay.slip)
          AskodoxWrongPayStep('ask', askodoxWords(te, 'వాళ్లు మీకు తెలిసినవాళ్లైతే మర్యాదగా అడగండి. తెలియకపోతే కాల్ చేయొద్దు.',
              'If you know them, ask them politely. If you do not, do not call them.'), AskodoxWrongPayDo.askThem),
        AskodoxWrongPayStep('npci', askodoxWords(te, 'యాప్, బ్యాంక్ రెండూ తేల్చకపోతే npci.org.in లో UPI ఫిర్యాదు రాయండి.',
            'If the app and the bank do not settle it, write a UPI complaint on npci.org.in.'), AskodoxWrongPayDo.npci),
      ],
      AskodoxWrongPayStep('rbi', askodoxWords(te, 'బ్యాంక్ కాదంటే, లేదా 30 రోజుల్లో జవాబు ఇవ్వకపోతే: RBI కి cms.rbi.org.in లో ఫిర్యాదు. 14448 కి కాల్ చేసి అడగవచ్చు.',
          'If the bank says no, or gives no answer in 30 days: complain to RBI on cms.rbi.org.in. You can call 14448 to ask.'), AskodoxWrongPayDo.rbi),
    ];

/// A polite line to somebody they know; they send it themselves.
String askodoxWrongPayPolite(AskodoxWrongPayFacts f, bool te) {
  final r = askodoxWrongPayRupees(f.amountPaise);
  final d = f.day == null ? '' : ' (${askodoxWrongPayDayWords(f.day!, te)})';
  return te
      ? 'నమస్తే, పొరపాటున మీకు $r$d పంపాను. ఒకసారి చూసి తిరిగి పంపగలరా? ధన్యవాదాలు.'
      : askodoxFill('Hello, I sent you {0}{1} by mistake. Could you please check and send it back? Thank you.', [r, d]);
}

// ---------------------------------------------------------------------------------------- kept cases, only after their own yes

const askodoxWrongPayMax = 10, askodoxWrongPayKeepDays = 120;

class AskodoxWrongPayCase {
  const AskodoxWrongPayCase({required this.id, required this.what, required this.facts, required this.made, this.askOn, this.told, this.number = '', this.refused = false, this.done = const {}});
  final String id;
  final AskodoxWrongPay what;
  final AskodoxWrongPayFacts facts;
  final DateTime made;

  /// The day to ask "did you hear anything?"; null = never.
  final DateTime? askOn;

  /// The day the bank got the complaint: RBI's 30 days count from here, never from the payment.
  final DateTime? told;
  final String number;
  final bool refused;
  final Set<String> done;

  AskodoxWrongPayCase copyWith({DateTime? askOn, bool noAsk = false, DateTime? told, String? number, bool? refused, Set<String>? done, AskodoxWrongPayFacts? facts}) => AskodoxWrongPayCase(
        id: id,
        what: what,
        facts: facts ?? this.facts,
        made: made,
        askOn: noAsk ? null : (askOn ?? this.askOn),
        told: told ?? this.told,
        number: number ?? this.number,
        refused: refused ?? this.refused,
        done: done ?? this.done,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'what': what.name,
        'facts': facts.toJson(),
        'made': askodoxWrongPayIso(made),
        'ask_on': askOn == null ? '' : askodoxWrongPayIso(askOn!),
        'told': told == null ? '' : askodoxWrongPayIso(told!),
        'number': number,
        'refused': refused,
        'done': done.toList(),
      };

  static AskodoxWrongPayCase? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, Object?>.from(raw);
    final what = AskodoxWrongPay.values.where((w) => w.name == j['what']).firstOrNull;
    final made = DateTime.tryParse('${j['made'] ?? ''}');
    if (what == null || made == null || '${j['id'] ?? ''}'.isEmpty || j['facts'] is! Map) return null;
    return AskodoxWrongPayCase(
      id: '${j['id']}',
      what: what,
      facts: AskodoxWrongPayFacts.fromJson(Map<String, Object?>.from(j['facts'] as Map)),
      made: made,
      askOn: DateTime.tryParse('${j['ask_on'] ?? ''}'),
      told: DateTime.tryParse('${j['told'] ?? ''}'),
      number: '${j['number'] ?? ''}',
      refused: j['refused'] == true,
      done: {if (j['done'] is List) for (final d in j['done'] as List) '$d'},
    );
  }
}

DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// The RBI step is open: the bank said no, or 30 days passed since the bank was told.
bool askodoxWrongPayRbiOpen(AskodoxWrongPayCase c, DateTime today) =>
    c.refused || (c.told != null && !askodoxWrongPayDay(today).isBefore(_plus(c.told!, 30)));

/// The next day to ask: 3 days on, but never past the 30th day after the bank was told.
DateTime askodoxWrongPayAskNext(AskodoxWrongPayCase c, DateTime today) {
  final next = _plus(today, 3);
  if (c.told == null) return next;
  final limit = _plus(c.told!, 30);
  return askodoxWrongPayDay(today).isBefore(limit) && limit.isBefore(next) ? limit : next;
}

List<AskodoxWrongPayCase> askodoxWrongPayDue(List<AskodoxWrongPayCase> all, DateTime today) =>
    [for (final c in all) if (c.askOn != null && !c.askOn!.isAfter(askodoxWrongPayDay(today))) c];

/// Old ones leave by themselves; the newest [askodoxWrongPayMax] stay.
List<AskodoxWrongPayCase> askodoxWrongPayTrim(List<AskodoxWrongPayCase> all, DateTime today) {
  final kept = [for (final c in all) if (askodoxWrongPayDay(today).difference(c.made).inDays <= askodoxWrongPayKeepDays) c]
    ..sort((a, b) => b.made.compareTo(a.made));
  return kept.take(askodoxWrongPayMax).toList();
}
