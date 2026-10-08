import 'package:go_router/go_router.dart';
import 'package:se_nav_ar/features/campus_navigation/presentation/campus_navigation_screen.dart';
import 'package:se_nav_ar/features/home/presentation/home_screen.dart';
import 'package:se_nav_ar/features/settings/presentation/settings_screen.dart';

final GoRouter appRouter = GoRouter(
  initialLocation: '/home',
  routes: [
    GoRoute(
      path: '/home',
      name: 'home',
      builder: (context, state) => const HomeScreen(),
    ),
    GoRoute(
      path: '/navigation',
      name: 'navigation',
      builder: (context, state) => const CampusNavigationScreen(),
    ),
    GoRoute(
      path: '/settings',
      name: 'settings',
      builder: (context, state) => const SettingsScreen(),
    ),
  ],
);
