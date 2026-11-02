import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'screens/home_screen.dart';
import 'splash/splash_gate.dart';

void main() {
  runApp(const ProviderScope(child: ClipBridgeApp()));
}

class ClipBridgeApp extends StatelessWidget {
  const ClipBridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ClipBridge',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const SplashGate(child: HomeScreen()),
    );
  }
}
