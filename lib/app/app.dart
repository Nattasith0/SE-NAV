import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import 'router.dart';

class SeNavApp extends StatelessWidget {
  const SeNavApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SE-NAV AR',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      routerConfig: appRouter,
    );
  }
}