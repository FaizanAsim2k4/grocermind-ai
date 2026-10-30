import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/ocr/receipt_parser.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

void main() {
  const receipt = '''
AL-FATAH SUPER STORE
Johar Town, Lahore
Date: 12/10/2026  Time: 18:42
Olpers Milk 1L        2   240.00   480.00
Basmati Rice 5kg      1   2450.00
EGGS 12 pcs               420.00
Tomatoes 1.5 kg           225.00
Lays Chips x3             150.00
SUBTOTAL                  3725.00
TOTAL                     3725.00
THANK YOU
''';

  group('TC-12: clear receipt', () {
    test('extracts the item lines and ignores headers and totals', () {
      final items = ReceiptParser.parse(receipt);
      expect(items.map((i) => i.name).toList(),
          ['Olpers Milk', 'Basmati Rice', 'Eggs', 'Tomatoes', 'Lays Chips']);
    });

    test('quantity and unit', () {
      final items = ReceiptParser.parse(receipt);
      expect(items[0].quantity, 2);
      expect(items[0].unit, 'L');
      expect(items[1].quantity, 5);
      expect(items[1].unit, 'kg');
      expect(items[2].quantity, 12);
      expect(items[2].unit, 'pcs');
      expect(items[3].quantity, 1.5);
      expect(items[4].quantity, 3);
    });

    test('guesses categories', () {
      final items = ReceiptParser.parse(receipt);
      expect(items[0].category, ItemCategory.dairy);
      expect(items[1].category, ItemCategory.pantry);
      expect(items[3].category, ItemCategory.produce);
    });

    test('"2 x Eggs" style', () {
      final items = ReceiptParser.parse('2 x Eggs 3.00\n1 x Bread 1.50\nTOTAL 7.50');
      expect(items.length, 2);
      expect(items[0].name, 'Eggs');
      expect(items[0].quantity, 2);
    });

    test('receipt without prices', () {
      final items = ReceiptParser.parse('Milk\nSugar 2kg\nBread');
      expect(items.length, 3);
      expect(items[1].quantity, 2);
      expect(items[1].unit, 'kg');
    });
  });

  group('TC-13: blurry or invalid image', () {
    test('garbage text gives no items', () {
      expect(ReceiptParser.parse('l1 . ,, ~~ 3 ## 4'), isEmpty);
    });

    test('empty text gives no items', () {
      expect(ReceiptParser.parse(''), isEmpty);
    });
  });
}
