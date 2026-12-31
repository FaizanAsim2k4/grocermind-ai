import '../../features/meals/meal_plan_engine.dart';
import '../../features/ocr/receipt_parser.dart';
import '../../features/predictions/prediction_engine.dart';
import '../../models/consumption_event.dart';
import '../../models/grocery_item.dart';
import '../../models/meal_plan.dart';
import 'api_client.dart';

/// Calls the Django server's Claude-powered endpoints.
///
/// The app sends a snapshot of its own data with every request and the server
/// stores nothing, so the on-phone engines remain the fallback: every method
/// throws [BackendUnavailable] when the server cannot be used, and the screen
/// then runs the local engine instead.
class RemoteAi {
  RemoteAi({ApiClient? client}) : _api = client ?? ApiClient();

  final ApiClient _api;

  static const predictionModel = 'sklearn-wls-v1';
  static const _historyDays = 56;
  static const mealPlanTimeout = Duration(seconds: 45);

  // ---------------------------------------------------------- predictions

  Future<PredictionResult> predict({
    required List<ConsumptionEvent> events,
    required List<GroceryItem> inventory,
    int guests = 0,
    int householdSize = 1,
    DateTime? now,
  }) async {
    final t = now ?? DateTime.now();
    final since = t.subtract(const Duration(days: _historyDays));
    final recent = events.where((e) => e.at.isAfter(since)).toList();
    try {
      final data = await _api.postJson('/api/ai/predictions', {
        'events': [
          for (final e in recent)
            {
              'name': e.name,
              'unit': e.unit,
              'quantity': e.quantity,
              'at': e.at.millisecondsSinceEpoch,
            },
        ],
        'inventory': [
          for (final i in inventory)
            {
              'name': i.name,
              'category': i.category.label,
              'unit': i.unit,
              'quantity': i.quantity,
            },
        ],
        'guests': guests,
        'household_size': householdSize,
      });
      return parsePredictions(data,
          events: events, inventory: inventory, now: t);
    } on BackendRejected catch (e) {
      if (e.status != 422) throw BackendUnavailable(e.message);
      return PredictionResult(
        predictions: const [],
        insufficientData: true,
        reason: e.reason ?? e.message,
        historyDays: _historyDaysOf(events, t),
        eventCount: events.length,
        generatedAt: t,
        modelVersion: predictionModel,
      );
    }
  }

  static int _historyDaysOf(List<ConsumptionEvent> events, DateTime t) {
    if (events.isEmpty) return 0;
    final earliest =
        events.map((e) => e.at).reduce((a, b) => a.isBefore(b) ? a : b);
    return t.difference(earliest).inDays;
  }

  static double _d(Object? v) => v is num ? v.toDouble() : 0.0;

  static PredictionResult parsePredictions(
    Map<String, dynamic> data, {
    required List<ConsumptionEvent> events,
    required List<GroceryItem> inventory,
    required DateTime now,
  }) {
    final categories = <String, ItemCategory>{
      for (final i in inventory) nameKey(i.name): i.category,
      for (final e in events) nameKey(e.name): e.category,
    };
    final rows = data['predictions'];
    if (rows is! List) {
      throw const BackendUnavailable('The server sent an unexpected answer.');
    }
    final out = <Prediction>[];
    for (final r in rows) {
      if (r is! Map) continue;
      final name = '${r['item_name'] ?? ''}';
      if (name.isEmpty) continue;
      final explanation = r['explanation'];
      out.add(Prediction(
        name: name,
        category: categories[nameKey(name)] ?? ItemCategory.other,
        unit: '${r['unit'] ?? ''}',
        weeklyForecast: _d(r['weekly_forecast']),
        currentQuantity: _d(r['current_quantity']),
        toBuy: _d(r['to_buy']),
        confidence: _d(r['confidence']),
        daysLeft: (r['days_left'] as num?)?.toInt(),
        eventCount: (r['event_count'] as num?)?.toInt() ?? 0,
        explanation: explanation is String && explanation.isNotEmpty
            ? explanation
            : null,
      ));
    }
    return PredictionResult(
      predictions: out,
      insufficientData: out.isEmpty,
      reason: out.isEmpty ? 'No item has been used often enough yet.' : null,
      historyDays: _historyDaysOf(events, now),
      eventCount: events.length,
      generatedAt: now,
      modelVersion: '${data['model_version'] ?? predictionModel}',
    );
  }

