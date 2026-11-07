import '../../models/meal_plan.dart';

class Ingredient {
  final String label;
  final List<String> keywords;
  const Ingredient(this.label, this.keywords);

  /// True if a pantry item name (e.g. "Basmati rice", "Tomatoes") is this.
  bool matches(String itemName) {
    final words = itemName.toLowerCase().split(RegExp(r'[^a-z]+'));
    for (final w in words) {
      if (w.isEmpty) continue;
      for (final k in keywords) {
        if (w == k || w == '${k}s' || w == '${k}es') return true;
      }
    }
    return false;
  }
}

class Recipe {
  final String name;
  final Set<MealSlot> slots;

  /// Ingredients that decide whether the pantry can make this meal. Salt, oil,
  /// spices and tea are assumed to be at home.
  final List<Ingredient> main;
  final bool vegetarian;

  const Recipe(this.name, this.slots, this.main, {this.vegetarian = true});
}

const _egg = Ingredient('Eggs', ['egg']);
const _bread = Ingredient('Bread', ['bread', 'toast', 'bun']);
const _milk = Ingredient('Milk', ['milk']);
const _flour = Ingredient('Flour', ['flour', 'atta', 'maida']);
const _potato = Ingredient('Potatoes', ['potato', 'aloo']);
const _tomato = Ingredient('Tomatoes', ['tomato', 'tamatar']);
const _onion = Ingredient('Onions', ['onion', 'pyaz']);
const _rice = Ingredient('Rice', ['rice', 'chawal']);
const _lentil =
    Ingredient('Lentils', ['lentil', 'dal', 'daal', 'masoor', 'moong']);
const _chicken = Ingredient('Chicken', ['chicken']);
const _beef = Ingredient('Beef or mutton', ['beef', 'mutton', 'lamb', 'meat']);
const _fish = Ingredient('Fish', ['fish', 'prawn']);
const _yogurt = Ingredient('Yogurt', ['yogurt', 'yoghurt', 'curd', 'dahi']);
const _veg = Ingredient('Vegetables', [
  'vegetable', 'carrot', 'peas', 'spinach', 'cauliflower', 'gobi', 'cabbage',
  'capsicum', 'cucumber', 'palak'
]);
const _fruit =
    Ingredient('Fruit', ['fruit', 'apple', 'banana', 'mango', 'orange', 'grape']);
const _banana = Ingredient('Bananas', ['banana']);
const _cereal = Ingredient('Cereal', ['cereal', 'cornflakes', 'oats']);
const _spread = Ingredient('Butter or jam', ['butter', 'jam', 'honey', 'ghee']);
const _pasta = Ingredient('Pasta', ['pasta', 'macaroni', 'spaghetti']);
const _noodles = Ingredient('Noodles', ['noodles']);
const _cheese = Ingredient('Cheese', ['cheese']);
const _paneer = Ingredient('Paneer', ['paneer']);
const _spinach = Ingredient('Spinach', ['spinach', 'palak']);
const _beans = Ingredient('Beans or chickpeas', ['beans', 'chickpea', 'chana', 'rajma']);

const _b = {MealSlot.breakfast};
const _ld = {MealSlot.lunch, MealSlot.dinner};
const _all = {MealSlot.breakfast, MealSlot.lunch, MealSlot.dinner};

class MealRecipes {
  static const List<Recipe> all = [
    // Breakfast
    Recipe('Omelette with toast', _b, [_egg, _bread]),
    Recipe('Paratha and chai', _b, [_flour, _milk]),
    Recipe('Cereal with milk', _b, [_cereal, _milk]),
    Recipe('Bread with butter or jam', _b, [_bread, _spread]),
    Recipe('Fried eggs with paratha', _b, [_egg, _flour]),
    Recipe('Banana milkshake', _b, [_banana, _milk]),
    Recipe('Aloo paratha', _b, [_potato, _flour]),
    Recipe('Yogurt with fruit', _b, [_yogurt, _fruit]),
    Recipe('Egg sandwich', _b, [_egg, _bread]),
    // Breakfast, lunch or dinner
    Recipe('Cheese sandwich', _all, [_cheese, _bread]),
    // Lunch and dinner
    Recipe('Daal chawal', _ld, [_lentil, _rice]),
    Recipe('Chicken karahi', _ld, [_chicken, _tomato], vegetarian: false),
    Recipe('Chicken pulao', _ld, [_chicken, _rice], vegetarian: false),
    Recipe('Vegetable pulao', _ld, [_rice, _veg]),
    Recipe('Aloo curry', _ld, [_potato, _tomato]),
    Recipe('Chicken biryani', _ld, [_chicken, _rice], vegetarian: false),
    Recipe('Pasta in tomato sauce', _ld, [_pasta, _tomato]),
    Recipe('Beef curry', _ld, [_beef, _onion], vegetarian: false),
    Recipe('Fish fry with salad', _ld, [_fish, _veg], vegetarian: false),
    Recipe('Egg curry', _ld, [_egg, _tomato]),
    Recipe('Rice with raita', _ld, [_rice, _yogurt]),
    Recipe('Noodles stir-fry', _ld, [_noodles, _veg]),
    Recipe('Daal with roti', _ld, [_lentil, _flour]),
    Recipe('Palak paneer', _ld, [_spinach, _paneer]),
    Recipe('Vegetable curry with roti', _ld, [_veg, _flour]),
    Recipe('Chicken sandwich', _ld, [_chicken, _bread], vegetarian: false),
    Recipe('Tomato soup with bread', _ld, [_tomato, _bread]),
    Recipe('Chana curry with rice', _ld, [_beans, _rice]),
    Recipe('Chicken and potato curry', _ld, [_chicken, _potato],
        vegetarian: false),
  ];

  static Recipe? byName(String name) {
    for (final r in all) {
      if (r.name == name) return r;
    }
    return null;
  }
}
