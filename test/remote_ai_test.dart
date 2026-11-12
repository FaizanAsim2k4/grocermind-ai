import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/api_client.dart';
import 'package:grocermind_ai/core/services/remote_ai.dart';
import 'package:grocermind_ai/features/meals/meal_plan_engine.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:grocermind_ai/models/meal_plan.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final DateTime now = DateTime(2026, 11, 5, 12);

http.Response reply(int code, Object body) => http.Response(
      jsonEncode(body),
      code,
      headers: {'content-type': 'application/json'},
    );

RemoteAi remote(MockClient mock) => RemoteAi(
      client: ApiClient(
        client: mock,
        tokenProvider: () async => 'tok',
        baseUrl: 'http://test',
      ),
    );

ConsumptionEvent use(String name, double daysAgo,
        {ItemCategory cat = ItemCategory.dairy}) =>
    ConsumptionEvent(
      id: '$name$daysAgo',
      name: name,
      category: cat,
      quantity: 1,
      unit: 'L',
      at: now.subtract(Duration(minutes: (daysAgo * 1440).round())),
    );

GroceryItem item(String name, double qty,
        {ItemCategory cat = ItemCategory.dairy, DateTime? expiry}) =>
    GroceryItem(
      id: name,
      name: name,
      category: cat,
      quantity: qty,
      unit: 'L',
      lowStockThreshold: 1,
      expiryDate: expiry,
    );

Map<String, dynamic> forecastJson() => {
      'model_version': 'sklearn-wls-v1',
      'predictions': [
        {
          'item_name': 'Milk',
          'unit': 'L',
          'weekly_forecast': 7.0,
          'current_quantity': 2.0,
          'to_buy': 5.0,
          'confidence': 0.9,
          'days_left': 2,
          'event_count': 28,
          'explanation': 'You drink about a litre a day.',
        },
      ],
    };

Map<String, dynamic> planJson({int days = 7}) => {
      'plan_start_date': '2026-11-12',
      'plan_end_date': '2026-11-18',
      'plan_data': {
        for (var i = 0; i < days; i++)
          '2026-11-${12 + i}': {
            for (final s in ['breakfast', 'lunch', 'dinner'])
              s: {
                'name': '$s $i',
                'ingredients': [
                  {'name': 'Eggs', 'in_pantry': true},
                  {'name': 'Salt', 'in_pantry': false},
                ],
              },
          },
      },
    };

