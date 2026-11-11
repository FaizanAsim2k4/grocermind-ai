import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/predictions/prediction_engine.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

final DateTime now = DateTime(2026, 11, 5, 12);

List<ConsumptionEvent> dailyMilk() => [
      for (var k = 0; k < 28; k++)
        ConsumptionEvent(
          id: 'm$k',
          name: 'Milk',
          category: ItemCategory.dairy,
          quantity: 1,
          unit: 'L',
          at: now.subtract(Duration(minutes: ((k + 0.5) * 1440).round())),
        ),
    ];

GroceryItem stock(double q) => GroceryItem(
    id: 'milk',
    name: 'Milk',
    category: ItemCategory.dairy,
    quantity: q,
    unit: 'L',
    lowStockThreshold: 1);

void main() {
  final engine = MovingAveragePredictionEngine();

  test('guest factor maths', () {
    expect(guestFactor(0, 4), 1.0);
    expect(guestFactor(2, 4), 1.5);
    expect(guestFactor(4, 4), 2.0);
    expect(guestFactor(3, 1), 4.0);
  });

  test('negative guests and zero household size are safe', () {
    expect(guestFactor(-5, 4), 1.0);
    expect(guestFactor(2, 0), 3.0);
  });

  test('guests raise the weekly forecast and the amount to buy', () {
    final base = engine.predict(
        events: dailyMilk(), inventory: [stock(2)], now: now);
    final withGuests = engine.predict(
        events: dailyMilk(),
        inventory: [stock(2)],
        now: now,
        guests: 2,
        householdSize: 4);
    final a = base.predictions.first;
    final b = withGuests.predictions.first;
    expect(b.weeklyForecast, closeTo(a.weeklyForecast * 1.5, 0.001));
    expect(b.toBuy, greaterThan(a.toBuy));
    expect(b.daysLeft!, lessThanOrEqualTo(a.daysLeft!));
  });

  test('no guests gives the same result as before', () {
    final x = engine.predict(events: dailyMilk(), inventory: [stock(2)], now: now);
    final y = engine.predict(
        events: dailyMilk(),
        inventory: [stock(2)],
        now: now,
        guests: 0,
        householdSize: 5);
    expect(y.predictions.first.weeklyForecast,
        x.predictions.first.weeklyForecast);
  });

  test('amount to buy never goes negative', () {
    final r = engine.predict(
        events: dailyMilk(),
        inventory: [stock(100)],
        now: now,
        guests: 6,
        householdSize: 2);
    expect(r.predictions.first.toBuy, 0);
  });
}
