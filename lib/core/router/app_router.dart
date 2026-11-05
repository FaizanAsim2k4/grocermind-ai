import 'package:flutter/material.dart' show Icons;
import 'package:go_router/go_router.dart';

import '../../features/auth/forgot_password_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/register_screen.dart';
import '../../features/auth/splash_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/inventory/inventory_screen.dart';
import '../../features/inventory/item_form_screen.dart';
import '../../features/ocr/scan_screen.dart';
import '../../features/placeholder/placeholder_screen.dart';
import '../../features/predictions/predictions_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/shell/main_shell.dart';
import '../../features/voice/voice_screen.dart';
import '../services/auth_service.dart';

const _authRoutes = ['/login', '/register', '/forgot-password'];

GoRouter createRouter(AuthService auth) {
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: auth,
    redirect: (context, state) {
      final loc = state.matchedLocation;

      if (!auth.initialized) return loc == '/splash' ? null : '/splash';

      final loggedIn = auth.isLoggedIn;
      if (loc == '/splash') return loggedIn ? '/home' : '/login';
      if (!loggedIn && !_authRoutes.contains(loc)) return '/login';
      if (loggedIn && _authRoutes.contains(loc)) return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, __) => const RegisterScreen()),
      GoRoute(
          path: '/forgot-password',
          builder: (_, __) => const ForgotPasswordScreen()),

      // Main app with bottom navigation
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => MainShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/inventory',
                builder: (_, __) => const InventoryScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/meals',
              builder: (_, __) => const PlaceholderScreen(
                title: 'Meal planner',
                message:
                    'Weekly meal plans built from your pantry arrive in Sprint 6.',
                icon: Icons.restaurant_menu_outlined,
              ),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/analytics',
              builder: (_, __) => const PlaceholderScreen(
                title: 'Analytics',
                message: 'Spending and usage charts arrive in Sprint 7.',
                icon: Icons.insights_outlined,
              ),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/profile', builder: (_, __) => const ProfileScreen()),
          ]),
        ],
      ),

      // Full-screen forms (cover the bottom bar)
      GoRoute(
          path: '/inventory/add', builder: (_, __) => const ItemFormScreen()),
      GoRoute(path: '/voice', builder: (_, __) => const VoiceScreen()),
      GoRoute(path: '/scan', builder: (_, __) => const ScanScreen()),
      GoRoute(
          path: '/predictions',
          builder: (_, __) => const PredictionsScreen()),
      GoRoute(
        path: '/inventory/edit/:id',
        builder: (_, state) =>
            ItemFormScreen(itemId: state.pathParameters['id']),
      ),
    ],
  );
}
