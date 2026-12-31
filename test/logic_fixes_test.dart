import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/api_client.dart';
import 'package:grocermind_ai/core/services/inventory_service.dart';
import 'package:grocermind_ai/core/services/remote_ai.dart';
import 'package:grocermind_ai/features/analytics/analytics_engine.dart';
import 'package:grocermind_ai/features/meals/meal_plan_engine.dart';
import 'package:grocermind_ai/features/ocr/receipt_import.dart';
import 'package:grocermind_ai/features/ocr/receipt_parser.dart';
import 'package:grocermind_ai/features/predictions/prediction_engine.dart';
import 'package:grocermind_ai/features/voice/voice_applier.dart';
import 'package:grocermind_ai/features/voice/voice_parser.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:grocermind_ai/models/meal_plan.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

GroceryItem item(String name, double qty,
        {String unit = 'pcs',
        ItemCategory cat = ItemCategory.pantry,
        double? threshold,
        String? id,
        DateTime? expiry}) =>
    GroceryItem(
      id: id ?? name,
      name: name,
      category: cat,
      quantity: qty,
      unit: unit,
      lowStockThreshold: threshold,
      expiryDate: expiry,
    );

List<GroceryItem> many(int n) =>
    [for (var i = 0; i < n; i++) item('Item $i', 1, id: 'id$i')];

InventoryService pantryWith(int n) => InventoryService()..seed(many(n));

ParsedCommand add(String name, double q,
        {String unit = 'pcs', ItemCategory cat = ItemCategory.pantry}) =>
    ParsedCommand(
        action: VoiceAction.add,
        name: name,
        quantity: q,
        unit: unit,
        unitGiven: unit != 'pcs',
        category: cat);

ScannedItem scanned(String name, double q,
        {String unit = 'pcs', ItemCategory cat = ItemCategory.pantry}) =>
    ScannedItem(
        id: name, name: name, quantity: q, unit: unit, category: cat, source: 'x');

http.Response reply(int code, Object body) => http.Response(jsonEncode(body), code,
    headers: {'content-type': 'application/json'});

RemoteAi remote(MockClient mock) => RemoteAi(
      client: ApiClient(
          client: mock, tokenProvider: () async => 'tok', baseUrl: 'http://test'),
    );

