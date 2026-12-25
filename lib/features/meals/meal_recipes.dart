import '../../models/meal_plan.dart';

/// A pantry name is a cooked dish, sauce or seasoning (not a raw ingredient)
/// when its LAST word says so ("Chicken Karahi", "Tomato Ketchup", "Chicken
/// Masala") or it says "cooked" or "leftover" anywhere. Judging the last word
/// keeps "Sandwich bread", "Mix vegetables" and "Stir fry vegetables" as
/// ingredients. Kept in step with backend/meals/planner.py (a test compares
/// the two lists).
const _dishWords = {
  'karahi', 'karhai', 'korma', 'qorma', 'pulao', 'pilau', 'pulav', 'biryani',
  'curry', 'salan', 'handi', 'nihari', 'haleem', 'tikka', 'kebab', 'kabab',
  'sandwich', 'burger', 'pizza', 'soup', 'stew', 'roast', 'fry', 'fried',
  'fries', 'nugget', 'cutlet', 'samosa', 'pakora',
};
const _productWords = {
  'ketchup', 'sauce', 'juice', 'shake', 'milkshake', 'masala', 'seasoning',
  'stock', 'cube', 'flavour', 'flavor', 'spice', 'mix',
};
const _anywhereWords = {'cooked', 'leftover'};

/// Words that make a look-alike: "Rice flour" is not rice, "Egg noodles" are
/// not eggs.
const _lookalikeWords = {'flour', 'noodle', 'crumb', 'coconut'};

List<String> _words(String name) => [
      for (final w in name.toLowerCase().split(RegExp(r'[^a-z]+')))
        if (w.isNotEmpty) w
    ];

String _singular(String w) {
  if (w.endsWith('ies') && w.length > 4) return '${w.substring(0, w.length - 3)}y';
  if ((w.endsWith('oes') || w.endsWith('ches') || w.endsWith('shes')) &&
      w.length > 4) {
    return w.substring(0, w.length - 2);
  }
  if (w.endsWith('s') && !w.endsWith('ss') && w.length > 2) {
    return w.substring(0, w.length - 1);
  }
  return w;
}

/// True if a pantry item name is a prepared dish, sauce or seasoning rather
/// than a raw or basic ingredient.
bool isPreparedDish(String itemName) {
  final words = _words(itemName).map(_singular).toList();
  if (words.isEmpty) return false;
  if (words.any(_anywhereWords.contains)) return true;
  return _dishWords.contains(words.last) || _productWords.contains(words.last);
}

class Ingredient {
  final String label;
  final List<String> keywords;
  const Ingredient(this.label, this.keywords);

  /// True if a pantry item name (e.g. "Basmati rice", "Tomatoes") is this
  /// ingredient. A name only counts when it holds the ingredient word, is not a
  /// prepared dish and is not a look-alike, so "Chicken" matches "Chicken
  /// breast" but never "Chicken Karahi", and rice never matches "Rice flour".
  bool matches(String itemName) {
    if (isPreparedDish(itemName)) return false;
    final words = _words(itemName);
    final lookalike = words.map(_singular).any((w) =>
        _lookalikeWords.contains(w) && !keywords.contains(w));
    if (lookalike) return false;
    for (final w in words) {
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
