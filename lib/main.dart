import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/chord_setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  runApp(const StrumPocketApp());
}

/// Root widget for StrumPocket.
class StrumPocketApp extends StatelessWidget {
  const StrumPocketApp({super.key});

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF120F0C);
    const surface = Color(0xFF1D1814);
    const accent = Color(0xFFE88D38);

    return MaterialApp(
      title: 'StrumPocket',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          secondary: Color(0xFFD9A369),
          surface: surface,
        ),
        textTheme: ThemeData.dark().textTheme.apply(
              bodyColor: const Color(0xFFF6EFE7),
              displayColor: const Color(0xFFF6EFE7),
            ),
      ),
      home: const ChordSetupScreen(),
    );
  }
}
