import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

GroceryItem item(double qty, String unit, {double? threshold}) => GroceryItem(
      id: 'i',
      name: 'Thing',
      category: ItemCategory.pantry,
      quantity: qty,
      unit: unit,
      lowStockThreshold: threshold,
    );

void main() {
  group('default threshold per unit', () {
    test('values', () {
      expect(GroceryItem.defaultLowStockFor('kg'), 0.5);
      expect(GroceryItem.defaultLowStockFor('L'), 0.5);
      expect(GroceryItem.defaultLowStockFor('dozen'), 0.5);
      expect(GroceryItem.defaultLowStockFor('g'), 250);
      expect(GroceryItem.defaultLowStockFor('ml'), 250);
      expect(GroceryItem.defaultLowStockFor('pcs'), 1);
      expect(GroceryItem.defaultLowStockFor('pack'), 1);
      expect(GroceryItem.defaultLowStockFor('bunch'), 1); // unknown unit
    });

    test('every unit the app offers has a default', () {
      for (final u in itemUnits) {
        expect(GroceryItem.defaultLowStockFor(u), greaterThan(0), reason: u);
      }
    });
  });

  group('kg and L (low at or below 0.5)', () {
    test('1 kg rice is NOT low', () => expect(item(1, 'kg').isLowStock, isFalse));
    test('0.6 kg is not low', () => expect(item(0.6, 'kg').isLowStock, isFalse));
    test('0.5 kg is low', () => expect(item(0.5, 'kg').isLowStock, isTrue));
    test('0.2 kg is low', () => expect(item(0.2, 'kg').isLowStock, isTrue));
    test('0 kg is low', () => expect(item(0, 'kg').isLowStock, isTrue));
    test('1 L is NOT low', () => expect(item(1, 'L').isLowStock, isFalse));
    test('0.5 L is low', () => expect(item(0.5, 'L').isLowStock, isTrue));
  });

  group('g and ml (low at or below 250)', () {
    test('251 g is not low', () => expect(item(251, 'g').isLowStock, isFalse));
    test('250 g is low', () => expect(item(250, 'g').isLowStock, isTrue));
    test('100 g is low', () => expect(item(100, 'g').isLowStock, isTrue));
    test('500 ml is not low', () => expect(item(500, 'ml').isLowStock, isFalse));
    test('250 ml is low', () => expect(item(250, 'ml').isLowStock, isTrue));
  });

  group('pcs and pack (low at or below 1)', () {
    test('2 pcs is not low', () => expect(item(2, 'pcs').isLowStock, isFalse));
    test('1 pcs is low', () => expect(item(1, 'pcs').isLowStock, isTrue));
    test('0 pcs is low', () => expect(item(0, 'pcs').isLowStock, isTrue));
    test('2 pack is not low', () => expect(item(2, 'pack').isLowStock, isFalse));
    test('1 pack is low', () => expect(item(1, 'pack').isLowStock, isTrue));
  });

  group('dozen (low at or below 0.5)', () {
    test('1 dozen eggs is NOT low',
        () => expect(item(1, 'dozen').isLowStock, isFalse));
    test('2 dozen is not low', () => expect(item(2, 'dozen').isLowStock, isFalse));
    test('0.5 dozen is low', () => expect(item(0.5, 'dozen').isLowStock, isTrue));
    test('0 dozen is low', () => expect(item(0, 'dozen').isLowStock, isTrue));
  });

  group("the user's own threshold wins", () {
    test('a higher own threshold makes 1 kg low', () {
      expect(item(1, 'kg', threshold: 2).isLowStock, isTrue);
    });
    test('a lower own threshold keeps 0.5 kg not low', () {
      expect(item(0.5, 'kg', threshold: 0.2).isLowStock, isFalse);
    });
    test('own threshold 0 means low only when empty', () {
      expect(item(0.1, 'kg', threshold: 0).isLowStock, isFalse);
      expect(item(0, 'kg', threshold: 0).isLowStock, isTrue);
    });
    test('own threshold is kept through Firestore', () {
      final back = GroceryItem.fromMap('i', item(3, 'pcs', threshold: 6).toMap());
      expect(back.lowStockThreshold, 6);
      expect(back.isLowStock, isTrue);
    });
    test('a typed 1 on kg survives a save and reload (not mistaken for the old default)', () {
      final back = GroceryItem.fromMap('i', item(1, 'kg', threshold: 1).toMap());
      expect(back.lowStockThreshold, 1);
      expect(back.isLowStock, isTrue);
    });
    test('saving clears the old key so it cannot be misread later', () {
      expect(item(1, 'kg', threshold: 2).toMap()['lowStockThreshold'], isNull);
    });
    test('bad stored values are treated as not set', () {
      for (final bad in <Object?>['abc', -3, double.nan, null]) {
        final i = GroceryItem.fromMap('i', {'unit': 'kg', 'quantity': 1, 'lowStockAt': bad});
        expect(i.lowStockThreshold, isNull, reason: '$bad');
        expect(i.isLowStock, isFalse, reason: '$bad');
      }
    });
    test('repeated small subtractions still reach the 0.5 kg alert', () {
      var q = 1.0;
      for (var n = 0; n < 5; n++) {
        q -= 0.1;
      }
      expect(item(q, 'kg').isLowStock, isTrue);
    });
    test('no own threshold stays unset through Firestore', () {
      final back = GroceryItem.fromMap('i', item(1, 'kg').toMap());
      expect(back.lowStockThreshold, isNull);
      expect(back.isLowStock, isFalse);
    });
  });

  group('items saved by older versions', () {
    Map<String, dynamic> stored(num threshold, String unit, num qty) => {
          'name': 'Eggs',
          'category': 'dairy',
          'quantity': qty,
          'unit': unit,
          'lowStockThreshold': threshold,
        };

    test('the old automatic 1 is read as "not set": 1 dozen is no longer low', () {
      final i = GroceryItem.fromMap('i', stored(1, 'dozen', 1));
      expect(i.lowStockThreshold, isNull);
      expect(i.isLowStock, isFalse);
    });
    test('the old automatic 1 on 1 kg is no longer low, 0.5 kg is', () {
      expect(GroceryItem.fromMap('i', stored(1, 'kg', 1)).isLowStock, isFalse);
      expect(GroceryItem.fromMap('i', stored(1, 'kg', 0.5)).isLowStock, isTrue);
    });
    test('any other stored number is the user\'s own and is kept', () {
      final i = GroceryItem.fromMap('i', stored(6, 'pcs', 5));
      expect(i.lowStockThreshold, 6);
      expect(i.isLowStock, isTrue);
    });
    test('a missing field means not set', () {
      final i = GroceryItem.fromMap('i', {'name': 'Salt', 'unit': 'g', 'quantity': 300});
      expect(i.lowStockThreshold, isNull);
      expect(i.isLowStock, isFalse);
    });
  });

  test('changing the unit changes the default the item follows', () {
    expect(item(300, 'g').isLowStock, isFalse);
    expect(item(300, 'kg').isLowStock, isFalse);
    expect(item(0.3, 'kg').isLowStock, isTrue);
  });
}
