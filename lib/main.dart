import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'core/router/app_router.dart';
import 'core/services/auth_service.dart';
import 'core/services/consumption_service.dart';
import 'core/services/household_service.dart';
import 'core/services/inventory_service.dart';
import 'core/services/meal_plan_service.dart';
import 'core/services/notification_service.dart';
import 'core/services/scan_history_service.dart';
import 'core/services/voice_history_service.dart';
import 'core/theme/app_theme.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const GrocerMindApp());
}

class GrocerMindApp extends StatelessWidget {
  const GrocerMindApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthService()),
        // Every data service follows the "space" chosen by HouseholdService:
        // users/{uid} when alone, groups/{gid} inside a household.
        ChangeNotifierProxyProvider<AuthService, HouseholdService>(
          create: (_) => HouseholdService(),
          update: (_, auth, household) => household!..attach(auth.user),
        ),
        ChangeNotifierProxyProvider2<AuthService, HouseholdService,
            NotificationService>(
          create: (_) => NotificationService(),
          update: (_, auth, h, notes) => notes!
            ..attach(h.spacePath, auth.user?.uid, pending: h.resolving),
        ),
        ChangeNotifierProxyProvider<HouseholdService, ConsumptionService>(
          create: (_) => ConsumptionService(),
          update: (_, h, usage) =>
              usage!..attach(h.spacePath, pending: h.resolving),
        ),
        ChangeNotifierProxyProvider3<HouseholdService, ConsumptionService,
            NotificationService, InventoryService>(
          create: (_) => InventoryService(),
          update: (_, h, usage, notes, inventory) => inventory!
            ..onConsumed = usage.log
            ..onLowStock = notes.lowStock
            ..attach(h.spacePath, pending: h.resolving),
        ),
        ChangeNotifierProxyProvider<HouseholdService, MealPlanService>(
          create: (_) => MealPlanService(),
          update: (_, h, meals) =>
              meals!..attach(h.spacePath, pending: h.resolving),
        ),
        ChangeNotifierProvider(create: (_) => VoiceHistoryService()),
        ChangeNotifierProvider(create: (_) => ScanHistoryService()),
      ],
      child: const _AppView(),
    );
  }
}

class _AppView extends StatefulWidget {
  const _AppView();

  @override
  State<_AppView> createState() => _AppViewState();
}

class _AppViewState extends State<_AppView> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = createRouter(context.read<AuthService>());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'GrocerMind AI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      routerConfig: _router,
    );
  }
}