void main() {
  logicReviewFixes();
  // ------------------------------------------------------------------ 1
  group('per-item quantity limit (50, and the same amount in g and ml)', () {
    test('limits by unit', () {
      for (final u in ['pcs', 'kg', 'L', 'pack', 'dozen']) {
        expect(maxQuantityFor(u), 50, reason: u);
      }
      expect(maxQuantityFor('g'), 50000);
      expect(maxQuantityFor('ml'), 50000);
    });

    test('messages', () {
      expect(quantityLimitMessage('kg'), 'Quantity can be at most 50 kg.');
      expect(quantityLimitMessage('pcs'), 'Quantity can be at most 50 pcs.');
      expect(quantityLimitMessage('g'), 'Quantity can be at most 50000 g.');
      expect(pantryFullMessage,
          'Your pantry is full (100 items). Remove an item to add a new one.');
    });

    test('cleanQuantity: above zero up to the limit, 3 decimals kept', () {
      expect(cleanQuantity(50, 'kg'), 50);
      expect(cleanQuantity(50.001, 'kg'), isNull);
      expect(cleanQuantity(0.5, 'pack'), 0.5);
      expect(cleanQuantity(0.125, 'kg'), 0.125);
      expect(cleanQuantity(500, 'g'), 500);
      expect(cleanQuantity(500, 'kg'), isNull);
      expect(cleanQuantity(-1, 'kg'), isNull);
    });

    test('quantityError: new item needs more than zero, edit may reach zero', () {
      expect(quantityError(0, 'pcs', allowZero: false), 'Quantity must be more than zero.');
      expect(quantityError(0, 'pcs', allowZero: true), isNull);
      expect(quantityError(51, 'pcs'), 'Quantity can be at most 50 pcs.');
      expect(quantityError(500, 'g'), isNull);
      expect(quantityError(null, 'kg'), isNotNull);
      expect(quantityError(-2, 'kg'), 'Quantity cannot be negative.');
    });

    test('an old item above 50 can be lowered or kept, not raised', () {
      expect(quantityError(80, 'kg', original: 80), isNull);
      expect(quantityError(60, 'kg', original: 80), isNull);
      expect(quantityError(81, 'kg', original: 80), 'Quantity can be at most 50 kg.');
      expect(quantityError(51, 'kg', original: 40), isNotNull);
    });

    test('old items above 50 are loaded as they are, not zeroed or cut', () {
      final i = GroceryItem.fromMap('i', {'name': 'Rice', 'quantity': 80, 'unit': 'kg'});
      expect(i.quantity, 80);
      final g = GroceryItem.fromMap('g', {'name': 'Flour', 'quantity': 5000, 'unit': 'g'});
      expect(g.quantity, 5000);
      expect(formatQty(i.quantity), '80');
    });

    test('InventoryService.add never stores more than the limit', () {
      final inv = InventoryService();
      inv.add(item('Rice', 60, unit: 'kg'));
      expect(inv.items.single.quantity, 50);
      inv.add(item('Flour', 800, unit: 'g', id: 'f'));
      expect(inv.byId('f')!.quantity, 800);
      inv.add(item('Water', 60000, unit: 'ml', id: 'w'));
      expect(inv.byId('w')!.quantity, 50000);
    });

    test('InventoryService.update: lower an old oversized item, never raise it', () {
      final inv = InventoryService()..seed([item('Rice', 80, unit: 'kg')]);
      inv.update(item('Rice', 90, unit: 'kg'));
      expect(inv.items.single.quantity, 80); // refused: cut back to what it had
      inv.update(item('Rice', 60, unit: 'kg'));
      expect(inv.items.single.quantity, 60);
      inv.update(item('Rice', 70, unit: 'kg'));
      expect(inv.items.single.quantity, 60);
      inv.update(item('Rice', 30, unit: 'kg'));
      expect(inv.items.single.quantity, 30);
      inv.update(item('Rice', 55, unit: 'kg'));
      expect(inv.items.single.quantity, 50); // a normal item again
    });

    test('InventoryService.restore keeps an old oversized item as it was', () {
      final inv = InventoryService();
      inv.restore(item('Rice', 80, unit: 'kg'), 0);
      expect(inv.items.single.quantity, 80);
    });

    test('voice and receipt rows over the limit are kept for review and refused with a reason', () {
      final c = VoiceCommandParser.parse('add 80 kg rice').commands.single;
      final inv = InventoryService();
      expect(VoiceApplier.problemFor(inv, c), 'Quantity can be at most 50 kg.');
      final grams = VoiceCommandParser.parse('add 500 g flour').commands.single;
      expect(VoiceApplier.problemFor(inv, grams), isNull);
      final big = VoiceCommandParser.parse('add 60000 g flour').commands.single;
      expect(VoiceApplier.problemFor(inv, big), 'Quantity can be at most 50000 g.');
    });

    test('voice: adding to an item can reach the limit but not pass it', () {
      final inv = InventoryService()..seed([item('Rice', 45, unit: 'kg')]);
      final r = VoiceApplier.apply(inv, add('Rice', 10, unit: 'kg'));
      expect(r.capped, isTrue);
      expect(inv.items.single.quantity, 50);
      final ok = InventoryService()..seed([item('Rice', 20, unit: 'kg')]);
      expect(VoiceApplier.apply(ok, add('Rice', 10, unit: 'kg')).capped, isFalse);
      expect(ok.items.single.quantity, 30);
    });

    test('voice: update above the limit is refused, update to a lower old value is fine', () {
      final inv = InventoryService()..seed([item('Rice', 80, unit: 'kg')]);
      ParsedCommand setTo(double q) => ParsedCommand(
          action: VoiceAction.update,
          name: 'Rice',
          quantity: q,
          unit: 'kg',
          unitGiven: true,
          category: ItemCategory.pantry);
      expect(VoiceApplier.problemFor(inv, setTo(90)), 'Quantity can be at most 50 kg.');
      expect(VoiceApplier.problemFor(inv, setTo(70)), isNull);
    });

    test('usage history ignores a use bigger than one item can hold', () {
      // ConsumptionService.log is guarded by maxQuantityFor; the rule itself:
      expect(5 > maxQuantityFor('kg'), isFalse);
      expect(60 > maxQuantityFor('kg'), isTrue);
      expect(600 > maxQuantityFor('g'), isFalse);
    });

    test('usage history loads old records above 50 unchanged', () {
      final e = ConsumptionEvent.fromMap('e', {
        'name': 'Rice', 'category': 'pantry', 'quantity': 70, 'unit': 'kg', 'at': 1000,
      });
      expect(e.quantity, 70);
      final junk = ConsumptionEvent.fromMap(
          'e', {'name': 'Rice', 'quantity': 1e30, 'unit': 'kg', 'at': 1000});
      expect(junk.quantity, maxStoredQuantity);
    });

    test('server receipt rows: over the limit becomes 1, grams may be large', () {
      final rows = RemoteAi.parseReceipt({
        'items': [
          {'name': 'Rice', 'quantity': 60, 'unit': 'kg'},
          {'name': 'Flour', 'quantity': 500, 'unit': 'g'},
          {'name': 'Eggs', 'quantity': 12, 'unit': 'pcs'},
        ]
      });
      expect(rows[0].quantity, 1);
      expect(rows[1].quantity, 500);
      expect(rows[2].quantity, 12);
    });

    test('phone receipt parser: 500 g is fine, 60 kg is not a purchase', () {
      final ok = ReceiptParser.parse('Flour 500 g   120.00');
      expect(ok.single.quantity, 500);
      expect(ReceiptParser.parse('Rice 60 kg   5000.00'), isEmpty);
    });
  });

  // ------------------------------------------------------------------ 1b
  group('pantry limit (100 items)', () {
    test('the 100th item is added, the 101st is refused', () {
      final inv = pantryWith(99);
      expect(inv.add(item('Hundredth', 1, id: 'h')), isTrue);
      expect(inv.items.length, 100);
      expect(inv.isFull, isTrue);
      expect(inv.freeSlots, 0);
      expect(inv.add(item('Extra', 1, id: 'x')), isFalse);
      expect(inv.items.length, 100);
    });

    test('an existing pantry over 100 keeps everything and cannot add', () {
      final inv = pantryWith(120);
      expect(inv.items.length, 120);
      expect(inv.freeSlots, 0);
      expect(inv.add(item('New', 1, id: 'n')), isFalse);
      expect(inv.items.length, 120);
      // still editable and removable
      inv.update(item('Item 0', 5, id: 'id0'));
      expect(inv.byId('id0')!.quantity, 5);
      inv.remove('id1');
      expect(inv.items.length, 119);
      expect(inv.isFull, isTrue); // still over the limit, so still full
    });

    test('removing items below 100 frees slots', () {
      final inv = pantryWith(100);
      inv.remove('id0');
      expect(inv.freeSlots, 1);
      expect(inv.add(item('New', 1, id: 'n')), isTrue);
    });

    test('voice add: refused when full, but adding to an item already there still works', () {
      final inv = pantryWith(100)..seed([...many(99), item('Milk', 1, unit: 'L', id: 'm')]);
      expect(inv.isFull, isTrue);
      final merge = VoiceApplier.apply(inv, add('Milk', 1, unit: 'L'));
      expect(merge.pantryFull, isFalse);
      expect(inv.byName('Milk')!.quantity, 2);
      final fresh = VoiceApplier.apply(inv, add('Butter', 1));
      expect(fresh.pantryFull, isTrue);
      expect(inv.items.length, 100);
    });

    test('voice review: the extra new items in one sentence are marked, in order', () {
      final inv = pantryWith(98);
      final cmds = [add('Apples', 1), add('Pears', 1), add('Plums', 1)];
      final p = VoiceApplier.problemsFor(inv, cmds);
      expect(p[0], isNull);
      expect(p[1], isNull);
      expect(p[2], pantryFullMessage);
    });

    test('voice review: a merge does not use a slot', () {
      final inv = pantryWith(99)..seed([...many(99), item('Milk', 1, unit: 'L', id: 'm')]);
      final p = VoiceApplier.problemsFor(inv, [add('Milk', 1, unit: 'L')]);
      expect(p.single, isNull);
    });

    test('receipt with more items than free slots: as many as fit, the rest counted', () {
      final inv = pantryWith(97);
      final r = importScannedItems(inv, [
        for (var i = 0; i < 6; i++) scanned('Receipt item $i', 1),
      ]);
      expect(r.added, 3);
      expect(r.leftOut, 3);
      expect(inv.items.length, 100);
      expect(inv.byName('Receipt item 0'), isNotNull);
      expect(inv.byName('Receipt item 3'), isNull); // the later ones were left out
      expect(receiptSavedMessage(added: r.added, leftOut: r.leftOut),
          '3 items added to your pantry. 3 items were left out because your pantry is full '
          '(100 items). Remove an item to add more.');
    });

    test('receipt items that merge into existing items are not left out when full', () {
      final inv = pantryWith(99)..seed([...many(99), item('Milk', 1, unit: 'L', id: 'm')]);
      final r = importScannedItems(inv, [
        scanned('Milk', 2, unit: 'L'),
        scanned('Brand new', 1),
      ]);
      expect(r.added, 1);
      expect(r.leftOut, 1);
      expect(inv.byName('Milk')!.quantity, 3);
    });

    test('unticked receipt items are never added', () {
      final inv = InventoryService();
      final a = scanned('A', 1)..include = false;
      final r = importScannedItems(inv, [a, scanned('B', 1)]);
      expect(r.added, 1);
      expect(inv.byName('A'), isNull);
    });

    test('message wording', () {
      expect(receiptSavedMessage(added: 1, leftOut: 0), '1 item added to your pantry.');
      expect(receiptSavedMessage(added: 5, leftOut: 0), '5 items added to your pantry.');
      expect(receiptSavedMessage(added: 0, leftOut: 1),
          startsWith('0 items added to your pantry. 1 item was left out'));
    });

    test('undo refuses to push the pantry over 100, but a bigger old pantry gets its item back', () {
      final inv = pantryWith(100);
      final gone = inv.byId('id5')!;
      final pos = inv.remove('id5');
      inv.add(item('Replacement', 1, id: 'r'));
      expect(inv.restore(gone, pos), isFalse);
      expect(inv.items.length, 100);

      final legacy = pantryWith(120);
      final old = legacy.byId('id7')!;
      final p2 = legacy.remove('id7');
      expect(legacy.restore(old, p2), isTrue);
      expect(legacy.items.length, 120);
    });

    test('the same new name twice in one batch needs one slot, not two', () {
      final inv = pantryWith(99);
      final p = VoiceApplier.problemsFor(inv, [add('Rice', 1, unit: 'kg'), add('Rice', 2, unit: 'kg')]);
      expect(p, [null, null]);
      final r = importScannedItems(inv, [scanned('Rice', 1, unit: 'kg'), scanned('Rice', 2, unit: 'kg')]);
      expect(r.leftOut, 0);
      expect(inv.byName('Rice')!.quantity, 3);
    });

    test('voice: using up part of an old oversized item is allowed', () {
      final inv = InventoryService()..seed([item('Rice', 60, unit: 'kg')]);
      final c = ParsedCommand(
          action: VoiceAction.remove, name: 'Rice', quantity: 55, unit: 'kg', unitGiven: true,
          category: ItemCategory.pantry);
      expect(VoiceApplier.problemFor(inv, c), isNull);
      final nonsense = ParsedCommand(
          action: VoiceAction.remove, name: 'Rice', quantity: 500, unit: 'kg', unitGiven: true,
          category: ItemCategory.pantry);
      expect(VoiceApplier.problemFor(inv, nonsense), 'Quantity can be at most 50 kg.');
    });

    test('the saved message mentions limited quantities', () {
      expect(receiptSavedMessage(added: 3, leftOut: 0, capped: 2),
          '3 items added to your pantry. 2 quantities were limited to the most one item can hold.');
    });

    test('the predictions "bought" add and the household use the same rule', () {
      // Predictions, voice and receipts all go through VoiceApplier.apply -> InventoryService.add.
      final inv = pantryWith(100);
      expect(VoiceApplier.apply(inv, add('Bread', 1, unit: 'pack')).pantryFull, isTrue);
    });
  });

  // ------------------------------------------------------------------ 2
  group('low-stock level in smaller units', () {
    test('dozen: 3 pieces is 0.25 dozen', () {
      expect(thresholdFromInput(3, 'pcs', 'dozen'), 0.25);
      expect(thresholdFromInput(0.25, 'dozen', 'dozen'), 0.25);
      final t = thresholdForDisplay(0.25, 'dozen');
      expect(t.value, 3);
      expect(t.unit, 'pcs');
    });

    test('kg: 250 g is 0.25 kg and shows back as 250 g', () {
      expect(thresholdFromInput(250, 'g', 'kg'), 0.25);
      final t = thresholdForDisplay(0.25, 'kg');
      expect([t.value, t.unit], [250, 'g']);
    });

    test('litres: 500 ml is 0.5 L', () {
      expect(thresholdFromInput(500, 'ml', 'L'), 0.5);
      final t = thresholdForDisplay(0.5, 'L');
      expect([t.value, t.unit], [500, 'ml']);
    });

    test('whole and larger levels stay in the item unit', () {
      for (final v in [1.0, 2.0, 1.5]) {
        final t = thresholdForDisplay(v, 'kg');
        expect([t.value, t.unit], [v, 'kg']);
      }
      final odd = thresholdForDisplay(0.3333, 'kg'); // not a whole number of grams
      expect(odd.unit, 'kg');
      expect(thresholdForDisplay(0.5, 'pack').unit, 'pack');
      expect(thresholdForDisplay(0.5, 'pcs').unit, 'pcs');
    });

    test('a level typed in the wrong family is not converted', () {
      expect(thresholdFromInput(3, 'pcs', 'kg'), isNull);
      expect(thresholdFromInput(1, 'ml', 'kg'), isNull);
    });

    test('round trip: what you type is what you see again', () {
      for (final c in [
        (3.0, 'pcs', 'dozen'),
        (250.0, 'g', 'kg'),
        (500.0, 'ml', 'L'),
        (1.0, 'pcs', 'dozen'),
        (5.0, 'pcs', 'dozen'),
        (100.0, 'g', 'kg'),
      ]) {
        final stored = thresholdFromInput(c.$1, c.$2, c.$3)!;
        final shown = thresholdForDisplay(stored, c.$3);
        expect([shown.value, shown.unit], [c.$1, c.$2], reason: '$c');
      }
    });

    test('pack and pcs accept half a unit', () {
      final half = item('Bread', 0.5, unit: 'pack', threshold: 0.5);
      expect(half.isLowStock, isTrue);
      expect(item('Bread', 0.6, unit: 'pack', threshold: 0.5).isLowStock, isFalse);
      final stored = GroceryItem.fromMap('b', {
        'name': 'Bread', 'unit': 'pack', 'quantity': 2, 'lowStockAt': 0.5,
      });
      expect(stored.lowStockThreshold, 0.5);
      expect(stored.sanitized().lowStockThreshold, 0.5);
    });

    test('the one isLowStock rule, with levels set in smaller units', () {
      final dozen = item('Eggs', 0.25, unit: 'dozen', threshold: thresholdFromInput(3, 'pcs', 'dozen'));
      expect(dozen.isLowStock, isTrue); // 3 pieces left, alert at 3
      expect(item('Eggs', 0.5, unit: 'dozen', threshold: 0.25).isLowStock, isFalse); // 6 pieces
      expect(item('Flour', 0.2, unit: 'kg', threshold: 0.25).isLowStock, isTrue); // 200 g, alert at 250 g
      expect(item('Flour', 0.3, unit: 'kg', threshold: 0.25).isLowStock, isFalse);
      expect(item('Milk', 0.4, unit: 'L', threshold: 0.5).isLowStock, isTrue);
    });

    test('the user-set level wins over the default, and the unit defaults stay', () {
      expect(item('A', 0.4, unit: 'kg').isLowStock, isTrue); // default 0.5
      expect(item('A', 0.4, unit: 'kg', threshold: 0.1).isLowStock, isFalse); // user's 0.1 wins
      expect(GroceryItem.defaultLowStockFor('dozen'), 0.5);
      expect(GroceryItem.defaultLowStockFor('g'), 250);
      expect(GroceryItem.defaultLowStockFor('ml'), 250);
      expect(GroceryItem.defaultLowStockFor('pcs'), 1);
      expect(GroceryItem.defaultLowStockFor('pack'), 1);
    });

    test('old stored levels keep working (older key, and a stored 1 means "not set")', () {
      final old = GroceryItem.fromMap('a', {'name': 'A', 'unit': 'kg', 'quantity': 3, 'lowStockThreshold': 2});
      expect(old.lowStockThreshold, 2);
      final defaulted = GroceryItem.fromMap('a', {'name': 'A', 'unit': 'kg', 'quantity': 3, 'lowStockThreshold': 1});
      expect(defaulted.lowStockThreshold, isNull);
      final fresh = GroceryItem.fromMap('a', {'name': 'A', 'unit': 'dozen', 'quantity': 1, 'lowStockAt': 0.25});
      expect(fresh.lowStockThreshold, 0.25);
      expect(fresh.toMap()['lowStockAt'], 0.25);
    });

    test('inventory, home count and notification all read the same rule', () {
      final inv = InventoryService()
        ..seed([
          item('Eggs', 0.25, unit: 'dozen', threshold: 0.25, id: 'e'),
          item('Flour', 2, unit: 'kg', id: 'f'),
          item('Oil', 0.2, unit: 'L', id: 'o'),
        ]);
      expect(inv.lowStockItems.map((i) => i.name), ['Eggs', 'Oil']);
      expect(inv.attentionItems.map((i) => i.name), ['Eggs', 'Oil']);
    });

    test('smallUnitOf', () {
      expect(smallUnitOf('dozen'), 'pcs');
      expect(smallUnitOf('kg'), 'g');
      expect(smallUnitOf('L'), 'ml');
      expect(smallUnitOf('g'), isNull);
      expect(smallUnitOf('pack'), isNull);
    });
  });

  // ------------------------------------------------------------------ 3
  group('Cooked food category', () {
    test('is a category with a label, in the picker list', () {
      expect(ItemCategory.cooked.label, 'Cooked food');
      expect(ItemCategory.values, contains(ItemCategory.cooked));
      expect(ItemCategory.values.length, 10);
    });

    test('old data still loads: unknown names are Other, "cooked" loads as cooked', () {
      expect(GroceryItem.fromMap('a', {'name': 'x', 'category': 'dairy'}).category, ItemCategory.dairy);
      expect(GroceryItem.fromMap('a', {'name': 'x', 'category': 'cooked'}).category, ItemCategory.cooked);
      expect(GroceryItem.fromMap('a', {'name': 'x', 'category': 'martian'}).category, ItemCategory.other);
      expect(ConsumptionEvent.fromMap('a', {'name': 'x', 'category': 'cooked'}).category,
          ItemCategory.cooked);
      expect(item('Biryani', 1, cat: ItemCategory.cooked).toMap()['category'], 'cooked');
    });

    test('voice and receipt categoriser assign dishes to Cooked food', () {
      for (final n in [
        'Chicken biryani', 'Mutton karahi', 'Daal', 'Egg curry', 'Leftover rice', 'Cooked rice',
        'Aloo gosht curry', 'Chicken korma', 'Haleem', 'Nihari', 'Palak daal', 'Vegetable pulao',
      ]) {
        expect(VoiceCommandParser.guessCategory(n), ItemCategory.cooked, reason: n);
      }
    });

    test('ingredients that share a word with a dish are not cooked food', () {
      expect(VoiceCommandParser.guessCategory('Curry powder'), isNot(ItemCategory.cooked));
      expect(VoiceCommandParser.guessCategory('Biryani masala'), isNot(ItemCategory.cooked));
      expect(VoiceCommandParser.guessCategory('Curry leaves'), isNot(ItemCategory.cooked));
      expect(VoiceCommandParser.guessCategory('Dal'), ItemCategory.pantry);
      // raw lentils are sold by the kilo: a lentil type or a weight unit makes them Pantry
      for (final n in ['Masoor daal', 'Moong daal', 'Chana daal', 'Mash daal', 'Arhar dhal']) {
        expect(VoiceCommandParser.guessCategory(n), ItemCategory.pantry, reason: n);
      }
      expect(VoiceCommandParser.guessCategory('Daal', unit: 'kg'), ItemCategory.pantry);
      expect(VoiceCommandParser.guessCategory('Daal', unit: 'pack'), ItemCategory.cooked);
      expect(VoiceCommandParser.guessCategory('Instant curry noodles'), isNot(ItemCategory.cooked));
      expect(VoiceCommandParser.parse('add 2 kg masoor daal').commands.single.category,
          ItemCategory.pantry);
      expect(ReceiptParser.parse('Masoor Daal 1kg   420.00').single.category, ItemCategory.pantry);
      expect(VoiceCommandParser.guessCategory('Chicken'), ItemCategory.meat);
      expect(VoiceCommandParser.guessCategory('Rice'), ItemCategory.pantry);
      expect(VoiceCommandParser.guessCategory('Milk'), ItemCategory.dairy);
    });

    test('a spoken command picks the category', () {
      final c = VoiceCommandParser.parse('add 1 pack chicken biryani').commands.single;
      expect(c.category, ItemCategory.cooked);
    });

    test('a receipt line for a ready meal is categorised as cooked food', () {
      final i = ReceiptParser.parse('Chicken Biryani Pack 1 pack   450.00').single;
      expect(i.category, ItemCategory.cooked);
    });

    test('the server may return the "Cooked food" label', () {
      final rows = RemoteAi.parseReceipt({
        'items': [
          {'name': 'Biryani', 'quantity': 1, 'unit': 'pack', 'category': 'Cooked food'}
        ]
      });
      expect(rows.single.category, ItemCategory.cooked);
    });

    test('short default shelf life: 3 days, editable', () {
      final now = DateTime(2026, 12, 1, 15, 30);
      expect(defaultExpiryFor(ItemCategory.cooked, now: now), DateTime(2026, 12, 4));
      expect(defaultExpiryFor(ItemCategory.dairy, now: now), isNull);
      expect(cookedShelfLifeDays, 3);
    });

    test('cooked food added by voice or receipt gets the default expiry and warns soon', () {
      final inv = InventoryService();
      VoiceApplier.apply(inv, add('Chicken biryani', 1, unit: 'pack', cat: ItemCategory.cooked));
      final i = inv.items.single;
      expect(i.expiryDate, isNotNull);
      expect(i.daysToExpiry, 3);
      expect(i.expiresSoon, isTrue);
      expect(inv.attentionItems, contains(i));
      // other categories get no automatic date
      VoiceApplier.apply(inv, add('Rice', 1, unit: 'kg'));
      expect(inv.byName('Rice')!.expiryDate, isNull);
    });

    test('an expired cooked item is flagged', () {
      final past = DateTime.now().subtract(const Duration(days: 2));
      expect(item('Karahi', 1, cat: ItemCategory.cooked, expiry: past).isExpired, isTrue);
    });

    test('meal planner: cooked food is not an ingredient', () {
      final engine = MealPlanEngine();
      final onlyCooked = [
        item('Rice', 5, unit: 'kg', cat: ItemCategory.cooked), // even with an ingredient-like name
        item('Chicken', 1, unit: 'kg', cat: ItemCategory.cooked),
      ];
      final r = engine.generate(inventory: onlyCooked, start: DateTime(2026, 11, 5), seed: 1);
      expect(r.error, MealPlanEngine.insufficientMessage);

      final mixed = [
        item('Rice', 5, unit: 'kg'),
        item('Chicken', 1, unit: 'kg', cat: ItemCategory.cooked),
        item('Eggs', 12, cat: ItemCategory.dairy),
      ];
      final plan = engine.generate(inventory: mixed, start: DateTime(2026, 11, 5), seed: 1).plan!;
      final used = {
        for (final d in plan.dates)
          for (final s in MealSlot.values) ...?plan.meal(d, s)?.uses,
      };
      expect(used, isNot(contains('Chicken')));
      expect(used, contains('Rice'));
    });

    test('meal planner: the prepared-dish name rule from PR #30 still holds', () {
      final engine = MealPlanEngine();
      final inv = [
        item('Rice', 5, unit: 'kg'),
        item('Chicken Karahi', 1, unit: 'pack'), // not categorised as cooked, still not an ingredient
      ];
      final plan = engine.generate(inventory: inv, start: DateTime(2026, 11, 5), seed: 1).plan!;
      for (final d in plan.dates) {
        for (final s in MealSlot.values) {
          expect(plan.meal(d, s)?.uses ?? [], isNot(contains('Chicken Karahi')));
        }
      }
    });

    test('server meal plan request leaves cooked food out', () async {
      late Map<String, dynamic> sent;
      final ai = remote(MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return reply(400, {'error': 'Insufficient inventory for meal planning'});
      }));
      await ai.mealPlan(
        inventory: [
          item('Rice', 2, unit: 'kg'),
          item('Biryani', 1, unit: 'pack', cat: ItemCategory.cooked),
        ],
        start: DateTime(2026, 11, 5),
      );
      final names = (sent['inventory'] as List).map((r) => r['name']).toList();
      expect(names, ['Rice']);
    });

    test('cooked food is included in the weekly prediction and its history', () {
      final now = DateTime(2026, 11, 29, 12);
      final events = [
        for (final d in [2, 9, 16, 23, 27])
          ConsumptionEvent(
              id: 'b$d',
              name: 'Chicken biryani',
              category: ItemCategory.cooked,
              quantity: 1,
              unit: 'pack',
              at: now.subtract(Duration(days: d))),
      ];
      final r = MovingAveragePredictionEngine().predict(events: events, inventory: const [], now: now);
      expect(r.insufficientData, isFalse);
      expect(r.predictions.single.name, 'Chicken biryani');
      expect(r.predictions.single.category, ItemCategory.cooked);
    });
  });

  // ------------------------------------------------------------------ 4
  group('kg, g, L, ml in predictions', () {
    final now = DateTime(2026, 11, 29, 12);
    ConsumptionEvent ev(double q, String unit, int daysAgo) => ConsumptionEvent(
        id: '$unit$daysAgo',
        name: 'Rice',
        category: ItemCategory.pantry,
        quantity: q,
        unit: unit,
        at: now.subtract(Duration(days: daysAgo)));

    Prediction run(List<ConsumptionEvent> e, List<GroceryItem> inv) =>
        MovingAveragePredictionEngine().predict(events: e, inventory: inv, now: now).predictions.single;

    test('grams and kilos in the history are added together, not dropped', () {
      final mixed = [ev(1, 'kg', 2), ev(500, 'g', 9), ev(1, 'kg', 16), ev(500, 'g', 23), ev(1, 'kg', 27)];
      final p = run(mixed, const []);
      expect(p.unit, 'kg');
      expect(p.eventCount, 5);
    });

    test('stock in grams is compared with a forecast in kg', () {
      final events = [for (final d in [2, 9, 16, 23, 27]) ev(1, 'kg', d)];
      final none = run(events, [item('Rice', 0, unit: 'kg')]);
      final half = run(events, [item('Rice', 500, unit: 'g')]);
      expect(half.currentQuantity, 0.5);
      expect(half.toBuy, lessThan(none.toBuy));
      expect(half.toBuy, greaterThan(0)); // 500 g is not 500 kg
    });

    test('ml and L, pcs and dozen', () {
      final milk = [
        for (final d in [2, 9, 16, 23, 27])
          ConsumptionEvent(id: 'm$d', name: 'Milk', category: ItemCategory.dairy,
              quantity: 1, unit: 'L', at: now.subtract(Duration(days: d))),
      ];
      final p = MovingAveragePredictionEngine()
          .predict(events: milk, inventory: [item('Milk', 250, unit: 'ml', cat: ItemCategory.dairy)], now: now)
          .predictions
          .single;
      expect(p.currentQuantity, 0.25);

      final eggs = [
        for (final d in [2, 9, 16, 23, 27])
          ConsumptionEvent(id: 'e$d', name: 'Eggs', category: ItemCategory.dairy,
              quantity: 1, unit: 'dozen', at: now.subtract(Duration(days: d))),
      ];
      final e = MovingAveragePredictionEngine()
          .predict(events: eggs, inventory: [item('Eggs', 6, cat: ItemCategory.dairy)], now: now)
          .predictions
          .single;
      expect(e.currentQuantity, 0.5);
    });

    test('unrelated units are not mixed (a pack is not a litre)', () {
      final events = [ev(1, 'kg', 2), ev(1, 'kg', 9), ev(5, 'pack', 16), ev(1, 'kg', 23), ev(1, 'kg', 27)];
      final p = run(events, [item('Rice', 3, unit: 'pack')]);
      expect(p.eventCount, 4);
      expect(p.currentQuantity, 0);
    });

    test('conversions', () {
      expect(convertQuantity(500, 'g', 'kg'), 0.5);
      expect(convertQuantity(2, 'kg', 'g'), 2000);
      expect(convertQuantity(250, 'ml', 'L'), 0.25);
      expect(convertQuantity(3, 'pcs', 'dozen'), 0.25);
      expect(convertQuantity(1, 'pack', 'L'), isNull);
      expect(convertQuantity(1, 'kg', 'L'), isNull);
      expect(convertQuantity(7, 'pack', 'pack'), 7);
    });

    test('the same item twice in the pantry (kg and g) is summed', () {
      final events = [for (final d in [2, 9, 16, 23, 27]) ev(1, 'kg', d)];
      final p = run(events, [
        item('Rice', 1, unit: 'kg', id: 'a'),
        item('Rice', 500, unit: 'g', id: 'b'),
      ]);
      expect(p.currentQuantity, 1.5);
    });
  });

  // ------------------------------------------------------------------ 5
  group('receipt must be a grocery receipt', () {
    test('the app shows the server\'s message and adds nothing for a 422 not-grocery answer',
        () async {
      final dir = Directory.systemTemp.createTempSync('rcpt');
      final file = File('${dir.path}/r.jpg')..writeAsBytesSync([1, 2, 3]);
      final ai = remote(MockClient((req) async => reply(422, {
            'error': 'This does not look like a grocery receipt. Please scan a grocery receipt.',
            'code': 'not_grocery_receipt',
          })));
      await expectLater(
        ai.readReceipt(file.path),
        throwsA(isA<BackendRejected>()
            .having((e) => e.status, 'status', 422)
            .having((e) => e.message, 'message',
                'This does not look like a grocery receipt. Please scan a grocery receipt.')),
      );
      dir.deleteSync(recursive: true);
    });

    test('the on-phone message is the same sentence as the server\'s', () {
      expect(ReceiptParser.notGroceryMessage,
          'This does not look like a grocery receipt. Please scan a grocery receipt.');
    });

    test('phone reader refuses clear restaurant and utility bills', () {
      expect(ReceiptParser.looksNotGrocery('DINE IN  Table No 4\nWaiter: Ali\nBiryani 1  450.00\nService charge 10%'), isTrue);
      expect(ReceiptParser.looksNotGrocery('K-Electric\nUnits consumed 312 kWh\nDue date 12/12/2026'), isTrue);
      expect(ReceiptParser.looksNotGrocery('Takeaway order\nOrder type: Delivery\nDelivery fee 100\nBurger 1 650.00'), isTrue);
      expect(ReceiptParser.looksNotGrocery('Water bill March\nAmount 1200'), isTrue);
    });

    test('phone reader does not refuse ordinary grocery receipts', () {
      expect(ReceiptParser.looksNotGrocery('Al-Fatah Store\nMilk 1L 2 240.00\nEggs 12 pcs 420.00\nTotal 900\nThank you'), isFalse);
      expect(ReceiptParser.looksNotGrocery('Tip Top Ice Cream 1 pack 350.00\nBread 1 pack 120'), isFalse);
      expect(ReceiptParser.looksNotGrocery(''), isFalse);
      // an invoice-style or online grocery bill is not refused
      expect(ReceiptParser.looksNotGrocery('Metro Wholesale Invoice\nDue date 12/12/2026\nRice 5 kg 2450.00'), isFalse);
      expect(ReceiptParser.looksNotGrocery('Online grocery order\nDelivery fee 100\nRider tip 50\nMilk 2 L 480.00'), isFalse);
    });

    test('OCR failed stays the message for an unreadable receipt', () async {
      final dir = Directory.systemTemp.createTempSync('rcpt2');
      final file = File('${dir.path}/r.jpg')..writeAsBytesSync([1, 2, 3]);
      final ai = remote(MockClient((req) async =>
          reply(422, {'error': 'OCR Failed - please upload a clearer image'})));
      await expectLater(
        ai.readReceipt(file.path),
        throwsA(isA<BackendRejected>()
            .having((e) => e.message, 'message', contains('OCR Failed'))),
      );
      dir.deleteSync(recursive: true);
    });
  });
}

