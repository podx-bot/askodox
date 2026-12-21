import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/seats/domain/ticket_view.dart';

void main() {
  test('only a ticket gate QR is read as a ticket', () {
    expect(askodoxIsTicketQr('ASKODOX-TICKET:tk_0123456789abcdef0123.AbC_d-ef12'), isTrue);
    expect(askodoxIsTicketQr('  ASKODOX-TICKET:tk_0123456789abcdef0123.AbC_d-ef12 '), isTrue);
    expect(askodoxIsTicketQr('ASKODOX-TICKET:tk_0123.AbCdef12'), isFalse);
    expect(askodoxIsTicketQr('upi://pay?pa=x@y'), isFalse);
    expect(askodoxIsTicketQr(''), isFalse);
  });

  test('show times read the way an owner types them', () {
    expect(askodoxParseShowTimes('11, 2, 6, 9'), ['11:00', '14:00', '18:00', '09:00']..sort());
    expect(askodoxParseShowTimes('10:30 2 pm 18.45'), ['10:30', '14:00', '18:45']);
    expect(askodoxParseShowTimes('9pm, 9pm'), ['21:00']);
    expect(askodoxParseShowTimes('12am'), ['00:00']);
    expect(askodoxParseShowTimes(''), isNull);
    expect(askodoxParseShowTimes('evening'), isNull);
    expect(askodoxParseShowTimes('25:00'), isNull);
    expect(askodoxParseShowTimes('10:75'), isNull);
    expect(askodoxParseShowTimes('8, 9, 10, 11, 12, 13, 14, 15, 16'), isNull);
  });

  test('the repeat summary names the count and ends with yes / change / no', () {
    final te = askodoxRepeatSummary(title: 'Pushpa 3', times: ['11:00', '14:00'], days: 7, rupees: 150, te: true);
    expect(te, contains('మొత్తం 14 షోలు'));
    expect(te, endsWith('అవును / సరిచెయ్యి / కాదు'));
    final en = askodoxRepeatSummary(title: 'Pushpa 3', times: ['11:00'], days: 3, rupees: 150, te: false);
    expect(en, contains('Make 3 shows?'));
    expect(en, endsWith('Yes / Change / No'));
  });

  test('a near-me line has the venue, distance, time and free seats', () {
    final line = askodoxNearShowLine({'venue': 'Sri Theatre', 'distance_km': 2.345, 'when': '12 Dec 06:00 PM', 'free': 40}, false);
    expect(line, 'Sri Theatre · 2.3 km · 12 Dec 06:00 PM · 40 free');
    expect(askodoxNearShowLine({'unit': 'Bus 1', 'when': 'x', 'free': 2}, true), 'Bus 1 · x · 2 ఖాళీ');
  });
}
