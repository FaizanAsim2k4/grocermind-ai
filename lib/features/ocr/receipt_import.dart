import '../../core/services/inventory_service.dart';
import '../../models/grocery_item.dart';
import '../voice/voice_applier.dart';
import '../voice/voice_parser.dart';
import 'receipt_parser.dart';

/// What saving a scanned receipt did.
class ImportResult {
  /// Items put in the pantry (new rows, or added to an item that was already there).
  final int added;

  /// Items not added because the pantry is full (100 items).
  final int leftOut;

  /// Items whose quantity was cut to the most one item can hold.
  final int capped;
  const ImportResult({required this.added, required this.leftOut, required this.capped});
}

/// Adds the ticked receipt items to the pantry, in order. As many as fit are added; the rest are
/// counted in [ImportResult.leftOut], and nothing is lost silently.
ImportResult importScannedItems(InventoryService inv, List<ScannedItem> items) {
  var added = 0, leftOut = 0, capped = 0;
  for (final i in items.where((i) => i.include)) {
    final r = VoiceApplier.apply(
      inv,
      ParsedCommand(
        action: VoiceAction.add,
        name: i.name,
        quantity: i.quantity,
        unit: i.unit,
        unitGiven: i.unit != 'pcs',
        category: i.category,
      ),
    );
    if (r.pantryFull) {
      leftOut++;
    } else {
      added++;
      if (r.capped) capped++;
    }
  }
  return ImportResult(added: added, leftOut: leftOut, capped: capped);
}

/// "5 items added to your pantry." plus, when the pantry filled up, how many were left out.
String receiptSavedMessage({required int added, required int leftOut, int capped = 0}) {
  var base = added == 1 ? '1 item added to your pantry.' : '$added items added to your pantry.';
  if (capped > 0) {
    base += ' ${capped == 1 ? '1 quantity was' : '$capped quantities were'} limited to the most '
        'one item can hold.';
  }
  if (leftOut == 0) return base;
  final them = leftOut == 1 ? '1 item was' : '$leftOut items were';
  return '$base $them left out because your pantry is full ($maxItems items). '
      'Remove an item to add more.';
}