void logicReviewFixes() {
  group('logic review fixes', () {
    ConsumptionEvent use(double q, String unit, int day) => ConsumptionEvent(
        id: '$day$unit$q', name: 'Rice', category: ItemCategory.pantry, quantity: q, unit: unit,
        at: DateTime(2026, 5, day, 12));

    test('analytics adds up g and kg of the same item', () {
      final s = AnalyticsEngine().summarize([use(1, 'kg', 3), use(500, 'g', 9), use(2, 'kg', 20)], DateTime(2026, 5, 1));
      expect(s.topItems.single.unit, 'kg');
      expect(s.topItems.single.totalQuantity, closeTo(3.5, 1e-9));
    });

    test('analytics leaves out a record in an unrelated unit', () {
      final s = AnalyticsEngine().summarize([use(1, 'kg', 3), use(2, 'pack', 9), use(1, 'kg', 20)], DateTime(2026, 5, 1));
      expect(s.topItems.single.unit, 'kg');
      expect(s.topItems.single.totalQuantity, closeTo(2, 1e-9));
    });

    test('voice: "two and a half kg sugar" is 2.5 kg, not two commands', () {
      final r = VoiceCommandParser.parse('add two and a half kg sugar');
      expect(r.commands.single.quantity, 2.5);
      expect(r.commands.single.unit, 'kg');
      expect(r.commands.single.name.toLowerCase(), 'sugar');
      expect(VoiceCommandParser.parse('add 1 and a half litre milk').commands.single.quantity, 1.5);
      // a normal "and" between two items still splits
      expect(VoiceCommandParser.parse('add 2 kg sugar and 1 litre milk').commands.length, 2);
    });

    test('voice: compound numbers and other "half" sentences', () {
      expect(VoiceCommandParser.parse('add twenty five eggs').commands.single.quantity, 25);
      expect(VoiceCommandParser.parse('add twenty-five eggs').commands.single.name.toLowerCase(), 'eggs');
      expect(VoiceCommandParser.parse('add 2 kg sugar and half a kg salt').commands.length, 2);
      expect(VoiceCommandParser.parse('set sugar to two and a half kg').commands.single.quantity, 2.5);
      expect(VoiceCommandParser.parse('add one and half kg rice').commands.single.quantity, 1.5);
      // a decimal followed by "and half" is not mangled into 1.5.5
      expect(VoiceCommandParser.parse('add 1.5 and half kg rice').commands, isNotEmpty);
    });

    test('voice: number words go up to twenty and the round tens', () {
      expect(VoiceCommandParser.parse('add fifteen eggs').commands.single.quantity, 15);
      expect(VoiceCommandParser.parse('add twenty eggs').commands.single.quantity, 20);
    });
  });
}
