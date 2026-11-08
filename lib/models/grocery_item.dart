import 'package:flutter/material.dart';

enum ItemCategory {
  dairy('Dairy', Icons.local_drink_outlined),
  produce('Produce', Icons.eco_outlined),
  meat('Meat and fish', Icons.set_meal_outlined),
  bakery('Bakery', Icons.bakery_dining_outlined),
  pantry('Pantry', Icons.kitchen_outlined),
  beverages('Beverages', Icons.local_cafe_outlined),
  snacks('Snacks', Icons.fastfood_outlined),
  household('Household', Icons.cleaning_services_outlined),
  other('Other', Icons.category_outlined);

  final String label;
  final IconData icon;
  const ItemCategory(this.label, this.icon);
}

const itemUnits = ['pcs', 'kg', 'g', 'L', 'ml', 'pack', 'dozen'];

String formatQty(double q) =>
    q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(1);

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

class GroceryItem {
  final String id;
  final String name;
  final ItemCategory category;
  final double quantity;
  final String unit;
  final DateTime? expiryDate;
  final double lowStockThreshold;

  /// When the item was first stored (epoch milliseconds). Used for ordering.
  final int? createdAt;

  const GroceryItem({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.lowStockThreshold,
    this.expiryDate,
    this.createdAt,
  });

  /// Fields stored in Firestore (the id is the document id, createdAt is added
  /// by the inventory service).
  Map<String, dynamic> toMap() => {
        'name': name,
        'category': category.name,
        'quantity': quantity,
        'unit': unit,
        'lowStockThreshold': lowStockThreshold,
        'expiryDate': expiryDate?.millisecondsSinceEpoch,
      };

  factory GroceryItem.fromMap(String id, Map<String, dynamic> m) {
    final exp = m['expiryDate'];
    return GroceryItem(
      id: id,
      name: (m['name'] ?? '') as String,
      category: ItemCategory.values.firstWhere(
        (c) => c.name == m['category'],
        orElse: () => ItemCategory.other,
      ),
      quantity: (m['quantity'] as num?)?.toDouble() ?? 0,
      unit: (m['unit'] ?? 'pcs') as String,
      lowStockThreshold: (m['lowStockThreshold'] as num?)?.toDouble() ?? 1,
      expiryDate:
          exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt()) : null,
      createdAt: (m['createdAt'] as num?)?.toInt(),
    );
  }

  bool get isLowStock => quantity <= lowStockThreshold;

  int? get daysToExpiry {
    final e = expiryDate;
    if (e == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(e.year, e.month, e.day).difference(today).inDays;
  }

  bool get isExpired => (daysToExpiry ?? 0) < 0;

  bool get expiresSoon {
    final d = daysToExpiry;
    return d != null && d >= 0 && d <= 3;
  }

  String? get expiryLabel {
    final d = daysToExpiry;
    if (d == null) return null;
    if (d < 0) return 'Expired';
    if (d == 0) return 'Expires today';
    if (d <= 3) return 'Expires in $d ${d == 1 ? 'day' : 'days'}';
    return null;
  }
}

/// Lower-cases a name and folds simple plurals so "Egg" and "Eggs" match.
String nameKey(String name) {
  var k = name.trim().toLowerCase();
  if (k.endsWith('ies') && k.length > 4) {
    k = '${k.substring(0, k.length - 3)}y';
  } else if (k.endsWith('oes') && k.length > 4) {
    k = k.substring(0, k.length - 2);
  } else if (k.endsWith('s') && !k.endsWith('ss') && k.length > 2) {
    k = k.substring(0, k.length - 1);
  }
  return k;
}
