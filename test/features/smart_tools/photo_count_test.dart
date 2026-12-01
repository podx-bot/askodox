import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/smart_tools/domain/photo_count.dart';
import 'package:podx/features/smart_tools/domain/tool_intent_router.dart';
import 'package:podx/features/steps/presentation/item_details_steps_screen.dart';
import 'package:podx/features/steps/presentation/selfshop_steps_screens.dart';

void main() {
  test('dots come only from valid points', () {
    final dots = askodoxCountDotsFrom([
      [10, 20],
      [1001, 5],
      'x',
      [3.6, 4.4]
    ]);
    expect([for (final d in dots) '${d.x},${d.y}'], ['10,20', '4,4']);
    expect(askodoxCountDotsFrom(null), isEmpty);
  });

  test('tap removes the nearest dot, else adds one', () {
    var dots = [const AskodoxCountDot(100, 100), const AskodoxCountDot(500, 500)];
    dots = askodoxCountTap(dots, 110, 95);
    expect(dots.length, 1);
    dots = askodoxCountTap(dots, 900, 900);
    expect(dots.length, 2);
    expect(dots.last.x, 900);
  });

  test('compare with the list', () {
    expect(askodoxCountCompare(5, null, false), '');
    expect(askodoxCountCompare(5, 5, false), 'Matches ✓ (5)');
    expect(askodoxCountCompare(7, 5, false), contains('+2'));
    expect(askodoxCountShareText('bricks', [3, 4], false), contains('Total: 7'));
  });

  test('self-shopping pieces only for whole quantities', () {
    expect(askodoxSelfShopPieces([
      {'qty_milli': 2000},
      {'qty_milli': 1000}
    ]), 3);
    expect(askodoxSelfShopPieces([
      {'qty_milli': 2500}
    ]), isNull);
  });

  test('chat words open the count tool', () {
    expect(askodoxToolIntent('ఇవి లెక్కపెట్టు')?.tool.id, 'photo_count');
  });

  test('shelf count expects the stock book only for whole tracked pieces', () {
    expect(askodoxShelfExpect({'stock_milli': 24000}), 24);
    expect(askodoxShelfExpect({'stock_milli': 2500}), isNull);
    expect(askodoxShelfExpect({'stock_milli': null}), isNull);
    expect(askodoxShelfExpect(null), isNull);
  });
}