  // ----------------------------------------------------------- meal plan

  Future<MealPlanResult> mealPlan({
    required List<GroceryItem> inventory,
    required DateTime start,
    Diet diet = Diet.everything,
    bool preferExpiring = true,
    String notes = '',
    int householdSize = 1,
  }) async {
    final preferences = [
      if (diet == Diet.vegetarian) 'Vegetarian (eggs and dairy are fine)',
      if (notes.trim().isNotEmpty) notes.trim(),
      if (preferExpiring) 'Use items that expire soon first',
    ].join('. ');
    try {
      final data = await _api.postJson('/api/ai/meal-plan', {
        'inventory': [
          // Cooked food is a finished dish, not an ingredient: it is not sent for planning.
          for (final i in inventory
              .where((i) => i.quantity > 0 && i.category != ItemCategory.cooked))
            {
              'name': i.name,
              'category': i.category.label,
              'unit': i.unit,
              'quantity': i.quantity,
              if (i.daysToExpiry != null) 'expires_in_days': i.daysToExpiry,
            },
        ],
        'start_date': dateKey(start),
        'household_size': householdSize,
        'preferences': preferences,
        // The AI writes a whole week, which takes longer than a forecast.
      }, timeout: mealPlanTimeout);
      return MealPlanResult.ok(parseMealPlan(data, diet));
    } on BackendRejected catch (e) {
      return MealPlanResult.error(e.message);
    }
  }

  static MealPlan parseMealPlan(Map<String, dynamic> data, Diet diet) {
    const incomplete = BackendUnavailable('The server sent an incomplete plan.');
    final raw = data['plan_data'];
    if (raw is! Map) throw incomplete;

    final days = <String, Map<String, PlannedMeal>>{};
    raw.forEach((key, value) {
      if (value is! Map) throw incomplete;
      final slots = <String, PlannedMeal>{};
      for (final slot in MealSlot.values) {
        final meal = value[slot.name];
        if (meal is! Map) throw incomplete;
        slots[slot.name] = _meal(meal);
      }
      days['$key'] = slots;
    });
    if (days.length != 7) throw incomplete;

    try {
      return MealPlan(
        id: '',
        start: DateTime.parse('${data['plan_start_date']}'),
        end: DateTime.parse('${data['plan_end_date']}'),
        diet: diet.name,
        days: days,
      );
    } on FormatException {
      throw incomplete;
    }
  }

  static PlannedMeal _meal(Map m) {
    final uses = <String>[];
    final missing = <String>[];
    final ingredients = m['ingredients'];
    if (ingredients is List) {
      for (final ing in ingredients) {
        if (ing is! Map) continue;
        final name = '${ing['name'] ?? ''}'.trim();
        if (name.isEmpty) continue;
        (ing['in_pantry'] == true ? uses : missing).add(name);
      }
    }
    return PlannedMeal(title: '${m['name'] ?? ''}', uses: uses, missing: missing);
  }

  // ------------------------------------------------------------ receipts

  Future<List<ScannedItem>> readReceipt(String imagePath) async {
    final data = await _api.postFile('/api/ai/receipt',
        field: 'image_file', filePath: imagePath);
    return parseReceipt(data);
  }

  static List<ScannedItem> parseReceipt(Map<String, dynamic> data) {
    final rows = data['items'];
    if (rows is! List) {
      throw const BackendUnavailable('The server sent an unexpected answer.');
    }
    final out = <ScannedItem>[];
    for (final r in rows) {
      if (r is! Map) continue;
      final name = cleanName('${r['name'] ?? ''}');
      if (name.isEmpty) continue;
      final qty = r['quantity'];
      final raw = '${r['unit'] ?? ''}';
      final unit = itemUnits.contains(raw) ? raw : 'pcs';
      out.add(ScannedItem(
        id: 'ai_${out.length}',
        name: name,
        // Over the per-unit limit (50, or 50000 for g and ml) is a misread: 1, as on the server.
        quantity: qty is num && qty > 0 ? (cleanQuantity(qty, unit) ?? 1) : 1,
        unit: unit,
        category: ItemCategory.values.firstWhere(
          (c) => c.label == r['category'],
          orElse: () => ItemCategory.other,
        ),
        source: 'Read by Claude',
      ));
    }
    return out;
  }
}
