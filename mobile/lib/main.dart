import 'package:flutter/material.dart';

import 'screens/home_screen.dart';

void main() {
  runApp(const FogModeApp());
}

class FogModeApp extends StatelessWidget {
  const FogModeApp({super.key});

  @override
  Widget build(BuildContext context) {
    const primarySlate = Color(0xFF0F172A);
    return MaterialApp(
      title: 'Fog Mode',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF6F7F9),
        colorScheme: ColorScheme.fromSeed(
          seedColor: primarySlate,
          primary: primarySlate,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: primarySlate,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.white,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: primarySlate,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: primarySlate,
            side: const BorderSide(color: Color(0xFFCBD5E1)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
