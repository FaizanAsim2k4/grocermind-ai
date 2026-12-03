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

    test('text read off a phone home screen gives no items', () {
      // What the on-phone reader returned for a screenshot of an Android home screen.
      const homeScreen = 'Thu, Nov 19\nGrocerMind AI\n'
          'Play Store Gmail Photos YouTube\nG\nSearch';
      expect(ReceiptParser.parse(homeScreen), isEmpty);
    });

    test('unrelated words without prices give no items', () {
      expect(ReceiptParser.parse('Settings\nBattery\nWi-Fi\nBluetooth\nDisplay'),
          isEmpty);
    });

    test('a page of text with one stray number gives no items', () {
      expect(ReceiptParser.parse('Page 3\nChapter Two\nThe Long Road Home'),
          isEmpty);
    });

    test('dates and page numbers are not prices, even on two lines', () {
      // Two lines ending in small numbers must not turn the text into a "priced receipt".
      expect(
          ReceiptParser.parse(
              'Page 3\nChapter 2\nThe Long Road Home\nThu, Nov 19\nWi-Fi 5'),
          isEmpty);
    });

    test('a huge number from garbled OCR does not crash the parser', () {
      expect(
          () => ReceiptParser.parse(
              'Milk 99999999999999999999 5.00\nBread 80.00\nTOTAL 85.00'),
          returnsNormally);
    });

    test('a very long noise line is ignored', () {
      final noise = '${'7 ' * 150}Fizz';
      expect(ReceiptParser.parse('$noise\nZorbo Fizz 120.00'),
          hasLength(1));
    });
  });

  group('TC-13 does not break plain lists or unknown brands', () {
    test('unpriced lines keep recognised food and anything with a quantity', () {
      final items = ReceiptParser.parse(
          'Milk\nSugar 2kg\nBread\nQuinoa 1kg\n2 x Mystery\nBlah blah');
      expect(items.map((i) => i.name).toList(),
          ['Milk', 'Sugar', 'Bread', 'Quinoa', 'Mystery']);
      expect(items[3].quantity, 1);
      expect(items[3].unit, 'kg');
      expect(items[4].quantity, 2);
    });

    test('a receipt where OCR kept only one price still gives that item', () {
      final items = ReceiptParser.parse('Zorbo Fizz 120.00');
      expect(items.map((i) => i.name).toList(), ['Zorbo Fizz']);
    });

    test('whole-number prices still work for recognised items', () {
      // Integer prices are not counted as prices, so recognised food (or a quantity)
      // is what keeps a line.
      final items = ReceiptParser.parse('Milk 240\nBread 80\nRice 5kg 600');
      expect(items.map((i) => i.name).toList(), ['Milk', 'Bread', 'Rice']);
    });

    test('unknown brand names are accepted when the receipt has prices', () {
      final items =
          ReceiptParser.parse('Zorbo Fizz 120.00\nWixy Pops 80.00\nTOTAL 200.00');
      expect(items.map((i) => i.name).toList(), ['Zorbo Fizz', 'Wixy Pops']);
    });
  });
}
