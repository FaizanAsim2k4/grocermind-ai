enum MealSlot {
  breakfast('Breakfast'),
  lunch('Lunch'),
  dinner('Dinner');

  final String label;
  const MealSlot(this.label);
}

/// "2026-11-06" - the key used for each day of the nested plan data.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class PlannedMeal {
  final String title;

  /// Pantry items this meal will use.
  final List<String> uses;

  /// Ingredients that are not in the pantry and need to be bought.
  final List<String> missing;

  /// True when nothing in the pantry fits this slot.
  final bool isOpenSlot;

  const PlannedMeal({
    required this.title,
    this.uses = const [],
    this.missing = const [],
    this.isOpenSlot = false,
  });

  Map<String, dynamic> toMap() => {
        'title': title,
        'uses': uses,
        'missing': missing,
        'open': isOpenSlot,
      };

  factory PlannedMeal.fromMap(Map<String, dynamic> m) => PlannedMeal(
        title: (m['title'] ?? '') as String,
        uses: List<String>.from((m['uses'] as List?) ?? const []),
        missing: List<String>.from((m['missing'] as List?) ?? const []),
        isOpenSlot: (m['open'] ?? false) as bool,
      );
}

/// A 7-day plan. [days] is the nested structure from the design:
///   { "2026-11-06": { "breakfast": {...}, "lunch": {...}, "dinner": {...} } }
class MealPlan {
  final String id;
  final DateTime start;
  final DateTime end;
  final String diet;
  final Map<String, Map<String, PlannedMeal>> days;
  final int? createdAt;

  const MealPlan({
    required this.id,
    required this.start,
    required this.end,
    required this.diet,
    required this.days,
    this.createdAt,
  });

  List<DateTime> get dates => [
        for (var i = 0; i < 7; i++)
          DateTime(start.year, start.month, start.day + i),
      ];

  PlannedMeal? meal(DateTime day, MealSlot slot) =>
      days[dateKey(day)]?[slot.name];

  MealPlan withMeal(DateTime day, MealSlot slot, PlannedMeal meal) {
    final copy = {
      for (final e in days.entries) e.key: {...e.value},
    };
    copy.putIfAbsent(dateKey(day), () => {})[slot.name] = meal;
    return MealPlan(
      id: id,
      start: start,
      end: end,
      diet: diet,
      days: copy,
      createdAt: createdAt,
    );
  }

  MealPlan copyWith({String? id, int? createdAt}) => MealPlan(
        id: id ?? this.id,
        start: start,
        end: end,
        diet: diet,
        days: days,
        createdAt: createdAt ?? this.createdAt,
      );

  /// Ingredients to buy for the whole plan, with how many meals need each.
  Map<String, int> get shoppingList {
    final counts = <String, int>{};
    for (final day in days.values) {
      for (final meal in day.values) {
        for (final m in meal.missing) {
          counts[m] = (counts[m] ?? 0) + 1;
        }
      }
    }
    return counts;
  }

  Map<String, dynamic> toMap() => {
        'startDate': dateKey(start),
        'endDate': dateKey(end),
        'diet': diet,
        'planData': {
          for (final d in days.entries)
            d.key: {for (final s in d.value.entries) s.key: s.value.toMap()},
        },
      };

  factory MealPlan.fromMap(String id, Map<String, dynamic> m) {
    final raw = (m['planData'] as Map?) ?? const {};
    final days = <String, Map<String, PlannedMeal>>{};
    raw.forEach((k, v) {
      final slots = <String, PlannedMeal>{};
      (v as Map).forEach((slot, meal) {
        slots[slot as String] =
            PlannedMeal.fromMap(Map<String, dynamic>.from(meal as Map));
      });
      days[k as String] = slots;
    });
    return MealPlan(
      id: id,
      start: DateTime.parse((m['startDate'] ?? '1970-01-01') as String),
      end: DateTime.parse((m['endDate'] ?? '1970-01-07') as String),
      diet: (m['diet'] ?? 'everything') as String,
      days: days,
      createdAt: (m['createdAt'] as num?)?.toInt(),
    );
  }
}
