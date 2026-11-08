import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/meals/meal_plan_engine.dart';
import 'package:grocermind_ai/features/meals/meal_recipes.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:grocermind_ai/models/meal_plan.dart';

GroceryItem item(String name, double qty, String unit,
    {ItemCategory cat = ItemCategory.pantry, DateTime? expiry}) {
  return GroceryItem(
    id: name,
    name: name,
    category: cat,
    quantity: qty,
    unit: unit,
    lowStockThreshold: 1,
    expiryDate: expiry,
  );
}

List<GroceryItem> fullPantry() => [
      item('Chicken', 1, 'kg', cat: ItemCategory.meat),
      item('Tomatoes', 1, 'kg', cat: ItemCategory.produce),
      item('Onions', 1, 'kg', cat: ItemCategory.produce),
      item('Potatoes', 2, 'kg', cat: ItemCategory.produce),
      item('Basmati rice', 5, 'kg'),
      item('Masoor dal', 1, 'kg'),
      item('Atta flour', 5, 'kg'),
      item('Eggs', 12, 'pcs', cat: ItemCategory.dairy),
      item('Milk', 3, 'L', cat: ItemCategory.dairy),
      item('Bread', 2, 'pack', cat: ItemCategory.bakery),
      item('Yogurt', 1, 'kg', cat: ItemCategory.dairy),
      item('Carrots', 1, 'kg', cat: ItemCategory.produce),
      item('Pasta', 1, 'pack'),
    ];

final DateTime start = DateTime(2026, 11, 6);

void main() {
  final engine = MealPlanEngine();

  group('TC-16: plan from available stock', () {
    test('creates 7 days with breakfast, lunch and dinner', () {
      final r = engine.generate(inventory: fullPantry(), start: start, seed: 1);
      final plan = r.plan!;
      expect(r.error, isNull);
      expect(plan.dates.length, 7);
      expect(plan.end, DateTime(2026, 11, 12));
      for (final day in plan.dates) {
        for (final slot in MealSlot.values) {
          final meal = plan.meal(day, slot);
          expect(meal, isNotNull, reason: '${dateKey(day)} ${slot.name}');
          expect(meal!.title, isNotEmpty);
        }
      }
    });

    test('a well-stocked pantry leaves no open slots', () {
      final plan =
          engine.generate(inventory: fullPantry(), start: start, seed: 1).plan!;
      final open = plan.days.values
          .expand((d) => d.values)
          .where((m) => m.isOpenSlot)
          .length;
      expect(open, 0);
    });

    test('meals are varied', () {
      final plan =
          engine.generate(inventory: fullPantry(), start: start, seed: 3).plan!;
      final counts = <String, int>{};
      for (final m in plan.days.values.expand((d) => d.values)) {
        counts[m.title] = (counts[m.title] ?? 0) + 1;
      }
      expect(counts.values.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(5));
    });

    test('vegetarian plans contain no meat or fish', () {
      final plan = engine
          .generate(
              inventory: fullPantry(),
              start: start,
              diet: Diet.vegetarian,
              seed: 2)
          .plan!;
      for (final m in plan.days.values.expand((d) => d.values)) {
        if (m.isOpenSlot) continue;
        expect(MealRecipes.byName(m.title)!.vegetarian, true,
            reason: m.title);
      }
    });

    test('a single egg cannot feed many meals', () {
      final plan = engine
          .generate(inventory: [item('Eggs', 2, 'pcs')], start: start, seed: 1)
          .plan!;
      final withEggs = plan.days.values
          .expand((d) => d.values)
          .where((m) => m.uses.contains('Eggs'))
          .length;
      expect(withEggs, lessThanOrEqualTo(1));
    });

    test('items that expire soon are used first', () {
      final inv = [
        item('Chicken', 1, 'kg', cat: ItemCategory.meat),
        item('Tomatoes', 1, 'kg',
            cat: ItemCategory.produce,
            expiry: DateTime.now().add(const Duration(days: 1))),
        item('Basmati rice', 5, 'kg'),
        item('Potatoes', 1, 'kg', cat: ItemCategory.produce),
      ];
      final plan = engine.generate(inventory: inv, start: start, seed: 1).plan!;
      final firstDay = plan.days[dateKey(start)]!;
      expect(firstDay.values.any((m) => m.uses.contains('Tomatoes')), true);
    });

    test('missing ingredients are listed for shopping', () {
      final plan = engine
          .generate(inventory: [item('Chicken', 1, 'kg')], start: start, seed: 1)
          .plan!;
      expect(plan.shoppingList, isNotEmpty);
    });
  });

  group('TC-17: not enough stock', () {
    test('empty pantry', () {
      final r = engine.generate(inventory: const [], start: start);
      expect(r.plan, isNull);
      expect(r.error, 'Insufficient inventory for meal planning');
    });

    test('only expired or out-of-stock items', () {
      final r = engine.generate(inventory: [
        item('Milk', 1, 'L',
            expiry: DateTime.now().subtract(const Duration(days: 2))),
        item('Rice', 0, 'kg'),
      ], start: start);
      expect(r.error, MealPlanEngine.insufficientMessage);
    });

    test('items that fit no meal', () {
      final r = engine.generate(
          inventory: [item('Dish soap', 1, 'pack', cat: ItemCategory.household)],
          start: start);
      expect(r.error, MealPlanEngine.insufficientMessage);
    });
  });

  group('saving a plan', () {
    test('survives a round trip through its nested map', () {
      final plan =
          engine.generate(inventory: fullPantry(), start: start, seed: 1).plan!;
      final back =
          MealPlan.fromMap('p1', {...plan.toMap(), 'createdAt': 99});
      expect(back.id, 'p1');
      expect(back.createdAt, 99);
      expect(back.start, plan.start);
      expect(back.end, plan.end);
      expect(back.days.length, 7);
      final key = dateKey(start);
      expect(back.days[key]!['breakfast']!.title,
          plan.days[key]!['breakfast']!.title);
    });

    test('swapping one meal leaves the rest alone', () {
      final plan =
          engine.generate(inventory: fullPantry(), start: start, seed: 1).plan!;
      const swapped = PlannedMeal(title: 'Cereal with milk');
      final next = plan.withMeal(start, MealSlot.lunch, swapped);
      expect(next.meal(start, MealSlot.lunch)!.title, 'Cereal with milk');
      expect(next.meal(start, MealSlot.dinner)!.title,
          plan.meal(start, MealSlot.dinner)!.title);
      expect(plan.meal(start, MealSlot.lunch)!.title, isNot('Cereal with milk'));
    });
  });
}
