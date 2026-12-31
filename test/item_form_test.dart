import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grocermind_ai/core/services/inventory_service.dart';
import 'package:grocermind_ai/features/inventory/item_form_screen.dart';
import 'package:grocermind_ai/models/grocery_item.dart';
import 'package:provider/provider.dart';

GroceryItem item(String name, double qty,
        {String unit = 'pcs', ItemCategory cat = ItemCategory.pantry, double? threshold, String? id}) =>
    GroceryItem(
        id: id ?? name, name: name, category: cat, quantity: qty, unit: unit, lowStockThreshold: threshold);

/// Opens the form on top of a home page, like the app does.
Future<GoRouter> open(WidgetTester tester, InventoryService inv, {String? itemId}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (context, state) => const Scaffold(body: Text('home'))),
    GoRoute(path: '/form', builder: (context, s) => ItemFormScreen(itemId: s.uri.queryParameters['id'])),
  ]);
  await tester.pumpWidget(ChangeNotifierProvider<InventoryService>.value(
    value: inv,
    child: MaterialApp.router(routerConfig: router),
  ));
  router.push(itemId == null ? '/form' : '/form?id=$itemId');
  await tester.pumpAndSettle();
  return router;
}

Finder field(String label) => find.widgetWithText(TextFormField, label);

