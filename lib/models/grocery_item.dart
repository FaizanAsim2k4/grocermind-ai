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

/// Largest quantity the app accepts. Anything bigger is a typing mistake or garbled
/// input (a huge double used to show as "9223372036854775807 pcs").
const maxQuantity = 99999.0;

/// Longest item name kept (counted in characters, so an emoji is one).
const maxNameLength = 60;

/// A usable quantity (finite, 0 to [maxQuantity], rounded to 3 decimals), or null
/// when [q] is missing, NaN, infinite, negative or too big. For input checks.
double? cleanQuantity(num? q) {
  if (q == null) return null;
  final v = q.toDouble();
  if (!v.isFinite || v < 0 || v > maxQuantity) return null;
  return (v * 1000).round() / 1000;
}

/// Always returns a safe quantity: bad values become 0, too big ones [maxQuantity].
/// For stored data and the last line of defence before writing.
double clampQuantity(num? q) {
  if (q == null) return 0;
  final v = q.toDouble();
  if (v.isNaN || v < 0) return 0;
  if (v > maxQuantity) return maxQuantity; // also catches +Infinity
  return (v * 1000).round() / 1000;
}

/// Trims, collapses runs of spaces and cuts to [maxNameLength] characters.
String cleanName(String s) {
  final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
  final runes = t.runes.toList();
  if (runes.length <= maxNameLength) return t;
  return String.fromCharCodes(runes.take(maxNameLength)).trim();
}

/// Shows up to 3 decimals without trailing zeros: 12, 1.5, 0.125. Never throws.
String formatQty(double q) {
  if (!q.isFinite || q.abs() < 0.0005) return '0';
  final v = q.clamp(-maxQuantity, maxQuantity).toStringAsFixed(3);
  return v.replaceFirst(RegExp(r'\.?0+$'), '');
}

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

class GroceryItem {
  final String id;
  final String name;
  final ItemCategory category;
  final double quantity;
  final String unit;
  final DateTime? expiryDate;
  /// The user's own "low at or below" value, or null to use [defaultLowStockFor]
  /// the item's unit. Everything that asks "is it low?" goes through [isLowStock].
  final double? lowStockThreshold;

  /// When the item was first stored (epoch milliseconds). Used for ordering.
  final int? createdAt;

  const GroceryItem({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    this.lowStockThreshold,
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
        // The user's own value (null = unit default). The old key is cleared so a
        // typed 1 can be told apart from the 1 that older versions saved.
        'lowStockAt': lowStockThreshold,
        'lowStockThreshold': null,
        'expiryDate': expiryDate?.millisecondsSinceEpoch,
      };

  factory GroceryItem.fromMap(String id, Map<String, dynamic> m) {
    final exp = m['expiryDate'];
    return GroceryItem(
      id: id,
      name: '${m['name'] ?? ''}',
      category: ItemCategory.values.firstWhere(
        (c) => c.name == m['category'],
        orElse: () => ItemCategory.other,
      ),
      quantity: clampQuantity(m['quantity'] is num ? m['quantity'] as num : null),
      unit: itemUnits.contains('${m['unit']}') ? '${m['unit']}' : 'pcs',
      lowStockThreshold: _storedThreshold(m),
      expiryDate:
          exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt()) : null,
      createdAt: (m['createdAt'] as num?)?.toInt(),
    );
  }

  /// The value used for the check: the user's own, else the unit's default.
  double get effectiveLowStockThreshold =>
      lowStockThreshold ?? defaultLowStockFor(unit);

  /// The one rule behind the "Low stock" label, the item colour, the home count
  /// and the "running low" notification.
  /// A copy that is safe to store: clean name, quantity and threshold within limits.
  GroceryItem sanitized() => GroceryItem(
        id: id,
        name: cleanName(name),
        category: category,
        quantity: clampQuantity(quantity),
        unit: itemUnits.contains(unit) ? unit : 'pcs',
        lowStockThreshold:
            lowStockThreshold == null ? null : clampQuantity(lowStockThreshold),
        expiryDate: expiryDate,
        createdAt: createdAt,
      );

  bool get isLowStock => quantity <= effectiveLowStockThreshold + 1e-9;

  /// Default "low at or below" per unit: kg, L and dozen 0.5; g and ml 250;
  /// pcs and pack 1.
  static double defaultLowStockFor(String unit) {
    switch (unit) {
      case 'kg':
      case 'L':
      case 'dozen':
        return 0.5;
      case 'g':
      case 'ml':
        return 250;
      default: // pcs, pack and anything unknown
        return 1;
    }
  }

  /// New saves keep the user's own value in `lowStockAt` (absent or null = not
  /// set). Items saved by older versions only have `lowStockThreshold`, and those
  /// versions always saved 1 without asking, so a stored 1 there is read as "not
  /// set"; any other number was typed by the user and is kept.
  static double? _storedThreshold(Map<String, dynamic> m) {
    if (m.containsKey('lowStockAt')) {
      final at = m['lowStockAt'];
      return at is num && at.isFinite && at >= 0 ? clampQuantity(at) : null;
    }
    final raw = m['lowStockThreshold'];
    if (raw is! num || !raw.isFinite || raw < 0) return null;
    final v = clampQuantity(raw);
    return v == 1 ? null : v;
  }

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
