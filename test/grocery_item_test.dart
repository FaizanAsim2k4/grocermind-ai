import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

void main() {
  test('GroceryItem survives a round trip through its Firestore map', () {
    final expiry = DateTime(2026, 11, 20);
    final item = GroceryItem(
      id: 'abc',
      name: 'Milk',
      category: ItemCategory.dairy,
      quantity: 1.5,
      unit: 'L',
      lowStockThreshold: 2,
      expiryDate: expiry,
    );

    final back = GroceryItem.fromMap('abc', {
      ...item.toMap(),
      'createdAt': 1234,
    });

    expect(back.id, 'abc');
    expect(back.name, 'Milk');
    expect(back.category, ItemCategory.dairy);
    expect(back.quantity, 1.5);
    expect(back.unit, 'L');
    expect(back.lowStockThreshold, 2);
    expect(back.expiryDate, expiry);
    expect(back.createdAt, 1234);
  });

  test('missing or unknown fields fall back to safe defaults', () {
    final item = GroceryItem.fromMap('x', {'name': 'Salt', 'category': 'nope'});
    expect(item.category, ItemCategory.other);
    expect(item.quantity, 0);
    expect(item.unit, 'pcs');
    expect(item.expiryDate, isNull);
  });
}
