import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/predictions/prediction_engine.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

final DateTime now = DateTime(2026, 11, 5, 12);

ConsumptionEvent use(String name, double qty, double daysAgo,
    {String unit = 'L', ItemCategory cat = ItemCategory.dairy}) {
  return ConsumptionEvent(
    id: '$name-$daysAgo',
    name: name,
    category: cat,
    quantity: qty,
    unit: unit,
    at: now.subtract(Duration(minutes: (daysAgo * 1440).round())),
  );
}

GroceryItem stock(String name, double qty, {String unit = 'L'}) {
  return GroceryItem(
    id: name,
    name: name,
    category: ItemCategory.dairy,
    quantity: qty,
    unit: unit,
    lowStockThreshold: 1,
  );
}

/// One litre of milk every day for four weeks.
List<ConsumptionEvent> dailyMilk() =>
    [for (var k = 0; k < 28; k++) use('Milk', 1, k + 0.5)];

void main() {
  final engine = MovingAveragePredictionEngine();

  group('TC-14: enough history', () {
    test('produces a forecast with a confidence score', () {
      final r = engine.predict(
          events: dailyMilk(), inventory: [stock('Milk', 1)], now: now);
      expect(r.insufficientData, false);
      final p = r.predictions.single;
      expect(p.name, 'Milk');
      expect(p.weeklyForecast, closeTo(7, 0.3));
      expect(p.confidence, inInclusiveRange(0.8, 0.95));
      expect(p.toBuy, inInclusiveRange(6, 7));
      expect(p.daysLeft, lessThanOrEqualTo(1));
      expect(r.modelVersion, 'moving-average-v1');
    });

    test('nothing to buy when stock covers the week', () {
      final r = engine.predict(
          events: dailyMilk(), inventory: [stock('Milk', 20)], now: now);
      expect(r.toBuy, isEmpty);
      expect(r.stocked.length, 1);
      expect(r.stocked.first.toBuy, 0);
    });

    test('quantities are never negative', () {
      final r = engine.predict(
          events: dailyMilk(), inventory: [stock('Milk', 500)], now: now);
      for (final p in r.predictions) {
        expect(p.toBuy, greaterThanOrEqualTo(0));
        expect(p.weeklyForecast, greaterThan(0));
      }
    });

    test('erratic use gives lower confidence than steady use', () {
      final steady = engine.predict(
          events: dailyMilk(), inventory: const [], now: now);
      final erratic = engine.predict(events: [
        use('Milk', 6, 1.5), use('Milk', 6, 2.5), // heavy week
        use('Milk', 0.5, 9.5), use('Milk', 0.5, 10.5),
        use('Milk', 5, 16.5), use('Milk', 0.5, 23.5),
      ], inventory: const [], now: now);
      expect(erratic.predictions.single.confidence,
          lessThan(steady.predictions.single.confidence));
    });

    test('items used only once are ignored', () {
      final r = engine.predict(
        events: [...dailyMilk(), use('Salt', 1, 3, unit: 'kg')],
        inventory: const [],
        now: now,
      );
      expect(r.predictions.map((p) => p.name), ['Milk']);
    });

    test('plural and singular names are treated as one item', () {
      final events = [
        for (var k = 0; k < 14; k++)
          use(k.isEven ? 'Egg' : 'Eggs', 2, k + 0.5, unit: 'pcs'),
      ];
      final r = engine.predict(events: events, inventory: const [], now: now);
      expect(r.predictions.length, 1);
    });
  });

  group('TC-15: not enough history', () {
    test('no records', () {
      final r = engine.predict(events: const [], inventory: const [], now: now);
      expect(r.insufficientData, true);
      expect(r.predictions, isEmpty);
    });

    test('only a few records', () {
      final r = engine.predict(
          events: [use('Milk', 1, 1), use('Milk', 1, 2)],
          inventory: const [],
          now: now);
      expect(r.insufficientData, true);
    });

    test('records span less than seven days', () {
      final r = engine.predict(
        events: [for (var k = 0; k < 5; k++) use('Milk', 1, k + 0.5)],
        inventory: const [],
        now: now,
      );
      expect(r.insufficientData, true);
      expect(r.reason, contains('7 days'));
    });
  });
}
