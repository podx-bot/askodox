import 'package:podx/core/ui/askodox_breakpoints.dart';
import 'package:podx/features/desk_kiosk/desk_kiosk_logic.dart';
import 'package:podx/features/pos/domain/amount_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ASKODOX Desk cart', () {
    test('tap adds, long-press takes away, never below zero or above 50', () {
      final cart = AskodoxDeskCart()
        ..add('idli')
        ..add('idli')
        ..add('dosa');
      expect(cart.lines, {'idli': 2, 'dosa': 1});
      cart.add('dosa', -5);
      expect(cart.lines.containsKey('dosa'), isFalse);
      cart.add('idli', 100);
      expect(cart.qtyOf('idli'), 50);
      expect(cart.count, 50);
    });

    test('total uses the menu price; an item gone from the menu counts 0', () {
      final cart = AskodoxDeskCart()
        ..add('idli', 2)
        ..add('gone');
      expect(cart.total((id) => id == 'idli' ? 4000 : 0), 8000);
    });

    test('the receptionist answer clears, removes and adds only menu items', () {
      final cart = AskodoxDeskCart()..add('vada');
      cart.apply({
        'remove': ['vada'],
        'add': [
          {'product_id': 'idli', 'qty': 2},
          {'product_id': 'not-on-menu', 'qty': 1},
        ],
      }, (id) => id != 'not-on-menu');
      expect(cart.lines, {'idli': 2});
      cart.apply({'clear': true}, (_) => true);
      expect(cart.isEmpty, isTrue);
    });

    test('half a kilo stays half for a weighed item, a plate stays whole (owner 2026-12-24)', () {
      final cart = AskodoxDeskCart()
        ..apply({
          'add': [
            {'product_id': 'chicken', 'qty': 0.5},
            {'product_id': 'idli', 'qty': 0.5},
          ],
        }, (_) => true, parts: (id) => id == 'chicken');
      expect(cart.lines, {'chicken': 0.5, 'idli': 1});
      expect(cart.total((id) => id == 'chicken' ? 24000 : 4000), 16000);
      expect(cart.toItems().first, {'product_id': 'chicken', 'qty': 0.5});
      cart.add('chicken', 1);
      expect(cart.qtyOf('chicken'), 1.5);
    });

    test('the amount is said the way people say it', () {
      expect(askodoxAmountWords(0.5, 'kg', 'te'), 'అర కిలో');
      expect(askodoxAmountWords(0.25, 'kg', 'te'), 'పావు కిలో');
      expect(askodoxAmountWords(0.3, 'kg', 'te'), '300 గ్రాములు');
      expect(askodoxAmountWords(1, 'kg', 'te'), '1 కిలో');
      expect(askodoxAmountWords(2.5, 'kg', 'te'), '2.5 కిలోలు');
      expect(askodoxAmountWords(0.5, 'l', 'en'), 'half litre');
      expect(askodoxAmountWords(2, 'plate', 'te'), '2');
      expect(askodoxAmountWords(0.5, 'dozen', 'te'), 'అర డజను');
      expect(askodoxAmountWords(0.25, 'dozen', 'te'), '3 పీసులు');
      expect(askodoxAmountWords(2, 'moora', 'te'), '2 మూరలు');
      expect(askodoxUnitName('moora', 'te'), 'మూర');
    });

    test('- and + go by half a kilo for weighed items, by one for the rest', () {
      expect(askodoxNextQty(1, up: true, parts: true), 1.5);
      expect(askodoxNextQty(1, up: false, parts: true), 0.5);
      expect(askodoxNextQty(0.5, up: false, parts: true), 0.25);
      expect(askodoxNextQty(0.25, up: false, parts: true), 0);
      expect(askodoxNextQty(2, up: false, parts: false), 1);
    });

    test('order lines and the read-back follow the cart', () {
      final cart = AskodoxDeskCart()
        ..add('idli', 2)
        ..add('dosa');
      expect(cart.toItems(), [
        {'product_id': 'idli', 'qty': 2},
        {'product_id': 'dosa', 'qty': 1},
      ]);
      expect(askodoxDeskReadBack(cart, (id) => id == 'idli' ? 'Idli' : 'Dosa'), '2 Idli, 1 Dosa');
    });
  });

  test('paid = the payment notice matched or the owner confirmed', () {
    expect(askodoxDeskPaid('matched'), isTrue);
    expect(askodoxDeskPaid('confirmed'), isTrue);
    expect(askodoxDeskPaid('pending'), isFalse);
    expect(askodoxDeskPaid('cancelled'), isFalse);
  });

  test('the owner PIN is kept as a salted hash; 4-6 digits only', () {
    final a = askodoxDeskPinHash('1234', 'x');
    expect(a, isNot(contains('1234')));
    expect(askodoxDeskPinHash('1234', 'x'), a);
    expect(askodoxDeskPinHash('1234', 'y'), isNot(a));
    expect(askodoxDeskPinValid('1234'), isTrue);
    expect(askodoxDeskPinValid('123456'), isTrue);
    expect(askodoxDeskPinValid('123'), isFalse);
    expect(askodoxDeskPinValid('12a4'), isFalse);
  });

  test('idle: welcome never times out, paying waits longest', () {
    expect(askodoxDeskIdleFor(AskodoxDeskStage.welcome), Duration.zero);
    expect(askodoxDeskIdleFor(AskodoxDeskStage.order), askodoxDeskIdle);
    expect(askodoxDeskIdleFor(AskodoxDeskStage.pay) > askodoxDeskIdle, isTrue);
  });

  test('eat here and parcel are both takeaway orders; the kitchen reads the way in the note', () {
    expect(askodoxDeskWayOrder(AskodoxDeskWay.eatHere).kind, 'takeaway');
    expect(askodoxDeskWayOrder(AskodoxDeskWay.eatHere).note, contains('Eat here'));
    expect(askodoxDeskWayOrder(AskodoxDeskWay.parcel).note, contains('Parcel'));
  });

  test('layout size follows the width the page really has', () {
    expect(askodoxScreenSizeFor(360), AskodoxScreenSize.phone);
    expect(askodoxScreenSizeFor(430), AskodoxScreenSize.phone);
    expect(askodoxScreenSizeFor(744), AskodoxScreenSize.smallTablet); // iPad mini portrait
    expect(askodoxScreenSizeFor(1024), AskodoxScreenSize.largeTablet); // iPad landscape
    expect(askodoxGridColumns(360, minTile: 170), 2);
    expect(askodoxGridColumns(1194, minTile: 170, max: 5), 5);
  });
}