void main() {
  group('predictions', () {
    test('sends only recent events and the pantry, and maps the answer',
        () async {
      late Map<String, dynamic> sent;
      final ai = remote(MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return reply(200, forecastJson());
      }));

      final result = await ai.predict(
        events: [use('Milk', 1), use('Milk', 2), use('Milk', 3), use('Milk', 100)],
        inventory: [item('Milk', 2)],
        guests: 2,
        householdSize: 4,
        now: now,
      );

      expect((sent['events'] as List).length, 3); // the 100-day-old one is cut
      expect(sent['guests'], 2);
      expect(sent['household_size'], 4);
      expect((sent['inventory'] as List).first['name'], 'Milk');

      expect(result.insufficientData, isFalse);
      expect(result.modelVersion, 'sklearn-wls-v1');
      final p = result.predictions.single;
      expect(p.name, 'Milk');
      expect(p.category, ItemCategory.dairy);
      expect(p.toBuy, 5.0);
      expect(p.daysLeft, 2);
      expect(p.explanation, 'You drink about a litre a day.');
    });

    test('422 becomes the insufficient-data result (TC-15)', () async {
      final ai = remote(MockClient((req) async => reply(422, {
            'error': 'Not enough data to generate predictions',
            'reason': 'Fewer than 3 usage records so far.',
          })));
      final result = await ai.predict(
          events: [use('Milk', 1)], inventory: const [], now: now);
      expect(result.insufficientData, isTrue);
      expect(result.reason, 'Fewer than 3 usage records so far.');
      expect(result.eventCount, 1);
    });

    test('a 400 or 503 makes the caller fall back', () async {
      for (final code in [400, 503]) {
        final ai = remote(MockClient((req) async => reply(code, {'error': 'x'})));
        await expectLater(
          ai.predict(events: [use('Milk', 1)], inventory: const [], now: now),
          throwsA(isA<BackendUnavailable>()),
          reason: 'status $code',
        );
      }
    });

    test('a garbled answer makes the caller fall back', () {
      expect(
        () => RemoteAi.parsePredictions({'predictions': 'oops'},
            events: const [], inventory: const [], now: now),
        throwsA(isA<BackendUnavailable>()),
      );
    });

    test('items the phone has never seen get the Other category', () {
      final result = RemoteAi.parsePredictions(forecastJson(),
          events: const [], inventory: const [], now: now);
      expect(result.predictions.single.category, ItemCategory.other);
    });
  });

  group('meal plan', () {
    test('sends the pantry, preferences and start date; maps the plan',
        () async {
      late Map<String, dynamic> sent;
      final ai = remote(MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return reply(200, planJson());
      }));

      final result = await ai.mealPlan(
        inventory: [
          item('Eggs', 6, expiry: DateTime.now().add(const Duration(days: 2))),
          item('Empty', 0),
        ],
        start: DateTime(2026, 11, 12),
        diet: Diet.vegetarian,
        notes: 'no spicy food',
        householdSize: 3,
      );

      final inv = sent['inventory'] as List;
      expect(inv.length, 1); // zero stock is not sent
      expect(inv.first['expires_in_days'], isNotNull);
      expect(sent['start_date'], '2026-11-12');
      expect(sent['household_size'], 3);
      expect(sent['preferences'], contains('Vegetarian'));
      expect(sent['preferences'], contains('no spicy food'));
      expect(sent['preferences'], contains('expire soon'));

      final plan = result.plan!;
      expect(plan.days.length, 7);
      expect(plan.diet, 'vegetarian');
      final lunch = plan.meal(DateTime(2026, 11, 12), MealSlot.lunch)!;
      expect(lunch.title, 'lunch 0');
      expect(lunch.uses, ['Eggs']);
      expect(lunch.missing, ['Salt']);
      expect(plan.shoppingList['Salt'], 21);
    });

    test('empty pantry shows the server message (TC-17)', () async {
      final ai = remote(MockClient((req) async => reply(
          400, {'error': 'Insufficient inventory for meal planning'})));
      final result = await ai.mealPlan(
          inventory: const [], start: DateTime(2026, 11, 12));
      expect(result.plan, isNull);
      expect(result.error, 'Insufficient inventory for meal planning');
    });

    test('an incomplete plan makes the caller fall back', () async {
      final ai = remote(MockClient((req) async => reply(200, planJson(days: 5))));
      await expectLater(
        ai.mealPlan(inventory: [item('Eggs', 6)], start: DateTime(2026, 11, 12)),
        throwsA(isA<BackendUnavailable>()),
      );
    });

    test('a 503 (no API key yet) makes the caller fall back', () async {
      final ai = remote(
          MockClient((req) async => reply(503, {'error': 'AI is not set up'})));
      await expectLater(
        ai.mealPlan(inventory: [item('Eggs', 6)], start: DateTime(2026, 11, 12)),
        throwsA(isA<BackendUnavailable>()),
      );
    });
  });

  group('receipts', () {
    test('maps items, units and categories and drops junk', () {
      final items = RemoteAi.parseReceipt({
        'items': [
          {'name': 'Milk', 'quantity': 2, 'unit': 'L', 'category': 'Dairy'},
          {'name': 'Bananas', 'quantity': 1.5, 'unit': 'kg', 'category': 'Produce'},
          {'name': 'Mystery', 'quantity': -1, 'unit': 'bags', 'category': 'Space'},
          {'name': ''},
          'junk',
        ],
      });
      expect(items.length, 3);
      expect(items[0].category, ItemCategory.dairy);
      expect(items[1].quantity, 1.5);
      expect(items[2].quantity, 1);
      expect(items[2].unit, 'pcs');
      expect(items[2].category, ItemCategory.other);
      expect(items.map((i) => i.id).toSet().length, 3);
      expect(items.every((i) => i.include), isTrue);
    });

    test('an unreadable photo is passed on as a rejection (TC-13)', () async {
      final file = File('${Directory.systemTemp.path}/gm_remote_test.png')
        ..writeAsBytesSync([1, 2, 3]);
      addTearDown(() {
        if (file.existsSync()) file.deleteSync();
      });
      final ai = remote(MockClient((req) async =>
          reply(422, {'error': 'OCR Failed - please upload a clearer image'})));
      await expectLater(
        ai.readReceipt(file.path),
        throwsA(isA<BackendRejected>()
            .having((e) => e.message, 'message', contains('OCR Failed'))),
      );
    });
  });
}
