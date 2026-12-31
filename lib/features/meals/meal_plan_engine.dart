import 'dart:math' as math;

import '../../models/grocery_item.dart';
import '../../models/meal_plan.dart';
import 'meal_recipes.dart';

enum Diet { everything, vegetarian }

class MealPlanResult {
  final MealPlan? plan;
  final String? error;
  const MealPlanResult.ok(MealPlan this.plan) : error = null;
  const MealPlanResult.error(String this.error) : plan = null;
}

class _Match {
  final Ingredient ingredient;
  final GroceryItem? item;
  const _Match(this.ingredient, this.item);
}

/// Rule-based planner. It picks a recipe for each of the 21 slots, preferring
/// meals the pantry can fully cover, using items that expire soon, and
/// avoiding repeats. Each use draws down an estimated number of servings from
/// the matching pantry item, so a single egg cannot feed ten omelettes.
///
/// The app only depends on [generate], so a server-side planner (POST
/// /api/meals/generate) can replace this class later.
class MealPlanEngine {
  static const insufficientMessage = 'Insufficient inventory for meal planning';

  MealPlanResult generate({
    required List<GroceryItem> inventory,
    required DateTime start,
    Diet diet = Diet.everything,
    bool preferExpiring = true,
    int? seed,
  }) {
    final usable = _usable(inventory);
    if (usable.isEmpty) return const MealPlanResult.error(insufficientMessage);

    final pool = _pool(diet);
    final canUseSomething = pool.any((r) =>
        r.main.any((ing) => usable.any((i) => ing.matches(i.name))));
    if (!canUseSomething) {
      return const MealPlanResult.error(insufficientMessage);
    }

    final servings = <String, int>{for (final i in usable) i.id: _servings(i)};
    final timesUsed = <String, int>{};
    final rnd = math.Random(seed ?? 1);
    final first = DateTime(start.year, start.month, start.day);
    final days = <String, Map<String, PlannedMeal>>{};

    for (var d = 0; d < 7; d++) {
      final date = DateTime(first.year, first.month, first.day + d);
      final dayMeals = <String, PlannedMeal>{};
      final today = <String>{};

      for (final slot in MealSlot.values) {
        Recipe? best;
        List<_Match> bestMatches = const [];
        var bestScore = -1e9;
        var bestMatched = 0;

        for (final r in pool.where((r) => r.slots.contains(slot))) {
          final matches = _match(r, usable, servings);
          final matched = matches.where((m) => m.item != null).length;
          var score = matched == 0
              ? -5.0
              : (matched == r.main.length ? 10.0 : 2.0 * matched / r.main.length);
          if (preferExpiring &&
              matches.any((m) => m.item != null && m.item!.expiresSoon)) {
            score += 3;
          }
          score -= 4.0 * (timesUsed[r.name] ?? 0);
          if (today.contains(r.name)) score -= 6;
          score += rnd.nextDouble();

          if (score > bestScore) {
            best = r;
            bestMatches = matches;
            bestScore = score;
            bestMatched = matched;
          }
        }

        if (best == null || bestMatched == 0) {
          dayMeals[slot.name] = const PlannedMeal(
            title: 'Open slot',
            isOpenSlot: true,
          );
          continue;
        }

        for (final m in bestMatches) {
          if (m.item != null) {
            servings[m.item!.id] = (servings[m.item!.id] ?? 1) - 1;
          }
        }
        timesUsed[best.name] = (timesUsed[best.name] ?? 0) + 1;
        today.add(best.name);
        dayMeals[slot.name] = _meal(best, bestMatches);
      }
      days[dateKey(date)] = dayMeals;
    }

    return MealPlanResult.ok(MealPlan(
      id: '',
      start: first,
      end: DateTime(first.year, first.month, first.day + 6),
      diet: diet.name,
      days: days,
    ));
  }

  /// Recipes allowed by [diet], for the "swap this meal" list.
  List<Recipe> recipesFor(MealSlot slot, Diet diet) =>
      _pool(diet).where((r) => r.slots.contains(slot)).toList();

  /// What a recipe would use and still need, given the current pantry.
  PlannedMeal describe(Recipe recipe, List<GroceryItem> inventory) {
    final usable = _usable(inventory);
    final servings = <String, int>{for (final i in usable) i.id: _servings(i)};
    return _meal(recipe, _match(recipe, usable, servings));
  }

  // ------------------------------------------------------------- helpers

  /// Pantry items a recipe may use. Cooked food (biryani, karahi, leftovers) is a finished dish,
  /// never an ingredient, whatever its name; prepared-dish names are also skipped when matching.
  List<GroceryItem> _usable(List<GroceryItem> inv) => inv
      .where((i) =>
          i.quantity > 0 && !i.isExpired && i.category != ItemCategory.cooked)
      .toList();

  List<Recipe> _pool(Diet diet) => MealRecipes.all
      .where((r) => diet == Diet.everything || r.vegetarian)
      .toList();

  PlannedMeal _meal(Recipe r, List<_Match> matches) {
    return PlannedMeal(
      title: r.name,
      uses: [
        for (final m in matches)
          if (m.item != null) m.item!.name,
      ],
      missing: [
        for (final m in matches)
          if (m.item == null) m.ingredient.label,
      ],
    );
  }

  /// For each ingredient, the pantry item that would supply it (soonest expiry
  /// first), or null if nothing with servings left matches.
  List<_Match> _match(
      Recipe r, List<GroceryItem> usable, Map<String, int> servings) {
    return [
      for (final ing in r.main)
        _Match(ing, _pick(ing, usable, servings)),
    ];
  }

  GroceryItem? _pick(
      Ingredient ing, List<GroceryItem> usable, Map<String, int> servings) {
    GroceryItem? best;
    for (final i in usable) {
      if ((servings[i.id] ?? 0) <= 0 || !ing.matches(i.name)) continue;
      if (best == null) {
        best = i;
      } else if (i.expiryDate != null &&
          (best.expiryDate == null || i.expiryDate!.isBefore(best.expiryDate!))) {
        best = i;
      }
    }
    return best;
  }

  /// Rough number of meals an item can supply.
  int _servings(GroceryItem i) {
    final q = i.quantity;
    final raw = switch (i.unit) {
      'kg' || 'L' => q * 4,
      'g' || 'ml' => q / 250,
      'dozen' => q * 6,
      'pack' => q * 2,
      _ => q / 2, // pcs
    };
    return math.max(1, raw.ceil());
  }
}
