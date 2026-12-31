import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/consumption_service.dart';
import 'package:grocermind_ai/core/services/household_service.dart';
import 'package:grocermind_ai/core/services/inventory_service.dart';
import 'package:grocermind_ai/core/services/notification_service.dart';
import 'package:grocermind_ai/core/theme/app_theme.dart';
import 'package:grocermind_ai/features/analytics/analytics_screen.dart';
import 'package:grocermind_ai/features/predictions/prediction_engine.dart';
import 'package:grocermind_ai/features/predictions/predictions_screen.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:provider/provider.dart';

/// Predictions and Analytics use only the user's own usage history. There is no demo or sample
/// history anywhere in the app, and little or no real data gives a friendly message, not fake numbers.

class FakeUsage extends ConsumptionService {
  FakeUsage(this._list);
  final List<ConsumptionEvent> _list;
  @override
  List<ConsumptionEvent> get events => _list;
  @override
  bool get loading => false;
}

final now = DateTime(2026, 12, 20, 12);

ConsumptionEvent use(String name, double qty, int daysAgo, {String unit = 'L'}) => ConsumptionEvent(
    id: '$name-$daysAgo',
    name: name,
    category: ItemCategory.dairy,
    quantity: qty,
    unit: unit,
    at: now.subtract(Duration(days: daysAgo)));

/// Relative to the real clock, because the screen uses DateTime.now().
ConsumptionEvent recent(String name, double qty, int daysAgo) => ConsumptionEvent(
    id: '$name-$daysAgo',
    name: name,
    category: ItemCategory.dairy,
    quantity: qty,
    unit: 'L',
    at: DateTime.now().subtract(Duration(days: daysAgo, hours: 1)));

Future<void> pump(WidgetTester tester, Widget screen, List<ConsumptionEvent> events) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<HouseholdService>(create: (_) => HouseholdService()),
      ChangeNotifierProvider<NotificationService>(create: (_) => NotificationService()),
      ChangeNotifierProvider<InventoryService>(create: (_) => InventoryService()),
      ChangeNotifierProvider<ConsumptionService>(create: (_) => FakeUsage(events)),
    ],
    child: MaterialApp(theme: AppTheme.light, home: screen),
  ));
  await tester.pump(const Duration(milliseconds: 400));
}

Iterable<File> dartFilesIn(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

void main() {
  group('no demo history in the app', () {
    test('nothing in lib creates, offers or mentions demo or sample usage history', () {
      final words = RegExp(r'addSampleHistory|Load demo|demo history|demo usage|Demo usage|sample history',
          caseSensitive: false);
      final hits = [
        for (final f in dartFilesIn('lib'))
          if (words.hasMatch(f.readAsStringSync())) f.path,
      ];
      expect(hits, isEmpty);
    });

    test('ConsumptionService has no way to write fake records', () {
      final src = File('lib/core/services/consumption_service.dart').readAsStringSync();
      expect(src, isNot(contains('Sample')));
      expect(src, isNot(contains('Random')));
    });
  });

  group('prediction engine with real history only', () {
    final engine = MovingAveragePredictionEngine();
    PredictionResult run(List<ConsumptionEvent> e) =>
        engine.predict(events: e, inventory: const [], now: now);

    test('empty history: not enough data, no numbers', () {
      final r = run(const []);
      expect(r.insufficientData, isTrue);
      expect(r.predictions, isEmpty);
      expect(r.reason, isNotNull);
    });

    test('too few records: not enough data', () {
      final r = run([use('Milk', 1, 3), use('Milk', 1, 1)]);
      expect(r.insufficientData, isTrue);
      expect(r.predictions, isEmpty);
    });

    test('enough records but under a week of history: not enough data', () {
      final r = run([for (var d = 1; d <= 5; d++) use('Milk', 1, d)]);
      expect(r.insufficientData, isTrue);
      expect(r.reason, contains('7 days'));
    });

    test('28 days of real use gives a forecast close to the real weekly use', () {
      final r = run([for (var d = 1; d <= 28; d++) use('Milk', 1, d)]);
      expect(r.insufficientData, isFalse);
      expect(r.predictions.single.weeklyForecast, closeTo(7, 1));
    });

    test('the help text says what is needed, honestly', () {
      expect(insufficientDataHelp, contains('28 days'));
      expect(insufficientDataHelp, contains('7 days'));
      expect(insufficientDataHelp.toLowerCase(), isNot(contains('demo')));
    });
  });

  group('screens with little or no real history', () {
    testWidgets('Predictions with no history: friendly text, no demo button, then the not-enough-data state',
        (tester) async {
      await pump(tester, const PredictionsScreen(), const []);
      expect(find.textContaining('No usage recorded yet'), findsOneWidget);
      expect(find.textContaining(RegExp('demo', caseSensitive: false), findRichText: true), findsNothing);
      expect(find.textContaining('Load'), findsNothing);
      expect(find.text('Generate predictions'), findsOneWidget);

      await tester.tap(find.text('Generate predictions'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.text('Not enough data to generate predictions'), findsOneWidget);
      expect(find.text(insufficientDataHelp), findsOneWidget);
      expect(find.text('Check again'), findsOneWidget);
      expect(find.textContaining(RegExp('demo', caseSensitive: false)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Predictions with a little history: the count, then the not-enough-data state',
        (tester) async {
      await pump(tester, const PredictionsScreen(), [recent('Milk', 1, 2), recent('Milk', 1, 1)]);
      expect(find.text('2 usage records so far.'), findsOneWidget);
      expect(find.textContaining(RegExp('demo', caseSensitive: false)), findsNothing);
      await tester.tap(find.text('Generate predictions'));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.text('Not enough data to generate predictions'), findsOneWidget);
      expect(find.textContaining('Fewer than 3 usage records'), findsOneWidget);
      expect(find.text(insufficientDataHelp), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Predictions with 28 days of real use shows the shopping list', (tester) async {
      await pump(tester, const PredictionsScreen(), [for (var d = 1; d <= 28; d++) recent('Milk', 1, d)]);
      expect(find.text('28 usage records so far.'), findsOneWidget);
      await tester.tap(find.text('Generate predictions'));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.text("Next week's shopping list"), findsOneWidget);
      expect(find.text('Not enough data to generate predictions'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Analytics with no history: explains how usage is recorded, no demo button',
        (tester) async {
      await pump(tester, const AnalyticsScreen(), const []);
      expect(find.textContaining('No usage recorded this month'), findsOneWidget);
      expect(find.textContaining('say "use 2 eggs"'), findsOneWidget);
      expect(find.textContaining(RegExp('demo', caseSensitive: false)), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
