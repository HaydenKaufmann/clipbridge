import 'package:flutter/material.dart';

import '../home/home_screen.dart';

/// The app opens on the home screen. Apps (Dongles among them) open over it.
class AppRoot extends StatelessWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context) => const HomeScreen();
}
