import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/remote_ai.dart';
import 'package:grocermind_ai/features/ocr/receipt_parser.dart';
import 'package:grocermind_ai/features/voice/voice_parser.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

GroceryItem item(String name, double qty, {String unit = 'pcs', double? threshold}) =>
    GroceryItem(
        id: 'i', name: name, category: ItemCategory.pantry, quantity: qty, unit: unit,
        lowStockThreshold: threshold);

void main() {
  group('the "9223372036854775807 pcs" bug', () {
    test('formatQty never prints int64 max and never throws', () {
      expect(formatQty(1e30), '99999');
      expect(formatQty(9.223372036854775807e18), '99999');
      expect(formatQty(double.infinity), '0');
      expect(formatQty(double.nan), '0');
      expect(formatQty(double.negativeInfinity), '0');
    });

    test('formatQty shows up to 3 decimals', () {
      expect(formatQty(12), '12');
      expect(formatQty(1.5), '1.5');
      expect(formatQty(0.25), '0.25');
      expect(formatQty(0.125), '0.125');
      expect(formatQty(100), '100');
      expect(formatQty(0), '0');
      expect(formatQty(1000), '1000');
      expect(formatQty(0.001), '0.001');
      expect(formatQty(99999), '99999');
      expect(formatQty(-0.0), '0');
      expect(formatQty(-0.0001), '0');
    });

    test('stored junk is capped or zeroed when loaded', () {
      for (final bad in [9223372036854775807, 1e30, 100000, double.infinity]) {
        final i = GroceryItem.fromMap('i', {'name': 'Rice', 'quantity': bad, 'unit': 'pcs'});
        expect(i.quantity, maxStoredQuantity, reason: '$bad');
      }
      for (final bad in [double.nan, -5, 'abc', null, true]) {
        final i = GroceryItem.fromMap('i', {'name': 'Rice', 'quantity': bad, 'unit': 'pcs'});
        expect(i.quantity, 0, reason: '$bad');
      }
    });

    test('odd stored names and units do not crash the loader', () {
      final i = GroceryItem.fromMap('i', {'name': 42, 'unit': 'furlongs', 'quantity': 2});
      expect(i.name, '42');
      expect(i.unit, 'pcs');
      final j = GroceryItem.fromMap('i', {});
      expect(j.name, '');
      expect(j.quantity, 0);
    });

    test('sanitized() is what gets written', () {
      final s = item('  Rice   long  ', 1e30, threshold: 1e20).sanitized();
      expect(s.name, 'Rice long');
      expect(s.quantity, maxStoredQuantity);
      expect(s.lowStockThreshold, maxStoredQuantity);
      expect(item('X', -3).sanitized().quantity, 0);
      expect(item('X', double.nan).sanitized().quantity, 0);
      expect(item('X', 1.23456).sanitized().quantity, 1.235);
      expect(item('X', 2, unit: 'parsec').sanitized().unit, 'pcs');
    });
  });

  test('stored thresholds are clamped on load', () {
    final i = GroceryItem.fromMap('i', {'name': 'A', 'quantity': 1, 'unit': 'pcs', 'lowStockAt': 1e30});
    expect(i.lowStockThreshold, maxStoredQuantity);
  });

  group('cleanQuantity', () {
    test('accepts normal values and rounds to 3 decimals', () {
      expect(cleanQuantity(0, 'pcs'), 0);
      expect(cleanQuantity(2.5, 'kg'), 2.5);
      expect(cleanQuantity(1.23456, 'L'), 1.235);
      expect(cleanQuantity(50, 'pcs'), 50);
      expect(cleanQuantity(500, 'g'), 500);
      expect(cleanQuantity(50000, 'ml'), 50000);
    });
    test('rejects bad values', () {
      for (final bad in [null, -1, 50.5, 99999.5, 100000, double.nan, double.infinity, 1e30]) {
        expect(cleanQuantity(bad, 'kg'), isNull, reason: '$bad');
      }
      expect(cleanQuantity(50001, 'g'), isNull);
    });
  });

  group('names', () {
    test('trimmed, spaces collapsed, emoji and Urdu kept', () {
      expect(cleanName('   '), '');
      expect(cleanName('  Brown   bread  '), 'Brown bread');
      expect(cleanName('Apples 🍎'), 'Apples 🍎');
      expect(cleanName('چینی'), 'چینی');
    });
    test('long names are cut by characters, not in the middle of an emoji', () {
      final long = '🍎' * 100;
      final cut = cleanName(long);
      expect(cut.runes.length, maxNameLength);
      expect(cut, isNot(contains('\uFFFD')));
      expect(cleanName('a' * 500).length, maxNameLength);
    });
  });

  group('voice commands with absurd input', () {
    ParseResult p(String s) => VoiceCommandParser.parse(s);

    test('normal commands still work', () {
      expect(p('Add 2 kg sugar').commands.single.quantity, 2);
      final eggs = p('add 1 dozen eggs').commands.single;
      expect(eggs.unit, 'dozen');
      expect(eggs.quantity, 1);
      expect(p('remove milk').commands.single.action, VoiceAction.remove);
      expect(p('add 50 kg rice').commands.single.quantity, 50);
    });

    test('an amount over the limit is kept so the review screen can say why', () {
      for (final s in ['add 99999 kg rice', 'add 51 pcs eggs', 'add 100000 kg rice']) {
        final c = p(s).commands.single;
        expect(c.quantity, greaterThan(maxQuantityFor(c.unit)), reason: s);
      }
    });

    test('junk, infinite, scientific, zero and negative amounts are not commands', () {
      for (final s in [
        'add 99999999999999999999 pcs rice', 'add ${'9' * 400} kg rice',
        'add 0 kg sugar', 'add -5 kg sugar', 'add 1e30 kg sugar', 'remove 50000000000 kg milk',
        'update milk to ${'9' * 400}',
      ]) {
        expect(p(s).commands, isEmpty, reason: s);
      }
    });

    test('nonsense and empty text give no commands and no crash', () {
      for (final s in ['blah blah nonsense', '', '   ', '!!!', '😀😀']) {
        expect(p(s).commands, isEmpty, reason: s);
      }
    });

    test('update to zero is allowed (used up)', () {
      expect(p('update milk to 0').commands.single.quantity, 0);
    });

    test('decimals are rounded to 3 places', () {
      expect(p('add 1.23456 kg sugar').commands.single.quantity, 1.235);
    });

    test('Urdu-English mix: kilo, aur', () {
      expect(p('add 2 kilo cheeni').commands.single.unit, 'kg');
      final r = p('add 2 kg cheeni aur 1 dozen anday');
      expect(r.commands.length, 2);
      expect(r.commands[1].unit, 'dozen');
    });

    test('a very long name is cut', () {
      final c = p('add 2 kg ${'a' * 300}').commands.single;
      expect(c.name.length, lessThanOrEqualTo(maxNameLength));
    });
  });

  group('receipts', () {
    List<String> names(String t) => ReceiptParser.parse(t).map((i) => i.name).toList();

    test('quantity written as "qty 2" is a count', () {
      final i = ReceiptParser.parse('Milk 2 L   qty 2   480.00').single;
      expect(i.name, 'Milk');
      expect(i.quantity, 4);
      expect(i.unit, 'L');
      expect(ReceiptParser.parse('Sugar 1kg  Qty 3   450.00').single.quantity, 3);
    });

    test('column headers and totals, tax and item counts are not items', () {
      const text = 'Description Qty Rate Amount\nEggs 12 pcs  420.00\nSUBTOTAL 3725.00\nGST 17%  540.00\n'
          'TAX 12.50\nITEM COUNT: 5\nTOTAL ITEMS 3\nChange due 100.00\nCash 1000.00';
      expect(names(text), ['Eggs']);
    });

    test('weights and two-decimal prices', () {
      final items = ReceiptParser.parse('Tomatoes 1.5 kg   225.00\nFlour 500 g   120.00\nOil 1 L  550.00');
      expect(items.map((i) => '${i.quantity}${i.unit}').toList(), ['1.5kg', '500.0g', '1.0L']);
    });

    test('a garbled huge amount is dropped, the rest is kept', () {
      expect(names('Rice 99999999999999999999 kg   500.00\nEggs 12 pcs   420.00'), ['Eggs']);
    });

    test('a decimal Qty column is not turned into a fake item', () {
      expect(names('Milk Qty 2.00 480.00'), isNot(contains('Milk X')));
      expect(names('Milk Qty 1,5 480.00'), isNot(contains('Milk X')));
    });

    test('blank and non-receipt text give nothing', () {
      expect(names(''), isEmpty);
      expect(names('The quick brown fox jumps over the lazy dog'), isEmpty);
    });
  });

  group('server receipt rows', () {
    test('bad quantities and long names are cleaned', () {
      final items = RemoteAi.parseReceipt({
        'items': [
          {'name': '  Rice  ', 'quantity': 1e30, 'unit': 'kg'},
          {'name': 'Milk', 'quantity': -2, 'unit': 'L'},
          {'name': 'Eggs', 'quantity': 1.23456, 'unit': 'weird'},
          {'name': 'x' * 300, 'quantity': 1, 'unit': 'pcs'},
          {'name': '   ', 'quantity': 1},
        ]
      });
      expect(items.length, 4);
      expect(items[0].name, 'Rice');
      expect(items[0].quantity, 1); // over the limit -> default 1
      expect(items[1].quantity, 1);
      expect(items[2].quantity, 1.235);
      expect(items[2].unit, 'pcs');
      expect(items[3].name.length, maxNameLength);
    });
  });
}
