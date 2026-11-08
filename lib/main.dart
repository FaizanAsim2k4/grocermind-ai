import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'core/router/app_router.dart';
import 'core/services/auth_service.dart';
import 'core/services/consumption_service.dart';
import 'core/services/inventory_service.dart';
import 'core/services/meal_plan_service.dart';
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
        // The inventory follows whoever is signed in: each user gets their own
        // collection users/{uid}/inventory in Firestore.
        ChangeNotifierProxyProvider<AuthService, ConsumptionService>(
          create: (_) => ConsumptionService(),
          update: (_, auth, usage) => usage!..attach(auth.user?.uid),
        ),
        ChangeNotifierProxyProvider2<AuthService, ConsumptionService,
            InventoryService>(
          create: (_) => InventoryService(),
          update: (_, auth, usage, inventory) => inventory!
            ..onConsumed = usage.log
            ..attach(auth.user?.uid),
        ),
        ChangeNotifierProxyProvider<AuthService, MealPlanService>(
          create: (_) => MealPlanService(),
          update: (_, auth, meals) => meals!..attach(auth.user?.uid),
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