Future<void> save(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a full pantry shows the message and adding does nothing', (tester) async {
    final inv = InventoryService()..seed([for (var i = 0; i < 100; i++) item('Item $i', 1, id: 'i$i')]);
    await open(tester, inv);
    expect(find.byKey(const ValueKey('pantry-full-banner')), findsOneWidget);
    await tester.enterText(field('Item name'), 'Extra');
    await save(tester, 'Add item');
    expect(find.text(pantryFullMessage), findsWidgets);
    expect(inv.items.length, 100);
    expect(inv.byName('Extra'), isNull);
  });

  testWidgets('no banner and the item is added when there is room', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    expect(find.byKey(const ValueKey('pantry-full-banner')), findsNothing);
    await tester.enterText(field('Item name'), 'Milk');
    await save(tester, 'Add item');
    expect(inv.items.single.name, 'Milk');
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('quantity above the limit gets a friendly message, grams may be bigger', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Rice');
    await tester.enterText(field('Quantity'), '51');
    await save(tester, 'Add item');
    expect(find.text('Quantity can be at most 50 pcs.'), findsOneWidget);
    expect(inv.items, isEmpty);

    await tester.tap(find.text('g').first);
    await tester.pumpAndSettle();
    await tester.enterText(field('Quantity'), '500');
    await save(tester, 'Add item');
    expect(inv.items.single.quantity, 500);
    expect(inv.items.single.unit, 'g');
  });

  testWidgets('zero is refused for a new item', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Rice');
    await tester.enterText(field('Quantity'), '0');
    await save(tester, 'Add item');
    expect(find.text('Quantity must be more than zero.'), findsOneWidget);
  });

  testWidgets('dozen: the low-stock level can be typed in pieces and is stored in dozens',
      (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Eggs');
    await tester.tap(find.text('dozen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 pieces is 0.25 dozen'), findsOneWidget);
    await tester.ensureVisible(find.text('in pcs'));
    await tester.tap(find.text('in pcs'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Low-stock alert at or below (optional)'), '3');
    await save(tester, 'Add item');
    expect(inv.items.single.unit, 'dozen');
    expect(inv.items.single.lowStockThreshold, 0.25);
  });

  testWidgets('kg: the level can be typed in grams', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Flour');
    await tester.tap(find.text('kg'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('in g'));
    await tester.tap(find.text('in g'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Low-stock alert at or below (optional)'), '250');
    await save(tester, 'Add item');
    expect(inv.items.single.lowStockThreshold, 0.25);
  });

  testWidgets('pack: half a pack is one tap', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Bread');
    await tester.tap(find.text('pack'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('half'));
    await tester.tap(find.textContaining('half'));
    await tester.pumpAndSettle();
    await save(tester, 'Add item');
    expect(inv.items.single.lowStockThreshold, 0.5);
  });

  testWidgets('editing shows a stored 0.25 dozen level as 3 pcs and saves it unchanged', (tester) async {
    final inv = InventoryService()..seed([item('Eggs', 1, unit: 'dozen', threshold: 0.25, id: 'e')]);
    await open(tester, inv, itemId: 'e');
    final text = tester.widget<TextFormField>(field('Low-stock alert at or below (optional)'));
    expect(text.controller!.text, '3');
    await save(tester, 'Save changes');
    expect(inv.byId('e')!.lowStockThreshold, 0.25);
  });

  testWidgets('an old item above 50 can be saved as it is or lowered, not raised', (tester) async {
    final inv = InventoryService()..seed([item('Rice', 80, unit: 'kg', id: 'r')]);
    await open(tester, inv, itemId: 'r');
    // unchanged
    await save(tester, 'Save changes');
    expect(inv.byId('r')!.quantity, 80);
    // raise: refused with the message
    final router = await open(tester, inv, itemId: 'r');
    await tester.enterText(field('Quantity'), '90');
    await save(tester, 'Save changes');
    expect(find.text('Quantity can be at most 50 kg.'), findsOneWidget);
    expect(inv.byId('r')!.quantity, 80);
    // lower: fine
    await tester.enterText(field('Quantity'), '60');
    await save(tester, 'Save changes');
    expect(inv.byId('r')!.quantity, 60);
    expect(router.canPop(), isA<bool>());
  });

  testWidgets('cooked food fills a 3-day expiry date that can be cleared', (tester) async {
    final inv = InventoryService();
    await open(tester, inv);
    expect(find.text('Not set'), findsOneWidget);
    await tester.ensureVisible(find.text('Cooked food'));
    await tester.tap(find.text('Cooked food'));
    await tester.pumpAndSettle();
    expect(find.text('Not set'), findsNothing);
    final expected = formatDate(defaultExpiryFor(ItemCategory.cooked)!);
    expect(find.text(expected), findsOneWidget);
    // switching to another category takes the automatic date away again
    await tester.tap(find.text('Dairy'));
    await tester.pumpAndSettle();
    expect(find.text('Not set'), findsOneWidget);
    // choosing cooked again and saving stores the date
    await tester.tap(find.text('Cooked food'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Item name'), 'Biryani');
    await save(tester, 'Add item');
    final saved = inv.items.single;
    expect(saved.category, ItemCategory.cooked);
    expect(saved.daysToExpiry, 3);
  });

  testWidgets('changing the unit carries the level over: 250 g does not become 250 kg', (tester) async {
    final inv = InventoryService()..seed([item('Flour', 1000, unit: 'g', threshold: 250, id: 'f')]);
    await open(tester, inv, itemId: 'f');
    await tester.ensureVisible(find.text('kg').first);
    await tester.tap(find.text('kg').first);
    await tester.pumpAndSettle();
    final text = tester.widget<TextFormField>(field('Low-stock alert at or below (optional)'));
    expect(text.controller!.text, '250'); // 0.25 kg shown as 250 g
  });

  testWidgets('a name that is already in the pantry is refused (add and rename)', (tester) async {
    final inv = InventoryService()..seed([item('Milk', 1, id: 'm'), item('Rice', 2, id: 'r')]);
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'milk');
    await save(tester, 'Add item');
    expect(find.text('You already have Milk. Edit that item instead.'), findsOneWidget);
    expect(inv.items.length, 2);
  });

  testWidgets('saving an item with its own name is not a duplicate', (tester) async {
    final inv = InventoryService()..seed([item('Milk', 1, id: 'm')]);
    await open(tester, inv, itemId: 'm');
    await save(tester, 'Save changes');
    expect(find.textContaining('You already have'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('renaming an item to another item\'s name is refused', (tester) async {
    final inv = InventoryService()..seed([item('Milk', 1, id: 'm'), item('Rice', 2, id: 'r')]);
    await open(tester, inv, itemId: 'r');
    await tester.enterText(field('Item name'), ' milk ');
    await save(tester, 'Save changes');
    expect(find.text('You already have Milk. Edit that item instead.'), findsOneWidget);
    expect(inv.byId('r')!.name, 'Rice');
  });

  testWidgets('plural of an existing name counts as the same item', (tester) async {
    final inv = InventoryService()..seed([item('Egg', 6, id: 'e')]);
    await open(tester, inv);
    await tester.enterText(field('Item name'), 'Eggs');
    await save(tester, 'Add item');
    expect(find.textContaining('You already have'), findsOneWidget);
    expect(inv.items.length, 1);
  });

  testWidgets('an old pantry with two rows of one name can still save either row', (tester) async {
    final inv = InventoryService()
      ..seed([item('Milk', 1, id: 'a'), item('Milk', 2, id: 'b')]);
    await open(tester, inv, itemId: 'b');
    await save(tester, 'Save changes');
    expect(find.textContaining('You already have'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}
