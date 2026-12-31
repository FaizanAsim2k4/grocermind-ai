import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/core/services/auth_service.dart';
import 'package:grocermind_ai/core/services/consumption_service.dart';
import 'package:grocermind_ai/core/services/household_service.dart';
import 'package:grocermind_ai/core/services/inventory_service.dart';
import 'package:grocermind_ai/core/services/meal_plan_service.dart';
import 'package:grocermind_ai/core/services/notification_service.dart';
import 'package:grocermind_ai/core/theme/app_theme.dart';
import 'package:grocermind_ai/core/widgets/skeleton.dart';
import 'package:grocermind_ai/features/analytics/analytics_screen.dart';
import 'package:grocermind_ai/features/home/home_screen.dart';
import 'package:grocermind_ai/features/inventory/inventory_screen.dart';
import 'package:grocermind_ai/features/meals/meal_plan_engine.dart';
import 'package:grocermind_ai/features/meals/meal_planner_screen.dart';
import 'package:grocermind_ai/models/consumption_event.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:grocermind_ai/models/meal_plan.dart';
import 'package:provider/provider.dart';

// ---- stand-ins for the Firestore-backed services (no Firebase in tests) ----

class FakeInventory extends InventoryService {
  FakeInventory(this._list, {this.isLoading = false});
  List<GroceryItem> _list;
  bool isLoading;
  final removed = <String>[];

  /// Change what the "server" holds and tell the screen, like a Firestore snapshot.
  void set({List<GroceryItem>? items, bool? loading}) {
    if (items != null) _list = items;
    if (loading != null) isLoading = loading;
    notifyListeners();
  }

  @override
  int remove(String id) {
    removed.add(id);
    final i = _list.indexWhere((e) => e.id == id);
    _list = [..._list]..removeAt(i);
    notifyListeners();
    return i;
  }

  @override
  bool restore(GroceryItem item, int index) {
    _list = [..._list]..insert(index, item);
    notifyListeners();
    return true;
  }

  @override
  List<GroceryItem> get items => _list;
  @override
  bool get loading => isLoading;
  @override
  List<GroceryItem> get attentionItems =>
      _list.where((i) => i.isLowStock || i.isExpired || i.expiresSoon).toList();
}

class FakeUsage extends ConsumptionService {
  FakeUsage(this._list, {this.isLoading = false});
  final List<ConsumptionEvent> _list;
  final bool isLoading;
  @override
  List<ConsumptionEvent> get events => _list;
  @override
  bool get loading => isLoading;
}

class FakeMeals extends MealPlanService {
  FakeMeals(this._plan, {this.isLoading = false});
  final MealPlan? _plan;
  final bool isLoading;
  @override
  MealPlan? get plan => _plan;
  @override
  bool get loading => isLoading;
}

class FakeNotes extends NotificationService {
  @override
  int get unread => 12;
}

const longName = 'Extra Virgin Cold Pressed Olive Oil Family Value Pack';

List<GroceryItem> pantry() => [
      const GroceryItem(
          id: '1', name: 'Milk', category: ItemCategory.dairy, quantity: 0.5, unit: 'L'),
      GroceryItem(
          id: '2',
          name: longName,
          category: ItemCategory.pantry,
          quantity: 99999,
          unit: 'dozen',
          expiryDate: DateTime.now().subtract(const Duration(days: 2))),
      const GroceryItem(
          id: '3', name: 'Rice', category: ItemCategory.pantry, quantity: 12.5, unit: 'kg'),
      const GroceryItem(
          id: '4', name: 'Eggs', category: ItemCategory.dairy, quantity: 1, unit: 'dozen'),
    ];

List<ConsumptionEvent> usage() => [
      for (var d = 0; d < 20; d++)
        ConsumptionEvent(
          id: 'e$d',
          name: d.isEven ? 'Milk' : longName,
          category: ItemCategory.dairy,
          quantity: 1.5,
          unit: 'L',
          at: DateTime.now().subtract(Duration(days: d)),
        ),
    ];

