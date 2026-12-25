import 'dart:io';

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

  group('ingredients are raw items, never another cooked dish', () {
    PlannedMeal meal(String recipe, List<GroceryItem> pantry) =>
        engine.describe(MealRecipes.byName(recipe)!, pantry);

    test('chicken sandwich must not use Chicken Karahi', () {
      final m = meal('Chicken sandwich', [
        item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat),
        item('Bread', 2, 'pack', cat: ItemCategory.bakery),
      ]);
      expect(m.uses, ['Bread']);
      expect(m.uses, isNot(contains('Chicken Karahi')));
      expect(m.missing, ['Chicken']);
    });

    test('chicken sandwich uses plain chicken even when a dish is also stored', () {
      final m = meal('Chicken sandwich', [
        item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat),
        item('Chicken', 1, 'kg', cat: ItemCategory.meat),
        item('Bread', 2, 'pack', cat: ItemCategory.bakery),
      ]);
      expect(m.uses, unorderedEquals(['Chicken', 'Bread']));
      expect(m.missing, isEmpty);
    });

    test('chicken pulao uses Chicken and Rice', () {
      final m = meal('Chicken pulao', [
        item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat),
        item('Chicken', 1, 'kg', cat: ItemCategory.meat),
        item('Basmati rice', 5, 'kg'),
      ]);
      expect(m.uses, unorderedEquals(['Chicken', 'Basmati rice']));
      expect(m.missing, isEmpty);
    });

    test('egg sandwich uses Eggs and Bread', () {
      final m = meal('Egg sandwich', [
        item('Eggs', 12, 'pcs', cat: ItemCategory.dairy),
        item('Bread', 2, 'pack', cat: ItemCategory.bakery),
        item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat),
      ]);
      expect(m.uses, unorderedEquals(['Eggs', 'Bread']));
      expect(m.missing, isEmpty);
    });

    test('Need to buy lists only what is missing', () {
      final m = meal('Chicken pulao', [item('Basmati rice', 5, 'kg')]);
      expect(m.uses, ['Basmati rice']);
      expect(m.missing, ['Chicken']);
    });

    test('a whole plan never uses a cooked dish as an ingredient', () {
      final pantry = [
        ...fullPantry(),
        item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat),
        item('Tomato Ketchup', 1, 'pack'),
        item('Chicken Masala', 1, 'pack'),
      ];
      for (final seed in [1, 2, 3]) {
        final plan = engine.generate(inventory: pantry, start: start, seed: seed).plan!;
        for (final day in plan.dates) {
          for (final slot in MealSlot.values) {
            final uses = plan.meal(day, slot)!.uses;
            for (final bad in ['Chicken Karahi', 'Tomato Ketchup', 'Chicken Masala']) {
              expect(uses, isNot(contains(bad)), reason: '$seed ${dateKey(day)} ${slot.name}');
            }
          }
        }
      }
    });

    test('a pantry holding only a cooked dish cannot make a plan', () {
      final r = engine.generate(
          inventory: [item('Chicken Karahi', 1, 'kg', cat: ItemCategory.meat)],
          start: start);
      expect(r.error, MealPlanEngine.insufficientMessage);
    });
  });

  group('matching is not a loose word match', () {
    final chicken = MealRecipes.byName('Chicken sandwich')!.main.first;
    final tomato = MealRecipes.byName('Chicken karahi')!.main.last;

    test('raw and basic items match', () {
      for (final n in ['Chicken', 'chicken breast', 'Chicken Thighs', 'Fresh chicken 1kg']) {
        expect(chicken.matches(n), isTrue, reason: n);
      }
      expect(tomato.matches('Tomatoes'), isTrue);
      expect(tomato.matches('Tomato paste'), isTrue);
    });

    test('cooked dishes, sauces and seasonings do not', () {
      for (final n in ['Chicken Karahi', 'Chicken karahi', 'Chicken Pulao', 'Chicken Biryani',
          'Chicken Masala', 'Chicken stock cubes', 'Chicken Nuggets', 'Leftover chicken', 'Cooked chicken']) {
        expect(chicken.matches(n), isFalse, reason: n);
      }
      for (final n in ['Tomato Ketchup', 'Tomato soup', 'Tomato sauce']) {
        expect(tomato.matches(n), isFalse, reason: n);
      }
    });

    test('real ingredients with a dish word in the middle are kept', () {
      final bread = MealRecipes.byName('Cheese sandwich')!.main.last;
      final veg = MealRecipes.byName('Vegetable pulao')!.main.last;
      expect(bread.matches('Sandwich bread'), isTrue);
      expect(bread.matches('Burger buns'), isTrue);
      expect(veg.matches('Mix vegetables'), isTrue);
      expect(veg.matches('Stir fry vegetables'), isTrue);
      expect(veg.matches('Frozen carrots'), isTrue);
    });

    test('look-alikes are not the plain ingredient', () {
      final rice = MealRecipes.byName('Chicken pulao')!.main.last;
      final egg = MealRecipes.byName('Egg sandwich')!.main.first;
      final milk = MealRecipes.byName('Cereal with milk')!.main.last;
      final flour = MealRecipes.byName('Paratha and chai')!.main.first;
      expect(rice.matches('Rice flour'), isFalse);
      expect(egg.matches('Egg noodles'), isFalse);
      expect(milk.matches('Coconut milk'), isFalse);
      expect(flour.matches('Atta flour'), isTrue); // flour IS the ingredient there
      expect(rice.matches('Basmati rice'), isTrue);
    });

    test('plural dish names are caught too', () {
      expect(isPreparedDish('Chicken sandwiches'), isTrue);
      expect(isPreparedDish('Chicken nuggets'), isTrue);
    });

    test('the server and the app use the same word lists', () {
      final py = File('backend/meals/planner.py').readAsStringSync();
      final dart = File('lib/features/meals/meal_recipes.dart').readAsStringSync();
      Set<String> pyList(String name) {
        final m = RegExp('$name = frozenset\\(\\s*((?:"[^"]*"\\s*)+)\\.split', dotAll: true)
            .firstMatch(py)!;
        return RegExp(r'"([^"]*)"')
            .allMatches(m.group(1)!)
            .expand((x) => x.group(1)!.split(' '))
            .where((w) => w.isNotEmpty)
            .toSet();
      }
      Set<String> dartList(String name) {
        final m = RegExp('const $name = \\{(.*?)\\};', dotAll: true).firstMatch(dart)!;
        return RegExp(r"'([a-z]+)'").allMatches(m.group(1)!).map((x) => x.group(1)!).toSet();
      }
      expect(dartList('_dishWords'), pyList('DISH_WORDS'));
      expect(dartList('_productWords'), pyList('PRODUCT_WORDS'));
      expect(dartList('_anywhereWords'), pyList('ANYWHERE_WORDS'));
      expect(dartList('_lookalikeWords'), pyList('LOOKALIKE_WORDS'));
    });

    test('isPreparedDish', () {
      expect(isPreparedDish('Chicken Karahi'), isTrue);
      expect(isPreparedDish('Egg curry'), isTrue);
      expect(isPreparedDish('Daal'), isFalse);
      expect(isPreparedDish('Basmati rice'), isFalse);
      expect(isPreparedDish('Milk'), isFalse);
    });
  });
}
