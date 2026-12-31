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
  cooked('Cooked food', Icons.dinner_dining_outlined),
  other('Other', Icons.category_outlined);

  final String label;
  final IconData icon;
  const ItemCategory(this.label, this.icon);
}

const itemUnits = ['pcs', 'kg', 'g', 'L', 'ml', 'pack', 'dozen'];

/// The most items one pantry can hold. A pantry that already has more (it was bigger before
/// this limit existed) keeps everything; it just cannot add more.
const maxItems = 100;

String get pantryFullMessage =>
    'Your pantry is full ($maxItems items). Remove an item to add a new one.';

/// Largest quantity of one item for pcs, kg, L, pack and dozen.
const maxQuantity = 50.0;

/// Largest quantity for g and ml: the same amount as [maxQuantity] kg or L (50 kg = 50000 g).
const maxQuantitySmallUnit = 50000.0;

/// What is read from storage is never cut down to [maxQuantity]: an item stored with 80 kg
/// (before the limit) keeps showing 80 kg and can be lowered. This only stops junk such as
/// 9223372036854775807 ("9223372036854775807 pcs" was a real bug).
const maxStoredQuantity = 99999.0;

/// Longest item name kept (counted in characters, so an emoji is one).
const maxNameLength = 60;

/// The limit for one item in [unit]: [maxQuantity], or [maxQuantitySmallUnit] for g and ml.
double maxQuantityFor(String unit) =>
    (unit == 'g' || unit == 'ml') ? maxQuantitySmallUnit : maxQuantity;

/// "Quantity can be at most 50 kg." (50000 for g and ml).
String quantityLimitMessage(String unit) =>
    'Quantity can be at most ${formatQty(maxQuantityFor(unit))} $unit.';

/// A usable NEW quantity (finite, 0 up to the limit for [unit], rounded to 3 decimals), or
/// null when [q] is missing, NaN, infinite, negative or over the limit. For input checks.
double? cleanQuantity(num? q, String unit) {
  if (q == null) return null;
  final v = q.toDouble();
  if (!v.isFinite || v < 0 || v > maxQuantityFor(unit)) return null;
  return (v * 1000).round() / 1000;
}

/// Always returns a safe quantity for STORED data: bad values become 0, junk above
/// [maxStoredQuantity] is cut to it. It does not apply the per-item limit, so old items
/// above 50 are kept as they are.
double clampQuantity(num? q) {
  if (q == null) return 0;
  final v = q.toDouble();
  if (v.isNaN || v < 0) return 0;
  if (v > maxStoredQuantity) return maxStoredQuantity; // also catches +Infinity
  return (v * 1000).round() / 1000;
}

/// What the quantity field says is wrong, or null when it is fine. A new item needs more than
/// zero (an edit may use an item up to 0). [original] is the quantity an edited item already has
/// in the same unit: staying at or below it is always fine, even above the limit, so an old item
/// can be lowered but not raised past [maxQuantityFor].
String? quantityError(double? n, String unit,
    {bool allowZero = true, double? original}) {
  if (n == null || !n.isFinite) return 'Enter a number for quantity.';
  if (n < 0) return 'Quantity cannot be negative.';
  if (n == 0 && !allowZero) return 'Quantity must be more than zero.';
  if (n > maxQuantityFor(unit) && !(original != null && n <= original + 1e-9)) {
    return quantityLimitMessage(unit);
  }
  return null;
}

// ----------------------------------------------------------------- units

/// unit -> (family, size in the family's base unit). Only units of one family convert.
const _unitFamily = <String, (String, double)>{
  'kg': ('mass', 1000),
  'g': ('mass', 1),
  'L': ('volume', 1000),
  'ml': ('volume', 1),
  'dozen': ('count', 12),
  'pcs': ('count', 1),
};

/// [q] in [to], or null when the units cannot be compared (a pack versus litres).
double? convertQuantity(double q, String from, String to) {
  if (from == to) return q;
  final a = _unitFamily[from], b = _unitFamily[to];
  if (a == null || b == null || a.$1 != b.$1) return null;
  return q * a.$2 / b.$2;
}

/// The smaller unit a low-stock level can also be typed in (dozen -> pcs, kg -> g, L -> ml),
/// or null for units without one.
String? smallUnitOf(String unit) {
  switch (unit) {
    case 'dozen':
      return 'pcs';
    case 'kg':
      return 'g';
    case 'L':
      return 'ml';
  }
  return null;
}

/// A low-stock level as the form shows it: the number and the unit it is written in.
class ThresholdText {
  final double value;
  final String unit;
  const ThresholdText(this.value, this.unit);
}

/// Stored levels are always in the item's own unit (0.25 dozen). For showing, a level under one
/// whole [unit] that is a whole number of the smaller unit is shown in it (3 pcs, 250 g, 500 ml);
/// anything else stays in the item's unit.
ThresholdText thresholdForDisplay(double stored, String unit) {
  final small = smallUnitOf(unit);
  if (small != null && stored > 0 && stored < 1) {
    final inSmall = convertQuantity(stored, unit, small)!;
    if ((inSmall - inSmall.round()).abs() < 0.01 && inSmall.round() >= 1) {
      return ThresholdText(inSmall.roundToDouble(), small);
    }
  }
  return ThresholdText(stored, unit);
}

/// A level typed in [entered] unit, converted to the item's [itemUnit] for storing (3 pcs in a
/// dozen item -> 0.25). Null when the units do not match.
double? thresholdFromInput(double typed, String entered, String itemUnit) {
  final v = convertQuantity(typed, entered, itemUnit);
  return v == null ? null : (v * 1000).round() / 1000;
}

// ------------------------------------------------------------ cooked food

/// Cooked food (biryani, karahi, curry, daal, leftovers) goes off fast.
const cookedShelfLifeDays = 3;

/// A short default expiry date for cooked food, null for every other category.
DateTime? defaultExpiryFor(ItemCategory category, {DateTime? now}) {
  if (category != ItemCategory.cooked) return null;
  final n = now ?? DateTime.now();
  return DateTime(n.year, n.month, n.day).add(const Duration(days: cookedShelfLifeDays));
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
  final v = q.clamp(-maxStoredQuantity, maxStoredQuantity).toStringAsFixed(3);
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

  /// A copy that is safe to store: clean name, quantity and threshold within limits.
  /// [quantityLimit] (when given) also caps the quantity, for a NEW amount; stored items
  /// are only protected against junk, never cut down to the per-item limit.
  GroceryItem sanitized({double? quantityLimit}) {
    var q = clampQuantity(quantity);
    if (quantityLimit != null && q > quantityLimit) q = quantityLimit;
    return GroceryItem(
      id: id,
      name: cleanName(name),
      category: category,
      quantity: q,
      unit: itemUnits.contains(unit) ? unit : 'pcs',
      lowStockThreshold:
          lowStockThreshold == null ? null : clampQuantity(lowStockThreshold),
      expiryDate: expiryDate,
      createdAt: createdAt,
    );
  }

  /// The one rule behind the "Low stock" label, the item colour, the home count
  /// and the "running low" notification (the level is in the item's own unit).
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
