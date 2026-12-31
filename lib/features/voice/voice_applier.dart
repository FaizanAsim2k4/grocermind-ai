import 'dart:math' as math;

import '../../core/services/inventory_service.dart';
import '../../models/grocery_item.dart';
import 'voice_parser.dart';

/// What [VoiceApplier.apply] did with one command.
class ApplyResult {
  /// A new pantry item was created.
  final bool added;

  /// Nothing was applied because the pantry is full (100 items).
  final bool pantryFull;

  /// The quantity was cut to the per-item limit (50, or 50000 for g and ml).
  final bool capped;
  const ApplyResult({this.added = false, this.pantryFull = false, this.capped = false});
}

/// Applies parsed voice commands to the inventory. Voice, receipt import and "I bought it" on the
/// predictions screen all come through here, so the pantry and quantity limits live in one place.
class VoiceApplier {
  static const Map<String, double> _factors = {
    'kg->g': 1000,
    'g->kg': 0.001,
    'L->ml': 1000,
    'ml->L': 0.001,
    'dozen->pcs': 12,
    'pcs->dozen': 1.0 / 12,
  };

  /// Whether applying [c] would create a new pantry item (and so need a free slot): an add
  /// that does not merge into an existing item of a compatible unit.
  static bool needsNewSlot(InventoryService inv, ParsedCommand c, {Set<String>? planned}) {
    if (c.action != VoiceAction.add) return false;
    final existing = inv.byName(c.name);
    if (existing != null && _convert(c, existing.unit) != null) return false;
    // A second row for the same name in one batch merges into the first, so it needs no slot.
    return planned == null || planned.add(nameKey(c.name));
  }

  /// A reason the command cannot be applied, or null if it is fine. [slotsTaken] is how many
  /// free pantry slots earlier commands of the same sentence or receipt will already use.
  static String? problemFor(InventoryService inv, ParsedCommand c,
      {int slotsTaken = 0, Set<String>? planned}) {
    final existing = inv.byName(c.name);
    final amount = c.quantity;
    switch (c.action) {
      case VoiceAction.add:
        if (amount != null && amount > maxQuantityFor(c.unit)) {
          return quantityLimitMessage(c.unit);
        }
        if (needsNewSlot(inv, c, planned: planned == null ? null : {...planned}) &&
            inv.freeSlots - slotsTaken <= 0) {
          return pantryFullMessage;
        }
        return null;
      case VoiceAction.remove:
        if (existing == null) return '${c.name} is not in your pantry.';
        // Using up more than there is just empties the item, even an old oversized one; only
        // a nonsense amount (over the limit and more than the item holds) is refused.
        final used = amount == null ? null : _convert(c, existing.unit);
        if (amount != null &&
            amount > maxQuantityFor(c.unit) &&
            (used == null || used > existing.quantity)) {
          return quantityLimitMessage(c.unit);
        }
        return null;
      case VoiceAction.update:
        if (existing == null) return '${c.name} is not in your pantry.';
        final unit = c.unitGiven ? c.unit : existing.unit;
        if (amount != null && amount > inv.quantityLimitFor(existing, unit: unit)) {
          return quantityLimitMessage(unit);
        }
        return null;
    }
  }

  /// [problemFor] for each command in order, counting the slots the earlier ones take.
  static List<String?> problemsFor(InventoryService inv, List<ParsedCommand> commands) {
    var taken = 0;
    final planned = <String>{};
    final out = <String?>[];
    for (final c in commands) {
      final p = problemFor(inv, c, slotsTaken: taken, planned: planned);
      if (p == null && needsNewSlot(inv, c, planned: planned)) taken++;
      out.add(p);
    }
    return out;
  }

  static ApplyResult apply(InventoryService inv, ParsedCommand c) {
    final existing = inv.byName(c.name);
    switch (c.action) {
      case VoiceAction.add:
        return _add(inv, c, existing);
      case VoiceAction.remove:
        if (existing != null) _remove(inv, c, existing);
        return const ApplyResult();
      case VoiceAction.update:
        if (existing == null) return const ApplyResult();
        return _update(inv, c, existing);
    }
  }

  static ApplyResult _add(InventoryService inv, ParsedCommand c, GroceryItem? existing) {
    if (existing != null) {
      final amount = _convert(c, existing.unit);
      if (amount != null) {
        final target = existing.quantity + amount;
        final limit = inv.quantityLimitFor(existing);
        inv.update(_rebuild(existing, quantity: math.min(target, limit)));
        return ApplyResult(capped: target > limit + 1e-9);
      }
    }
    final wanted = c.quantity ?? 1;
    final added = inv.add(GroceryItem(
      id: inv.newId(),
      name: c.name,
      category: c.category,
      quantity: wanted,
      unit: c.unit,
      // Cooked food goes off in a few days; the user can change the date on the edit screen.
      expiryDate: defaultExpiryFor(c.category),
    ));
    if (!added) return const ApplyResult(pantryFull: true);
    return ApplyResult(added: true, capped: wanted > maxQuantityFor(c.unit));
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

  static ApplyResult _update(InventoryService inv, ParsedCommand c, GroceryItem existing) {
    final unit = c.unitGiven ? c.unit : existing.unit;
    final wanted = c.quantity ?? existing.quantity;
    final limit = inv.quantityLimitFor(existing, unit: unit);
    inv.update(_rebuild(existing,
        quantity: math.min(wanted, limit), unit: c.unitGiven ? c.unit : null));
    return ApplyResult(capped: wanted > limit + 1e-9);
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
