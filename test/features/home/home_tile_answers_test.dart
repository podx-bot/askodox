import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/domain/home_tile_answers.dart';

// Owner 2026-12-04 (app audit): Home tiles answer from the shop's own numbers at once, never "tell me your goal".
void main() {
  const hub = {
    'sales': {'paise': 425000, 'bills': 14},
    'split': {'cash_paise': 300000, 'online_paise': 125050},
    'dues': {'paise': 120000, 'people': 3},
    'sounds': 9,
  };

  test('sales tile says bills and the rupees, Indian grouping', () {
    expect(askodoxShopTileAnswer('sales', hub, te: true), 'ఈ రోజు 14 బిల్లులు, అమ్మకం ₹4,250.');
    expect(askodoxShopTileAnswer('sales', {'sales': {'paise': 12345600, 'bills': 2}}, te: false),
        'Today 2 bills, sales ₹1,23,456.');
  });

  test('payments tile splits cash and online', () {
    expect(askodoxShopTileAnswer('payments', hub, te: false),
        'In today: cash ₹3,000, online ₹1,250.50. Payment sound 9 times.');
  });

  test('dues tile and empty days', () {
    expect(askodoxShopTileAnswer('dues', hub, te: false), contains('3 people owe you ₹1,200'));
    expect(askodoxShopTileAnswer('sales', const {}, te: true), 'ఈ రోజు ఇంకా బిల్లులు లేవు.');
    expect(askodoxShopTileAnswer('dues', const {}, te: true), 'ఎవరూ బాకీ లేరు.');
  });
}