MealPlan samplePlan() => MealPlanEngine()
    .generate(inventory: pantry(), start: DateTime.now(), seed: 1)
    .plan!;

// ---- helpers ----

class Screen {
  final String name;
  final Widget Function() build;
  final List<ChangeNotifierProvider> providers;
  Screen(this.name, this.build, this.providers);
}

List<ChangeNotifierProvider> providersFor({
  List<GroceryItem>? inventory,
  bool loading = false,
  List<ConsumptionEvent>? events,
  MealPlan? plan,
}) =>
    [
      ChangeNotifierProvider<AuthService>(
          create: (_) => AuthService.forTest(const AppUser(
              uid: 'u', name: 'Muhammad Abdul Rahman Siddiqui', email: 'a@b.c'))),
      ChangeNotifierProvider<HouseholdService>(create: (_) => HouseholdService()),
      ChangeNotifierProvider<NotificationService>(create: (_) => FakeNotes()),
      ChangeNotifierProvider<InventoryService>(
          create: (_) => FakeInventory(inventory ?? pantry(), isLoading: loading)),
      ChangeNotifierProvider<ConsumptionService>(
          create: (_) => FakeUsage(events ?? usage(), isLoading: loading)),
      ChangeNotifierProvider<MealPlanService>(
          create: (_) => FakeMeals(plan, isLoading: loading)),
    ];

Future<void> pump(
  WidgetTester tester,
  Widget screen,
  List<ChangeNotifierProvider> providers, {
  required Size size,
  double textScale = 1,
  bool reduceAnimations = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: providers,
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: reduceAnimations,
        ),
        child: child!,
      ),
      home: screen,
    ),
  ));
  // Not pumpAndSettle: skeletons shimmer forever.
  await tester.pump(const Duration(milliseconds: 400));
}

const sizes = <String, Size>{
  'small phone 320x568': Size(320, 568),
  'large phone 412x915': Size(412, 915),
  'tablet 800x1280': Size(800, 1280),
  'landscape 915x412': Size(915, 412),
};

