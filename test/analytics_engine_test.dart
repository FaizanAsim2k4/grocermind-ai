import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/analytics/analytics_engine.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

int _n = 0;

ConsumptionEvent use(String name, double qty, DateTime at,
    {String unit = 'L', ItemCategory cat = ItemCategory.dairy}) {
  return ConsumptionEvent(
    id: 'e${_n++}',
    name: name,
    category: cat,
    quantity: qty,
    unit: unit,
    at: at,
  );
}

List<ConsumptionEvent> history() => [
      // November 2026
      use('Milk', 1, DateTime(2026, 11, 1, 8)),
      use('Milk', 1, DateTime(2026, 11, 2, 8)),
      use('Milk', 1, DateTime(2026, 11, 15, 8)),
      use('Milk', 1, DateTime(2026, 11, 30, 23)),
      use('Eggs', 2, DateTime(2026, 11, 3, 8), unit: 'pcs'),
      use('Eggs', 3, DateTime(2026, 11, 3, 19), unit: 'pcs'),
      use('Egg', 2, DateTime(2026, 11, 12, 9), unit: 'pcs'),
      use('Bread', 1, DateTime(2026, 11, 10, 9),
          unit: 'pack', cat: ItemCategory.bakery),
      // Just outside the month
      use('Milk', 1, DateTime(2026, 10, 31, 23, 59)),
      use('Milk', 1, DateTime(2026, 12, 1, 0, 0)),
      // October
      use('Bread', 1, DateTime(2026, 10, 5, 9),
          unit: 'pack', cat: ItemCategory.bakery),
      use('Bread', 1, DateTime(2026, 10, 6, 9),
          unit: 'pack', cat: ItemCategory.bakery),
      use('Eggs', 2, DateTime(2026, 10, 7, 9), unit: 'pcs'),
    ];

void main() {
  final engine = AnalyticsEngine();
  final november = DateTime(2026, 11);

  group('TC-20: monthly consumption summary', () {
    test('counts only the selected month', () {
      final s = engine.summarize(history(), november);
      expect(s.records, 8);
      expect(s.distinctItems, 3);
      expect(s.isEmpty, false);
    });

    test('month boundaries are exact', () {
      final s = engine.summarize(history(), november);
      // 31 Oct 23:59 and 1 Dec 00:00 are not November.
      expect(s.log.any((e) => e.at.month != 11), false);
      expect(s.dailyCounts[0], 1); // 1 Nov 08:00
      expect(s.dailyCounts.last, 1); // 30 Nov 23:00
    });

    test('top items are ranked by how often they were used', () {
      final s = engine.summarize(history(), november);
      expect(s.topItems.map((i) => nameKey(i.name)), ['milk', 'egg', 'bread']);
      expect(s.topItems[0].times, 4);
      expect(s.topItems[1].times, 3); // "Egg" and "Eggs" are one item
    });

    test('totals keep their own units', () {
      final s = engine.summarize(history(), november);
      final milk = s.topItems.firstWhere((i) => i.name == 'Milk');
      final eggs = s.topItems.firstWhere((i) => i.name.startsWith('Egg'));
      expect(milk.totalQuantity, 4);
      expect(milk.unit, 'L');
      expect(eggs.totalQuantity, 7);
      expect(eggs.unit, 'pcs');
    });

    test('daily counts add up to the total', () {
      final s = engine.summarize(history(), november);
      expect(s.dailyCounts.length, 30);
      expect(s.dailyCounts.reduce((a, b) => a + b), s.records);
      expect(s.dailyCounts[2], 2); // 3 Nov
      expect(s.busiestDay, 3);
    });

    test('category counts', () {
      final s = engine.summarize(history(), november);
      expect(s.categoryCounts[ItemCategory.dairy], 7);
      expect(s.categoryCounts[ItemCategory.bakery], 1);
    });

    test('February length follows the calendar', () {
      expect(engine.summarize(history(), DateTime(2028, 2)).dailyCounts.length,
          29);
      expect(engine.summarize(history(), DateTime(2027, 2)).dailyCounts.length,
          28);
    });

    test('log is newest first', () {
      final s = engine.summarize(history(), november);
      for (var i = 1; i < s.log.length; i++) {
        expect(s.log[i - 1].at.isBefore(s.log[i].at), false);
      }
    });
  });

  group('comparison and empty months', () {
    test('change against the previous month', () {
      final s = engine.summarize(history(), november);
      expect(s.previousRecords, 4); // October has 4 records
      expect(s.changeVsPrevious, closeTo(1.0, 0.001)); // 8 vs 4 = +100%
    });

    test('no comparison when last month is empty', () {
      final s = engine.summarize(history(), DateTime(2026, 9));
      expect(s.changeVsPrevious, isNull);
    });

    test('a month without data is empty', () {
      final s = engine.summarize(history(), DateTime(2026, 8));
      expect(s.isEmpty, true);
      expect(s.topItems, isEmpty);
      expect(s.busiestDay, 0);
    });

    test('works with no history at all', () {
      final s = engine.summarize(const [], november);
      expect(s.isEmpty, true);
      expect(s.dailyCounts.length, 30);
    });

    test('mixed units: the most recent unit is shown and 1 kg + 500 g adds up to 1500 g', () {
      final s = engine.summarize([
        use('Rice', 1, DateTime(2026, 11, 2), unit: 'kg', cat: ItemCategory.pantry),
        use('Rice', 500, DateTime(2026, 11, 9), unit: 'g', cat: ItemCategory.pantry),
      ], november);
      final rice = s.topItems.single;
      expect(rice.times, 2);
      expect(rice.unit, 'g');
      expect(rice.totalQuantity, 1500);
    });
  });
}
