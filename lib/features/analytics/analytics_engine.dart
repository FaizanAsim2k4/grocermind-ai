import '../../models/consumption_event.dart';
import '../../models/grocery_item.dart';

/// Usage of one item during a month.
class ItemUsage {
  final String name;
  final ItemCategory category;

  /// Unit of [totalQuantity] (the unit most recently used for this item).
  final String unit;
  final double totalQuantity;

  /// How many times the item was used.
  final int times;

  const ItemUsage({
    required this.name,
    required this.category,
    required this.unit,
    required this.totalQuantity,
    required this.times,
  });
}

class MonthlySummary {
  final DateTime month;

  /// Number of usage records in the month.
  final int records;
  final int distinctItems;

  /// Most used first.
  final List<ItemUsage> topItems;

  /// Usage records per day; index 0 is day 1.
  final List<int> dailyCounts;
  final Map<ItemCategory, int> categoryCounts;

  /// Day of the month with the most usage (1 to 31), or 0 if there is none.
  final int busiestDay;
  final int previousRecords;
  final List<ConsumptionEvent> log;

  const MonthlySummary({
    required this.month,
    required this.records,
    required this.distinctItems,
    required this.topItems,
    required this.dailyCounts,
    required this.categoryCounts,
    required this.busiestDay,
    required this.previousRecords,
    required this.log,
  });

  bool get isEmpty => records == 0;

  /// Change against the previous month as a fraction (0.25 = 25% more), or
  /// null when last month had no data to compare with.
  double? get changeVsPrevious =>
      previousRecords == 0 ? null : (records - previousRecords) / previousRecords;
}

/// Turns the usage history into the numbers behind the analytics dashboard.
///
/// Items are measured in different units, so the charts count how often an
/// item was used; real quantities are shown next to each item with its unit.
class AnalyticsEngine {
  MonthlySummary summarize(List<ConsumptionEvent> events, DateTime month) {
    final first = DateTime(month.year, month.month, 1);
    final next = DateTime(month.year, month.month + 1, 1);
    final prev = DateTime(month.year, month.month - 1, 1);

    List<ConsumptionEvent> inRange(DateTime from, DateTime to) => events
        .where((e) => !e.at.isBefore(from) && e.at.isBefore(to))
        .toList();

    final current = inRange(first, next);
    final previousCount = inRange(prev, first).length;

    final groups = <String, List<ConsumptionEvent>>{};
    for (final e in current) {
      groups.putIfAbsent(nameKey(e.name), () => []).add(e);
    }

    final items = <ItemUsage>[];
    for (final g in groups.values) {
      final latest = g.reduce((a, b) => a.at.isAfter(b.at) ? a : b);
      // Uses in a compatible unit (g for kg, ml for L, pcs for dozen) are converted, as in the
      // predictions; a record in an unrelated unit (packs versus litres) is not added up.
      final total = g.fold<double>(
          0, (sum, e) => sum + (convertQuantity(e.quantity, e.unit, latest.unit) ?? 0));
      items.add(ItemUsage(
        name: latest.name,
        category: latest.category,
        unit: latest.unit,
        totalQuantity: total,
        times: g.length,
      ));
    }
    items.sort((a, b) {
      final byTimes = b.times.compareTo(a.times);
      return byTimes != 0 ? byTimes : b.totalQuantity.compareTo(a.totalQuantity);
    });

    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final daily = List<int>.filled(daysInMonth, 0);
    final categories = <ItemCategory, int>{};
    for (final e in current) {
      daily[e.at.day - 1]++;
      categories[e.category] = (categories[e.category] ?? 0) + 1;
    }

    var busiest = 0;
    var busiestCount = 0;
    for (var i = 0; i < daily.length; i++) {
      if (daily[i] > busiestCount) {
        busiestCount = daily[i];
        busiest = i + 1;
      }
    }

    final log = [...current]..sort((a, b) => b.at.compareTo(a.at));

    return MonthlySummary(
      month: first,
      records: current.length,
      distinctItems: groups.length,
      topItems: items,
      dailyCounts: daily,
      categoryCounts: categories,
      busiestDay: busiest,
      previousRecords: previousCount,
      log: log,
    );
  }
}