void main() {
  final screens = <Screen>[
    Screen('Home', () => const HomeScreen(), providersFor()),
    Screen('Inventory', () => const InventoryScreen(), providersFor()),
    Screen('Meals (plan)', () => const MealPlannerScreen(), providersFor(plan: samplePlan())),
    Screen('Meals (no plan)', () => const MealPlannerScreen(), providersFor()),
    Screen('Analytics', () => const AnalyticsScreen(), providersFor()),
    Screen('Analytics (no data)', () => const AnalyticsScreen(), providersFor(events: const [])),
    Screen('Home (empty pantry)', () => const HomeScreen(), providersFor(inventory: const [])),
    Screen('Inventory (empty pantry)', () => const InventoryScreen(), providersFor(inventory: const [])),
  ];

  group('no overflow or exceptions on every main screen', () {
    for (final s in screens) {
      for (final size in sizes.entries) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('${s.name} at ${size.key}, text x$scale', (tester) async {
            await pump(tester, s.build(), s.providers,
                size: size.value, textScale: scale);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  group('loading shows skeletons, not spinners', () {
    final loading = <String, Widget>{
      'Home': const HomeScreen(),
      'Inventory': const InventoryScreen(),
      'Meals': const MealPlannerScreen(),
      'Analytics': const AnalyticsScreen(),
    };
    for (final e in loading.entries) {
      testWidgets('${e.key}: skeleton, no spinner, no overflow at 320 wide and text x2',
          (tester) async {
        await pump(tester, e.value, providersFor(loading: true),
            size: const Size(320, 568), textScale: 2);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        final skeleton =
            find.byWidgetPredicate((w) => w is SkeletonBox || w is SkeletonItemTile);
        // Home shows its skeleton under the buttons; scroll down to it.
        for (var i = 0; i < 6 && skeleton.evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(skeleton, findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('inventory list behaviour', () {
    late FakeInventory inv;

    Future<void> open(WidgetTester tester, {bool loading = false}) async {
      inv = FakeInventory(pantry(), isLoading: loading);
      await pump(tester, const InventoryScreen(), [
        ...providersFor().where((p) => p is! ChangeNotifierProvider<InventoryService>),
        ChangeNotifierProvider<InventoryService>.value(value: inv),
      ], size: const Size(412, 915));
    }

    testWidgets('swaps the skeleton for the list when data arrives', (tester) async {
      await open(tester, loading: true);
      expect(find.text('Milk'), findsNothing);
      expect(find.byType(SkeletonItemTile), findsWidgets);

      inv.set(loading: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Milk'), findsOneWidget);
      expect(find.byType(SkeletonItemTile), findsNothing);
    });

    testWidgets('a new item slides in and the list keeps working', (tester) async {
      await open(tester);
      expect(find.text('Butter'), findsNothing);
      inv.set(items: [
        const GroceryItem(
            id: '9', name: 'Butter', category: ItemCategory.dairy, quantity: 2, unit: 'pcs'),
        ...pantry(),
      ]);
      await tester.pump(); // first frame of the entrance
      expect(find.text('Butter'), findsOneWidget);
      // A second snapshot arrives in the middle of the animation: nothing is cut off or rebuilt.
      inv.set(items: inv.items);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Butter'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Butter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('swipe to delete removes the row and Undo brings it back', (tester) async {
      await open(tester);
      await tester.drag(find.text('Rice'), const Offset(-600, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(inv.removed, ['3']);
      expect(find.text('Rice'), findsNothing);
      expect(find.text('Rice deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Rice'), findsOneWidget);
    });

    testWidgets('search and category filters narrow the list', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'rice');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Rice'), findsOneWidget);
      expect(find.text('Milk'), findsNothing);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets('a reload does not animate every row at once', (tester) async {
      await open(tester);
      inv.set(loading: true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SkeletonItemTile), findsWidgets);
      inv.set(loading: false, items: pantry());
      await tester.pump();
      // Rows that were already there start fully visible, none fades in.
      final opacities = tester.widgetList<Opacity>(find.byType(Opacity)).map((o) => o.opacity);
      expect(opacities, isNotEmpty);
      expect(opacities.every((o) => o == 1.0), true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Milk'), findsOneWidget);
    });
  });

  group('empty states are friendly', () {
    testWidgets('empty pantry on Inventory', (tester) async {
      await pump(tester, const InventoryScreen(), providersFor(inventory: const []),
          size: const Size(320, 568), textScale: 2);
      expect(find.text('Your pantry is empty'), findsOneWidget);
      expect(find.text('Add item'), findsWidgets); // the empty-state button and the add button
    });

    testWidgets('empty pantry on Home', (tester) async {
      await pump(tester, const HomeScreen(), providersFor(inventory: const []),
          size: const Size(412, 915));
      expect(find.text('Your pantry is empty'), findsOneWidget);
    });

    testWidgets('no usage yet on Analytics', (tester) async {
      await pump(tester, const AnalyticsScreen(), providersFor(events: const []),
          size: const Size(320, 568));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('No usage'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('reduced animations', () {
    testWidgets('the skeleton stays still and nothing keeps animating', (tester) async {
      await pump(tester, const InventoryScreen(), providersFor(loading: true),
          size: const Size(412, 915), reduceAnimations: true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(SkeletonItemTile), findsWidgets);
      // With animations reduced no shimmer ticker is scheduled, so pumpAndSettle returns.
      await tester.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 2));
    });

    testWidgets('the skeleton does shimmer when animations are on', (tester) async {
      await pump(tester, const InventoryScreen(), providersFor(loading: true),
          size: const Size(412, 915));
      expect(tester.hasRunningAnimations, true);
    });
  });
}
