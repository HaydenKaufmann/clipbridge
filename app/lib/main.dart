import 'package:flutter/material.dart';

import 'screens/scan_screen.dart';

void main() {
  runApp(const ClipBridgeApp());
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
      home: const ScanScreen(),
    );
  }
}
