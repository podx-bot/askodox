import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/calls/call_order_panel.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

class _NoApi implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  test('owner 2026-12-02: spoken words in a shop call fill the order step by step, no AI', () {
    final said = <String>[];
    final o = AskodoxCallOrderController(AskodoxPosRepository(_NoApi()), 'biz_test1234', te: true, speak: said.add)
      ..menu = const [
        {'id': 'p1', 'name': 'Chicken Biryani', 'name_te': 'చికెన్ బిర్యానీ', 'price_paise': 9900, 'unit': 'pcs', 'available': true},
        {'id': 'p2', 'name': 'Veg Biryani', 'price_paise': 8000, 'unit': 'pcs', 'available': true},
      ]
      ..step = AskodoxCallOrderStep.what;
    expect(o.hear('how far is the shop'), isFalse, reason: 'other questions go to ASKODOX Answer');
    expect(o.hear('2 chicken biryani'), isTrue);
    expect(o.qty['p1'], 2);
    expect(o.totalPaise, 19800);
    expect(o.step, AskodoxCallOrderStep.way);
    expect(o.hear('డెలివరీ'), isTrue);
    expect(o.way, 'delivery');
    expect(o.hear('UPI'), isTrue);
    expect(o.pay, 'online');
    expect(o.step, AskodoxCallOrderStep.confirm);
    expect(said.last, contains('₹198'));
  });
}
