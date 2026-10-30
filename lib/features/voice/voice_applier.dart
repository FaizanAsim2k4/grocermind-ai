import 'dart:math' as math;

import '../../core/services/inventory_service.dart';
import '../../models/grocery_item.dart';
import 'voice_parser.dart';

/// Applies parsed voice commands to the inventory.
class VoiceApplier {
  static const Map<String, double> _factors = {
    'kg->g': 1000,
    'g->kg': 0.001,
    'L->ml': 1000,
    'ml->L': 0.001,
    'dozen->pcs': 12,
    'pcs->dozen': 1.0 / 12,
  };

  /// A reason the command cannot be applied, or null if it is fine.
  static String? problemFor(InventoryService inv, ParsedCommand c) {
    if (c.action == VoiceAction.add) return null;
    if (inv.byName(c.name) == null) return '${c.name} is not in your pantry.';
    return null;
  }

  static void apply(InventoryService inv, ParsedCommand c) {
    final existing = inv.byName(c.name);
    switch (c.action) {
      case VoiceAction.add:
        _add(inv, c, existing);
      case VoiceAction.remove:
        if (existing != null) _remove(inv, c, existing);
      case VoiceAction.update:
        if (existing != null) _update(inv, c, existing);
    }
  }

  static void _add(InventoryService inv, ParsedCommand c, GroceryItem? existing) {
    if (existing != null) {
      final amount = _convert(c, existing.unit);
      if (amount != null) {
        inv.update(_rebuild(existing, quantity: existing.quantity + amount));
        return;
      }
    }
    inv.add(GroceryItem(
      id: inv.newId(),
      name: c.name,
      category: c.category,
      quantity: c.quantity ?? 1,
      unit: c.unit,
      lowStockThreshold: 1,
    ));
  }

  static void _remove(InventoryService inv, ParsedCommand c, GroceryItem existing) {
    if (c.quantity == null) {
      inv.remove(existing.id);
      return;
    }
    final amount = _convert(c, existing.unit) ?? c.quantity!;
    final left = math.max(0.0, existing.quantity - amount);
    inv.update(_rebuild(existing, quantity: left));
  }

  static void _update(InventoryService inv, ParsedCommand c, GroceryItem existing) {
    inv.update(_rebuild(existing,
        quantity: c.quantity, unit: c.unitGiven ? c.unit : null));
  }

  /// Quantity of the command expressed in [target] unit, or null if the units
  /// are not compatible (for example packs versus litres).
  static double? _convert(ParsedCommand c, String target) {
    final q = c.quantity ?? 1;
    if (!c.unitGiven || c.unit == target) return q;
    final factor = _factors['${c.unit}->$target'];
    return factor == null ? null : q * factor;
  }

  static GroceryItem _rebuild(GroceryItem i, {double? quantity, String? unit}) {
    return GroceryItem(
      id: i.id,
      name: i.name,
      category: i.category,
      quantity: quantity ?? i.quantity,
      unit: unit ?? i.unit,
      lowStockThreshold: i.lowStockThreshold,
      expiryDate: i.expiryDate,
    );
  }
}
