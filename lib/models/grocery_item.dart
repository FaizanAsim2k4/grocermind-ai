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

  const GroceryItem({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.lowStockThreshold,
    this.expiryDate,
  });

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
