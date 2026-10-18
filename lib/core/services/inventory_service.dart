import 'package:flutter/foundation.dart';

import '../../models/grocery_item.dart';

/// MOCK inventory (in memory). Starts with a few sample items so you can see
/// every state. To start empty, delete the line `_items.addAll(_sample());`.
/// With Firebase/Django later, only this file changes.
class InventoryService extends ChangeNotifier {
  InventoryService() {
    _items.addAll(_sample());
  }

  final List<GroceryItem> _items = [];

  List<GroceryItem> get items => List.unmodifiable(_items);

  List<GroceryItem> get lowStockItems =>
      _items.where((i) => i.isLowStock).toList();

  List<GroceryItem> get attentionItems => _items
      .where((i) => i.isLowStock || i.isExpired || i.expiresSoon)
      .toList();

  GroceryItem? byId(String id) {
    for (final i in _items) {
      if (i.id == id) return i;
    }
    return null;
  }

  String newId() => DateTime.now().microsecondsSinceEpoch.toString();

  void add(GroceryItem item) {
    _items.insert(0, item);
    notifyListeners();
  }

  void update(GroceryItem item) {
    final index = _items.indexWhere((i) => i.id == item.id);
    if (index == -1) return;
    _items[index] = item;
    notifyListeners();
  }

  /// Returns the index the item had, so it can be restored (undo).
  int remove(String id) {
    final index = _items.indexWhere((i) => i.id == id);
    if (index == -1) return 0;
    _items.removeAt(index);
    notifyListeners();
    return index;
  }

  void restore(GroceryItem item, int index) {
    _items.insert(index.clamp(0, _items.length), item);
    notifyListeners();
  }

  List<GroceryItem> _sample() {
    final now = DateTime.now();
    DateTime inDays(int d) => now.add(Duration(days: d));
    return [
      GroceryItem(
          id: 's1', name: 'Milk', category: ItemCategory.dairy,
          quantity: 1, unit: 'L', lowStockThreshold: 2, expiryDate: inDays(2)),
      GroceryItem(
          id: 's2', name: 'Eggs', category: ItemCategory.dairy,
          quantity: 12, unit: 'pcs', lowStockThreshold: 6, expiryDate: inDays(10)),
      GroceryItem(
          id: 's3', name: 'Basmati rice', category: ItemCategory.pantry,
          quantity: 5, unit: 'kg', lowStockThreshold: 1),
      GroceryItem(
          id: 's4', name: 'Tomatoes', category: ItemCategory.produce,
          quantity: 0.5, unit: 'kg', lowStockThreshold: 1, expiryDate: inDays(1)),
      GroceryItem(
          id: 's5', name: 'Bread', category: ItemCategory.bakery,
          quantity: 1, unit: 'pack', lowStockThreshold: 1, expiryDate: inDays(-1)),
    ];
  }
}
