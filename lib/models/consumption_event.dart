import 'grocery_item.dart';

/// One "we used some of this" record. Matches the consumption_logs table.
class ConsumptionEvent {
  final String id;
  final String name;
  final ItemCategory category;
  final double quantity;
  final String unit;
  final DateTime at;

  const ConsumptionEvent({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.at,
  });

  Map<String, dynamic> toMap() => {
        'name': name,
        'category': category.name,
        'quantity': quantity,
        'unit': unit,
        'at': at.millisecondsSinceEpoch,
      };

  factory ConsumptionEvent.fromMap(String id, Map<String, dynamic> m) {
    return ConsumptionEvent(
      id: id,
      name: (m['name'] ?? '') as String,
      category: ItemCategory.values.firstWhere(
        (c) => c.name == m['category'],
        orElse: () => ItemCategory.other,
      ),
      // Old records may be above the new per-item limit; they are kept, only junk is cut.
      quantity: clampQuantity(m['quantity'] is num ? m['quantity'] as num : null),
      unit: (m['unit'] ?? 'pcs') as String,
      at: DateTime.fromMillisecondsSinceEpoch(
          (m['at'] as num?)?.toInt() ?? 0),
    );
  }
}
